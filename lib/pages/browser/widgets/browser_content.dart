/// 内容区三形态装配（起始页 / 网页 / 错误态）。
///
/// 只做布局，不判状态：页面把 builder 结果注入（兄弟 widget 不得互引）。
/// WebView 常驻在 IndexedStack 里——错误态用不透明覆盖层盖住它，避免
/// 仓库实锤的「错误态把 WebView 移出树 → 控制器历史失效」。
library;

import 'package:material_ui/material_ui.dart';

class BrowserContent extends StatelessWidget {
  const BrowserContent({
    super.key,
    required this.tabHosts,
    required this.activeIndex,
    required this.showStart,
    required this.startPage,
    required this.showError,
    required this.errorView,
    this.findBar,
  });

  final List<Widget> tabHosts;
  final int activeIndex;
  final bool showStart;
  final Widget startPage;
  final bool showError;
  final Widget errorView;

  /// 页内查找浮条（覆盖顶部，不挤压内容）
  final Widget? findBar;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        IndexedStack(
          index: tabHosts.isEmpty
              ? 0
              : activeIndex.clamp(0, tabHosts.length - 1),
          sizing: StackFit.expand,
          children: tabHosts,
        ),
        if (showStart) startPage,
        if (showError) errorView,
        if (findBar != null)
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: findBar!,
          ),
      ],
    );
  }
}
