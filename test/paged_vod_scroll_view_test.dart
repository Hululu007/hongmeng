import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/common/widgets/paged.dart';
import 'package:ds_player/common/widgets/paged_vod_scroll_view.dart';
import 'package:ds_player/common/widgets/vod_grid.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import 'helpers/test_env.dart';
import 'package:flutter/foundation.dart' show ValueChanged;
import 'package:flutter/widgets.dart' show Widget;
import 'package:material_ui/material_ui.dart' as mui;

/// PagedVodScrollView widget test（AUDIT §G1/G2 收敛后的行为回归）：
/// 骨架态 / 空态 / 数据态 / footer 重试位 / 回顶信号。
/// fork MaterialApp（mui 前缀导入，fork Theme 与真机同源）。
class _FakeController extends PagedController<T4Vod> {
  _FakeController(this.pages);

  /// page(1 起) → 该页条目
  final List<List<T4Vod>> pages;
  int reloads = 0;

  @override
  bool get autoFillOnFirstScreen => false;

  @override
  Future<PagedResult<T4Vod>> fetchPage(int page) async {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    if (page > pages.length) return const PagedResult(<T4Vod>[]);
    return PagedResult(List.of(pages[page - 1]),
        hasNext: page < pages.length);
  }

  @override
  Future<void> reload() async {
    reloads++;
    await super.reload();
  }

  @override
  Object keyOf(T4Vod item) => item.vodId;
}

void main() {
  setUpAll(initTestEnv);

  setUp(() async {
    // 骨架屏/主题令牌读 Pref → GStorage（widget test 环境初始化临时 Hive）
    await resetAllBoxes();
  });

  tearDown(Get.reset);

  Widget host(PagedController<T4Vod> controller,
          {String? emptyText, ValueChanged<T4Vod>? onTap}) =>
      mui.MaterialApp(
        home: mui.Scaffold(
          body: PagedVodScrollView(
            controller: controller,
            onTap: onTap,
            emptyText: emptyText,
          ),
        ),
      );

  testWidgets('加载中且列表空 → 骨架屏', (tester) async {
    final c = _FakeController([
      [T4Vod(vodId: '1', vodName: '片一')],
    ]);
    Get.put(c); // 触发 onInit → loadFirst（生产由 Get.put 路径保证）
    await tester.pumpWidget(host(c));
    await tester.pump(); // 骨架屏是持续动画，禁 pumpAndSettle（永不 settle）
    expect(find.byType(VodSkeletonGrid), findsOneWidget);
    // 排空 fetchPage 的 delay timer（否则测试结束报 pending timer）
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 120));
  });

  testWidgets('数据到达 → 网格渲染 + 点击回调；空态文案生效', (tester) async {
    var tapped = '';
    final c = _FakeController([
      [T4Vod(vodId: '1', vodName: '流金岁月')],
    ]);
    Get.put(c);
    await tester.pumpWidget(host(c, onTap: (v) => tapped = v.vodId));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120)); // 越过 50ms fetch
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.byType(VodSkeletonGrid), findsNothing);
    expect(find.text('流金岁月'), findsOneWidget);

    await tester.tap(find.text('流金岁月'));
    expect(tapped, '1');
  });

  testWidgets('空结果 + emptyText → EmptyState（footer 不出重试）', (tester) async {
    final c = _FakeController([<T4Vod>[]]);
    Get.put(c);
    await tester.pumpWidget(host(c, emptyText: '无搜索结果'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.text('无搜索结果'), findsOneWidget);
    expect(find.byType(VodSkeletonGrid), findsNothing);
  });

  testWidgets('下拉刷新 → reload 触发', (tester) async {
    final c = _FakeController([
      [T4Vod(vodId: '1', vodName: '片一')],
    ]);
    Get.put(c);
    await tester.pumpWidget(host(c));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 120));
    final before = c.reloads;
    // RefreshIndicator 用 drag 模拟下拉
    await tester.fling(
        find.byType(mui.CustomScrollView), const Offset(0, 300), 1000);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(c.reloads, greaterThan(before));
  });
}
