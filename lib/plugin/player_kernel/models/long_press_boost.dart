/// 长按临时倍速的状态机（纯逻辑，无平台依赖，单测直入）。
///
/// 2026-10-17 用户实锤「全屏长按临时 3 倍速，有时松手后仍停在 3 倍速」。
/// 旧实现用 `lastPlaybackSpeed` 当恢复基准，而三内核的 setPlaybackSpeed
/// 每次调用都把 `lastPlaybackSpeed` 覆盖成「当前速度」——加压与恢复两次
/// 异步调用只要乱序，恢复参数就可能读到加压后的 3.0，于是「恢复」到 3.0
/// 并永久卡住；此外手势事件可能丢失（LongPressGestureRecognizer 在已
/// accepted 后被 reject 只 `_reset()`，既不发 onLongPressEnd 也不发
/// onLongPressCancel），状态再无复位机会。
///
/// 定式：加压前速度**只在进入加压时快照一次**，恢复只认这份快照，
/// 且与「是否处于加压」严格配对（重复松开/重复按下都不会把 3x 写成基准）。
class LongPressBoost {
  double? _base;
  bool _boosting = false;

  bool get boosting => _boosting;

  /// 加压前速度快照（未在加压时 null）
  double? get baseSpeed => _base;

  /// 是否「进过加压但快照异常缺失」（旧版本残留态：标志 true 无基准）。
  /// 调用方据此把速度退回默认值，不能让播放器停在三倍速上。
  bool get needsFallbackRestore => _boosting && _base == null;

  /// 按下：进入加压并返回要应用的目标速度；不该加压（已在加压/未播放）返回 null。
  ///
  /// [currentSpeed] 调用方传入当前实际速度；[autoDouble] = 设置里的「自动
  /// 倍速」（×2），否则用 [longPressSpeed]。
  double? press({
    required double currentSpeed,
    required bool isPlaying,
    required bool autoDouble,
    required double longPressSpeed,
  }) {
    // 已在加压：幂等（防长按重复事件把 3x 写成基准 → 松手恢复成 3x）
    if (_boosting || !isPlaying) return null;
    _base = currentSpeed;
    _boosting = true;
    return autoDouble ? currentSpeed * 2 : longPressSpeed;
  }

  /// 松开：退出加压并返回恢复速度；本来没加压返回 null。
  ///
  /// 返回 null 有两种含义（调用方用 [boosting] 区分）：从未加压 → 什么都不做；
  /// 加压中但快照缺失（异常残留态）→ 应退回默认速度，不能停在加压速上。
  double? release() {
    if (!_boosting) return null;
    final base = _base;
    _boosting = false;
    _base = null;
    return base;
  }

  /// 事件丢失兜底：无条件清状态（不产生恢复速度——调用点自行决定是否
  /// 写速度；换集/销毁场景新会话自带正确速度，不该再写）。
  void reset() {
    _boosting = false;
    _base = null;
  }
}
