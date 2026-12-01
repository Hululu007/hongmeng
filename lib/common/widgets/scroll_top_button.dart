import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/utils/motion.dart';
import 'package:material_ui/material_ui.dart';

/// 滚动回顶悬浮钮：pixels > 2×viewport 淡入；点击 animateTo(0)。
class ScrollTopButton extends StatefulWidget {
  const ScrollTopButton({super.key, required this.controller});

  final ScrollController controller;

  @override
  State<ScrollTopButton> createState() => _ScrollTopButtonState();
}

class _ScrollTopButtonState extends State<ScrollTopButton> {
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onScroll);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onScroll);
    super.dispose();
  }

  void _onScroll() {
    final pos = widget.controller.position;
    if (!pos.hasContentDimensions || !pos.hasViewportDimension) return;
    final show = pos.pixels > pos.viewportDimension * 2;
    if (show != _visible) {
      setState(() => _visible = show);
    }
  }

  void _backToTop() {
    final pos = widget.controller.position;
    if (pos.maxScrollExtent <= 0) return;
    widget.controller.animateTo(
      0,
      duration: Duration(
        milliseconds: (200 + pos.pixels / pos.maxScrollExtent * 400)
            .round()
            .clamp(200, 600),
      ),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ExcludeFocus(
      // 隐藏时必须排除焦点：IgnorePointer 只挡触摸，FAB 的 FocusNode 仍参与
      // TV 遍历——切源/页面重建焦点丢失后会被隐身回顶钮吸走（命中后零视觉，
      // 后续方向键从右下角几何乱窜到筛选栏等区域，首页焦点混乱的根源之一，
      // 2026-10-07 真机实锤）；正在显示时恢复可焦（TV 上滚到底后找它回顶）
      excluding: !_visible,
      child: AnimatedSlide(
        duration: Motion.norm,
        curve: Motion.easeOutCubic,
        offset: _visible ? Offset.zero : const Offset(0, 0.4),
        child: AnimatedOpacity(
          duration: Motion.norm,
          opacity: _visible ? 1 : 0,
          child: IgnorePointer(
            ignoring: !_visible,
            // heroTag 置空：多 tab（IndexedStack）各有回顶钮，默认 FAB tag
            // 相同 → Hero 冲突每次页面切换刷 FLUTTER-FATAL
            child: FloatingActionButton.small(
              heroTag: null,
              elevation: 2,
              backgroundColor: AppColors.bgSurface,
              foregroundColor: Theme.of(context).colorScheme.primary,
              onPressed: _backToTop,
              child: const Icon(Icons.arrow_upward),
            ),
          ),
        ),
      ),
    );
  }
}
