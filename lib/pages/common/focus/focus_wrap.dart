import 'package:flutter/widgets.dart'
    show FocusManager, FocusScopeNode;

/// 判断当前主焦点是否位于 [scope] 域内（沿祖先链查）。
/// 返回键分层（内容区→回侧栏 / 侧栏→退出）与域键拦截共用
bool isFocusWithinScope(FocusScopeNode scope) {
  final focus = FocusManager.instance.primaryFocus;
  return focus != null && focus.ancestors.contains(scope);
}

/// 域内线性焦点前进/后退，端点回绕（Rail 上下循环、播放器控制栏左右
/// 循环共用语义）。线性序 = [scope] 的 traversalDescendants（树序 = 视觉
/// 读序）；当前焦点不在域内时兜底落到首/末项。
void moveFocusWrapInScope(FocusScopeNode scope, {required bool forward}) {
  final current = FocusManager.instance.primaryFocus;
  final nodes = scope.traversalDescendants
      .where((n) => n.canRequestFocus && !n.skipTraversal)
      .toList();
  if (nodes.isEmpty) return;
  final i = current == null ? -1 : nodes.indexOf(current);
  if (i < 0) {
    (forward ? nodes.first : nodes.last).requestFocus();
    return;
  }
  // Dart % 恒非负：首项再上 = 末项，末项再下 = 首项
  nodes[(i + (forward ? 1 : -1)) % nodes.length].requestFocus();
}
