import 'dart:async';
import 'dart:convert' show base64Decode, base64Encode;
import 'dart:io' show Directory, File;
import 'dart:isolate' show RawReceivePort, SendPort;

import 'package:flutter/foundation.dart';
import 'package:tvbox_core/tvbox_core.dart';
import 'package:tvbox_native/tvbox_native.dart';

import 'package:ds_player/utils/json_utils.dart';

import 'package:ds_player/services/qjs_plugin/idj_eval.dart'
    show kIdjNativeShimJs;
import 'package:ds_player/services/qjs_plugin/qjs_plugin_manager.dart';
import 'package:ds_player/services/qjs_plugin/qjs_runner_pool.dart'
    show QjsException;
import 'package:ds_player/services/qjs_plugin/qjs_worker.dart'
    show QjsWorkerConfig;
import 'package:ds_player/utils/storage_pref.dart';

/// 海阔规则专用 eval 端口（多源合映海阔批·件1，L2）：照 idj_eval 的范式
/// 给海阔运行时新开的 QuickJS 求值入口——不动原生 qjs so、不动原
/// JsSpider 契约、不动 [QjsRunnerPool.evalScript]。
///
/// 与 idj 的差异（海阔契约决定）：
/// - 结果捕获走原生函数 `__hikerCapture(kind, payload)`：kind=
///   'result'（setResult/setHomeResult/setSearchResult 的数组 JSON）
///   或 'preresult'（preRule 的 setPreResult）；setResult 家族由
///   海阔垫片（hiker_prelude）转调本函数，不占全局名。
/// - lazyRule 取流是「点播时全新求值、返回值即播放地址」：驱动脚本
///   跑完后 worker 再求值随 config 透传的 tail 表达式（驱动层包成
///   返回字符串的 IIFE），完成值字符串即结果，经 value 字段回传。
/// - 文件桥 `__hikerWriteFile/__hikerWriteFileBytes/__hikerReadFile/
///   __hikerReadFileBytes/__hikerFileExist/__hikerDeleteFile`：海阔
///   saveFile/getPath/readFile 的落盘通道，路径被钳在 config 透传的
///   hikerFilesRoot 之内（规则给的相对名由垫片先拼成根内绝对路径，
///   '..' 穿越在 worker 侧归一化后拒绝）。
/// - JsHostApi 以 siteKey '__hiker__' 安装：req/http/local 全局与
///   idj 同源（local 落 cacheDir 的 local_store.json，海阔存储四套
///   由垫片在其上再分命名空间）。

/// 一次海阔求值的产出：setResult 捕获与 lazy 尾值二者可同时存在
/// （详情类脚本只会有前者，取流尾求值只会有后者）。
class HikerEvalOutcome {
  const HikerEvalOutcome({this.kind, this.payload, this.tailValue});

  /// 捕获种类：'result' / 'preresult' / null（未调用 setResult 家族）。
  final String? kind;

  /// 捕获的条目数组 JSON 原文。
  final String? payload;

  /// tail 表达式的完成值（字符串化后）；未传 tail 时为 null。
  final String? tailValue;
}

/// 路径归一化（处理 '.'/'..' 段，不依赖文件存在），供文件桥钳制。
String _normalizePath(String path) {
  final isAbs = path.startsWith('/');
  final parts = <String>[];
  for (final seg in path.split('/')) {
    if (seg.isEmpty || seg == '.') continue;
    if (seg == '..') {
      if (parts.isNotEmpty) parts.removeLast();
      continue;
    }
    parts.add(seg);
  }
  return (isAbs ? '/' : '') + parts.join('/');
}

/// 海阔 eval worker 入口（协议与 [SpiderRunner.evalScript] 同：
/// `{cmd:'eval', script, config}` → `{value: {...}}`；config 除
/// QjsWorkerConfig 字段外透传 hikerTail / hikerFilesRoot 两键）。
@pragma('vm:entry-point')
void qjsHikerEvalWorkerMain(SendPort sendPort) {
  final commands = RawReceivePort();
  sendPort.send(commands.sendPort);
  final logs = StringBuffer();

  commands.handler = (raw) {
    if (raw is! Map) return;
    if (raw['cmd'] == 'destroy') {
      commands.close();
      return;
    }
    if (raw['cmd'] != 'eval') return;
    final reply = raw['reply'] as SendPort?;
    void answer(Map<String, Object?> value) =>
        reply?.send(<String, Object?>{'value': value});
    logs.clear();
    QuickjsEngine? eng;
    try {
      final cfgMap =
          (raw['config'] as Map?)?.cast<String, Object?>() ?? const {};
      final cfg = QjsWorkerConfig.fromJson(cfgMap);
      final filesRoot = _normalizePath(cfgMap['hikerFilesRoot']?.toString() ?? '');
      final tail = cfgMap['hikerTail']?.toString();

      String? checkedPath(Object? arg) {
        final p = _normalizePath(arg?.toString() ?? '');
        if (filesRoot.isEmpty || p.isEmpty) return null;
        if (p != filesRoot && !p.startsWith('$filesRoot/')) return null;
        return p;
      }

      eng = QuickjsEngine.createWith(
        JsEngineConfig(
          memoryLimit: cfg.memoryLimitMb * 1024 * 1024,
          stackSize: 64 * 1024 * 1024,
        ),
        libPath: cfg.libPath,
      );
      eng.setConsoleSink((m) => logs.writeln(m));
      JsHostApi(
        engine: eng,
        siteKey: '__hiker__',
        http: DartSyncHttpClient(),
        storage: _HikerKeyValueStore(cfg.cacheDir),
        proxyBaseUrl: cfg.proxyBaseUrl,
        logger: (m) => logs.writeln(m),
      ).install();

      String? capKind;
      String? capPayload;
      eng.registerFunction('__hikerCapture', (args) {
        if (args.length >= 2) {
          final kind = '${args[0]}';
          // result 优先于 preresult：同次求值两者都到时以 result 为准。
          if (capKind != 'result' || kind == 'result') {
            capKind = kind;
            capPayload = '${args[1]}';
          }
        }
        return null;
      });
      eng.registerFunction('__hikerWriteFile', (args) {
        final p = checkedPath(args.isNotEmpty ? args[0] : null);
        if (p == null) return false;
        try {
          final f = File(p);
          f.parent.createSync(recursive: true);
          f.writeAsStringSync(args.length > 1 ? '${args[1]}' : '', flush: true);
          return true;
        } catch (_) {
          return false;
        }
      });
      eng.registerFunction('__hikerWriteFileBytes', (args) {
        final p = checkedPath(args.isNotEmpty ? args[0] : null);
        if (p == null) return false;
        try {
          final f = File(p);
          f.parent.createSync(recursive: true);
          f.writeAsBytesSync(
              base64Decode(args.length > 1 ? '${args[1]}' : ''),
              flush: true);
          return true;
        } catch (_) {
          return false;
        }
      });
      eng.registerFunction('__hikerReadFile', (args) {
        final p = checkedPath(args.isNotEmpty ? args[0] : null);
        if (p == null) return null;
        try {
          final f = File(p);
          return f.existsSync() ? f.readAsStringSync() : null;
        } catch (_) {
          return null;
        }
      });
      eng.registerFunction('__hikerReadFileBytes', (args) {
        final p = checkedPath(args.isNotEmpty ? args[0] : null);
        if (p == null) return null;
        try {
          final f = File(p);
          return f.existsSync() ? base64Encode(f.readAsBytesSync()) : null;
        } catch (_) {
          return null;
        }
      });
      eng.registerFunction('__hikerFileExist', (args) {
        final p = checkedPath(args.isNotEmpty ? args[0] : null);
        if (p == null) return false;
        return File(p).existsSync();
      });
      eng.registerFunction('__hikerDeleteFile', (args) {
        final p = checkedPath(args.isNotEmpty ? args[0] : null);
        if (p == null) return false;
        try {
          final f = File(p);
          if (f.existsSync()) f.deleteSync();
          return true;
        } catch (_) {
          return false;
        }
      });

      eng.evaluate(kIdjNativeShimJs);
      eng.evaluate(raw['script']?.toString() ?? '');
      // 泵微任务直到队列排空（海阔驱动多为同步脚本 + 同步 req 的
      // 已决 Promise，排空即完成；带 tail 时也先排空再求尾值）。
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      var guard = 0;
      while (guard++ < 100000) {
        final more = eng.executePendingJobs();
        if (!more) break;
        if (DateTime.now().isAfter(deadline)) break;
      }
      String? tailValue;
      if (tail != null && tail.isNotEmpty) {
        final v = eng.evaluate(tail);
        var guard2 = 0;
        while (guard2++ < 1000) {
          if (!eng.executePendingJobs()) break;
        }
        tailValue = v?.toString();
      }
      answer({
        if (capKind != null) 'kind': capKind,
        if (capPayload != null) 'result': capPayload,
        if (tailValue != null) 'value': tailValue,
        'log': logs.toString(),
      });
    } catch (e, s) {
      answer({'error': '$e', 'stack': '$s', 'log': logs.toString()});
    } finally {
      try {
        eng?.dispose();
      } catch (_) {}
    }
  };
}

/// 海阔求值门面（UI 侧）：自有 runner 生命周期，照 [IdjQjsEval]
/// 范式（插件停用抛错、超时杀重建、调用串行）。
class HikerQjsEval {
  HikerQjsEval._();
  static final HikerQjsEval instance = HikerQjsEval._();

  SpiderRunner? _runner;
  bool _exited = false;
  bool _spawning = false;
  QjsWorkerConfig? _cfg;
  Future<void> _chain = Future.value();

  /// 求值一段海阔驱动脚本。[tail] 为 lazy 取流的尾表达式（驱动层
  /// 已包成返回字符串的 IIFE），[filesRoot] 为 saveFile 文件桥的
  /// 落盘根（appSupport/hiker_files），不给则文件桥整体禁用。
  Future<HikerEvalOutcome> eval(
    String script, {
    String? tail,
    String filesRoot = '',
    required Duration timeout,
  }) {
    final run = _chain.then((_) => _evalInner(script, tail, filesRoot, timeout));
    _chain = run.then((_) {}, onError: (_) {});
    return run;
  }

  Future<HikerEvalOutcome> _evalInner(
      String script, String? tail, String filesRoot, Duration timeout) async {
    if (!Pref.qjsPluginEnabled) {
      throw QjsException('QJS 插件已停用（插件中心可重新开启）');
    }
    await _ensureRunner();
    try {
      final config = <String, Object?>{
        ..._cfg!.toJson(),
        if (tail != null && tail.isNotEmpty) 'hikerTail': tail,
        'hikerFilesRoot': filesRoot,
      };
      final res =
          await _runner!.evalScript(script, config: config).timeout(timeout);
      final error = res?['error']?.toString();
      if (error != null && error.isNotEmpty) {
        debugPrint('[hiker-eval] $error\n${res?['log'] ?? ''}');
        // JS Error 的 toString 自带「Error: 」类名前缀，是运行时
        // 外壳不是文案本体（规则 setError 的中文消息曾因此整页
        // 上屏，SOURCE-COMPAT #39）：在引擎边界先剥一层，展示
        // 收口 siteUserFacingError 另有同口径兜底。
        throw QjsException(error.replaceFirst(
            RegExp(r'^(Error|TypeError|ReferenceError|RangeError|'
                r'SyntaxError|EvalError|URIError): '),
            ''));
      }
      return HikerEvalOutcome(
        kind: res?['kind']?.toString(),
        payload: res?['result']?.toString(),
        tailValue: res?['value']?.toString(),
      );
    } on TimeoutException {
      await _killRunner();
      throw QjsException('海阔规则执行超时（${timeout.inSeconds}s），已重置引擎');
    }
  }

  Future<void> _ensureRunner() async {
    if (_runner != null && !_exited) return;
    if (_spawning) {
      for (var i = 0; i < 100 && _spawning; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      if (_runner != null && !_exited) return;
    }
    _spawning = true;
    try {
      await _killRunner();
      final libPath = await QjsPluginManager.instance.resolveLibPath();
      if (libPath == null) {
        throw QjsException('QJS 引擎不可用：未安装 QJS 引擎插件。请到「插件中心 → 市场 → 环境」安装『QJS 爬虫引擎』后重试');
      }
      _cfg = QjsWorkerConfig(
        libPath: libPath,
        cacheDir: await QjsPluginManager.instance.cacheDirFor('__hiker__'),
        proxyBaseUrl: '',
        libVersion: await QjsPluginManager.instance.libVersionForCache(),
      );
      final runner = await SpiderRunner.spawn(qjsHikerEvalWorkerMain);
      _runner = runner;
      _exited = false;
      unawaited(runner.onExit.whenComplete(() {
        _exited = true;
        if (identical(_runner, runner)) _runner = null;
      }));
    } finally {
      _spawning = false;
    }
  }

  Future<void> _killRunner() async {
    final r = _runner;
    _runner = null;
    if (r == null) return;
    r.destroy();
    try {
      await r.onExit.timeout(const Duration(milliseconds: 800));
    } on Object {
      r.killImmediate();
      await Future<void>.delayed(const Duration(milliseconds: 600));
    }
  }
}

/// `local` 全局背后的文件键值存储（与 idj_eval 的同名私有实现同
/// 形态：cacheDir/local_store.json，键格式 `id|key`）。
class _HikerKeyValueStore implements KeyValueStore {
  _HikerKeyValueStore(this._dir);

  final String _dir;
  final Map<String, String> _mem = {};
  bool _loaded = false;

  File get _file => File('$_dir/local_store.json');

  void _ensureLoad() {
    if (_loaded) return;
    _loaded = true;
    try {
      if (_file.existsSync()) {
        final raw = JsonUtils.parse(_file.readAsStringSync());
        if (raw is Map) {
          _mem.addAll(raw.map((k, v) => MapEntry('$k', '$v')));
        }
      }
    } catch (_) {}
  }

  void _persist() {
    try {
      Directory(_dir).createSync(recursive: true);
      _file.writeAsStringSync(JsonUtils.encode(_mem), flush: true);
    } catch (_) {}
  }

  @override
  String get(String id, String key, {String defaultValue = ''}) {
    _ensureLoad();
    return _mem['$id|$key'] ?? defaultValue;
  }

  @override
  void set(String id, String key, String value) {
    _ensureLoad();
    _mem['$id|$key'] = value;
    _persist();
  }

  @override
  void delete(String id, String key) {
    _ensureLoad();
    _mem.remove('$id|$key');
    _persist();
  }
}
