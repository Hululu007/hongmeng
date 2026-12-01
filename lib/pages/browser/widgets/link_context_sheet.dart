/// 长按链接菜单（设计稿 §十）：新标签 / 后台打开 / 复制 / 分享。
library;

import 'package:ds_player/common/density.dart';
import 'package:ds_player/pages/browser/browser_controller.dart';
import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

/// 打开四菜单；[onOpenNew] / [onOpenBackground] 由 L3 实现（标签操作）。
Future<void> showLinkContextSheet(
  BuildContext context, {
  required String url,
  required VoidCallback onOpenNew,
  required VoidCallback onOpenBackground,
  required BrowserController controller,
}) async {
  final target = url.trim();
  if (target.isEmpty) return;
  controller.linkUrl.value = target;
  controller.openOverlay(BrowserOverlay.linkMenu);
  await showAppSheetBox<void>(
    context,
    builder: (sheetContext) {
      Widget row(IconData icon, String label, Future<void> Function() onTap) =>
          ListTile(
            leading: Icon(icon, size: Ds.ic4),
            title: Text(label, style: const TextStyle(fontSize: Ds.fsTitle)),
            onTap: () async {
              Navigator.of(sheetContext).pop();
              await onTap();
            },
          );
      return sheetScrollBody(
        sheetContext,
        SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
                child: Text(
                  target,
                  style: TextStyle(
                    fontSize: Ds.fsCaption,
                    color: Theme.of(sheetContext).colorScheme.outline,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              row(Icons.open_in_new, '在新标签页打开', () async => onOpenNew()),
              row(Icons.tab_unselected_outlined, '在后台打开',
                  () async => onOpenBackground()),
              row(Icons.copy_all_outlined, '复制链接', () async {
                await Clipboard.setData(ClipboardData(text: target));
                SmartDialog.showToast('已复制链接');
              }),
              row(Icons.share_outlined, '分享', () async {
                await SharePlus.instance.share(ShareParams(text: target));
              }),
            ],
          ),
        ),
      );
    },
  );
  controller.linkUrl.value = '';
  if (controller.overlay.value == BrowserOverlay.linkMenu) {
    controller.overlay.value = BrowserOverlay.none;
  }
}
