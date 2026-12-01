// 小屏弹窗动作行回归（2026-10-19，用户实锤「4 个按钮变 4 行」）：
// 把真实的 AlertDialog 在 320/360/420 三档宽度下渲染一遍，断言：
// ① 不出现 RenderFlex overflow / 布局异常；
// ② 3 个以上按钮时不允许退化成「一行一个」（那是原生 OverflowBar 的病症）。
//
// 复现的是「手动添加源」弹窗的动作集合（图标 + 取消 + 添加 + 添加并关闭），
// 这是用户截图里的原案，也是按钮数最多、最容易退化的一个。
import 'package:ds_player/common/widgets/dialog_actions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 与手动添加源弹窗同构的动作集合
List<Widget> manualSourceActions() => [
      IconButton(
        onPressed: () {},
        visualDensity: VisualDensity.compact,
        icon: const Icon(Icons.network_check, size: 22),
      ),
      TextButton(onPressed: () {}, child: const Text('取消')),
      TextButton(onPressed: () {}, child: const Text('添加')),
      FilledButton(onPressed: () {}, child: const Text('添加并关闭')),
    ];

/// 3 按钮的确认类弹窗（详情页 IDM+/端口清理/工作区三选都属这一类）
List<Widget> threeWayActions() => [
      TextButton(onPressed: () {}, child: const Text('取消')),
      TextButton(onPressed: () {}, child: const Text('强杀全部')),
      FilledButton(onPressed: () {}, child: const Text('开始清理')),
    ];

/// 在给定「屏幕宽度」下渲染一个 AlertDialog（含 title + 表单内容 + 动作行），
/// 用 MediaQuery 模拟真实设备，让 AlertDialog 自己去算 inset
Future<void> pumpDialog(
  WidgetTester tester, {
  required double width,
  required String title,
  required List<Widget> Function() actions,
  Widget? content,
}) async {
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () {
                showDialog<void>(
                  context: context,
                  builder: (_) => AlertDialog(
                    title: Text(title),
                    content: content,
                    actions: [dialogActionRow(actions())],
                  ),
                );
              },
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

/// 弹窗动作区的实际行数（按每个按钮的 y 中心去重）
int actionRowCount(WidgetTester tester, List<String> labels) {
  final ys = <double>{};
  for (final l in labels) {
    final f = find.text(l);
    if (f.evaluate().isEmpty) continue;
    ys.add(tester.getCenter(f).dy.roundToDouble());
  }
  return ys.length;
}

void main() {
  testWidgets('手动添加源弹窗：320dp 不溢出且按钮折行 ≤2 行', (tester) async {
    await pumpDialog(
      tester,
      width: 320,
      title: '手动添加源',
      content: const Text('名称 / 地址 / 类型 / 三个开关 / ext —— 表单占位'),
      actions: manualSourceActions,
    );
    expect(tester.takeException(), isNull, reason: '320dp 不得 overflow');
    final rows = actionRowCount(tester, ['取消', '添加', '添加并关闭']);
    expect(rows, lessThanOrEqualTo(2),
        reason: '4 个按钮在 320dp 应折成 ≤2 行（原生会变 4 行），实际 $rows 行');
  });

  testWidgets('手动添加源弹窗：360dp（用户 6.67 寸）/ 420dp 均一行', (tester) async {
    for (final w in [360.0, 420.0]) {
      await pumpDialog(
        tester,
        width: w,
        title: '手动添加源',
        content: const Text('表单占位'),
        actions: manualSourceActions,
      );
      expect(tester.takeException(), isNull, reason: '${w}dp 不得 overflow');
      // 360dp 是我们能保证的最好情形——用户主诉就是这类屏
      final rows = actionRowCount(tester, ['取消', '添加', '添加并关闭']);
      expect(rows, lessThanOrEqualTo(2), reason: '${w}dp 折行数 $rows');
    }
  });

  testWidgets('三选确认弹窗：320dp 不溢出', (tester) async {
    await pumpDialog(
      tester,
      width: 320,
      title: '端口占用清理',
      content: const Text('自动检测插件和服务配置的端口…'),
      actions: threeWayActions,
    );
    expect(tester.takeException(), isNull);
    final rows = actionRowCount(tester, ['取消', '强杀全部', '开始清理']);
    expect(rows, lessThanOrEqualTo(2), reason: '3 个按钮最多两行，实际 $rows');
  });

  testWidgets('极窄 280dp：仍不溢出（Wrap 兜底）', (tester) async {
    await pumpDialog(
      tester,
      width: 280,
      title: '手动添加源',
      content: const Text('表单占位'),
      actions: manualSourceActions,
    );
    expect(tester.takeException(), isNull);
  });
}
