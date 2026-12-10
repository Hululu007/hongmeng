/// 直播播放器控制逻辑：进度条 / 快进快退 / 回到直播的纯 Dart 状态机。
///
/// 不碰任何原生通道与 Widget，只算数：单测直接覆盖，控制层
/// （kernel_progress_bar / kernel_bottom_bar / touch_gesture_layer）
/// 只负责把算出来的目标交给内核。
///
/// 模型（与内核上报口径一致）：
/// - [position]：内核 position 事件的当前播放点。
/// - [duration]：内核 duration 事件的窗口时长。直播流内核上报的是
///   可回看窗口的长度（例如 30 分钟时移窗口就是 1800 秒）；纯直播、
///   无窗口的流 duration 为 0——此时不可 seek，进度条只显示「直播」。
/// - 直播点（live edge）就是窗口末尾 = [duration]；快进永远不许超过它。
///
/// 移植：番茄 `fanqie-live-player-controls-1280`（f14121f）的
/// `lib/services/live_player_controls.dart` 的 LiveSeekState 部分；
/// LiveFullscreenState 不移植——DS 全屏由内核统一拥有
/// （onEnterFullScreenRequest / triggerFullScreen），控制层不另建
/// 全屏状态机。SOURCE-COMPAT #59。
library;

/// 直播进度 / seek 状态：一次快照就是一次可算的进度条。
class LiveSeekState {
  const LiveSeekState({required this.position, required this.duration});

  /// 当前播放点（内核 position 事件）。
  final Duration position;

  /// 可回看窗口时长；0 表示未知/无窗口（纯直播流）。
  final Duration duration;

  /// 快进/快退步长（秒）：与点播同口径的 10 秒定步。
  ///
  /// 注意：点播的偏好默认值已于 2026-12-08 由用户令从 10 s 收到 5 s；
  /// 直播步长仍明确 10 秒固定，不跟点播偏好走（与上游同口径）。
  static const int seekStepSeconds = 10;

  /// 落后直播点多少还算「在直播点上」：2 秒内都算追上直播。
  static const Duration liveEdgeTolerance = Duration(seconds: 2);

  /// 有窗口时长才可拖动 / 快进快退；纯直播流不可 seek。
  bool get isSeekable => duration > Duration.zero;

  /// 直播点 = 窗口末尾。
  Duration get liveEdge => duration;

  /// 落后直播点多久；不可 seek 时为 0（无从谈落后）。
  Duration get behindLive {
    if (!isSeekable) return Duration.zero;
    final behind = duration - position;
    return behind.isNegative ? Duration.zero : behind;
  }

  /// 是否已追上直播点（2 秒容差内）。
  bool get isAtLiveEdge => !isSeekable || behindLive <= liveEdgeTolerance;

  /// 进度条 0..1；纯直播流固定满格（只表示「在播」，不表示进度）。
  double get progress {
    if (!isSeekable) return 1;
    if (duration.inMilliseconds <= 0) return 1;
    return (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
  }

  /// 把任意目标夹进窗口 [0, 直播点]；不可 seek 时原地不动。
  Duration clampToWindow(Duration target) {
    if (!isSeekable) return position;
    if (target.isNegative) return Duration.zero;
    if (target > duration) return duration;
    return target;
  }

  /// ±步长跳转：[direction] 只取正负号，步长固定 10 秒；快进夹在直播点。
  Duration step(int direction) {
    final delta = Duration(
      seconds: direction.isNegative ? -seekStepSeconds : seekStepSeconds,
    );
    return clampToWindow(position + delta);
  }

  /// 左右滑动的目标：按滑动距离占屏宽的比例映射整个窗口时长。
  /// [dx] > 0 向右 = 快进，[dx] < 0 向左 = 快退；不可 seek 时返回 null。
  Duration? dragTarget({required double dx, required double width}) {
    if (!isSeekable || width <= 0) return null;
    final deltaMs = (dx / width * duration.inMilliseconds).round();
    return clampToWindow(position + Duration(milliseconds: deltaMs));
  }

  /// 拖动/步进后的提示文案：相对当前位置的变化秒数。
  static String seekHint(Duration from, Duration to) {
    final delta = to - from;
    if (delta == Duration.zero) return '已到直播点';
    final seconds = delta.inSeconds.abs();
    return delta.isNegative ? '快退 $seconds 秒' : '快进 $seconds 秒';
  }

  /// mm:ss / hh:mm:ss（进度条两侧的时间标签）。
  static String formatTime(Duration value) {
    final totalSeconds = value.inSeconds;
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    if (hours > 0) return '$hours:$mm:$ss';
    return '$mm:$ss';
  }
}
