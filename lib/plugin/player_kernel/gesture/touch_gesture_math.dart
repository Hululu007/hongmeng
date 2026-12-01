import 'dart:ui' show Offset, Size;

import 'package:ds_player/plugin/player_kernel/models/double_tap_type.dart';

/// 触摸手势纯函数（docs/player/TOUCH-GESTURE-DESIGN.md §3）：
/// 方向锁定 / 三分区 / 双击分区 / 三类增量计算 / 边缘禁区。
/// Exo·IJK 共享手势层与单测共用；MPV 内核自带同语义实现（边缘 25px）
/// 保持不动，不从此处 import。
abstract final class TouchGestureMath {
  /// 方向锁定起步阈值（FongMi 同款 20dp），滑动不足此距离不触发任何滑动手势
  static const double lockThreshold = 20;

  /// 横竖判定比（MPV 同款 3:1，斜滑防误触）
  static const double axisRatio = 3;

  /// 四边禁区（FongMi 24dp；MPV 现行 25 量级一致）
  static const double edgeGuard = 24;

  /// 竖屏切集触发位移（Exo/IJK 现行值）
  static const double episodeSwipeTrigger = 60;

  /// 竖滑分区（三分区，与 MPV 口径一致）
  static SlideZone zoneOf(double dx, double width) {
    if (width <= 0) return SlideZone.center;
    final third = width / 3;
    if (dx < third) return SlideZone.left;
    if (dx < third * 2) return SlideZone.center;
    return SlideZone.right;
  }

  /// 双击分区（MPV 口径 1/4·1/2·1/4，中央暂停区比旧 Exo 1/3 分割更大）
  static DoubleTapType doubleTapZoneOf(double dx, double width) {
    if (width <= 0) return DoubleTapType.center;
    if (dx < width / 4) return DoubleTapType.left;
    if (dx < width * 3 / 4) return DoubleTapType.center;
    return DoubleTapType.right;
  }

  /// 起步点是否落在四边禁区（防系统边缘返回/全面屏手势误触）
  static bool isEdge(Offset local, Size size, {double edge = edgeGuard}) {
    return local.dx < edge ||
        local.dy < edge ||
        local.dx > size.width - edge ||
        local.dy > size.height - edge;
  }

  /// 累计位移能否锁定手势模式
  static bool passedLock(double cumDx, double cumDy) {
    return cumDx.abs() >= lockThreshold || cumDy.abs() >= lockThreshold;
  }

  /// 水平分量显著胜出（3:1）
  static bool horizontalWins(double cumDx, double cumDy) {
    return cumDx.abs() > axisRatio * cumDy.abs();
  }

  /// 亮度目标值：上滑（cumDy<0）变亮，滑 3 屏高走完 0→1 全量程（MPV 同款）
  static double brightnessTarget(double start, double cumDy, double height) {
    if (height <= 0) return start.clamp(0.0, 1.0);
    return (start - cumDy / (height * 3)).clamp(0.0, 1.0);
  }

  /// 音量目标值：滑半屏高走完全量程（MPV 同款）
  static double volumeTarget(
    double start,
    double cumDy,
    double height,
    double maxVolume,
  ) {
    if (height <= 0) return start.clamp(0.0, maxVolume);
    return (start - cumDy / (height * 0.5)).clamp(0.0, maxVolume);
  }

  /// seek 目标毫秒：绝对/相对口径统一走基类 sliderScale（满宽 = sliderScale）
  static int seekTargetMs(
    int startMs,
    double cumDx,
    double width,
    num sliderScale,
    int durationMs,
  ) {
    if (width <= 0) return startMs;
    final target = startMs + sliderScale * cumDx / width;
    return target.clamp(0, durationMs).round();
  }

  /// 切集方向：上滑（cumDy<0）= 下一集
  static bool episodeSwipeIsNext(double cumDy) => cumDy < 0;
}

/// 竖滑落点分区
enum SlideZone { left, center, right }
