import 'package:ds_player/utils/wide_layout.dart';
import 'package:flutter/services.dart'
    show KeyDownEvent, KeyRepeatEvent, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

/// TV 语义滑块（docs/ui/TV-FOCUS-FIX-DESIGN.md §三.2a，TV 六问题 #4 根修）。
///
/// Flutter 的 Slider 把 arrowUp/Down/Left/Right **四键全部**消费为调值
/// （`_AdjustSliderIntent`，官方无配置项）——焦点一旦进入滑块四个方向全被
/// 吃，只能返回键逃离（DBBOX5C 实锤）。本组件给 Slider 挂自建 focusNode，
/// 在 [FocusNode.onKeyEvent]（焦点节点上的第一优先拦截点，先于内部
/// Shortcuts）拦截**上下键转焦点移动**，左右键放行保留官方调值——
/// Google TV 设置页同款「步进器」语义。
///
/// gate 在 [isTvKeyboardSemantics]（isTv 或 debugTvKb）：关闭时完全透传
/// 原生行为，触摸/桌面零差异。参数是全仓 10 处 Slider 调用点的并集透传。
class TvSlider extends StatefulWidget {
  const TvSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.onChangeStart,
    this.onChangeEnd,
    this.min = 0.0,
    this.max = 1.0,
    this.divisions,
    this.label,
    this.activeColor,
    this.inactiveColor,
    this.autofocus = false,
  });

  final double value;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChangeEnd;
  final double min;
  final double max;
  final int? divisions;
  final String? label;
  final Color? activeColor;
  final Color? inactiveColor;

  /// 初始自动取焦（透传官方 Slider；10 个现有调用点均不传，默认 false）
  final bool autofocus;

  @override
  State<TvSlider> createState() => _TvSliderState();
}

class _TvSliderState extends State<TvSlider> {
  late final FocusNode _node = FocusNode(onKeyEvent: _onKey);

  /// 上下键 → 焦点移动并消费；左右键放行官方调值；gate 关闭全放行
  /// （= 原生 Slider 行为，勿按形态拆结构——TV-FOCUS-FIX 红线 1）
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final dir = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => TraversalDirection.up,
      LogicalKeyboardKey.arrowDown => TraversalDirection.down,
      _ => null,
    };
    if (dir == null || !isTvKeyboardSemantics) return KeyEventResult.ignored;
    node.focusInDirection(dir);
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Slider(
      focusNode: _node,
      autofocus: widget.autofocus,
      value: widget.value.clamp(widget.min, widget.max),
      min: widget.min,
      max: widget.max,
      divisions: widget.divisions,
      label: widget.label,
      activeColor: widget.activeColor,
      inactiveColor: widget.inactiveColor,
      onChanged: widget.onChanged,
      onChangeStart: widget.onChangeStart,
      onChangeEnd: widget.onChangeEnd,
    );
  }
}
