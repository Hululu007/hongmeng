import 'dart:async';

import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;

import 'package:ds_player/utils/storage_pref.dart';

/// 解码闸门（M1b/T8，docs/infra/IMAGE-PY-PERF-DEV-PLAN.md §4）。
///
/// 问题：图片字节就绪后 N 张卡片在同一帧各自 `setState` 建 `Image`，引擎
/// 同刻提交 N 个解码任务 → 帧尖峰（滚动掉帧主源之一）。
///
/// 方案：**纯计数槽位 + 按帧错峰放行**，不改渲染路径（仍 `FileImage`）。
/// - 并发上限 = `Pref.imageWorkers`（与下载并发同源，D1 口径）
/// - 每帧最多放行 `Pref.imageDecodeGatePerFrame` 张（默认 2），把「同刻
///   提交 100 个解码」摊到多个帧
/// - 同 URL 已在途/已上屏 → 直接放行不占槽（同图只解一次，多卡共享）
///
/// **防死锁纪律（评审 Q3）**：槽位释放只有两个出口——
/// ①首帧回调（`frameBuilder` 收到 `frame != null`）；
/// ②dispose 时的 abandoned 兜底（已占槽未放行 → 标记后由放行时刻补释放）。
/// 任何新增分支必须走其一，否则槽被占死、后续图永不显示。
///
/// 关闭时（默认，等 E3 数据）`acquire` 立即放行，零开销、行为与改造前一致。
abstract final class ImageDecodeGate {
  /// 在途解码槽位（占用中）；释放即移除
  static final _inFlight = <String>{};

  /// 排队等槽的请求（FIFO）；dispose 时可撤销
  static final _waiting = <_Waiter>[];

  /// 被撤销的 waiter（dispose 时标记；轮到它直接丢弃并释放）
  static bool _pumping = false;

  /// debug 打点：本会话峰值在途解码数（T8 §4）
  static int peakInFlight = 0;

  /// 申请一个解码槽。返回 release 回调（幂等，多次调用只释放一次）。
  ///
  /// [url] 为去重键：同 URL 已有在途槽则**不占新槽**，直接返回不可重入的
  /// 空 release（该 url 的首帧由最初那张卡负责释放）。
  static Future<void Function()> acquire(String url) async {
    if (!Pref.imageDecodeGate) return _noop;

    // 同 URL 已在途：共享解码，不占新槽（多卡同图场景）
    if (_inFlight.contains(url)) return _noop;

    final waiter = _Waiter(url);
    if (_inFlight.length >= Pref.imageWorkers) {
      _waiting.add(waiter);
      await waiter.done.future; // 排到/被撤销后返回
      if (waiter.cancelled) return _noop;
    } else {
      _inFlight.add(url);
    }

    var released = false;
    _bumpPeak();
    return () {
      if (released) return; // 幂等（首帧 + abandoned 双出口可能都到）
      released = true;
      _release(url);
    };
  }

  /// dispose 时撤销：排队中的直接移除；已占槽的交给调用方在首帧补释放
  /// （调用方持 release 闭包，abandoned 场景由它释放）
  static void cancelWaiting(String url) {
    if (!Pref.imageDecodeGate) return;
    _waiting.removeWhere((w) {
      if (w.url != url) return false;
      w.cancelled = true;
      if (!w.done.isCompleted) w.done.complete();
      return true;
    });
  }

  static void _release(String url) {
    _inFlight.remove(url);
    _pump();
  }

  static void _bumpPeak() {
    if (!kDebugMode) return;
    if (_inFlight.length > peakInFlight) {
      peakInFlight = _inFlight.length;
      debugPrint('[img_gate] peak in-flight decode = $peakInFlight');
    }
  }

  /// 按帧错峰放行：每帧最多放行 N 个排队项，对齐 SchedulerBinding 帧回调
  static void _pump() {
    if (_pumping || _waiting.isEmpty) return;
    _pumping = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _pumping = false;
      var allow = Pref.imageDecodeGatePerFrame;
      while (allow > 0 && _waiting.isNotEmpty) {
        final w = _waiting.removeAt(0);
        if (w.cancelled) continue; // 撤销项直接丢弃（不占槽、不再等）
        _inFlight.add(w.url);
        _bumpPeak();
        if (!w.done.isCompleted) w.done.complete();
        allow--;
      }
      if (_waiting.isNotEmpty) _pump(); // 还有排队的，下一帧继续
    });
  }

  /// 会话重置（测试/诊断用）：清空全部状态
  static void reset() {
    _inFlight.clear();
    for (final w in _waiting) {
      if (!w.done.isCompleted) w.done.complete();
    }
    _waiting.clear();
    _pumping = false;
    peakInFlight = 0;
  }

  /// 当前在途数（测试断言用）
  static int get inFlightCount => _inFlight.length;

  /// 当前排队数（测试断言用）
  static int get waitingCount => _waiting.length;

  static void _noop() {}
}

class _Waiter {
  _Waiter(this.url);

  final String url;
  final Completer<void> done = Completer<void>();
  bool cancelled = false;
}
