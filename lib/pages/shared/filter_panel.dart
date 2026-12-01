import 'package:ds_player/common/density.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/shared/category_filter.dart';
import 'package:ds_player/common/widgets/pill_button.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

/// 筛选面板「放映手册」双形态（docs/ui/UI-REDESIGN-PHASE2.md 阶段 2/3）：
/// - 桌面：左侧栏常驻（可滚动，底部重置按钮）
/// - 移动：收进「筛选」按钮的 bottom sheet（同面板 + 重置）
/// 输入 groups/selection + onSelect/onReset 回调，控制器逻辑留在调用方。
class FilterPanel extends StatelessWidget {
  const FilterPanel({
    super.key,
    required this.groups,
    required this.selection,
    required this.onSelect,
    required this.onReset,
    this.isSidebar = false,
  });

  final List<T4FilterGroup> groups;
  final RxMap<String, String> selection;
  final void Function(String key, String value) onSelect;
  final VoidCallback onReset;

  /// 侧栏形态：纵向铺满可滚动；面板形态：组间更紧凑
  final bool isSidebar;

  int get _activeCount => selection.values.where((v) => v.isNotEmpty).length;

  @override
  Widget build(BuildContext context) {
    if (groups.isEmpty) return const SizedBox.shrink();
    final body = Obx(
      () => ListView.builder(
        padding: EdgeInsetsDirectional.only(
          top: isSidebar ? 8 : 4,
          bottom: isSidebar ? 8 : 0,
        ),
        itemCount: groups.length,
        itemBuilder: (context, i) => _group(context, groups[i]),
      ),
    );
    if (!isSidebar) return body;
    // 侧栏：可滚动 + 底部常驻重置
    return Column(
      children: [
        Expanded(child: body),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: _activeCount > 0
                    ? AppColors.primary
                    : AppColors.text3,
                side: BorderSide(
                  color: _activeCount > 0
                      ? AppColors.primary
                      : AppColors.border,
                ),
              ),
              onPressed: onReset,
              icon: const Icon(Icons.restart_alt, size: 16),
              label: Text(_activeCount > 0 ? '重置筛选($_activeCount)' : '重置筛选'),
            ),
          ),
        ),
      ],
    );
  }

  Widget _group(BuildContext context, T4FilterGroup g) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
            child: Text(
              g.name,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.text2,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final opt in g.options)
                  _chip(
                    opt.label,
                    // 共享判定：未筛选态「全部」默认选中（§3.7，勿退回严格匹配）
                    selected: filterOptionSelected(selection, g, opt),
                    onTap: () => onSelect(g.key, opt.value),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _chip(String label, {required bool selected, required VoidCallback onTap}) {
    return PillButton(label, selected: selected, onTap: onTap);
  }
}

/// 弹出移动端筛选 bottom sheet（FilterPanel 面板形态 + 重置）。
/// 背景启用时玻璃化（半透明底 + 毛玻璃），与换源弹层一致
Future<void> showFilterSheet(
  BuildContext context, {
  required List<T4FilterGroup> groups,
  required RxMap<String, String> selection,
  required void Function(String key, String value) onSelect,
  required VoidCallback onReset,
}) {
  return showAppSheet<void>(
    context,
    title: '筛选',
    heightFactor: 0.65,
    titleStyle: TextStyle(
      fontSize: Ds.fsHead,
      fontWeight: FontWeight.w600,
      color: AppColors.text1,
    ),
    child: FilterPanel(
      groups: groups,
      selection: selection,
      onSelect: onSelect,
      onReset: onReset,
    ),
  );
}
