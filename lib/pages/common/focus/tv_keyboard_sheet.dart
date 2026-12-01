import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/common/widgets/tv_keyboard.dart';
import 'package:flutter/widgets.dart';

/// TV 自绘键盘弹层（docs/ui/TV-FOCUS-FIX-DESIGN.md §三.2b，TV 六问题
/// #3 根修的录入通道）：把 [TvKeyboard] 塞进 [showAppSheet]（弹层焦点
/// 陷阱 P3 已统一做好）——ClearableTextField 在 TV 语义下 OK 键唤起，
/// 录入完「完成」收层回焦输入框。
///
/// 高度 45% 视口：横屏矮视口（~540dp）下 ≈243dp，键盘 7 行刚好放下且
/// 不挤占表单上下文；TvKeyboard 内部 Expanded 行需要 bounded 高度，
/// showAppSheet 的 SizedBox 提供。
Future<void> showTvKeyboardSheet(
  BuildContext context, {
  required TextEditingController controller,
  String title = '输入',
  int maxChars = 500,

  /// 键盘「系统输入法」键回调：先关本弹层再触发（解锁 readOnly 并唤起
  /// 系统 IME 由调用方实现）；null = 该键留空
  VoidCallback? onIme,
}) {
  return showAppSheet<void>(
    context,
    title: title,
    heightFactor: 0.45,
    child: TvKeyboard(
      controller: controller,
      onDone: () => Navigator.of(context).pop(),
      maxChars: maxChars,
      onIme: onIme == null
          ? null
          : () {
              Navigator.of(context).pop();
              onIme();
            },
    ),
  );
}
