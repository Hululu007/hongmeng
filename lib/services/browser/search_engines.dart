/// 首页浏览器：搜索引擎与地址栏输入判定（2026-10-20）。
///
/// 内置**国内可直连**的常用引擎，默认百度；地址栏输入先按 URL 判定，
/// 判不出来才当关键词搜索——判定逻辑与引擎表都在这里，UI 只读结果，
/// 保证「地址栏行为」只有一处定义（单测见 test/browser_input_test.dart）。
///
/// 与 Web 源（lib/services/web/）无关：这里的搜索只发一次标准 GET，
/// 不经过 ds 桥 / booster。
library;

/// 单个搜索引擎
class SearchEngine {
  const SearchEngine({
    required this.key,
    required this.name,
    required this.template,
    this.note,
  });

  /// 存储键（**稳定标识，勿改**——改了用户已存的偏好会回落百度）
  final String key;

  /// 展示名
  final String name;

  /// URL 模板，`{q}` 为关键词占位
  final String template;

  /// 附加说明（如「部分网络不可达」）
  final String? note;

  /// 拼搜索地址（关键词做 URL 编码）
  String urlFor(String query) =>
      template.replaceAll('{q}', Uri.encodeComponent(query.trim()));

  /// 模板 host（面板副标题显示，让用户知道会跳到哪）
  String get host => Uri.tryParse(template)?.host ?? '';

  /// 地址栏图标用的首字符（无需引入额外图标资源）
  String get initial => name.isEmpty ? '?' : name.substring(0, 1);
}

/// 搜索引擎表与解析
abstract final class SearchEngines {
  static const String baiduKey = 'baidu';
  static const String bingKey = 'bing';
  static const String so360Key = 'so360';
  static const String sogouKey = 'sogou';
  static const String smKey = 'sm';
  static const String googleKey = 'google';
  static const String customKey = 'custom';

  /// 内置清单（顺序即面板顺序；百度置首 = 默认值）。
  ///
  /// 只收国内网络可直接访问的；谷歌作为可选项保留并标注可达性——
  /// 不默认、不隐藏，用户自己知道自己的网络。
  static const List<SearchEngine> builtin = [
    SearchEngine(
      key: baiduKey,
      name: '百度',
      template: 'https://www.baidu.com/s?wd={q}',
    ),
    SearchEngine(
      key: bingKey,
      name: '必应',
      template: 'https://cn.bing.com/search?q={q}',
    ),
    SearchEngine(
      key: so360Key,
      name: '360 搜索',
      template: 'https://www.so.com/s?q={q}',
    ),
    SearchEngine(
      key: sogouKey,
      name: '搜狗',
      template: 'https://www.sogou.com/web?query={q}',
    ),
    SearchEngine(
      key: smKey,
      name: '神马',
      template: 'https://m.sm.cn/s?q={q}',
    ),
    SearchEngine(
      key: googleKey,
      name: '谷歌',
      template: 'https://www.google.com/search?q={q}',
      note: '部分网络环境不可达',
    ),
  ];

  /// 按存储键取引擎；未知键 / 自定义模板非法 → 回落百度（永不返回 null）。
  ///
  /// 自定义引擎要求模板含 `{q}`，否则视为无效配置回落默认——避免
  /// 「搜出来是个固定页面」这种静默错误。
  static SearchEngine resolve({
    required String key,
    String customTemplate = '',
  }) {
    if (key == customKey) {
      final t = customTemplate.trim();
      if (t.contains('{q}')) {
        final uri = Uri.tryParse(t.replaceAll('{q}', 'x'));
        if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
          return SearchEngine(key: customKey, name: '自定义', template: t);
        }
      }
      return builtin.first;
    }
    for (final e in builtin) {
      if (e.key == key) return e;
    }
    return builtin.first;
  }

  /// 面板展示清单（内置 + 自定义）
  static List<SearchEngine> catalog({String customTemplate = ''}) => [
        ...builtin,
        SearchEngine(
          key: customKey,
          name: '自定义',
          template: customTemplate.trim().isEmpty
              ? 'https://example.com/search?q={q}'
              : customTemplate.trim(),
          note: customTemplate.trim().isEmpty ? '未配置' : null,
        ),
      ];
}

/// 地址栏输入解析结果
sealed class BrowserInput {
  const BrowserInput();
}

/// 直接导航
final class BrowserUrlInput extends BrowserInput {
  const BrowserUrlInput(this.url);

  final String url;
}

/// 走搜索引擎
final class BrowserSearchInput extends BrowserInput {
  const BrowserSearchInput(this.query);

  final String query;
}

/// 可以原样交给 WebView 的 scheme（其余含 `://` 的也交过去，由 WebView 报错）
const _knownSchemes = [
  'http://',
  'https://',
  'file://',
  'about:',
  'data:',
  'blob:',
  'javascript:',
];

/// 本机 / 局域网形态（`localhost:8080`、`192.168.1.1`、`[::1]:8080`）：
/// 这类地址日常是 http 服务，补 https 会直接打不开，故单独判 http。
final _localHost = RegExp(
  r'^(localhost|\[[0-9a-fA-F:]+\]|\d{1,3}(\.\d{1,3}){3})(:\d{1,5})?(/.*)?$',
);

/// 域名形态（至少一个点 + 合法 TLD 长度，可带端口与路径）
final _domain = RegExp(
  r'^[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?(\.[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?)+(:\d{1,5})?(/[^\s]*)?$',
);

/// 地址栏输入判定（纯函数，单测锚点）。
///
/// 规则（与浏览器直觉一致）：
/// 1. 已知 scheme（http/https/file/about/data/blob/javascript）→ 原样导航；
/// 2. 其它含 `://` 的 → 原样交给 WebView（非法地址由错误页兜底）；
/// 3. 本机 / IP 形态 → 补 `http://`（局域网服务默认不是 https）；
/// 4. 域名形态（含点、无空格）→ 补 `https://`；
/// 5. 其余（含空格、中文、无点）→ 交给当前搜索引擎。
BrowserInput resolveBrowserInput(String raw) {
  final t = raw.trim();
  if (t.isEmpty) return const BrowserSearchInput('');

  final lower = t.toLowerCase();
  for (final s in _knownSchemes) {
    if (lower.startsWith(s)) return BrowserUrlInput(t);
  }
  if (t.contains('://')) return BrowserUrlInput(t);
  if (t.contains(RegExp(r'\s'))) return BrowserSearchInput(t);

  if (_localHost.hasMatch(t)) return BrowserUrlInput('http://$t');
  if (_domain.hasMatch(t)) return BrowserUrlInput('https://$t');
  return BrowserSearchInput(t);
}
