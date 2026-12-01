import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/services/binary_plugin/py_runtime.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart' as fll;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart'
    show GlobalMaterialLocalizations, MaterialApp, Text, TextButton, ChoiceChip,
        FilledButton, Icon, Icons, VisualDensity, TextField,
        InputDecoration, OutlineInputBorder;

/// 复现闸（2026-10-04 用户报「依赖管理界面不正常」：真机稳定态输入行
/// 整行缺失）：showAppSheet 骨架 + _PyDepsSheet 正常态同构布局，断言
/// TextField/安装按钮/chips 全部在树且几何尺寸非零。
void main() {
  testWidgets('py deps 弹层正常态：输入行/按钮/chips 全渲染且几何非零',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          ...GlobalMaterialLocalizations.delegates,
          fll.GlobalMaterialLocalizations.delegate,
          fll.GlobalWidgetsLocalizations.delegate,
          fll.GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('zh'), Locale('en')],
        locale: const Locale('zh', 'CN'),
        home: Builder(
          builder: (ctx) => TextButton(
            onPressed: () => showAppSheet(
              ctx,
              title: 'Python 依赖管理',
              heightFactor: 0.68,
              child: _ReproBody(),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(find.text('安装'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    for (final m in PyRuntime.mirrors.keys) {
      expect(find.text(m), findsOneWidget);
    }
    // 几何断言：输入框与按钮的尺寸/位置均非零且在屏内
    final tf = tester.renderObject<RenderBox>(find.byType(TextField));
    expect(tf.size.height, greaterThan(20), reason: 'TextField 高度塌陷');
    expect(tf.size.width, greaterThan(100), reason: 'TextField 宽度塌陷');
    expect(tf.localToGlobal(Offset.zero).dy, greaterThan(0));
    final btn = tester.renderObject<RenderBox>(find.text('安装'));
    expect(btn.size.height, greaterThan(16)); // 13px label 紧凑档实测 19
  });
}

/// _PyDepsSheet 正常态同构布局（不引 locate 依赖，纯结构复刻）
class _ReproBody extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: TextField(
                  enabled: true,
                  style: TextStyle(fontSize: 13),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: '包名或 包名==版本（如 flask、requests==2.32）',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                onPressed: () {},
                icon: const Icon(Icons.download, size: 16),
                label: const Text('安装', style: TextStyle(fontSize: 13)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            children: [
              for (final m in PyRuntime.mirrors.entries)
                ChoiceChip(
                  label: Text(m.key, style: const TextStyle(fontSize: 12)),
                  selected: m.key == '清华',
                  onSelected: (_) {},
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
          const Expanded(child: SizedBox()),
        ],
      ),
    );
  }
}
