import 'package:ds_player/plugin/player_kernel/gesture/touch_gesture_math.dart';
import 'package:ds_player/plugin/player_kernel/models/double_tap_type.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 触摸手势纯函数检查（docs/player/TOUCH-GESTURE-DESIGN.md §4.3）
void main() {
  group('分区判定', () {
    test('竖滑三分区：左 1/3 亮度 / 中切集 / 右音量', () {
      expect(TouchGestureMath.zoneOf(100, 1080), SlideZone.left);
      expect(TouchGestureMath.zoneOf(360, 1080), SlideZone.center); // 恰 1/3
      expect(TouchGestureMath.zoneOf(540, 1080), SlideZone.center);
      expect(TouchGestureMath.zoneOf(720, 1080), SlideZone.right); // 恰 2/3
      expect(TouchGestureMath.zoneOf(1000, 1080), SlideZone.right);
      // 宽度异常兜底（锁定期尺寸未就绪）
      expect(TouchGestureMath.zoneOf(100, 0), SlideZone.center);
    });

    test('双击分区：1/4·1/2·1/4（MPV 口径）', () {
      expect(TouchGestureMath.doubleTapZoneOf(100, 1080), DoubleTapType.left);
      expect(TouchGestureMath.doubleTapZoneOf(270, 1080), DoubleTapType.center);
      expect(TouchGestureMath.doubleTapZoneOf(540, 1080), DoubleTapType.center);
      expect(
        TouchGestureMath.doubleTapZoneOf(810, 1080),
        DoubleTapType.right,
      ); // 恰 3/4
    });

    test('四边 24 禁区：边缘内触发、禁区外不触发', () {
      const size = Size(1080, 600);
      expect(TouchGestureMath.isEdge(const Offset(10, 300), size), isTrue);
      expect(TouchGestureMath.isEdge(const Offset(540, 5), size), isTrue);
      expect(TouchGestureMath.isEdge(const Offset(1075, 300), size), isTrue);
      expect(TouchGestureMath.isEdge(const Offset(540, 598), size), isTrue);
      // 恰好 24 不算边缘（< 严格小于）
      expect(TouchGestureMath.isEdge(const Offset(24, 300), size), isFalse);
      expect(TouchGestureMath.isEdge(const Offset(540, 300), size), isFalse);
    });
  });

  group('模式锁定', () {
    test('起步死区 20：任一分量达标即锁定', () {
      expect(TouchGestureMath.passedLock(19, 19), isFalse);
      expect(TouchGestureMath.passedLock(20, 0), isTrue);
      expect(TouchGestureMath.passedLock(0, -25), isTrue);
    });

    test('3:1 横竖判定：斜滑不误触', () {
      expect(TouchGestureMath.horizontalWins(30, 9), isTrue);
      expect(TouchGestureMath.horizontalWins(30, 11), isFalse);
      expect(TouchGestureMath.horizontalWins(-40, 5), isTrue);
      expect(TouchGestureMath.horizontalWins(10, -35), isFalse);
    });
  });

  group('增量计算', () {
    test('亮度：上滑变亮，滑 3 屏高走完量程，clamp [0,1]', () {
      final up = TouchGestureMath.brightnessTarget(0.5, -180, 600);
      expect(up, closeTo(0.6, 1e-9)); // 上滑 30% 屏高 = +10%
      final down = TouchGestureMath.brightnessTarget(0.5, 180, 600);
      expect(down, closeTo(0.4, 1e-9));
      expect(TouchGestureMath.brightnessTarget(0.2, -1500, 600), 1.0);
      expect(TouchGestureMath.brightnessTarget(0.2, 1200, 600), 0.0);
      // 高度异常兜底不越界
      expect(TouchGestureMath.brightnessTarget(0.7, -100, 0), 0.7);
    });

    test('音量：滑半屏高走完量程，clamp [0, max]', () {
      final up = TouchGestureMath.volumeTarget(0.4, -150, 600, 1.0);
      expect(up, closeTo(0.9, 1e-9)); // 上滑 25% 屏高 = +50%
      final down = TouchGestureMath.volumeTarget(0.4, 100, 600, 1.0);
      expect(down, closeTo(0.0667, 1e-3)); // 下滑 1/6 屏高 = -33.3%
      expect(TouchGestureMath.volumeTarget(0.5, -1000, 600, 1.0), 1.0);
      expect(TouchGestureMath.volumeTarget(0.5, 1000, 600, 1.0), 0.0);
      expect(TouchGestureMath.volumeTarget(0.5, -2400, 600, 15.0), 8.5);
    });

    test('seek：绝对模式满宽 = sliderScale，clamp [0, 时长]', () {
      // 绝对模式默认：满宽 90s → 1/10 宽 = 9s
      expect(
        TouchGestureMath.seekTargetMs(60000, 108, 1080, 90000, 600000),
        69000,
      );
      // 左滑回退
      expect(
        TouchGestureMath.seekTargetMs(60000, -108, 1080, 90000, 600000),
        51000,
      );
      // 0/片尾 clamp
      expect(
        TouchGestureMath.seekTargetMs(1000, -500, 1080, 90000, 600000),
        0,
      );
      expect(
        TouchGestureMath.seekTargetMs(599000, 500, 1080, 90000, 600000),
        600000,
      );
      // 宽度异常兜底
      expect(
        TouchGestureMath.seekTargetMs(60000, 500, 0, 90000, 600000),
        60000,
      );
    });

    test('切集方向：上滑 = 下一集', () {
      expect(TouchGestureMath.episodeSwipeIsNext(-80), isTrue);
      expect(TouchGestureMath.episodeSwipeIsNext(80), isFalse);
    });
  });
}
