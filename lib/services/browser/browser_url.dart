/// 首页浏览器：URL 归一、地址栏显示态、安全标识与 UA 生效值（2026-10-20）。
///
/// L0 纯逻辑层（docs/ui/HOME-BROWSER-IMPLEMENTATION-PROMPT.md §三）：
/// 只依赖 dart:* 与 flutter/foundation，不 import 任何页面/UI——
/// 地址栏怎么显示、锁图标用哪个、桌面版 UA 取谁，全在这里判，
/// 组件只读结果。单测见 test/browser_url_test.dart。
library;

/// 地址栏左侧安全标识（设计稿 §4.1）
enum BrowserSecurity {
  /// https：锁
  secure,

  /// http：警示
  insecure,

  /// file/blob/data：档案/本地
  local,

  /// about:blank 等无实义 scheme
  none,
}

/// 地址栏 idle 态展示分段：host 实色 + tail 弱化（设计稿 §4.1）
class BrowserAddressView {
  const BrowserAddressView({
    required this.host,
    required this.tail,
    required this.security,
    required this.fallback,
  });

  /// 主体（http/https 为 host）
  final String host;

  /// 宽屏时显示的首段路径（窄屏恒空）
  final String tail;

  /// 安全标识
  final BrowserSecurity security;

  /// 非 http(s)（file/about/data/blob）时的紧凑显示文本
  final String fallback;

  /// 完全无内容（空白起始页）
  bool get isEmpty => host.isEmpty && tail.isEmpty && fallback.isEmpty;

  /// 用于无障碍/Tooltip 的完整显示文本
  String get text => fallback.isNotEmpty ? fallback : '$host$tail';
}

/// 当前 URL 的 scheme（小写，无则空串）
String browserSchemeOf(String url) {
  final u = Uri.tryParse(url.trim());
  return (u?.scheme ?? '').toLowerCase();
}

/// URL 的 host（解析失败/无 host 返回空串）
String browserHostOf(String url) => Uri.tryParse(url.trim())?.host ?? '';

/// idle 地址栏的分段显示（设计稿 §4.1：只显示 host；宽屏加首段路径）
BrowserAddressView browserAddressView(String url, {bool wide = false}) {
  final raw = url.trim();
  if (raw.isEmpty) {
    return const BrowserAddressView(
      host: '',
      tail: '',
      security: BrowserSecurity.none,
      fallback: '',
    );
  }
  final uri = Uri.tryParse(raw);
  final scheme = (uri?.scheme ?? '').toLowerCase();
  if (scheme == 'http' || scheme == 'https') {
    final rawHost = uri!.host.isEmpty ? raw : uri.host;
    // IPv6 加回方括号；非默认端口保留（局域网服务 8080 必须看得到）
    final host = rawHost.contains(':') ? '[$rawHost]' : rawHost;
    final hostText = uri.hasPort ? '$host:${uri.port}' : host;
    var tail = '';
    if (wide && uri.pathSegments.isNotEmpty) {
      final first = uri.pathSegments.first;
      tail = '/$first${uri.pathSegments.length > 1 ? '…' : ''}';
    }
    return BrowserAddressView(
      host: hostText,
      tail: tail,
      security:
          scheme == 'https' ? BrowserSecurity.secure : BrowserSecurity.insecure,
      fallback: '',
    );
  }
  if (scheme == 'file') {
    final name = uri!.pathSegments.isEmpty ? uri.path : uri.pathSegments.last;
    return BrowserAddressView(
      host: '',
      tail: '',
      security: BrowserSecurity.local,
      fallback: name.isEmpty ? '本地文件' : name,
    );
  }
  if (scheme == 'about' || scheme == 'blob' || scheme == 'data') {
    return BrowserAddressView(
      host: '',
      tail: '',
      security: BrowserSecurity.none,
      fallback: scheme == 'about' ? raw : '$scheme:…',
    );
  }
  // 未知 scheme：原样给一行（WebView 会报错，至少用户看得到自己输了什么）
  return BrowserAddressView(
    host: '',
    tail: '',
    security: BrowserSecurity.none,
    fallback: raw,
  );
}

/// 页面标题回落：空标题 → host → 地址原文（书签/历史/标签卡共用）
String browserTitleFallback(String? title, String url) {
  final t = (title ?? '').trim();
  if (t.isNotEmpty) return t;
  final host = browserHostOf(url);
  if (host.isNotEmpty) return host;
  final view = browserAddressView(url);
  if (!view.isEmpty) return view.text;
  return url.trim();
}

/// 可交给 WebView 内部处理的 scheme（设计稿 §十八「非 http scheme」）
const Set<String> browserInternalSchemes = {
  'http',
  'https',
  'file',
  'about',
  'data',
  'blob',
  'javascript',
};

/// 是否 http(s) 页面（历史/书签只记这类；非网页不入库）
bool isWebUrl(String url) {
  final s = browserSchemeOf(url);
  return s == 'http' || s == 'https';
}

/// `intent://` 外链的浏览器回退地址（Chrome 语义：`S.browser_fallback_url`）。
///
/// 国内站大量用 intent:// 拉起 App；拉不起时按回退地址在 WebView 内打开，
/// 无回退地址返回 null（交 url_launcher，失败则提示）。
String? browserFallbackUrlOf(String url) {
  if (browserSchemeOf(url) != 'intent') return null;
  final m = RegExp(r'[?&;]S\.browser_fallback_url=([^;#]+)').firstMatch(url);
  final raw = m?.group(1);
  if (raw == null || raw.isEmpty) return null;
  final decoded = Uri.decodeComponent(raw);
  return isWebUrl(decoded) ? decoded : null;
}

/// 是否 http(s)/file（用于决定是否留在 WebView）
bool isInternalUrl(String url) {
  final raw = url.trim();
  if (raw.isEmpty) return true;
  final scheme = browserSchemeOf(raw);
  // 无 scheme（如 about:blank 之外的相对地址）交给 WebView 处理
  if (scheme.isEmpty) return true;
  return browserInternalSchemes.contains(scheme);
}

/// 是否外部 scheme（tel:/mailto:/intent:// 等，交系统）
bool isExternalUrl(String url) {
  final raw = url.trim();
  if (raw.isEmpty) return false;
  final scheme = browserSchemeOf(raw);
  return scheme.isNotEmpty && !browserInternalSchemes.contains(scheme);
}

/// 桌面版 / 手机版
enum BrowserUaMode { mobile, desktop }

/// Android 手机版 UA（平台默认可能被站点识别为 WebView，故显式给 Chrome 串）
const String browserMobileUserAgent =
    'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

/// 桌面版 UA（Windows Chrome）
const String browserDesktopUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';

/// UA 生效值：站点级 > 全局 > 平台默认（设计稿 §十一）
///
/// 站点级表按 host 键控（`desktop`/`mobile`）；未知值忽略。
BrowserUaMode browserUaModeFor({
  required String url,
  required bool globalDesktop,
  required Map<String, String> siteOverrides,
}) {
  final host = browserHostOf(url);
  final site = siteOverrides[host];
  if (site == 'desktop') return BrowserUaMode.desktop;
  if (site == 'mobile') return BrowserUaMode.mobile;
  return globalDesktop ? BrowserUaMode.desktop : BrowserUaMode.mobile;
}

/// UA 字符串：手机版返回 null = 用 WebView 平台默认（保留厂商能力）
String? browserUserAgentFor(BrowserUaMode mode) =>
    mode == BrowserUaMode.desktop ? browserDesktopUserAgent : null;
