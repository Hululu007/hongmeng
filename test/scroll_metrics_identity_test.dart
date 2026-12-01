// 验证 Flutter 通知的 metrics 与 controller.position 的身份关系：
// 决定触底闸门能否用实例身份过滤嵌套滚动（2026-09-25 搜索翻页排障）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('ScrollUpdateNotification.metrics 是否即 controller.position', (
      tester) async {
    final controller = ScrollController();
    var sawUpdate = false;
    var identicalHit = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n is ScrollUpdateNotification) {
              sawUpdate = true;
              if (controller.hasClients) {
                identicalHit = identical(n.metrics, controller.position) ||
                    controller.positions.contains(n.metrics);
              }
            }
            return false;
          },
          child: ListView.builder(
            controller: controller,
            itemCount: 100,
            itemBuilder: (_, i) => ListTile(title: Text('item $i')),
          ),
        ),
      ),
    ));
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(sawUpdate, isTrue, reason: '应收到滚动通知');
    debugPrint('identical/contains hit = $identicalHit');
    // 不设硬断言身份相等——本测试为认知取证：输出结果指导闸门实现选型
  });
}
