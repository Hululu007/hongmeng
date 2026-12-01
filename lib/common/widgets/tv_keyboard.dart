import 'package:ds_player/pages/common/focus/ds_focusable.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:material_ui/material_ui.dart';

/// TV 自绘键盘（docs/ui/TV-KEYBOARD-PUSH-DESIGN.md §5.1，原型 20 · 屏 A）。
///
/// 7 列网格：功能行 7 键（推送/←/→/⌫/搜索/清空/IME，宿主回调缺位时
/// 槽位留空保持列对齐）+ 字符区 A–Z 0–8（5 行排满）+ 尾行 9 与空格长键。
/// 键帽全走 DsFocusable（方向遍历交给 SDK 几何策略，OK 三键激活；键盘
/// 行 0 ↑ 几何遍历自然落到上方输入框、边界方向查无可聚焦项时焦点不动 =
/// 天然吃键，均无需自写策略）。
///
/// **连删**：SingleActivator 默认 includeRepeats，遥控器按住 OK 的
/// KeyRepeatEvent 会重复触发 ⌫ 的 onActivate —— 连删零额外代码；
/// 其他键帽的重复触发即打字重复，语义同样正确。
///
/// 纯受控组件：文本操控全部经外部 [controller]（光标处插入/删除），
/// 搜索/推送/IME 行为由宿主回调决定，本组件不依赖业务。
class TvKeyboard extends StatelessWidget {
  const TvKeyboard({
    super.key,
    required this.controller,
    this.onSearch,
    this.onPush,
    this.onIme,
    this.onDone,
    this.maxChars = 50,
  });

  final TextEditingController controller;

  /// 搜索键（搜索页语义）；null 且 [onDone] 也为 null 时该槽位留空
  final VoidCallback? onSearch;

  /// 推送键（打开推送引导页）；null 则该槽位留空
  final VoidCallback? onPush;

  /// IME 键（显式唤起系统输入法的回退通道）；null 同上
  final VoidCallback? onIme;

  /// 完成键（键盘 sheet 语义，TV-FOCUS-FIX-DESIGN.md §三.2b）：传入时
  /// 功能行第 5 槽由「搜索」变「完成」（TV-FOCUS-FIX 键盘弹层的收起通道）
  final VoidCallback? onDone;

  final int maxChars;

  void _insert(String ch) {
    final text = controller.text;
    if (text.length >= maxChars) return;
    final sel = controller.selection;
    // selection 可能失效（越界/反向/-1），兜底贴末尾
    var s = sel.isValid ? sel.baseOffset : -1;
    if (s < 0 || s > text.length) s = text.length;
    controller.value = TextEditingValue(
      text: text.replaceRange(s, s, ch),
      selection: TextSelection.collapsed(offset: s + ch.length),
    );
  }

  void _backspace() {
    final text = controller.text;
    if (text.isEmpty) return;
    final sel = controller.selection;
    if (sel.isValid && !sel.isCollapsed) {
      final s = sel.start.clamp(0, text.length);
      final e = sel.end.clamp(0, text.length);
      controller.value = TextEditingValue(
        text: text.replaceRange(s, e, ''),
        selection: TextSelection.collapsed(offset: s),
      );
      return;
    }
    var base = sel.baseOffset;
    if (base < 0 || base > text.length) base = text.length;
    if (base <= 0) return;
    controller.value = TextEditingValue(
      text: text.replaceRange(base - 1, base, ''),
      selection: TextSelection.collapsed(offset: base - 1),
    );
  }

  void _moveCursor(int delta) {
    final text = controller.text;
    var base = controller.selection.baseOffset;
    if (base < 0 || base > text.length) base = text.length;
    final target = (base + delta).clamp(0, text.length);
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: target),
    );
  }

  void _clear() {
    controller.value =
        const TextEditingValue(text: '', selection: TextSelection.collapsed(offset: 0));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // 功能行 7 槽：宿主回调缺位的槽留空保持列对齐；首个非空槽 autofocus
    // ——宿主 FocusScope.requestFocus()（输入框 OK 跳键盘）的落点
    final doneOrSearch = onDone ?? onSearch;
    final fnSlots = <(IconData, String, VoidCallback?, bool)>[
      (Icons.send_outlined, '手机推送', onPush, false),
      (Icons.chevron_left, '光标左移', () => _moveCursor(-1), false),
      (Icons.chevron_right, '光标右移', () => _moveCursor(1), false),
      (Icons.backspace_outlined, '退格·按住连删', _backspace, false),
      (
        onDone != null ? Icons.task_alt_rounded : Icons.search_rounded,
        onDone != null ? '完成' : '搜索',
        doneOrSearch,
        true,
      ),
      (Icons.restart_alt, '清空', _clear, false),
      (Icons.keyboard_alt_outlined, '系统输入法', onIme, false),
    ];
    var firstFnSeen = false;
    Widget fnSlot((IconData, String, VoidCallback?, bool) slot) {
      final (icon, tooltip, onTap, primary) = slot;
      if (onTap == null) return const Expanded(child: SizedBox());
      final autofocus = !firstFnSeen;
      firstFnSeen = true;
      return Expanded(
        child: _KeyCap(
          icon: icon,
          tooltip: tooltip,
          primary: primary,
          autofocus: autofocus,
          onTap: onTap,
        ),
      );
    }

    Widget charSlot(String label) => Expanded(
          child: _KeyCap(label: label, onTap: () => _insert(label)),
        );
    return Container(
      padding: const EdgeInsets.all(7),
      decoration: BoxDecoration(
        color: AppColors.bgSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.outline.withValues(alpha: 0.22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Row(children: [for (final s in fnSlots) fnSlot(s)]),
          ),
          ...const [
            ['A', 'B', 'C', 'D', 'E', 'F', 'G'],
            ['H', 'I', 'J', 'K', 'L', 'M', 'N'],
            ['O', 'P', 'Q', 'R', 'S', 'T', 'U'],
            ['V', 'W', 'X', 'Y', 'Z', '0', '1'],
            ['2', '3', '4', '5', '6', '7', '8'],
          ].map((row) => Expanded(
                child: Row(children: [for (final ch in row) charSlot(ch)]),
              )),
          Expanded(
            child: Row(
              children: [
                charSlot('9'),
                Expanded(
                  flex: 6,
                  child: _KeyCap(label: '空格', onTap: () => _insert(' ')),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 单个键帽：DsFocusable 包装（TV 焦点视觉 + OK 三键激活，全形态统一
/// 结构勿拆——2026-09-24 评审实锤）。触摸/非 TV 形态直接 onTap 点击。
class _KeyCap extends StatelessWidget {
  const _KeyCap({
    this.label,
    this.icon,
    this.tooltip = '',
    this.primary = false,
    this.autofocus = false,
    required this.onTap,
  });

  final String? label;
  final IconData? icon;

  /// 语义标注（Semantics，无视觉 Tooltip）
  final String tooltip;
  final bool primary;

  /// 域获焦时接住焦点（功能行首个非空槽；键盘态进入/输入框 OK 跳入）
  final bool autofocus;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(3.5),
      child: DsFocusable(
        borderRadius: 9,
        showBadge: false,
        onActivate: onTap,
        autofocus: autofocus,
        child: Material(
          color: primary ? cs.primary : AppColors.bgApp,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(9),
            side: BorderSide(
              color: primary ? cs.primary : cs.outline.withValues(alpha: 0.35),
            ),
          ),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(9),
            child: Center(
              child: icon != null
                  ? Icon(icon,
                      size: 17, color: primary ? cs.onPrimary : AppColors.text2)
                  : Text(
                      label!,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: primary ? cs.onPrimary : AppColors.text1,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
