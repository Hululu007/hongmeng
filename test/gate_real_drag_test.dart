// 真实拖动通知序列下闸门触发验证（点播第3页回归排障 2026-09-26）：
// tester.drag 产生真实通知链（Clamping 物理、overscroll 无 Update），
// 复现真机「翻第2页后在底部继续上滑触发不了第3页」。
import 'package:ds_player/common/widgets/paged.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('真实 drag 到底→加载更多→继续 drag 应再次触发', (tester) async {
    var calls = 0;
    final gate = LoadMoreGate(() async => calls++);

    // 源数据 100 条，视口约 600：内容远超一屏
    var items = 40;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: NotificationListener<ScrollNotification>(
          onNotification: gate.onNotification,
          child: ListView.builder(
            itemCount: items,
            itemBuilder: (_, i) => ListTile(title: Text('item $i')),
          ),
        ),
      ),
    ));

    // 第一轮：拖到底（真实通知序列）
    await tester.fling(find.byType(ListView), const Offset(0, -2000), 1000);
    await tester.pumpAndSettle();
    debugPrint('after fling1 calls=$calls');
    expect(calls, 1, reason: '第一轮滑到底应触发加载更多');

    // 模拟加载更多追加 40 条
    items = 80;
    await tester.pumpAndSettle();

    // 第二轮：继续 fling 到底
    await tester.fling(find.byType(ListView), const Offset(0, -2000), 1000);
    await tester.pumpAndSettle();
    debugPrint('after fling2 calls=$calls');
    expect(calls, 2, reason: '第二轮滑到底应再次触发（真机回归点）');

    // 第三轮：在底部继续上滑（overscroll 场景）
    await tester.fling(find.byType(ListView), const Offset(0, -2000), 1000);
    await tester.pumpAndSettle();
    debugPrint('after fling3 calls=$calls');
    expect(calls, 3, reason: '底部继续上滑应能触发（真机 overscroll 场景）');
  });
}
