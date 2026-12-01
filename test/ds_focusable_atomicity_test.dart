import 'package:ds_player/pages/common/focus/ds_focusable.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// DsFocusable 焦点原子化护栏（2026-09-27 取反 bug 回归）：
/// descendantsFocusable 映射写反（!）会把全库原子化悄悄解除——控制栏
/// 按钮变成「DsFocusable 节点 + InkWell 内层节点」双候选，遥控按右要
/// 按 2 次才过一个按钮（点播/直播实锤）。本测试锁死默认原子化语义。
void main() {
  Future<void> pumpHost(
    WidgetTester tester,
    Widget child,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              child,
              // 兄弟候选：保证「遍历候选数」语义可断言
              const Focus(
                debugLabel: 'sibling',
                child: SizedBox(width: 10, height: 10),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
  }

  int candidateCount(WidgetTester tester) {
    final ctx = tester.element(find.byType(Column).first);
    return FocusScope.of(ctx).traversalDescendants.length;
  }

  testWidgets('默认原子化：DsFocusable 的后代不进入遍历候选', (tester) async {
    await pumpHost(
      tester,
      const DsFocusable(
        child: Focus(debugLabel: 'inner', child: SizedBox(width: 10)),
      ),
    );
    // 候选 = DsFocusable 自身节点 + sibling，**不含** inner
    expect(candidateCount(tester), 2,
        reason: '默认 descendantsFocusable=false 必须原子化后代');
  });

  testWidgets('descendantsFocusable=true：后代进入遍历候选（播放器容器）',
      (tester) async {
    await pumpHost(
      tester,
      const DsFocusable(
        descendantsFocusable: true,
        child: Focus(debugLabel: 'inner', child: SizedBox(width: 10)),
      ),
    );
    // 候选 = DsFocusable 自身节点 + inner + sibling
    expect(candidateCount(tester), 3,
        reason: 'descendantsFocusable=true 用于播放器容器（内嵌控制栏可获焦）');
  });
}
