import 'dart:async' show StreamSubscription;

import 'package:ds_player/pages/common/focus/ds_focusable.dart';
import 'package:ds_player/plugin/player_kernel/models/play_status.dart';
import 'package:ds_player/plugin/player_kernel/player_kernel.dart';
import 'package:material_ui/material_ui.dart';

/// 播放/暂停按钮（De-GPL B3，2026-10-19 自研重写并上提至共享控制层目录；
/// 早期实现已退场）：监听内核 [PlayerKernel.playerStatus] 驱动
/// play↔pause 图标动画；TV 显式给 focusNode 时接入焦点系统（OK 播放/暂停）。
class PlayOrPauseButton extends StatefulWidget {
  const PlayOrPauseButton({
    super.key,
    required this.kernel,
    this.focusNode,
  });

  final PlayerKernel kernel;

  /// TV 遥控焦点节点（控制栏弹出时宿主显式落焦用）；null 不接焦点系统
  final FocusNode? focusNode;

  @override
  State<PlayOrPauseButton> createState() => _PlayOrPauseButtonState();
}

class _PlayOrPauseButtonState extends State<PlayOrPauseButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;
  StreamSubscription<PlayerStatus>? _statusSub;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
      vsync: this,
      value: widget.kernel.playerStatus.value == PlayerStatus.playing ? 1 : 0,
      duration: const Duration(milliseconds: 200),
    );
    // playerStatus 是内核单例上的 Rx（生命周期长于本 widget）：dispose 必须
    // cancel 订阅——残留订阅会对已 dispose 的 controller 调 forward/reverse
    // 抛断言并打断 GetStream 同步分发，表现为「播放按钮图标永不切换」
    _statusSub = widget.kernel.playerStatus.listen((status) {
      status == PlayerStatus.playing ? _anim.forward() : _anim.reverse();
    });
  }

  @override
  void dispose() {
    _statusSub?.cancel();
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final button = SizedBox(
      width: 42,
      height: 36,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.kernel.onDoubleTapCenter,
        child: Center(
          child: AnimatedIcon(
            semanticLabel: _anim.value == 1 ? '暂停' : '播放',
            progress: _anim,
            icon: AnimatedIcons.play_pause,
            color: Colors.white,
            size: 18,
          ),
        ),
      ),
    );
    // TV 遥控：显式 focusNode 时接入焦点系统；触摸路径不变
    if (widget.focusNode == null) return button;
    return DsFocusable(
      focusNode: widget.focusNode,
      borderRadius: 8,
      showBadge: false,
      onActivate: widget.kernel.onDoubleTapCenter,
      child: button,
    );
  }
}
