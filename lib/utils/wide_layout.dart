import 'package:ds_player/models/common/ui_form.dart';
import 'package:ds_player/utils/breakpoints.dart';
import 'package:ds_player/utils/platform_utils.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter/widgets.dart' show BuildContext, MediaQuery;

/// 宽屏布局分叉唯一判定（docs/ui/TV-FOCUS-NAV-DESIGN.md §3.2）：
/// `width > Bp.tablet || 界面模式为横屏`。
///
/// 实锤：主流手机横屏 logical 宽 780–880dp 普遍达不到 Bp.tablet(900)，
/// 只锁方向不切布局的话，手机切横屏模式看到的是「竖屏 UI 横过来摆」；
/// TV 宽度恒 >900 天然命中宽屏分支，无需特判。竖屏模式不反向收紧
/// （平板竖屏 ~800dp 仍走窄屏档，与现状一致）。
///
/// 各页「布局形态分叉」（壳 Rail/筛选侧栏/双栏变体）一律引用本函数，
/// 勿再散写宽度比较；网格列数等随宽度的自适应断点不归它管。
bool isWideLayoutOf(BuildContext context) {
  return MediaQuery.sizeOf(context).width > Bp.tablet ||
      isLandscapeUiForm;
}

/// 界面模式解析唯一入口（收敛「auto 按设备展开」语义）：桌面恒横屏
/// （2026-10-08 用户拍板：PC 端体验完全对齐 TV 版，跟随窗口尺寸，不再
/// 走移动端竖屏逻辑，界面模式选项对桌面隐藏）；auto → TV **或物理横屏
/// 面板**（tv34/横屏平板，2026-09-25）→ 横屏模式；普通手机面板 → 竖屏。
/// 各处 `Pref.uiForm.resolve(isTv: ...)` 勿再散写（横面板信号漏一处就
/// 分叉出「竖屏锁旋转 90°」怪态）
UiForm resolveUiForm() {
  if (PlatformUtils.isDesktop) return UiForm.landscape;
  return Pref.uiForm.resolve(
      isTv: PlatformUtils.isTv || PlatformUtils.isLandscapePanel);
}

/// 界面模式是否解析为横屏（TV 形态/横屏面板/用户选横屏）。
///
/// 各页自身的宽屏变体分叉条件应写成 `width > Bp.tablet || isLandscapeUiForm`：
/// 壳 Rail 占宽后内容区实际宽度会掉档（手机横屏全宽 960dp 时内容区仅
/// ~800dp < Bp.tablet）——若只比宽度，内容页会回落窄屏变体，整体呈现
/// 「竖屏 UI 旋转 90°」的混合观感（2026-09-24 用户实锤指正）。
bool get isLandscapeUiForm => resolveUiForm() == UiForm.landscape;

/// TV 键盘语义（docs/ui/TV-KEYBOARD-PUSH-DESIGN.md §5.2）：横屏形态下
/// 输入框 OK 覆盖为「跳自绘键盘首键」、不弹系统 IME。真 TV（isTv）恒
/// 生效；tv34 等手机镜像（isTv 恒 false）用 Pref.debugTvKb 调试开关
/// 强制开启验收键盘链路；手机横屏模式（有触摸）不开——tap 弹系统 IME
/// 与自绘键盘双通道并存。
bool get isTvKeyboardSemantics => PlatformUtils.isTv || Pref.debugTvKb;
