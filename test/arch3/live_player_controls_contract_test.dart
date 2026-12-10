/// 直播播放器控制纯函数层契约（SOURCE-COMPAT #59，移植番茄
/// `fanqie-live-player-controls-1280` f14121f 的 LiveSeekState 部分；
/// LiveFullscreenState 不移植——DS 全屏由内核统一拥有）。
/// 本机无钉版 Flutter 工具链时未执行，待 CI 跑：
///   flutter test --no-pub test/arch3/live_player_controls_contract_test.dart
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/live_player_controls.dart';

void main() {
  group('LiveSeekState', () {
    test('窗口流：可 seek，直播点=窗口末尾，落后 2 秒内算在直播点', () {
      const window = Duration(seconds: 1800);
      const s = LiveSeekState(
        position: Duration(seconds: 1700),
        duration: window,
      );
      expect(s.isSeekable, isTrue);
      expect(s.liveEdge, window);
      expect(s.behindLive, const Duration(seconds: 100));
      expect(s.isAtLiveEdge, isFalse);
      expect(
        const LiveSeekState(
          position: Duration(seconds: 1798),
          duration: window,
        ).isAtLiveEdge,
        isTrue,
      );
      expect(
        const LiveSeekState(
          position: Duration(seconds: 1797),
          duration: window,
        ).isAtLiveEdge,
        isFalse,
      );
    });

    test('纯直播流：不可 seek，progress 满格，算在直播点', () {
      const pure = LiveSeekState(
        position: Duration.zero,
        duration: Duration.zero,
      );
      expect(pure.isSeekable, isFalse);
      expect(pure.behindLive, Duration.zero);
      expect(pure.isAtLiveEdge, isTrue);
      expect(pure.progress, 1.0);
      expect(pure.step(1), Duration.zero);
      expect(pure.dragTarget(dx: 100, width: 400), isNull);
    });

    test('step：±10 秒固定，快进夹在直播点，快退夹到 0', () {
      const window = Duration(seconds: 1800);
      const s = LiveSeekState(
        position: Duration(seconds: 1700),
        duration: window,
      );
      expect(s.step(1), const Duration(seconds: 1710));
      expect(s.step(-1), const Duration(seconds: 1690));
      expect(
        const LiveSeekState(
          position: Duration(seconds: 1799),
          duration: window,
        ).step(1),
        window,
      );
      expect(
        const LiveSeekState(
          position: Duration(seconds: 5),
          duration: window,
        ).step(-1),
        Duration.zero,
      );
      expect(LiveSeekState.seekStepSeconds, 10);
    });

    test('dragTarget：按滑动比例映射窗口，超窗夹住', () {
      const window = Duration(seconds: 1800);
      const s = LiveSeekState(
        position: Duration(seconds: 1700),
        duration: window,
      );
      expect(s.dragTarget(dx: 200, width: 400), window);
      expect(
        s.dragTarget(dx: -200, width: 400),
        const Duration(seconds: 800),
      );
      expect(s.dragTarget(dx: 100, width: 0), isNull);
    });

    test('clampToWindow：负数到 0，超窗到直播点', () {
      const window = Duration(seconds: 1800);
      const s = LiveSeekState(
        position: Duration(seconds: 1700),
        duration: window,
      );
      expect(s.clampToWindow(const Duration(seconds: -5)), Duration.zero);
      expect(s.clampToWindow(const Duration(seconds: 9999)), window);
    });

    test('seekHint / formatTime', () {
      expect(
        LiveSeekState.seekHint(
          const Duration(seconds: 100),
          const Duration(seconds: 110),
        ),
        '快进 10 秒',
      );
      expect(
        LiveSeekState.seekHint(
          const Duration(seconds: 110),
          const Duration(seconds: 100),
        ),
        '快退 10 秒',
      );
      expect(
        LiveSeekState.seekHint(
          const Duration(seconds: 100),
          const Duration(seconds: 100),
        ),
        '已到直播点',
      );
      expect(
        LiveSeekState.formatTime(const Duration(seconds: 65)),
        '01:05',
      );
      expect(
        LiveSeekState.formatTime(const Duration(seconds: 3661)),
        '1:01:01',
      );
      expect(LiveSeekState.formatTime(Duration.zero), '00:00');
    });
  });
}
