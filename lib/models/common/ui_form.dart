/// 界面模式（docs/ui/TV-FOCUS-NAV-DESIGN.md §三）：用户可调，决定布局
/// 形态（宽屏 Rail ↔ 窄屏底栏）与屏幕方向锁。与设备形态 FormFactor
/// （platform_utils.dart，系统判定输入方式）正交——手机切横屏模式 =
/// 横向布局 + 锁横屏，但触摸输入不变、不等于 isTv。
/// 桌面恒横屏（resolveUiForm 短路，见 wide_layout.dart），不适用本枚举。
enum UiForm {
  /// 跟随设备（默认）：TV → 横屏模式；手机/平板 → 竖屏模式；桌面恒横屏。
  auto,

  /// 竖屏模式（手机默认形态）。
  portrait,

  /// 横屏模式（TV 形态 + 手机调试预览 TV 同构 UI）。
  landscape;

  /// 解析为实际生效的模式。auto 按设备判定展开；显式选择直通。
  /// 桌面在 resolveUiForm 层短路恒横屏，不走本方法。
  UiForm resolve({required bool isTv}) =>
      this == auto ? (isTv ? landscape : portrait) : this;
}
