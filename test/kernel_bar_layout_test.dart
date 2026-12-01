// KernelBarLayout（自研底栏两段式布局，替换早期 PlayerBar）几何契约：
// - 常规：左组贴左、右组贴右、按最高子项定高；
// - 超宽：整体等比缩小，右组视觉右缘仍落在可用宽内；
// - 极端约束（宽 <= 0）：不抛不除零。
import 'package:ds_player/plugin/player_kernel/widgets/kernel_bar_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host({required double width, required Widget bar}) => MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(width: width, child: bar),
        ),
      ),
    );

void main() {
  testWidgets('常规宽度：左贴左、右贴右、高度取最高子项', (tester) async {
    await tester.pumpWidget(_host(
      width: 400,
      bar: const KernelBarLayout(
        children: [
          SizedBox(key: Key('left'), width: 100, height: 36),
          SizedBox(key: Key('right'), width: 100, height: 30),
        ],
      ),
    ));
    final bar = tester.getRect(find.byType(KernelBarLayout));
    final left = tester.getRect(find.byKey(const Key('left')));
    final right = tester.getRect(find.byKey(const Key('right')));
    expect(bar.width, 400);
    expect(bar.height, 36, reason: '高度 = max(36, 30)');
    expect(left.left, bar.left);
    expect(left.center.dy, bar.center.dy, reason: '左组垂直居中');
    expect(right.right, bar.right);
    expect(right.center.dy, bar.center.dy, reason: '右组垂直居中');
  });

  testWidgets('超宽：整体等比缩小，右组视觉右缘收进可用宽', (tester) async {
    await tester.pumpWidget(_host(
      width: 100,
      bar: const KernelBarLayout(
        children: [
          SizedBox(key: Key('left'), width: 100, height: 36),
          SizedBox(key: Key('right'), width: 100, height: 36),
        ],
      ),
    ));
    final bar = tester.getRect(find.byType(KernelBarLayout));
    final right = tester.getRect(find.byKey(const Key('right')));
    final left = tester.getRect(find.byKey(const Key('left')));
    expect(bar.width, 100);
    expect(bar.height, 36);
    // 右组宽 100 * scale(0.5) = 50，视觉右缘贴容器右缘
    expect(right.width, closeTo(50, 0.1));
    expect(right.right, closeTo(bar.right, 0.1));
    // 左组同样缩半
    expect(left.width, closeTo(50, 0.1));
    expect(left.left, closeTo(bar.left, 0.1));
  });

  testWidgets('极端约束（宽度 0）：不抛异常', (tester) async {
    await tester.pumpWidget(_host(
      width: 0,
      bar: const KernelBarLayout(
        children: [
          SizedBox(width: 50, height: 20),
          SizedBox(width: 50, height: 20),
        ],
      ),
    ));
    expect(tester.takeException(), isNull);
  });
}
