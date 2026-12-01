/// 首页浏览器：上限与裁切常量（L0 纯逻辑，单测 test/browser_limits_test.dart）。
library;

abstract final class BrowserLimits {
  // ── 标签（设计稿 §6.2）──
  /// 手机竖屏上限
  static const int phoneTabs = 5;

  /// 宽屏 / 平板 / TV 横屏上限
  static const int wideTabs = 8;

  /// 宽屏判定（与 utils/breakpoints.dart 的 Bp.phone 同值；L0 不 import 页面
  /// 工具，故在此显式声明并在单测里锚定两处一致）
  static const double wideWidth = 600;

  /// 会话恢复最多重建的标签数（设计稿 §6.6）
  static const int sessionTabs = 5;

  // ── 数据（设计稿 §八）──
  static const int bookmarks = 200;
  static const int history = 1000;
  static const int downloads = 100;

  // ── 起始页 ──
  static const int startRecent = 8;
  static const int startBookmarks = 8;

  /// 标签上限：宽屏 8 / 手机 5
  static int tabLimit(double viewportWidth) =>
      viewportWidth >= wideWidth ? wideTabs : phoneTabs;

  /// 窄屏断点：低于此宽度前进键内收为「长按后退 = 前进」（设计稿 §五）
  static const double compactWidth = 360;

  static bool showForwardButton(double width) => width >= compactWidth;

  /// 关闭一个标签后的激活下标（纯函数，controller.closeTab 与单测共用）
  static int activeIndexAfterClose({
    required int closingIndex,
    required int activeIndex,
    required int remaining,
  }) {
    if (remaining <= 0) return 0;
    if (closingIndex < activeIndex) return activeIndex - 1;
    if (closingIndex == activeIndex) {
      return closingIndex.clamp(0, remaining - 1);
    }
    return activeIndex;
  }

  /// 关到 0 个时必须补一个空白起始页
  static bool needsBlankTab(int remaining) => remaining <= 0;

  /// 保序裁切到 [limit]（超限淘汰尾部 = 最旧）
  static List<T> trimTo<T>(List<T> items, int limit) =>
      items.length <= limit ? items : items.sublist(0, limit);

  /// 页内查找计数文案（0/0 时显示 0）
  static String findCountLabel(int active, int total) =>
      total <= 0 ? '0/0' : '${active.clamp(1, total)}/$total';
}
