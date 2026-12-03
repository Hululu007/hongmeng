// 小程序 source.* 数据源适配（J8 宿主 S2 数据桥）。
//
// 底本：魔蚁现行实现 lib/miniapp/mini_app_sources.dart（用户自家
// 树，跨线移植）的提供者契约与归一函数（detail 信封拆解、play
// 结果归一、header 三形态收编、proxy:// 封面改写、并发/超时
// 守卫、失败码形态），取数底座按本壳底座换：
// - 魔蚁分 jar/py/原生（仓库）三链各自直调桥；本壳的唯一分发
//   入口是 T4Client（py/qjs/drpy3/cms/legado/idj/hiker/xbpq/
//   jar/fanqie/web 十种源都在其内分发，站点健康账钩子也挂在
//   它身上）——适配层只认 T4Site 注册表＋T4Client，不另起数据
//   账、不绕开 T4 链自建引擎实例（立项书 §五.7 硬约束：穿同
//   一条链，授权/看门狗/健康账都在链内）。本壳各 UI 控制器同
//   样是按站现构 T4Client（无共享 client 缓存），适配层同口径。
// - 站点全集＝SiteController.activeSites（用户可选源口径：
//   禁用站不列、按 key 解析不到同样报 SITE_NOT_FOUND，与主
//   界面换源/搜索的消费口径一致）。番茄虚拟站不进站点表、
//   不在此列（与选站名单同口径）。
// - web 网页源无协议数据面：list 照列但 available=false，
//   数据面调用回 SITE_UNAVAILABLE（不拿 T4Client 对 web 的
//   空页短路冒充可达）。
// - proxy:// 封面改写与 /pyproxy 取数：本壳 py/jar 蜘蛛的
//   localProxy 五元组通道是现成路径（网关 /proxy 同款），
//   适配层把五元组收成服务层响应形态；qjs/drpy3 的 proxyLocal
//   在网关内部、无 client 级公开面，proxyFetch 如实报
//   SITE_NOT_FOUND 不编通道。
//
// 返回形状（契约）：list 是 [{key, name, type, searchable,
// available}]；home 是 {class, classes, filters, list}；
// category/search 是 {list, page, hasMore}（本壳 T4Page 只给
// hasNext、无 pagecount/total 可报，不编）；detail 是单个 vod
// 对象本身（vod_play_from/vod_play_url 按 $$$ 切成数组）；
// play 是 {url, header, parse?, jx?, playUrl?, jxFrom?, key?,
// flag?}。列表行的 vod_play_* 保持 $$$ 字符串原形（TVBox
// 惯例），只有 detail 按契约切数组。
import 'dart:convert' show base64Decode, base64Encode, utf8;
import 'dart:io' show File;

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/jar_plugin/jar_spider_client.dart';
import 'package:ds_player/services/py_plugin/py_source_store.dart';
import 'package:ds_player/services/py_plugin/py_spider_client.dart';
import 'package:ds_player/services/site/site_service.dart' show SiteController;
import 'package:ds_player/services/t4/t4_client.dart';
import 'package:ds_player/utils/json_utils.dart';

/// 采集源桥的失败，code 沿用 window.ant 契约的错误码，桥层会
/// 原样转成 MiniAppApiException 交给 JS 侧 reject。
class MiniAppSourceFailure implements Exception {
  const MiniAppSourceFailure(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => '$code: $message';
}

/// source.play 的最近一次上下文（桥的 player.open 靠它把裸
/// play 结果认回站点/作品/分集，见 [T4MiniAppSourceProvider]）。
class MiniAppPlayContext {
  const MiniAppPlayContext({
    required this.siteKey,
    required this.vodId,
    required this.episodeName,
    required this.flag,
    this.vodSummary,
  });

  final String siteKey;
  final String vodId;

  /// 分集名（detail 的集表里与 playId 对上的那条名）；认不出
  /// 时为空串，宿主按缺省选集打开详情页。
  final String episodeName;

  /// 播放时用的线路名（detail 的 vod_play_from 对应项）。
  final String flag;

  /// detail 归一后的 vod 对象（详情页占位渲染用），可空。
  final Map<String, dynamic>? vodSummary;
}

/// 小程序 source.* 接口的宿主实现契约（魔蚁同名契约移植）。
abstract class MiniAppSourceProvider {
  Future<List<Map<String, dynamic>>> listSites();

  Future<Map<String, dynamic>> home(String siteKey);

  Future<Map<String, dynamic>> category({
    required String siteKey,
    required String tid,
    required int page,
    Map<String, dynamic> ext = const {},
  });

  Future<Map<String, dynamic>> detail({
    required String siteKey,
    required String id,
  });

  Future<Map<String, dynamic>> play({
    required String siteKey,
    required String flag,
    required String id,
  });

  Future<Map<String, dynamic>> search({
    required String siteKey,
    required String wd,
    required int page,
  });

  /// 本地服务 /pyproxy 路由的取数回调（MiniAppProxyFetch 形态：
  /// 返回 {status, mime, bodyBase64, headers}）。
  Future<Map<String, dynamic>> proxyFetch(String source, Object? param);

  /// 按 play 结果 url 认回最近一次 source.play 的上下文；
  /// 认不出（没播过/地址对不上）回 null。
  MiniAppPlayContext? playContextFor(String url);
}

class T4MiniAppSourceProvider implements MiniAppSourceProvider {
  T4MiniAppSourceProvider({
    List<T4Site> Function()? sitesProvider,
    T4Client Function(T4Site site)? clientFactory,
    this.imageBaseUrl,
    Duration callTimeout = const Duration(seconds: 60),
  }) : _sitesProvider =
           sitesProvider ?? (() => SiteController.to.activeSites),
       _clientFactory = clientFactory ?? ((site) => T4Client(site)),
       _callTimeout = callTimeout;

  /// 契约上限：单次调用 60 秒超时，最多 3 个并发（魔蚁同口径）。
  static const int maxConcurrent = 3;

  final List<T4Site> Function() _sitesProvider;
  final T4Client Function(T4Site site) _clientFactory;

  /// 小程序本地服务的基址（MiniAppServer.baseUrl）：py 站的
  /// proxy:// 封面改写到它下面的 /pyproxy。为 null 时不改写。
  final String? imageBaseUrl;

  final Duration _callTimeout;

  int _active = 0;

  /// detail 归一结果缓存（siteKey → vodId → vod 对象）：给
  /// player.open 认上下文用（集名/线路/占位摘要都在里面）。
  final Map<String, Map<String, Map<String, dynamic>>> _detailCache = {};

  /// 最近一次 source.play（认上下文的主锚）。
  ({String siteKey, String flag, String playId, String url})? _lastPlay;

  // ---------------------------------------------------------- list

  @override
  Future<List<Map<String, dynamic>>> listSites() async {
    return [
      for (final site in _sitesProvider())
        <String, dynamic>{
          'key': site.key,
          'name': site.name,
          'type': typeOf(site),
          'searchable': site.searchable != 0,
          'available': !site.isWeb,
        },
    ];
  }

  /// 契约 type 词表：与魔蚁对表（py/jar/js/idj）＋本壳自有源种
  /// （hiker/xbpq/legado/cms/web/fanqie/t4=HTTP 采集 API）。
  static String typeOf(T4Site site) {
    if (site.isPy) return 'py';
    if (site.isQjs || site.isDrpy3) return 'js';
    if (site.isJar) return 'jar';
    if (site.isIdj) return 'idj';
    if (site.isHiker) return 'hiker';
    if (site.isXbpq) return 'xbpq';
    if (site.isLegado) return 'legado';
    if (site.isCms) return 'cms';
    if (site.isWeb) return 'web';
    if (site.isFanqie) return 'fanqie';
    return 't4';
  }

  // ---------------------------------------------------------- home

  @override
  Future<Map<String, dynamic>> home(String siteKey) async {
    final site = _resolveSite(siteKey);
    return _guarded(() async {
      final result = await _clientFactory(site).home();
      if (result == null) {
        throw const MiniAppSourceFailure('SOURCE_FAILED', '站点未返回首页数据');
      }
      final classes = [
        for (final c in result.classes)
          <String, dynamic>{'type_id': c.typeId, 'type_name': c.name},
      ];
      final filters = <String, dynamic>{
        for (final entry in result.filters.entries)
          entry.key: [
            for (final group in entry.value)
              <String, dynamic>{
                'key': group.key,
                'name': group.name,
                'value': [
                  for (final option in group.options)
                    <String, dynamic>{'n': option.label, 'v': option.value},
                ],
              },
          ],
      };
      return _withProxyImages(<String, dynamic>{
        'class': classes,
        'classes': classes,
        'filters': filters,
        'list': [for (final vod in result.list) vodRowMap(vod)],
      }, site.key);
    });
  }

  // ------------------------------------------------------ category

  @override
  Future<Map<String, dynamic>> category({
    required String siteKey,
    required String tid,
    required int page,
    Map<String, dynamic> ext = const {},
  }) async {
    final site = _resolveSite(siteKey);
    final safePage = page < 1 ? 1 : page;
    return _guarded(() async {
      final result = await _clientFactory(site).category(
        tid: tid,
        pg: safePage,
        ext: {
          for (final entry in ext.entries)
            entry.key: entry.value?.toString() ?? '',
        },
      );
      return _withProxyImages(<String, dynamic>{
        'list': [for (final vod in result.list) vodRowMap(vod)],
        'page': result.page,
        'hasMore': result.hasNext,
      }, site.key);
    });
  }

  // -------------------------------------------------------- detail

  @override
  Future<Map<String, dynamic>> detail({
    required String siteKey,
    required String id,
  }) async {
    if (id.isEmpty) {
      throw const MiniAppSourceFailure('INVALID_PARAMS', 'source.detail 缺少 id');
    }
    final site = _resolveSite(siteKey);
    return _guarded(() async {
      final vod = await _clientFactory(site).detail(id);
      // 蜘蛛一个条目都没回时返回空 Map——小程序侧据此回落到
      // 列表摘要并显示「没有返回可播放的线路」（魔蚁同口径）。
      if (vod == null) return <String, dynamic>{};
      final map = _withProxyImages(vodDetailMap(vod), site.key);
      (_detailCache[site.key] ??= {})[id] = map;
      return map;
    });
  }

  // ---------------------------------------------------------- play

  @override
  Future<Map<String, dynamic>> play({
    required String siteKey,
    required String flag,
    required String id,
  }) async {
    if (id.isEmpty) {
      throw const MiniAppSourceFailure('INVALID_PARAMS', 'source.play 缺少 id');
    }
    final site = _resolveSite(siteKey);
    return _guarded(() async {
      final raw = await _clientFactory(site).playRaw(playUrl: id, flag: flag);
      if (raw == null) {
        throw const MiniAppSourceFailure('SOURCE_FAILED', '采集源取流未返回播放地址');
      }
      final result = normalizePlayResult(raw);
      _lastPlay = (
        siteKey: site.key,
        flag: flag,
        playId: id,
        url: result['url'] as String,
      );
      return result;
    });
  }

  @override
  MiniAppPlayContext? playContextFor(String url) {
    final last = _lastPlay;
    if (last == null || url.isEmpty || last.url != url) return null;
    final bySite = _detailCache[last.siteKey];
    if (bySite != null) {
      for (final entry in bySite.entries) {
        final episode = episodeNameOf(entry.value, last.flag, last.playId);
        if (episode != null) {
          return MiniAppPlayContext(
            siteKey: last.siteKey,
            vodId: entry.key,
            episodeName: episode,
            flag: last.flag,
            vodSummary: entry.value,
          );
        }
      }
      // detail 拉过但集表对不上（源数据漂移）：站点/作品仍认得，
      // 集名留空走详情页缺省选集，不冒充认出了集。
      if (bySite.length == 1) {
        final only = bySite.entries.first;
        return MiniAppPlayContext(
          siteKey: last.siteKey,
          vodId: only.key,
          episodeName: '',
          flag: last.flag,
          vodSummary: only.value,
        );
      }
    }
    return null;
  }

  /// 在 detail 归一对象里按 (线路名, 分集 id) 找分集名：线路
  /// 名对不上时退而扫全部线路（线路名是展示名，源可能改名）。
  static String? episodeNameOf(
    Map<String, dynamic> detailMap,
    String flag,
    String playId,
  ) {
    final from = detailMap['vod_play_from'];
    final urls = detailMap['vod_play_url'];
    if (from is! List || urls is! List) return null;
    String? scanLine(int index) {
      if (index < 0 || index >= urls.length) return null;
      final line = urls[index]?.toString() ?? '';
      for (final episode in line.split('#')) {
        final dollar = episode.lastIndexOf('\$');
        if (dollar < 0) continue;
        if (episode.substring(dollar + 1) == playId) {
          return episode.substring(0, dollar);
        }
      }
      return null;
    }

    final flagIndex = from.indexWhere((name) => name?.toString() == flag);
    if (flagIndex >= 0) {
      final hit = scanLine(flagIndex);
      if (hit != null) return hit;
    }
    for (var i = 0; i < urls.length; i++) {
      final hit = scanLine(i);
      if (hit != null) return hit;
    }
    return null;
  }

  // -------------------------------------------------------- search

  @override
  Future<Map<String, dynamic>> search({
    required String siteKey,
    required String wd,
    required int page,
  }) async {
    if (wd.isEmpty) {
      throw const MiniAppSourceFailure('INVALID_PARAMS', 'source.search 缺少 wd');
    }
    final site = _resolveSite(siteKey);
    final safePage = page < 1 ? 1 : page;
    return _guarded(() async {
      final result = await _clientFactory(site).search(wd, pg: safePage);
      return _withProxyImages(<String, dynamic>{
        'list': [for (final vod in result.list) vodRowMap(vod)],
        'page': result.page,
        'hasMore': result.hasNext,
      }, site.key);
    });
  }

  // --------------------------------------------------------- proxy

  @override
  Future<Map<String, dynamic>> proxyFetch(String source, Object? param) async {
    T4Site? site;
    for (final candidate in _sitesProvider()) {
      if (candidate.key == source) {
        site = candidate;
        break;
      }
    }
    if (site == null) {
      throw MiniAppSourceFailure('SITE_NOT_FOUND', '未找到站点：$source');
    }
    final query = <String, String>{};
    if (param is Map) {
      param.forEach((key, value) {
        if (value != null) query[key.toString()] = value.toString();
      });
    } else if (param != null) {
      query['url'] = param.toString();
    }
    try {
      final List? result;
      if (site.isPy) {
        result = await PySpiderClient(
          site,
        ).proxyRaw(query, PySourceStore.envFor(site));
      } else if (site.isJar) {
        result = await JarSpiderClient(site).proxyRaw(query);
      } else {
        throw MiniAppSourceFailure('SITE_NOT_FOUND', '该站没有 localProxy 取图通道：$source');
      }
      return await proxyResultToResponse(result);
    } on MiniAppSourceFailure {
      rethrow;
    } catch (error) {
      throw MiniAppSourceFailure('SOURCE_FAILED', '源代理取数失败：$error');
    }
  }

  /// TVBox localProxy 五元组 [status, contentType, content,
  /// headers?, toBytes?] → 本地服务响应形态 {status, mime,
  /// bodyBase64, headers}（toBytes 语义与网关 _writeProxyResult
  /// 同口径：1=base64 转字节、2/3=流代理改 302、4=槽文件直传）。
  static Future<Map<String, dynamic>> proxyResultToResponse(
    List? result,
  ) async {
    if (result == null || result.length < 3) {
      throw const MiniAppSourceFailure('SOURCE_FAILED', '源代理未返回数据');
    }
    final status = (result[0] as num?)?.toInt() ?? 200;
    final mime = result[1]?.toString() ?? 'application/octet-stream';
    final content = result[2];
    final headers = <String, String>{};
    if (result.length > 3 && result[3] is Map) {
      (result[3] as Map).forEach((key, value) {
        if (value != null && key.toString().toLowerCase() != 'content-type') {
          headers[key.toString()] = value.toString();
        }
      });
    }
    final toBytes = result.length > 4 ? result[4] : null;
    if ((toBytes == 2 || toBytes == 3) &&
        content is String &&
        content.startsWith('http')) {
      return <String, dynamic>{
        'status': 302,
        'mime': 'text/plain; charset=utf-8',
        'bodyBase64': '',
        'headers': {...headers, 'Location': content},
      };
    }
    List<int> bytes;
    if (content is List<int>) {
      bytes = content;
    } else if (content is List) {
      bytes = [for (final byte in content) (byte as num).toInt()];
    } else if (content is String) {
      if (toBytes == 1 && content.isNotEmpty) {
        var raw = content.replaceAll(RegExp(r'\s'), '');
        if (raw.contains('base64,')) raw = raw.split('base64,').last;
        while (raw.length % 4 != 0) {
          raw += '=';
        }
        try {
          bytes = base64Decode(raw);
        } catch (_) {
          bytes = utf8.encode(content);
        }
      } else if (toBytes == 4 && content.startsWith('file://')) {
        bytes = await File(content.substring('file://'.length)).readAsBytes();
      } else {
        bytes = utf8.encode(content);
      }
    } else {
      bytes = const [];
    }
    return <String, dynamic>{
      'status': status,
      'mime': mime,
      'bodyBase64': base64Encode(bytes),
      'headers': headers,
    };
  }

  // ----------------------------------------------------- 内部收口

  T4Site _resolveSite(String siteKey) {
    final key = siteKey.trim();
    if (key.isEmpty) {
      throw const MiniAppSourceFailure('INVALID_PARAMS', '缺少 siteKey');
    }
    for (final site in _sitesProvider()) {
      if (site.key != key) continue;
      if (site.isWeb) {
        throw const MiniAppSourceFailure(
          'SITE_UNAVAILABLE',
          '网页源没有协议数据面，请在壳内页面打开',
        );
      }
      return site;
    }
    throw MiniAppSourceFailure('SITE_NOT_FOUND', '未找到站点：$key');
  }

  Future<T> _guarded<T>(Future<T> Function() run) async {
    if (_active >= maxConcurrent) {
      throw const MiniAppSourceFailure('TOO_MANY_REQUESTS', '采集源并发调用已满（最多 3 个），请稍后重试');
    }
    _active++;
    try {
      return await run().timeout(
        _callTimeout,
        onTimeout: () {
          throw const MiniAppSourceFailure('TIMEOUT', '采集源调用超时（60 秒）');
        },
      );
    } on MiniAppSourceFailure {
      rethrow;
    } catch (error) {
      throw MiniAppSourceFailure('SOURCE_FAILED', '采集源调用失败：$error');
    } finally {
      _active--;
    }
  }

  Map<String, dynamic> _withProxyImages(
    Map<String, dynamic> raw,
    String source,
  ) {
    final base = imageBaseUrl;
    if (base == null || base.isEmpty) return raw;
    return rewriteProxyImages(raw, baseUrl: base, source: source);
  }

  // ------------------------------------------------------ 归一函数

  /// T4Vod → 契约 vod 行（列表形态）：空字段不编，play 字段
  /// 保持 $$$ 字符串原形。
  static Map<String, dynamic> vodRowMap(T4Vod vod) {
    return <String, dynamic>{
      'vod_id': vod.vodId,
      'vod_name': vod.vodName,
      'vod_pic': vod.vodPic,
      'vod_remarks': vod.vodRemarks,
      if (vod.content.isNotEmpty) 'vod_content': vod.content,
      if (vod.year.isNotEmpty) 'vod_year': vod.year,
      if (vod.area.isNotEmpty) 'vod_area': vod.area,
      if (vod.lang.isNotEmpty) 'vod_lang': vod.lang,
      if (vod.actor.isNotEmpty) 'vod_actor': vod.actor,
      if (vod.director.isNotEmpty) 'vod_director': vod.director,
      if (vod.vodClass.isNotEmpty) 'vod_class': vod.vodClass,
      if (vod.score.isNotEmpty) 'vod_score': vod.score,
      if (vod.playFrom.isNotEmpty) 'vod_play_from': vod.playFrom,
      if (vod.playUrl.isNotEmpty) 'vod_play_url': vod.playUrl,
      if (vod.vodTag.isNotEmpty) 'vod_tag': vod.vodTag,
    };
  }

  /// T4Vod → 契约 detail 对象：vod_play_from/vod_play_url 按
  /// $$$ 切成数组（已是数组形态的源数据在 T4Vod.fromJson 已拼
  /// 回字符串，这里统一切分）。
  static Map<String, dynamic> vodDetailMap(T4Vod vod) {
    final map = vodRowMap(vod);
    map['vod_play_from'] = splitPlayField(vod.playFrom);
    map['vod_play_url'] = splitPlayField(vod.playUrl);
    return map;
  }

  static List<String> splitPlayField(String value) {
    if (value.isEmpty) return const [];
    return value.split(r'$$$');
  }

  /// 取流原始结果归一成契约形状：url（取不到时看 playUrl）、
  /// header 一律 Map、parse/jx 有则归一成 '1'/'0' 字符串、无
  /// 则不编。解析线路的 playUrl/jxFrom/key/flag 有则原样带上，
  /// 宿主播放面靠它们走解析链；没有就不编（魔蚁同款）。
  static Map<String, dynamic> normalizePlayResult(
    Map<String, dynamic> raw,
  ) {
    var url = raw['url']?.toString() ?? '';
    if (url.isEmpty) url = raw['playUrl']?.toString() ?? '';
    if (url.isEmpty) {
      throw const MiniAppSourceFailure('SOURCE_FAILED', '采集源取流未返回播放地址');
    }
    final result = <String, dynamic>{
      'url': url,
      'header': normalizeHeaders(raw['header']),
    };
    if (raw.containsKey('parse')) {
      result['parse'] = parseFlagString(raw['parse']);
    }
    if (raw.containsKey('jx')) {
      result['jx'] = parseFlagString(raw['jx']);
    }
    for (final key in const ['playUrl', 'jxFrom', 'key', 'flag']) {
      final value = raw[key];
      if (value != null && value.toString().isNotEmpty) {
        result[key] = value.toString();
      }
    }
    return result;
  }

  /// header 三种形态（Map / JSON 字符串 / 键值对列表）都收成
  /// Map（JSON 解析走 JsonUtils，全仓纪律）。
  static Map<String, String> normalizeHeaders(Object? raw) {
    final headers = <String, String>{};
    if (raw is Map) {
      raw.forEach((key, value) {
        if (value != null) headers[key.toString()] = value.toString();
      });
    } else if (raw is String) {
      final trimmed = raw.trim();
      if (trimmed.startsWith('{')) {
        final decoded = JsonUtils.parse(trimmed);
        if (decoded is Map) {
          decoded.forEach((key, value) {
            if (value != null) headers[key.toString()] = value.toString();
          });
        }
      }
    } else if (raw is List) {
      for (final row in raw) {
        if (row is List && row.length >= 2) {
          headers[row[0].toString()] = row[1].toString();
        } else if (row is Map) {
          final key = row['key'] ?? row['name'];
          final value = row['value'];
          if (key != null && value != null) {
            headers[key.toString()] = value.toString();
          }
        }
      }
    }
    return headers;
  }

  static String parseFlagString(Object? value) {
    if (value == true) return '1';
    if (value is num) return value.toInt() == 1 ? '1' : '0';
    final text = value?.toString().trim().toLowerCase() ?? '';
    return text == '1' || text == 'true' ? '1' : '0';
  }

  /// 把结果里的 proxy:// 封面改写成本地服务地址：顶层 vod_pic
  /// （详情形态）与 list 里每条的 vod_pic（列表形态）都改；
  /// 只动 proxy:// 开头的字符串，其余原样。返回新 Map。
  static Map<String, dynamic> rewriteProxyImages(
    Map<String, dynamic> raw, {
    required String baseUrl,
    required String source,
  }) {
    final copy = Map<String, dynamic>.from(raw);
    _rewriteVodPic(copy, baseUrl, source);
    final rows = copy['list'];
    if (rows is List) {
      copy['list'] = [
        for (final row in rows)
          if (row is Map)
            _rewriteVodPic(
              Map<String, dynamic>.from(row),
              baseUrl,
              source,
            )
          else
            row,
      ];
    }
    return copy;
  }

  static Map<String, dynamic> _rewriteVodPic(
    Map<String, dynamic> vod,
    String baseUrl,
    String source,
  ) {
    final pic = vod['vod_pic'];
    if (pic is String && pic.startsWith('proxy://')) {
      vod['vod_pic'] = proxyImageUrl(baseUrl, source, pic);
    }
    return vod;
  }

  /// proxy:// 封面 → 本地服务地址。负载格式与本地服务
  /// /pyproxy 路由同一口径：?d=base64url(json({source, param}))。
  static String proxyImageUrl(String baseUrl, String source, String proxyUrl) {
    final base = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final rest = proxyUrl.substring('proxy://'.length);
    final payload = base64Encode(
      utf8.encode(
        JsonUtils.encode({'source': source, 'param': proxyParam(rest)}),
      ),
    ).replaceAll('+', '-').replaceAll('/', '_');
    return '$base/pyproxy?d=$payload';
  }

  /// proxy:// rest → localProxy 参数：含 = 时按 & 切键值对并
  /// URI 解码，否则整个 rest 当 url（与网关 _pyProxyParam 同
  /// 口径，蜘蛛 localProxy 读到的是一样的 map）。
  static Object proxyParam(String rest) {
    if (rest.contains('=')) {
      final map = <String, String>{};
      for (final part in rest.split('&')) {
        final eq = part.indexOf('=');
        if (eq > 0) {
          map[Uri.decodeComponent(part.substring(0, eq))] =
              Uri.decodeComponent(part.substring(eq + 1));
        }
      }
      if (map.isNotEmpty) return map;
    }
    return {'url': rest};
  }
}
