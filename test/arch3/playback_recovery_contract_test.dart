import 'package:ds_player/services/player/playback_recovery.dart';
import 'package:flutter_test/flutter_test.dart';

/// 播放恢复链契约（2026-12-02 火蚁口径对齐批1）：
/// - 恢复链顺序定死：同线重解析 1 次 → 逐线试播 → 耗尽 stop
/// - 整链尝试上限 6 次（含重解析），超限恒 stop
/// - 无备用线路时重解析后直接 stop
/// - 播放健康看门狗：playing＋前台＋进度冻结满 20s 才判卡顿；
///   进度变化/暂停/后台任一出现即重新计时
void main() {
  group('PlaybackRecovery 恢复链', () {
    test('首步恒为同线重解析，其后逐线，耗尽 stop', () {
      final r = PlaybackRecovery();
      expect(r.next(hasAlternative: true), PlaybackRecoveryAction.refresh);
      expect(r.next(hasAlternative: true), PlaybackRecoveryAction.alternative);
      expect(r.next(hasAlternative: true), PlaybackRecoveryAction.alternative);
    });

    test('无备用线路：重解析一次后 stop', () {
      final r = PlaybackRecovery();
      expect(r.next(hasAlternative: false), PlaybackRecoveryAction.refresh);
      expect(r.next(hasAlternative: false), PlaybackRecoveryAction.stop);
    });

    test('整链上限 6 次：六步之后恒 stop', () {
      final r = PlaybackRecovery();
      var steps = 0;
      while (r.next(hasAlternative: true) != PlaybackRecoveryAction.stop) {
        steps++;
      }
      expect(steps, PlaybackRecovery.maxAttempts);
      expect(r.next(hasAlternative: true), PlaybackRecoveryAction.stop);
    });

    test('reset 后重新从重解析开始', () {
      final r = PlaybackRecovery();
      r.next(hasAlternative: true);
      r.next(hasAlternative: true);
      r.reset();
      expect(r.attempts, 0);
      expect(r.next(hasAlternative: true), PlaybackRecoveryAction.refresh);
    });
  });

  group('PlaybackHealth 健康看门狗', () {
    final t0 = DateTime(2026, 12, 2, 12);

    test('进度冻结满 20s 判卡顿，未满不判', () {
      final h = PlaybackHealth();
      expect(
        h.stalled(
          position: const Duration(seconds: 30),
          playing: true,
          foreground: true,
          now: t0,
        ),
        isFalse,
      );
      expect(
        h.stalled(
          position: const Duration(seconds: 30),
          playing: true,
          foreground: true,
          now: t0.add(const Duration(seconds: 19)),
        ),
        isFalse,
      );
      expect(
        h.stalled(
          position: const Duration(seconds: 30),
          playing: true,
          foreground: true,
          now: t0.add(const Duration(seconds: 20)),
        ),
        isTrue,
      );
    });

    test('进度变化重新计时', () {
      final h = PlaybackHealth();
      h.stalled(
        position: const Duration(seconds: 30),
        playing: true,
        foreground: true,
        now: t0,
      );
      expect(
        h.stalled(
          position: const Duration(seconds: 31),
          playing: true,
          foreground: true,
          now: t0.add(const Duration(seconds: 25)),
        ),
        isFalse,
      );
    });

    test('暂停或后台不判卡顿且重新计时', () {
      final h = PlaybackHealth();
      h.stalled(
        position: const Duration(seconds: 30),
        playing: true,
        foreground: true,
        now: t0,
      );
      expect(
        h.stalled(
          position: const Duration(seconds: 30),
          playing: false,
          foreground: true,
          now: t0.add(const Duration(seconds: 30)),
        ),
        isFalse,
      );
      expect(
        h.stalled(
          position: const Duration(seconds: 30),
          playing: true,
          foreground: false,
          now: t0.add(const Duration(seconds: 60)),
        ),
        isFalse,
      );
      // 回前台继续播、进度仍冻结：从回前台时刻重新计 20s
      expect(
        h.stalled(
          position: const Duration(seconds: 30),
          playing: true,
          foreground: true,
          now: t0.add(const Duration(seconds: 79)),
        ),
        isFalse,
      );
      expect(
        h.stalled(
          position: const Duration(seconds: 30),
          playing: true,
          foreground: true,
          now: t0.add(const Duration(seconds: 80)),
        ),
        isTrue,
      );
    });
  });
}
