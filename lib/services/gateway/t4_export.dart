import 'dart:convert' show base64, utf8;
import 'dart:io';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/qjs_plugin/qjs_plugin_manager.dart'
    show LocalGatewayPort;
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/t4/parse_manager.dart';
import 'package:ds_player/services/t4/t4_client.dart';
import 'package:ds_player/utils/storage.dart' show GStorage;
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:ds_player/utils/storage_key.dart';
import 'package:get/get.dart';

/// 壳转 T4 服务（docs/lab/SHELL-TO-T4-DESIGN.md）。
///
/// - `GET /t4.json`：按 [Pref.shellT4Keys] 与现存 activeSites 交集动态生成
///   TVBox 系兼容配置（零落盘，每次请求现算）；api 以请求 Host 头为基址
///   ——对端从哪个 IP 访问，拿到的 api 就指向那个 IP，天然免疫 LAN IP 漂移。
/// - `GET /t4/<siteKey>`：标准 T4 协议翻译端点——把对端壳子发来的六接口
///   请求（按 query 键存在性判定，ac=list/videolist/category 三种写法等价
///   收）翻译成 [T4Client] 引擎分发（qjs/drpy3/py/cms/t4 直连），把 Dart
///   模型序列化回 T4 JSON。
/// - play 响应 url 重写：引擎源产出的代理地址基址硬编码 127.0.0.1
///   （LocalGatewayPort.proxyBase），对端拿到会连自己的回环——输出前把
///   本网关路由前缀的回环基址重写为请求 Host（仅 /api/、/mediaProxy 等
///   网关路由前缀，不误伤源自己写死的 127.0.0.1 直链）。
/// - web 源不进翻译端点（无协议层），t4.json 里按 §4.1 地址重写直出
///   （type=3 + sourceType:"web"，仅 DsPlayer 系消费端识别）。
abstract final class T4Export {
  /// 请求判定（对齐 drpyS api.js 分发顺序：play > wd > ids > 分类 > home）。
  /// 纯函数供单测。
  static String routeOf(Map<String, String> q) {
    if (q.containsKey('play')) return 'play';
    if (q.containsKey('wd')) return 'search';
    if (q.containsKey('ids')) return 'detail';
    final ac = (q['ac'] ?? '').toLowerCase();
    // TVBox XML 惯例 ac=videolist 与 DESIGN.md 口径 ac=category 都归分类
    if (q.containsKey('t') || ac == 'list' || ac == 'videolist' || ac == 'category') {
      return 'category';
    }
    return 'home';
  }

  // ============ /t4.json ============

  static Future<void> handleConfig(HttpRequest req) async {
    if (!Pref.shellT4Enabled) {
      return _json(req, 404, {'error': 'shell-t4 disabled'});
    }
    final keys = Pref.shellT4Keys.toSet();
    final host = _reqHost(req);
    final sites = <Map<String, dynamic>>[];
    for (final s in SiteController.to.activeSites) {
      if (!keys.contains(s.key)) continue;
      if (s.isWeb) {
        // web 源直出：api 回环地址重写为局域网可达（§4.1），无搜索协议
        sites.add({
          'key': s.key,
          'name': s.name,
          'type': 3,
          'api': webRewrite(s.api, host),
          'searchable': 0,
          'quickSearch': 0,
          'filterable': 0,
          'sourceType': 'web',
          if (s.icon.startsWith('http')) 'icon': s.icon,
        });
      } else {
        sites.add({
          'key': s.key,
          'name': s.name,
          'type': 4,
          'api': '$host/t4/${Uri.encodeComponent(s.key)}',
          'searchable': s.searchable,
          'quickSearch': s.quickSearch,
          'filterable': s.filterable,
          if (s.icon.startsWith('http')) 'icon': s.icon,
        });
      }
    }
    _json(req, 200, {
      'spider': '',
      'sites': sites,
      'lives': _exportLives(),
      'parses': _exportParses(),
      'wallpaper': '',
    });
  }

  /// lives 导出（2026-10-14 用户补充需求）：对端壳子遇到 jx/parse 官源要
  /// 有电视与解析才能完整可用。口径与壳内消费一致——启用的手动电视源
  /// （customLiveUrl 非空优先，从 liveProfiles 找配套名称）覆盖 config
  /// lives；否则透传 profile 配置原文的 lives（site box 'lives'）
  static List<dynamic> _exportLives() {
    final custom =
        GStorage.setting.get(SettingBoxKey.customLiveUrl)?.toString() ?? '';
    if (custom.isNotEmpty) {
      var name = '电视';
      for (final e
          in (GStorage.site.get('liveProfiles') as List? ?? const [])) {
        if (e is Map && (e['url'] ?? '').toString() == custom) {
          final n = (e['name'] ?? '').toString();
          if (n.isNotEmpty) name = n;
          break;
        }
      }
      return [
        {'name': name, 'type': 0, 'url': custom}
      ];
    }
    final configLives = GStorage.site.get('lives');
    return configLives is List ? configLives : const [];
  }

  /// parses 导出：生效解析池（用户手动 + profile 携带的启用集，
  /// ParseManager.resolvePool 与壳内 jx 消费同口径）按 TVBox 形态序列化
  static List<Map<String, dynamic>> _exportParses() {
    try {
      if (!Get.isRegistered<ParseManager>()) return const [];
      return [
        for (final p in ParseManager.to.resolvePool()) p.toDbMap(),
      ];
    } catch (_) {
      return const [];
    }
  }

  // ============ /t4/<siteKey> ============

  static Future<void> handleSite(HttpRequest req, String siteKey) async {
    if (!Pref.shellT4Enabled) {
      return _json(req, 404, {'error': 'shell-t4 disabled'});
    }
    final site = SiteController.to.byKey(siteKey);
    if (site == null || site.isWeb) {
      return _json(req, 404, {'error': 'site not found: $siteKey'});
    }
    final client = T4Client(site);
    final q = req.uri.queryParameters;
    final host = _reqHost(req);
    final pg = int.tryParse(q['pg'] ?? '') ?? 1;
    try {
      switch (routeOf(q)) {
        case 'play':
          final raw = await client.playRaw(
            playUrl: q['play'] ?? '',
            flag: q['flag'] ?? '',
          );
          if (raw == null) return _json(req, 502, {'error': 'play: no result'});
          rewritePlayMap(raw, host);
          return _json(req, 200, raw);
        case 'search':
          final page = await client.search(q['wd'] ?? '', pg: pg);
          return _json(req, 200, pageJson(page, pg));
        case 'detail':
          final vod = await client.detail(q['ids'] ?? '');
          return _json(req, 200, {
            'list': [if (vod != null) vodJson(vod)],
          });
        case 'category':
          final page = await client.category(
            tid: q['t'] ?? '',
            pg: pg,
            ext: decodeExtParam(q['ext'] ?? ''),
          );
          return _json(req, 200, pageJson(page, pg));
        default:
          final home = await client.home();
          if (home == null) return _json(req, 502, {'error': 'home: no result'});
          return _json(req, 200, homeJson(home));
      }
    } catch (e) {
      return _json(req, 502, {'error': '$e'});
    }
  }

  // ============ 序列化器（Dart 模型 → T4 JSON） ============

  static Map<String, dynamic> vodJson(T4Vod v) => {
        'vod_id': v.vodId,
        'vod_name': v.vodName,
        'vod_pic': v.vodPic,
        'vod_remarks': v.vodRemarks,
        'vod_content': v.content,
        'vod_year': v.year,
        'vod_area': v.area,
        'vod_lang': v.lang,
        'vod_actor': v.actor,
        'vod_director': v.director,
        'vod_class': v.vodClass,
        'vod_score': v.score,
        'vod_play_from': v.playFrom,
        'vod_play_url': v.playUrl,
        'vod_tag': v.vodTag,
      };

  /// 分页口径：对端壳子按 pagecount 判翻页（T4Client._resolveHasNext 已
  /// 消化 no_data 哨兵/空列表语义）；total 未知给 pagecount×limit 粗估
  static Map<String, dynamic> pageJson(T4Page p, int pg) {
    final pagecount = p.hasNext ? pg + 1 : pg;
    return {
      'page': pg,
      'pagecount': pagecount,
      'limit': p.list.length,
      'total': pagecount * (p.list.isEmpty ? 1 : p.list.length),
      'list': [for (final v in p.list) vodJson(v)],
    };
  }

  static Map<String, dynamic> homeJson(
    ({
      List<T4Category> classes,
      Map<String, List<T4FilterGroup>> filters,
      List<T4Vod> list
    }) home,
  ) =>
      {
        'class': [
          for (final c in home.classes) {'type_id': c.typeId, 'type_name': c.name},
        ],
        'filters': {
          for (final e in home.filters.entries)
            e.key: [
              for (final g in e.value)
                {
                  'key': g.key,
                  'name': g.name,
                  'value': [
                    for (final o in g.options) {'v': o.value, 'n': o.label},
                  ],
                },
            ],
        },
        'list': [for (final v in home.list) vodJson(v)],
      };

  /// ext = Base64(JSON({筛选key: 选中v})) 的逆解码（encodeExt 对应）。
  /// query 解码后 `+` 变空格的形态做兼容还原；失败静默空表（筛选缺省）
  static Map<String, String> decodeExtParam(String b64) {
    if (b64.isEmpty) return const {};
    try {
      final normalized = b64.replaceAll(' ', '+');
      final raw = utf8.decode(base64.decode(base64.normalize(normalized)));
      final m = JsonUtils.parseMap(raw);
      if (m == null) return const {};
      return m.map((k, v) => MapEntry(k, v?.toString() ?? ''));
    } catch (_) {
      return const {};
    }
  }

  // ============ play url 回写（对端可达性的命门，§三） ============

  /// 仅本网关路由前缀的回环基址才重写为 reqHost（网关自己）
  static final RegExp _gwLoopRe = RegExp(
      r'^http://127\.0\.0\.1:\d+(/(?:api/|mediaProxy|webResource|fixad|file/).*)$');

  /// 其余回环地址（t4 源 play 返回的 `127.0.0.1:5757/proxy/…` 指本机
  /// drpyS 等服务）——对端拿到回环必挂，换 host 段保留端口：drpyS 等本机
  /// 服务监听 0.0.0.0（用户实证局域网直达），请求 Host 的 host 段正是
  /// 对端可达的本机地址
  static final RegExp _anyLoopRe = RegExp(
      r'^(https?://)(?:127\.0\.0\.1|localhost)(:\d+)?(/.*)?$',
      caseSensitive: false);

  static String rewriteLoopback(String url, String reqHost) {
    final u = url.trim();
    final m = _gwLoopRe.firstMatch(u);
    if (m != null) return '$reqHost${m[1]}';
    final lanHost = Uri.tryParse(reqHost)?.host ?? '127.0.0.1';
    final m2 = _anyLoopRe.firstMatch(u);
    if (m2 != null) return '${m2[1]}$lanHost${m2[2] ?? ''}${m2[3] ?? ''}';
    return url;
  }

  /// play 响应 map 的 url/play_url 重写：字符串单画质与 [名,url,名,url…]
  /// 多画质数组（奇数位）双形态
  static void rewritePlayMap(Map<String, dynamic> m, String reqHost) {
    for (final k in const ['url', 'play_url']) {
      final v = m[k];
      if (v is String) {
        m[k] = rewriteLoopback(v, reqHost);
      } else if (v is List) {
        for (var i = 1; i < v.length; i += 2) {
          final e = v[i];
          if (e is String) v[i] = rewriteLoopback(e, reqHost);
        }
      }
    }
  }

  // ============ web 源地址重写（§4.1 四形态） ============

  static String webRewrite(String rawApi, String reqHost) {
    var api = rawApi.trim();
    if (api.isEmpty) return api;
    var hadWebPrefix = false;
    final lower = api.toLowerCase();
    if (lower.startsWith('web://')) {
      // 一律剥外层前缀再判内层形态（web://file:// 与 web://http:// 都归一）；
      // 重包标记仅对 http 形态有意义（file 走网关 /file 不回包、裸域名
      // 不命中重写原样返回）
      api = api.substring(6);
      hadWebPrefix = api.toLowerCase().startsWith('http');
    }
    // file:// 本地文件 / `/…` 裸本地路径（normalizeWebApi 双形态，真机
    // local_web 源多为裸路径）→ 网关 /file 伺服（对端以在线 web 源形态
    // 加载）；/sdcard 是 /storage/emulated/0 的系统别名，归一成 /file 闸门真实根
    var filePath = '';
    if (api.toLowerCase().startsWith('file://')) {
      filePath = api.substring('file://'.length);
    } else if (api.startsWith('/')) {
      filePath = api;
    }
    if (filePath.isNotEmpty) {
      var path = filePath;
      if (path.startsWith('/sdcard/')) {
        path = '/storage/emulated/0/${path.substring('/sdcard/'.length)}';
      }
      final enc = path.split('/').map(Uri.encodeComponent).join('/');
      return '$reqHost/file$enc';
    }
    // http(s)://127.0.0.1|localhost → host 段换为请求 Host 的主机段（端口
    // 保留原服务的，如 7888/5757 不动——drpyS 等本机服务监听 0.0.0.0，
    // 用户实证局域网直达）
    final lanHost = Uri.tryParse(reqHost)?.host ?? '127.0.0.1';
    final m = _anyLoopRe.firstMatch(api);
    if (m != null) {
      final rewritten = '${m[1]}$lanHost${m[2] ?? ''}${m[3] ?? ''}';
      return hadWebPrefix ? 'web://$rewritten' : rewritten;
    }
    // 非回环在线地址原样透传（对端本就可达）
    return rawApi;
  }

  // ============ 基础设施 ============

  static String _reqHost(HttpRequest req) =>
      'http://${req.headers.value('host') ?? '127.0.0.1:${LocalGatewayPort.value ?? 9978}'}';

  static void _json(HttpRequest req, int status, Object body) {
    req.response.statusCode = status;
    req.response.headers.set(
        HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
    req.response.write(JsonUtils.encode(body));
  }
}
