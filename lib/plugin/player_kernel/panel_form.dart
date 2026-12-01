import 'dart:ui' show Size;

/// 播放器弹层形态判据（首页/点播/详情多处共用，2026-10-18 收敛）：
/// **横屏全屏才用右侧滑入面板，其余一律底部弹层**。
///
/// 只看「是否全屏 + 屏幕是否横置」两个维度，**绝不能看视频方向**
/// （`kernel.isVertical` 是视频比例语义）：刷剧模式下横屏剧也在竖屏页面
/// 里 letterbox 播放（isVertical=false），若拿它当屏幕方向判据就会在竖屏
/// 手机上弹出右侧半宽栏——挤成一条窄带、chips 截断、条目文字竖排
/// （2026-10-18 用户实截实锤，三点面板与内核面板两处同时中招）。
///
/// [binge] 非空且为 true 时强制底部弹层：刷剧是竖屏形态，侧栏永远不成立。
bool playerPanelUsesSideSheet({
  required bool fullScreen,
  required Size viewport,
  bool binge = false,
}) {
  if (binge) return false;
  if (!fullScreen) return false;
  return viewport.width > viewport.height;
}
