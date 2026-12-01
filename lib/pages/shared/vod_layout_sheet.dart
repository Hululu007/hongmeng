import 'package:ds_player/common/widgets/vod_card.dart';
import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/utils/app_background.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:material_ui/material_ui.dart';

/// 点播卡片布局选择底部面板（点播页/首页/搜索页共用）。
/// [extraEntries] 追加调用方独有布局项（如搜索页的标签云），
/// 返回值为 VodCardLayout 或 extraEntries 的 value 类型
Future<T?> showVodLayoutPicker<T extends Object>(
  BuildContext context, {
  VodCardLayout? current,
  List<(T, IconData, String)> extraEntries = const [],
  T? extraCurrent,
}) {
  final cs = Theme.of(context).colorScheme;
  Widget? check(bool selected) => selected
      ? Icon(Icons.check, size: 18, color: cs.primary)
      : null;
  Color iconColor(bool selected) =>
      selected ? cs.primary : AppColors.text2;
  return showAppSheetBox<T>(
    context,
    backgroundColor: AppBackground.sheetColor(cs.brightness),
    // 7 档 + extra 追加项，矮视口（TV/手机横屏 ~540dp）默认半高装不下
    builder: (context) => AppBackground.glassSheet(
      context,
      SafeArea(
        child: sheetScrollBody(
          context,
          Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final layout in VodCardLayout.values)
              ListTile(
                leading: Icon(
                  layout.icon,
                  size: 22,
                  color: iconColor(layout == current),
                ),
                title: Text(layout.label, style: const TextStyle(fontSize: 14)),
                trailing: check(layout == current),
                onTap: () => Navigator.pop(context, layout),
              ),
            for (final (value, icon, name) in extraEntries)
              ListTile(
                leading: Icon(
                  icon,
                  size: 22,
                  color: iconColor(value == extraCurrent),
                ),
                title: Text(name, style: const TextStyle(fontSize: 14)),
                trailing: check(value == extraCurrent),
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
