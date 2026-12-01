import 'package:ds_player/common/density.dart';
import 'package:ds_player/pages/common/focus/ds_focusable.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:material_ui/material_ui.dart';

/// 胶囊选择按钮（筛选面板/点播分类行共用）：StadiumBorder 描边胶囊，
/// 选中填充主色白字，无系统 chip 的最小触摸高度——紧凑风格的单一来源。
class PillButton extends StatelessWidget {
  const PillButton(
    this.label, {
    super.key,
    required this.selected,
    required this.onTap,
    this.trailing,
    this.subtle = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  /// 尾部附加组件（如筛选小图标）：嵌入按钮内部右侧，与文字同排
  final Widget? trailing;

  /// 轻量变体（常驻筛选行专用，docs/ui/VOD-FILTER-MODE2-DESIGN.md §3.3）：
  /// 未选=无描边纯文字；选中=主色 12% 淡底 + 35% 描边 + 主色文字（非实心）
  /// ——与分类行「实心主色」重态形成层级。默认 false 零回归
  final bool subtle;

  @override
  Widget build(BuildContext context) {
    // 选中色取 colorScheme.primary 而非 AppColors.primary：动态取色
    // （dynamicColor）下二者脱节，cs.primary 才是实际渲染的主题色
    final cs = Theme.of(context).colorScheme;
    final bg = selected
        ? (subtle ? cs.primary.withValues(alpha: 0.12) : cs.primary)
        : Colors.transparent;
    final side = selected
        ? (subtle ? cs.primary.withValues(alpha: 0.35) : cs.primary)
        : (subtle ? Colors.transparent : AppColors.border);
    final fg = selected
        ? (subtle ? cs.primary : cs.onPrimary)
        : AppColors.text2;
    // TV 焦点：DsFocusable 提供焦点色描边+光晕（chips 行此前只有
    // InkWell 默认灰底，遥控聚焦不可辨——2026-09-27 用户实锤）；触摸
    // 形态 DsFocusable 直接透传零影响。徽章关（密集小控件）、focusFill
    // 不开（child 自带实底会盖住底衬）
    return DsFocusable(
      onActivate: onTap,
      showBadge: false,
      borderRadius: Ds.r3,
      child: Material(
        color: bg,
        // 固定小圆角而非全胶囊（StadiumBorder 圆角=高度一半，短按钮显得又圆又胖）
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Ds.r3),
          side: BorderSide(color: side),
        ),
        child: InkWell(
          customBorder: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Ds.r3)),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: Ds.fsBody,
                    height: 1.4,
                    fontWeight: selected && subtle ? FontWeight.w600 : null,
                    color: fg,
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
    );
  }
}
