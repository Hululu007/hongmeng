import 'package:ds_player/pages/shared/category_swipe.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 分类左右滑手势纯判定（2026-10-18 需求）：只测纯函数——不建 binding、
/// 不连设备、不碰 Hive。
void main() {
  group('categorySwipeIntent（位移/速度 → 切换方向）', () {
    test('慢拖过位移阈值才切（左滑=下一个，右滑=上一个）', () {
      expect(categorySwipeIntent(dx: -60, velocity: 0), isTrue);
      expect(categorySwipeIntent(dx: 60, velocity: 0), isFalse);
    });

    test('位移不足不切', () {
      expect(categorySwipeIntent(dx: -40, velocity: 0), isNull);
      expect(categorySwipeIntent(dx: 40, velocity: 0), isNull);
      expect(categorySwipeIntent(dx: 0, velocity: 0), isNull);
    });

    test('轻扫位移小但甩得快也算（速度优先）', () {
      expect(categorySwipeIntent(dx: -20, velocity: -600), isTrue);
      expect(categorySwipeIntent(dx: 20, velocity: 600), isFalse);
    });

    test('阈值按参数生效（生产默认值之外的可调口径）', () {
      expect(
        categorySwipeIntent(
          dx: -30,
          velocity: 100,
          distanceThreshold: 20,
          velocityThreshold: 500,
        ),
        isTrue,
      );
      expect(
        categorySwipeIntent(
          dx: -30,
          velocity: 100,
          distanceThreshold: 40,
          velocityThreshold: 500,
        ),
        isNull,
      );
    });
  });

  group('categorySwipeTargetIndex（目标 chips 下标）', () {
    int? target(int current, int count, bool next) => categorySwipeTargetIndex(
          currentIndex: current,
          count: count,
          next: next,
        );

    test('中间位置正常前后移动', () {
      expect(target(1, 5, true), 2);
      expect(target(1, 5, false), 0);
    });

    test('到头到尾不循环（末项左滑不回「推荐」）', () {
      expect(target(4, 5, true), isNull);
      expect(target(0, 5, false), isNull);
    });

    test('只有一档 / 下标越界时不动', () {
      expect(target(0, 1, true), isNull);
      expect(target(0, 0, true), isNull);
      expect(target(-1, 5, true), isNull);
      expect(target(5, 5, true), isNull);
    });
  });

  group('CategorySwipeDetector（内容区手势壳）', () {
    /// 水平拖拽：[dx] 为位移，返回是否触发及其方向
    Future<bool?> swipe(WidgetTester tester, double dx) async {
      bool? got;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CategorySwipeDetector(
              onSwipe: (next) => got = next,
              child: const SizedBox.expand(child: ColoredBox(color: Colors.blue)),
            ),
          ),
        ),
      );
      await tester.drag(find.byType(CategorySwipeDetector), Offset(dx, 0));
      await tester.pumpAndSettle();
      return got;
    }

    testWidgets('左滑 = 下一个分类，右滑 = 上一个分类', (tester) async {
      expect(await swipe(tester, -80), isTrue);
      expect(await swipe(tester, 80), isFalse);
    });

    testWidgets('位移不足不触发', (tester) async {
      expect(await swipe(tester, -20), isNull);
    });

    testWidgets('竖向拖拽交给子树滚动，不切分类', (tester) async {
      bool? got;
      final ctrl = ScrollController();
      addTearDown(ctrl.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CategorySwipeDetector(
              onSwipe: (next) => got = next,
              child: ListView.builder(
                controller: ctrl,
                itemCount: 50,
                itemBuilder: (_, i) => SizedBox(height: 60, child: Text('$i')),
              ),
            ),
          ),
        ),
      );
      await tester.drag(find.byType(ListView), const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(got, isNull);
      expect(ctrl.offset, greaterThan(0)); // 列表真的滚了
    });
  });
}
