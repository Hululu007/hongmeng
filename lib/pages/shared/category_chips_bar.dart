import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/common/density.dart';
import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/pages/common/focus/ds_focus_box.dart';
import 'package:ds_player/pages/common/focus/ds_focusable.dart';
import 'package:ds_player/common/widgets/pill_button.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:material_ui/material_ui.dart';

/// 分类 chips 行（点播/首页共用）：
/// - [skeleton]=true 渲染换源/首屏期间的骨架胶囊（宽度固定序列占位）
/// - chips 横向滚动，选中态高亮；[funnel]=true 时选中 chip 内嵌筛选漏斗
///   （视觉指示，点击仍走 [onSelect] 由调用方决定弹筛选面板还是切换）
/// - [onExpand] 非空时行尾显示「全部分类」展开按钮，配 [showCategorySheet]
class CategoryChipsBar extends StatelessWidget {
  const CategoryChipsBar({
    super.key,
    required this.scope,
    required this.tabs,
    required this.selectedIndex,
    required this.onSelect,
    this.skeleton = false,
    this.funnel = false,
    this.onExpand,
    this.preExpand,
    // 高 36（点播对齐凡人批笔2：凡人分类 chip 高 36，原 28 太矮）；
    // 仅默认值变，显式传高的调用方不受影响
    this.height = 36,
    this.actionsScope,
  });

  /// 键空间前缀：chips 常驻于 IndexedStack 的多个页面（点播/首页），
  /// GlobalObjectKey 要求全树唯一，必须按页面前缀隔离
  final String scope;

  /// 完整 tabs（含首项「推荐」/占位）
  final List<T4Category> tabs;
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final bool skeleton;
  final bool funnel;
  final VoidCallback? onExpand;

  /// 展开钮（onExpand）**之前**的附加动作槽（方案 2 重置筛选入口，
  /// docs/ui/VOD-FILTER-MODE2-DESIGN.md §3.6）；null 不渲染，零回归
  final Widget? preExpand;
  final double height;

  /// UiActions 语义 id 作用域（如 'vod_cats' → `vod_cats.cat.$i`）：自动化
  /// 按分类下标驱动切换（对齐 home.cat.$i）。null 不注册；调用方 dispose
  /// 时负责 unbindOwner
  final String? actionsScope;

  /// chips 全局键：sheet 选完 / 手势滑完用 [ensureChipVisible] 滚动定位。
  /// **必须缓存同实例**：GlobalObjectKey 的相等性走 `identical(value)`，
  /// 渲染端与查询端各自运行时插值出的是两个 String 对象，永不互认 →
  /// currentContext 恒 null、静默不滚动（2026-10-17 同类坑实锤）
  static final Map<String, GlobalObjectKey> _keys = {};

  static GlobalObjectKey keyOf(String scope, int i) => _keys.putIfAbsent(
        '${scope}_chip_$i',
        () => GlobalObjectKey('${scope}_chip_$i'),
      );

  /// 定位到指定 chip（走 GlobalObjectKey，无需调用方 context——sheet 关闭
  /// 后的 async gap 中调用也安全）
  static void ensureChipVisible(String scope, int i) {
    final ctx = keyOf(scope, i).currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 200),
        alignment: 0.3,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (skeleton) {
      const widths = [56.0, 44.0, 64.0, 50.0, 58.0];
      return SizedBox(
        height: height,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          itemCount: widths.length,
          separatorBuilder: (_, _) => const SizedBox(width: 6),
          itemBuilder: (context, i) => Container(
            width: widths[i],
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(8),
            ),
            child: const SizedBox(height: 14),
          ),
        ),
      );
    }
    // 语义 id 幂等覆盖（build 内注册：tabs 数随源/分类刷新，覆盖对齐）
    final catScope = actionsScope;
    if (catScope != null) {
      UiActions.bindScope(catScope, {
        for (var i = 0; i < tabs.length; i++)
          '$catScope.cat.$i': () => onSelect(i),
      });
    }
    return SizedBox(
      height: height,
      child: Row(
        children: [
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              itemCount: tabs.length,
              separatorBuilder: (_, _) => const SizedBox(width: 4),
              itemBuilder: (context, i) {
                final selected = i == selectedIndex;
                // 已选中且有筛选：按钮内嵌筛选漏斗（点击任意位置都弹筛选
                // 面板，漏斗为视觉指示）；未选中点击正常切换
                return Center(
                  child: _CategoryChip(
                    tabs[i].name,
                    key: CategoryChipsBar.keyOf(scope, i),
                    selected: selected,
                    trailing: selected && funnel
                        ? const Padding(
                            padding: EdgeInsets.all(1.5),
                            child: Icon(
                              Icons.filter_alt,
                              size: 13,
                              color: Colors.white,
                            ),
                          )
                        : null,
                    onTap: () => onSelect(i),
                  ),
                );
              },
            ),
          ),
          // 附加动作槽（方案 2 重置筛选；位于展开钮之前）
          ?preExpand,
          // 固定展开按钮：纯图标小占位，不加背景/渐变（避免亮色主题下出现色块边界）
          if (onExpand != null)
            SizedBox(
              width: 28,
              // DsFocusBox：裸 IconButton 焦点态补焦点色描边（TV 遥控可辨）
              child: DsFocusBox(
                onActivate: onExpand,
                borderRadius: 6,
                child: IconButton(
                  tooltip: '全部分类',
                  iconSize: 16,
                  color: AppColors.text2,
                  constraints:
                      const BoxConstraints(minWidth: 28, minHeight: 28),
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.expand_more),
                  onPressed: onExpand,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 分类栏专用 chip（点播对齐凡人批笔2）：高 36、横向内边距 14，
/// 选中态渐变填充——照凡人分类 chip 的渐变形态，但色值走本主题
/// 主色深浅两档（cs.primary → HSL 明度 -0.10），不引进凡人的
/// teal 硬编码（多源合映主题令牌优先，与演员库批「界面照搬、主题
/// 不搬」同口径）。未选 = surfaceContainerHigh 浅底 + 次级文字。
/// 只用在 [CategoryChipsBar] 内：全局 PillButton 不动，筛选面板/
/// 选集/弹层等其它胶囊保持原样。
class _CategoryChip extends StatelessWidget {
  const _CategoryChip(
    this.label, {
    super.key,
    required this.selected,
    required this.onTap,
    this.trailing,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final hsl = HSLColor.fromColor(cs.primary);
    final deep = hsl
        .withLightness((hsl.lightness - 0.10).clamp(0.0, 1.0))
        .toColor();
    // 焦点/点按结构与 PillButton 同款（DsFocusable 描边 + InkWell
    // 水波），底形换成固定高 36 的渐变/浅底容器
    return DsFocusable(
      onActivate: onTap,
      showBadge: false,
      borderRadius: Ds.r3,
      child: Container(
        height: 36,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(Ds.r3),
          color: selected ? null : cs.surfaceContainerHigh,
          gradient: selected
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [cs.primary, deep],
                  stops: const [0, 1],
                )
              : null,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            customBorder: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Ds.r3),
            ),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: Ds.fsTitle,
                      height: 1.4,
                      fontWeight: selected ? FontWeight.w600 : null,
                      color: selected ? cs.onPrimary : AppColors.text2,
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: 4),
                    trailing!,
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 「全部分类」底部弹层：返回选中下标（取消返回 null）。
/// 容器结构对齐筛选面板（showFilterSheet）——固定高度全宽填充
Future<int?> showCategorySheet(
  BuildContext context, {
  required List<T4Category> tabs,
  required int current,
}) {
  return showAppSheet<int>(
    context,
    title: '全部分类',
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Align(
        alignment: Alignment.topLeft,
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (var i = 0; i < tabs.length; i++)
              PillButton(
                tabs[i].name,
                selected: current == i,
                onTap: () => Navigator.pop(context, i),
              ),
          ],
        ),
      ),
    ),
  );
}
