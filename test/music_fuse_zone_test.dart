import 'package:ds_player/services/music/music_widget_spec.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// 底部熔断区命中判定（docs/music/MUSIC-BALL-FUSION-DESIGN.md §4.1 关闭双保险）：
/// 拖动中球心进入判定矩形 → 熔断变红，松手隐藏挂件（只藏 UI 不停播）
void main() {
  const screen = Size(392, 840);
  const pad = EdgeInsets.fromLTRB(0, 32, 0, 24);
  final fuse = musicFuseRect(screen, pad);

  test('矩形尺寸与位置：高 96、左右缩进 14、贴底部上浮 14（不含导航条）', () {
    expect(fuse.height, kMusicFuseHeight);
    expect(fuse.left, kMusicFuseHMargin);
    expect(fuse.width, screen.width - kMusicFuseHMargin * 2);
    expect(fuse.bottom, screen.height - pad.bottom - kMusicFuseVMargin);
  });

  test('球心探入底部中央 → 命中', () {
    expect(
      fuse.contains(Offset(screen.width / 2, screen.height - pad.bottom - 40)),
      isTrue,
    );
  });

  test('屏幕中部 → 不命中', () {
    expect(fuse.contains(const Offset(196, 400)), isFalse);
  });

  test('熔断区上边缘之上 → 不命中（贴边判定有边界）', () {
    final aboveTop = Offset(screen.width / 2, fuse.top - 1);
    expect(fuse.contains(aboveTop), isFalse);
    expect(fuse.contains(Offset(screen.width / 2, fuse.top + 1)), isTrue);
  });

  test('左右边距之外 → 不命中', () {
    expect(
      fuse.contains(Offset(kMusicFuseHMargin - 1, fuse.center.dy)),
      isFalse,
    );
    expect(
      fuse.contains(Offset(screen.width - kMusicFuseHMargin - 1,
          fuse.center.dy)),
      isTrue,
    );
  });

  test('导航条区域（pad.bottom 之下）不在矩形内', () {
    expect(
      fuse.contains(Offset(screen.width / 2, screen.height - pad.bottom + 1)),
      isFalse,
    );
  });
}
