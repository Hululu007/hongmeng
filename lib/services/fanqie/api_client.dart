import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../models/fanqie/audio_extra.dart';
import '../../models/fanqie/audio_time_track.dart';
import '../../models/fanqie/home_cell.dart';
import '../../models/fanqie/homepage_page.dart';
import '../../models/fanqie/author_profile.dart';
import '../../models/fanqie/backend_resource_url.dart';
import '../../models/fanqie/book_comment.dart';
import '../../models/fanqie/book_detail.dart';
import '../../models/fanqie/chapter_ideas.dart';
import '../../models/fanqie/channel_tab.dart';
import '../../models/fanqie/chapter_media.dart';
import '../../models/fanqie/chapter_summary.dart';
import '../../models/fanqie/comment_reply.dart';
import '../../models/fanqie/media_item.dart';
import '../../models/fanqie/media_id.dart';
import '../../models/fanqie/playlet_comment.dart';
import '../../models/fanqie/rank.dart';
import '../../models/fanqie/related_series.dart';
import '../../models/fanqie/reader_video_match.dart';
import '../../models/fanqie/category_front.dart';
import '../../models/fanqie/search_discovery.dart';
import '../../models/fanqie/series_detail.dart';
import '../../utils/json_utils.dart';
import 'app_log.dart';
import 'api_response_decoder.dart';
import 'backend_service.dart';
import 'backend_transport.dart';
import 'chapter_text_formatter.dart';
import 'request_gate.dart';

export '../../models/fanqie/homepage_page.dart';
part 'reader_video_api.dart';
part 'api_client_rich.dart';

/// API client talking to the local Rust core.
///
/// Uses the same `/api/*` bridge the web UI uses, so responses are already
/// normalized for the frontend (search tabs, chapterListWithVolume, etc.).
class ApiClient {
  ApiClient({
    http.Client? client,
    BackendTransport? transport,
    String? baseUrl,
    this._timeout = const Duration(seconds: 20),
    this._comicTimeout = const Duration(seconds: 90),
  }) : _transport =
           transport ??
           (client != null || baseUrl != null
               ? HttpBackendTransport(
                   client: client,
                   baseUrl: baseUrl ?? BackendService.instance.baseUrl,
                 )
               : BackendService.instance.transport);

  static final ApiClient instance = ApiClient();

  /// Fixed read-only library resources; credentials stay in the POST body.
  Future<Map<String, dynamic>> fanqieLibraryResource({
    required String cookie,
    required String resource,
    String? deviceId,
    int offset = 0,
    int bookType = 0,
    List<String> bookIds = const [],
    String? folderId,
  }) async {
    final response = await _get(
      '$_base/api/v1/account/fanqie/library',
      method: 'POST',
      body: Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'cookie': cookie,
            'resource': resource,
            'device_id': ?deviceId,
            'offset': offset,
            'book_type': bookType,
            'book_ids': bookIds,
            'folder_id': ?folderId,
          }),
        ),
      ),
    );
    return _decodeAsync(response);
  }

  /// Preserve the detail payload for later interpretation instead of dropping
  /// fields through the display model. This endpoint needs no account cookie.
  Future<Map<String, dynamic>> fanqieBookMetadata(String bookId) async =>
      _decodeAsync(
        await _get(
          _url('/api/v1/books/${Uri.encodeComponent(bookId)}/detail', {}),
        ),
      );

  /// Read-only upstream operation. POST keeps the temporary login cookie out
  /// of URLs; the Rust adapter only permits the fixed upstream history GET.
  Future<Map<String, dynamic>> fanqieHistoryPage({
    required String cookie,
    required int offset,
    required int lastMinReadTimestampMs,
    required bool firstLoad,
    String? deviceId,
  }) async {
    final response = await _get(
      '$_base/api/v1/account/fanqie/history',
      method: 'POST',
      body: Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'cookie': cookie,
            'offset': offset,
            'last_min_read_timestamp_ms': lastMinReadTimestampMs,
            'is_first_load': firstLoad,
            'device_id': ?deviceId,
          }),
        ),
      ),
    );
    return _decodeAsync(response);
  }

  /// Per-instance gate: coalescing must not reach across test instances, and
  /// a restarted backend service gets a fresh flight table.
  final RequestGate _gate = RequestGate();

  /// Zone key carrying the [BackendRequest] a call belongs to.
  static final Object _requestZoneKey = Object();

  /// Binds every backend request started inside [body] to [request].
  ///
  /// The binding travels in the current Zone, so existing call sites keep their
  /// signatures while the request owner (a page, a feed loader) still controls
  /// cancellation: cancelling [request] aborts the in-flight Rust dispatch and
  /// the awaiting upstream call. This is the same mechanism
  /// `http.runWithClient` uses for test clients.
  Future<T> withCancellation<T>(
    BackendRequest request,
    Future<T> Function() body,
  ) {
    if (request.isCancelled) {
      return Future<T>.error(BackendRequestAborted('请求已取消'));
    }
    return runZoned(body, zoneValues: {_requestZoneKey: request});
  }

  /// Business calls go through the Rust core by default. Tests and the Web
  /// build inject an [http.Client]/base URL and get the loopback HTTP adapter,
  /// which shares the same Rust dispatcher.
  final BackendTransport _transport;

  /// 视频 tab（短剧 feed）的 cell id，按 tab_type 缓存：官方第二段
  /// `bookmall/cell/change` 必须带这个 tab 的 cell，而它只出现在第一段的响应里。
  /// 每个 tab 一个值，几天内都不会变；取不到时按老路径走，所以缓存过期只会
  /// 退化成第一段的结果。
  final Map<int, String> _seriesCellIds = {};

  /// Raw detail payload [audioVoices] just fetched, offered to [bookDetail].
  ///
  /// The listening page resolves voices and its decorations through two
  /// callers, but both need the same `/detail` envelope in one session. Handing
  /// the payload across keeps that open to one upstream request. One-shot: the
  /// entry is consumed on use, so a later refresh always fetches again.
  ({String bookId, Map<String, dynamic> payload})? _detailHandoff;

  /// Timeout applied to every backend request. The backend runs locally, so a
  /// healthy call returns in well under this; a hung child process or a stuck
  /// upstream request must not leave a page spinning forever.
  final Duration _timeout;

  /// 影视区核心调用的超时（只给 dramaCategories/dramaCatalog/
  /// dramaDetail/dramaSearch 用，全局 [_timeout] 默认值不动）：
  /// Rust 侧各站 catalog 已压到 15 秒内回包，Dart 侧给 2~3 倍余量——
  /// 慢网下一次调用仍有真实机会拿到回包，最坏 45 秒封顶、不无限等。
  /// 页面/widget 层的 `.timeout()` 兜底必须比这里多几秒（见
  /// home_film_zone/video_page 的用法），否则 widget 的超时先盖帽，
  /// ApiClient 的预算永远跑不满。
  static const Duration dramaCategoriesTimeout = Duration(seconds: 30);
  static const Duration dramaCatalogTimeout = Duration(seconds: 45);
  static const Duration dramaDetailTimeout = Duration(seconds: 45);
  static const Duration dramaSearchTimeout = Duration(seconds: 45);

  /// 阅读区核心调用的超时（与影视区同款：Rust 侧阅读客户端单次请求
  /// 30 秒、多步取数——分类 + 目录两趟，modu18 还要先取图床——默认
  /// 20 秒预算常在第二趟没回来前就掐断，站被静默判空；给 45 秒，
  /// 与 dramaCatalogTimeout 对齐）。
  static const Duration readingCategoriesTimeout = Duration(seconds: 45);
  static const Duration readingCatalogTimeout = Duration(seconds: 45);

  // Encrypted comic chapters are downloaded and decrypted by the backend
  // before its JSON response is ready, so they need a separate finite limit.
  final Duration _comicTimeout;

  /// Base URL used to resolve backend-relative resources (`/src/...`). It is
  /// read from the transport so a backend restart cannot leave a stale port.
  String get _base => _transport.baseUrl;

  /// Base URL for resources an HTTP client will fetch.
  ///
  /// Unlike [_base] it carries the loopback capability in its path and ends in
  /// `/`, which is what lets [resolveBackendResource] re-anchor a root-relative
  /// `/src/...` under it. JSON API paths keep using [_base]: they travel over
  /// FFI, which never crosses the socket and so needs no capability.
  String get _resourceBase =>
      backendResourceBase(_transport.baseUrl, _transport.capability);

  /// Converts a backend-relative resource (`/src/foo.mp4`) into a URL the
  /// Flutter networking plugins can consume. JSON API paths stay untouched.
  String absoluteUrl(String value) {
    final raw = value.trim();
    if (raw.isEmpty) return raw;
    final parsed = Uri.tryParse(raw);
    if (parsed != null && parsed.hasScheme) {
      if ((parsed.scheme != 'http' && parsed.scheme != 'https') ||
          parsed.host.isEmpty) {
        return '';
      }
      return raw;
    }
    return resolveBackendResource(_resourceBase, raw);
  }

  /// Decodes and envelope-checks a response body.
  ///
  /// Small envelopes stay on the calling isolate — an isolate hop costs more
  /// than the decode — while large payloads move off the UI thread.
  Future<Map<String, dynamic>> _decodeAsync(http.Response r) {
    final statusCode = r.statusCode;
    final bodyBytes = r.bodyBytes;
    return decodeResponseBody(
      bodyBytes.length,
      () => _decodeEnvelope(statusCode, bodyBytes),
    );
  }

  /// Sends a request to the local backend with a timeout.
  ///
  /// [method] exists for the few bridge endpoints that are POST-only upstream
  /// (comment replies); callers still pass their arguments as query parameters,
  /// which the backend reads from the URL either way.
  ///
  /// Every call passes through [RequestGate]: identical concurrent GETs share
  /// one upstream flight, and no more than sixteen talk to the core at once.
  Future<http.Response> _get(
    String url, {
    Duration? timeout,
    String method = 'GET',
    Uint8List? body,
  }) {
    // The transport owns the deadline: cancelling drops the in-flight Rust
    // dispatch (and therefore the upstream request, its retry backoff and any
    // pending write), so a late result can never be published.
    final request = Zone.current[_requestZoneKey];
    final effectiveTimeout = timeout ?? _timeout;
    // 日志只记方法与路由模板（数值/长十六进制段打码），不记 query、参数与请求体
    // —— 隐私纪律同 PlayerLoadSample：never URLs, keys or API bodies。
    final route = '$method ${_logRoute(url)}';
    final watch = Stopwatch()..start();
    Duration? queueTime;
    final future = _gate.run(
      '$method $url ${effectiveTimeout.inMilliseconds}',
      request: request is BackendRequest ? request : null,
      share: method == 'GET' && body == null,
      timeout: effectiveTimeout,
      send: () async {
        queueTime = watch.elapsed;
        final remaining = effectiveTimeout - watch.elapsed;
        // FRB uses integer milliseconds; zero there means no deadline.
        if (remaining.inMilliseconds <= 0) {
          throw BackendRequestAborted('请求超时', timedOut: true);
        }
        // 内容链唯一主路：进程内 Rust 核心直连番茄官方（2026-11-29
        // 用户定版摘除上游远程链后，不再有任何远程分支或就绪门）。
        final response = await _transport.send(
          method,
          Uri.parse(url),
          body: body,
          timeout: remaining,
          request: request is BackendRequest ? request : null,
        );
        return http.Response.bytes(
          response.body,
          response.statusCode,
          headers: response.contentType.isEmpty
              ? const {}
              : {'content-type': response.contentType},
        );
      },
    );
    // 只观察，不改变返回语义：错误照常传播给调用方。
    future.then(
      (response) {
        watch.stop();
        AppLog.d(
          'api',
          '$route ${response.statusCode} ${watch.elapsedMilliseconds}ms '
              'queue=${queueTime?.inMilliseconds ?? 'shared'}',
        );
      },
      onError: (Object error) {
        watch.stop();
        // Transport exceptions often include a complete URL, including query
        // parameters. Keep the failure observable without logging that detail.
        AppLog.w(
          'api',
          '$route 失败 ${watch.elapsedMilliseconds}ms (${error.runtimeType}) '
              'queue=${queueTime?.inMilliseconds ?? 'waiting/shared'}',
        );
      },
    );
    return future;
  }

  static final RegExp _hexSegment = RegExp(r'^[0-9a-fA-F]+$');

  /// 从请求 URL 提取可安全记录的路由模板：丢弃 query/fragment，把纯数字段与
  /// 长十六进制段替换为 `{id}`，最多保留前 5 段。
  static String _logRoute(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return '(invalid-url)';
    final masked = uri.pathSegments
        .where((s) => s.isNotEmpty)
        .map((s) {
          final numeric = int.tryParse(s) != null;
          final hexish = s.length >= 8 && _hexSegment.hasMatch(s);
          return numeric || hexish ? '{id}' : s;
        })
        .take(5);
    return '/${masked.join('/')}';
  }

  String _url(String path, Map<String, String> query) =>
      Uri.parse(_base).resolve(path).replace(queryParameters: query).toString();

  /// Directory route for [bookId].
  ///
  /// The old `/api/directory` Web bridge is gone; `/api/v1/books/<id>/directory`
  /// reaches the same `directory` endpoint. It returns the upstream payload, so
  /// the chapter list arrives as `data.item_data_list` instead of the bridge's
  /// pre-flattened `data.data.chapterListWithVolume` - [parseDirectory] accepts
  /// both.
  String _directoryUrl(String bookId, String tab) =>
      _url('/api/v1/books/${Uri.encodeComponent(bookId)}/directory', const {});

  /// Search across content types (raw envelope).
  Future<Map<String, dynamic>> search(String query, {int page = 1}) async {
    final offset = (page > 1 ? page - 1 : 0) * 10;
    final r = await _get(
      _url('/api/v1/search', {
        'query': query,
        'offset': '$offset',
        'count': '10',
      }),
    );
    return _decodeAsync(r);
  }

  /// 番茄搜索（多 tab 分组返回）。注：凡人原件此处注释误标「书旗」，
  /// 多源合映移植时改正——本方法走的是番茄官方搜索端点。
  Future<List<SearchTab>> searchTabs(
    String query, {
    int page = 1,
    int? tabType,
    int? offset,
  }) async {
    final searchOffset = offset ?? (page > 1 ? page - 1 : 0) * 10;
    final url = _url('/api/v1/search', {
      'query': query,
      if (tabType != null) 'tab_type': '$tabType',
      'offset': '${searchOffset < 0 ? 0 : searchOffset}',
      'count': '10',
    });
    final r = await _get(url);
    final statusCode = r.statusCode;
    final bodyBytes = r.bodyBytes;
    return Isolate.run(
      () => parseSearchTabs(
        _decodeEnvelope(statusCode, bodyBytes),
        tabType: tabType,
      ),
    );
  }

  // Note: ID 识别、精确匹配与目录回退见 .agents/notes/implemented/feature/2026-09-10-id-search.md
  Future<MediaItem?> lookupMediaById(String input) async {
    final id = input.trim();
    if (!isValidMediaId(id)) {
      throw const ApiException('作品 ID 需为 1 至 20 位数字，且不能全为 0');
    }
    Exception? failure;
    StackTrace? failureStack;
    for (final endpoint in ['detail', 'directory']) {
      try {
        final response = await _get(_url('/api/v1/books/$id/$endpoint', {}));
        final status = response.statusCode;
        final bytes = response.bodyBytes;
        final item = await Isolate.run(
          () => parseMediaIdResult(_decodeEnvelope(status, bytes), id),
        );
        if (item != null) return item;
      } on Exception catch (error, stack) {
        if (error is ApiException) {
          // BOOK_NOT_EXIST_ERROR is a definitive lookup result. Requesting
          // a directory for it adds delay and can obscure it with a timeout.
          if (error.upstreamCode == 101104) break;
          if (error.statusCode == 404) continue;
        }
        failure = error;
        failureStack = stack;
      }
    }
    // An unavailable source is retryable; it must not become "no results".
    if (failure != null) Error.throwWithStackTrace(failure, failureStack!);
    return null;
  }

  /// Book detail, addressed through the v1 route.
  ///
  /// Kept as a plain envelope accessor (unlike [bookDetail], which parses a
  /// model) for callers and tests that only need the raw payload.
  Future<Map<String, dynamic>> detail(
    String bookId, {
    String tab = '小说',
  }) async {
    final r = await _get(
      _url('/api/v1/books/${Uri.encodeComponent(bookId)}/detail', const {}),
    );
    return _decodeAsync(r);
  }

  /// Book directory — returns data.data.chapterListWithVolume.
  Future<Map<String, dynamic>> directory(
    String bookId, {
    String tab = '小说',
  }) async {
    final r = await _get(_directoryUrl(bookId, tab));
    return _decodeAsync(r);
  }

  /// Directory variant that performs decode + chapter normalization in the
  /// same background isolate.
  Future<List<List<Chapter>>> directoryChapters(
    String bookId, {
    String tab = '小说',
  }) async {
    final r = await _get(_directoryUrl(bookId, tab));
    final statusCode = r.statusCode;
    final bodyBytes = r.bodyBytes;
    return Isolate.run(
      () => parseDirectory(_decodeEnvelope(statusCode, bodyBytes)),
    );
  }

  /// Chapter content route, by content type.
  ///
  /// The old `/api/content?tab=` Web bridge dispatched to a different endpoint
  /// per tab; the v1 routes are addressed directly instead.
  String _contentUrl(
    String itemId, {
    required String tab,
    String? toneId,
    String? mode,
    String? bookId,
  }) {
    final id = Uri.encodeComponent(itemId);
    return switch (tab) {
      '漫画' => _url('/api/v1/manga/$id', {'book_id': ?bookId}),
      '短剧' || '漫剧' => _url('/api/v1/videos/$id', {'mode': ?mode}),
      _ => _url('/api/v1/chapters/$id', {'tone_id': ?toneId}),
    };
  }

  Future<Map<String, dynamic>> content(
    String itemId, {
    String tab = '小说',
    String? toneId,
    String? mode,
  }) async {
    final r = await _get(
      _contentUrl(itemId, tab: tab, toneId: toneId, mode: mode),
    );
    return _decodeAsync(r);
  }

  /// Resolve the playable audio model for [itemId].
  ///
  /// A book ID is required: the `/api/content` speech bridge returns subtitles
  /// only (`speech_text`) and can never yield a playable URL (see
  /// docs/validation/native-media-api-validation-20260908.md), so silently
  /// querying it would fail with a misleading error.
  Future<AudioSource> audioSource(
    String itemId, {
    String? toneId,
    String? bookId,
  }) async {
    final trimmedBookId = bookId?.trim() ?? '';
    if (trimmedBookId.isEmpty) {
      throw ArgumentError.value(
        bookId,
        'bookId',
        'audioSource requires a book ID; the speech-text bridge does not '
            'return a playable audio URL',
      );
    }
    final selectedTone = toneId == null || toneId.trim().isEmpty
        ? '0'
        : toneId.trim();
    // The official single-chapter playback endpoint honours the requested
    // tone_id — the legacy video_model/mget bridge ignores it, which made
    // switching 智能朗读 a no-op. A pure-TTS book answers NO_THIS_TONE for
    // tone 0, so the caller falls back to the first selectable voice.
    final response = await _get(
      _url(
        '/api/v1/audio/books/${Uri.encodeComponent(trimmedBookId)}'
        '/chapters/${Uri.encodeComponent(itemId)}',
        {'tone_id': selectedTone},
      ),
    );
    final statusCode = response.statusCode;
    final bodyBytes = response.bodyBytes;
    final baseUrl = _resourceBase;
    return Isolate.run(() {
      final payload = _decodeEnvelope(statusCode, bodyBytes);
      try {
        return parsePlayinfoSource(
          payload,
          itemId: itemId,
          toneId: selectedTone,
          baseUrl: baseUrl,
        );
      } on FormatException catch (error) {
        // An upstream business error is final — do not fall through to the
        // legacy mget shape, which can never answer a playinfo payload.
        if (!error.message.contains('未获取到音频地址')) {
          throw ApiException(error.message);
        }
        return parseAudioSource(
          payload,
          itemId: itemId,
          toneId: selectedTone,
          baseUrl: baseUrl,
        );
      }
    });
  }

  /// Voice IDs come from ordinary book detail, as in the existing web player.
  /// Optional metadata failures must not prevent playing the default voice.
  Future<List<AudioVoice>> audioVoices(String bookId) async {
    try {
      final payload = await detail(bookId, tab: '小说');
      _detailHandoff = (bookId: bookId, payload: payload);
      return parseAudioVoices(payload);
    } on Exception {
      return defaultAudioVoices;
    }
  }

  // --- Rich detail metadata -------------------------------------------------
  // The endpoints below feed the redesigned detail and listening pages. All of
  // them are optional decoration: a failure must degrade to a hidden section
  // rather than an error page, so each loader is wrapped by its caller.

  /// Rich book metadata (category, word count, rating, tags, author level…).
  /// Returns an empty model when the backend has no detail record.
  Future<BookDetail> bookDetail(String bookId) async {
    final handoff = _detailHandoff;
    if (handoff != null && handoff.bookId == bookId) {
      _detailHandoff = null;
      return BookDetail.fromPayload(handoff.payload);
    }
    final response = await _get(
      _url('/api/v1/books/${Uri.encodeComponent(bookId)}/detail', {}),
    );
    final status = response.statusCode;
    final bytes = response.bodyBytes;
    return Isolate.run(
      () => BookDetail.fromPayload(_decodeEnvelope(status, bytes)),
    );
  }

  /// Book reviews plus the counters shown above them.
  Future<List<ComicImage>> comicImages(String itemId, {String? bookId}) async {
    final response = await _get(
      _contentUrl(itemId, tab: '漫画', bookId: bookId),
      timeout: _comicTimeout,
    );
    final statusCode = response.statusCode;
    final bodyBytes = response.bodyBytes;
    final baseUrl = _resourceBase;
    return Isolate.run(() {
      try {
        return parseComicImages(
          _decodeEnvelope(statusCode, bodyBytes),
          baseUrl: baseUrl,
        );
      } on FormatException catch (error) {
        throw ApiException(error.message);
      }
    });
  }

  /// Text-reader variant that combines JSON decode, nested content lookup and
  /// HTML cleanup in one background-isolate pass.
  Future<String> contentText(
    String itemId, {
    String tab = '小说',
    Duration? timeout,
  }) async {
    final r = await _get(_contentUrl(itemId, tab: tab), timeout: timeout);
    final statusCode = r.statusCode;
    final bodyBytes = r.bodyBytes;
    return Isolate.run(() {
      final payload = _decodeEnvelope(statusCode, bodyBytes);
      return _extractChapterText(payload);
    });
  }

  // Note: 图文接口的解密标记与旧缓存升级见
  // .agents/notes/implemented/bug-fix/2026-09-10-reader-illustrations.md
  Future<ChapterContent> chapterContent(String itemId) async {
    final stopwatch = Stopwatch()..start();
    try {
      final response = await _get(
        _url('/api/v1/chapters/${Uri.encodeComponent(itemId)}/novel', {}),
      );
      final status = response.statusCode;
      final bytes = response.bodyBytes;
      final baseUrl = _resourceBase;
      return await Isolate.run(() {
        final payload = _decodeEnvelope(status, bytes);
        final data = payload['data'];
        // Older backends return code=0 with ciphertext still in content.
        // Only consume a chapter the backend explicitly decrypted successfully.
        if (data is! Map ||
            data['content_decrypted'] != true ||
            data['content'] is! String) {
          throw const ApiException('图文正文尚未解密');
        }
        final content = parseChapterContent(
          data['content'] as String,
          baseUrl: baseUrl,
        );
        if (content.isEmpty) throw const ApiException('正文为空');
        return content;
      });
    } on Exception {
      // Keep text available if the illustrated source is temporarily down.
      // The cache records this as incomplete, allowing a later visit to retry.
      // A slow illustrated answer must not stack a second full timeout on top:
      // the fallback inherits the remaining budget (floored so a fast failure
      // still gets a real attempt), keeping the worst case near one timeout
      // instead of two.
      final remaining = _timeout - stopwatch.elapsed;
      final text = await contentText(
        itemId,
        timeout: remaining > const Duration(seconds: 5)
            ? remaining
            : const Duration(seconds: 5),
      );
      if (text.trim().isEmpty) throw const ApiException('正文为空');
      return ChapterContent.fromPlainText(text);
    }
  }

  /// Real homepage recommendations (the Flutter home page previously used a
  /// search for the literal word "推荐", which is not a recommendation API).
  ///
  /// [sessionId] must be echoed back when paging a tab (e.g. tab_type=8 看剧):
  /// the upstream binds the session to the device that opened it, and the
  /// backend pins that device across pages so pagination does not 101116.
  Future<Map<String, dynamic>> homepageRecommend({
    int tabType = 2,
    int offset = 0,
    String? sessionId,
    int? tabIndex,
    int? lastTabIndex,
  }) async {
    final r = await _get(
      _homepageUrl(
        tabType,
        offset,
        sessionId,
        tabIndex: tabIndex,
        lastTabIndex: lastTabIndex,
      ),
    );
    return _decodeAsync(r);
  }

  /// Homepage variant that combines envelope decoding, recursive card
  /// extraction and cursor scanning in a single isolate hop.
  ///
  /// 官方短剧 feed 是**两段**：`/reading/bookapi/bookmall/tab` 只给出这个 tab 的
  /// cell（`cell_id_str`）和 session，视频流本身由
  /// `/reading/bookapi/bookmall/cell/change` 返回
  /// （`com/dragon/read/shortvideo/common/c.java`）。所以视频 tab 在第一段之后
  /// 追加第二段；第二段拿不到就退回第一段的结果，老后端没有第二段时行为不变。
  ///
  /// cell 只从两处取：`data` 顶层的 `cell_id_str`（官方第一段直接给的 feed
  /// cell），或所要 tab 自己的 `cell_data` 里的 `cell_id_str`。绝不从别的
  /// tab 的 cell 里取——别的 tab 的 cell 是书 cell（2026-11-07 实测：上游
  /// 只回推荐/男生/女生三个书 tab，第一段的第一个 cell 是推荐区书 cell
  /// 7156181637888212999），拿它去换视频流只会回 0 条视频。
  ///
  /// 视频 tab 在响应里根本没有、第一段又没有卡片时，不再回空白页假装没内容，
  /// 而是如实抛错，让页面显示重试。
  Future<HomepagePage> homepagePage({
    int tabType = 2,
    int offset = 0,
    String? sessionId,
    int? tabIndex,
    int? lastTabIndex,
  }) async {
    // 新链路（2026-11-08）：短剧 tab 先走 Rust 核心的 plan→cell/change
    // 合并路由（/api/v1/recommend/fanqie-feed）——plan 匿名取排行榜视频
    // cell，再按 App 首页面形状打 cell/change；change 为空时核心直接回
    // plan 自带的首屏 10 条。拿到就直接用，不再走 tab/v 老路；拿不到
    // 才落回老路（老路末尾仍是诚实报错，不出空白页）。offset==0 时不带
    // 旧 cell，强制 plan 重新开种子；翻页才带缓存的 cell 继续换流。
    if (_seriesFlowTabs.contains(tabType)) {
      final fanqie = await _fanqieFeedPage(
        tabType: tabType,
        offset: offset,
        cellId: offset == 0 ? null : _seriesCellIds[tabType],
        sessionId: offset == 0 ? null : sessionId,
      );
      if (fanqie != null) return fanqie;
    }
    // 翻页时第一段只是用来开 cell 的：它的游标和视频流不是一回事，而且把第二段
    // 的 session 再传给 tab 接口会被上游拒掉（客户端表现为 SERVICE_ERROR）。所以
    // 已经知道 cell 的翻页直接打第二段。
    final cachedCellId = _seriesCellIds[tabType];
    if (offset > 0 &&
        cachedCellId != null &&
        cachedCellId.isNotEmpty &&
        _seriesFlowTabs.contains(tabType)) {
      final flow = await _seriesFlowPage(
        tabType: tabType,
        cellId: cachedCellId,
        offset: offset,
        sessionId: sessionId,
      );
      if (flow != null) return flow;
    }
    final r = await _get(
      _homepageUrl(
        tabType,
        offset,
        sessionId,
        tabIndex: tabIndex,
        lastTabIndex: lastTabIndex,
      ),
      // 视频流第一段实测 9~28 秒才回，20 秒默认死线没等到就掐断；
      // 只给视频 tab 放宽到与影视区目录同款的 45 秒预算（见
      // dramaCatalogTimeout），书 tab 不动。放宽只是让请求有机会跑完，
      // 拿不到正确 cell 的结构问题由下面的 cell 归属与报错兜底。
      timeout: _seriesFlowTabs.contains(tabType) ? dramaCatalogTimeout : null,
    );
    final statusCode = r.statusCode;
    final bodyBytes = r.bodyBytes;
    final tab = await Isolate.run(() {
      final payload = _decodeEnvelope(statusCode, bodyBytes);
      int? nextOffset;
      String? nextSessionId;
      var selectedPayload = payload;
      final tabs = <HomeTabItem>[];
      var tabScoped = false;
      int? answeredTabType;
      // 所要 tab 自己的 cell（见本方法头注释）；data 顶层的 cell 另算。
      String? tabCellId;
      final data = payload['data'];
      if (data is Map) {
        // data 顶层的 cell_id_str：官方第一段直接给的 feed cell。
        final dataCellId = data['cell_id_str'];
        final topCellId = dataCellId is String && dataCellId.isNotEmpty
            ? dataCellId
            : null;
        final tabItems = data['tab_item'];
        if (tabItems is List) {
          tabScoped = true;
          selectedPayload = <String, dynamic>{};
          for (final raw in tabItems) {
            if (raw is! Map) continue;
            // 顶栏分类：官方用服务端 title 当名字、tab_type 当身份，这里照抄。
            final rawType = raw['tab_type'];
            final rawTitle = raw['title'];
            if (rawType is num && rawTitle is String && rawTitle.isNotEmpty) {
              tabs.add(HomeTabItem(type: rawType.toInt(), title: rawTitle));
            }
            if (raw['tab_type']?.toString() != '$tabType') {
              continue;
            }
            selectedPayload = Map<String, dynamic>.from(raw);
            answeredTabType = rawType is num ? rawType.toInt() : tabType;
            // 数字型 `cell_id` 在 JSON 里是 double，会被精度截断成上游认不出的值，
            // 必须取 `cell_id_str`。
            tabCellId ??= _firstStringField(raw, 'cell_id_str');
            final candidate = raw['next_offset'];
            if (candidate is num &&
                candidate.toInt() > offset &&
                (nextOffset == null || candidate.toInt() > nextOffset)) {
              nextOffset = candidate.toInt();
            }
            final candidateSession = raw['session_id'];
            if (candidateSession is String && candidateSession.isNotEmpty) {
              nextSessionId = candidateSession;
            }
          }
        }
        final items = parseMediaItems(
          selectedPayload,
          kind: tabType == 24 ? 'manju' : null,
        );
        final cells = parseHomeCells(selectedPayload);
        return (
          page: HomepagePage(
            items: items,
            cells: cells,
            tabs: tabs,
            nextOffset: nextOffset,
            sessionId: nextSessionId,
            answeredTabType: answeredTabType,
            tabScoped: tabScoped,
          ),
          // cell 归属：先取 data 顶层（老形状），再取所要 tab 自己的；
          // 别的 tab 的 cell 一律不取（书 cell 换不出视频流）。
          cellId: topCellId ?? tabCellId,
        );
      }
      final items = parseMediaItems(
        selectedPayload,
        kind: tabType == 24 ? 'manju' : null,
      );
      final cells = parseHomeCells(selectedPayload);
      return (
        page: HomepagePage(
          items: items,
          cells: cells,
          tabs: tabs,
          nextOffset: nextOffset,
          sessionId: nextSessionId,
          answeredTabType: answeredTabType,
          tabScoped: tabScoped,
        ),
        // 数字型 `cell_id` 在 JSON 里是 double，会被精度截断成上游认不出的值，
        // 必须取 `cell_id_str`。
        cellId: _firstStringField(payload, 'cell_id_str'),
      );
    });
    if (!_seriesFlowTabs.contains(tabType)) return tab.page;
    // 翻页时上面已经拿第二段试过一次（同一个参数），失败就别再打一遍。
    if (offset > 0 && cachedCellId != null && cachedCellId.isNotEmpty) {
      return tab.page;
    }
    final cellId = tab.cellId ?? _seriesCellIds[tabType];
    if (cellId == null || cellId.isEmpty) return tab.page;
    _seriesCellIds[tabType] = cellId;
    final flow = await _seriesFlowPage(
      tabType: tabType,
      cellId: cellId,
      offset: offset,
      // 第一段刚开的 session 一并带上：后端据此把第二段钉在同一台设备上
      // （上游否则回 101116）。
      sessionId: sessionId ?? tab.page.sessionId,
    );
    return flow ?? tab.page;
  }

  /// 走官方第二段（`bookmall/cell/change`）拉视频流；任何失败都返回 null，
  /// 由调用方退回第一段。
  Future<HomepagePage?> _seriesFlowPage({
    required int tabType,
    required String cellId,
    required int offset,
    String? sessionId,
  }) async {
    try {
      final url = _seriesFlowUrl(
        tabType: tabType,
        cellId: cellId,
        offset: offset,
        sessionId: sessionId,
      );
      final r = await _get(url);
      final statusCode = r.statusCode;
      final bodyBytes = r.bodyBytes;
      return await Isolate.run(() {
        final payload = _decodeEnvelope(statusCode, bodyBytes);
        final items = parseMediaItems(
          payload,
          kind: tabType == 24 ? 'manju' : 'video',
        );
        if (items.isEmpty) return null;
        final cells = parseHomeCells(payload);
        int? nextOffset;
        String? nextSessionId;
        final data = payload['data'];
        if (data is Map) {
          final candidate = data['next_offset'];
          if (candidate is num && candidate.toInt() > offset) {
            nextOffset = candidate.toInt();
          }
          final candidateSession = data['session_id'];
          if (candidateSession is String && candidateSession.isNotEmpty) {
            nextSessionId = candidateSession;
          }
        }
        return HomepagePage(
          items: items,
          cells: cells,
          nextOffset: nextOffset,
          sessionId: nextSessionId,
          // 第二段本来就是我们拿着这个分类的 `cell_id` 换来的流，归属由
          // 请求本身确定，不需要响应再声明一遍。
          answeredTabType: tabType,
          tabScoped: true,
        );
      });
    } catch (error) {
      // 第二段是可选增强：失败就退回第一段。但静默吞掉异常会让「为什么没生效」
      // 变成谜案，所以写进应用日志（设置 → 服务 → 日志 可见），不再只靠断言。
      AppLog.w('series-feed', '第二段拉取失败，已回退第一段: $error');
      return null;
    }
  }

  String _seriesFlowUrl({
    required int tabType,
    required String cellId,
    required int offset,
    String? sessionId,
  }) => _url('/api/v1/recommend/series-feed', {
    'cell_id': cellId,
    'tab_type': '$tabType',
    'client_template': '2',
    'client_req_type': '2',
    'offset': '$offset',
    // 首屏 ChangeFilter(2)，翻页 GetMore(1)：官方 `c.java` 的 q()/m() 两个分支。
    'unlimited_selector_change_type': offset > 0 ? '1' : '2',
    if (sessionId != null && sessionId.isNotEmpty) 'session_id': sessionId,
  });

  /// 走 Rust 核心新链路（plan→cell/change 合并路由）拉短剧流；任何失败
  /// 都返回 null，由调用方落回 tab/v 老路。回包与 `_seriesFlowPage` 同形：
  /// data 是 Map 时取 next_offset / session_id / cell_id_str（翻页接着用）。
  Future<HomepagePage?> _fanqieFeedPage({
    required int tabType,
    required int offset,
    String? cellId,
    String? sessionId,
  }) async {
    try {
      final r = await _get(
        _fanqieFeedUrl(
          tabType: tabType,
          offset: offset,
          cellId: cellId,
          sessionId: sessionId,
        ),
        timeout: dramaCatalogTimeout,
      );
      final statusCode = r.statusCode;
      final bodyBytes = r.bodyBytes;
      final result = await Isolate.run(() {
        final payload = _decodeEnvelope(statusCode, bodyBytes);
        // 漫剧 tab（24）沿用老路口径：kind 强制 'manju'，否则无
        // genre/tag 的卡会被算成普通 video（与 _seriesFlowPage 同款）。
        final items = parseMediaItems(
          payload,
          kind: tabType == 24 ? 'manju' : 'video',
        );
        if (items.isEmpty) return null;
        final cells = parseHomeCells(payload);
        int? nextOffset;
        String? nextSessionId;
        String? cellIdStr;
        final data = payload['data'];
        if (data is Map) {
          final candidate = data['next_offset'];
          if (candidate is num && candidate.toInt() > offset) {
            nextOffset = candidate.toInt();
          }
          final candidateSession = data['session_id'];
          if (candidateSession is String && candidateSession.isNotEmpty) {
            nextSessionId = candidateSession;
          }
          final candidateCell = data['cell_id_str'];
          if (candidateCell is String && candidateCell.isNotEmpty) {
            cellIdStr = candidateCell;
          }
        }
        return (
          page: HomepagePage(
            items: items,
            cells: cells,
            nextOffset: nextOffset,
            sessionId: nextSessionId,
            answeredTabType: tabType,
            tabScoped: true,
          ),
          cellId: cellIdStr,
        );
      });
      if (result == null) return null;
      final seedCell = result.cellId;
      if (seedCell != null && seedCell.isNotEmpty) {
        _seriesCellIds[tabType] = seedCell;
      }
      return result.page;
    } catch (error) {
      AppLog.w('fanqie-feed', '新链路拉取失败，已回落老路: $error');
      return null;
    }
  }

  String _fanqieFeedUrl({
    required int tabType,
    required int offset,
    String? cellId,
    String? sessionId,
  }) => _url('/api/v1/recommend/fanqie-feed', {
    'tab_type': '$tabType',
    'offset': '$offset',
    if (cellId != null && cellId.isNotEmpty) 'cell_id': cellId,
    if (sessionId != null && sessionId.isNotEmpty) 'session_id': sessionId,
  });

  /// 服务端频道表（F08）：官方 `GET /reading/bookapi/bookmall/tab/v`
  /// 的 `data.tab_item`（`TabDataList.tabItem`）+ `data.tab_index`
  /// （官方默认选中下标），客户端在 `m0.java:3051-3089` 把 `title` 当频道名、
  /// `tab_type` 当类型。失败/空表返回空表，由调用方回落到既有频道表。
  ///
  /// `tabType` 传当前频道的 `tab_type`；`lastTabType` 传上次选中频道的
  /// `tab_type`（官方存 SP `last_tab_type`，无值 -1），服务端用它算
  /// `tab_index` 续接用户位置。
  Future<ChannelTable> channelTabs({
    int tabType = 16,
    int lastTabType = -1,
  }) async {
    try {
      final r = await _get(
        _url('/api/v1/recommend/channels', {
          'tab_type': '$tabType',
          'last_tab_type': '$lastTabType',
        }),
      );
      final statusCode = r.statusCode;
      final bodyBytes = r.bodyBytes;
      return await Isolate.run(() {
        try {
          final payload = _decodeEnvelope(statusCode, bodyBytes);
          return ChannelTable.fromPayload(payload);
        } catch (_) {
          return ChannelTable.empty;
        }
      });
    } catch (_) {
      return ChannelTable.empty;
    }
  }

  String _homepageUrl(
    int tabType,
    int offset,
    String? sessionId, {
    int? tabIndex,
    int? lastTabIndex,
  }) => _url('/api/v1/recommend/homepage', {
    'tab_type': '$tabType',
    'offset': '$offset',
    // 上游按 `tab_index` 决定回哪个 tab 的 `cell_data`；只带 `tab_type` 时
    // 后端补 0，等于永远要推荐流的区块（「听书」会显示推荐榜）。官方请求
    // 模型里 `tabIndex`/`lastTabIndex` 都是正式字段
    // （J:rpc/model/BookstoreTabRequest.java:130,182）。
    if (tabIndex != null) 'tab_index': '$tabIndex',
    if (lastTabIndex != null) 'last_tab_index': '$lastTabIndex',
    if (sessionId != null && sessionId.isNotEmpty) 'session_id': sessionId,
  });

  /// Health check.
  Future<bool> health() async {
    try {
      final r = await _get(
        '$_base/health',
        timeout: const Duration(seconds: 3),
      );
      return r.statusCode == 200;
    } catch (_) {
      return false;
    }
  }
}
