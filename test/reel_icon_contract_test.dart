import 'package:ds_player/pages/shared/reel_icon.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 新图标批契约测试：动态图标 ReelIcon 的双层结构（底层含中央主角、
/// 环层透明旋转）与旋转推进。只断言组件结构与 turns 变化，不依赖
/// 资产解码结果。待 CI 真跑。

void main() {
  testWidgets('双层结构：底层 + 旋转环层各一张图', (tester) async {
    // Center 收拢约束（与真机落点同口径：关于页/ListView 场景须 Center
    // 收拢，见 about_tab 注释）；直接作 home 会吃满幅 tight 约束，
    // getSize 拿到的是画布宽而非组件声明尺寸（CI 实败 800 vs 90）。
    await tester.pumpWidget(
      const MaterialApp(home: Center(child: ReelIcon(size: 90))),
    );
    final images = tester.widgetList<Image>(find.byType(Image)).toList();
    expect(images.length, 2);
    final names = images
        .map((im) => (im.image as AssetImage).assetName)
        .toList();
    expect(names, contains('assets/images/reel_base.png'));
    expect(names, contains('assets/images/reel_ring.png'));
    expect(find.byType(RotationTransition), findsOneWidget);
    final box = tester.getSize(find.byType(ReelIcon));
    expect(box.width, 90);
    expect(box.height, 90);
  });

  testWidgets('环层随时间旋转（turns 推进且不成整圈回跳）', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: ReelIcon(size: 60, period: Duration(seconds: 10)),
      ),
    );
    RotationTransition rt() =>
        tester.widget<RotationTransition>(find.byType(RotationTransition));
    final t0 = rt().turns.value;
    await tester.pump(const Duration(seconds: 1));
    final t1 = rt().turns.value;
    expect(t1, greaterThan(t0));
    expect(t1 - t0, closeTo(0.1, 0.03));
  });
}
