/// XBPQ 声明式规则的锚提取原语与规则模型（多源合映 XBPQ 原生引擎批，
/// 清单 J6）：XBPQ 是劳斯的声明式 JSON 规则格式——每个字段是一段
/// 「前锚 && 后锚」截取规则，壳负责取页、截取、组装成 T4 的分类/
/// 列表/详情/播放。本文件只做纯文本层：锚规则解析（含 `*` 通配与
/// `[替换:旧>>新]` 修饰）、块切分、字段提取、规则 JSON → 模型。
/// 字段表口径以实证规则为准（卡10·XBPQ 与 MacCMS 规则：分类两
/// 写法、占位符集、MacCMS 固定搜索），不扩写新语法。
///
/// 文本助手（stripTags / resolveUrl）与 legado_rules 的同名件同源
/// （凡人 xbpq_content.dart），此处自带一份保持引擎纯 Dart 可独立
/// 验证，口径逐字一致。
library;

// ---------------------------------------------------------------------------
// 文本助手
// ---------------------------------------------------------------------------

/// 去 HTML 标签 + 常用实体解码（与 legadoStripTags 逐字同口径）。
String xbpqStripTags(String value) {
  var text = value.replaceAll(RegExp(r'<[^>]*>'), '');
  text = text
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&nbsp;', ' ')
      .trim();
  return text;
}

/// 相对地址按页面基址补全（与 legadoResolveUrl 逐字同口径）。
String xbpqResolveUrl(String base, String ref) {
  if (ref.isEmpty) return '';
  if (ref.startsWith('//')) return 'https:$ref';
  try {
    return Uri.parse(base).resolve(ref).toString();
  } catch (_) {
    return ref;
  }
}

// ---------------------------------------------------------------------------
// 锚规则：前锚 && 后锚 + [替换:旧>>新] 修饰（可多段、挂在规则尾部）
// ---------------------------------------------------------------------------

/// 一条锚规则的解析形态。锚内的 `*` 是通配（匹配任意字符、非贪婪），
/// 其余字符全部按字面匹配——锚点是结构性文本碎片（标签+属性），
/// 不是正则、不是 XPath/CSS。
class XbpqAnchorRule {
  const XbpqAnchorRule({
    required this.start,
    required this.end,
    required this.replacements,
  });

  /// 前锚（空＝从文本头起）。
  final String start;

  /// 后锚（空＝到文本尾）。
  final String end;

  /// [替换:旧>>新] 修饰列（按出现顺序依次执行）。
  final List<(String, String)> replacements;

  static final _regexCache = <String, RegExp>{};

  static RegExp _anchorRegex(String anchor) {
    return _regexCache.putIfAbsent(anchor, () {
      final parts = anchor.split('*').map(RegExp.escape);
      return RegExp(parts.join('.*?'), dotAll: true);
    });
  }

  /// 解析一条字段规则；空规则返回 null（该字段未声明）。
  static XbpqAnchorRule? parse(String raw) {
    var rule = raw.trim();
    if (rule.isEmpty) return null;
    final replacements = <(String, String)>[];
    // [替换:旧>>新] 修饰挂在尾部，可多段；从尾向前逐段摘下。
    while (true) {
      final idx = rule.lastIndexOf('[替换:');
      if (idx < 0 || !rule.endsWith(']')) break;
      final inner = rule.substring(idx + 4, rule.length - 1);
      final sep = inner.indexOf('>>');
      if (sep < 0) break;
      replacements.insert(0, (
        inner.substring(0, sep),
        inner.substring(sep + 2),
      ));
      rule = rule.substring(0, idx).trim();
      if (rule.isEmpty) break;
    }
    final sep = rule.indexOf('&&');
    if (sep < 0) {
      // 无 && 的规则：整段当前锚、后锚为空（取到尾）。
      return XbpqAnchorRule(start: rule, end: '', replacements: replacements);
    }
    return XbpqAnchorRule(
      start: rule.substring(0, sep),
      end: rule.substring(sep + 2),
      replacements: replacements,
    );
  }

  String _applyReplacements(String value) {
    var out = value;
    for (final (old, replacement) in replacements) {
      out = out.replaceAll(old, replacement);
    }
    return out;
  }

  /// 在 [text] 中做一次截取：前锚之后、后锚之前。任一锚未命中
  /// 返回空串（字段缺失，不造假）。
  String extractFirst(String text) {
    var from = 0;
    if (start.isNotEmpty) {
      final m = _anchorRegex(start).firstMatch(text);
      if (m == null) return '';
      from = m.end;
    }
    final rest = text.substring(from);
    String value;
    if (end.isEmpty) {
      value = rest;
    } else {
      final m = _anchorRegex(end).firstMatch(rest);
      if (m == null) return '';
      value = rest.substring(0, m.start);
    }
    return _applyReplacements(value);
  }

  /// 前锚在 [text] 中的命中次数（播放层据此分块/单提两形态）。
  int countStarts(String text) {
    if (start.isEmpty) return 0;
    return _anchorRegex(start).allMatches(text).length;
  }

  /// 块切分：以前锚的每次出现为一块的起点，块内容止于其后第一
  /// 个后锚之末（或下一块起点、或文本尾）——含后锚本身，是为了
  /// `">&&</a>` 这类标题规则能在块内命中尾锚。列表「数组」与
  /// 播放「播放数组」的重复条目形态共用此法：
  /// - `<dl>&&</dl>`：按 `<dl>` 切、止于 `</dl>` 之末；
  /// - `<div class="movie-item">&&<div class="movie-item">`：
  ///   前后锚同文，块止于下一块起点（后锚命中即下一块起点）；
  /// - `"vod_id":&&,"vod_content"`：JSON 文本同理。
  List<String> blocks(String text) {
    if (start.isEmpty) return text.isEmpty ? const [] : [text];
    final starts = _anchorRegex(start).allMatches(text).toList();
    if (starts.isEmpty) return const [];
    final endRe = end.isEmpty ? null : _anchorRegex(end);
    final out = <String>[];
    for (var i = 0; i < starts.length; i++) {
      final from = starts[i].end;
      var to = text.length;
      if (i + 1 < starts.length) to = starts[i + 1].start;
      if (endRe != null) {
        final m = endRe.firstMatch(text.substring(from));
        if (m != null && from + m.start < to) to = from + m.end;
      }
      if (to >= from) out.add(text.substring(from, to));
    }
    return out;
  }
}

/// 字段级提取：锚截取 → 去标签/实体 → 去首尾空白。
String xbpqField(String text, String rule) {
  final parsed = XbpqAnchorRule.parse(rule);
  if (parsed == null) return '';
  return xbpqStripTags(parsed.extractFirst(text));
}

/// 地址级提取：锚截取 → 去空白（不去标签，地址本身不含标签；
/// JSON 形态的转义在 [替换:] 里处理，如 `\/` → `/`）。
String xbpqRawField(String text, String rule) {
  final parsed = XbpqAnchorRule.parse(rule);
  if (parsed == null) return '';
  return parsed.extractFirst(text).trim();
}

// ---------------------------------------------------------------------------
// 规则模型
// ---------------------------------------------------------------------------

/// 一个分类条目（显示名 + 分类值）。
class XbpqCategoryEntry {
  const XbpqCategoryEntry({required this.name, required this.id});
  final String name;
  final String id;
}

/// 一个筛选组（key 与分类url 占位符同名）。
class XbpqFilterGroup {
  const XbpqFilterGroup({required this.key, required this.options});
  final String key;
  final List<({String n, String v})> options;
}

/// XBPQ 规则模型：字段名与规则 JSON 的中文字段逐一对应。
/// 缺失字段一律空串/空表（规则只写它能承载的部分，引擎按空处理）。
class XbpqRule {
  const XbpqRule({
    required this.name,
    required this.author,
    required this.homeUrl,
    required this.encoding,
    required this.headerRaw,
    required this.cookie,
    required this.categories,
    required this.categoryUrl,
    required this.filters,
    required this.listArray,
    required this.listPic,
    required this.listTitle,
    required this.listLink,
    required this.listRemark,
    required this.searchMode,
    required this.searchUrl,
    required this.searchPrefix,
    required this.searchSuffix,
    required this.searchArray,
    required this.searchPic,
    required this.searchTitle,
    required this.searchLink,
    required this.searchRemark,
    required this.detailName,
    required this.detailPic,
    required this.detailYear,
    required this.detailArea,
    required this.detailType,
    required this.detailRemarks,
    required this.detailDirector,
    required this.detailActor,
    required this.detailContent,
    required this.playFromArray,
    required this.playFrom,
    required this.playArray,
    required this.playList,
    required this.playTitle,
    required this.playLink,
    required this.playFilter,
    required this.pageDecrypt,
  });

  final String name; // 站名
  final String author; // 作者
  final String homeUrl; // 主页url（相对截取与图片补全的基准）
  final String encoding; // 编码（如 utf-8 / gbk）
  final String headerRaw; // 请求头原文（UA 预设名 / UA 串 / JSON 头表）
  final String cookie; // Cookie（个别规则的验证门凭据）
  final List<XbpqCategoryEntry> categories; // 分类（+分类值）
  final String categoryUrl; // 分类url 模板
  final Map<String, List<XbpqFilterGroup>> filters; // 筛选（按分类值分组）
  final String listArray; // 数组
  final String listPic; // 图片
  final String listTitle; // 标题
  final String listLink; // 链接
  final String listRemark; // 副标题
  final String searchMode; // 搜索模式（1=自定义搜索url，0=默认）
  final String searchUrl; // 搜索url 模板（{wd}/{pg}）
  final String searchPrefix; // 搜索前缀（旧式拼法）
  final String searchSuffix; // 搜索后缀
  final String searchArray; // 搜索数组
  final String searchPic; // 搜索图片
  final String searchTitle; // 搜索标题
  final String searchLink; // 搜索链接
  final String searchRemark; // 搜索副标题
  final String detailName; // 影片名称
  final String detailPic; // 影片图片
  final String detailYear; // 影片年代
  final String detailArea; // 影片地区
  final String detailType; // 影片类型
  final String detailRemarks; // 影片状态
  final String detailDirector; // 导演
  final String detailActor; // 主演
  final String detailContent; // 简介 / 剧情
  final String playFromArray; // 线路数组
  final String playFrom; // 线路标题（提取规则或固定线路名）
  final String playArray; // 播放数组
  final String playList; // 播放列表（集数项块规则，部分规则使用）
  final String playTitle; // 播放标题
  final String playLink; // 播放链接
  final String playFilter; // 过滤词（命中即弃的播放地址特征）
  final String pageDecrypt; // 页面解密（扩展字段，非空＝超出标准引擎覆盖）

  /// 是否声明了页面解密扩展：标准引擎取回的将是密文/壳页，
  /// 锚截取无从下手——导入时如实提示、执行时照常尝试不造假。
  bool get hasPageDecrypt => pageDecrypt.trim().isNotEmpty;

  static String _s(Map<String, dynamic> json, String key) =>
      json[key]?.toString().trim() ?? '';

  /// 分类两写法（卡10 第四节）：
  /// - 写法 A：`分类` = `名称$id#名称$id`（# 分条、$ 分名与值）；
  /// - 写法 B：`分类` = `名&名`、`分类值` = `值&值` 按位一一对应
  ///   （值是整段路径片段）。
  static List<XbpqCategoryEntry> _parseCategories(Map<String, dynamic> json) {
    final raw = _s(json, '分类');
    if (raw.isEmpty) return const [];
    if (raw.contains(r'$')) {
      return [
        for (final part in raw.split('#'))
          if (part.trim().isNotEmpty)
            XbpqCategoryEntry(
              name: part.split(r'$').first.trim(),
              id: part.contains(r'$')
                  ? part.substring(part.indexOf(r'$') + 1).trim()
                  : part.trim(),
            ),
      ];
    }
    final names = raw.split('&').map((e) => e.trim()).toList();
    final values = _s(json, '分类值').split('&').map((e) => e.trim()).toList();
    return [
      for (var i = 0; i < names.length; i++)
        if (names[i].isNotEmpty)
          XbpqCategoryEntry(
            name: names[i],
            id: i < values.length && values[i].isNotEmpty
                ? values[i]
                : names[i],
          ),
    ];
  }

  /// 筛选：`{分类值: [{key, value: [{n, v}]}]}`。值表条目也容忍
  /// 纯字符串（n=v 同值）。
  static Map<String, List<XbpqFilterGroup>> _parseFilters(
    Map<String, dynamic> json,
  ) {
    final raw = json['筛选'];
    if (raw is! Map) return const {};
    final out = <String, List<XbpqFilterGroup>>{};
    raw.forEach((tid, groups) {
      if (groups is! List) return;
      final parsed = <XbpqFilterGroup>[];
      for (final g in groups) {
        if (g is! Map) continue;
        final key = g['key']?.toString().trim() ?? '';
        if (key.isEmpty) continue;
        final options = <({String n, String v})>[];
        final values = g['value'];
        if (values is List) {
          for (final v in values) {
            if (v is Map) {
              options.add((
                n: v['n']?.toString() ?? '',
                v: v['v']?.toString() ?? '',
              ));
            } else if (v != null) {
              options.add((n: v.toString(), v: v.toString()));
            }
          }
        }
        if (options.isNotEmpty) {
          parsed.add(XbpqFilterGroup(key: key, options: options));
        }
      }
      if (parsed.isNotEmpty) out[tid.toString()] = parsed;
    });
    return out;
  }

  factory XbpqRule.fromJson(Map<String, dynamic> json) {
    return XbpqRule(
      name: _s(json, '站名'),
      author: _s(json, '作者'),
      homeUrl: _s(json, '主页url'),
      encoding: _s(json, '编码'),
      headerRaw: _s(json, '请求头'),
      cookie: _s(json, 'Cookie'),
      categories: _parseCategories(json),
      categoryUrl: _s(json, '分类url'),
      filters: _parseFilters(json),
      listArray: _s(json, '数组'),
      listPic: _s(json, '图片'),
      listTitle: _s(json, '标题'),
      listLink: _s(json, '链接'),
      listRemark: _s(json, '副标题'),
      searchMode: _s(json, '搜索模式'),
      searchUrl: _s(json, '搜索url'),
      searchPrefix: _s(json, '搜索前缀'),
      searchSuffix: _s(json, '搜索后缀'),
      searchArray: _s(json, '搜索数组'),
      searchPic: _s(json, '搜索图片'),
      searchTitle: _s(json, '搜索标题'),
      searchLink: _s(json, '搜索链接'),
      searchRemark: _s(json, '搜索副标题'),
      detailName: _s(json, '影片名称'),
      detailPic: _s(json, '影片图片'),
      detailYear: _s(json, '影片年代'),
      detailArea: _s(json, '影片地区'),
      detailType: _s(json, '影片类型'),
      detailRemarks: _s(json, '影片状态'),
      detailDirector: _s(json, '导演'),
      detailActor: _s(json, '主演'),
      detailContent: _s(json, '简介').isNotEmpty
          ? _s(json, '简介')
          : _s(json, '剧情'),
      playFromArray: _s(json, '线路数组'),
      playFrom: _s(json, '线路标题'),
      playArray: _s(json, '播放数组'),
      playList: _s(json, '播放列表'),
      playTitle: _s(json, '播放标题'),
      playLink: _s(json, '播放链接'),
      playFilter: _s(json, '过滤词'),
      pageDecrypt: _s(json, '页面解密'),
    );
  }
}
