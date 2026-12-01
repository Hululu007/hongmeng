import 'package:flutter/foundation.dart' show VoidCallback;

/// 播放器面板入口回调组（kernel_view 的 `sheets` 参数）：
/// 三点总面板 / 弹幕列表 / 弹幕快捷设置 / DLNA 投屏，null 不显示对应按钮。
///
/// 属内核契约类型（宿主构造、内核消费），住在 player_kernel 层；
/// 宿主侧装配见 pages/detail/widgets/player_settings_sheet.dart 的
/// buildPlayerSheetCallbacks（经 export 透出本类型）。
class PlayerSheetCallbacks {
  final VoidCallback showSettings;
  final VoidCallback showDanmakuList;
  final VoidCallback showDanmakuSettings;

  /// DLNA 投屏面板（docs/player/DLNA-CAST-DESIGN.md §3）：可空——null 不显示
  /// 顶栏投屏钮（电视等未接场景零改动）；按钮显隐另受
  /// `isMobile && !isTv` 判定（TV 是被投目标，两层口径叠加）
  final VoidCallback? showCast;

  /// 字幕轨道面板（横屏全屏顶栏字幕钮入口）：可空——null 不显示按钮
  ///（电视等未接场景零改动）；按钮显隐另受「有字幕轨」判定
  ///（externalSub 的 active/entries/embedded 任一非空，KernelTopBar 内 Obx）
  final VoidCallback? showSubtitle;

  const PlayerSheetCallbacks({
    required this.showSettings,
    required this.showDanmakuList,
    required this.showDanmakuSettings,
    this.showCast,
    this.showSubtitle,
  });
}
