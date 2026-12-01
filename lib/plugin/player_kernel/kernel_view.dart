import 'package:ds_player/plugin/mpv_kernel/mpv_kernel.dart' show MpvKernel;
import 'package:ds_player/plugin/mpv_kernel/mpv_video_view.dart'
    show MpvVideoView;
import 'package:flutter/widgets.dart' show Widget;
import 'package:ds_player/plugin/player_kernel/exo_kernel.dart';
import 'package:ds_player/plugin/player_kernel/ijk_kernel.dart';
import 'package:ds_player/plugin/player_kernel/ijk_video_view.dart';
import 'package:ds_player/plugin/player_kernel/kernel_id.dart';
import 'package:ds_player/plugin/player_kernel/kernel_view_config.dart';
import 'package:ds_player/plugin/player_kernel/exo_video_view.dart';
import 'package:ds_player/plugin/player_kernel/player_kernel.dart';

/// 内核实例 → [KernelId]（展示/切换面板用）：与 [buildKernelView] 同一
/// 分叉点，宿主页面不再各自 `is/as` 具体内核类型（2026-10-18 三点面板
/// 补「播放内核」条目时收敛）。未知实现按平台缺省回落，不抛——面板文案
/// 容错优先
KernelId kernelIdOf(PlayerKernel kernel) {
  if (kernel is IjkKernel) return KernelId.ijk;
  if (kernel is MpvKernel) return KernelId.mpv;
  return KernelId.exo;
}

/// 内核播放视图的唯一分叉点：detail/live 等宿主页不再各自 is/as 具体内核，
/// 新增内核只需扩展本函数与 [KernelFactory]。
///
/// 控制栏已统一进共享 KernelControlLayer（docs/player/CONTROL-BAR-UNIFY-DESIGN.md
/// P2）；全部视图参数经 [KernelViewConfig] 单一参数面透传两内核视图，
/// 宿主层不感知内核差异。
Widget buildKernelView(PlayerKernel kernel, KernelViewConfig config) {
  // 宿主语义返回注入改显式生命周期方法（AUDIT §D5/M7）：不再 build 期
  // 直写字段；registerEntries=false（PiP 实例）不得抢占
  if (config.registerEntries) {
    kernel.attachCallbacks(onHostBack: config.onHostBackRequest);
  }
  final label = config.kernelLabel ??
      (kernel is ExoKernel
          ? 'Exo'
          : kernel is IjkKernel
              ? 'IJK'
              : 'MPV');
  if (kernel is ExoKernel) {
    return ExoVideoView(
      kernel: kernel,
      config: config,
      kernelLabel: label,
    );
  }
  if (kernel is IjkKernel) {
    return IjkVideoView(
      kernel: kernel,
      config: config,
      kernelLabel: label,
    );
  }
  if (kernel is MpvKernel) {
    return MpvVideoView(
      kernel: kernel,
      config: config,
      kernelLabel: label,
    );
  }
  // 分叉点只认 ExoKernel/IjkKernel/MpvKernel 三实现，此分支理论不可达
  // ——fail fast 而非静默渲染错误视图
  throw StateError('buildKernelView: 未知内核类型 ${kernel.runtimeType}');
}
