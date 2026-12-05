/// 选库焦点通道（用户 2026-12-05 13:27 令「选择数据库不能
/// 跳转页面，要在当前页面显示」的跨页接线）：在数据库管理
/// 页点某个挂载库条目时，不再 push 独立浏览页，而是把「想
/// 看这个库」的一次性意图登记在这里，管理页随即返回；演员
/// 库主页回到前台时经刷新代次通道让本地库面重载，本地库
/// 面在重载时消费这条意图——切到「挂载库」子面并选中该
/// 库，内容就在当前页面换显，路由栈不新增层级。
///
/// 一次性语义：意图只被消费一次（[takePendingMountPath]），
/// 消费后后续重载走本地库面既有的「选中按路径保留、失效
/// 回落第一条」口径，不会反复跳。本通道只传路径字符串，
/// 不持有任何库句柄/数据，登记账仍是 MountedLibraryStore
/// 一本账。
class ActressDbFocus {
  ActressDbFocus._();

  static String? _pendingMountPath;

  /// 登记一条「回演员库本页看这个挂载库」的意图（管理页点
  /// 条目时调用，随后管理页自行返回）。
  static void requestMount(String path) {
    _pendingMountPath = path;
  }

  /// 只看有没有待消费意图（不消费）：主页从管理页/设置页
  /// 回来时先 peek，有意图才切本地库面＋递增刷新代次，意图
  /// 本身留给本地库面的重载去 take。
  static String? peekPendingMountPath() => _pendingMountPath;

  /// 取走待消费意图（取后即清）：本地库面每次（重）载时调
  /// 用，拿到就按 [actressMountSelectionFor] 的焦点口径选中。
  static String? takePendingMountPath() {
    final path = _pendingMountPath;
    _pendingMountPath = null;
    return path;
  }
}

/// 本地库面挂载库的选中决策（纯函数，契约/sim 直测）：
/// ①焦点路径还在登记账里 → 选中它（focusHit=true，调用方
/// 据此切到「挂载库」子面）；②否则上次选中还在 → 保它；
/// ③再否则第一条；空账 → selectedPath=null。
/// 两库来回切不串账的根子在这里：选中只认路径，内容区按
/// 选中路径做 key 换面（ActressMountedBrowseView 的
/// ValueKey(selected.path)），账里每条各开各的读取器。
({String? selectedPath, bool focusHit}) actressMountSelectionFor(
  List<String> mountPaths, {
  String? previousPath,
  String? focusPath,
}) {
  if (mountPaths.isEmpty) {
    return (selectedPath: null, focusHit: false);
  }
  if (focusPath != null && mountPaths.contains(focusPath)) {
    return (selectedPath: focusPath, focusHit: true);
  }
  if (previousPath != null && mountPaths.contains(previousPath)) {
    return (selectedPath: previousPath, focusHit: false);
  }
  return (selectedPath: mountPaths.first, focusHit: false);
}
