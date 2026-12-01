import 'package:ds_player/utils/platform_utils.dart';

/// UA 收敛点（R4，2026-10-02）：全库 Mozilla 串的单一来源——各处取值
/// 有站点兼容语义（桌面/移动/精简档），命名化收敛 ≠ 值统一，勿改值。
abstract final class BrowserUa {
  static String get platform => PlatformUtils.isMobile ? mob : pc;

  static const pc =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.2 Safari/605.1.15';

  static const mob =
      'Mozilla/5.0 (Linux; Android 10; SM-G975F) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/91.0.4472.101 Mobile Safari/537.36';

  /// 桌面 Chrome 完整串：json 型解析默认 UA（DrPlayer/TVBox 同款，
  /// 原 parse_manager 的 kDesktopChromeUa 同值上移）+ headless WebView 兜底
  static const winChrome =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36';

  /// Android 13 WebView 完整兜底（sniff webview_flutter 分支）
  static const android13Mobile =
      'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36';

  /// Android 13 精简标识（qjs 引擎源请求头兜底——引擎侧刻意精简）
  static const android13 =
      'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36';

  /// 最简桌面标识（music_core headers 三级回退的最末兜底）
  static const winShort = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)';
}
