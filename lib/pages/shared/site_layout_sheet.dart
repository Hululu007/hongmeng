import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/utils/app_background.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:material_ui/material_ui.dart';

/// 换源布局四档元数据（顺序 = 持久化循环顺序，与 site_picker_sheet 的
/// kSitePickerLayouts 一致勿乱）：值 = Pref.sitePickerLayout 存量字符串，
/// 名称带列数提示（面板项文案）
const List<(String, IconData, String)> kSiteLayoutEntries = [
  ('list', Icons.view_list_outlined, '列表'),
  ('grid', Icons.grid_view_outlined, '网格 3 列'),
  ('compact', Icons.calendar_view_month_outlined, '紧凑 4 列'),
  ('icons', Icons.circle_outlined, '纯图标 5 列'),
];

/// 换源弹层布局选择底部面板（docs/ui/SITE-PICKER-UPGRADE-DESIGN.md §2.2），
/// 视觉对齐点播页 showVodLayoutPicker（玻璃化 + 主色高亮 + 对勾），
/// 返回选中的布局字符串（kSitePickerLayouts 之一），取消返回 null
Future<String?> showSiteLayoutPicker(BuildContext context, {String? current}) {
  final cs = Theme.of(context).colorScheme;
  Widget? check(bool selected) =>
      selected ? Icon(Icons.check, size: 18, color: cs.primary) : null;
  Color iconColor(bool selected) => selected ? cs.primary : AppColors.text2;
  return showAppSheetBox<String>(
    context,
    backgroundColor: AppBackground.sheetColor(cs.brightness),
    // 统一限高滚动壳（同 vod_layout：防未来档位增长在矮视口溢出）
    builder: (context) => AppBackground.glassSheet(
      context,
      SafeArea(
        child: sheetScrollBody(
          context,
          Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (value, icon, name) in kSiteLayoutEntries)
              ListTile(
                leading:
                    Icon(icon, size: 22, color: iconColor(value == current)),
                title: Text(name, style: const TextStyle(fontSize: 14)),
                trailing: check(value == current),
                onTap: () => Navigator.pop(context, value),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
      ),
    ),
  );
}
