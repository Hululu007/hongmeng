/// 首页短剧红果正路裁决器（2026-12-03 用户令「首页短剧换红果短剧取流」）。
///
/// 口径（与凡人线同日同令同做法，代码只认本树）：
/// - 短剧取流红果升正路、番茄五门阶梯降后备：会话取址先问本裁决器，
///   命中直接播红果流，未命中/故障/超时一律回 null、会话走原阶梯
///   调用一字不动——F1 首帧看门狗/F2 门级业务拒绝/F3 三分定局都在
///   阶梯及其后段，本文件零触碰。
/// - 正路形态：网页链（hongguoduanju.com，无签名）取流为主干——
///   详情只下发前 5 集 vid（v1_ 令牌或纯数字）；第 6 集起的 vid 改由
///   本树已在生产的签名详情路（/api/v1/series/{id} → Rust
///   handle_video_detail，番茄设备池签名）回包的 video_list 全集表
///   供给，取流仍走网页链 fallback-play-info。签名详情在本树 Rust
///   hongguo.rs 里只有听书业务面、没有视频取流门，本批不新写 Rust。
/// - ID 纪律：番茄与红果 series_id 逐字相同（同目录 ID），可 ID
///   直用，但直用详情的标题必须与本站标题归一后逐字对上才认；
///   对不上按名精确匹配——子串不算、同名多份只认「恰一份且集数
///   对齐」，绝不乱配。
/// - 预告片防线：`/video/public/<vid>/360p.mp4` 公开直链是 10 秒
///   预告片，它是唯一来源时判未命中、回落后备。
///
/// 未证点（如实登记）：fallback-play-info 对第 6 集起的数字 vid
/// 是否出正片，凡人线与本树均未实拉证通；未证期间该路取流失败即
/// 回 null 落后备，行为安全，但不宣称「第 6 集起走红果」成立。
library;

import 'dart:async';
import 'dart:convert' show base64Decode, utf8;

import 'package:http/http.dart' as http;

import '../../models/fanqie/episode_source.dart';
import '../../utils/json_utils.dart';
import 'api_client.dart';

/// 来源标：红果正路命中。
const String hongguoPrimaryRouteLabel = '红果正路';

/// 来源标：红果试过未命中、本集走番茄阶梯。
const String fanqieFallbackRouteLabel = '番茄后备';

const String _hongguoBase = 'https://hongguoduanju.com';

const Map<String, String> _hongguoHeaders = {
  'Referer': '$_hongguoBase/',
  'User-Agent':
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36',
};

/// 标题归一：去首尾空白、内部连续空白折成一格。两边同口径归一后
/// 逐字相等才算同名（子串不算命中，见 [dramaTitlesMatch]）。
String normalizeDramaTitle(String title) =>
    title.trim().replaceAll(RegExp(r'\s+'), ' ');

/// 两标题是否同一部剧：归一后逐字相等且非空。
bool dramaTitlesMatch(String a, String b) {
  final left = normalizeDramaTitle(a);
  final right = normalizeDramaTitle(b);
  return left.isNotEmpty && left == right;
}

/// 集数文案解析：「共100集」「全 100 集」「100集」→ 100；
/// 解析不出回 null（缺失不等于不符，裁决时按未知处理）。
int? parseDramaEpisodeCountText(String? text) {
  if (text == null) return null;
  final match = RegExp(r'(\d+)\s*集').firstMatch(text);
  if (match == null) return null;
  return int.tryParse(match.group(1)!);
}

/// 红果 vid 形态：纯数字或 v1_ 令牌（字母数字与 _-），长度有界。
bool isHongguoVid(String vid) =>
    vid.isNotEmpty &&
    vid.length <= 128 &&
    RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(vid);

/// 预告片判定：公开直链 360p 是 10 秒预告片——它当主址且没有任何
/// 其它线路时，整源判预告片、不能当正片用。
bool isHongguoTrailerOnlySource({
  required String url,
  required bool hasAlternates,
}) {
  if (hasAlternates) return false;
  return RegExp(r'/video/public/[^/]+/360p\.mp4(?:[?#].*)?$').hasMatch(url);
}

/// 红果搜索候选（一行）。
class HongguoSearchCandidate {
  const HongguoSearchCandidate({
    required this.id,
    required this.title,
    this.episodeCount,
  });

  /// 红果 series_id（纯数字）。
  final String id;

  /// 候选标题（原始文案，匹配时再归一）。
  final String title;

  /// 总集数；搜索行没给时为 null（未知不等于不符）。
  final int? episodeCount;
}

/// 同名候选裁决（纯函数）：只认标题归一后逐字相等者；双方总集数
/// 都已知且不等的那份出局；恰剩一份才认，多份对不上绝不乱配。
HongguoSearchCandidate? pickHongguoCandidate({
  required String title,
  required int totalEpisodes,
  required List<HongguoSearchCandidate> results,
}) {
  final exact = results
      .where((row) => dramaTitlesMatch(row.title, title))
      .toList();
  if (exact.isEmpty) return null;
  if (exact.length == 1) {
    final only = exact.single;
    final count = only.episodeCount;
    if (count != null && totalEpisodes > 0 && count != totalEpisodes) {
      return null;
    }
    return only;
  }
  final aligned = exact
      .where(
        (row) => row.episodeCount != null && row.episodeCount == totalEpisodes,
      )
      .toList();
  return aligned.length == 1 ? aligned.single : null;
}

/// 红果网页详情解析结果：标题、总集数与网页下发的 vid 表
/// （只有前若干集——站方 accessible 集数封顶，实测前 5 集）。
class HongguoWebDetail {
  const HongguoWebDetail({
    required this.title,
    required this.episodeCount,
    required this.vids,
  });

  final String title;
  final int episodeCount;
  final List<String> vids;
}

/// 签名详情解析结果：标题与全集 vid 表（按 vid_index 升序）。
class HongguoSignedEpisodes {
  const HongguoSignedEpisodes({required this.title, required this.vids});

  final String title;
  final List<String> vids;
}

Map<String, dynamic> _asMap(Object? value) =>
    value is Map<String, dynamic> ? value : const <String, dynamic>{};

String _stringOf(Object? value) => switch (value) {
  String text => text.trim(),
  num number => number.toString(),
  _ => '',
};

int? _intOf(Object? value) => switch (value) {
  int number => number,
  num number => number.toInt(),
  String text => int.tryParse(text.trim()),
  _ => null,
};

/// 抠页面里的 _ROUTER_DATA JSON：定位键名后从第一个 { 起做括号
/// 配平（字符串内的括号与转义要跳过），解出整表。
Map<String, dynamic>? extractHongguoRouterData(String body) {
  final anchor = body.indexOf('_ROUTER_DATA');
  if (anchor < 0) return null;
  final start = body.indexOf('{', anchor);
  if (start < 0) return null;
  var depth = 0;
  var inString = false;
  var escaped = false;
  for (var i = start; i < body.length; i++) {
    final char = body[i];
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (char == r'\') {
        escaped = true;
      } else if (char == '"') {
        inString = false;
      }
      continue;
    }
    if (char == '"') {
      inString = true;
    } else if (char == '{') {
      depth++;
    } else if (char == '}') {
      depth--;
      if (depth == 0) {
        final parsed = JsonUtils.parseMap(body.substring(start, i + 1));
        return parsed;
      }
    }
  }
  return null;
}

/// 网页详情解析：_ROUTER_DATA → loaderData.detail_page（或 detail_*
/// 节）.seriesDetail——标题（实拉证：现行回包用 series_name，
/// series_title 仅作兜底）/episode_cnt/vid_list。
/// 标题空或 vid 表空回 null；vid 逐个验形态、保序去重。
HongguoWebDetail? parseHongguoWebDetail(String body) {
  final data = extractHongguoRouterData(body);
  if (data == null) return null;
  final loader = _asMap(data['loaderData']);
  Map<String, dynamic> detail = const {};
  for (final key in ['detail_page', 'detail_layout']) {
    final section = _asMap(loader[key])['seriesDetail'];
    if (section is Map<String, dynamic>) {
      detail = section;
      break;
    }
  }
  if (detail.isEmpty) {
    for (final entry in loader.entries) {
      if (!entry.key.startsWith('detail')) continue;
      final section = _asMap(entry.value)['seriesDetail'];
      if (section is Map<String, dynamic>) {
        detail = section;
        break;
      }
    }
  }
  if (detail.isEmpty) return null;
  final title = _stringOf(
    detail['series_title'] ?? detail['series_name'] ?? detail['title'],
  );
  final rawVids = detail['vid_list'];
  if (title.isEmpty || rawVids is! List) return null;
  final vids = <String>[];
  final seen = <String>{};
  for (final raw in rawVids) {
    final vid = _stringOf(raw);
    if (isHongguoVid(vid) && seen.add(vid)) vids.add(vid);
  }
  if (vids.isEmpty) return null;
  final count =
      _intOf(detail['episode_cnt']) ??
      parseDramaEpisodeCountText(_stringOf(detail['episode_cnt_text'])) ??
      vids.length;
  return HongguoWebDetail(title: title, episodeCount: count, vids: vids);
}

/// 搜索回包解析：顶层 searchList，行可能把数据嵌在 video_data 里；
/// id 只认纯数字，标题多键兜底，集数从 episode_cnt 或右侧文案取。
List<HongguoSearchCandidate> parseHongguoSearchResults(String body) {
  final root = JsonUtils.parseMap(body);
  if (root == null) return const [];
  final list = root['searchList'];
  if (list is! List) return const [];
  final out = <HongguoSearchCandidate>[];
  final seen = <String>{};
  for (final raw in list) {
    final row = _asMap(raw);
    final nested = _asMap(row['video_data']);
    final node = nested.isNotEmpty ? nested : row;
    final id = _stringOf(node['series_id_str'] ?? node['series_id']);
    if (!RegExp(r'^\d+$').hasMatch(id) || !seen.add(id)) continue;
    final title = _stringOf(
      node['series_title'] ??
          node['series_name'] ??
          node['title'] ??
          node['name'],
    );
    if (title.isEmpty) continue;
    final count =
        _intOf(node['episode_cnt']) ??
        parseDramaEpisodeCountText(
          _stringOf(node['episode_right_text'] ?? node['episode_label']),
        );
    out.add(HongguoSearchCandidate(id: id, title: title, episodeCount: count));
  }
  return out;
}

/// 播放页地址表解析：loaderData 里 player 节的 video_player_info，
/// 按主/备键序收地址；值不是直链时试 Base64 解码再验。站方改版后
/// 该表实测恒空——空了回空表，调用方自动落下一档，不当故障。
List<String> parseHongguoPlayerAddresses(String body) {
  final data = extractHongguoRouterData(body);
  if (data == null) return const [];
  final loader = _asMap(data['loaderData']);
  Map<String, dynamic> info = const {};
  for (final entry in loader.entries) {
    if (!entry.key.startsWith('player')) continue;
    final section = _asMap(entry.value)['video_player_info'];
    if (section is Map<String, dynamic>) {
      info = section;
      break;
    }
  }
  if (info.isEmpty) return const [];
  final addresses = <String>[];
  final seen = <String>{};
  void add(Object? value) {
    if (value is String) {
      final text = value.trim();
      if (text.isEmpty) return;
      if (_isHttpMedia(text)) {
        if (seen.add(text)) addresses.add(text);
        return;
      }
      try {
        final decoded = utf8.decode(base64Decode(text));
        if (_isHttpMedia(decoded) && seen.add(decoded)) {
          addresses.add(decoded);
        }
      } catch (_) {
        // 不是 Base64 直链就跳过这一格。
      }
    } else if (value is List) {
      for (final entry in value) {
        add(entry);
      }
    }
  }

  for (final key in const [
    'main_url',
    'backup_url',
    'backup_url_1',
    'backup_url_2',
    'backup_urls',
    'url_list',
  ]) {
    add(info[key]);
  }
  return addresses;
}

/// fallback-play-info 回包解析：main_url 取正片地址。
/// 2026-12-03 实拉证：现行回包 main_url 在顶层、无 data 包裹
/// （{"main_url": ..., "url_expire": ..., "base_resp": {...}}）；
/// data 包裹形作兜底兼容。空/缺失回 null。
String? parseHongguoFallbackMainUrl(String body) {
  final payload = JsonUtils.parseMap(body);
  if (payload == null) return null;
  final data = _asMap(payload['data']);
  final mainUrl = _stringOf(payload['main_url'] ?? data['main_url']);
  return mainUrl.isEmpty ? null : mainUrl;
}

bool _isHttpMedia(String value) {
  if (!value.startsWith('http://') && !value.startsWith('https://')) {
    return false;
  }
  final lower = value.toLowerCase();
  return lower.contains('.mp4') ||
      lower.contains('.m3u8') ||
      lower.contains('/video/');
}

/// 签名详情回包解析（/api/v1/series/{id} 的原始信封）：取
/// data.video_data.video_list 全集表并做完整性校验——series 对位、
/// vid 纯数字、vid_index 恰 1..N 连续无缺无重、总集数（若给）不得
/// 大于表长；任一不过回 null，宁可落后备不拿半截表配集。
HongguoSignedEpisodes? parseSignedVideoEpisodes(
  Map<String, dynamic> payload, {
  required String seriesId,
}) {
  final data = _asMap(payload['data']);
  final videoData = _asMap(data['video_data']);
  if (videoData.isEmpty) return null;
  final owner = _stringOf(videoData['series_id_str'] ?? videoData['series_id']);
  if (owner.isNotEmpty && owner != seriesId) return null;
  final title = _stringOf(
    videoData['series_title'] ?? videoData['series_name'] ?? videoData['title'],
  );
  final rows = videoData['video_list'];
  if (rows is! List || rows.isEmpty) return null;
  final byIndex = <int, String>{};
  final seenVids = <String>{};
  for (final raw in rows) {
    final row = _asMap(raw);
    final vid = _stringOf(row['vid']);
    final index = _intOf(row['vid_index']);
    if (!RegExp(r'^\d+$').hasMatch(vid) || index == null || index < 1) {
      return null;
    }
    if (!seenVids.add(vid) || byIndex.containsKey(index)) return null;
    byIndex[index] = vid;
  }
  final count = byIndex.length;
  for (var i = 1; i <= count; i++) {
    if (!byIndex.containsKey(i)) return null;
  }
  final total = _intOf(videoData['episode_cnt']);
  if (total != null && total > count) return null;
  return HongguoSignedEpisodes(
    title: title,
    vids: [for (var i = 1; i <= count; i++) byIndex[i]!],
  );
}

/// 红果网页链客户端（无签名、匿名）：详情/搜索/取流三件。
/// 全部方法吞网络与解析故障——详情回 null、搜索回空表、取流回
/// null；正路任何一环坏掉都只是「未命中」，不许把故障抛进会话。
class HongguoWebClient {
  HongguoWebClient([http.Client? client]) : _client = client ?? http.Client();

  final http.Client _client;

  static const Duration _requestTimeout = Duration(seconds: 8);

  /// GET 详情页抠 vid 表。非 200/解析不出回 null。
  Future<HongguoWebDetail?> detail(String seriesId) async {
    try {
      final response = await _client
          .get(
            Uri.parse('$_hongguoBase/detail?series_id=$seriesId'),
            headers: _hongguoHeaders,
          )
          .timeout(_requestTimeout);
      if (response.statusCode != 200) return null;
      return parseHongguoWebDetail(response.body);
    } catch (_) {
      return null;
    }
  }

  /// GET 搜索。故障回空表。
  Future<List<HongguoSearchCandidate>> search(String query) async {
    try {
      final uri = Uri.parse(
        '$_hongguoBase/api/search/result',
      ).replace(queryParameters: {'query': query});
      final response = await _client
          .get(uri, headers: _hongguoHeaders)
          .timeout(_requestTimeout);
      if (response.statusCode != 200) return const [];
      return parseHongguoSearchResults(response.body);
    } catch (_) {
      return const [];
    }
  }

  /// 取流三档：①播放页地址表（站方改版后多半为空）②fallback-play-info
  /// 匿名取流（正路主干）③仅纯数字 vid 的 360p 公开直链（预告片，
  /// 由裁决器判 only 时回落）。三档全空回 null。
  Future<EpisodeSource?> play({
    required String vid,
    required String seriesId,
  }) async {
    final fromPlayerPage = await _playFromPlayerPage(
      vid: vid,
      seriesId: seriesId,
    );
    if (fromPlayerPage != null) return fromPlayerPage;
    final fromFallback = await _playFromFallbackInfo(vid);
    if (fromFallback != null) return fromFallback;
    if (RegExp(r'^\d+$').hasMatch(vid)) {
      return EpisodeSource(
        url: '$_hongguoBase/video/public/$vid/360p.mp4',
        variants: const [],
      );
    }
    return null;
  }

  Future<EpisodeSource?> _playFromPlayerPage({
    required String vid,
    required String seriesId,
  }) async {
    try {
      final response = await _client
          .get(
            Uri.parse('$_hongguoBase/player/$seriesId/$vid'),
            headers: _hongguoHeaders,
          )
          .timeout(_requestTimeout);
      if (response.statusCode != 200) return null;
      final addresses = parseHongguoPlayerAddresses(response.body);
      if (addresses.isEmpty) return null;
      return EpisodeSource(
        url: addresses.first,
        variants: [
          for (var i = 1; i < addresses.length; i++)
            EpisodeVariant(name: '线路${i + 1}', url: addresses[i]),
        ],
      );
    } catch (_) {
      return null;
    }
  }

  Future<EpisodeSource?> _playFromFallbackInfo(String vid) async {
    try {
      final uri = Uri.parse(
        '$_hongguoBase/api/video/protected/fallback-play-info',
      ).replace(queryParameters: {'aid': '8662'});
      final response = await _client
          .post(
            uri,
            headers: {
              ..._hongguoHeaders,
              'Referer': '$_hongguoBase/player',
              'Content-Type': 'application/json',
            },
            body: JsonUtils.encode({'item_id': vid}),
          )
          .timeout(_requestTimeout);
      if (response.statusCode != 200) return null;
      final mainUrl = parseHongguoFallbackMainUrl(response.body);
      if (mainUrl == null) return null;
      final variants = <EpisodeVariant>[];
      if (RegExp(r'^\d+$').hasMatch(vid)) {
        variants.add(
          EpisodeVariant(
            name: '360P',
            url: '$_hongguoBase/video/public/$vid/360p.mp4',
            height: 360,
          ),
        );
      }
      return EpisodeSource(url: mainUrl, variants: variants);
    } catch (_) {
      return null;
    }
  }
}

/// 按剧裁决的中间态：认下的红果剧 ID、网页详情与懒取的签名全集表。
class _SeriesResolution {
  _SeriesResolution({required this.hongguoSeriesId, required this.webDetail});

  final String hongguoSeriesId;
  final HongguoWebDetail webDetail;
  HongguoSignedEpisodes? signed;
  bool signedTried = false;
}

/// 红果取流一环（可注入假体）：入参 vid 与所属红果剧 ID，出可播源。
typedef HongguoPlayLoader =
    Future<EpisodeSource?> Function({
      required String vid,
      required String seriesId,
    });

/// 红果正路裁决器（会话级一个实例）：fetch 命中回红果源，未命中/
/// 故障/超时回 null。按剧缓存裁决（含未命中负缓存），签名详情
/// 每剧最多懒取一次；wasAttempted 记账供会话标来源。
class HongguoPrimaryResolver {
  HongguoPrimaryResolver({
    HongguoWebClient? webClient,
    Future<HongguoWebDetail?> Function(String seriesId)? webDetailLoader,
    Future<List<HongguoSearchCandidate>> Function(String query)? searchLoader,
    Future<HongguoSignedEpisodes?> Function(String seriesId)?
    signedEpisodesLoader,
    HongguoPlayLoader? playLoader,
    Duration timeout = const Duration(seconds: 20),
  }) : _webDetailLoader = webDetailLoader ?? (webClient ?? _defaultClient).detail,
       _searchLoader = searchLoader ?? (webClient ?? _defaultClient).search,
       _signedEpisodesLoader =
           signedEpisodesLoader ?? _defaultSignedEpisodesLoader,
       _playLoader = playLoader ?? (webClient ?? _defaultClient).play,
       _timeout = timeout;

  static final HongguoWebClient _defaultClient = HongguoWebClient();

  /// 缺省签名详情取数：走本树现成的 /api/v1/series/{id} 原始回包
  /// 解析 video_list（Rust 侧 DeviceSigned 已在生产跑这条路）。
  static Future<HongguoSignedEpisodes?> _defaultSignedEpisodesLoader(
    String seriesId,
  ) async {
    final payload = await ApiClient.instance.seriesRawPayload(seriesId);
    return parseSignedVideoEpisodes(payload, seriesId: seriesId);
  }

  final Future<HongguoWebDetail?> Function(String seriesId) _webDetailLoader;
  final Future<List<HongguoSearchCandidate>> Function(String query)
  _searchLoader;
  final Future<HongguoSignedEpisodes?> Function(String seriesId)
  _signedEpisodesLoader;
  final HongguoPlayLoader _playLoader;
  final Duration _timeout;

  final Map<String, _SeriesResolution?> _seriesCache = {};
  final Set<String> _attempted = {};

  /// 本剧本集是否问过正路（会话据此区分「番茄后备」与未启用）。
  bool wasAttempted(String seriesId, int episodeIndex) =>
      _attempted.contains('$seriesId#$episodeIndex');

  /// 取一集的红果正路源：参数不全直接回 null（不记账）；其余路径
  /// 全程吞错，整体 [_timeout] 封顶，超时同样回 null。
  Future<EpisodeSource?> fetch({
    required String seriesId,
    required String title,
    required int episodeIndex,
    required int totalEpisodes,
  }) async {
    if (episodeIndex < 0 || normalizeDramaTitle(title).isEmpty) return null;
    _attempted.add('$seriesId#$episodeIndex');
    try {
      return await _fetch(
        seriesId: seriesId,
        title: title,
        episodeIndex: episodeIndex,
        totalEpisodes: totalEpisodes,
      ).timeout(_timeout);
    } catch (_) {
      return null;
    }
  }

  Future<EpisodeSource?> _fetch({
    required String seriesId,
    required String title,
    required int episodeIndex,
    required int totalEpisodes,
  }) async {
    final resolution = await _resolveSeries(
      seriesId: seriesId,
      title: title,
      totalEpisodes: totalEpisodes,
    );
    if (resolution == null) return null;
    final vid = await _episodeVid(resolution, episodeIndex, title);
    if (vid == null) return null;
    return _play(vid, resolution.hongguoSeriesId);
  }

  /// 本集实际用的红果 vid：网页表内取网页 vid，界外懒取签名全集表
  /// （每剧最多一次，口径与取流完全一致）。取流与弹幕共用这一口——
  /// 弹幕的 group_id 必须是真播的那支 vid，不能拿番茄目录章 id 猜。
  Future<String?> _episodeVid(
    _SeriesResolution resolution,
    int episodeIndex,
    String title,
  ) async {
    final webVids = resolution.webDetail.vids;
    if (episodeIndex < webVids.length) return webVids[episodeIndex];
    // 网页表界外：第 6 集起靠签名详情全集表供 vid（每剧懒取一次）。
    if (!resolution.signedTried) {
      resolution.signedTried = true;
      try {
        final signed = await _signedEpisodesLoader(
          resolution.hongguoSeriesId,
        );
        if (signed != null && dramaTitlesMatch(signed.title, title)) {
          resolution.signed = signed;
        }
      } catch (_) {
        // 签名路故障只算本集未命中，负缓存 signedTried 防反复打。
      }
    }
    final signed = resolution.signed;
    if (signed != null && episodeIndex < signed.vids.length) {
      return signed.vids[episodeIndex];
    }
    return null;
  }

  /// 本剧是否被红果正路认下（供「全部季」横列与设备检测判定注入面）。
  /// 走与取流同一套裁决（按剧缓存，一剧只裁一次），吞错回 false。
  Future<bool> isHongguoSeries({
    required String seriesId,
    required String title,
    required int totalEpisodes,
  }) async {
    if (normalizeDramaTitle(title).isEmpty) return false;
    try {
      final resolution = await _resolveSeries(
        seriesId: seriesId,
        title: title,
        totalEpisodes: totalEpisodes,
      ).timeout(_timeout);
      return resolution != null;
    } catch (_) {
      return false;
    }
  }

  /// 已裁决缓存里的红果剧 ID（未裁决/未命中回 null，同步不触发裁决）。
  String? hongguoIdFor(String seriesId) =>
      _seriesCache[seriesId]?.hongguoSeriesId;

  /// 本集的红果 vid（弹幕取数用）：先裁决再按取流同口径选 vid；
  /// 未命中/故障回 null——调用方据此不挂弹幕，绝不猜 id。
  Future<String?> vidForEpisode({
    required String seriesId,
    required String title,
    required int episodeIndex,
    required int totalEpisodes,
  }) async {
    if (episodeIndex < 0 || normalizeDramaTitle(title).isEmpty) return null;
    try {
      final resolution = await _resolveSeries(
        seriesId: seriesId,
        title: title,
        totalEpisodes: totalEpisodes,
      ).timeout(_timeout);
      if (resolution == null) return null;
      return await _episodeVid(resolution, episodeIndex, title).timeout(
        _timeout,
      );
    } catch (_) {
      return null;
    }
  }

  Future<EpisodeSource?> _play(String vid, String hongguoSeriesId) async {
    final EpisodeSource? source;
    try {
      source = await _playLoader(vid: vid, seriesId: hongguoSeriesId);
    } catch (_) {
      return null;
    }
    if (source == null || source.url.isEmpty) return null;
    if (isHongguoTrailerOnlySource(
      url: source.url,
      hasAlternates: source.variants.isNotEmpty,
    )) {
      return null;
    }
    return source;
  }

  /// 认剧：ID 直用（纯数字 ID 拉网页详情、标题复核）→ 按名搜
  /// （裁决函数把关、裁出再拉详情复核标题）。裁决按剧缓存，
  /// 未命中同样缓存——一剧只裁一次。
  Future<_SeriesResolution?> _resolveSeries({
    required String seriesId,
    required String title,
    required int totalEpisodes,
  }) async {
    if (_seriesCache.containsKey(seriesId)) return _seriesCache[seriesId];
    _SeriesResolution? resolution;
    if (RegExp(r'^\d+$').hasMatch(seriesId)) {
      try {
        final detail = await _webDetailLoader(seriesId);
        if (detail != null && dramaTitlesMatch(detail.title, title)) {
          resolution = _SeriesResolution(
            hongguoSeriesId: seriesId,
            webDetail: detail,
          );
        }
      } catch (_) {
        // 直用失败不算故障，转按名搜。
      }
    }
    if (resolution == null) {
      try {
        final results = await _searchLoader(title);
        final candidate = pickHongguoCandidate(
          title: title,
          totalEpisodes: totalEpisodes,
          results: results,
        );
        if (candidate != null) {
          final detail = await _webDetailLoader(candidate.id);
          if (detail != null && dramaTitlesMatch(detail.title, title)) {
            resolution = _SeriesResolution(
              hongguoSeriesId: candidate.id,
              webDetail: detail,
            );
          }
        }
      } catch (_) {
        // 搜索/复核任一环故障都只算本剧未命中（已负缓存）。
      }
    }
    _seriesCache[seriesId] = resolution;
    return resolution;
  }
}
