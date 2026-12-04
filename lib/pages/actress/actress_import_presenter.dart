import 'dart:async';

import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/services/actress/all_files_access_gate.dart';
import 'package:ds_player/services/actress/actress_db_import.dart';
import 'package:ds_player/services/actress/actress_import_task.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';

import 'actress_all_files_prompt.dart';
import 'xp_import_dialog.dart';

/// 导入任务的当前露出面。
enum ActressImportSurface { hidden, full, mini }

/// 任务完成时的露出处置（纯函数，契约测试钉矩阵）：全窗开着 →
/// 关窗直接看结果；小条在 → 小条转完成态＋toast 一次（点小条
/// 看结果）；都没开（全窗被系统关掉等）→ 升起小条完成态＋toast，
/// 结果不丢。
enum ActressImportFinishAction {
  showResultNow,
  toastKeepMini,
  showMiniDoneWithToast,
}

ActressImportFinishAction actressImportFinishAction(
  ActressImportSurface surface,
) => switch (surface) {
  ActressImportSurface.full => ActressImportFinishAction.showResultNow,
  ActressImportSurface.mini => ActressImportFinishAction.toastKeepMini,
  ActressImportSurface.hidden => ActressImportFinishAction.showMiniDoneWithToast,
};

/// 小条点击处置（纯函数）：在跑 → 还原完整窗续看进度；已完成
/// → 打开结果。
enum ActressImportMiniTapAction { restoreFull, showResult }

ActressImportMiniTapAction actressImportMiniTapAction(bool running) =>
    running
        ? ActressImportMiniTapAction.restoreFull
        : ActressImportMiniTapAction.showResult;

/// 导入成功摘要（与旧管理页结果弹窗逐字一致）。结果带回执
/// 全文时优先用回执（索引数据包导入：逐文件三态统计＋前后
/// 计数对账，见 ActressImportResult.receipt）。
String actressImportResultSummary(ActressImportResult result) {
  final receipt = result.receipt;
  if (receipt != null && receipt.isNotEmpty) return receipt;
  return '作品 ${result.videos} 部 · 演员 ${result.actresses} 位 · '
      '播放地址 ${result.playUrls} 条'
      '${result.slimLibrary ? '（瘦身库）' : ''}'
      '${result.skipped > 0 ? '\n跳过 ${result.skipped} 条无播放地址的记录' : ''}'
      '${result.warnings.isEmpty ? '' : '\n${result.warnings.join('\n')}'}';
}

/// 演员库导入的呈现器（2026-12-02 最小化令）：管 XP 全窗与底部
/// 小条两种露出面与任务状态的对接——任务本体在服务层
/// （[ActressImportTask]），本类只管「现在该露出什么」：
///
/// - 入口点导入时任务已忙 → [interceptIfBusy] 还原窗口/小条，
///   不起第二个任务（防重入）；
/// - 全窗最小化键 → 收窗升小条，任务照跑；小条点开还原全窗，
///   进度从任务快照续接（不丢数）；
/// - 全窗被返回键等非按钮路径关掉且任务在跑 → 自动降为小条；
/// - 完成处置按 [actressImportFinishAction] 矩阵走；结果弹窗
///   关闭即确认（acknowledge），小条随之收起。
class ActressImportPresenter {
  ActressImportPresenter._();

  static const _fullTag = 'actressImportXpFull';
  static const _miniTag = 'actressImportXpMini';

  static var _surface = ActressImportSurface.hidden;
  static var _attached = false;
  static DateTime? _finishHandledAt;

  static ActressImportTask get _task => ActressImportTask.instance;

  /// 入口拦截：有导入在跑或已完成待确认时，还原窗口/小条并
  /// 返回 true（调用方直接收尾，不再走选文件/分发）。
  static bool interceptIfBusy() {
    if (!_task.isBusy) return false;
    present();
    return true;
  }

  /// 还原露出面：在跑 → 全窗；已完成待确认 → 小条完成态。
  static void present() {
    _attach();
    final s = _task.snapshot.value;
    if (s.isRunning) {
      _showFull();
    } else if (s.isFinished) {
      _showMini();
    }
  }

  static void _attach() {
    if (_attached) return;
    _attached = true;
    _task.snapshot.addListener(_onSnapshot);
  }

  static void _onSnapshot() {
    final s = _task.snapshot.value;
    if (s.isFinished &&
        s.startedAt != null &&
        _finishHandledAt != s.startedAt) {
      _finishHandledAt = s.startedAt;
      _handleFinish(s);
    } else if (s.status == ActressImportTaskStatus.idle) {
      SmartDialog.dismiss(tag: _fullTag);
      SmartDialog.dismiss(tag: _miniTag);
    }
  }

  static void _handleFinish(ActressImportTaskSnapshot s) {
    final result = s.result!;
    switch (actressImportFinishAction(_surface)) {
      case ActressImportFinishAction.showResultNow:
        _surface = ActressImportSurface.hidden;
        SmartDialog.dismiss(tag: _fullTag);
        unawaited(_showResult(s));
      case ActressImportFinishAction.toastKeepMini:
        SmartDialog.showToast(_finishToast(result));
      case ActressImportFinishAction.showMiniDoneWithToast:
        _showMini();
        SmartDialog.showToast(_finishToast(result));
    }
    // 真撞了权限墙才补弹（会话已弹过则自动抑制，不反复打扰）。
    if (!result.ok && isPermissionDeniedError(result.error)) {
      unawaited(ActressAllFilesPrompt.instance.promptIfNeeded());
    }
  }

  static String _finishToast(ActressImportResult result) {
    if (result.ok) return '导入完成';
    if (result.error?.contains('已取消') ?? false) return '已取消导入';
    return '导入未完成，点底部小条查看原因';
  }

  /// 结果弹窗（成功摘要/失败中文原因）；关掉即确认结果，小条
  /// 随 idle 变化自动收起。
  static Future<void> _showResult(ActressImportTaskSnapshot s) async {
    final result = s.result!;
    await SmartDialog.show(
      builder: (_) => XpDialog(
        title: result.ok ? '导入完成' : '导入未完成',
        content: Text(
          result.ok
              ? actressImportResultSummary(result)
              : (result.error ?? '导入失败'),
        ),
        actions: [
          TextButton(
            onPressed: () => SmartDialog.dismiss(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
    _task.acknowledge();
  }

  static void _showFull() {
    _attach();
    if (_surface == ActressImportSurface.full) return;
    SmartDialog.dismiss(tag: _miniTag);
    _surface = ActressImportSurface.full;
    unawaited(
      SmartDialog.show(
        tag: _fullTag,
        builder: (_) => XpImportDialog(
          taskSnapshot: _task.snapshot,
          onCancel: () => _task.cancel(),
          onMinimize: _showMini,
        ),
        onDismiss: _onFullDismissed,
      ),
    );
  }

  /// 全窗被非按钮路径关掉（返回键等）：任务还在跑就降为小条，
  /// 进度露出不丢。本类自己的关闭都先改过 [_surface]，不会
  /// 误触发这里。
  static void _onFullDismissed() {
    if (_surface == ActressImportSurface.full &&
        _task.snapshot.value.isRunning) {
      _surface = ActressImportSurface.hidden;
      _showMini();
    }
  }

  static void _showMini() {
    _attach();
    if (_surface == ActressImportSurface.mini) return;
    _surface = ActressImportSurface.mini;
    SmartDialog.dismiss(tag: _fullTag);
    unawaited(
      SmartDialog.show(
        tag: _miniTag,
        alignment: Alignment.bottomCenter,
        clickMaskDismiss: false,
        usePenetrate: true,
        builder: (_) => ActressImportMiniBar(
          taskSnapshot: _task.snapshot,
          onTap: _onMiniTap,
          onClose: _onMiniClose,
        ),
      ),
    );
  }

  static void _onMiniTap() {
    final s = _task.snapshot.value;
    switch (actressImportMiniTapAction(s.isRunning)) {
      case ActressImportMiniTapAction.restoreFull:
        _showFull();
      case ActressImportMiniTapAction.showResult:
        unawaited(_showResult(s));
    }
  }

  /// 小条关闭键：在跑 = 取消导入（小条留着转未完成态）；已
  /// 完成 = 收起（确认结果）。
  static void _onMiniClose() {
    final s = _task.snapshot.value;
    if (s.isRunning) {
      _task.cancel();
    } else if (s.isFinished) {
      _task.acknowledge();
    }
  }
}
