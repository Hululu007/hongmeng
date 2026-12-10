/// legado 书源引擎客户端（多源合映 legado 批）：自凡人
/// legado_content.dart 的 LegadoContentClient 原样移植——搜索 /
/// 发现 / 详情+目录 / 正文四链的规则口径、分页上限（目录与正文
/// 各 5 轮）、挑战页判定、详情兜底（<title> / og:image）全部照
/// 现状，不扩写。与凡人的差异只有接缝：产出中性形状
/// （legado_source.dart）、网络解码走本目录 legado_gbk、JS 求值
/// 走 legado_rules 的 DS qjs 适配、JSON 走 JsonUtils。
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

import 'package:ds_player/utils/json_utils.dart';
import 'legado_gbk.dart';
import 'legado_rules.dart';
import 'legado_source.dart';

class _LegadoDoc {
  _LegadoDoc.html(String body)
      : document = html_parser.parse(body),
        json = null,
        raw = body;

  _LegadoDoc.json(this.json)
      : document = null,
        raw = JsonUtils.encode(json);

  final dom.Document? document;
  final dynamic json;
  final String raw;

  bool get isJson => json != null;
}

/// 挑战页判定：只认强标记，不区分大小写。小说正文里常见的裸“验证”
/// 二字不在内，避免误杀。（凡人原样）
bool isChallengePage(String body) {
  final lower = body.toLowerCase();
  const markers = [
    'challenges.cloudflare.com',
    'cf-challenge',
    'jschl',
    'turnstile',
    'attention required',
    'just a moment',
    '请完成安全验证',
    '人机验证',
    '验证您是人类',
    'cf_clearance',
    'ddos-guard',
  ];
  return markers.any(lower.contains);
}

class LegadoContentClient {
  LegadoContentClient(
    this.siteId,
    this.source, {
    http.Client? client,
  }) : _client = client ?? http.Client();

  final String siteId;
  final LegadoSource source;
  final http.Client _client;

  Map<String, String> get _headers {
    final raw = source.header.trim();
    if (raw.startsWith('{')) {
      try {
        final decoded = JsonUtils.parse(raw);
        if (decoded is Map) {
          return {
            for (final entry in decoded.entries)
              '${entry.key}': '${entry.value}',
          };
        }
      } catch (_) {}
    }
    return const {};
  }

  Map<String, String> get _defaultHeaders => {
        'User-Agent': 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
            'Chrome/120.0 Mobile Safari/537.36',
        ..._headers,
      };

  Future<String> _fetch(String url, {String? postBody}) async {
    final uri = Uri.parse(url);
    final response = postBody == null
        ? await _client
            .get(uri, headers: _defaultHeaders)
            .timeout(const Duration(seconds: 20))
        : await _client
            .post(
              uri,
              headers: {
                ..._defaultHeaders,
                'Content-Type': 'application/x-www-form-urlencoded',
              },
              body: postBody,
            )
            .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw StateError('HTTP ${response.statusCode}');
    }
    final body = decodeHttpBody(
      response.bodyBytes,
      contentType: response.headers['content-type'],
    );
    if (isChallengePage(body)) {
      throw StateError(
        '该源返回了验证页（浏览器挑战），引擎无法通过；建议换源或稍后重试',
      );
    }
    return body;
  }

  String _resolve(String pageUrl, String ref) {
    if (ref.isEmpty) return '';
    return legadoResolveUrl(pageUrl, ref);
  }

  Future<String> _evalField(
    String rule,
    _LegadoDoc doc,
    String pageUrl, {
    String key = '',
    int page = 1,
  }) async {
    if (rule.trim().isEmpty) return '';
    for (final alternative in legadoSplitAlternatives(rule)) {
      final candidate = alternative.trim();
      if (candidate.isEmpty) continue;
      String value = '';
      if (legadoIsJsRule(candidate)) {
        value = await legadoEvalJs(
          candidate,
          result: doc.raw,
          baseUrl: pageUrl,
          key: key,
          page: page,
          jsLib: source.jsLib,
        );
        if (value.isNotEmpty) return value;
        continue;
      }
      if (doc.isJson) {
        final found = legadoEvalJson(doc.json, candidate);
        value = legadoApplyRegexParts(
          legadoJsonValueToString(found),
          legadoSplitRegexParts(candidate),
        );
      } else {
        final document = doc.document!;
        value = legadoEvalCssText(document, candidate);
      }
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  Future<List<dynamic>> _evalListField(
    String rule,
    _LegadoDoc doc,
    String pageUrl, {
    String key = '',
    int page = 1,
  }) async {
    if (rule.trim().isEmpty) return const [];
    for (final alternative in legadoSplitAlternatives(rule)) {
      final candidate = alternative.trim();
      if (candidate.isEmpty) continue;
      if (legadoIsJsRule(candidate)) {
        final value = await legadoEvalJs(
          candidate,
          result: doc.raw,
          baseUrl: pageUrl,
          key: key,
          page: page,
          jsLib: source.jsLib,
        );
        if (value.isEmpty) continue;
        try {
          final decoded = JsonUtils.parse(value);
          if (decoded is List) return decoded;
          if (decoded is Map) return [decoded];
        } catch (_) {}
        return [value];
      }
      if (doc.isJson) {
        final found = legadoEvalJson(doc.json, candidate);
        if (found is List && found.isNotEmpty) return found;
        if (found != null) return [found];
        continue;
      }
      final nodes = legadoEvalCssList(doc.document!, candidate);
      if (nodes.isNotEmpty) return nodes;
    }
    return const [];
  }

  _LegadoDoc _docOf(String body) {
    final trimmed = body.trimLeft();
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      try {
        final decoded = JsonUtils.parse(body);
        if (decoded is Map || decoded is List) {
          return _LegadoDoc.json(decoded);
        }
      } catch (_) {}
    }
    return _LegadoDoc.html(body);
  }

  Future<String> _fieldOnNode(
    String rule,
    dynamic node,
    String pageUrl,
  ) async {
    if (rule.trim().isEmpty) return '';
    for (final alternative in legadoSplitAlternatives(rule)) {
      final candidate = alternative.trim();
      if (candidate.isEmpty) continue;
      if (legadoIsJsRule(candidate)) {
        final result = node is dom.Element
            ? node.outerHtml
            : (node is Map ? JsonUtils.encode(node) : '$node');
        final value = await legadoEvalJs(
          candidate,
          result: result,
          baseUrl: pageUrl,
          jsLib: source.jsLib,
        );
        if (value.isNotEmpty) return value;
        continue;
      }
      String value = '';
      if (node is dom.Element) {
        value = legadoEvalCssText(node, candidate);
      } else if (node is Map) {
        value = legadoJsonValueToString(legadoJsonSubValue(node, candidate));
        value = legadoApplyRegexParts(
          value,
          legadoSplitRegexParts(candidate),
        );
      } else {
        value = '$node';
      }
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  /// 发现分类 = explore 条目；无发现地址时单条「全部」。
  Future<List<LegadoCategory>> categories() async {
    final entries = source.exploreEntries;
    if (entries.isEmpty) return [const LegadoCategory('all', '全部')];
    return [
      for (final entry in entries) LegadoCategory(entry.id, entry.title),
    ];
  }

  /// 发现列表（ruleExplore）。
  Future<LegadoCatalogPage> catalog(String categoryId, int page) async {
    final entries = source.exploreEntries;
    if (entries.isEmpty) {
      return const LegadoCatalogPage(items: [], hasMore: false);
    }
    final entry = entries.firstWhere(
      (e) => e.id == categoryId,
      orElse: () => entries.first,
    );
    final listRule = source.ruleExplore['bookList'] ?? '';
    if (listRule.isEmpty) {
      throw StateError('该书源未给发现列表规则');
    }
    var exploreUrl = entry.url;
    if (legadoIsJsRule(exploreUrl)) {
      exploreUrl = await legadoEvalJs(
        exploreUrl,
        result: '',
        baseUrl: source.url,
        page: page,
        jsLib: source.jsLib,
      );
    } else {
      exploreUrl = legadoFillUrl(exploreUrl, page: page);
    }
    final url = _resolve(source.url, exploreUrl);
    final body = await _fetch(url);
    final doc = _docOf(body);
    final nodes = await _evalListField(listRule, doc, url);
    final items = <LegadoBookItem>[];
    for (final node in nodes) {
      final name =
          await _fieldOnNode(source.ruleExplore['name'] ?? '', node, url);
      final bookUrl =
          await _fieldOnNode(source.ruleExplore['bookUrl'] ?? '', node, url);
      if (bookUrl.isEmpty) continue;
      final author =
          await _fieldOnNode(source.ruleExplore['author'] ?? '', node, url);
      final cover =
          await _fieldOnNode(source.ruleExplore['coverUrl'] ?? '', node, url);
      items.add(
        LegadoBookItem(
          id: _resolve(url, bookUrl),
          title: name,
          cover: _resolve(url, cover),
          remark: author,
        ),
      );
    }
    return LegadoCatalogPage(items: items, hasMore: items.isNotEmpty);
  }

  /// 搜索（ruleSearch）：searchUrl 支持 {{key}}/{{page}} 模板、
  /// `,{...POST 后缀}` 表单 POST、@js 地址（凡人口径原样）。
  Future<List<LegadoBookItem>> search(String query) async {
    var searchUrl = source.searchUrl.trim();
    if (searchUrl.isEmpty) {
      throw StateError('该书源未给搜索地址');
    }
    String? postBody;
    final postCut = searchUrl.indexOf(',{');
    if (postCut >= 0) {
      try {
        final suffix = JsonUtils.parse(searchUrl.substring(postCut + 1));
        if (suffix is Map &&
            '${suffix['method'] ?? ''}'.toUpperCase() == 'POST') {
          postBody = '${suffix['body'] ?? ''}';
          searchUrl = searchUrl.substring(0, postCut);
        }
      } catch (_) {}
    }
    if (legadoIsJsRule(searchUrl)) {
      searchUrl = await legadoEvalJs(
        searchUrl,
        result: '',
        baseUrl: source.url,
        key: query,
        page: 1,
        jsLib: source.jsLib,
      );
    } else {
      searchUrl = legadoFillUrl(searchUrl, key: query, page: 1);
      if (postBody != null) {
        postBody = legadoFillUrl(postBody, key: query, page: 1);
      }
    }
    final url = _resolve(source.url, searchUrl);
    final body = await _fetch(url, postBody: postBody);
    final doc = _docOf(body);
    final listRule = source.ruleSearch['bookList'] ?? '';
    if (listRule.isEmpty) {
      throw StateError('该书源未给搜索列表规则');
    }
    final nodes = await _evalListField(listRule, doc, url, key: query);
    final items = <LegadoBookItem>[];
    for (final node in nodes) {
      final name =
          await _fieldOnNode(source.ruleSearch['name'] ?? '', node, url);
      final bookUrl =
          await _fieldOnNode(source.ruleSearch['bookUrl'] ?? '', node, url);
      if (bookUrl.isEmpty) continue;
      final author =
          await _fieldOnNode(source.ruleSearch['author'] ?? '', node, url);
      final cover =
          await _fieldOnNode(source.ruleSearch['coverUrl'] ?? '', node, url);
      items.add(
        LegadoBookItem(
          id: _resolve(url, bookUrl),
          title: name,
          cover: _resolve(url, cover),
          remark: author,
        ),
      );
    }
    return items;
  }

  /// 详情 + 目录（ruleBookInfo 取 tocUrl → ruleToc 逐页拉，
  /// nextTocUrl 最多 5 轮，凡人口径原样）。
  Future<LegadoBookDetail> detail(String seriesId) async {
    final bookBody = await _fetch(seriesId);
    final bookDoc = _docOf(bookBody);
    var title = await _evalField(
      source.ruleBookInfo['name'] ?? '',
      bookDoc,
      seriesId,
    );
    var cover = await _evalField(
      source.ruleBookInfo['coverUrl'] ?? '',
      bookDoc,
      seriesId,
    );
    if (title.isEmpty) {
      final titleMatch = RegExp(
        r'<title[^>]*>(.*?)</title>',
        caseSensitive: false,
        dotAll: true,
      ).firstMatch(bookBody);
      if (titleMatch != null) {
        title = legadoStripTags(titleMatch.group(1) ?? '');
      }
    }
    if (cover.isEmpty) {
      final coverMatch = RegExp(
        r'''<meta[^>]+property=["']og:image["'][^>]+content=["']([^"']+)["']''',
        caseSensitive: false,
      ).firstMatch(bookBody);
      if (coverMatch != null) {
        cover = _resolve(seriesId, coverMatch.group(1)!);
      }
    } else {
      cover = _resolve(seriesId, cover);
    }
    var tocUrl = await _evalField(
      source.ruleBookInfo['tocUrl'] ?? '',
      bookDoc,
      seriesId,
    );
    if (tocUrl.isEmpty) tocUrl = seriesId;
    tocUrl = _resolve(seriesId, tocUrl);
    final episodes = <LegadoChapter>[];
    final seenToc = <String>{};
    var tocPage = tocUrl;
    for (var round = 0; round < 5; round++) {
      if (tocPage.isEmpty || seenToc.contains(tocPage)) break;
      seenToc.add(tocPage);
      final tocBody = await _fetch(tocPage);
      final tocDoc = _docOf(tocBody);
      final listRule = source.ruleToc['chapterList'] ?? '';
      if (listRule.isEmpty) break;
      final nodes = await _evalListField(listRule, tocDoc, tocPage);
      for (final node in nodes) {
        final chapterName = await _fieldOnNode(
          source.ruleToc['chapterName'] ?? '',
          node,
          tocPage,
        );
        final chapterUrl = await _fieldOnNode(
          source.ruleToc['chapterUrl'] ?? '',
          node,
          tocPage,
        );
        if (chapterUrl.isEmpty) continue;
        episodes.add(
          LegadoChapter(
            id: _resolve(tocPage, chapterUrl),
            title: chapterName.isEmpty ? '正文' : chapterName,
          ),
        );
      }
      final next = await _evalField(
        source.ruleToc['nextTocUrl'] ?? '',
        tocDoc,
        tocPage,
      );
      if (next.isEmpty) break;
      final resolved = _resolve(tocPage, next);
      if (resolved == tocPage) break;
      tocPage = resolved;
    }
    if (episodes.isEmpty) {
      throw StateError('该书目录为空或目录规则不匹配');
    }
    return LegadoBookDetail(
      id: seriesId,
      title: title,
      cover: cover,
      chapters: episodes,
    );
  }

  /// 正文/取流（ruleContent，nextContentUrl 最多 5 轮拼接）：
  /// 按 bookSourceType 分发载荷形态（凡人口径原样）——
  /// 1 听书取首个 http 行、2 漫画拼 pics://、4 视频取首个 http 行、
  /// 3 下载型直接报错、其余（0 小说）拼 novel:// JSON 载荷。
  Future<LegadoPlayResult> playSource(LegadoChapter chapter) async {
    final contentRule = source.ruleContent['content'] ?? '';
    if (contentRule.isEmpty) {
      throw StateError('该书源未给正文规则');
    }
    final parts = <String>[];
    final seen = <String>{};
    var pageUrl = chapter.id;
    for (var round = 0; round < 5; round++) {
      if (pageUrl.isEmpty || seen.contains(pageUrl)) break;
      seen.add(pageUrl);
      final body = await _fetch(pageUrl);
      final doc = _docOf(body);
      final content = await _evalField(contentRule, doc, pageUrl);
      if (content.isNotEmpty) parts.add(content);
      final next = await _evalField(
        source.ruleContent['nextContentUrl'] ?? '',
        doc,
        pageUrl,
      );
      if (next.isEmpty) break;
      final resolved = _resolve(pageUrl, next);
      if (resolved == pageUrl || !resolved.contains('/')) break;
      pageUrl = resolved;
    }
    final text = parts.join('\n').trim();
    if (text.isEmpty) {
      throw StateError('该章节正文为空或正文规则不匹配');
    }
    final httpLines = text
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.startsWith('http'))
        .toList();
    switch (source.sourceType) {
      case 3:
        throw StateError('该源只提供下载，不支持在线阅读');
      case 1:
        if (httpLines.isEmpty) throw StateError('该章节音频地址为空');
        return LegadoPlayResult(httpLines.first);
      case 2:
        if (httpLines.isEmpty) throw StateError('该章节图片地址为空');
        return LegadoPlayResult('pics://${httpLines.join('&&')}');
      case 4:
        if (httpLines.isEmpty) throw StateError('该章节视频地址为空');
        return LegadoPlayResult(httpLines.first);
      default:
        return LegadoPlayResult(
          'novel://${JsonUtils.encode({'title': chapter.title, 'content': text})}',
        );
    }
  }
}
