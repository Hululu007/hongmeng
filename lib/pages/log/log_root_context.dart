import 'package:ds_player/services/t4/sniffer.dart' show SnifferService;
import 'package:ds_player/utils/app_colors.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// 悬浮日志层的弹层通道（docs/infra/LOGGER-DESIGN.md）。
///
/// 悬浮窗挂在 MaterialApp builder（Navigator 之外）——showModalBottomSheet/
/// showDialog 这类 **Navigator route 弹层在真机上不稳定**（面板塌 0 高/
/// 内容不渲染，2026-09-10 实锤）。改走 **SmartDialog 自有 overlay**
/// （toast/loading 同通道）。
///
/// 两坑（真机实锤）：
/// ① Material 只给 shape（borderRadius 已含在 RoundedRectangleBorder），
///    同时传 borderRadius 触发 material_ui 断言；
/// ② SmartDialog.show 内部用 `context` 查依赖——从窗口 State（本地 Overlay
///    内）调用会 **静默不渲染**（面板开、内容空），必须保证调用时根
///    Navigator context 已挂载（主入口 main() 已 runApp，恒成立）。
Future<void> showLogSheet(Widget child, {String tag = 'logSheet'}) {
  assert(SnifferService.navigatorKey.currentContext != null,
      'showLogSheet 必须在 runApp 之后调用');
  return SmartDialog.show(
    tag: tag,
    alignment: Alignment.bottomCenter,
    builder: (_) => SizedBox(
      width: double.infinity,
      child: Material(
        color: AppColors.bgSurface,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
          side: BorderSide(color: AppColors.border, width: 1),
        ),
        child: SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 560),
            child: SingleChildScrollView(child: child),
          ),
        ),
      ),
    ),
  );
}

/// 关闭 [showLogSheet] 弹层（菜单项 onTap 里调用）
Future<void> dismissLogSheet({String tag = 'logSheet'}) =>
    SmartDialog.dismiss(tag: tag);
