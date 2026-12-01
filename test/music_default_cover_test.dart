import 'package:ds_player/pages/music/widgets/rotating_disc.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/test_env.dart';

/// 音乐默认唱片芯（assets/images/default_cover.webp，无封面/加载失败兜底）：
/// 核心风险是 pubspec 漏注册——运行期才炸「Unable to load asset」，
/// 静态分析查不出。此处钉死资源可加载 + 唱片渲染不崩
void main() {
  setUpAll(initTestEnv);

  test('默认唱片芯资源已注册且可加载（pubspec assets 声明生效）', () async {
    final data = await rootBundle.load('assets/images/default_cover.webp');
    expect(data.lengthInBytes, greaterThan(1000));
    // 解码可用（WebP 头：RIFF 容器 + WEBP 标记）
    expect(data.buffer.asUint8List(0, 4), [0x52, 0x49, 0x46, 0x46]); // 'RIFF'
    expect(data.buffer.asUint8List(8, 4), [0x57, 0x45, 0x42, 0x50]); // 'WEBP'
  });

  testWidgets('无封面唱片渲染默认唱片芯不崩（assets 兜底路径）', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: RotatingDisc(coverUrl: null, size: 56, spinning: false),
        ),
      ),
    );
    expect(find.byType(RotatingDisc), findsOneWidget);
    // 默认唱片芯是 Image asset（非通用 image_outlined 图标）
    expect(find.byType(Image), findsWidgets);
    await tester.pumpAndSettle();
  });

  testWidgets('空串封面同样走默认唱片芯兜底', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: RotatingDisc(coverUrl: '', size: 56, spinning: false),
        ),
      ),
    );
    expect(find.byType(Image), findsWidgets);
    await tester.pumpAndSettle();
  });
}
