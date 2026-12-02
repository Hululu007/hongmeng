/// 源内容查询工具（只读，docs/agent/MCP-CAPABILITY-DESIGN.md §三）。
///
/// 这一组是「AI 把某个源当作数据库来用」的全部入口：列表 / 分类 / 筛选
/// 元数据 / 详情选集 / 搜索 / 播放解析 / 源内动作 / 聚合搜索。全部经
/// `T4Client` 分派，与 UI 同一条链路（http / qjs / py / drpy3 / cms 无差别）。
library;

import 'dart:convert' show utf8;
import 'dart:io';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/fxp_plugin/fxp_package.dart';
import 'package:ds_player/services/py_plugin/py_source_store.dart';
import 'package:ds_player/services/t4/play_resolver.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/site/source_kind_detector.dart';
import 'package:ds_player/services/t4/t4_client.dart';
import 'package:ds_player/services/gateway/mcp_tools/mcp_shared.dart';

/// 源查询工具表（顺序即 tools/list 顺序）
final List<McpToolDef> sourceQueryTools = [
  McpToolDef(
    name: 'list_sites',
    title: '列出规则源',
    desc: '列出当前配置的规则源（key/name/协议类型/是否启用/筛选能力）。'
        '默认只列启用中的源（切源/查询可达范围）；includeDisabled=true '
        '连禁用源一起列（管理场景）',
    inputSchema: mcpSchema(const {
      'includeDisabled': {
        'type': 'boolean',
        'description': 'true = 连禁用源一起列（默认 false）',
      },
    }),
    execute: (args, {onProgress}) => mcpJson(() async {
      final all = SiteController.to.sites;
      final includeDisabled = args['includeDisabled'] == true ||
          args['includeDisabled']?.toString() == 'true';
      final list = includeDisabled
          ? all
          : SiteController.to.activeSites.toList();
      final sites = list
          .map((s) => {
                'key': s.key,
                'name': s.name,
                'sourceType': s.sourceType,
                'enabled': !SiteController.to.isSiteDisabled(s.key),
                'searchable': s.canSearch,
                'filterable': s.hasFilter,
                // Web 源专属：切过去是否自动进全屏（2026-10-19）
                if (s.isWeb)
                  'webFullscreenDefault':
                      SiteController.to.isWebFullscreenDefault(s.key),
                if (s.category.isNotEmpty) 'category': s.category,
                if (s.fromProfile != null) 'fromProfile': s.fromProfile,
                if (s.api.isNotEmpty) 'api': s.api,
              })
          .toList();
      return {
        'count': sites.length,
        'total': all.length,
        'current': SiteController.to.current.value?.key,
        'sites': sites,
      };
    }),
  ),
  McpToolDef(
    name: 'site_home',
    title: '源首页',
    desc: '获取源首页：分类列表 + **筛选元数据 filters**（key=分类 tid，'
        '值=该分类的筛选组与选项）+ 推荐列表。做「按年份/地区/类型筛选」'
        '前先调本工具或 site_filters 拿可选项',
    inputSchema: mcpSchema(const {
      'siteKey': {'type': 'string', 'description': '源 key（list_sites）'},
    }, required: ['siteKey']),
    execute: (args, {onProgress}) => mcpJson(() async {
      final r = await mcpClientOf(args).home();
      return {
        'classes': categoryListJson(r?.classes ?? const []),
        'filters': filtersJson(r?.filters ?? const {}),
        'filterClassCount': r?.filters.length ?? 0,
        'list': vodListJson(r?.list ?? const []),
      };
    }),
  ),
  McpToolDef(
    name: 'site_filters',
    title: '源筛选元数据',
    desc: '读取某个源的筛选分类（分类 tid → 筛选组 → 选项）。tid 省略 = '
        '返回全部分类的筛选表；给 tid 则只返回该分类（含 found 标记）。'
        '选项里的 value 就是 site_category 的 ext 参数取值',
    inputSchema: mcpSchema(const {
      'siteKey': {'type': 'string', 'description': '源 key'},
      'tid': {
        'type': 'string',
        'description': '分类 type_id（省略 = 全部；空串 = 推荐流）',
      },
    }, required: ['siteKey']),
    execute: (args, {onProgress}) => mcpJson(() async {
      final client = mcpClientOf(args);
      final tid = args['tid']?.toString();
      final home = await client.home();
      final filters = home?.filters ?? const <String, List<T4FilterGroup>>{};
      if (tid == null) {
        return {
          'siteKey': args['siteKey'],
          'filters': filtersJson(filters),
          'classes': categoryListJson(home?.classes ?? const []),
        };
      }
      final groups = filters[tid] ?? const <T4FilterGroup>[];
      return {
        'siteKey': args['siteKey'],
        'tid': tid,
        'found': filters.containsKey(tid),
        'groups': filtersJson({tid: groups})[tid],
      };
    }),
  ),
  McpToolDef(
    name: 'site_category',
    title: '源分类列表',
    desc: '按分类取分页列表。ext = 筛选参数（键值对，键与取值来自 '
        'site_filters 的组 key / 选项 value；如 {"year":"2024"}）。'
        'tid 空串 = 推荐流（部分源支持）',
    inputSchema: mcpSchema(const {
      'siteKey': {'type': 'string', 'description': '源 key'},
      'tid': {'type': 'string', 'description': '分类 type_id（空串=推荐）'},
      'pg': {'type': 'string', 'description': '页码，从 1 开始'},
      'ext': {
        'type': 'object',
        'description': '筛选参数键值对（可选，如 {"year":"2024","area":"大陆"}）',
      },
    }, required: ['siteKey', 'tid']),
    execute: (args, {onProgress}) => mcpJson(() async {
      final rawExt = args['ext'];
      final ext = <String, String>{};
      if (rawExt is Map) {
        rawExt.forEach((k, v) {
          if (v != null) ext[k.toString()] = v.toString();
        });
      }
      final page = await mcpClientOf(args).category(
        tid: args['tid']?.toString() ?? '',
        pg: int.tryParse(args['pg']?.toString() ?? '') ?? 1,
        ext: ext,
      );
      return {
        'page': page.page,
        'hasNext': page.hasNext,
        'count': page.list.length,
        if (ext.isNotEmpty) 'ext': ext,
        'list': vodListJson(page.list),
      };
    }),
  ),
  McpToolDef(
    name: 'site_detail',
    title: '影片详情与选集',
    desc: '获取影片详情：基础字段 + **解析后的线路/选集（lines，含每集 URL）**'
        '——AI 可直接拿到第 N 集的播放地址交给 site_play。includeRaw=true '
        '额外返回源原始 play_from/play_url 串',
    inputSchema: mcpSchema(const {
      'siteKey': {'type': 'string', 'description': '源 key'},
      'vodId': {'type': 'string', 'description': '影片 id'},
      'includeRaw': {
        'type': 'boolean',
        'description': 'true = 附带原始 play_from/play_url（默认 false）',
      },
    }, required: ['siteKey', 'vodId']),
    execute: (args, {onProgress}) => mcpJson(() async {
      final vod = await mcpClientOf(args)
          .detail(args['vodId']?.toString() ?? '');
      if (vod == null) return '未找到影片';
      final includeRaw = args['includeRaw'] == true ||
          args['includeRaw']?.toString() == 'true';
      return {
        'vod_id': vod.vodId,
        'vod_name': vod.vodName,
        'vod_pic': vod.vodPic,
        'vod_remarks': vod.vodRemarks,
        'vod_content': vod.content,
        'vod_year': vod.year,
        'vod_area': vod.area,
        'vod_class': vod.vodClass,
        'vod_actor': vod.actor,
        'vod_director': vod.director,
        'vod_score': vod.score,
        'lines': linesJson(vod.lines),
        'lineCount': vod.lines.length,
        if (includeRaw) 'play_from': vod.playFrom,
        if (includeRaw) 'play_url': vod.playUrl,
      };
    }),
  ),
  McpToolDef(
    name: 'site_search',
    title: '源内搜索',
    desc: '在单个源内搜索（分页）',
    inputSchema: mcpSchema(const {
      'siteKey': {'type': 'string', 'description': '源 key'},
      'wd': {'type': 'string', 'description': '关键词'},
      'pg': {'type': 'string', 'description': '页码，从 1 开始'},
    }, required: ['siteKey', 'wd']),
    execute: (args, {onProgress}) => mcpJson(() async {
      final page = await mcpClientOf(args).search(
        args['wd']?.toString() ?? '',
        pg: int.tryParse(args['pg']?.toString() ?? '') ?? 1,
      );
      return {
        'page': page.page,
        'hasNext': page.hasNext,
        'count': page.list.length,
        'list': vodListJson(page.list),
      };
    }),
  ),
  McpToolDef(
    name: 'site_search_all',
    title: '跨源聚合搜索',
    desc: '在全部可搜索的启用源上并发搜索同一关键词，按源分组返回'
        '（每源 limit 条、perSiteTimeoutSec 超时）。budgetSec 时间预算内'
        '没收完的源标记 notSwept（不阻塞响应）。「全网找这部片」用这个，'
        '单源精搜用 site_search',
    inputSchema: mcpSchema(const {
      'wd': {'type': 'string', 'description': '关键词'},
      'limit': {'type': 'number', 'description': '每源返回条数（默认 10，上限 50）'},
      'concurrency': {'type': 'number', 'description': '并发源数（默认 4，上限 8）'},
      'perSiteTimeoutSec': {
        'type': 'number',
        'description': '单源超时秒（默认 12，上限 60）',
      },
      'budgetSec': {
        'type': 'number',
        'description': '总时间预算秒（默认 22，上限 28）——超预算的源不搜',
      },
      'siteKeys': {
        'type': 'array',
        'description': '限定源 key 列表（省略 = 全部可搜索源）',
      },
    }, required: ['wd']),
    execute: (args, {onProgress}) => mcpJson(() async {
      final wd = args['wd']?.toString() ?? '';
      if (wd.trim().isEmpty) throw StateError('wd 不能为空');
      final limit = (int.tryParse('${args['limit']}') ?? 10).clamp(1, 50);
      final concurrency =
          (int.tryParse('${args['concurrency']}') ?? 4).clamp(1, 8);
      final timeoutSec =
          (int.tryParse('${args['perSiteTimeoutSec']}') ?? 12).clamp(1, 60);
      final budgetSec =
          (int.tryParse('${args['budgetSec']}') ?? 22).clamp(2, 28);
      final only = args['siteKeys'] is List
          ? {for (final k in args['siteKeys'] as List) k.toString()}
          : null;
      final sites = SiteController.to.activeSites
          .where((s) => s.canSearch && !s.isWeb)
          .where((s) => only == null || only.contains(s.key))
          .toList();
      final started = DateTime.now();
      final deadline = started.add(Duration(seconds: budgetSec));
      var swept = 0;
      final skipped = <String>[];
      final rows = await mapPool<T4Site, Map<String, dynamic>>(
        sites,
        (s) async {
          // 预算守卫：过了截止时间的源直接标未搜（不排队空等）
          if (DateTime.now().isAfter(deadline)) {
            skipped.add(s.key);
            return {'siteKey': s.key, 'siteName': s.name, 'notSwept': true};
          }
          swept++;
          try {
            final page = await T4Client(s).search(wd).timeout(
                  Duration(seconds: timeoutSec),
                );
            return {
              'siteKey': s.key,
              'siteName': s.name,
              'sourceType': s.sourceType,
              'page': page.page,
              'hasNext': page.hasNext,
              'count': page.list.length,
              'list': vodListJson(page.list.take(limit).toList()),
            };
          } catch (e) {
            return {
              'siteKey': s.key,
              'siteName': s.name,
              'error': '$e',
            };
          }
        },
        concurrency: concurrency,
      );
      rows.sort((a, b) => ('${b['count'] ?? 0}')
          .compareTo('${a['count'] ?? 0}'));
      final ok = rows.where((r) => r['error'] == null && r['notSwept'] != true)
          .length;
      return {
        'wd': wd,
        'siteCount': sites.length,
        'sweptCount': swept,
        'okCount': ok,
        'notSwept': skipped,
        'costMs': DateTime.now().difference(started).inMilliseconds,
        'results': rows,
      };
    }),
  ),
  McpToolDef(
    name: 'site_play',
    title: '播放解析',
    desc: '解析某一集的播放地址（验证播放链路）。默认走完整 PlayResolver '
        '（直链/解析/嗅探/阅读协议全判定），返回结构化结果 type/url/'
        'qualities/headers/subs 等；raw=true 则只回源 play 接口原始 JSON',
    inputSchema: mcpSchema(const {
      'siteKey': {'type': 'string', 'description': '源 key'},
      'playUrl': {'type': 'string', 'description': '集 URL（site_detail 的 lines）'},
      'flag': {'type': 'string', 'description': '线路 flag（可空）'},
      'raw': {
        'type': 'boolean',
        'description': 'true = 只返回源 play 原始响应（默认 false=完整解析）',
      },
    }, required: ['siteKey', 'playUrl']),
    execute: (args, {onProgress}) => mcpJson(() async {
      final client = mcpClientOf(args);
      final playUrl = args['playUrl']?.toString() ?? '';
      final flag = args['flag']?.toString() ?? '';
      final raw = args['raw'] == true || args['raw']?.toString() == 'true';
      if (raw) {
        return await client.playRaw(playUrl: playUrl, flag: flag) ??
            '播放解析无结果';
      }
      final r = await PlayResolver(client).resolve(
        playUrl: playUrl,
        flag: flag,
      );
      return {
        'type': r.type.name,
        'url': r.url,
        'qualities': [
          for (final q in r.qualities) {'name': q.name, 'url': q.url},
        ],
        'headers': r.headers,
        'danmakuUrl': r.danmakuUrl,
        'parseUrl': r.parseUrl,
        'rawUrl': r.rawUrl,
        'musicHint': r.musicHint,
        'hasLrc': r.lrc.isNotEmpty,
        'pic': r.pic,
        'subs': [
          for (final s in r.subs)
            {'name': s.name, 'url': s.url, 'lang': s.lang, 'format': s.format},
        ],
      };
    }),
  ),
  McpToolDef(
    name: 'site_ping',
    title: '源测活',
    desc: '单源测活（不走检测页）：返回是否可用与耗时。批量检测用 site_check',
    inputSchema: mcpSchema(const {
      'siteKey': {'type': 'string', 'description': '源 key'},
    }, required: ['siteKey']),
    execute: (args, {onProgress}) => mcpJson(() async {
      final sw = Stopwatch()..start();
      final ok = await mcpClientOf(args).ping();
      sw.stop();
      return {
        'siteKey': args['siteKey'],
        'ok': ok,
        'costMs': sw.elapsedMilliseconds,
      };
    }),
  ),
  McpToolDef(
    name: 'site_action',
    title: '源内动作',
    desc: '直驱源的 action 通道（ac=action / 各引擎 action）：如登录、签到、'
        '设置项等源自定义动作。返回源原始响应（可能是 JSON 或纯文本）',
    inputSchema: mcpSchema(const {
      'siteKey': {'type': 'string', 'description': '源 key'},
      'action': {'type': 'string', 'description': '动作名'},
      'value': {'type': 'string', 'description': '动作参数（可空）'},
    }, required: ['siteKey', 'action']),
    execute: (args, {onProgress}) => mcpJson(() async {
      final r = await mcpClientOf(args).action(
        action: args['action']?.toString() ?? '',
        value: args['value']?.toString() ?? '',
      );
      return r ?? '动作无返回';
    }),
  ),
  McpToolDef(
    name: 'site_custom_list',
    title: '自定义列表',
    desc: 'GET 一个 cr/演员跳转类列表地址（源 host 相对路径或绝对 URL），'
        '返回分页列表。处理详情页里的「演员/系列」类特殊链接',
    inputSchema: mcpSchema(const {
      'siteKey': {'type': 'string', 'description': '源 key（决定相对路径基座）'},
      'id': {'type': 'string', 'description': '相对路径或绝对 URL'},
      'pg': {'type': 'number', 'description': '页码，从 1 开始'},
    }, required: ['siteKey', 'id']),
    execute: (args, {onProgress}) => mcpJson(() async {
      final page = await mcpClientOf(args).customList(
        args['id']?.toString() ?? '',
        pg: int.tryParse('${args['pg']}') ?? 1,
      );
      return {
        'page': page.page,
        'hasNext': page.hasNext,
        'count': page.list.length,
        'list': vodListJson(page.list),
      };
    }),
  ),
  McpToolDef(
    name: 'detect_source_kind',
    title: '识别站点爬虫种类',
    desc: '智能识别一个源/文件/网址是什么爬虫（源种×内容区双维，'
        'SourceKindDetector 内容嗅探，不靠扩展名/名签猜）：'
        'siteKey=已装站条目（本地 py 源带文件内容互验，在线站顺带'
        '实探站点系统，结论落账供一键修复分道消费）；path=本地源'
        '文件或 FXPK 插件包路径（包形态逐站行识别）；url=网址实探'
        '站点系统指纹（MacCMS 等）。写源/修源前先认种再分道：影视'
        '按影视爬虫、听书是听书、海阔是海阔。返回 engine/zone/'
        'siteSystem/confidence/evidence/conflicts/excluded，'
        'confidence<0.6 = 未识别（看 excluded 已排除项）。',
    inputSchema: mcpSchema(const {
      'siteKey': {
        'type': 'string',
        'description': '已装站 key（list_sites 查）',
      },
      'path': {
        'type': 'string',
        'description': '本地源文件/插件包路径',
      },
      'url': {
        'type': 'string',
        'description': '网址（实探站点系统指纹）',
      },
    }),
    execute: (args, {onProgress}) => mcpJson(() async {
      final siteKey = args['siteKey']?.toString() ?? '';
      final path = args['path']?.toString() ?? '';
      final url = args['url']?.toString() ?? '';
      if (siteKey.isNotEmpty) {
        final site = SiteController.to.byKey(siteKey);
        if (site == null) return {'error': '站不存在：$siteKey'};
        String? content;
        if (site.key.startsWith(PySourceStore.localKeyPrefix)) {
          try {
            final f = File(PySourceStore.localSourcePath(site.key));
            if (await f.exists()) {
              final bytes = await f.readAsBytes();
              final cap = bytes.length > 512 * 1024
                  ? bytes.sublist(0, 512 * 1024)
                  : bytes;
              content = utf8.decode(cap, allowMalformed: true);
            }
          } catch (_) {
            // 读不到内容退化为纯声明识别（置信度由识别器自降）
          }
        }
        var d = SourceKindDetector.detectForSite(site, fileContent: content);
        final api = site.api.trim();
        if (api.startsWith('http') && d.siteSystem == null) {
          final probe = await SiteSystemProbe.probe(api);
          d = SiteSystemProbe.mergeSystem(d, probe);
        }
        SiteController.to.recordDetectedKind(site.key, d.toJson());
        return d.toJson();
      }
      if (path.isNotEmpty) {
        final f = File(path);
        if (!await f.exists()) return {'error': '文件不存在：$path'};
        final bytes = await f.readAsBytes();
        final name = path.split('/').last;
        final isFxp = bytes.length >= 4 &&
            bytes[0] == fxpMagic[0] &&
            bytes[1] == fxpMagic[1] &&
            bytes[2] == fxpMagic[2] &&
            bytes[3] == fxpMagic[3];
        if (isFxp) {
          return {
            'package': SourceKindDetector.detectFromBytes(
              name: name,
              bytes: bytes,
            ).toJson(),
            'stations': SourceKindDetector.detectFxpStations(bytes)
                .map((e) => e.toJson())
                .toList(),
          };
        }
        return SourceKindDetector.detectFromBytes(name: name, bytes: bytes)
            .toJson();
      }
      if (url.isNotEmpty) {
        final probe = await SiteSystemProbe.probe(url);
        return {
          'url': url,
          'siteSystem': probe.system,
          'format': probe.format,
          'confidence': probe.confidence,
          'evidence': probe.evidence,
        };
      }
      return {'error': 'siteKey / path / url 至少给一个'};
    }),
  ),
];
