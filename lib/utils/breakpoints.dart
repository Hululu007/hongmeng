/// DsPlayer 全局断点常量表（唯一来源，docs/ui/UI-POLISH-IMPLEMENTATION-PROMPT.md §五 批次 0）。
///
/// 语义按「宽屏渐进增强」分层，判定一律写 `width >= Bp.xxx`（与各页原散点
/// 的比较符保持一致，替换时行为零变化）：
/// - `< Bp.phone`：手机竖屏，单列/2 列网格；
/// - `>= Bp.phone`：手机横屏 / 小平板，网格可 3 列；
/// - `>= Bp.tablet`：平板 / 窄桌面窗口，电视/搜索/设置等页走桌面双栏变体；
/// - `>= Bp.desktop`：桌面宽屏，壳走 NavigationRail + 筛选侧栏（home/vod）。
abstract final class Bp {
  /// 手机横屏 / 小平板起点。
  static const double phone = 600;

  /// 平板 / 窄桌面窗口起点（双栏变体）。
  static const double tablet = 900;

  /// 桌面宽屏起点（Rail + 侧栏）。
  static const double desktop = 1100;
}
