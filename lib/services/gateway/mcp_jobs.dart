/// 通用异步作业表（docs/agent/MCP-CAPABILITY-DESIGN.md §五）。
///
/// 分钟级任务（批量源检测、后续备份导出等）无法在 MCP 工具 30s 响应窗口
/// 内完成，且协议层超时**只截断响应、不取消执行**。统一模式：
/// 提交工具立即返回 `jobId` → 客户端用 `job_status` 轮询进度/输出 →
/// 需要时 `job_cancel`。
///
/// 与 `SandboxJobs` 的关系：沙盒作业表是历史先行实现（语义同构），
/// 保留不动；新增长任务一律挂本表。两者都出现在 `job_list` 的
/// `sandbox` 分区里（只读合并视图）。
library;

import 'dart:collection';

/// 单个作业
class McpJob {
  McpJob(this.id, this.kind, this.label);

  final String id;

  /// 作业类型（site_check / backup / plugin_install …）
  final String kind;

  /// 人读标签（参数摘要）
  final String label;

  final DateTime startedAt = DateTime.now();
  DateTime? finishedAt;

  /// running / done / failed / canceled
  String status = 'running';
  double? progress;
  String phase = '';
  String? error;

  /// 结果摘要（作业自有结构，`job_status` 原样回传）
  Map<String, dynamic> result = const {};

  /// 取消挂点（协作式：置标志/杀进程由创建方提供）；不可取消 = null
  void Function()? onCancel;

  bool get isRunning => status == 'running';

  /// 输出环形缓冲（行文本；超限丢最旧）
  final ListQueue<String> output = ListQueue();
  int _outputBytes = 0;

  void append(String line) {
    output.addLast(line);
    _outputBytes += line.length;
    while (_outputBytes > McpJobs.maxOutputBytes && output.isNotEmpty) {
      _outputBytes -= output.removeFirst().length;
    }
  }

  Map<String, dynamic> toJson({bool includeOutput = true}) => {
        'jobId': id,
        'kind': kind,
        'label': label,
        'status': status,
        if (progress != null) 'progress': progress,
        if (phase.isNotEmpty) 'phase': phase,
        'startedAt': startedAt.toIso8601String(),
        if (finishedAt != null) 'finishedAt': finishedAt!.toIso8601String(),
        if (error != null) 'error': error,
        if (result.isNotEmpty) 'result': result,
        if (includeOutput) 'output': output.toList(),
      };
}

/// 作业表（静态单例；LRU 只逐已完成作业）
abstract final class McpJobs {
  static const maxJobs = 16;

  /// 单作业输出缓冲上限（约 128KB）
  static const maxOutputBytes = 128 * 1024;

  static final Map<String, McpJob> _jobs = {};
  static var _seq = 0;

  static McpJob create(String kind, String label) {
    _seq += 1;
    final job = McpJob('mj-$_seq', kind, label);
    _jobs[job.id] = job;
    _prune();
    return job;
  }

  static McpJob? get(String id) => _jobs[id];

  /// 快照列表（新→旧）
  static List<McpJob> list() {
    final all = _jobs.values.toList()
      ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
    return all;
  }

  static void finish(
    McpJob job, {
    Map<String, dynamic> result = const {},
  }) {
    if (!job.isRunning) return;
    job
      ..status = 'done'
      ..progress = 1.0
      ..result = result
      ..finishedAt = DateTime.now();
  }

  static void fail(McpJob job, String error) {
    if (!job.isRunning) return;
    job
      ..status = 'failed'
      ..error = error
      ..finishedAt = DateTime.now();
  }

  static void markCanceled(McpJob job) {
    if (!job.isRunning) return;
    job
      ..status = 'canceled'
      ..finishedAt = DateTime.now();
  }

  /// 取消：先走创建方挂点（协作式停止），再置 canceled。
  /// 返回是否真的触发了取消挂点（无挂点 = false，状态仍置 canceled）。
  static bool cancel(McpJob job) {
    if (!job.isRunning) return false;
    final hook = job.onCancel;
    markCanceled(job);
    if (hook == null) return false;
    hook();
    return true;
  }

  /// LRU 逐出：超上限只删最旧的已完成作业（running 永不删）
  static void _prune() {
    final overflow = _jobs.length - maxJobs;
    if (overflow <= 0) return;
    final finished = _jobs.values.where((j) => !j.isRunning).toList()
      ..sort((a, b) => a.startedAt.compareTo(b.startedAt));
    for (final j in finished.take(overflow)) {
      _jobs.remove(j.id);
    }
  }

  /// 清表（单测隔离用）
  static void clear() => _jobs.clear();
}
