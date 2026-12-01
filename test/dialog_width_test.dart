// 弹窗宽度统一（2026-10-19 用户实锤）：手动源弹窗比端口清理弹窗窄。
//
// 根因：`AlertDialog` 内部是 `IntrinsicWidth`——宽度取**内容固有宽**再夹到
// 主题的 [minWidth, maxWidth]。长文案内容固有宽很大 → 撑满 420；
// 纯表单（TextField 固有宽极小）→ 缩到接近 minWidth，同屏两种宽度。
//
// 修法：`dialogTheme.constraints` 改成定宽 `tightFor(width: 420)`，
// 由父约束（屏幕可用宽）截断。本测试锁定：
// ① 同一屏宽下，表单型与长文案型弹窗**宽度一致**；
// ② 窄屏（360dp）自动收缩到可用宽（不溢出）；
// ③ 宽屏（TV/桌面）封顶 420（不散架）。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 复刻 apps 的真实主题约束（theme_utils 的 dialogTheme 关键两行）
ThemeData testTheme() => ThemeData(
      useMaterial3: true,
      dialogTheme: const DialogThemeData(
        constraints: BoxConstraints.tightFor(width: 420),
        insetPadding: EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        actionsPadding: EdgeInsets.fromLTRB(16, 8, 16, 16),
      ),
    );

/// 表单型弹窗（手动添加源那种：全是 TextField，固有宽极小）
Widget formDialog() => const AlertDialog(
      title: Text('手动添加源'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(decoration: InputDecoration(labelText: '名称')),
            TextField(
                decoration: InputDecoration(labelText: '网页地址（web://…）')),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text('可搜索'),
              value: true,
              onChanged: null,
            ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: null, child: Text('确定'))],
    );

/// 长文案型弹窗（端口清理那种：固有宽被文字撑爆）
Widget proseDialog() => const AlertDialog(
      title: Text('清理端口占用'),
      content: Text(
        '自动检测插件和服务配置的端口，找到异常占用端口的残留进程并结束。'
        '其他应用占用的端口无法结束。\n\n'
        '「强杀全部」会连同正在运行的服务与插件进程一起结束（含正常占用'
        '端口的进程），用于端口僵死等异常场景兜底。',
      ),
      actions: [TextButton(onPressed: null, child: Text('取消'))],
    );
Future<void> showAndMeasure(
  WidgetTester tester,
  double screenWidth,
  Widget dialog,
) async {
  tester.view.physicalSize = Size(screenWidth, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      theme: testTheme(),
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => dialog,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

/// 弹窗卡片表面的实际宽度（`AlertDialog` 自身铺满全屏，量它没意义——
/// 真正有宽度语义的是内部 `Material(type: card)` 那层）
double dialogWidth(WidgetTester tester) {
  final card = find.descendant(
    of: find.byType(AlertDialog),
    matching: find.byWidgetPredicate(
        (w) => w is Material && w.type == MaterialType.card),
  );
  expect(card, findsOneWidget, reason: '应找到弹窗卡片表面');
  return tester.getSize(card).width;
}

void main() {
  testWidgets('443dp（用户手机）：表单弹窗与长文案弹窗同宽', (tester) async {
    await showAndMeasure(tester, 443, formDialog());
    final formW = dialogWidth(tester);
    expect(tester.takeException(), isNull);

    await showAndMeasure(tester, 443, proseDialog());
    final proseW = dialogWidth(tester);
    expect(tester.takeException(), isNull);

    expect(formW, closeTo(proseW, 0.5),
        reason: '同屏两种弹窗必须等宽（表单 $formW vs 文案 $proseW）');
    // 443 - 24*2 = 395，且 <= 420 封顶
    expect(formW, closeTo(395, 1),
        reason: '应铺满可用宽（用户说这个宽度才舒服）');
  });

  testWidgets('360dp（小屏）：自动收缩到可用宽 312，不溢出', (tester) async {
    await showAndMeasure(tester, 360, formDialog());
    final w = dialogWidth(tester);
    expect(tester.takeException(), isNull);
    expect(w, closeTo(312, 1), reason: '360 - 48 的可用宽');
    expect(w, lessThanOrEqualTo(360));
  });

  testWidgets('1920dp（桌面/TV）：封顶 420 不散架', (tester) async {
    await showAndMeasure(tester, 1920, formDialog());
    final w = dialogWidth(tester);
    expect(tester.takeException(), isNull);
    expect(w, closeTo(420, 1), reason: '宽屏封顶 420');
  });
}
