/// drpy3 引擎 worker isolate（2026-09-30 架构改造：引擎执行搬离主 isolate）。
///
/// 背景：QuickjsEngine 是同步泵模型（FFI 直调，纯 CPU 段如 wasm 解密一次
/// 跑完）——此前 Drpy3Host 全部在主 isolate 创建执行，央视频 wasm 代理
/// 每段解密同步占死 UI 线程，壳子卡慢（cat 版跑在 qjs worker isolate 无
/// 此问题）。本文件把引擎池整体搬进独立 isolate：wasm 解密满载 worker
/// 线程，主 isolate 只做 SendPort 收发，执行模型与 cat 对齐。
///
/// 结构：worker 内保留「每源一个 Drpy3Host」的池（per-engine 回调表
/// （qjs_ultra DsPlayer 补丁）下多实例并存安全，线上既有形态），LRU 淘汰、
/// store 快照、后台错误排空全部内化；主 isolate 通过 [Drpy3Service] 门面
/// 发消息，协议见 [_handle]。
///
/// isolate 边界约束（逐项核过）：
/// - rootBundle / platform channel 不可用 → bundle 源码、bytecode 缓存目录
///   由主 isolate 解析后经 spawn 参数传入；
/// - LocalGatewayPort 是主 isolate 静态 → 网关端口经 spawn 参数初值 +
///   `setGatewayPort` 消息动态更新（端口 9978..9998 漂移 + 网关重启）；
/// - dart:io（loadAsset/bytecode 缓存）/ Timer（drain）/ debugPrint 均可
///   isolate 内使用；print 走共享 stdout → logcat I/flutter。
library;

import 'dart:async';
import 'dart:isolate' show ReceivePort, SendPort;
import 'dart:io' show File;

import 'package:ds_player/services/drpy3/drpy3_host.dart';
import 'package:flutter/foundation.dart';

/// spawn 参数（全为可跨 isolate 的纯值）。
class Drpy3WorkerConfig {
  final SendPort sendPort;
  final String bundleSource;
  final String libPath;
  final String fjsVersion;
  final String? bytecodeCacheDir;
  final String? bytecodeCacheTag;
  final int? gatewayPort;

  /// 引擎池上限 = 用户的 qjs 并发设置（Pref.qjsEngineConcurrency，默认 8，
  /// 1-32）。此前写死 4：源检测/聚合搜索按 8 并发派发 dr3 源时，池容量
  /// 小于在途数 → LRU 边跑边逐出在途引擎（「源未装载」/重复冷建）。
  final int poolLimit;

  const Drpy3WorkerConfig({
    required this.sendPort,
    required this.bundleSource,
    required this.libPath,
    required this.fjsVersion,
    this.bytecodeCacheDir,
    this.bytecodeCacheTag,
    this.gatewayPort,
    this.poolLimit = 8,
  });
}

/// 池上限（spawn 时由 config 注入，见 [Drpy3WorkerConfig.poolLimit]）。
int _poolLimit = 8;

/// 源 key → 独立引擎宿主。插入序即 LRU 序（touch = 摘除重插）。
final _hosts = <String, Drpy3Host>{};
final _creating = <String, Future<Drpy3Host>>{};
final _sourceDirs = <String, String>{};
int? _gatewayPort;
late SendPort _main;
late String _bundleSource;
late String _libPath;
late String _fjsVersion;
late String? _bytecodeCacheDir;
late String? _bytecodeCacheTag;
Timer? _drainTimer;
bool _soChecked = false;

/// isolate 顶层入口（Isolate.spawn 用；debugName 'drpy3_worker'）。
/// 协议简化：worker 全部回包/主动消息走 config.sendPort（主侧 ready 端口
/// 不关闭持续接收）；主侧发来的独立回包端口（可选）收到后切换——此前
/// ready 端口被主侧 close 后响应全丢、且本侧把端口消息当非 Map 静默
/// 丢弃，双端死锁（2026-09-30 真机实锤）。
@pragma('vm:entry-point')
void drpy3WorkerMain(Drpy3WorkerConfig config) {
  _main = config.sendPort;
  _bundleSource = config.bundleSource;
  _libPath = config.libPath;
  _fjsVersion = config.fjsVersion;
  _bytecodeCacheDir = config.bytecodeCacheDir;
  _bytecodeCacheTag = config.bytecodeCacheTag;
  _gatewayPort = config.gatewayPort;
  _poolLimit = config.poolLimit.clamp(1, 32);
  final recv = ReceivePort();
  _main.send({'type': 'ready', 'port': recv.sendPort});
  recv.listen(_onMessage);
}

void _onMessage(dynamic raw) {
  if (raw is SendPort) {
    _main = raw; // 主侧回包端口切换（优先用它，避开 ready 端口关闭态）
    return;
  }
  if (raw is! Map) return;
  final op = raw['op']?.toString() ?? '';
  switch (op) {
    case 'setGatewayPort':
      _gatewayPort = raw['port'] as int?;
      return;
    case 'load':
      _run(raw, () async {
        await loadSource(
            raw['code'].toString(), raw['key'].toString(),
            extend: raw['extend'], localDir: raw['localDir']?.toString(),
            snapshot: raw['snapshot']?.toString());
        return null;
      });
      return;
    case 'call':
      _run(raw, () =>
          call(raw['key'].toString(), raw['method'].toString(),
              (raw['args'] as List?) ?? const []));
      return;
    case 'callDynamic':
      _run(raw, () async {
        final r = await callDynamic(raw['key'].toString(),
            raw['method'].toString(), (raw['args'] as List?) ?? const []);
        return r; // 五元组 List / 其他 dynamic 原样过 isolate
      });
      return;
    case 'evict':
      _run(raw, () => evict(raw['key'].toString()));
      return;
    case 'storeImport':
      _run(raw, () async {
        await storeImport(raw['key'].toString(), raw['json'].toString());
        return null;
      });
      return;
    case 'shutdownAll':
      _run(raw, () async {
        for (final key in _hosts.keys.toList()) {
          await _retire(key);
        }
        return null;
      });
      return;
    case 'diag':
      // 诊断分层（2026-09-30 worker 内 callAsync 卡死定位）：engine 基本
      // 求值 → capabilities（callAsync 全链）逐级打点，回传每步耗时
      _run(raw, () async {
        final steps = <String, Object?>{};
        final host = await _hostFor('__diag');
        final sw = Stopwatch()..start();
        final one = await host.engine.evaluateAsync('1+1');
        steps['eval'] = '$one (${sw.elapsedMilliseconds}ms)';
        sw.reset();
        final caps = await host.capabilities();
        steps['caps'] = '${caps.keys.toList()} (${sw.elapsedMilliseconds}ms)';
        sw.reset();
        await host.loadSource(
            "export default { meta: { title: 'd', host: 'http://127.0.0.1:9' } };",
            '__diag_src');
        steps['load'] = '${sw.elapsedMilliseconds}ms';
        sw.reset();
        final home = await host.callSource('__diag_src', 'home', ['']);
        steps['home'] = '${home.keys.toList()} (${sw.elapsedMilliseconds}ms)';
        // 第二实例对照（多实例并存 + 后续实例装载健康度）
        sw.reset();
        final host2 = await _hostFor('__diag2');
        await host2.loadSource(
            "export default { meta: { title: 'd2', host: 'http://127.0.0.1:9' } };",
            '__diag2_src');
        final home2 = await host2.callSource('__diag2_src', 'home', ['']);
        steps['second'] =
            '${home2.keys.toList()} (${sw.elapsedMilliseconds}ms)';
        await evict('__diag');
        await evict('__diag_src');
        await evict('__diag2');
        await evict('__diag2_src');
        return steps;
      });
      return;
    default:
      final id = raw['id'];
      if (id is int) {
        _main.send({'id': id, 'ok': false, 'err': {'kind': 'state', 'msg': '未知 op: $op'}});
      }
  }
}

/// 执行 op 并回包：异常分类序列化（Drpy3Exception 保结构字段，其余转消息）。
void _run(Map req, Future<Object?> Function() body) {
  final id = req['id'] as int;
  body().then((result) {
    _main.send({'id': id, 'ok': true, 'result': result});
  }).catchError((Object e, StackTrace st) {
    _main.send({'id': id, 'ok': false, 'err': _serializeError(e)});
  });
}

Map<String, dynamic> _serializeError(Object e) {
  if (e is Drpy3Exception) {
    return {
      'kind': 'drpy3',
      'stage': e.stage,
      'error': e.error,
      'hint': e.hint,
      'rule': e.rule,
    };
  }
  return {'kind': 'other', 'msg': e.toString()};
}

// ────────── 引擎池（原 Drpy3Service 私有实现整体内化） ──────────

Future<void> loadSource(String code, String key,
    {Object? extend, String? localDir, String? snapshot}) async {
  if (localDir != null) _sourceDirs[key] = localDir;
  if (_hosts.containsKey(key)) await _retire(key); // 重建 = 快照+close 旧实例
  final h = await _hostFor(key);
  // 快照恢复：门面随 load 携带（Pref 在主 isolate），建好引擎立即导入
  if (snapshot != null && snapshot.isNotEmpty) {
    try {
      await h.storeImport(snapshot);
    } catch (e) {
      debugPrint('[drpy3/$key] store 恢复失败（忽略）: $e');
    }
  }
  try {
    await h.loadSource(code, key, extend: extend);
  } catch (e, st) {
    // 诊断（worker load ReferenceError 排查）：全量后台错误 + Dart 堆栈
    for (final err in h.drainJobErrors()) {
      debugPrint('[drpy3-worker] load bg error: $err');
    }
    debugPrint('[drpy3-worker] load $key failed: $e\n$st');
    rethrow;
  }
}

Future<Map<String, dynamic>> call(
    String key, String method, List<dynamic> args) async {
  final h = await _hostFor(key);
  try {
    return await h.callSource(key, method, args);
  } catch (e, st) {
    // 诊断（worker ReferenceError 排查）：全量后台错误 + Dart 堆栈
    for (final err in h.drainJobErrors()) {
      debugPrint('[drpy3-worker] bg error: $err');
    }
    debugPrint('[drpy3-worker] call $key.$method failed: $e\n$st');
    rethrow;
  }
}

Future<dynamic> callDynamic(
    String key, String method, List<dynamic> args) async {
  final h = await _hostFor(key);
  return h.callSourceDynamic(key, method, args);
}

/// 主动销毁某源 runtime（本地源热更：源文件变化后销毁，下次访问重装）。
Future<void> evict(String key) => _retire(key);

Future<void> storeImport(String key, String json) async {
  final h = await _hostFor(key);
  await h.storeImport(json);
}

Future<Drpy3Host> _hostFor(String key) {
  final existing = _hosts.remove(key);
  if (existing != null) {
    _hosts[key] = existing; // 重插 = 移到 LRU 尾（最新）
    return Future.value(existing);
  }
  return _creating[key] ??= _createHost(key);
}

Future<Drpy3Host> _createHost(String key) async {
  try {
    final host = await Drpy3Host.create(
      bundleSource: _bundleSource,
      handlers: _WorkerHandlers(key),
      fjsVersion: _fjsVersion,
      libPath: _libPath,
      bytecodeCacheDir: _bytecodeCacheDir,
      bytecodeCacheTag: _bytecodeCacheTag,
    );
    _hosts[key] = host;
    if (!_soChecked) {
      _soChecked = true;
      final fresh = host.engine.hasStackTopRefresh;
      debugPrint('[drpy3-worker] so stack-top refresh: $fresh'
          '${fresh ? '' : '（QJS 插件 so 过旧 <1.0.5，建议升级）'}');
      _main.send({'type': 'soOutdated', 'outdated': !fresh});
    }
    _evictOverflow();
    _drainTimer ??= Timer.periodic(const Duration(seconds: 30), (_) {
      for (final h in _hosts.values) {
        for (final e in h.drainJobErrors()) {
          debugPrint('[drpy3] background js error: $e');
        }
      }
    });
    return host;
  } finally {
    _creating.remove(key);
  }
}

/// 上次快照占位（worker 侧不落盘；主 isolate 持久化到 Pref——create 时
/// 需要恢复的快照由门面随 `load` 消息携带，见 loadSource 的 snapshot 参数）。

void _evictOverflow() {
  while (_hosts.length > _poolLimit) {
    final oldest = _hosts.keys.first;
    unawaited(_retire(oldest)); // _retire 内部 remove+快照+close
  }
}

/// 销毁前导出 store 快照回传主 isolate 落盘（Pref 在主 isolate），再 close。
/// remove 也在此统一（调用方只给 key）。
Future<void> _retire(String key) async {
  final h = _hosts.remove(key);
  if (h == null) return;
  try {
    final snap = await h.storeExport();
    if (snap.isNotEmpty && snap != '{}') {
      _main.send({'type': 'snapshot', 'key': key, 'json': snap});
    }
  } catch (e) {
    debugPrint('[drpy3/$key] store 导出失败: $e');
  }
  try {
    await h.close();
  } catch (e) {
    debugPrint('[drpy3/$key] close 失败: $e');
  }
  _main.send({'type': 'evicted', 'key': key});
}

/// 桥处理器（原 _SourceHandlers 内化）：loadAsset 按 worker 内 _sourceDirs；
/// getProxy 用动态端口拼三引擎统一代理形态。
class _WorkerHandlers extends Drpy3IoHandlers {
  _WorkerHandlers(this.key);
  final String key;

  @override
  Future<Object?> loadAsset(String path) async {
    final dir = _sourceDirs[key];
    if (dir == null) return null;
    final rel = path.replaceFirst(RegExp(r'^\./'), '');
    final f = File('$dir/$rel');
    if (f.existsSync()) return f.readAsStringSync();
    return null;
  }

  @override
  Future<String?> getProxy(bool isPublic) async {
    final port = _gatewayPort;
    if (port == null) return null;
    return 'http://127.0.0.1:$port/api/${Uri.encodeComponent(key)}/'
        'proxy?do=drpy3&siteKey=${Uri.encodeComponent(key)}';
  }
}
