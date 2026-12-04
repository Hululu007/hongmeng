import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'actress_db_import.dart';
import 'actress_index_import.dart';
import 'actress_index_store_sql.dart';

/// 导入执行器签名（生产走 [ActressDbImportService]，测试注入假
/// 实现）：进度与取消都走回调，执行器本身不持有任何 UI。
typedef ActressImportRunner =
    Future<ActressImportResult> Function(
      String sourcePath, {
      required void Function(ActressImportProgress) onProgress,
      required bool Function() isCancelled,
    });

Future<ActressImportResult> _defaultActressImportRunner(
  String sourcePath, {
  required void Function(ActressImportProgress) onProgress,
  required bool Function() isCancelled,
}) {
  return const ActressDbImportService().importFile(
    sourcePath: sourcePath,
    onProgress: onProgress,
    isCancelled: isCancelled,
  );
}

/// 索引数据包导入执行器签名（生产走 [ActressIndexImportService]
/// + sqflite 索引库，测试注入假实现）：输入是格式层提取出的
/// 载荷列表（索引包是多段数据、没有单一源文件路径，与数据库
/// 导入的路径入口分开，但共用本任务的快照/忙守卫/呈现面）。
typedef ActressIndexImportRunner =
    Future<ActressImportResult> Function(
      List<({String name, List<int> bytes})> payloads, {
      required void Function(ActressImportProgress) onProgress,
      required bool Function() isCancelled,
    });

Future<ActressImportResult> _defaultActressIndexImportRunner(
  List<({String name, List<int> bytes})> payloads, {
  required void Function(ActressImportProgress) onProgress,
  required bool Function() isCancelled,
}) async {
  final store = SqfliteActressIndexStore();
  try {
    await store.open();
    final outcome = await const ActressIndexImportService().importPayloads(
      store,
      payloads,
      onProgress:
          (phase, done, total) => onProgress(
            ActressImportProgress(
              phase: phase,
              bytesRead: done,
              totalBytes: total,
            ),
          ),
      isCancelled: isCancelled,
    );
    return ActressImportResult(
      ok: outcome.ok,
      error: outcome.error,
      videos: outcome.after.videos,
      actresses: outcome.after.actresses,
      warnings: outcome.warnings,
      receipt: outcome.ok ? outcome.receipt : null,
    );
  } catch (_) {
    // 打开/写入索引库的未预期异常（存储层英文异常原文不许漏到
    // 界面）：收成中文失败结果——导入服务内部的异常已在服务层
    // 收过，这里兜的是 open/close 与服务外围。
    return const ActressImportResult(
      ok: false,
      error: '索引库打开或写入失败（可能是手机存储空间不足），'
          '已经导入的部分保留着，腾出空间后重新导入会接着补齐',
    );
  } finally {
    try {
      await store.close();
    } catch (_) {}
  }
}

enum ActressImportTaskStatus { idle, running, succeeded, failed }

/// 导入任务快照（不可变，替换式更新——同实例赋同值会被
/// ValueNotifier 相等判断短路，必须换新实例才通知）。
class ActressImportTaskSnapshot {
  final ActressImportTaskStatus status;

  /// 本轮导入的源文件路径/文件名（弹窗与小条显示用）。
  final String? sourcePath;
  final String? fileName;

  /// 最新进度（任务持有，弹窗只是消费者：弹窗销毁/最小化后
  /// 进度不丢，还原时从这里续接实时数）。
  final ActressImportProgress? progress;

  /// 完成结果（成功/失败都在此，失败带中文原因）。
  final ActressImportResult? result;

  /// 本轮开始时刻（已用时间/速率估算的基准）。
  final DateTime? startedAt;

  const ActressImportTaskSnapshot({
    this.status = ActressImportTaskStatus.idle,
    this.sourcePath,
    this.fileName,
    this.progress,
    this.result,
    this.startedAt,
  });

  bool get isRunning => status == ActressImportTaskStatus.running;

  bool get isFinished =>
      status == ActressImportTaskStatus.succeeded ||
      status == ActressImportTaskStatus.failed;
}

/// 演员库导入任务（服务层单例，2026-12-02 最小化令的落点）：
/// 导入的**所有权在服务层**，不属于任何弹窗/页面——弹窗关掉、
/// 最小化、切页，任务照跑；进度经 [snapshot] 持续发布，任何
/// 时候打开弹窗/小条都从当前值续接。
///
/// 防重入：已有任务在跑（或已完成待确认）时 [start] 不起第二
/// 个任务，直接返回在跑那轮的 Future；各入口先经呈现器
/// interceptIfBusy 还原窗口/小条。结果被确认（acknowledge）
/// 后才回到 idle、允许下一轮。
class ActressImportTask {
  ActressImportTask({
    ActressImportRunner? runner,
    ActressIndexImportRunner? indexRunner,
  }) : _runner = runner ?? _defaultActressImportRunner,
       _indexRunner = indexRunner ?? _defaultActressIndexImportRunner;

  static final ActressImportTask instance = ActressImportTask();

  final ActressImportRunner _runner;
  final ActressIndexImportRunner _indexRunner;

  final ValueNotifier<ActressImportTaskSnapshot> snapshot =
      ValueNotifier(const ActressImportTaskSnapshot());

  Future<ActressImportResult>? _inflight;
  var _cancelled = false;
  ActressImportProgress? _lastProgress;
  DateTime? _lastEmitAt;

  /// 有任务在跑或已完成待确认（入口拦截判据）。
  bool get isBusy => snapshot.value.isRunning || snapshot.value.isFinished;

  /// 起一轮导入。已忙（在跑/待确认）时不起新任务、返回在跑
  /// 那轮的 Future。
  Future<ActressImportResult> start(String sourcePath) {
    final current = snapshot.value;
    if ((current.isRunning || current.isFinished) && _inflight != null) {
      return _inflight!;
    }
    _cancelled = false;
    _lastProgress = const ActressImportProgress(phase: '正在识别');
    _lastEmitAt = null;
    final startedAt = DateTime.now();
    snapshot.value = ActressImportTaskSnapshot(
      status: ActressImportTaskStatus.running,
      sourcePath: sourcePath,
      fileName: p.basename(sourcePath),
      progress: _lastProgress,
      startedAt: startedAt,
    );
    final future = _run(sourcePath, startedAt);
    _inflight = future;
    return future;
  }

  Future<ActressImportResult> _run(String sourcePath, DateTime startedAt) async {
    final begin = snapshot.value;
    try {
      final result = await _runner(
        sourcePath,
        onProgress: _emitProgress,
        isCancelled: () => _cancelled,
      );
      snapshot.value = ActressImportTaskSnapshot(
        status: result.ok
            ? ActressImportTaskStatus.succeeded
            : ActressImportTaskStatus.failed,
        sourcePath: begin.sourcePath,
        fileName: begin.fileName,
        progress: _lastProgress,
        result: result,
        startedAt: startedAt,
      );
      return result;
    } catch (e) {
      // 执行器本体已把异常收成 result，这里只兜注入实现/未知
      // 异常：按失败收尾，原库不动的口径由执行器保证。
      final firstLine = '$e'.split('\n').first;
      final result = ActressImportResult(
        ok: false,
        error: '导入失败：$firstLine',
      );
      snapshot.value = ActressImportTaskSnapshot(
        status: ActressImportTaskStatus.failed,
        sourcePath: begin.sourcePath,
        fileName: begin.fileName,
        progress: _lastProgress,
        result: result,
        startedAt: startedAt,
      );
      return result;
    }
  }

  /// 起一轮索引数据包导入（与 [start] 共用同一快照/忙守卫：
  /// 数据库导入在跑/待确认时不起第二个任务、返回在跑那轮的
  /// Future）。载荷已在内存里（市场层提取完直接交棒），源文件
  /// 路径为空、文件名用包级说明。
  Future<ActressImportResult> startIndex(
    List<({String name, List<int> bytes})> payloads,
  ) {
    final current = snapshot.value;
    if ((current.isRunning || current.isFinished) && _inflight != null) {
      return _inflight!;
    }
    _cancelled = false;
    _lastProgress = const ActressImportProgress(phase: '正在识别');
    _lastEmitAt = null;
    final startedAt = DateTime.now();
    snapshot.value = ActressImportTaskSnapshot(
      status: ActressImportTaskStatus.running,
      fileName: '女优库索引数据包（${payloads.length} 个数据文件）',
      progress: _lastProgress,
      startedAt: startedAt,
    );
    final future = _runIndex(payloads, startedAt);
    _inflight = future;
    return future;
  }

  Future<ActressImportResult> _runIndex(
    List<({String name, List<int> bytes})> payloads,
    DateTime startedAt,
  ) async {
    final begin = snapshot.value;
    try {
      final result = await _indexRunner(
        payloads,
        onProgress: _emitProgress,
        isCancelled: () => _cancelled,
      );
      snapshot.value = ActressImportTaskSnapshot(
        status: result.ok
            ? ActressImportTaskStatus.succeeded
            : ActressImportTaskStatus.failed,
        sourcePath: begin.sourcePath,
        fileName: begin.fileName,
        progress: _lastProgress,
        result: result,
        startedAt: startedAt,
      );
      return result;
    } catch (e) {
      final firstLine = '$e'.split('\n').first;
      final result = ActressImportResult(
        ok: false,
        error: '导入失败：$firstLine',
      );
      snapshot.value = ActressImportTaskSnapshot(
        status: ActressImportTaskStatus.failed,
        sourcePath: begin.sourcePath,
        fileName: begin.fileName,
        progress: _lastProgress,
        result: result,
        startedAt: startedAt,
      );
      return result;
    }
  }

  /// 进度发布（节流）：阶段变化立即发；同阶段 100ms 内的高频
  /// 回调合并——最新值始终记在 [_lastProgress]，完成快照用它
  /// 收尾，不丢尾数。二进制直导按块回调、SQL 按批回调，逐次
  /// 换快照会把监听方刷爆（市场下载弹窗同坑口径）。
  void _emitProgress(ActressImportProgress progress) {
    _lastProgress = progress;
    final current = snapshot.value;
    if (!current.isRunning) return;
    final now = DateTime.now();
    final last = _lastEmitAt;
    if (last != null &&
        current.progress?.phase == progress.phase &&
        now.difference(last) < const Duration(milliseconds: 100)) {
      return;
    }
    _lastEmitAt = now;
    snapshot.value = ActressImportTaskSnapshot(
      status: current.status,
      sourcePath: current.sourcePath,
      fileName: current.fileName,
      progress: progress,
      startedAt: current.startedAt,
    );
  }

  /// 取消当前导入：在跑才置位；执行器在语句批/块边界查到后按
  /// 「已取消，数据库未改动」收尾（临时库删、原库不动）。
  void cancel() {
    if (snapshot.value.isRunning) _cancelled = true;
  }

  /// 结果已被用户看过/收起：回到 idle，允许下一轮导入。
  void acknowledge() {
    if (!snapshot.value.isFinished) return;
    snapshot.value = const ActressImportTaskSnapshot();
    _inflight = null;
    _lastProgress = null;
    _lastEmitAt = null;
  }
}
