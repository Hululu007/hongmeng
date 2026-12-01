import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/shared/category_filter.dart';
import 'package:ds_player/common/widgets/paged.dart';
import 'package:ds_player/pages/home/home_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import 'helpers/test_env.dart';

/// CategoryFilter 基座单测（AUDIT §H1/H2/H3 上提后的行为回归）：
/// setFilter 同项再点取消 / resetFilters 有变更才刷新 / chips 偏移原语 /
/// 清场序列。SmartDialog toast 在测试环境为 no-op（不阻塞断言）。
class _TestController extends PagedController<T4Vod>
    with CategoryFilter<T4Vod> {
  // ignore: unused_field

  @override
  Future<PagedResult<T4Vod>> fetchPage(int page) async =>
      // fetchPage 返回值会被 reload 直接 list.value= 赋给 RxList，
      // const 空列表会让后续 list.clear() 抛 unmodifiable（实测）
      // ignore: prefer_const_constructors
      PagedResult(<T4Vod>[]);
}

// ignore: library_private_types_in_public_api
_TestController get c => Get.find<_TestController>();

void main() {
  setUpAll(initTestEnv);

  setUp(() async {
    await resetAllBoxes();
    CategoryFilter.toast = (_) {}; // 测试环境无 SmartDialog 宿主
    Get.put(_TestController());
  });

  tearDown(Get.reset);

  test('setFilter：同项再点取消，每次都清列表回顶并 reload', () async {
    await c.setFilter('year', '2024');
    expect(c.filterSelection['year'], '2024');
    expect(c.list, isEmpty);
    expect(c.scrollResetSignal.value, 1);

    await c.setFilter('year', '2024');
    expect(c.filterSelection.containsKey('year'), isFalse,
        reason: '同项再点 = 取消');
    expect(c.scrollResetSignal.value, 2);
  });

  test('setFilter：空值（「全部」）不落库——清该组筛选，防空参数进源', () async {
    await c.setFilter('year', '2024');
    expect(c.filterSelection['year'], '2024');
    // 点「全部」：value 为空串 → 清除而非存空串（否则 encodeExt 会把
    // {"year":""} 编码带给源；UI 默认选中语义也依赖「无值=全部」§3.7）
    await c.setFilter('year', '');
    expect(c.filterSelection.containsKey('year'), isFalse,
        reason: '空值即清除，不存空串');
  });

  test('filterOptionSelected：未筛选态「全部」（空值项）默认选中；有值严格匹配', () {
    const g = T4FilterGroup(key: 'lang', name: '语种', options: [
      T4FilterOption(value: '', label: '全部'),
      T4FilterOption(value: 'cn', label: '华语'),
    ]);
    expect(filterOptionSelected(const {}, g, g.options[0]), isTrue,
        reason: '未筛选 = 「全部」默认选中（2026-10-16 用户实锤预期）');
    expect(filterOptionSelected(const {}, g, g.options[1]), isFalse);
    expect(filterOptionSelected(const {'lang': 'cn'}, g, g.options[1]), isTrue);
    expect(filterOptionSelected(const {'lang': 'cn'}, g, g.options[0]), isFalse,
        reason: '有值时「全部」不再选中');
    expect(filterOptionSelected(const {'lang': ''}, g, g.options[0]), isTrue,
        reason: '空值等同无筛选（历史存量/兜底）');
  });

  test('setFilter：不同 key 互不干扰', () async {
    await c.setFilter('year', '2024');
    await c.setFilter('area', '大陆');
    expect(c.filterSelection, {'year': '2024', 'area': '大陆'});
  });

  test('resetFilters：无已选时不动（不 reload），有已选时清空 + reload', () async {
    final before = c.scrollResetSignal.value;
    await c.resetFilters();
    expect(c.scrollResetSignal.value, before, reason: '无变更不刷新');

    c.filterSelection['year'] = '2024';
    await c.resetFilters();
    expect(c.filterSelection, isEmpty);
    expect(c.scrollResetSignal.value, greaterThan(before));
  });

  test('chips 偏移原语：推荐可见时 slot=chip，隐藏后整体右移 1', () {
    expect(c.recommendHidden.value, isFalse);
    expect(c.slotFromChip(1), 1);
    expect(c.chipFromSlot(1), 1);

    c.recommendHidden.value = true;
    expect(c.slotFromChip(0), 1, reason: '推荐隐藏后 chip0 即第一个分类');
    expect(c.chipFromSlot(1), 0);
  });

  test('首页映射：推荐可见时 chip0=推荐、分类整体右移 1（与点播原语语义相反）', () {
    const classes = [
      T4Category(typeId: '1', name: 'A'),
      T4Category(typeId: '2', name: 'B'),
    ];
    // 推荐可见：chip [推荐, A, B]
    expect(homeChipIndexOf(null, classes, false), 0, reason: '推荐 chip 恒 0');
    expect(homeChipIndexOf(classes[0], classes, false), 1);
    expect(homeChipIndexOf(classes[1], classes, false), 2);
    expect(homeClassIndexFromChip(0, false), -1, reason: '推荐 chip（调用方已短路）');
    expect(homeClassIndexFromChip(1, false), 0);
    expect(homeClassIndexFromChip(2, false), 1);

    // 推荐隐藏：chip [A, B]，分类与 chips 一一对应
    expect(homeChipIndexOf(classes[0], classes, true), 0);
    expect(homeChipIndexOf(classes[1], classes, true), 1);
    expect(homeClassIndexFromChip(0, true), 0);
    expect(homeClassIndexFromChip(1, true), 1);

    // 未知分类回落推荐位（cat==null 同路径）
    const unknown = T4Category(typeId: 'x', name: 'X');
    expect(homeChipIndexOf(unknown, classes, false), 0);
  });

  test('resetCategoryContext：清筛选/分类/列表并复位推荐标记', () {
    c.classes.addAll(const [
      T4Category(typeId: '1', name: 'A'),
      T4Category(typeId: '2', name: 'B'),
    ]);
    c.filters.add(const T4FilterGroup(key: 'year', name: '年份', options: []));
    c.filterSelection['year'] = '2024';
    c.recommendHidden.value = true;
    c.list.add(T4Vod(vodId: 'x', vodName: 'x'));

    c.resetCategoryContext();

    expect(c.classes, isEmpty);
    expect(c.filters, isEmpty);
    expect(c.filterSelection, isEmpty);
    expect(c.recommendHidden.value, isFalse);
    expect(c.list, isEmpty);
  });

  test('applyFiltersFor：按 tid 取缓存，未知/空 tid 回落空组，且同步清空已选', () {
    c.filterCache['1'] = const [
      T4FilterGroup(key: 'year', name: '年份', options: []),
    ];
    c.applyFiltersFor('1');
    expect(c.filters.length, 1);
    // 已选筛选属于分类语境：切换即清空——旧参数不带给新分类请求
    // （fetchPage 的 ext=filterSelection；2026-10-16 真机实锤
    // 「换分类后筛选残留（高亮 + 列表被旧条件过滤）」的根修）
    c.filterSelection['year'] = '2024';
    c.applyFiltersFor('unknown');
    expect(c.filterSelection, isEmpty, reason: '换分类同步清已选');
    expect(c.filters, isEmpty);
    c.filterSelection['year'] = '2023';
    c.applyFiltersFor(null);
    expect(c.filterSelection, isEmpty, reason: '回推荐/清空语境同样清已选');
    expect(c.filters, isEmpty);
  });
}
