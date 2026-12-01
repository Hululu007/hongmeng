import 'package:ds_player/services/music/music_widget_spec.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// 球↔条几何换算（docs/music/MUSIC-BALL-FUSION-DESIGN.md §四）：球心 y = 条中心 y
/// 的展开/收起往返 + 上下安全区 clamp + 贴边半隐露出宽度
void main() {
  const barH = kMusicBarHeight; // 64
  const ballSize = kMusicBallSize; // 56
  const screen = Size(392, 840);
  const pad = EdgeInsets.fromLTRB(0, 32, 0, 24); // 状态栏/导航条

  group('球心 y → 条顶 y（barTopForBallCenterY）', () {
    test('屏中部：条中心 = 球心', () {
      const cy = 400.0;
      final top = barTopForBallCenterY(cy,
          barH: barH, minTop: pad.top + 8, maxTop: 840 - pad.bottom - barH - kMusicFuseHeight);
      expect(top, cy - barH / 2);
    });

    test('球贴顶：条顶 clamp 到状态栏下方（minTop）', () {
      final minTop = pad.top + 8; // 40
      final top = barTopForBallCenterY(pad.top + 4,
          barH: barH, minTop: minTop, maxTop: 600);
      expect(top, minTop);
    });

    test('球贴底：条顶 clamp 到熔断区上方（maxTop）', () {
      final maxTop = screen.height - pad.bottom - barH - kMusicFuseHeight;
      final top = barTopForBallCenterY(screen.height - 10,
          barH: barH, minTop: 0, maxTop: maxTop);
      expect(top, maxTop);
      // 条底不得侵入熔断区
      expect(top + barH, lessThanOrEqualTo(maxTop + barH));
    });
  });

  group('条顶 y → 收起后球心 y（ballCenterYForBarTop）', () {
    test('条中心 = 球心（往返一致）', () {
      const cy = 380.0;
      final barTop = barTopForBallCenterY(cy,
          barH: barH, minTop: 40, maxTop: 600);
      final cy2 = ballCenterYForBarTop(barTop,
          barH: barH, minCenterY: 40 + ballSize / 2, maxCenterY: 800 - 36);
      expect(cy2, cy);
    });

    test('clamp 后往返：球心落在安全区内且等于 clamp 后条中心', () {
      final minCy = pad.top + 8 + ballSize / 2;
      final maxCy = screen.height - pad.bottom - 8 - ballSize / 2;
      final barTop = barTopForBallCenterY(screen.height - 10,
          barH: barH, minTop: pad.top + 8, maxTop: 600);
      final cy = ballCenterYForBarTop(barTop,
          barH: barH, minCenterY: minCy, maxCenterY: maxCy);
      expect(cy, inInclusiveRange(minCy, maxCy));
      expect(cy, barTop + barH / 2);
    });
  });

  group('贴边半隐渲染（dockedBallLeft）', () {
    test('左贴边：露出 ${kMusicDockVisible}dp，其余探出屏幕', () {
      final left = dockedBallLeft(
          leftEdge: true,
          screenW: screen.width,
          pad: pad,
          size: ballSize,
          visible: kMusicDockVisible);
      // 可见宽度 = (left + size) - pad.left
      final visible = left + ballSize - pad.left;
      expect(visible, kMusicDockVisible);
    });

    test('右贴边：露出 ${kMusicDockVisible}dp', () {
      final left = dockedBallLeft(
          leftEdge: false,
          screenW: screen.width,
          pad: pad,
          size: ballSize,
          visible: kMusicDockVisible);
      // 可见宽度 = screenW - pad.right - left
      final visible = screen.width - pad.right - left;
      expect(visible, kMusicDockVisible);
    });

    test('收拢量恒定：半隐 left = 全态 left - (size - visible)，球位不丢', () {
      final dockLeft = dockedBallLeft(
          leftEdge: true,
          screenW: screen.width,
          pad: EdgeInsets.zero,
          size: ballSize,
          visible: kMusicDockVisible);
      expect(dockLeft, -(ballSize - kMusicDockVisible));
      expect(ballSize - kMusicDockVisible, 28); // 探出屏幕 28dp
    });
  });
}
