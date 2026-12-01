import 'package:ds_player/utils/app_background.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show Theme, AnimationStatus, AnimatedBuilder, ColoredBox, Offstage, Stack,
        StackFit, Positioned;

/// 转场期不透明垫层（页面跳转「上个页面残影」根治）。
///
/// 背景功能启用时全局 `scaffoldBackgroundColor` 透明（theme_utils），页面
/// 本体透出 builder 层的全局背景层；但转场动画期间下层旧路由仍在渲染，
/// 透明页面直接把旧页面透出来——进入设置/收藏/历史等页面时整段动画都在
/// 「我的」内容与新页内容的叠加混合中度过（2026-10-04 真机录屏取证）。
/// 转场一结束上层路由 opaque、下层停止渲染，残影「隔一会才消失」。
///
/// 做法：转场（push/pop 动画进行中）在本页面内容下方垫一块与全局背景
/// 同源的底色（`AppBackground.layerOf` 复刻，含蒙层，RepaintBoundary 隔离
/// 模糊只算一次），页面自带背景副本滑入；动画完成即 Offstage——露出
/// builder 层真正的全局背景，两块像素级一致，零视觉跳变。背景未启用时
/// 页面本就不透明，直接透传零成本。
///
/// Offstage 恒占位（而非 if 插拔）保证 child 在 Stack 里的 slot 恒定，
/// 动画首尾切换不引发页面子树重挂载（状态丢失）。
class RouteBackdrop extends StatelessWidget {
  const RouteBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final anim = ModalRoute.of(context)?.animation;
    // 无转场路由或背景未启用：页面（等效）不透明，无需垫层
    if (anim == null || !AppBackground.enabled) return child;
    final brightness = Theme.of(context).colorScheme.brightness;
    // 背景副本自带不透明 surface 底：layerOf 产物是半透明组合（背景图
    // ×bgOpacity + 渐变蒙层），直接垫入转场会透出下层路由——pop 后段页面
    // 实体内容可能被渲染层裁剪（2026-10-08 小米真机录屏帧证：详情页返回
    // 列表时残余区只剩背景副本、列表内容透出）。垫底后副本=页面同源
    // 「底色+背景」，与 builder 层真背景（app_background.globalWrapper）
    // 完全同构，转场首尾像素级一致
    final backdrop = ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: AppBackground.layerOf(brightness),
    );
    return AnimatedBuilder(
      animation: anim,
      builder: (context, _) {
        final s = anim.status;
        final inTransition =
            s == AnimationStatus.forward || s == AnimationStatus.reverse;
        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              // 语义 key：与 Navigator 内部的 Offstage 区分（自动化/单测定位）
              child: Offstage(
                key: const ValueKey('RouteBackdrop.offstage'),
                offstage: !inTransition,
                child: backdrop,
              ),
            ),
            child,
          ],
        );
      },
      child: child,
    );
  }
}
