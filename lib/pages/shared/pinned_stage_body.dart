import 'package:material_ui/material_ui.dart';

/// 详情页固定舞台布局（用户 2026-12-05 23:16 令：详情页上下
/// 滑动播放器要固定）。
///
/// 形态：舞台（播放区／海报头）钉在页面顶部、**不在任何滚动
/// 容器里**，下方内容（简介／选集／线路／相关推荐）走独立的
/// ListView 滚动。播放器只在舞台槽里挂载一次：滚动全程不换
/// 父、不重建、不丢进度；全屏进出走内核视图自带路由展开同一
/// 内核、退屏回本槽续播。
///
/// 站点详情页 DetailPage 的 Column[播放区, Expanded(详情体)]
/// 是本形态的原型（其详情体内部再分固定头与选集滚动区）；短剧
/// 详情页与演员库作品页经本组件收敛到同一结构。stage 为 null
/// 时只剩内容滚动区（短剧未起播态无舞台）。
class PinnedStageBody extends StatelessWidget {
  const PinnedStageBody({
    super.key,
    required this.stage,
    required this.children,
    this.controller,
    this.padding = EdgeInsets.zero,
  });

  /// 固定舞台；null = 本页当前无舞台。
  final Widget? stage;

  /// 舞台下方独立滚动的内容。
  final List<Widget> children;

  /// 内容滚动控制器（页面持有：起播滚回顶、返回保留偏移）。
  final ScrollController? controller;

  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final stage = this.stage;
    return Column(
      children: [
        if (stage != null) stage,
        Expanded(
          child: ListView(
            controller: controller,
            padding: padding,
            children: children,
          ),
        ),
      ],
    );
  }
}
