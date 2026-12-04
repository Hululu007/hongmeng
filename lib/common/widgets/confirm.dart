import 'package:ds_player/common/widgets/xp_dialog.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 通用确认弹窗（favorite/history 等清空/删除场景共用）。
/// fork getx 无 Get.dialog，走 showDialog + Get.back 返回结果。
Future<bool> confirmAction(
  BuildContext context, {
  required String content,
  String confirmText = '删除',
}) async {
  // 自动化语义 id（真机确认框无法坐标盲点）：弹窗期间注册、关闭即注销
  UiActions.bindScope('dialog', {
    'dialog.confirm': () => Get.back<bool>(result: true),
    'dialog.cancel': () => Get.back<bool>(result: false),
  });
  try {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => XpDialog(
        title: '提示',
        content: Text(content),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Get.back<bool>(result: false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Get.back<bool>(result: true),
            child: Text(confirmText),
          ),
        ],
      ),
    );
    return ok == true;
  } finally {
    UiActions.unbindOwner('dialog');
  }
}
