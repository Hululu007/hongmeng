import 'package:ds_player/plugin/player_kernel/models/long_press_boost.dart';
import 'package:flutter_test/flutter_test.dart';

/// 长按临时倍速状态机（2026-10-17 用户实锤「全屏长按 3 倍速，松手后有时
/// 仍停在 3 倍速」根修的核心不变量）：
///
/// 1. 恢复速度只认「加压前快照」，绝不读会被 setPlaybackSpeed 覆盖的
///    lastPlaybackSpeed（异步乱序时后者可能已是加压后的 3.0）；
/// 2. 重复的按下/松开事件幂等——不会把 3.0 写成新基准；
/// 3. reset 清状态不产生恢复值（换集/销毁场景由新会话自带正确速度）。
void main() {
  group('LongPressBoost 基本语义', () {
    test('按下快照基准、松开恢复原速（默认 3x 长按档）', () {
      final b = LongPressBoost();
      expect(b.boosting, isFalse);

      final target = b.press(
        currentSpeed: 1.25,
        isPlaying: true,
        autoDouble: false,
        longPressSpeed: 3.0,
      );
      expect(target, 3.0);
      expect(b.boosting, isTrue);
      expect(b.baseSpeed, 1.25);

      expect(b.release(), 1.25);
      expect(b.boosting, isFalse);
      expect(b.baseSpeed, isNull);
    });

    test('自动倍速模式 = 当前速度 ×2（不是固定 3x）', () {
      final b = LongPressBoost();
      expect(
        b.press(
          currentSpeed: 1.5,
          isPlaying: true,
          autoDouble: true,
          longPressSpeed: 3.0,
        ),
        3.0,
      );
      expect(b.release(), 1.5);
    });

    test('未播放不进加压（返回 null 且状态不变）', () {
      final b = LongPressBoost();
      expect(
        b.press(
          currentSpeed: 1.0,
          isPlaying: false,
          autoDouble: false,
          longPressSpeed: 3.0,
        ),
        isNull,
      );
      expect(b.boosting, isFalse);
    });
  });

  group('重复事件幂等（卡 3x 的核心防线）', () {
    test('重复按下不会把 3.0 写成新基准', () {
      final b = LongPressBoost();
      final first = b.press(
        currentSpeed: 1.0,
        isPlaying: true,
        autoDouble: false,
        longPressSpeed: 3.0,
      );
      expect(first, 3.0);
      // 长按期间又收到一次 press（真实场景：手势重建/KeyRepeat 边界）
      final again = b.press(
        currentSpeed: 3.0, // 已加压后的速度
        isPlaying: true,
        autoDouble: false,
        longPressSpeed: 3.0,
      );
      expect(again, isNull, reason: '已加压时再按必须幂等');
      expect(b.baseSpeed, 1.0, reason: '基准不能被 3.0 覆盖');
      expect(b.release(), 1.0);
    });

    test('重复松开只恢复一次，第二次返回 null', () {
      final b = LongPressBoost();
      final target = b.press(
        currentSpeed: 1.0,
        isPlaying: true,
        autoDouble: false,
        longPressSpeed: 3.0,
      );
      expect(target, 3.0);
      expect(b.release(), 1.0);
      expect(b.release(), isNull, reason: '重复 KeyUp/End 不能再写速度');
    });

    test('未加压时松开返回 null（不会误写默认速）', () {
      final b = LongPressBoost();
      expect(b.release(), isNull);
    });
  });

  group('事件丢失兜底', () {
    test('reset 清状态且不产生恢复值（换集/销毁交给新会话）', () {
      final b = LongPressBoost();
      final target = b.press(
        currentSpeed: 1.0,
        isPlaying: true,
        autoDouble: false,
        longPressSpeed: 3.0,
      );
      expect(target, 3.0);
      b.reset();
      expect(b.boosting, isFalse);
      expect(b.baseSpeed, isNull);
      expect(b.release(), isNull);
    });

    test('reset 后可重新加压并正确恢复', () {
      final b = LongPressBoost();
      double? pressAt(double speed) => b.press(
            currentSpeed: speed,
            isPlaying: true,
            autoDouble: false,
            longPressSpeed: 3.0,
          );
      expect(pressAt(1.0), 3.0);
      b.reset();
      expect(pressAt(1.5), 3.0, reason: 'reset 后能重新进入加压');
      expect(b.release(), 1.5, reason: '新快照生效，不是上次的 1.0');
    });
  });

  group('异常残留态', () {
    test('needsFallbackRestore：只在「加压中且无快照」时为真', () {
      final b = LongPressBoost();
      expect(b.needsFallbackRestore, isFalse);
      b.press(
        currentSpeed: 1.0,
        isPlaying: true,
        autoDouble: false,
        longPressSpeed: 3.0,
      );
      expect(b.needsFallbackRestore, isFalse, reason: '正常加压有快照');
    });
  });
}
