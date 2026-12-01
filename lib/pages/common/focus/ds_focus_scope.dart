import 'package:flutter/widgets.dart'
    show
        Actions,
        Action,
        BuildContext,
        DirectionalFocusAction,
        DirectionalFocusIntent,
        FocusManager,
        FocusScope,
        FocusScopeNode,
        Intent,
        StatelessWidget,
        TraversalDirection,
        ValueChanged,
        Widget;

/// 分区焦点域（docs/ui/TV-FOCUS-NAV-DESIGN.md §五）：壳左栏/内容区/
/// 弹层各包一域，方向键默认只在域内移动（配合各自 FocusTraversalGroup）。
///
/// - [autofocus]：域挂载时把初始焦点交给域内首个 autofocus 控件
///   （「进入任何 tab 后焦点落在第一个可交互项」的落位机制）。
/// - [onBoundary]：焦点已在域边界、该方向域内无可聚焦项时回调方向，
///   供上层把焦点交给相邻分区（如内容区最左再按左 → 侧栏）。
///
/// 无视觉、不接管触摸；触摸设备挂载同样无害（无方向键事件源）。
class DsFocusScope extends StatelessWidget {
  const DsFocusScope({
    super.key,
    required this.child,
    this.node,
    this.autofocus = false,
    this.onBoundary,
  });

  final Widget child;

  /// 外部持有的 scope 节点（壳页左栏/内容区需要程序化 requestFocus 时传入；
  /// 传 node 时生命周期归调用方 dispose）。null = 内部自建
  final FocusScopeNode? node;
  final bool autofocus;

  /// 焦点移出域边界时回调（方向 = 尝试离开的方向）
  final ValueChanged<TraversalDirection>? onBoundary;

  @override
  Widget build(BuildContext context) {
    Widget scope = FocusScope(
      node: node,
      autofocus: autofocus,
      child: child,
    );
    if (onBoundary != null) {
      scope = Actions(
        actions: <Type, Action<Intent>>{
          DirectionalFocusIntent: _BoundaryDirectionalAction(onBoundary!),
        },
        child: scope,
      );
    }
    return scope;
  }
}

/// 方向移动后焦点未变 = 已在域边界（SDK 几何查找失败），交上层分区接管
class _BoundaryDirectionalAction extends DirectionalFocusAction {
  _BoundaryDirectionalAction(this.onBoundary);

  final ValueChanged<TraversalDirection> onBoundary;

  @override
  void invoke(DirectionalFocusIntent intent) {
    final before = FocusManager.instance.primaryFocus;
    super.invoke(intent);
    if (identical(before, FocusManager.instance.primaryFocus)) {
      onBoundary(intent.direction);
    }
  }
}
