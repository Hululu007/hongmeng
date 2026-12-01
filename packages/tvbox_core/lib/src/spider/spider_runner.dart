import 'dart:async';
import 'dart:isolate';

import 'spider.dart';

/// 在 isolate 里创建爬虫的工厂。
///
/// 由 app 层实现：它知道该用哪套 JsEngine、PlatformBridge 与 ModuleSource。
/// [config] 为 init 命令透传的引擎配置（so 路径/缓存目录等运行时状态——
/// 闭包无法跨 isolate 携带，只能经消息传入），无则空 Map。
typedef SpiderFactory = Spider Function(
    String key, String api, String ext, Map<String, Object?> config);

/// worker isolate 的服务端循环。
///
/// 由 app 层的顶层入口函数调用：
/// ```dart
/// @pragma('vm:entry-point')
/// void spiderWorkerMain(SendPort sendPort) =>
///     runSpiderWorker(sendPort, _createSpider);
/// ```
///
/// 为什么必须单独跑一个 isolate：JS 爬虫里的 `req()` 是**同步** HTTP，
/// 会把当前 isolate 阻塞住。放在 UI isolate 上就是界面卡死，
/// 原版用的是 `newSingleThreadExecutor()`，这里用 isolate 达到同样效果。
void runSpiderWorker(SendPort sendPort, SpiderFactory factory) {
  final commands = ReceivePort();
  sendPort.send(commands.sendPort);

  Spider? spider;

  commands.listen((raw) {
    if (raw is! Map) return;
    final cmd = raw['cmd'] as String?;
    final reply = raw['reply'] as SendPort?;

    void answer(Object? value) => reply?.send(<String, Object?>{'value': value});

    switch (cmd) {
      case 'init':
        try {
          spider = factory(
            raw['key']?.toString() ?? '',
            raw['api']?.toString() ?? '',
            raw['ext']?.toString() ?? '',
            (raw['config'] as Map?)?.cast<String, Object?>() ?? const {},
          )..init(raw['ext'] as String? ?? '');
          answer(null);
        } catch (e, s) {
          reply?.send(<String, Object?>{'error': '$e', 'stack': '$s'});
        }
        break;

      case 'homeContent':
        answer(spider?.homeContent(raw['filter'] as bool? ?? false));
        break;

      case 'homeVideoContent':
        answer(spider?.homeVideoContent());
        break;

      case 'categoryContent':
        answer(spider?.categoryContent(
          raw['tid'] as String? ?? '',
          raw['pg'] as String? ?? '1',
          raw['filter'] as bool? ?? true,
          (raw['extend'] as Map?)?.cast<String, String>() ?? const {},
        ));
        break;

      case 'detailContent':
        answer(spider?.detailContent((raw['ids'] as List?)?.cast<String>() ?? const []));
        break;

      case 'searchContent':
        answer(spider?.searchContent(
          raw['key'] as String? ?? '',
          raw['quick'] as bool? ?? false,
          raw['pg'] as String?,
        ));
        break;

      case 'playerContent':
        answer(spider?.playerContent(
          raw['flag'] as String? ?? '',
          raw['id'] as String? ?? '',
          (raw['vipFlags'] as List?)?.cast<String>() ?? const [],
        ));
        break;

      case 'liveContent':
        answer(spider?.liveContent(raw['url'] as String? ?? ''));
        break;

      case 'action':
        answer(spider?.action(raw['action'] as String? ?? ''));
        break;

      case 'proxyLocal':
        // 本地网关 /proxy 转发（docs/infra/LOCAL-PROXY-MCP-DESIGN.md §4.3）。
        // 返回 [status, contentType, body, headers?] 四元组（body 为
        // Uint8List 或 String；isolate 消息按拷贝语义传输）。
        answer(spider?.proxyLocal(
          (raw['params'] as Map?)?.cast<String, String>() ?? const {},
        ));
        break;

      case 'destroy':
        spider?.destroy();
        spider = null;
        commands.close();
        break;

      default:
        answer(null);
    }
  });
}

/// UI 侧的爬虫代理。所有方法都是异步的，实际执行发生在 worker isolate。
class SpiderRunner {
  SpiderRunner._(this._commands, this._onExit, this._isolate);

  final SendPort _commands;
  final Future<void> _onExit;
  final Isolate _isolate;

  /// 兜底杀（destroy 消息未生效时）。
  ///
  /// **禁用 Isolate.immediate（2026-10-15 根修，真机 tombstone 实锤）**：
  /// immediate 会在 Dart 代码执行中途注入 unwind 错误——worker 栈上压着
  /// quickjs C 帧（宿主回调嵌在 JS 执行里）时，unwind 穿不过 C 帧，JS
  /// 继续跑并再次回调 Dart → VM FATAL「Cannot invoke native callback while
  /// unwind error propagates」整进程 abort（检测期 :qjs/主进程崩溃的元凶）。
  /// beforeNextEvent 只在 isolate 回到事件循环（栈上无 C 帧）时生效，
  /// 配合调用方先 qjs_request_interrupt 让 JS 尽快退出，安全且必达。
  void killImmediate() {
    _isolate.kill(priority: Isolate.beforeNextEvent);
  }

  /// 启动一个 worker isolate。
  ///
  /// [entryPoint] 必须是顶层或静态函数，Dart 的 isolate 限制。
  ///
  /// [stackSize] 给 worker isolate 大栈（默认 32MB）：quickjs 求值大
  /// bundle/深递归源时 C 递归与 JS 栈共用 isolate 线程栈，栈小会打穿
  /// 产生 StackOverflowError 传播——传播中再进任何 native callback 即
  /// SIGABRT「Cannot invoke native callback while unwind error
  /// propagates」（真机多源切换闪退实锤）。
  static Future<SpiderRunner> spawn(
    void Function(SendPort) entryPoint, {
    int stackSize = 32 * 1024 * 1024,
  }) async {
    final initPort = RawReceivePort();
    final connection = Completer<SendPort>();
    final exitPort = RawReceivePort();
    final exitCompleter = Completer<void>();

    initPort.handler = (message) {
      if (!connection.isCompleted && message is SendPort) {
        connection.complete(message);
      }
    };
    exitPort.handler = (_) {
      if (!exitCompleter.isCompleted) exitCompleter.complete();
      exitPort.close();
    };

    Isolate isolate;
    try {
      isolate = await Isolate.spawn(
        entryPoint,
        initPort.sendPort,
        onExit: exitPort.sendPort,
      );
    } catch (_) {
      initPort.close();
      exitPort.close();
      rethrow;
    }

    final commands = await connection.future;
    initPort.close();
    return SpiderRunner._(commands, exitCompleter.future, isolate);
  }

  Future<Object?> _invoke(Map<String, Object?> cmd) async {
    final port = ReceivePort();
    _commands.send(<String, Object?>{...cmd, 'reply': port.sendPort});
    final result = await port.first;
    port.close();
    if (result is Map && result.containsKey('error')) {
      throw StateError('${result['error']}');
    }
    return (result as Map?)?['value'];
  }

  Future<void> init({
    required String key,
    required String api,
    String ext = '',
    Map<String, Object?> config = const {},
  }) =>
      _invoke(<String, Object?>{
        'cmd': 'init',
        'key': key,
        'api': api,
        'ext': ext,
        'config': config,
      });

  Future<String> homeContent(bool filter) async =>
      await _invoke(<String, Object?>{'cmd': 'homeContent', 'filter': filter})
          as String? ??
      '';

  Future<String> homeVideoContent() async =>
      await _invoke(const <String, Object?>{'cmd': 'homeVideoContent'})
          as String? ??
      '';

  Future<String> categoryContent(
    String tid,
    String pg,
    bool filter,
    Map<String, String> extend,
  ) async =>
      await _invoke(<String, Object?>{
        'cmd': 'categoryContent',
        'tid': tid,
        'pg': pg,
        'filter': filter,
        'extend': extend,
      }) as String? ??
      '';

  Future<String> detailContent(List<String> ids) async =>
      await _invoke(<String, Object?>{'cmd': 'detailContent', 'ids': ids})
          as String? ??
      '';

  Future<String> searchContent(String key, bool quick, [String? pg]) async =>
      await _invoke(<String, Object?>{
        'cmd': 'searchContent',
        'key': key,
        'quick': quick,
        'pg': pg,
      }) as String? ??
      '';

  Future<String> playerContent(
    String flag,
    String id,
    List<String> vipFlags,
  ) async =>
      await _invoke(<String, Object?>{
        'cmd': 'playerContent',
        'flag': flag,
        'id': id,
        'vipFlags': vipFlags,
      }) as String? ??
      '';

  Future<String> liveContent(String url) async =>
      await _invoke(<String, Object?>{'cmd': 'liveContent', 'url': url})
          as String? ??
      '';

  Future<String?> action(String action) async =>
      await _invoke(<String, Object?>{'cmd': 'action', 'action': action})
          as String?;

  /// 代理请求转发（网关 /proxy → worker）。返回 Spider.proxyLocal 的
  /// 四元组 [status, contentType, body, headers?]，源未实现/出错返回 null。
  Future<List?> proxyLocal(Map<String, String> params) async =>
      await _invoke(<String, Object?>{'cmd': 'proxyLocal', 'params': params})
          as List?;

  /// Agent 临时脚本求值（docs/agent/AGENT-DESIGN.md §六）。仅 qjsEvalWorkerMain
  /// 协议支持（runSpiderWorker worker 对未知命令 answer null）。
  /// [config] 为 eval 消息透传的引擎配置（qjsEvalWorkerMain 每次 eval 现场
  /// 建引擎，需随消息携带 libPath 等）。返回 `{result, log}` / `{error, stack?, log}`。
  Future<Map?> evalScript(String script, {Map<String, Object?>? config}) async =>
      await _invoke(
          <String, Object?>{'cmd': 'eval', 'script': script, 'config': config})
          as Map?;

  void destroy() => _commands.send(const <String, Object?>{'cmd': 'destroy'});

  Future<void> get onExit => _onExit;
}
