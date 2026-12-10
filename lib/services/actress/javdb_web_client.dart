import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ds_player/http/app_http_client.dart';

import 'actress_models.dart';

/// JavDB 网页兜底链（多源合映规格单第八节，用户 19:23 定版：在线
/// 取数主走 1wk，JavDB 只兜底）：jar 版口径——**不用登录**、
/// javdb580 镜像轮换、网页抓取。卡片解析与演员页判定逐字沿
/// 凡人 javdb_api 的 jar 版移植段；作品详情页解析是本批按
/// JavDB 页面通行结构写的宽容多式（og:image/磁力全文扫/演员
/// 链接/剧照 tile），**未经真页面 HTML 验过**（沙箱只能拿到
/// 渲染文本、拿不到原始 HTML），见 REPORT_ACTRESS 未验清单。

/// 网页通道镜像（jar 版 WEB_MIRRORS 原文顺序）。
const javdbWebMirrors = [
  'https://javdb580.com',
  'https://javdb.com',
  'https://javdb.pw',
];

/// 演员页有效性判定（jar 版 looksLikeActorPage 逐字移植）。
bool javdbLooksLikeActorPage(String html) =>
    html.length > 2000 && html.contains('movie-list') && html.contains('/v/');

/// HTML 实体反转义（jar 版 htmlUnesc 逐字移植）。
String javdbHtmlUnescape(String raw) {
  if (!raw.contains('&')) return raw;
  return raw
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#039;', "'")
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&nbsp;', ' ');
}

/// 图片地址归一（jar 版 webAbs 逐字移植）：协议相对地址补 https。
String javdbWebAbs(String raw) {
  final text = javdbHtmlUnescape(raw).trim();
  return text.startsWith('//') ? 'https:$text' : text;
}

/// 卡片正则（jar 版 parseWebCards 逐字移植：主式带番号
/// <strong>，解不出时落宽式、番号留空）。
final _javdbCardPattern = RegExp(
  r'href="/v/([^"]+)"[^>]*class="box"[^>]*title="([^"]*)"[\s\S]{0,700}?<img[^>]*src="([^"]+)"[\s\S]{0,400}?<strong>([^<]*)</strong>',
);
final _javdbCardPatternLoose = RegExp(
  r'href="/v/([^"]+)"[^>]*class="box"[^>]*title="([^"]*)"[\s\S]{0,700}?<img[^>]*src="([^"]+)"',
);

/// 一张 JavDB 作品卡（搜索页/演员页共用）。
class JavdbWebMovie {
  const JavdbWebMovie({
    required this.id,
    required this.number,
    required this.title,
    this.thumbUrl = '',
    this.coverUrl = '',
  });

  /// 站内作品 id（/v/<id>）。
  final String id;

  /// 番号（宽式解不出时为空）。
  final String number;
  final String title;
  final String thumbUrl;
  final String coverUrl;
}

/// 列表页 HTML → 作品卡列表（jar 版 parseWebCards 逐字移植；
/// 网页卡没有日期字段，日期留空、界面按空处理）。
List<JavdbWebMovie> javdbParseCardsHtml(String html) {
  if (html.length < 100) return const [];
  final movies = <JavdbWebMovie>[];
  for (final match in _javdbCardPattern.allMatches(html)) {
    final pic = javdbWebAbs(match.group(3)!);
    movies.add(
      JavdbWebMovie(
        id: match.group(1)!,
        number: javdbHtmlUnescape(match.group(4)!),
        title: javdbHtmlUnescape(match.group(2)!),
        thumbUrl: pic,
        coverUrl: pic,
      ),
    );
  }
  if (movies.isEmpty) {
    for (final match in _javdbCardPatternLoose.allMatches(html)) {
      final pic = javdbWebAbs(match.group(3)!);
      movies.add(
        JavdbWebMovie(
          id: match.group(1)!,
          number: '',
          title: javdbHtmlUnescape(match.group(2)!),
          thumbUrl: pic,
          coverUrl: pic,
        ),
      );
    }
  }
  return movies;
}

/// JavDB 作品详情（网页路能取到的部分：封面/剧照/演员/磁力/
/// 日期/评分；没有播放线——JavDB 只做信息兜底）。
class JavdbWebDetail {
  const JavdbWebDetail({
    required this.id,
    this.number = '',
    this.title = '',
    this.coverUrl = '',
    this.stills = const [],
    this.actresses = const [],
    this.magnets = const [],
    this.dateText = '',
    this.scoreText = '',
  });

  final String id;
  final String number;
  final String title;
  final String coverUrl;
  final List<String> stills;
  final List<({String id, String name})> actresses;
  final List<ActressMagnet> magnets;
  final String dateText;
  final String scoreText;
}

String _stripTags(String html) => javdbHtmlUnescape(
  html.replaceAll(RegExp(r'<[^>]+>'), ' '),
).replaceAll(RegExp(r'\s+'), ' ').trim();

/// 作品详情页 HTML → 详情（宽容多式解析，纯函数）：
/// - 标题：h2.title 优先，退 <title> 去站点后缀；
/// - 封面：og:image 优先（JavDB 恒有），退 video-cover 图；
/// - 剧照：preview tile 的大图链接（tile-item href），退剧照区
///   img；排除与封面相同者；
/// - 演员：/actors/<id> 链接逐个收（去重、去空名）；
/// - 磁力：全文扫 magnet:?xt=urn:btih: 链接（&amp; 还原），
///   每条就近窗口（±600 字）找大小（GB/MB）与日期当附注；
/// - 日期/评分：發行日期标签就近取 YYYY-MM-DD；评分页脚
///   「X.X分, 由N人評價」原文拼。
JavdbWebDetail javdbParseDetailHtml(String html, String id) {
  var title = '';
  final h2 = RegExp(
    r'<h2[^>]*class="[^"]*title[^"]*"[^>]*>([\s\S]*?)</h2>',
  ).firstMatch(html);
  if (h2 != null) title = _stripTags(h2.group(1)!);
  if (title.isEmpty) {
    final t = RegExp(r'<title>([\s\S]*?)</title>').firstMatch(html);
    if (t != null) {
      title = javdbHtmlUnescape(t.group(1)!)
          .split('|')
          .first
          .split(' - ')
          .first
          .trim();
    }
  }
  // 番号：標籤行「番號: XXX」优先，退标题首个番号形 token。
  var number = '';
  final numMatch = RegExp(
    r'(?:番號|番号)[:：]?\s*</?[^>]*>?\s*([A-Za-z0-9][A-Za-z0-9\-]{2,})',
  ).firstMatch(html);
  if (numMatch != null) number = numMatch.group(1)!.trim();

  var cover = '';
  final og = RegExp(
    r'<meta[^>]*property="og:image"[^>]*content="([^"]+)"',
  ).firstMatch(html);
  if (og != null) cover = javdbWebAbs(og.group(1)!);
  if (cover.isEmpty) {
    final vc = RegExp(
      r'<img[^>]*class="[^"]*video-cover[^"]*"[^>]*src="([^"]+)"',
    ).firstMatch(html);
    if (vc != null) cover = javdbWebAbs(vc.group(1)!);
  }

  final stills = <String>[];
  void addStill(String url) {
    final abs = javdbWebAbs(url);
    if (abs.isEmpty || abs == cover || stills.contains(abs)) return;
    if (!abs.startsWith('http')) return;
    stills.add(abs);
  }

  for (final m in RegExp(
    r'class="tile-item"[^>]*href="([^"]+)"',
  ).allMatches(html)) {
    addStill(m.group(1)!);
  }
  for (final m in RegExp(
    r'href="([^"]+)"[^>]*class="tile-item"',
  ).allMatches(html)) {
    addStill(m.group(1)!);
  }

  final actresses = <({String id, String name})>[];
  final seenActors = <String>{};
  for (final m in RegExp(
    r'href="/actors/([A-Za-z0-9]+)"[^>]*>([^<]+)</a>',
  ).allMatches(html)) {
    final actorId = m.group(1)!;
    final name = javdbHtmlUnescape(m.group(2)!).trim();
    if (name.isEmpty || !seenActors.add(actorId)) continue;
    actresses.add((id: actorId, name: name));
  }

  final magnets = <ActressMagnet>[];
  final seenHashes = <String>{};
  for (final m in RegExp(
    r'magnet:\?xt=urn:btih:([0-9a-zA-Z]{32,40})[^\s"<>]*',
  ).allMatches(html)) {
    final hash = m.group(1)!.toLowerCase();
    if (!seenHashes.add(hash)) continue;
    var url = javdbHtmlUnescape(m.group(0)!);
    if (url.endsWith('&')) url = url.substring(0, url.length - 1);
    final start = m.start - 600 < 0 ? 0 : m.start - 600;
    final end = m.end + 600 > html.length ? html.length : m.end + 600;
    final window = _stripTags(html.substring(start, end));
    final size = RegExp(
      r'\d+(?:\.\d+)?\s*(?:GB|MB|GiB|MiB)',
      caseSensitive: false,
    ).firstMatch(window)?.group(0) ?? '';
    final date =
        RegExp(r'\d{4}-\d{2}-\d{2}').firstMatch(window)?.group(0) ?? '';
    magnets.add(
      ActressMagnet(
        url: url,
        sizeText: size,
        dateText: date,
        source: 'JavDB',
      ),
    );
  }

  var dateText = '';
  final dateMatch = RegExp(
    r'(?:發行日期|发行日期|發布日期)[\s\S]{0,120}?(\d{4}-\d{2}-\d{2})',
  ).firstMatch(html);
  if (dateMatch != null) dateText = dateMatch.group(1)!;

  var scoreText = '';
  final scoreMatch = RegExp(
    r'(\d(?:\.\d+)?)\s*分\s*[,，]?\s*由\s*(\d+)\s*人',
  ).firstMatch(html);
  if (scoreMatch != null) {
    scoreText = '${scoreMatch.group(1)}分 · ${scoreMatch.group(2)}人评价';
  }

  return JavdbWebDetail(
    id: id,
    number: number,
    title: title,
    coverUrl: cover,
    stills: stills,
    actresses: actresses,
    magnets: magnets,
    dateText: dateText,
    scoreText: scoreText,
  );
}

/// 演员页 HTML → 头像地址（宽容多式，纯函数）：优先 class 含
/// avatar 的 img（src/data-src、属性序双向），退 og:image
/// （演员页 og:image 通常就是演员照）。都解不出回空串。
/// 与详情解析同注：未经真页面 HTML 验过，式子按通行结构写。
String javdbParseActorAvatarHtml(String html) {
  for (final pattern in [
    RegExp(r'<img[^>]*class="[^"]*avatar[^"]*"[^>]*src="([^"]+)"'),
    RegExp(r'<img[^>]*src="([^"]+)"[^>]*class="[^"]*avatar[^"]*"'),
    RegExp(r'<img[^>]*class="[^"]*avatar[^"]*"[^>]*data-src="([^"]+)"'),
    RegExp(r'<img[^>]*data-src="([^"]+)"[^>]*class="[^"]*avatar[^"]*"'),
  ]) {
    final m = pattern.firstMatch(html);
    if (m != null) {
      final url = javdbWebAbs(m.group(1)!);
      if (url.startsWith('http')) return url;
    }
  }
  final og = RegExp(
    r'<meta[^>]*property="og:image"[^>]*content="([^"]+)"',
  ).firstMatch(html);
  if (og != null) {
    final url = javdbWebAbs(og.group(1)!);
    if (url.startsWith('http')) return url;
  }
  return '';
}

/// 可注入取数（测试用）：给 URL 回响应文本。
typedef JavdbWebFetch = Future<String> Function(String url);

/// JavDB 网页客户端：镜像轮换（一个镜像连不上/回拦截页就换下
/// 一个），不用登录、不带任何令牌。
class JavdbWebClient {
  JavdbWebClient({JavdbWebFetch? fetch}) : _fetch = fetch ?? _defaultFetch;

  final JavdbWebFetch _fetch;

  static Future<String> _defaultFetch(String url) async {
    final client = AppHttpClient.create(
      connectionTimeout: const Duration(seconds: 10),
    );
    try {
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36',
      );
      final response = await request.close().timeout(
        const Duration(seconds: 25),
      );
      final bytes = await response
          .fold<List<int>>(<int>[], (acc, chunk) => acc..addAll(chunk))
          .timeout(const Duration(seconds: 25));
      return utf8.decode(bytes, allowMalformed: true);
    } finally {
      client.close(force: true);
    }
  }

  /// 逐镜像取一页：抓取抛错或页面短得像拦截页（<300 字）就换
  /// 下一个镜像；全灭抛 StateError（中文，调用方按兜底无果处理）。
  Future<String> _getPage(String path) async {
    Object? lastError;
    for (final mirror in javdbWebMirrors) {
      try {
        final html = await _fetch('$mirror$path');
        if (html.length < 300) {
          lastError = StateError('页面异常');
          continue;
        }
        return html;
      } catch (e) {
        lastError = e;
      }
    }
    throw StateError('JavDB 网页暂时连不上（${lastError ?? ''}）');
  }

  /// 按番号/关键词搜作品卡。
  Future<List<JavdbWebMovie>> searchWorks(String keyword) async {
    final q = Uri.encodeQueryComponent(keyword.trim());
    final html = await _getPage('/search?q=$q&f=all');
    return javdbParseCardsHtml(html);
  }

  /// 演员页作品卡（演员 id 来自详情页 /actors/<id> 链接）。
  Future<List<JavdbWebMovie>> actorWorks(String actorId) async {
    Object? lastError;
    for (final mirror in javdbWebMirrors) {
      try {
        final html = await _fetch('$mirror/actors/$actorId');
        if (!javdbLooksLikeActorPage(html)) {
          lastError = StateError('演员页异常');
          continue;
        }
        return javdbParseCardsHtml(html);
      } catch (e) {
        lastError = e;
      }
    }
    throw StateError('JavDB 演员页暂时连不上（${lastError ?? ''}）');
  }

  /// 演员页头像（演员库头像按需补位用）：取不到/页面异常
  /// 回空串，不抛错、不编造。
  Future<String> actorAvatar(String actorId) async {
    if (actorId.isEmpty) return '';
    try {
      final html = await _getPage('/actors/$actorId');
      return javdbParseActorAvatarHtml(html);
    } catch (_) {
      return '';
    }
  }

  /// 作品详情（封面/剧照/演员/磁力/日期/评分）。
  Future<JavdbWebDetail> workDetail(String movieId) async {
    final html = await _getPage('/v/$movieId');
    return javdbParseDetailHtml(html, movieId);
  }
}
