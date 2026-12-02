/// 播放失败恢复链＋播放健康看门狗（纯逻辑、无 IO，可单测）。
///
/// 口径对齐火蚁播放链（2026-12-02 用户令「播放逻辑全部按照火蚁那套来」）：
/// 一次播放失败后不直接落错误态，先走恢复链——同线路重新解析一次
/// （宽容网络抖动/瞬时限流），仍失败才逐条换线路，整链尝试次数有上限；
/// 播放中进度冻结由 [PlaybackHealth] 判定卡顿，同样进恢复链。
/// 宿主编排在 DetailController，本文件只做决策不做 IO。
library;

/// 恢复链下一步动作。
enum PlaybackRecoveryAction {
  /// 同线路重新解析一次（宽容第一层）。
  refresh,

  /// 换下一条线路试播（宽容第二层）。
  alternative,

  /// 恢复链耗尽，落错误态。
  stop,
}

/// 一条失败链的恢复状态机：换集/用户手动起播时 reset 新建。
class PlaybackRecovery {
  /// 一条失败链里最多尝试的次数：先原线路重新解析 1 次，再逐条换线。
  static const maxAttempts = 6;

  int _attempts = 0;
  bool _refreshed = false;

  /// 已消耗的尝试次数（诊断/测试用）。
  int get attempts => _attempts;

  void reset() {
    _attempts = 0;
    _refreshed = false;
  }

  /// 决定下一步。[hasAlternative] = 当前线路之后还有没试过的线路。
  PlaybackRecoveryAction next({required bool hasAlternative}) {
    if (_attempts >= maxAttempts) {
      return PlaybackRecoveryAction.stop;
    }
    // 宽容第一层：先在同一线路上重新解析一次。网络抖动、瞬时限流、
    // 加载慢大多重连即恢复，不该一次异常就误判死线路、跳到别的线路。
    if (!_refreshed) {
      _attempts++;
      _refreshed = true;
      return PlaybackRecoveryAction.refresh;
    }
    // 宽容第二层：原线路重试仍失败，才逐条切换到备用线路。
    if (hasAlternative) {
      _attempts++;
      return PlaybackRecoveryAction.alternative;
    }
    return PlaybackRecoveryAction.stop;
  }
}

/// 播放中卡顿判定：正在播放＋前台＋进度冻结满 [stallTimeout] 判卡顿。
/// 首帧未出画阶段不归它管（宿主另有首帧 watchdog＋降级状态机）；
/// 本判定只喂「已出画后进度停住」的形态。每次调用都喂最新位置，
/// 位置一变即重新计时。
class PlaybackHealth {
  static const stallTimeout = Duration(seconds: 20);

  Duration? _position;
  DateTime? _lastProgress;

  void reset() {
    _position = null;
    _lastProgress = null;
  }

  bool stalled({
    required Duration position,
    required bool playing,
    required bool foreground,
    required DateTime now,
  }) {
    if (!playing || !foreground || position != _position) {
      _position = position;
      _lastProgress = now;
      return false;
    }
    _lastProgress ??= now;
    return now.difference(_lastProgress!) >= stallTimeout;
  }
}
