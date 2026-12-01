import 'dart:async' show Timer;

import 'package:material_ui/material_ui.dart';

/// 延迟显隐包装（刷剧模式换集防闪）：[delay] 为 null 时**完全透传**
/// （立即按 [visible] 显隐，标准全屏路径逐帧不变）；非 null 时可见态需
/// 连续保持 [delay] 才渲染 child，短暂闪现（换集时 setDataSource 置
/// isBuffering=true 到首帧之间的几百毫秒）整段不出现。
///
/// 用途：刷剧模式上下滑切集时，内核缓冲圈会在黑帧期间闪一下；红果式
/// 连续观看要求「切集无感」，故仅在刷剧（customChrome 非空）启用延迟，
/// 真实卡顿（持续 > delay）仍照常出圈。
class DelayedShow extends StatefulWidget {
  const DelayedShow({
    super.key,
    required this.visible,
    required this.child,
    this.delay,
  });

  final bool visible;
  final Widget child;

  /// 触发显示的连续保持时长；null = 立即显隐（零行为变化）
  final Duration? delay;

  @override
  State<DelayedShow> createState() => _DelayedShowState();
}

class _DelayedShowState extends State<DelayedShow> {
  Timer? _timer;
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant DelayedShow oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    final delay = widget.delay;
    if (delay == null) {
      // 透传模式：无定时器、无中间态
      _timer?.cancel();
      _timer = null;
      _shown = widget.visible;
      return;
    }
    if (!widget.visible) {
      _timer?.cancel();
      _timer = null;
      _shown = false;
      return;
    }
    if (_shown || _timer != null) return;
    _timer = Timer(delay, () {
      _timer = null;
      if (mounted) setState(() => _shown = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _shown ? widget.child : const SizedBox.shrink();
}
