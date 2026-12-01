import 'package:material_ui/material_ui.dart';

import 'package:ds_player/utils/app_colors.dart';

/// 亮色 shimmer 骨架网格（替代首屏 CircularProgressIndicator）。
/// 卡片形骨架：封面块 4:3 圆角 14 + 两行文字条。
class SkeletonGrid extends StatefulWidget {
  const SkeletonGrid({
    super.key,
    required this.columns,
    this.childAspectRatio = 0.75 / 1.25,
    this.itemCount = 12,
    this.padding = const EdgeInsets.all(6),
  });

  final int columns;
  final double childAspectRatio;
  final int itemCount;
  final EdgeInsetsGeometry padding;

  @override
  State<SkeletonGrid> createState() => _SkeletonGridState();
}

class _SkeletonGridState extends State<SkeletonGrid>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      padding: widget.padding,
      // 在 SliverToBoxAdapter/Column 等无界高度环境中渲染必须 shrinkWrap，
      // 否则布局抛 unbounded height 异常导致整帧白屏
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: widget.itemCount,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: widget.columns,
        mainAxisSpacing: 4,
        crossAxisSpacing: 6,
        childAspectRatio: widget.childAspectRatio,
      ),
      itemBuilder: (context, i) => AnimatedBuilder(
        animation: _controller,
        builder: (context, _) => _shimmer(
          context,
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 4, child: Container(color: AppColors.bgSurface)),
                const SizedBox(height: 8),
                Container(
                  height: 12,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: AppColors.bgSurface,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                const SizedBox(height: 6),
                FractionallySizedBox(
                  widthFactor: 0.6,
                  child: Container(
                    height: 10,
                    decoration: BoxDecoration(
                      color: AppColors.bgSurface,
                      borderRadius: BorderRadius.circular(5),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 渐变平移 shimmer：0.03 白 ↔ bgHover，亮色底可见
  Widget _shimmer(BuildContext context, Widget child) {
    final t = Curves.easeInOut.transform(_controller.value);
    return DecoratedBox(
      decoration: BoxDecoration(color: AppColors.bgHover),
      child: ShaderMask(
        blendMode: BlendMode.srcATop,
        // 夜场高光减半：白 shimmer 在暗底刺眼（docs/ui/UI-REDESIGN-PHASE3.md §六.3）
        shaderCallback: (bounds) => LinearGradient(
          begin: Alignment(-1 + 2 * t, 0),
          end: Alignment(0 + 2 * t, 0),
          colors: AppColors.isDark
              ? const [
                  Color(0x08FFFFFF),
                  Color(0x33FFFFFF),
                  Color(0x08FFFFFF),
                ]
              : const [
                  Color(0x08FFFFFF),
                  Color(0x66FFFFFF),
                  Color(0x08FFFFFF),
                ],
        ).createShader(bounds),
        child: child,
      ),
    );
  }
}
