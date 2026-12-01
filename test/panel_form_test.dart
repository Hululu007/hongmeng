import 'dart:ui' show Size;

import 'package:ds_player/plugin/player_kernel/panel_form.dart';
import 'package:flutter_test/flutter_test.dart';

/// 播放器弹层形态判据（2026-10-18 用户实截实锤）：
/// 只能看「全屏 + 屏幕是否横置」，绝不能看视频方向——刷剧模式下横屏剧
/// 也是竖屏页面里 letterbox 播放，用 isVertical 判会弹出右侧窄栏。
void main() {
  const portrait = Size(1080, 2400);
  const landscape = Size(2400, 1080);

  group('playerPanelUsesSideSheet', () {
    test('横屏全屏 = 侧栏', () {
      expect(
        playerPanelUsesSideSheet(fullScreen: true, viewport: landscape),
        isTrue,
      );
    });

    test('竖屏全屏 = 底部弹层（刷剧形态，横屏剧也是竖屏页面）', () {
      expect(
        playerPanelUsesSideSheet(fullScreen: true, viewport: portrait),
        isFalse,
      );
    });

    test('非全屏（内嵌详情页）= 底部弹层', () {
      expect(
        playerPanelUsesSideSheet(fullScreen: false, viewport: portrait),
        isFalse,
      );
      expect(
        playerPanelUsesSideSheet(fullScreen: false, viewport: landscape),
        isFalse,
      );
    });

    test('binge 恒底部弹层（即使视口横置）', () {
      expect(
        playerPanelUsesSideSheet(
          fullScreen: true,
          viewport: landscape,
          binge: true,
        ),
        isFalse,
      );
    });
  });
}
