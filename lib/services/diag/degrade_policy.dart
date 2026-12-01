import 'package:ds_player/plugin/player_kernel/kernel_id.dart';

/// 降级动作（HARMONY-DIAG-DESIGN §5.1 状态机）
enum DegradeAction {
  /// 无需降级（不该出现，防御占位）
  none,

  /// D1：mpv 硬解→软解重建
  softRebuild,

  /// D2：Exo→MPV 单向静默切换
  switchMpv,

  /// D3：mpv 软解仍无首帧——不自动反向切（§5.2-1），提示用户手动切 Exo
  hintExo,

  /// 降级预算耗尽 / MPV 不可得：落 ErrorRetry（现状 UI）+ 诊断提示
  giveUp,
}

/// 降级决策纯函数（宿主 _handlePlayStall 消费；无首帧判定在调用方先行——
/// 已出画不进本函数）。连续降级 ≥2 即放弃（§5.2-1 防降级风暴）；
/// 仅允许「同内核软硬解切换」与「Exo→MPV 单向」，无跨内核反向。
/// [autoSwitchAllowed] = Pref.autoSwitchKernel：关闭后禁止 Exo→MPV 跨内核
/// 切换（用户要求播放失败直接落错误态，暴露 Exo 问题本身）；mpv 同内核
/// 软解重建（D1）不受影响——那是重建不是切换。
DegradeAction degradeDecide({
  required KernelId kernelId,
  required bool hwRenderOn,
  required bool mpvAvailable,
  required int degradeCount,
  required bool autoSwitchAllowed,
}) {
  if (degradeCount >= 2) return DegradeAction.giveUp;
  if (kernelId == KernelId.mpv) {
    return hwRenderOn ? DegradeAction.softRebuild : DegradeAction.hintExo;
  }
  if (!autoSwitchAllowed) return DegradeAction.giveUp;
  return mpvAvailable ? DegradeAction.switchMpv : DegradeAction.giveUp;
}
