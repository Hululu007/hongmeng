// 弹窗动作行小屏适配（2026-10-19 用户实锤）：
// AlertDialog.actions 的 OverflowBar 只有「全横排 / 全竖排」两态——放不下
// 就一行一个按钮（用户截图：手动添加源的 4 个按钮变成 4 行）。
// dialogActionRow 改成折行语义，本测试锁定三件事：
// ① 宽屏：仍是一行右对齐（观感与原生一致）；
// ② 窄屏：折成 2 行（而不是 4 行，也不是溢出）；
// ③ 极窄：仍不溢出（Wrap 天然兜底）。
import 'package:ds_player/common/widgets/dialog_actions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  /// 构造一组典型按钮：图标 + 取消 + 添加 + 添加并关闭
  List<Widget> buttons() => [
        IconButton(
          onPressed: () {},
          icon: const Icon(Icons.network_check, size: 22),
        ),
        TextButton(onPressed: () {}, child: const Text('取消')),
        TextButton(onPressed: () {}, child: const Text('添加')),
        FilledButton(onPressed: () {}, child: const Text('添加并关闭')),
      ];

  Future<void> pumpRow(WidgetTester tester, double width) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              child: Builder(
                builder: (context) => dialogActionRow(
                  buttons(),
                  compactBelow: 380,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// 各按钮的 y 中心（用于判定「同一行」还是「折行」）
  List<double> rowCenters(WidgetTester tester) => [
        for (final label in ['取消', '添加', '添加并关闭'])
          tester.getCenter(find.text(label)).dy,
      ];

  testWidgets('宽屏（400dp）：四个按钮同一行，右对齐', (tester) async {
    await pumpRow(tester, 400);
    final ys = rowCenters(tester);
    expect(ys.toSet().length, 1, reason: '宽屏应一行');
    expect(tester.takeException(), isNull);

    // 右对齐：最后一个按钮的右边贴近容器右边（用按钮本体的 rect，
    // 文字 rect 内含按钮内边距）
    final rowRect = tester.getRect(find.byType(Wrap));
    final lastRect = tester.getRect(find.widgetWithText(FilledButton, '添加并关闭'));
    expect(rowRect.right - lastRect.right, lessThan(2),
        reason: '最后一个按钮应右对齐');
  });

  testWidgets('窄屏（280dp）：折成 2 行而非 4 行，且不溢出', (tester) async {
    await pumpRow(tester, 280);
    expect(tester.takeException(), isNull, reason: '不得 RenderFlex overflow');
    final ys = rowCenters(tester);
    // 折行后至少两个按钮同一行（对比原生 OverflowBar 的「一行一个」）
    final distinct = ys.toSet().length;
    expect(distinct, lessThan(3),
        reason: '4 个按钮应折成 ≤2 行（原生 OverflowBar 会折成 4 行），实际 $distinct 行');
  });

  testWidgets('极窄（200dp）：仍不溢出（Wrap 兜底）', (tester) async {
    await pumpRow(tester, 200);
    expect(tester.takeException(), isNull);
  });

  testWidgets('对照：原生 AlertDialog.actions 在同等宽度下会竖排', (tester) async {
    // 不加修时的手动添加源弹窗形态——锁定「问题确实存在」这一前提，
    // 防止将来有人把 dialogActionRow 删掉却以为没问题
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 280,
              child: AlertDialog(
                content: const Text('x'),
                actions: buttons(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // OverflowBar 竖排时每个按钮 y 各不相同
    final ys = [
      for (final label in ['取消', '添加', '添加并关闭'])
        tester.getCenter(find.text(label)).dy,
    ];
    expect(ys.toSet().length, 3,
        reason: '原生 OverflowBar 在 280dp 下确实会折成 3 行（本组件的存在理由）');
  });
}
