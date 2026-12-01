import 'package:ds_player/plugin/player_kernel/models/video_fit_type.dart';
import 'package:ds_player/plugin/player_kernel/widgets/scaled_video_box.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 画面比例盒分派逻辑（三内核共享 scaled_video_box）：
/// 基准盒比例按档位取值（ratio 档=固定比例 / 其余=视频比例 / none 档=原始
/// 分辨率，缺分辨率回退 contain）。FittedBox 的缩放行为是 Flutter 保证，
/// 此处只守「基准盒取值」这一分派核心（纹理在基准盒内 tight 铺满由
/// Container 同构代表）。
void main() {
  const videoAspect = 16 / 9;
  final innerKey = UniqueKey();

  /// 基准盒布局尺寸（FittedBox 只缩放绘制不改布局尺寸，比值即档位比例）
  Size baseSizeOf(WidgetTester tester) {
    final box = tester.renderObject<RenderBox>(find.byKey(innerKey));
    return box.size;
  }

  Future<void> pumpBox(WidgetTester tester, VideoFitType fit,
      {Size? videoPixelSize}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 500,
            height: 500,
            child: buildScaledVideoBox(
              fit: fit,
              videoAspect: videoAspect,
              videoPixelSize: videoPixelSize,
              child: Container(key: innerKey, color: Colors.red),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('contain 档基准盒=视频比例（现状自适应）', (tester) async {
    await pumpBox(tester, VideoFitType.contain);
    final s = baseSizeOf(tester);
    expect(s.width / s.height, closeTo(videoAspect, 0.01));
  });

  testWidgets('ratio_4x3 档基准盒=4:3（纹理变形铺满）', (tester) async {
    await pumpBox(tester, VideoFitType.ratio_4x3);
    final s = baseSizeOf(tester);
    expect(s.width / s.height, closeTo(4 / 3, 0.01));
  });

  testWidgets('ratio_16x9 档基准盒=16:9', (tester) async {
    await pumpBox(tester, VideoFitType.ratio_16x9);
    final s = baseSizeOf(tester);
    expect(s.width / s.height, closeTo(16 / 9, 0.01));
  });

  testWidgets('fill/cover 档基准盒仍=视频比例（变形/裁剪语义由 boxFit 表达）',
      (tester) async {
    await pumpBox(tester, VideoFitType.fill);
    expect(baseSizeOf(tester).width / baseSizeOf(tester).height,
        closeTo(videoAspect, 0.01));
    await pumpBox(tester, VideoFitType.cover);
    expect(baseSizeOf(tester).width / baseSizeOf(tester).height,
        closeTo(videoAspect, 0.01));
  });

  testWidgets('none 档用原始分辨率', (tester) async {
    await pumpBox(tester, VideoFitType.none,
        videoPixelSize: const Size(1920, 1080));
    final s = baseSizeOf(tester);
    expect(s.width, 1920);
    expect(s.height, 1080);
  });

  testWidgets('none 档缺分辨率回退视频比例（IJK 通道）', (tester) async {
    await pumpBox(tester, VideoFitType.none);
    final s = baseSizeOf(tester);
    expect(s.width / s.height, closeTo(videoAspect, 0.01));
  });
}
