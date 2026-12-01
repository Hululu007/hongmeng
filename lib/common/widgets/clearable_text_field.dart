import 'package:ds_player/pages/common/focus/tv_keyboard_sheet.dart';
import 'package:ds_player/utils/tv_keys.dart';
import 'package:ds_player/utils/wide_layout.dart';
import 'package:flutter/services.dart'
    show KeyDownEvent, KeyRepeatEvent, LogicalKeyboardKey, SystemChannels;
import 'package:material_ui/material_ui.dart';

/// 统一清除按钮输入框（docs/ui/INPUT-CLEARABLE-DESIGN.md）：有值即显示
/// `Icons.cancel_rounded` 清除按钮，点击 `controller.clear()` 并统一走
/// `onChanged('')`（无 controller 的状态变量字段「列表复位」自动复现，
/// 与手输删空路径一致），再回调 [onClear]（额外副作用，如清错误态）。
///
/// 两种用法（§3.3）：
/// - 用法一：传 [controller]（B 类表单 / 已有 controller 的 A 类）；
/// - 用法二：无 controller 的状态变量字段传 [initialValue]，组件内部
///   自持 controller 并负责 dispose（initialValue 仅首次生效）。
///
/// [clearable] 为 false 时完全退化为普通 TextField（不占 suffix 槽位）；
/// obscureText / multiline 全量覆盖（2026-09-10 用户拍板），无需特判。
class ClearableTextField extends StatefulWidget {
  const ClearableTextField({
    super.key,
    this.controller,
    this.initialValue,
    this.onChanged,
    this.onClear,
    this.onSubmitted,
    this.clearable = true,
    this.decoration,
    this.obscureText = false,
    this.maxLines = 1,
    this.minLines,
    this.keyboardType,
    this.textInputAction,
    this.autofocus = false,
    this.style,
    this.enabled = true,
    this.readOnly = false,
    this.focusNode,
    this.textAlign = TextAlign.start,
    this.enableInteractiveSelection,
    this.contextMenuBuilder,
    this.clearTooltip = '清除',
    this.tvKeyboard,
  });

  final TextEditingController? controller;
  final String? initialValue;
  final ValueChanged<String>? onChanged;

  /// 清除按钮点击的额外副作用（清错误态/重置结果区等）；onChanged('')
  /// 已自动触发，无需在此重复
  final VoidCallback? onClear;
  final ValueChanged<String>? onSubmitted;
  final bool clearable;
  final InputDecoration? decoration;
  final bool obscureText;
  final int? maxLines;
  final int? minLines;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final bool autofocus;
  final TextStyle? style;
  final bool enabled;

  /// TV 键盘语义下搜索输入行用：只读抑制系统 IME（requestKeyboard no-op），
  /// IME 回退通道由调用方临时解锁
  final bool readOnly;
  final FocusNode? focusNode;
  final TextAlign textAlign;

  /// 悬浮日志窗等「无 root Overlay 祖先」宿主内使用时禁掉长按选择
  /// （选择工具栏/放大镜走 root Overlay，宿主外无 root 会炸）
  final bool? enableInteractiveSelection;

  /// null = 使用标准默认菜单（系统菜单/自适应工具栏，同 fork TextField 默认）。
  /// 注意不可用「传 null」表达禁用——禁用长按选择走 [enableInteractiveSelection]:
  /// false（菜单根本不触发）；此前的 null 透传曾致全 App 输入框无粘贴菜单
  /// （EditableText 语义 null=不建菜单，2026-09-19 修复）。
  final EditableTextContextMenuBuilder? contextMenuBuilder;

  /// 与 fork TextField._defaultContextMenuBuilder 同款语义
  static Widget _defaultContextMenu(
    BuildContext context,
    EditableTextState editableTextState,
  ) {
    if (SystemContextMenu.isSupportedByField(editableTextState)) {
      return SystemContextMenu.editableText(editableTextState: editableTextState);
    }
    return AdaptiveTextSelectionToolbar.editableText(editableTextState: editableTextState);
  }

  /// 清除按钮的长按提示；null = 不包 Tooltip（悬浮日志窗宿主内 Tooltip
  /// 的 ticker/Overlay 链不稳，真机实锤，传 null 规避）
  final String? clearTooltip;

  /// TV 自绘键盘接管（docs/ui/TV-FOCUS-FIX-DESIGN.md §三.2b，TV 六问题
  /// #3 根修）：null = 自动——`isTvKeyboardSemantics` 时组件内部 readOnly
  /// + OK 三键弹 [showTvKeyboardSheet]，方向键永远可离开输入框（普通焦点
  /// 项）、OK 才进入输入。外部已自管键盘态的（search_page 传 false 避让，
  /// 勿双接管）；false = 完全现状（触摸/桌面零差异）
  final bool? tvKeyboard;

  @override
  State<ClearableTextField> createState() => _ClearableTextFieldState();
}

class _ClearableTextFieldState extends State<ClearableTextField> {
  TextEditingController? _own;

  /// IME 解锁标志：用户在键盘 sheet 显式选系统输入法后解锁（readOnly
  /// 解除、正常 IME 输入），保持到组件销毁。TV 盒子多数无可用 IME，此
  /// 通道是兜底；解锁后方向键交回光标移动（系统语义），BACK 收 IME 逃离
  bool _imeUnlocked = false;

  /// TV 键盘接管生效（gate 在 isTvKeyboardSemantics，红线 3）。
  ///
  /// Pref 读取带兜底 catch：VM 单测不初始化 Hive（GStorage.setting 是
  /// late，未赋值即读=LateError，clearable_text_field_test 实锤），此
  /// 环境语义即「非 TV」返回 false；运行期 Hive 已在 main() 开box，不进
  /// 此分支。
  bool get _tvTakeover {
    if (widget.tvKeyboard == false) return false;
    try {
      return isTvKeyboardSemantics && !_imeUnlocked;
    } catch (_) {
      return false;
    }
  }

  TextEditingController get _ctrl {
    if (widget.controller != null) return widget.controller!;
    return _own ??= TextEditingController(text: widget.initialValue);
  }

  bool _hasText = false;

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_onTextChanged);
    _hasText = _ctrl.text.isNotEmpty;
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onTextChanged);
    _own?.dispose();
    super.dispose();
  }

  // 值空↔非空翻转才重建，打字过程不整框重排
  void _onTextChanged() {
    final has = _ctrl.text.isNotEmpty;
    if (has != _hasText) setState(() => _hasText = has);
  }

  void _clear() {
    _ctrl.clear();
    widget.onChanged?.call('');
    widget.onClear?.call();
  }

  @override
  Widget build(BuildContext context) {
    final base = widget.decoration;
    InputDecoration? deco = base;
    if (widget.clearable) {
      final existing = base?.suffixIcon;
      Widget suffix;
      if (!_hasText) {
        // 无值：保留调用方自带 suffix（如「选择」按钮），否则 shrink 占位
        // 防显隐跳动（§3.4）
        suffix = existing ?? const SizedBox.shrink();
      } else {
        final clearBtn = IconButton(
          onPressed: _clear,
          icon: const Icon(Icons.cancel_rounded, size: 16),
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          tooltip: widget.clearTooltip,
          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          padding: EdgeInsets.zero,
        );
        // suffix 槽被占用时组合而非抢占（多字段表单的「选择」按钮，#12）
        suffix = existing == null
            ? clearBtn
            : Row(mainAxisSize: MainAxisSize.min, children: [clearBtn, existing]);
      }
      deco = (base ?? const InputDecoration()).copyWith(suffixIcon: suffix);
    }
    Widget field = TextField(
      controller: _ctrl,
      focusNode: widget.focusNode,
      decoration: deco,
      obscureText: widget.obscureText,
      maxLines: widget.maxLines,
      minLines: widget.minLines,
      keyboardType: widget.keyboardType,
      textInputAction: widget.textInputAction,
      autofocus: widget.autofocus,
      style: widget.style,
      enabled: widget.enabled,
      // TV 接管态强制只读抑制系统 IME（requestKeyboard no-op），OK 三键
      // 走下方 Shortcuts 弹自绘键盘 sheet
      readOnly: widget.readOnly || _tvTakeover,
      textAlign: widget.textAlign,
      enableInteractiveSelection: widget.enableInteractiveSelection,
      contextMenuBuilder:
          widget.contextMenuBuilder ?? ClearableTextField._defaultContextMenu,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
    );
    if (!_tvTakeover) return field;
    // TV 接管态：**上下键强制转焦点遍历**（源管理添加接口弹窗实锤：
    // 多行地址字段的光标上下移动会把焦点焊死在输入框内，到不了下一
    // 字段/按钮——TV 接管下 readOnly 光标移动本无意义）。左右键留给
    // 光标（有值时移动查看）。DirectionalFocusAction 从本 context 向上
    // 解析，走 SDK 几何焦点移动。
    // **包装自身不可焦**（canRequestFocus: false，同网格滚动键节点模式）：
    // 它只是事件拦截层——可焦的话会成为与 EditableText/suffix 图标钮
    // 并列的遍历候选，方向键落点飘移到包装节点上，OK 走不到 Shortcuts
    // 键盘入口、TextField 的聚焦描边也不亮（设置 AI 页输入框「遥控没法
    // 获取焦点」实锤 2026-10-08）
    return Focus(
      canRequestFocus: false,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        final up = TvKeys.isUp(event.logicalKey);
        final down = TvKeys.isDown(event.logicalKey);
        if (!up && !down) return KeyEventResult.ignored;
        Actions.invoke(
          node.context!,
          DirectionalFocusIntent(
            up ? TraversalDirection.up : TraversalDirection.down,
          ),
        );
        return KeyEventResult.handled;
      },
      // OK 三键（select/enter/gameButtonA，盒子差异三键同义）→ 自绘键盘
      // sheet；Shortcuts 在 TextField 外层（同 search_page 已验收范式），
      // readOnly 下 OK 默认无动作，此层即唯一入口
      child: Shortcuts(
        shortcuts: const <SingleActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent(),
        },
        child: Actions(
          actions: <Type, Action<Intent>>{
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                debugPrint(
                  '[DSDEBUG] ctf OK invoke takeover=$_tvTakeover '
                  'imeUnlocked=$_imeUnlocked',
                );
                showTvKeyboardSheet(
                  context,
                  controller: _ctrl,
                  maxChars: 500,
                  onIme: () {
                    if (!mounted) return;
                    setState(() => _imeUnlocked = true);
                    _focusOf(context).requestFocus();
                    SystemChannels.textInput.invokeMethod('TextInput.show');
                  },
                );
                return null;
              },
            ),
          },
          child: field,
        ),
      ),
    );
  }

  /// IME 解锁后回焦输入框：外部 node 优先，否则从树里找（autofocus 场景
  /// TextField 内部已持有节点，聚焦链上最近 EditableText 即本框）
  FocusNode _focusOf(BuildContext context) =>
      widget.focusNode ?? Focus.of(context);
}
