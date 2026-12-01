import 'package:flutter/foundation.dart' show ValueNotifier;

/// 筛选区显示方式（docs/ui/VOD-FILTER-MODE2-DESIGN.md）：
/// 方案 1 弹层（默认，现状）↔ 方案 2 常驻筛选行（每个筛选条件各占一行）。
/// 设置-外观切换；仅非左栏形态（竖屏/窄窗）生效——桌面宽屏、TV、
/// 横屏模式恒为左侧常驻栏，不受本枚举影响。
enum FilterDisplay {
  /// 弹层：顶栏「筛选」按钮 / 分类 chip 漏斗 → 全组底部面板。
  sheet,

  /// 常驻筛选行：分类下方每组一行，溢出组行尾 ⌄ 展开该组单组面板。
  inline,
}

/// 全局响应式镜像（机制同 ThemeUtils.revision 的 ValueNotifier）：
/// 启动时由 main 从 Pref 初始化，设置页切换时双写（Pref + 本 notifier）。
/// **页面显隐必须订阅本 notifier 而不是直读 Pref**——普通偏好值在壳内
/// 常驻缓存页（IndexedStack/LazyIndexedStack 的后台 tab）上不触发重建，
/// 2026-10-16 真机实锤：切回「弹层」后点播页筛选行残留（切 tab 才消失）。
final ValueNotifier<FilterDisplay> filterDisplayNotifier =
    ValueNotifier(FilterDisplay.sheet);

/// 常驻筛选行「整块折叠」状态（true=收起为细条：筛选 + 已选摘要 + 展开钮）。
/// 同 filterDisplayNotifier 机制：main 从 Pref 初始化，UI 切换经
/// `Pref.filterCollapsed` setter 双写（组件层只写 Pref，不直碰落盘）。
final ValueNotifier<bool> filterCollapsedNotifier = ValueNotifier(false);


