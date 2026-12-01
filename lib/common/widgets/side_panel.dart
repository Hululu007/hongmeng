import 'package:material_ui/material_ui.dart';

/// 右侧滑入半宽面板路由（原三点设置/解码方式/解析器三面板的逐字重复上提，
/// docs/infra/CODE-REFACTOR-PLAN.md P1-6）：半透明遮罩可点退 + 250/200ms
/// easeOutCubic 右滑入 + 右侧 50% 宽 surface 卡。
/// [builder] 收到路由级 context（root navigator 之下，主题查找与原实现一致）。
///
/// [compact]=true 时面板高度随内容收缩并垂直居中（三条选项的解码方式/
/// 内核切换这类短面板）：默认的整屏高面板只有三行内容、下方一大片空白，
/// 观感很丑（2026-10-18 用户实截）
Future<void> showSidePanel(
  BuildContext context, {
  required Widget Function(BuildContext routeContext) builder,
  bool compact = false,
  double widthFactor = 0.5,
}) {
  return Navigator.of(context).push(
    PageRouteBuilder<void>(
      opaque: false,
      barrierColor: Colors.black54,
      barrierDismissible: true,
      transitionDuration: const Duration(milliseconds: 250),
      reverseTransitionDuration: const Duration(milliseconds: 200),
      transitionsBuilder: (_, animation, _, child) => SlideTransition(
        position: Tween(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).animate(CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        )),
        child: child,
      ),
      pageBuilder: (routeContext, _, _) => Material(
        type: MaterialType.transparency,
        child: SafeArea(
          child: FractionallySizedBox(
            widthFactor: widthFactor,
            // null → 高度随子内容（compact 短面板）；1.0 → 整屏高
            heightFactor: compact ? null : 1.0,
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(left: 10),
              child: Material(
                color: Theme.of(routeContext).colorScheme.surface,
                clipBehavior: Clip.hardEdge,
                elevation: 8,
                shadowColor: Colors.black54,
                borderRadius: const BorderRadius.all(Radius.circular(12)),
                child: builder(routeContext),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
