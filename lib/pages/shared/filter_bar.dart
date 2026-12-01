import 'package:ds_player/common/density.dart';
import 'package:ds_player/models/common/filter_display.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/pages/shared/category_filter.dart';
import 'package:ds_player/pages/common/focus/ds_focus_box.dart';
import 'package:ds_player/pages/common/focus/ds_focusable.dart';
import 'package:ds_player/common/widgets/pill_button.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

/// 常驻筛选行（方案 2，docs/ui/VOD-FILTER-MODE2-DESIGN.md §三）：
/// 分类行下方「每个筛选条件各占一行」的筛选区——
/// 行 = 组名标签 + 选项流；内容超出可用宽的行可横滚、行尾出现 ⌄；
/// ⌄ 展开该组的单组面板（showFilterGroupSheet，只看这一组全部项目）。
/// 首页/点播共用；数据与回调同 FilterPanel（groups/selection/onSelect）。
///
/// **响应式自持**（调用点无需再包 Obx）：GetX 的 Rx 依赖注册窗口只在
/// Obx builder 的同步执行期（`RxInterface.notifyChildren` 出栈即恢复
/// proxy）——子组件的 build 里读 Rx **不注册**依赖，故「组表 × 已选值」
/// 快照必须在本组件自己的 Obx 同步段取。若调用点用零依赖 Obx 包壳
/// （builder 只做非 Rx 判断），GetX 直接抛「improper use」红屏——
/// 2026-10-16 真机实锤，勿退回该形态。
class FilterBar extends StatelessWidget {
  const FilterBar({
    super.key,
    required this.groups,
    required this.selection,
    required this.onSelect,
    this.actionsScope,
  });

  /// 当前分类的筛选组（filters）
  final RxList<T4FilterGroup> groups;

  /// 已选筛选（filterSelection）
  final RxMap<String, String> selection;

  /// 点选回调（复用 controller.setFilter，点击即生效、同项再点取消）
  final void Function(String key, String value) onSelect;

  /// UiActions 语义 id 作用域（'home' / 'vod' / 'vod.custom.xx'）：
  /// 注册 `<scope>.filter.<gi>.<oi>`（选项）与 `<scope>.filter.more.<gi>`
  /// （⌄ 面板）；owner = `<scope>_filter`，调用点 dispose 时 unbindOwner
  final String? actionsScope;

  @override
  Widget build(BuildContext context) {
    // 整块显示/隐藏订阅（局部重建）：隐藏态由「再点已选分类 chip」切换
    // （页面侧写 filterCollapsedNotifier）——隐藏后整块不渲染（无细条，
    // 2026-10-16 用户拍板：折叠 = 隐藏，入口沿用分类 chip 漏斗）
    return ValueListenableBuilder<bool>(
      valueListenable: filterCollapsedNotifier,
      builder: (context, collapsed, _) {
        if (collapsed) return const SizedBox.shrink();
        return Obx(() {
          // 同步段快照（=依赖注册窗口）：组表逐元素读 + 已选值整体读
          final gs = List<T4FilterGroup>.of(groups);
          if (gs.isEmpty) return const SizedBox.shrink();
          final sel = Map<String, String>.from(selection);
          // 语义 id 幂等覆盖（重建即重注册，模式对齐 CategoryChipsBar）
          final scope = actionsScope;
          if (scope != null) {
            UiActions.bindScope('${scope}_filter', {
              for (var gi = 0; gi < gs.length; gi++) ...{
                for (var oi = 0; oi < gs[gi].options.length; oi++)
                  '$scope.filter.$gi.$oi': () =>
                      onSelect(gs[gi].key, gs[gi].options[oi].value),
                '$scope.filter.more.$gi': () => showFilterGroupSheet(
                      context,
                      group: gs[gi],
                      selection: selection,
                      onSelect: onSelect,
                    ),
              },
            });
          }
          return _rows(context, gs, sel);
        });
      },
    );
  }

  /// 展开态：每组一行
  Widget _rows(
    BuildContext context,
    List<T4FilterGroup> gs,
    Map<String, String> sel,
  ) {
    return Column(
      children: [
        for (final g in gs)
          // key 按组键控：切分类后组数/顺序变化时行 State（溢出态）不错位
          _FilterGroupRow(
            key: ValueKey('filter_row_${g.key}'),
            group: g,
            selection: sel,
            onSelect: onSelect,
            onMore: () => showFilterGroupSheet(
              context,
              group: g,
              selection: selection,
              onSelect: onSelect,
            ),
          ),
      ],
    );
  }
}

/// 单个筛选组行：组名标签 + 选项横滚区 + 溢出时行尾 ⌄。
class _FilterGroupRow extends StatefulWidget {
  const _FilterGroupRow({
    super.key,
    required this.group,
    required this.selection,
    required this.onSelect,
    required this.onMore,
  });

  final T4FilterGroup group;

  /// 已选快照（普通 Map；响应式重建由 FilterBar 的 Obx 驱动——本组件
  /// build 不在依赖注册窗口内，不可直接读 Rx）
  final Map<String, String> selection;

  final void Function(String key, String value) onSelect;

  /// 行尾 ⌄ 点击（FilterBar 闭包捕获 RxMap 走单组面板）
  final VoidCallback onMore;

  @override
  State<_FilterGroupRow> createState() => _FilterGroupRowState();
}

class _FilterGroupRowState extends State<_FilterGroupRow> {
  /// 该行内容是否溢出（=可横滚、显示 ⌄）。由 ScrollMetricsNotification
  /// 判定：内容/视口尺寸变化后都会发出（区别于只在滚动时发的
  /// ScrollNotification），切分类/旋转屏后自动重判。初值 false=不显示 ⌄，
  /// 首帧布局后通知即修正
  bool _overflowing = false;

  /// 该组已有选中值（非「全部」语义）——⌄ 角标指示（横滚后已选项
  /// 不可见时的唯一提示）。「全部」项 value 为空串（setFilter/resetFilters
  /// 的空值语义），故非空即「在筛选中」
  bool get _hasSelection =>
      (widget.selection[widget.group.key] ?? '').isNotEmpty;

  bool _onMetrics(ScrollMetricsNotification n) {
    final overflowing = n.metrics.maxScrollExtent > 0;
    if (overflowing != _overflowing) {
      // 通知在布局阶段发出——延后到帧末 setState，避免 layout 期间
      // markNeedsBuild 断言
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && overflowing != _overflowing) {
          setState(() => _overflowing = overflowing);
        }
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.group;
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: Ds.chipRowHeight,
      child: Row(
        children: [
          // 组名标签（多组辨识；参考图单组源无标签，DsPlayer 2~4 组需要）
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 12, end: 4),
            child: Text(
              g.name,
              style: TextStyle(fontSize: Ds.fsBadge, color: AppColors.text3),
            ),
          ),
          Expanded(
            child: NotificationListener<ScrollMetricsNotification>(
              onNotification: _onMetrics,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsetsDirectional.only(end: 6),
                child: Row(
                  children: [
                    for (final opt in g.options)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 4),
                        child: PillButton(
                          opt.label,
                          // 轻量变体：未选无描边纯文字、选中主色淡底（非实心）
                          subtle: true,
                          // 共享判定：未筛选态「全部」默认选中（§3.7）
                          selected: filterOptionSelected(
                              widget.selection, g, opt),
                          onTap: () => widget.onSelect(g.key, opt.value),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          // 溢出才出 ⌄（内容少的组整组平铺，无 ⌄ 无滚动——用户拍板）
          if (_overflowing)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 4),
              child: DsFocusBox(
                onActivate: widget.onMore,
                child: IconButton(
                  tooltip: '展开${g.name}',
                  iconSize: Ds.ic2,
                  color: AppColors.text2,
                  constraints:
                      const BoxConstraints(minWidth: 28, minHeight: 28),
                  padding: EdgeInsets.zero,
                  icon: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      const Icon(Icons.expand_more),
                      // 已选角标（横滚后已选项不可见时的提示）
                      if (_hasSelection)
                        Positioned(
                          top: -4,
                          right: -6,
                          child: Container(
                            padding:
                                const EdgeInsets.symmetric(horizontal: 3),
                            decoration: BoxDecoration(
                              color: cs.primary,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '1',
                              style: TextStyle(
                                fontSize: 9,
                                height: 1.4,
                                fontWeight: FontWeight.w700,
                                color: cs.onPrimary,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  onPressed: widget.onMore,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 单组展开面板（⌄ 打开，docs/ui/VOD-FILTER-MODE2-DESIGN.md §3.4）：
/// 标题（组名 / 共 N 个 / ✕）+ 两列选项网格；点击即生效、面板保持打开
/// （便于连续对比切换），✕ / 遮罩 / 返回键关闭。与行内读写同一
/// filterSelection，双向同步天然成立。
Future<void> showFilterGroupSheet(
  BuildContext context, {
  required T4FilterGroup group,
  required RxMap<String, String> selection,
  required void Function(String key, String value) onSelect,
}) {
  return showAppSheetBox<void>(
    context,
    builder: (ctx) => _FilterGroupSheetBody(
      group: group,
      selection: selection,
      onSelect: onSelect,
    ),
  );
}

class _FilterGroupSheetBody extends StatelessWidget {
  const _FilterGroupSheetBody({
    required this.group,
    required this.selection,
    required this.onSelect,
  });

  final T4FilterGroup group;
  final RxMap<String, String> selection;
  final void Function(String key, String value) onSelect;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // 标题行：组名（左）/ 共 N 个 / ✕（右）
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 8, 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  group.name,
                  style: TextStyle(
                    fontSize: Ds.fsHead,
                    fontWeight: FontWeight.w600,
                    color: AppColors.text1,
                  ),
                ),
              ),
              Text(
                '共 ${group.options.length} 个',
                style: TextStyle(
                  fontSize: Ds.fsCaption,
                  color: AppColors.text3,
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: '关闭',
                iconSize: Ds.ic2,
                color: AppColors.text2,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                padding: EdgeInsets.zero,
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
        // 两列选项网格（Obx 订阅选中态；超高内部滚动，限视口 80% 防横屏
        // 矮视口溢出——sheetScrollBody 既有基座）
        Flexible(
          child: Obx(() {
            // 同步段快照：LayoutBuilder 的 builder 在布局阶段执行，其中读
            // Rx 不注册依赖（AGENTS 既有坑），故选中值先快照再进布局
            final sel = Map<String, String>.from(selection);
            return sheetScrollBody(
              context,
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 16),
                child: LayoutBuilder(
                  builder: (context, cons) {
                    const gap = 10.0;
                    final w = (cons.maxWidth - gap) / 2;
                    return Wrap(
                      spacing: gap,
                      runSpacing: gap,
                      children: [
                        for (final opt in group.options)
                          SizedBox(
                            width: w,
                            height: 42,
                            child: _OptionBlock(
                              label: opt.label,
                              // 共享判定：未筛选态「全部」默认选中（§3.7）
                              selected: filterOptionSelected(sel, group, opt),
                              onTap: () => onSelect(group.key, opt.value),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            );
          }),
        ),
      ],
    );
  }
}

/// 单组面板的选项块（两列网格单元）：选中=主色 12% 淡底 + 35% 描边 +
/// 主色 600（与行内 subtle 变体同色系，尺寸放大为块状）
class _OptionBlock extends StatelessWidget {
  const _OptionBlock({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return DsFocusable(
      onActivate: onTap,
      showBadge: false,
      borderRadius: Ds.r3,
      child: Material(
        color: selected
            ? cs.primary.withValues(alpha: 0.12)
            : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Ds.r3),
          side: BorderSide(
            color: selected
                ? cs.primary.withValues(alpha: 0.35)
                : Colors.transparent,
          ),
        ),
        child: InkWell(
          customBorder: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Ds.r3),
          ),
          onTap: onTap,
          child: Center(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: Ds.fsTitle,
                fontWeight: selected ? FontWeight.w600 : null,
                color: selected ? cs.primary : AppColors.text2,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
