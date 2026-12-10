/// XBPQ 原生引擎的执行客户端（多源合映 XBPQ 原生引擎批，清单 J6）：
/// 按 [XbpqRule] 取页并把 HTML/JSON 文本截取成中性结果（首页/
/// 分类/详情/搜索/播放五链），产出形状与 legado 引擎同范式，
/// T4 适配在 xbpq_engine_client.dart。
///
/// 执行口径（字段表以卡10 实证为准）：
/// - 分类url 占位符 {cateId}/{catePg} + 筛选同名占位符，未选
///   筛选填空串；分类值不做 URL 编码（写法 B 的值是路径片段）；
/// - 搜索：模式 1 或未声明模式且有 搜索url → 模板（{wd} 编码、
///   {pg} 页码）；否则 搜索前缀+词+搜索后缀；再否则 MacCMS
///   固定分页搜索式 `index.php/vod/search/page/{pg}/wd/{wd}.html`；
/// - 详情：链接即详情页地址（经典 XBPQ 无详情url 模板字段）；
///   唯一例外是 MacCMS 纯 API 站（分类url 为 provide/vod 模板
///   且链接是裸数字 id）——按 MacCMS API 协议以同模板
///   ac=detail&ids= 取详情（与固定搜索端点同级的协议定式，
///   非规则字段发明；实拉验证见本批报告）；
/// - 播放：线路数组分线；无线路数组时按播放数组的命中形态
///   分「块模式」（锚多次命中＝集块重复）与「单提模式」（锚
///   单次命中＝提出整段集串，按 $$$ 分组、# 分集、$ 分名址，
///   组与线路名按位对位）。
import 'package:http/http.dart' as http;

import 'package:ds_player/services/legado/legado_gbk.dart';
import 'package:ds_player/utils/json_utils.dart';

import 'xbpq_rule.dart';

/// 取页接缝（单测/离线模拟注入假实现；生产走 http）。
typedef XbpqFetcher = Future<String> Function(
  String url,
  Map<String, String> headers,
);

/// 列表条目（id＝详情取页目标：详情页绝对地址或 API 详情地址）。
class XbpqItem {
  const XbpqItem({
    required this.id,
    required this.title,
    required this.pic,
    required this.remark,
  });

  final String id;
  final String title;
  final String pic;
  final String remark;
}

/// 一集（名$址 的两半）。
class XbpqEpisode {
  const XbpqEpisode({required this.name, required this.url});
  final String name;
  final String url;
}

/// 一条播放线路。
class XbpqLine {
  const XbpqLine({required this.name, required this.episodes});
  final String name;
  final List<XbpqEpisode> episodes;
}

/// 详情中性结果（字段与 T4Vod 一一可映射）。
class XbpqDetail {
  const XbpqDetail({
    required this.id,
    required this.title,
    required this.pic,
    required this.year,
    required this.area,
    required this.typeName,
    required this.remarks,
    required this.director,
    required this.actor,
    required this.content,
    required this.lines,
  });

  final String id;
  final String title;
  final String pic;
  final String year;
  final String area;
  final String typeName;
  final String remarks;
  final String director;
  final String actor;
  final String content;
  final List<XbpqLine> lines;
}

/// 播放取流结果：needsParse=true 表示只拿到播放页地址，
/// 交壳内解析/嗅探链继续（PlayResolver 的 parse=1 形态）。
class XbpqPlayResult {
  const XbpqPlayResult({required this.url, required this.needsParse});
  final String url;
  final bool needsParse;
}

class XbpqContentClient {
  XbpqContentClient(this.rule, {XbpqFetcher? fetcher, http.Client? httpClient})
    : _fetcher = fetcher,
      _httpClient = httpClient;

  final XbpqRule rule;
  final XbpqFetcher? _fetcher;
  final http.Client? _httpClient;

  static const _mobileUa =
      'Mozilla/5.0 (Linux; Android 13) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 '
      'Mobile Safari/537.36';
  static const _desktopUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 '
      'Safari/537.36';

  /// 请求头组装：请求头字段三形态——预设名（手机/电脑）、UA 串、
  /// JSON 头表；Cookie 字段并入。
  Map<String, String> get headers {
    final raw = rule.headerRaw.trim();
    final out = <String, String>{};
    if (raw.isEmpty || raw == '手机') {
      out['User-Agent'] = _mobileUa;
    } else if (raw == '电脑') {
      out['User-Agent'] = _desktopUa;
    } else if (raw.startsWith('{')) {
      final decoded = JsonUtils.parse(raw);
      if (decoded is Map) {
        decoded.forEach((k, v) => out['$k'] = '$v');
      }
      out.putIfAbsent('User-Agent', () => _mobileUa);
    } else {
      out['User-Agent'] = raw;
    }
    if (rule.cookie.isNotEmpty) out['Cookie'] = rule.cookie;
    return out;
  }

  Future<String> _fetch(String url) async {
    final fetcher = _fetcher;
    if (fetcher != null) return fetcher(url, headers);
    final client = _httpClient ?? http.Client();
    final response = await client
        .get(Uri.parse(url), headers: headers)
        .timeout(const Duration(seconds: 25));
    if (response.statusCode != 200) {
      throw StateError('HTTP ${response.statusCode}');
    }
    return decodeHttpBody(
      response.bodyBytes,
      contentType: response.headers['content-type'],
    );
  }

  String _resolve(String pageUrl, String ref) => xbpqResolveUrl(pageUrl, ref);

  // ---------------------------------------------------------------------
  // 首页 / 分类
  // ---------------------------------------------------------------------

  /// 分类页地址组装（占位符口径见文件头）。
  String buildCategoryUrl(String tid, int pg, Map<String, String> ext) {
    final values = <String, String>{'cateId': tid, 'catePg': '$pg', ...ext};
    for (final group in rule.filters[tid] ?? const <XbpqFilterGroup>[]) {
      values.putIfAbsent(group.key, () => '');
    }
    final filled = rule.categoryUrl.replaceAllMapped(
      RegExp(r'\{(\w+)\}'),
      (m) => values[m.group(1)] ?? '',
    );
    return _resolve(rule.homeUrl, filled);
  }

  Future<({List<XbpqItem> items, bool hasNext})> category(
    String tid,
    int pg,
    Map<String, String> ext,
  ) async {
    final url = buildCategoryUrl(tid, pg, ext);
    final page = await _fetch(url);
    final items = _parseList(page, pageUrl: url, search: false);
    return (items: items, hasNext: items.isNotEmpty);
  }

  List<XbpqItem> _parseList(
    String page, {
    required String pageUrl,
    required bool search,
  }) {
    final arrayRule = search && rule.searchArray.isNotEmpty
        ? rule.searchArray
        : rule.listArray;
    final parsed = XbpqAnchorRule.parse(arrayRule);
    if (parsed == null) return const [];
    final titleRule = search && rule.searchTitle.isNotEmpty
        ? rule.searchTitle
        : rule.listTitle;
    final linkRule = search && rule.searchLink.isNotEmpty
        ? rule.searchLink
        : rule.listLink;
    final picRule = search && rule.searchPic.isNotEmpty
        ? rule.searchPic
        : rule.listPic;
    final remarkRule = search && rule.searchRemark.isNotEmpty
        ? rule.searchRemark
        : rule.listRemark;
    final out = <XbpqItem>[];
    for (final block in parsed.blocks(page)) {
      final link = xbpqRawField(block, linkRule);
      final title = xbpqField(block, titleRule);
      if (link.isEmpty || title.isEmpty) continue;
      out.add(
        XbpqItem(
          id: _detailTargetOf(link),
          title: title,
          pic: _resolve(pageUrl, xbpqRawField(block, picRule)),
          remark: xbpqField(block, remarkRule),
        ),
      );
    }
    return out;
  }

  /// 列表链接 → 详情取页目标：URL/路径按主页基址补全；裸数字 id
  /// 且分类url 是 MacCMS provide/vod 模板时，按 API 协议组
  /// ac=detail&ids= 地址（见文件头口径）——模板的查询参数只保留
  /// 非协议、非占位符的固定参数（ac/t/pg/wd 与一切 {占位符}
  /// 参数剥除）；其余原样补全。
  String _detailTargetOf(String link) {
    final isBareId = RegExp(r'^\d+$').hasMatch(link);
    if (!isBareId || !rule.categoryUrl.contains('ac=videolist')) {
      return _resolve(rule.homeUrl, link);
    }
    final q = rule.categoryUrl.indexOf('?');
    final path = q < 0 ? rule.categoryUrl : rule.categoryUrl.substring(0, q);
    final kept = <String>[];
    if (q >= 0) {
      for (final pair in rule.categoryUrl.substring(q + 1).split('&')) {
        if (pair.isEmpty || pair.contains('{')) continue;
        final key = pair.split('=').first;
        if (key == 'ac' || key == 't' || key == 'pg' || key == 'wd') {
          continue;
        }
        kept.add(pair);
      }
    }
    final query = [...kept, 'ac=detail', 'ids=$link'].join('&');
    return _resolve(rule.homeUrl, '$path?$query');
  }

  // ---------------------------------------------------------------------
  // 搜索
  // ---------------------------------------------------------------------

  /// 搜索地址组装（模式口径见文件头）。
  String buildSearchUrl(String wd, int pg) {
    final encoded = Uri.encodeComponent(wd);
    String fromTemplate() => _resolve(
      rule.homeUrl,
      rule.searchUrl.replaceAll('{wd}', encoded).replaceAll('{pg}', '$pg'),
    );
    if (rule.searchUrl.isNotEmpty &&
        (rule.searchMode == '1' || rule.searchMode.isEmpty)) {
      return fromTemplate();
    }
    if (rule.searchPrefix.isNotEmpty || rule.searchSuffix.isNotEmpty) {
      return '${rule.searchPrefix}$encoded${rule.searchSuffix}';
    }
    if (rule.searchUrl.isNotEmpty) return fromTemplate();
    final base = rule.homeUrl.endsWith('/') ? rule.homeUrl : '${rule.homeUrl}/';
    return '${base}index.php/vod/search/page/$pg/wd/$encoded.html';
  }

  Future<({List<XbpqItem> items, bool hasNext})> search(
    String wd,
    int pg,
  ) async {
    final url = buildSearchUrl(wd, pg);
    final page = await _fetch(url);
    final items = _parseList(page, pageUrl: url, search: true);
    return (items: items, hasNext: items.isNotEmpty);
  }

  // ---------------------------------------------------------------------
  // 详情
  // ---------------------------------------------------------------------

  Future<XbpqDetail> detail(String target) async {
    final page = await _fetch(target);
    return XbpqDetail(
      id: target,
      title: xbpqField(
        page,
        rule.detailName.isNotEmpty ? rule.detailName : rule.listTitle,
      ),
      pic: _resolve(
        target,
        xbpqRawField(
          page,
          rule.detailPic.isNotEmpty ? rule.detailPic : rule.listPic,
        ),
      ),
      year: xbpqField(page, rule.detailYear),
      area: xbpqField(page, rule.detailArea),
      typeName: xbpqField(page, rule.detailType),
      remarks: xbpqField(page, rule.detailRemarks),
      director: xbpqField(page, rule.detailDirector),
      actor: xbpqField(page, rule.detailActor),
      content: xbpqField(page, rule.detailContent),
      lines: _parseLines(page, target),
    );
  }

  List<XbpqLine> _parseLines(String page, String pageUrl) {
    // 线路数组在场：逐线块取线名与集表。
    final fromArray = XbpqAnchorRule.parse(rule.playFromArray);
    if (fromArray != null) {
      final lines = <XbpqLine>[];
      for (final block in fromArray.blocks(page)) {
        final name = rule.playFrom.contains('&&')
            ? xbpqField(block, rule.playFrom)
            : (rule.playFrom.isNotEmpty ? rule.playFrom : rule.name);
        final episodes = _episodesOf(_episodeGroups(block, pageUrl));
        if (episodes.isNotEmpty) {
          lines.add(XbpqLine(name: name, episodes: episodes));
        }
      }
      if (lines.isNotEmpty) return lines;
    }
    // 无线路数组：整页一域。线路名先定——提取型（vod_play_from
    // 的 $$$ 名串）或固定名。
    var lineNames = <String>[];
    if (rule.playFrom.contains('&&')) {
      final raw =
          XbpqAnchorRule.parse(rule.playFrom)?.extractFirst(page).trim() ?? '';
      if (raw.isNotEmpty) {
        lineNames = [
          for (final n in raw.split(r'$$$'))
            if (n.trim().isNotEmpty) xbpqStripTags(n),
        ];
      }
    } else if (rule.playFrom.isNotEmpty) {
      lineNames = [rule.playFrom];
    }
    final groups = _episodeGroups(page, pageUrl);
    if (groups.isEmpty) return const [];
    if (groups.length == 1) {
      return [
        XbpqLine(
          name: lineNames.isNotEmpty ? lineNames.first : rule.name,
          episodes: groups.single,
        ),
      ];
    }
    // 多组与线路名对位：单提锚吃掉首个 $$$ 分隔时组数恰比名数
    // 少一（整体后移一位）；相等时逐一对位；对不上时多余组按
    // 「线路N」命名，不丢集。
    final offset = lineNames.length == groups.length + 1 ? 1 : 0;
    return [
      for (var i = 0; i < groups.length; i++)
        XbpqLine(
          name: i + offset < lineNames.length
              ? lineNames[i + offset]
              : '线路${i + 1}',
          episodes: groups[i],
        ),
    ];
  }

  static List<XbpqEpisode> _episodesOf(List<List<XbpqEpisode>> groups) => [
    for (final g in groups) ...g,
  ];

  /// 集表提取：返回「组」列（单提模式按 $$$ 分组；块模式恒一
  /// 组）。过滤词在此统一执行（命中即弃，广告/跳转集）。
  List<List<XbpqEpisode>> _episodeGroups(String region, String pageUrl) {
    var groups = _groupsFromArrayRule(region, pageUrl);
    // 播放列表（集块规则）在场且播放数组没出集时补一手切块
    // （只有播放列表、无播放数组的规则形态，如欲含春类）。
    if (groups.isEmpty && rule.playList.isNotEmpty) {
      final listRule = XbpqAnchorRule.parse(rule.playList);
      if (listRule != null) {
        final episodes = <XbpqEpisode>[];
        for (final block in listRule.blocks(region)) {
          episodes.addAll(_episodeFromBlock(block, pageUrl));
        }
        if (episodes.isNotEmpty) groups = [episodes];
      }
    }
    final filter = rule.playFilter.trim();
    if (filter.isNotEmpty) {
      groups = [
        for (final g in groups)
          g.where((e) => !e.url.contains(filter)).toList(),
      ]..removeWhere((g) => g.isEmpty);
    }
    return groups;
  }

  /// 播放数组路径的组提取（规则缺失/截空回空列）。
  List<List<XbpqEpisode>> _groupsFromArrayRule(String region, String pageUrl) {
    final arrayRule = XbpqAnchorRule.parse(rule.playArray);
    if (arrayRule == null) return const [];
    List<List<XbpqEpisode>> groups;
    if (arrayRule.countStarts(region) >= 2) {
      // 块模式：锚多次命中，每块一集。
      final episodes = <XbpqEpisode>[];
      for (final block in arrayRule.blocks(region)) {
        episodes.addAll(_episodeFromBlock(block, pageUrl));
      }
      groups = episodes.isEmpty ? const [] : [episodes];
    } else {
      // 单提模式：锚单次命中，提出整段集串，按 $$$ 分组、
      // # 分集、$ 分名址。
      final raw = arrayRule.extractFirst(region).trim();
      if (raw.isEmpty) {
        groups = const [];
      } else {
        groups = [
          for (final group in raw.split(r'$$$'))
            if (group.trim().isNotEmpty)
              _episodesFromGroup(group.trim(), pageUrl),
        ]..removeWhere((g) => g.isEmpty);
      }
    }
    return groups;
  }

  /// 单提集串的一组（# 分集）→ 集表。
  List<XbpqEpisode> _episodesFromGroup(String group, String pageUrl) {
    final out = <XbpqEpisode>[];
    for (final chunk in group.split('#')) {
      final ep = _episodeFromChunk(chunk.trim(), pageUrl, out.length);
      if (ep != null) out.add(ep);
    }
    return out;
  }

  /// 集块 → 一集：播放链接/播放标题在块内截取；链接规则缺失
  /// 或截空时，块本身不含标签碎片就用块原文作地址。
  List<XbpqEpisode> _episodeFromBlock(String block, String pageUrl) {
    var link = xbpqRawField(block, rule.playLink);
    if (link.isEmpty && !block.contains('<')) {
      link = block.trim();
    }
    if (link.isEmpty) return const [];
    final title = rule.playTitle.contains('&&')
        ? xbpqField(block, rule.playTitle)
        : rule.playTitle;
    return [
      XbpqEpisode(
        name: title.isEmpty ? '播放' : title,
        url: _resolve(pageUrl, link),
      ),
    ];
  }

  /// 集串的一段（名$址 / 纯地址）→ 一集：先按播放标题/播放
  /// 链接规则在段内截，截不到再按 $ 分隔兜底（前名后址）。
  XbpqEpisode? _episodeFromChunk(String chunk, String pageUrl, int index) {
    if (chunk.isEmpty) return null;
    var link = xbpqRawField(chunk, rule.playLink);
    var title = rule.playTitle.contains('&&')
        ? xbpqField(chunk, rule.playTitle)
        : '';
    if (link.isEmpty && chunk.contains(r'$')) {
      final sep = chunk.indexOf(r'$');
      if (title.isEmpty) title = xbpqStripTags(chunk.substring(0, sep));
      link = chunk.substring(sep + 1).trim();
    }
    if (link.isEmpty) link = chunk;
    if (title.isEmpty && !rule.playTitle.contains('&&')) {
      title = rule.playTitle;
    }
    if (title.isEmpty) title = '第${index + 1}集';
    return XbpqEpisode(name: title, url: _resolve(pageUrl, link));
  }

  // ---------------------------------------------------------------------
  // 播放取流
  // ---------------------------------------------------------------------

  static final _mediaRe = RegExp(
    r'\.(m3u8|mp4|flv|mp3|m4a|aac|mkv|ts)(\?|#|$)',
    caseSensitive: false,
  );
  static final _m3u8InPageRe = RegExp(
    r'''https?://[^\s"'<>\\]+?\.m3u8[^\s"'<>\\]*''',
  );

  /// 集地址 → 真流：直媒体地址原样直出；播放页则取页后先按
  /// 播放链接规则截、再按 m3u8 字面兜底；都落空回播放页地址
  /// 交嗅探（needsParse）。
  Future<XbpqPlayResult> play(String playUrl) async {
    if (_mediaRe.hasMatch(playUrl)) {
      return XbpqPlayResult(url: playUrl, needsParse: false);
    }
    final page = await _fetch(playUrl);
    final byRule = xbpqRawField(page, rule.playLink);
    if (byRule.isNotEmpty && _mediaRe.hasMatch(byRule)) {
      return XbpqPlayResult(url: _resolve(playUrl, byRule), needsParse: false);
    }
    final m = _m3u8InPageRe.firstMatch(page);
    if (m != null) {
      return XbpqPlayResult(url: m.group(0)!, needsParse: false);
    }
    return XbpqPlayResult(url: playUrl, needsParse: true);
  }
}
