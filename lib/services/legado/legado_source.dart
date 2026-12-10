/// legado 书源模型与引擎中性结果形状（多源合映 legado 批）。
///
/// 模型自凡人 legado_content.dart 的 LegadoSource 原样移植（字段口径
/// 不变：只认 bookSourceName/Url/Type/Group、searchUrl、exploreUrl、
/// header、jsLib 与五组 rule*；legado 的 loginUrl / bookUrlPattern /
/// enabled 等字段凡人引擎本就不读，照现状不读）。
///
/// 结果形状是引擎与 DS 消费端之间的中性契约（凡人原用其壳的
/// DramaSite* 类型，多源合映不搬壳类型，由 legado_engine_client 适配成
/// T4 形状）。
import 'package:ds_player/utils/json_utils.dart';

Map<String, String> _stringRuleMap(dynamic raw) {
  final result = <String, String>{};
  if (raw is Map) {
    for (final entry in raw.entries) {
      if (entry.value is String) {
        result['${entry.key}'] = entry.value as String;
      }
    }
  }
  return result;
}

class LegadoSource {
  LegadoSource(Map<String, dynamic> json)
      : name = '${json['bookSourceName'] ?? ''}',
        url = '${json['bookSourceUrl'] ?? ''}',
        sourceType = int.tryParse('${json['bookSourceType'] ?? 0}') ?? 0,
        group = '${json['bookSourceGroup'] ?? ''}',
        searchUrl = '${json['searchUrl'] ?? ''}',
        exploreUrl = '${json['exploreUrl'] ?? ''}',
        header = '${json['header'] ?? ''}',
        jsLib = '${json['jsLib'] ?? ''}',
        ruleSearch = _stringRuleMap(json['ruleSearch']),
        ruleBookInfo = _stringRuleMap(json['ruleBookInfo']),
        ruleToc = _stringRuleMap(json['ruleToc']),
        ruleContent = _stringRuleMap(json['ruleContent']),
        ruleExplore = _stringRuleMap(json['ruleExplore']);

  final String name;
  final String url;

  /// 0=小说 / 1=音频（听书） / 2=漫画 / 3=下载 / 4=视频
  final int sourceType;
  final String group;
  final String searchUrl;
  final String exploreUrl;
  final String header;
  final String jsLib;
  final Map<String, String> ruleSearch;
  final Map<String, String> ruleBookInfo;
  final Map<String, String> ruleToc;
  final Map<String, String> ruleContent;
  final Map<String, String> ruleExplore;

  /// 发现页条目：exploreUrl 是 JSON 数组 [{title,url}] 时逐条取；
  /// 不是数组时整串当一个「全部」条目（凡人口径原样）。
  List<({String id, String title, String url})> get exploreEntries {
    final raw = exploreUrl.trim();
    if (raw.isEmpty) return const [];
    try {
      final decoded = JsonUtils.parse(raw);
      if (decoded is List) {
        return [
          for (final entry in decoded)
            if (entry is Map)
              (
                id: '${entry['title'] ?? entry['url'] ?? ''}',
                title: '${entry['title'] ?? ''}',
                url: '${entry['url'] ?? ''}',
              ),
        ].where((e) => e.url.isNotEmpty).toList();
      }
    } catch (_) {}
    return [(id: 'all', title: '全部', url: raw)];
  }
}

/// URL 模板填充：{{key}}（查询编码）/ {{page}} / {{page-1}}。
String legadoFillUrl(
  String template, {
  String key = '',
  int page = 1,
}) {
  return template
      .replaceAll('{{key}}', Uri.encodeQueryComponent(key))
      .replaceAll('{{page}}', '$page')
      .replaceAll('{{page-1}}', '${page - 1}');
}

/// 发现分类（一条 explore 条目）。
class LegadoCategory {
  const LegadoCategory(this.id, this.title);
  final String id;
  final String title;
}

/// 列表条目（搜索/发现共用）：id = 书籍详情地址（已绝对化）。
class LegadoBookItem {
  const LegadoBookItem({
    required this.id,
    required this.title,
    this.cover = '',
    this.remark = '',
  });
  final String id;
  final String title;
  final String cover;

  /// 备注位（搜索/发现链填作者，凡人口径）。
  final String remark;
}

class LegadoCatalogPage {
  const LegadoCatalogPage({required this.items, required this.hasMore});
  final List<LegadoBookItem> items;
  final bool hasMore;
}

/// 章节（目录链产出）：id = 章节地址（已绝对化）。
class LegadoChapter {
  const LegadoChapter({required this.id, required this.title});
  final String id;
  final String title;
}

/// 书籍详情：凡人引擎只取 书名/封面/目录（ruleBookInfo 的 author /
/// intro 等字段引擎不读，照现状不扩——见 REPORT_LEGADO 覆盖面清单）。
class LegadoBookDetail {
  const LegadoBookDetail({
    required this.id,
    required this.title,
    this.cover = '',
    required this.chapters,
  });
  final String id;
  final String title;
  final String cover;
  final List<LegadoChapter> chapters;
}

/// 取流结果：url 载荷形态随源类型——小说=novel://{title,content}、
/// 漫画=pics://图1&&图2、听书/视频=音频或视频直链（凡人口径原样，
/// 与 DS PlayResolver 的 novel:// / pics:// 契约逐字对齐）。
class LegadoPlayResult {
  const LegadoPlayResult(this.url);
  final String url;
}
