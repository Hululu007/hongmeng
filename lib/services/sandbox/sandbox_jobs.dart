import 'dart:collection';

import 'package:ds_player/services/sandbox/sandbox_service.dart';

/// 沙盒异步作业表（B5/M5，AI-MCP-AUDIT-2026-10-15 §四 S5 升格）：
/// 沙盒长任务（install 恒作业 / exec 短命令同步回收后留档）统一挂本表，
/// MCP 30s 工具超时只截断响应不取消执行——「提交后拿 jobId 轮询」是
/// sandbox_job 工具的消费契约。
///
/// 输出走环形缓冲（约 256KB，超限丢最旧行，保留最新输出）；作业 LRU
/// 上限 8（只逐已完成作业，running 永不删）。
class SandboxJob {
  final String id;
  final String kind; // exec / install
  final String command;

  SandboxJob(this.id, this.kind, this.command);

  final DateTime startedAt = DateTime.now();
  DateTime? finishedAt;
  String status = 'running'; // running / done / failed / canceled
  int? exitCode; // exec：进程退出码
  String? error; // failed：失败原因
  double? progress; // install：0-1（exec 恒 null）
  String phase = ''; // install：当前阶段文案
  bool get isRunning => status == 'running';

  /// 输出环形缓冲（行文本 + 尺寸计数，超限从头丢）
  final ListQueue<String> output = ListQueue();
  int _outputBytes = 0;

  void append(String line) {
    output.addLast(line);
    _outputBytes += line.length;
    while (_outputBytes > SandboxJobs.maxOutputBytes && output.isNotEmpty) {
      _outputBytes -= output.removeFirst().length;
    }
  }

  Map<String, dynamic> toJson({bool includeOutput = true}) => {
        'jobId': id,
        'kind': kind,
        'command': command,
        'status': status,
        'exitCode': exitCode,
        if (error != null) 'error': error,
        if (progress != null) 'progress': progress,
        if (phase.isNotEmpty) 'phase': phase,
        'startedAt': startedAt.toIso8601String(),
        if (finishedAt != null) 'finishedAt': finishedAt!.toIso8601String(),
        if (includeOutput) 'output': output.toList(),
      };
}

/// 作业表（静态单例，与 SandboxService 同构）
abstract final class SandboxJobs {
  /// 作业 LRU 上限（只逐已完成作业）
  static const maxJobs = 8;

  /// 单作业输出缓冲上限（约 256KB，超限丢最旧行）
  static const maxOutputBytes = 256 * 1024;

  static final Map<String, SandboxJob> _jobs = {};
  static var _seq = 0;

  /// 取消动作挂点（默认杀 SandboxService 当前在途进程；单测注入假回调）
  static bool Function()? onKillCurrent;

  static SandboxJob create(String kind, String command) {
    _seq += 1;
    final job = SandboxJob('sj-$_seq', kind, command);
    _jobs[job.id] = job;
    _prune();
    return job;
  }

  static SandboxJob? get(String id) => _jobs[id];

  /// 作业快照列表（新→旧）
  static List<SandboxJob> list() {
    final all = _jobs.values.toList()
      ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
    return all;
  }

  static void appendOutput(SandboxJob job, String line) => job.append(line);

  static void finish(SandboxJob job, {required int exitCode}) {
    // canceled 是终态：取消后进程退出（runCommand 返回 -1）不再回写 done
    if (!job.isRunning) return;
    job
      ..status = 'done'
      ..exitCode = exitCode
      ..finishedAt = DateTime.now()
      ..progress = 1.0;
  }

  static void fail(SandboxJob job, String error) {
    if (!job.isRunning) return;
    job
      ..status = 'failed'
      ..error = error
      ..finishedAt = DateTime.now();
  }

  /// 标取消（install 等无进程语义的作业：仅置状态，执行链自会结束）
  static void markCanceled(SandboxJob job) {
    job
      ..status = 'canceled'
      ..finishedAt = DateTime.now();
  }

  /// 取消运行中作业：exec 杀当前在途进程（[onKillCurrent] 挂点）；
  /// install 类无进程语义仅置状态——**不碰 stopCurrent**（杀的是全局
  /// 单飞进程，install 在跑时那可能是别的 exec 作业的命令）。非运行中
  /// 返回 false。
  static bool cancel(SandboxJob job) {
    if (!job.isRunning) return false;
    if (job.kind != 'exec') {
      markCanceled(job);
      return false;
    }
    final killed =
        onKillCurrent != null ? onKillCurrent!() : SandboxService.stopCurrent();
    markCanceled(job);
    return killed;
  }

  /// LRU 逐出：超 [maxJobs] 时删最旧的**已完成**作业（running 永不删）
  static void _prune() {
    final overflow = _jobs.length - maxJobs;
    if (overflow <= 0) return;
    final finished =
        _jobs.values.where((j) => !j.isRunning).toList()
          ..sort((a, b) => a.startedAt.compareTo(b.startedAt));
    for (final j in finished.take(overflow)) {
      _jobs.remove(j.id);
    }
  }

  /// 清表（单测隔离用）
  static void clear() => _jobs.clear();
}
