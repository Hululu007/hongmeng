import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/common/widgets/paged.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';

/// 分类/筛选基座（HomeController 与 VodController 的逐字重复上提，
/// docs/infra/REUSE-AUDIT.md §H1/H2/H3/M12）：筛选状态 + chips 偏移原语 +
/// 换源/切分类清场序列 + setFilter/resetFilters。
///
/// 子类差异面只剩：分类语境的载体（home=selectedCat 对象 / vod=tabIndex+tid）
/// 与数据获取（fetchPage 组合）。
mixin CategoryFilter<T extends Object> on PagedController<T> {
  /// toast 出口（单测替换捕获用；生产 = SmartDialog.showToast）
  static void Function(String message) toast = SmartDialog.showToast;

  /// 全分类（chips 数据源）
  final classes = <T4Category>[].obs;

  /// 当前分类可用的筛选组
  final filters = RxList<T4FilterGroup>();

  /// 已选筛选（key=筛选组, value=选中值；同项再点取消）
  final filterSelection = RxMap<String, String>();

  /// 推荐无内容 → 隐藏「推荐」chip（chips 整体左移 1）
  final recommendHidden = false.obs;

  /// home() 返回的全分类筛选组缓存（key=typeId）
  final Map<String, List<T4FilterGroup>> filterCache = {};

  /// 切换分类语境时应用该分类的筛选组（tid=null 清空）。
  /// **已选筛选同步清空**——筛选选择属于分类语境（不同分类的组 key/选项
  /// 语义都可能不同），残留会把旧分类的筛选参数带给新分类请求（fetchPage
  /// 的 ext=filterSelection），表现为「换分类后列表被旧条件过滤 + 常驻
  /// 筛选行高亮残留」（2026-10-16 真机实锤；方案 1 下藏在弹层里不易察觉）
  void applyFiltersFor(String? tid) {
    filterSelection.clear();
    filters.value = (tid == null ? null : filterCache[tid]) ?? [];
  }

  /// chips 下标 ↔ 分类槽位偏移原语（**点播专用**：tabIndex 恒含推荐头位，
  /// slot 0 = 推荐槽，推荐隐藏后 slot 0 空置故 chip→slot +1 跳过）。
  /// 首页 selectedCat 是 classes 纯下标语义（不含推荐头），不可复用本原语——
  /// 0047795 曾误统一致首页三方错位，首页映射已回归 HomeController 自持
  int slotFromChip(int chipIndex) =>
      recommendHidden.value ? chipIndex + 1 : chipIndex;

  int chipFromSlot(int slot) => recommendHidden.value ? slot - 1 : slot;

  /// 清空分类语境（换源/切分类清场共用）：推荐标记复位 + 筛选/分类/列表清空。
  /// [clearClasses]=false 供「分类浏览内切换且 classes 保持不动」的场景。
  void resetCategoryContext({bool clearClasses = true}) {
    recommendHidden.value = false;
    filterSelection.clear();
    filters.clear();
    if (clearClasses) classes.clear();
    list.clear();
  }

  /// 点选筛选项（同项再点取消；**空值项=「全部」语义**，即清该组筛选）。
  /// 空值不落库：否则 encodeExt 会把 `{"key":""}` 空参数带给源，
  /// 且 UI 选中判定要靠「无值=全部默认选中」语义（§3.7，2026-10-16 真机实锤）
  Future<void> setFilter(String key, String value) async {
    if (value.isEmpty || filterSelection[key] == value) {
      filterSelection.remove(key);
    } else {
      filterSelection[key] = value;
    }
    filters.refresh();
    list.clear();
    scrollResetSignal.value++;
    await reload();
  }

  /// 一键重置筛选并刷新
  Future<void> resetFilters() async {
    var changed = false;
    filterSelection.forEach((k, v) {
      if (v.isNotEmpty) changed = true;
    });
    filterSelection.clear();
    if (changed) {
      toast('已重置筛选');
      scrollResetSignal.value++;
      await reload();
    }
  }
}

/// 筛选项选中判定（FilterBar / FilterPanel 共用，docs/ui/VOD-FILTER-MODE2-DESIGN.md §3.7）：
/// **未筛选态（该组无值/空值）时，空值项（「全部」）视为默认选中**——
/// 与 setFilter/resetFilters 的空值语义（空=无筛选）一致；有值时按值严格匹配。
/// 真机实锤（2026-10-16）：严格匹配下未筛选态所有项都不高亮，「全部」
/// 看起来「没被选中」；用户预期它是默认选中项（重置后同样成立）。
bool filterOptionSelected(
  Map<String, String> selection,
  T4FilterGroup group,
  T4FilterOption option,
) {
  final current = selection[group.key] ?? '';
  if (current.isEmpty) return option.value.isEmpty;
  return current == option.value;
}
