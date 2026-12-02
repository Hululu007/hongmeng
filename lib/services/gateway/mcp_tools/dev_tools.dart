/// 源开发工具（docs/agent/MCP-CAPABILITY-DESIGN.md §九）。
///
/// 「写源 → 试跑 → 落盘 → 入库」闭环：spider 源树读写 + 任意 drpy3 源草稿
/// 直跑 + JS 求值通道。后来者扩展新引擎（如新的 JS 运行时）时，按同样
/// 形态在这里加 `xxx_run` 工具即可，无需改协议层。
library;

import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';

import 'package:ds_player/pages/lab/lab_sniff_page.dart'
    show LabSniffPageArgs;
import 'package:ds_player/pages/sniff/sniff_runner.dart' show SniffRunner;
import 'package:ds_player/router/app_pages.dart' show Routes;
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/drpy3/drpy3_service.dart';
import 'package:ds_player/services/gateway/mcp_jobs.dart';
import 'package:ds_player/services/gateway/mcp_tools/mcp_shared.dart';
import 'package:ds_player/services/gateway/mcp_tools/source_structure_check.dart';
import 'package:ds_player/services/py_plugin/py_source_store.dart';
import 'package:ds_player/services/site/site_checker.dart'
    show engineUnavailableReason;
import 'package:ds_player/services/t4/t4_client.dart';
import 'package:ds_player/services/qjs_plugin/qjs_engine_ipc.dart';
import 'package:ds_player/services/qjs_plugin/qjs_runner_pool.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/pages/web/web_host_controller.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:get/get.dart';

/// spider 相对路径 → 本地源同步种类（write_source/delete_source 写后
/// 分发用，与 local_sources_sync 工具的 kind 口径一致）。不在表内的
/// 路径（源树根散文件等）返回 null＝不触发同步。
String? sourceSyncKindForPath(String path) {
  final p = path.replaceAll('\\', '/');
  if (p.startsWith('dr3/')) return 'dr3';
  if (p.startsWith('dr2/')) return 'dr2';
  if (p.startsWith('js/')) return 'qjs';
  if (p.startsWith('hipy/')) return 'py';
  if (p.startsWith('html/')) return 'web';
  return null;
}

/// 写/删源文件后的入库同步：按路径种类调 SiteController 对应扫描，
/// 让改好的源免重装、免重启直接生效。py 走 force 跳过 15s 节流（刚
/// 写完的文件必须立刻重登记；引擎侧另有 mtime 指纹重载兜底）。qjs
/// 另逐出该源 worker——syncQjsLocalSources 只刷站行，worker 内的
/// 模块/字节码缓存不失效，不逐出则改完的 JS 下次调用仍跑旧码（与
/// drpy3 的 Drpy3SpiderClient.invalidate 同理）。**dr2 同病同治**：
/// dr2 本地源实际走 QJS 引擎（dr2local_ 前缀站行、引擎是 qjs-online
/// 底子），syncDr2LocalSources 同样只刷站行——写后按 dr2local_<stem>
/// 逐出 worker，与 qjs 的 local_js_<stem> 同口径（2026-12-02 单核
/// 对齐，此前 dr2 写后不逐出是缺口）。返回是否同步成功。
Future<bool> syncLocalSourceAfterWrite(String path) async {
  final kind = sourceSyncKindForPath(path);
  if (kind == null || !Get.isRegistered<SiteController>()) return false;
  try {
    final c = SiteController.to;
    if (kind == 'dr3') {
      await c.syncDrpy3LocalSources();
    } else if (kind == 'dr2') {
      await c.syncDr2LocalSources();
      _unloadQjsWorkerForPath(path, keyPrefix: 'dr2local_');
    } else if (kind == 'qjs') {
      await c.syncQjsLocalSources();
      _unloadQjsWorkerForPath(path);
    } else if (kind == 'py') {
      await c.syncPyLocalSources(force: true);
    } else if (kind == 'web') {
      await c.syncWebLocalSources();
    }
    return true;
  } catch (_) {
    return false;
  }
}

/// 逐出某本地 JS 源的 worker（键规则与各 SourceStore 一致：
/// qjs = local_js_<stem>（QjsSourceStore）、dr2 = dr2local_<stem>
/// （Dr2SourceStore.localKeyPrefix），stem 均为文件名去 .js 后缀）。
/// 无 worker 时为空操作。
void _unloadQjsWorkerForPath(String path, {String keyPrefix = 'local_js_'}) {
  try {
    var stem = path.replaceAll('\\', '/').split('/').last;
    if (stem.toLowerCase().endsWith('.js')) {
      stem = stem.substring(0, stem.length - 3);
    }
    final key = '$keyPrefix$stem';
    if (QjsBackend.useIpc && !QjsBackend.ipcUnavailable) {
      QjsIpcSession.instance.unload(key);
    } else {
      QjsRunnerPool.instance.unload(key);
    }
  } catch (_) {}
}

/// 源开发工具表
final List<McpToolDef> devTools = [
  McpToolDef(
    name: 'read_source',
    title: '读本地源文件',
    desc: '读本地源目录（/storage/emulated/0/dsplayer/spider/ 下 dr3/dr2/js/'
        'hipy/html 各引擎源）。不带 path=递归列出全部源文件（相对路径+'
        '字节数）；带 path=读该文件全文',
    inputSchema: mcpSchema(const {
      'path': {'type': 'string', 'description': 'spider 相对路径（如 dr3/x.js）'},
    }),
    execute: (args, {onProgress}) => mcpJson(() async {
      final rel = args['path']?.toString();
      if (rel == null || rel.isEmpty) {
        return {'root': McpSourcePaths.root, 'files': McpSourcePaths.listFiles()};
      }
      final f = File(McpSourcePaths.resolve(rel));
      if (!f.existsSync()) throw StateError('文件不存在: $rel');
      return {'path': rel, 'bytes': f.lengthSync(), 'content': f.readAsStringSync()};
    }),
  ),
  McpToolDef(
    name: 'write_source',
    title: '写本地源文件',
    desc: '写入/更新本地源文件（spider 树内，如 dr3/我的源.js）。写后按'
        '目录种类自动扫描入库（dr3/dr2/js/hipy/html 全种类）——壳子'
        '「设置-源管理」立即可见、免重装免重启（懒装载：切到该源才真正'
        '加载；js/dr2 另逐出旧 worker、py 引擎按文件指纹重载，改完即'
        '生效）。validate=true 时先按源种分道做结构预检（影视/听书各'
        '自的查法，zone 指定走哪道），不过检给中文原因、不落盘。'
        '返回 {written, bytes, siteSynced, syncKind[, structure]}',
    inputSchema: mcpSchema(const {
      'path': {'type': 'string', 'description': 'spider 相对路径'},
      'content': {'type': 'string', 'description': '文件全文'},
      'validate': {
        'type': 'boolean',
        'description': 'true=写前按源种做结构预检，不过检不落盘（默认 false）',
      },
      'zone': {
        'type': 'string',
        'description': '预检分道：video（影视）/audio（听书）；省略按文件头与文件名推断',
      },
    }, required: ['path', 'content']),
    control: true,
    destructive: false,
    idempotent: false,
    execute: (args, {onProgress}) => mcpJson(() async {
      final path = args['path']?.toString() ?? '';
      final content = args['content']?.toString() ?? '';
      SourceStructureResult? structure;
      if (args['validate'] == true ||
          args['validate']?.toString() == 'true') {
        structure = validateSpiderFile(
          path: path,
          content: content,
          zone: args['zone']?.toString(),
        );
        if (!structure.ok) {
          throw StateError('结构预检不过（${structure.kind}）：'
              '${structure.problems.join('；')}——未落盘，先修结构再写');
        }
      }
      final f = File(McpSourcePaths.resolve(path));
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(content, flush: true);
      final synced = await syncLocalSourceAfterWrite(path);
      return {
        'written': f.path,
        'bytes': content.length,
        'siteSynced': synced,
        'syncKind': sourceSyncKindForPath(path),
        if (structure != null) 'structure': structure.toJson(),
      };
    }),
  ),
  McpToolDef(
    name: 'delete_source',
    title: '删本地源文件',
    desc: '删除 spider 源树内的一个源文件（仅文件，不递归目录）。'
        '**直接删除不进回收站，不可恢复**。删除后按目录种类自动扫描'
        '入库（dr3/dr2/js/hipy/html 全种类）',
    inputSchema: mcpSchema(const {
      'path': {'type': 'string', 'description': 'spider 相对路径'},
    }, required: ['path']),
    control: true,
    destructive: true,
    execute: (args, {onProgress}) => mcpJson(() async {
      final path = args['path']?.toString() ?? '';
      final f = File(McpSourcePaths.resolve(path));
      if (!f.existsSync()) throw StateError('文件不存在: $path');
      f.deleteSync();
      final synced = await syncLocalSourceAfterWrite(path);
      return {
        'deleted': f.path,
        'siteSynced': synced,
        'syncKind': sourceSyncKindForPath(path),
      };
    }),
  ),
  McpToolDef(
    name: 'dr3_run',
    title: 'drpy3 源试跑',
    desc: '试跑一个 drpy3 源的指定环节（无需导入壳子）——源开发调试核心工具。'
        'source=源代码全文（草稿直跑）或 path=spider 树内已存在文件（源内相对'
        '资产按其目录解析）。method ∈ home/homeVod/category/search/detail/'
        'play/action；不传 args 用缺省参数（home=[]，category=["1",1,false,'
        '{}]，search=["测试",false,1]，detail=[""]，play=["","",[]]）。'
        '返回结果 JSON（超 8KB 截断）。⚠️ 与播放页共用单例引擎，被占用时排队',
    inputSchema: mcpSchema(const {
      'method': {'type': 'string', 'description': 'home/homeVod/category/search/detail/play/action'},
      'source': {'type': 'string', 'description': '源代码全文（与 path 二选一）'},
      'path': {'type': 'string', 'description': 'spider 相对路径（与 source 二选一）'},
      'args': {'type': 'array', 'description': '覆盖缺省参数（可选）'},
    }, required: ['method']),
    execute: (args, {onProgress}) => mcpJson(() async {
      final method = args['method']?.toString() ?? 'home';
      const defaults = <String, List<dynamic>>{
        'home': [],
        'homeVod': [],
        'category': ['1', 1, false, {}],
        'search': ['测试', false, 1],
        'detail': [''],
        'play': ['', '', <dynamic>[]],
        'action': [''],
      };
      if (!defaults.containsKey(method)) {
        throw StateError(
            '不支持的 method: $method（${defaults.keys.join('/')}）');
      }
      final srcArg = args['source']?.toString();
      final pathArg = args['path']?.toString();
      String code;
      String? localDir;
      if (srcArg != null && srcArg.isNotEmpty) {
        code = srcArg;
      } else if (pathArg != null && pathArg.isNotEmpty) {
        final f = File(McpSourcePaths.resolve(pathArg));
        if (!f.existsSync()) throw StateError('文件不存在: $pathArg');
        code = f.readAsStringSync();
        localDir = f.parent.path;
      } else {
        throw StateError('source 与 path 至少提供一个');
      }
      final av = await Drpy3Service.availability();
      if (!av.usable) throw StateError(av.reason ?? 'drpy3 引擎不可用');
      const key = 'agent_dr3_run'; // 固定隔离 key：反复覆盖不影响业务源
      final callArgs = args['args'] is List
          ? (args['args'] as List).toList()
          : defaults[method]!;
      // 引擎被播放页占用时排队可达 60s：软作业兜窗，超 20s 回 jobId 不丢结果
      return runWithJobSoft(
        kind: 'dr3_run',
        label: 'dr3 $method',
        body: () async {
          await Drpy3Service.loadSource(code, key, localDir: localDir);
          // action 钩子返回 toast 字符串（非 Map 契约）→ callDynamic
          final r = method == 'action'
              ? await Drpy3Service.callDynamic(key, method, callArgs)
              : await Drpy3Service.call(key, method, callArgs);
          var json = jsonEncode(r);
          if (json.length > 8192) {
            json = '${json.substring(0, 8192)}…（截断，总长 ${json.length} 字符）';
          }
          return {'ok': true, 'method': method, 'result': json};
        },
      );
    }),
  ),
  McpToolDef(
    name: 'py_run',
    title: 'py 源草稿试跑',
    desc: '把未入库的 py 草稿直接试跑（不进站点表、不落 spider 树）——'
        '草稿落引擎缓存目录、以外部路径登记装载，跑完注销+逐出+删文件。'
        '试跑前先按影视/听书道做结构预检（zone 指定走哪道），不过检'
        '直接给中文原因。method ∈ home/category/detail/search/play：'
        '不给参数时自动链式取数（category 取 home 第一分类、detail '
        '取分类第一条、play 取详情第一集），args 可显式给 tid/vodId/'
        'wd/pg/playUrl/flag。返回逐环节结果 JSON（超 8KB 截断）。'
        '跑通后再用 write_source 落盘入库。⚠️ 需要 py 引擎（市场'
        '「环境」装 Python 引擎），未装时给中文原因',
    inputSchema: mcpSchema(const {
      'method': {
        'type': 'string',
        'description': 'home/category/detail/search/play',
      },
      'source': {'type': 'string', 'description': 'py 草稿全文（与 path 二选一）'},
      'path': {'type': 'string', 'description': 'spider 相对路径（与 source 二选一）'},
      'zone': {
        'type': 'string',
        'description': '预检分道：video（影视，默认）/audio（听书）',
      },
      'args': {
        'type': 'object',
        'description': 'tid/vodId/wd/pg/playUrl/flag（可选，省略走链式取数）',
      },
    }, required: ['method']),
    control: true,
    idempotent: false,
    execute: (args, {onProgress}) => mcpJson(() async {
      final method = args['method']?.toString() ?? 'home';
      const methods = ['home', 'category', 'detail', 'search', 'play'];
      if (!methods.contains(method)) {
        throw StateError('不支持的 method: $method（${methods.join('/')}）');
      }
      final srcArg = args['source']?.toString();
      final pathArg = args['path']?.toString();
      String code;
      var fakePath = 'hipy/agent_draft.py';
      if (srcArg != null && srcArg.isNotEmpty) {
        code = srcArg;
      } else if (pathArg != null && pathArg.isNotEmpty) {
        final f = File(McpSourcePaths.resolve(pathArg));
        if (!f.existsSync()) throw StateError('文件不存在: $pathArg');
        code = f.readAsStringSync();
        fakePath = pathArg;
      } else {
        throw StateError('source 与 path 至少提供一个');
      }
      final check = validateSpiderFile(
        path: fakePath,
        content: code,
        zone: args['zone']?.toString(),
      );
      if (!check.ok) {
        throw StateError('草稿结构预检不过（${check.kind}）：'
            '${check.problems.join('；')}');
      }
      final a = args['args'] is Map ? args['args'] as Map : const {};
      String argOf(String k) => a[k]?.toString() ?? '';
      // 引擎装载/调用可排队：软作业兜窗，超 20s 回 jobId 不丢结果
      return runWithJobSoft(
        kind: 'py_run',
        label: 'py $method',
        body: () async {
          final dir = await PySourceStore.cacheDir();
          final draftFile = File('${dir.path}/agent_draft.py');
          await draftFile.writeAsString(code, flush: true);
          final site = PySourceStore.siteFromLocalFile('agent_draft.py');
          final unavailable = await engineUnavailableReason(site);
          if (unavailable != null) {
            try {
              await draftFile.delete();
            } catch (_) {}
            throw StateError(unavailable);
          }
          PySourceStore.registerExternalLocalPaths({site.key: draftFile.path});
          final client = T4Client(site);
          try {
            Future<T4Vod?> detailOf() async {
              final vodId = argOf('vodId');
              if (vodId.isNotEmpty) return client.detail(vodId);
              final home = await client.home();
              final tid = home?.classes
                      .where((c) => c.typeId.isNotEmpty)
                      .firstOrNull
                      ?.typeId ??
                  '';
              if (tid.isEmpty) return null;
              final page = await client.category(tid: tid, pg: 1);
              final first = page.list
                  .where((v) => v.isValid && v.vodId.isNotEmpty)
                  .firstOrNull;
              if (first == null) return null;
              return client.detail(first.vodId);
            }

            Object? result;
            switch (method) {
              case 'home':
                final h = await client.home();
                result = {
                  'classes':
                      h == null ? [] : categoryListJson(h.classes),
                  'filters': h == null ? {} : filtersJson(h.filters),
                  'list': h == null ? [] : vodListJson(h.list),
                };
              case 'category':
                var tid = argOf('tid');
                if (tid.isEmpty) {
                  final h = await client.home();
                  tid = h?.classes
                          .where((c) => c.typeId.isNotEmpty)
                          .firstOrNull
                          ?.typeId ??
                      '';
                }
                if (tid.isEmpty) {
                  throw StateError('拿不到分类 id（home 无分类且未给 tid）');
                }
                final page = await client.category(
                    tid: tid, pg: int.tryParse(argOf('pg')) ?? 1);
                result = {'tid': tid, 'list': vodListJson(page.list)};
              case 'detail':
                final vod = await detailOf();
                if (vod == null) {
                  throw StateError('详情为空（链式取数没拿到条目）');
                }
                result = {
                  'vod_id': vod.vodId,
                  'vod_name': vod.vodName,
                  'lines': linesJson(vod.lines),
                };
              case 'search':
                final wd = argOf('wd').isEmpty ? '测试' : argOf('wd');
                final page = await client.search(wd,
                    pg: int.tryParse(argOf('pg')) ?? 1);
                result = {'wd': wd, 'list': vodListJson(page.list)};
              case 'play':
                var playUrl = argOf('playUrl');
                var flag = argOf('flag');
                if (playUrl.isEmpty) {
                  final vod = await detailOf();
                  final line = vod?.lines.firstOrNull;
                  final ep = line?.episodes.firstOrNull;
                  if (line == null || ep == null) {
                    throw StateError('详情里没有可播集（且未给 playUrl）');
                  }
                  flag = line.name;
                  playUrl = ep.url;
                }
                final raw =
                    await client.playRaw(playUrl: playUrl, flag: flag);
                result = {
                  'flag': flag,
                  'playUrl': playUrl,
                  'raw': raw,
                  'hasUrl': raw?['url']?.toString().isNotEmpty ?? false,
                };
            }
            var json = jsonEncode(result);
            if (json.length > 8192) {
              json = '${json.substring(0, 8192)}…（截断，总长 ${json.length} 字符）';
            }
            return {
              'ok': true,
              'method': method,
              'structure': check.toJson(),
              'result': json,
            };
          } finally {
            try {
              await PySourceStore.evictInstanceOnce(site);
            } catch (_) {}
            PySourceStore.unregisterExternalLocalPaths([site.key]);
            try {
              await draftFile.delete();
            } catch (_) {}
          }
        },
      );
    }),
  ),
  McpToolDef(
    name: 'sniff_url',
    title: '嗅探网页直链',
    desc: '对任意网页做直链嗅探（壳子浏览器内核，等价于实验室「嗅探测试」）。'
        '**两级策略**：mode=auto（默认）先跑后台嗅探（屏外 WebView，用户完全'
        '无感、看不到界面），抓不到再升级到前台嗅探（WebView 显示在壳子前台，'
        '验证码/点播放/手势解锁等由用户自己操作，闭壳自动收尾）。'
        'mode=background 只跑后台；mode=foreground 直接前台。'
        '\n\n**这是一定要作业化的长任务**：立即返回 jobId，用 job_status 轮询'
        '（前台模式会一直 running 直到用户操作完或超时）。后台命中时通常数秒'
        '内 job 就 done',
    inputSchema: mcpSchema(const {
      'url': {
        'type': 'string',
        'description': '要嗅探的网页地址（http/https）',
      },
      'mode': {
        'type': 'string',
        'description': 'auto（默认，后台失败自动升级前台）/ background / foreground',
      },
      'timeoutMs': {
        'type': 'number',
        'description': '后台嗅探超时毫秒（默认取设置值，上限 60000）',
      },
      'foregroundTimeoutSec': {
        'type': 'number',
        'description': '前台嗅探总时限秒（默认 180，上限 600）',
      },
      'headers': {
        'type': 'object',
        'description': '附加请求头（Referer / User-Agent 等，可选）',
      },
    }, required: ['url']),
    control: true,
    idempotent: false,
    execute: (args, {onProgress}) => mcpJson(() async {
      final url = args['url']?.toString().trim() ?? '';
      if (url.isEmpty) throw StateError('url 不能为空');
      if (!url.startsWith('http://') && !url.startsWith('https://')) {
        throw StateError('url 必须是完整 http/https 地址');
      }
      final mode = (args['mode']?.toString() ?? 'auto').toLowerCase();
      if (!['auto', 'background', 'foreground'].contains(mode)) {
        throw StateError('mode 仅支持 auto/background/foreground');
      }
      final headers = <String, String>{};
      final rawHeaders = args['headers'];
      if (rawHeaders is Map) {
        rawHeaders.forEach((k, v) {
          if (v != null) headers[k.toString()] = v.toString();
        });
      }
      final bgTimeout = (int.tryParse('${args['timeoutMs']}') ?? Pref.snifferTimeoutMs)
          .clamp(3000, 60000);
      final fgTimeout = (int.tryParse('${args['foregroundTimeoutSec']}') ?? 180)
          .clamp(10, 600);

      McpJob job;
      switch (mode) {
        case 'background':
          job = McpJobs.create('sniff', '嗅探(后台) $url');
        case 'foreground':
          job = McpJobs.create('sniff', '嗅探(前台) $url');
        default:
          job = McpJobs.create('sniff', '嗅探(auto) $url');
      }

      /// 后台嗅探（屏外 WebView，无界面）
      Future<Map<String, dynamic>?> runBackground() async {
        try {
          final outcome = await SniffRunner.webSniff(
            url,
            timeoutMs: bgTimeout,
            autoRetry: false,
            headers: headers,
          );
          if (outcome == null || !outcome.isHit) return null;
          return {
            'hit': true,
            'mode': 'background',
            'url': outcome.url,
            'headers': outcome.headers,
          };
        } catch (e) {
          job.append('后台嗅探异常：$e');
          return null;
        }
      }

      if (mode == 'background') {
        job
          ..phase = '后台嗅探中'
          ..progress = 0.2;
        final r = await runBackground();
        if (r != null) {
          McpJobs.finish(job, result: r);
        } else {
          McpJobs.fail(job, '后台嗅探未捕获到直链');
        }
        return {
          'jobId': job.id,
          'mode': 'background',
          'done': true,
          'hit': r != null,
          'result': r,
        };
      }

      // auto：先后台，失败升级前台
      if (mode == 'auto') {
        job
          ..phase = '后台嗅探中'
          ..progress = 0.1;
        final bg = await runBackground();
        if (bg != null) {
          McpJobs.finish(job, result: bg);
          return {
            'jobId': job.id,
            'mode': 'auto',
            'escalated': false,
            'done': true,
            'hit': true,
            'result': bg,
          };
        }
        job.append('后台未命中，升级前台嗅探（需用户在页面内操作）');
      }

      // 前台：打开受控嗅探页，结果由页面回写作业表
      if (Get.key.currentState == null) {
        McpJobs.fail(job, '路由未就绪，无法打开前台嗅探页');
        throw StateError('路由未就绪（壳子可能未启动完成），稍后重试');
      }
      job
        ..phase = '前台嗅探中（等待用户操作）'
        ..progress = 0.5;
      // 不用 await 路由 future（pop 才完成，会把本工具挂死到用户关闭为止）
      Get.toNamed(
        Routes.labSniff,
        arguments: LabSniffPageArgs(
          url: url,
          jobId: job.id,
          autoClose: true,
          autoTimeoutSec: fgTimeout,
        ),
      );
      return {
        'jobId': job.id,
        'mode': mode,
        'escalated': mode == 'auto',
        'done': false,
        'status': 'running',
        'hint': '前台嗅探页已打开：请用户在页面里过验证码/点播放；'
            '命中后会写回本作业并自动关页。用 job_status 轮询 jobId',
      };
    }),
  ),
  McpToolDef(
    name: 'qjs_eval',
    title: 'QJS 脚本求值',
    desc: '在 QJS 引擎里执行一段 JS 并取回结果（引擎每 eval 新建/销毁，'
        '全局不残留）。返回 {result, log} 或 {error, stack, log}——'
        '验证 so 能力（cheerio/crypto/zlib/GBK 等）与源片段行为的直通口',
    inputSchema: mcpSchema(const {
      'code': {'type': 'string', 'description': 'JS 表达式/脚本全文'},
    }, required: ['code']),
    control: true,
    execute: (args, {onProgress}) => mcpJson(() {
      final code = args['code']?.toString() ?? '';
      if (code.trim().isEmpty) throw StateError('code 不能为空');
      // 引擎冷 spawn + 执行可超 30s 协议窗：软作业兜窗
      return runWithJobSoft(
        kind: 'qjs_eval',
        label: 'qjs eval ${code.length}B',
        body: () async =>
            await QjsRunnerPool.instance.evalScript(code) ??
            {'error': '引擎无返回'},
      );
    }),
  ),
  McpToolDef(
    name: 'web_eval',
    title: 'Web 页面求值',
    desc: '在当前活跃 Web 源页面（WebPane）里执行 JS 并取回结果。'
        'Web 源/booster 调试通道——HTML 内注入按钮等无法注册 UiActions id'
        '的场景走它。支持 await（Promise-aware）',
    inputSchema: mcpSchema(const {
      'code': {'type': 'string', 'description': 'JS 表达式（可含 await）'},
    }, required: ['code']),
    control: true,
    execute: (args, {onProgress}) => mcpJson(() async {
      final js = args['code']?.toString() ?? '';
      if (js.isEmpty) throw StateError('code 不能为空');
      final c = WebHostController.lastController;
      if (c == null) throw StateError('无活跃 Web 页面');
      final r = await c.callAsyncJavaScript(
        functionBody: 'return eval(jsSrc);',
        arguments: {'jsSrc': js},
      );
      return {'result': r?.value};
    }),
  ),
];
