import 'package:ds_player/utils/json_utils.dart';

/// 海阔规则模型（多源合映海阔批·件1）：海阔视界小程序规则 JSON 的
/// 解析/校验/分类口径单点。规则字段以真样本实测为准（鉴黄师
/// 架构 A 内联 js 规则、瓜子影视架构 B pages 三页模块）。
///
/// 分类口径（用户定版：源按区域显示、category 显式写）：规则
/// type 字段映射 DS category——video→影视、music/audio→听书、
/// read/novel/book→小说、comic/picture/image→漫画，缺省影视；
/// 落站行时显式写 category，服从 site_zone.dart 的分区判据。

/// 海阔规则的分类（type 字段原文 → DS category）。
String hikerCategoryForType(String? ruleType) {
  switch ((ruleType ?? '').trim().toLowerCase()) {
    case 'music':
    case 'audio':
      return '听书';
    case 'read':
    case 'novel':
    case 'book':
      return '小说';
    case 'comic':
    case 'picture':
    case 'image':
      return '漫画';
    default:
      return '影视';
  }
}

/// 海阔规则骨架嗅探（纯函数，intake 分流与装载校验共用）：
/// 单对象 + title 非空 + find_rule/searchFind/detail_find_rule
/// 任一为字符串。legado（bookSourceName/bookSourceUrl）、idj
/// （manifest/files）、TVBox 配置（sites）骨架互斥，先排除。
bool isHikerRuleMap(Map<dynamic, dynamic> map) {
  if (map.containsKey('bookSourceName') || map.containsKey('bookSourceUrl')) {
    return false;
  }
  if (map.containsKey('manifest') || map.containsKey('sites')) return false;
  final title = map['title'];
  if (title is! String || title.trim().isEmpty) return false;
  return map['find_rule'] is String ||
      map['searchFind'] is String ||
      map['detail_find_rule'] is String;
}

/// 一条海阔规则（原始 JSON 保全，字段按需取）。
class HikerRule {
  HikerRule(this.raw);

  final Map<String, dynamic> raw;

  /// 从 JSON 文本解析并校验骨架；不合法抛 StateError（中文原因）。
  factory HikerRule.parse(String jsonText) {
    final decoded = JsonUtils.parse(jsonText.trim());
    if (decoded is! Map<String, dynamic>) {
      throw StateError('海阔规则必须是单个 JSON 对象');
    }
    if (!isHikerRuleMap(decoded)) {
      throw StateError('不是海阔规则（缺 title 或 find_rule/searchFind）');
    }
    return HikerRule(decoded);
  }

  String _str(String key) => raw[key]?.toString().trim() ?? '';

  String get title => _str('title');
  String get url => _str('url');
  String get searchUrl => _str('search_url');
  String get findRule => _str('find_rule');
  String get detailFindRule => _str('detail_find_rule');
  String get searchDetailFindRule => _str('sdetail_find_rule');
  String get searchFind => _str('searchFind');
  String get preRule => _str('preRule');
  String get type => _str('type');
  String get group => _str('group');
  String get icon => _str('icon');
  String get ua => _str('ua');
  String get colType => _str('col_type');

  /// 详情页条目默认版式（材料 site_client haikuoMapDetailItems
  /// 口径：detail_col_type / sdetail_col_type 是详情面条目的默认
  /// col_type，条目自带 col_type 时不覆盖）。
  String get detailColType => _str('detail_col_type');
  String get sdetailColType => _str('sdetail_col_type');

  /// 名称/地址 `&` 分隔配对表（class_name/class_url 同口径）：
  /// 名称数多于地址数时多余名称以自身为 id。
  List<({String id, String name})> _pairs(String nameKey, String urlKey) {
    final names = _str(nameKey)
        .split('&')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final urls = _str(urlKey)
        .split('&')
        .map((e) => e.trim())
        .toList();
    return [
      for (var i = 0; i < names.length; i++)
        (id: i < urls.length ? urls[i] : names[i], name: names[i]),
    ];
  }

  /// 分类表：class_name/class_url 以 & 分隔配对（海阔口径）。
  /// 无分类声明时返回空表（首页直接跑 find_rule）。
  List<({String id, String name})> get classes =>
      _pairs('class_name', 'class_url');

  /// 筛选三件（材料 site_client filterPairs 口径）：
  /// area_name/area_url、year_name/year_url、sort_name/sort_url
  /// 各自 & 分隔配对；未声明回空表（筛选行不出现该组）。
  List<({String id, String name})> get areas =>
      _pairs('area_name', 'area_url');
  List<({String id, String name})> get years =>
      _pairs('year_name', 'year_url');
  List<({String id, String name})> get sorts =>
      _pairs('sort_name', 'sort_url');

  /// DS 站行 category（显式映射，见文件头口径）。
  String get category => hikerCategoryForType(type);

  /// 成人标记：group/title 含「成人」或 🔞（站点透视锁定集口径，
  /// 与 idj 的 manifest adult 标记同用）。
  bool get isAdult =>
      group.contains('成人') || title.contains('成人') || title.contains('🔞');

  /// 站点根址（api 展示/兜底用）：url 模板取 origin；模板不是
  /// http 地址（如 hiker://empty##fyclass##）时回落 search_url，
  /// 都没有则空。
  String get homeOrigin {
    for (final candidate in [url, searchUrl]) {
      final m = RegExp(r'^(https?://[^/?#]+)').firstMatch(candidate);
      if (m != null) return m.group(1)!;
    }
    return '';
  }

  /// pages 三页模块（架构 B）：pages 是 JSON 串，逐页
  /// {name, path, rule, col_type}；返回 path→rule 代码表（驱动
  /// 注入 __hikerPages，$.require 按 path 取）。解析失败回空表。
  Map<String, String> get pages {
    final rawPages = raw['pages'];
    if (rawPages == null) return const {};
    dynamic decoded = rawPages;
    if (rawPages is String) {
      if (rawPages.trim().isEmpty) return const {};
      decoded = JsonUtils.parse(rawPages);
    }
    if (decoded is! List) return const {};
    final out = <String, String>{};
    for (final page in decoded) {
      if (page is Map) {
        final path = page['path']?.toString().trim() ?? '';
        final rule = page['rule']?.toString() ?? '';
        if (path.isNotEmpty && rule.isNotEmpty) out[path] = rule;
      }
    }
    return out;
  }

  /// 规则原文 JSON（落盘/注入 MY_RULE 共用）。
  String get jsonText => JsonUtils.encode(raw);
}

/// FNV-1a 32 位稳定 id（与 legado/fxp 同源算法）：规则身份 =
/// title + url 模板，同规则重复导入落同一 id 覆盖更新。
String hikerRuleIdFor(String title, String url) {
  var hash = 0x811c9dc5;
  for (final unit in '$title\n$url'.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}
