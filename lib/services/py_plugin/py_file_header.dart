import 'package:ds_player/utils/json_utils.dart';

/// py 源文件头元数据解析（docs/plugin/PY-PLUGIN-DESIGN.md §6.5 扩展）。
///
/// 移植自 drpy-node utils/fileHeaderManager.js 的 .py 分支：源脚本以
/// `"""..."""` docstring 开头，内含 `@header({...})` 对象字面量（JSON5
/// 方言：单引号值/无引号键/中文键/尾逗号），声明源的可搜索/可筛选/
/// 可快搜/标题/类型/图标等站点元数据。
///
/// 范例（七猫小说[书].py）：
/// ```python
/// """
/// @header({
///   searchable: 1,
///   filterable: 1,
///   quickSearch: 1,
///   title: '七猫小说',
///   类型: '小说',
///   logo: 'https://.../favicon.ico',
///   lang: 'hipy'
/// })
/// """
/// ```
class PyFileHeaderMeta {
  final int? searchable;
  final int? quickSearch;
  final int? filterable;
  final String title;
  final String category;
  final String logo;
  final String lang;

  const PyFileHeaderMeta({
    this.searchable,
    this.quickSearch,
    this.filterable,
    this.title = '',
    this.category = '',
    this.logo = '',
    this.lang = '',
  });

  /// 头部是否声明了任何有用信息
  bool get hasAny =>
      searchable != null ||
      quickSearch != null ||
      filterable != null ||
      title.isNotEmpty ||
      category.isNotEmpty ||
      logo.isNotEmpty;

  /// 侧车 json → 元数据（二进制源 pyc/so 的 @header 承载，见
  /// docs/plugin/PY-SOURCE-PROTECT-RESEARCH.md §四.4）。字段名与 [toJson]
  /// 对称；缺字段取默认值。
  factory PyFileHeaderMeta.fromJson(Map<String, dynamic> v) => PyFileHeaderMeta(
        searchable: PyFileHeader._toFlag(v['searchable']),
        quickSearch: PyFileHeader._toFlag(v['quickSearch']),
        filterable: PyFileHeader._toFlag(v['filterable']),
        title: v['title']?.toString() ?? '',
        category: v['category']?.toString() ?? '',
        logo: v['logo']?.toString() ?? '',
        lang: v['lang']?.toString() ?? '',
      );

  /// 元数据 → 侧车 json（编译工具链产出同名 `<stem>.json` 用同一字段集）
  Map<String, dynamic> toJson() => {
        if (searchable != null) 'searchable': searchable,
        if (quickSearch != null) 'quickSearch': quickSearch,
        if (filterable != null) 'filterable': filterable,
        if (title.isNotEmpty) 'title': title,
        if (category.isNotEmpty) 'category': category,
        if (logo.isNotEmpty) 'logo': logo,
        if (lang.isNotEmpty) 'lang': lang,
      };
}

abstract final class PyFileHeader {
  /// 从 py 源内容解析 @header 元数据；无 docstring/无 @header/解析失败
  /// 均返回 null（调用方回退默认元数据）。
  ///
  /// docstring 前允许出现连续的 `#` 注释行（如 `# -*- coding: utf-8 -*-`，
  /// 对齐 fileHeaderManager topCommentsRegex 语义——红果漫剧实锤：coding 行
  /// 在 docstring 前会导致严格 `^\s*"""` 匹配失败、头声明全部丢失）。
  static PyFileHeaderMeta? parse(String content) {
    // 文件开头的 docstring 注释块（前置允许空白与 # 注释行）
    final doc =
        RegExp(r'^\s*(?:#[^\n]*\n\s*)*"""([\s\S]*?)"""').firstMatch(content);
    if (doc == null) return null;
    final comment = doc.group(0)!;

    const marker = '@header(';
    final startIdx = comment.indexOf(marker);
    if (startIdx == -1) return null;

    // 对齐原版 findHeaderBlock：balance 数的是 @header( 的圆括号，
    // content = 圆括号内全部内容（含完整 {...}）——数花括号会丢闭合括号
    // 导致 JSON5 解析不平衡对象失败（实锤修正）
    final bodyStart = startIdx + marker.length;
    final bodyEnd = _findBlockEnd(comment, startIdx + marker.length - 1);
    if (bodyEnd == -1) return null;
    final body = comment.substring(bodyStart, bodyEnd).trim();

    final obj = JsonUtils.parseMap(body);
    if (obj == null) return null;

    return PyFileHeaderMeta(
      searchable: _toFlag(obj['searchable']),
      quickSearch: _toFlag(obj['quickSearch']),
      filterable: _toFlag(obj['filterable']),
      title: obj['title']?.toString() ?? '',
      // drpy 约定：中文键 '类型' 声明内容类型（影视/小说/漫画…）
      category: obj['类型']?.toString() ?? '',
      logo: (obj['logo'] ?? obj['icon'])?.toString() ?? '',
      lang: obj['lang']?.toString() ?? '',
    );
  }

  /// 括号平衡扫描 @header(...) 圆括号的结束位置（对齐原版 findHeaderBlock）：
  /// 跳过单/双引号字符串（含转义）与 `#` py 注释，圆括号归零即结束。
  /// [openParenIdx] 为 `@header(` 的 `(` 索引，返回配对 `)` 的索引；未闭合返回 -1。
  static int _findBlockEnd(String text, int openParenIdx) {
    var balance = 1;
    var i = openParenIdx + 1;
    final len = text.length;
    while (i < len) {
      final ch = text[i];
      if (ch == '"' || ch == "'") {
        final quote = ch;
        i++;
        while (i < len) {
          final c = text[i];
          if (c == r'\') {
            i += 2;
          } else if (c == quote) {
            i++;
            break;
          } else {
            i++;
          }
        }
        continue;
      } else if (ch == '#') {
        final nl = text.indexOf('\n', i);
        i = nl == -1 ? len : nl;
        continue;
      } else if (ch == '(') {
        balance++;
      } else if (ch == ')') {
        balance--;
        if (balance == 0) return i;
      }
      i++;
    }
    return -1;
  }

  /// 头部声明值为 int(0/1)/bool/字符串数字 → 0/1，缺省/不可识别返回 null
  static int? _toFlag(dynamic v) {
    if (v == null) return null;
    if (v is bool) return v ? 1 : 0;
    if (v is num) return v != 0 ? 1 : 0;
    final s = v.toString();
    if (s == '1' || s == 'true') return 1;
    if (s == '0' || s == 'false') return 0;
    return null;
  }
}
