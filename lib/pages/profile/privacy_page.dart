import 'package:ds_player/common/widgets/markdown_style.dart';
import 'package:ds_player/utils/app_background.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';

/// 隐私政策阅读页（2026-10-20，众筹版合规必需）。
///
/// 正文渲染仓库根 [PRIVACY.md]（pubspec assets 单一来源，与仓库展示同文件）。
/// 与免责声明页的差异：**无需确认按钮**——政策属告知性文件，不做强制勾选
///（欧盟 GDPR 类法域如需明示同意，应在首次启动单独弹层，而非塞进阅读页）。
class PrivacyPage extends StatefulWidget {
  const PrivacyPage({super.key});

  @override
  State<PrivacyPage> createState() => _PrivacyPageState();
}

class _PrivacyPageState extends State<PrivacyPage> {
  late final Future<String> _doc = rootBundle.loadString('PRIVACY.md');

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final mdStyle = dsMarkdownStyle(context);
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: const Text('隐私政策'),
      ),
      // 与免责声明页同款：整版裸文本垫表面底，防背景图压字
      body: ColoredBox(
        color: AppBackground.glassSurface(cs.brightness) ??
            cs.surfaceContainerLow,
        child: FutureBuilder<String>(
          future: _doc,
          builder: (context, snap) {
            if (!snap.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              child: MarkdownBody(data: snap.data!, styleSheet: mdStyle),
            );
          },
        ),
      ),
    );
  }
}
