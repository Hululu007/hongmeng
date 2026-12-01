import 'dart:async';
import 'dart:convert' show LineSplitter, Utf8Decoder;
import 'dart:io';

/// php / node 按次执行 runner（docs/plugin/PLAYGROUND-DESIGN.md §十二.4）：
/// `Process.start` + 流式输出 + 超时 kill。与常驻服务（ServiceManager）
/// 互不干扰——one-shot 独立进程，不占服务端口。
///
/// 环形缓冲由调用方（RunLogBuffer）承担，这里不缓存全文——无 maxBuffer
/// 类风险（py 侧曾有 10MB stdout 上限实锤）；stderr 行也走 onLine，
/// 由调用方按 isStderr 标 err 级。二进制存在性由调用方（availability
/// 判定）保证，此处 existsSync 兜底抛可读异常。
class OneShotResult {
  final int? exitCode;
  final Duration elapsed;
  final bool timedOut;

  const OneShotResult({
    required this.exitCode,
    required this.elapsed,
    required this.timedOut,
  });
}

abstract final class OneShotRunner {
  /// 当前在途进程（编程调试「停止」用；单飞行模型下全局至多一个，
  /// controller 保证互斥）
  static Process? _current;

  /// 杀当前在途进程；无在途返回 false。run 的 future 以非 0 退出码正常返回。
  static bool stopCurrent() {
    final p = _current;
    if (p == null) return false;
    p.kill(ProcessSignal.sigkill);
    return true;
  }

  /// 逐行流式（stdout 与 stderr 分序回调；UTF-8 解码 allowMalformed +
  /// LineSplitter）；timeout 到点 kill 进程并返回 timedOut=true。
  static Future<OneShotResult> run({
    required String executable,
    required List<String> args,
    String? workingDirectory,
    Map<String, String> environment = const {},
    required void Function(String line, bool isStderr) onLine,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    if (!File(executable).existsSync()) {
      throw '可执行文件不存在：$executable';
    }
    final sw = Stopwatch()..start();
    final Process proc;
    try {
      proc = await Process.start(
        executable,
        args,
        workingDirectory: workingDirectory,
        environment: environment,
        // merge 到系统 env 之上（PATH 等系统工具可用，与 ServiceManager 同口径）
        includeParentEnvironment: true,
      );
    } catch (e) {
      throw '启动失败：$e';
    }
    var timedOut = false;
    Timer? killer;
    _current = proc;
    if (timeout > Duration.zero) {
      killer = Timer(timeout, () {
        timedOut = true;
        proc.kill(ProcessSignal.sigkill);
      });
    }
    try {
      final outs = <Future>[
        for (final (stream, isErr) in [
          (proc.stdout, false),
          (proc.stderr, true),
        ])
          stream
              .transform(const Utf8Decoder(allowMalformed: true))
              .transform(const LineSplitter())
              .listen((line) => onLine(line, isErr))
              .asFuture<void>()
      ];
      // stdout/stderr 全部读尽 + 进程退出，三者任一先到即可开始收尾——
      // 用 exitCode 为主闸（kill 后立即置位），流读取在后台自然排空
      final code = await proc.exitCode;
      for (final f in outs) {
        try {
          await f.timeout(const Duration(seconds: 2));
        } catch (_) {
          // 流排空超时（进程被 SIGKILL 时管道可能不送 EOF）：kill 已达目的
        }
      }
      return OneShotResult(
        exitCode: code,
        elapsed: sw.elapsed,
        timedOut: timedOut,
      );
    } finally {
      killer?.cancel();
      if (identical(_current, proc)) _current = null;
    }
  }
}
