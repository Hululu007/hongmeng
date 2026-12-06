part of 'api_client.dart';

/// 富详情/评论/排行/系列等装饰性端点（一期非闭环必需，随接口层一并
/// 移植备二期详情装饰与短剧详情消费；与主类同 library，私有基建共用）。
/// 已经回落到 `req_type=3` 的章节（`itemId|toneId`）。只在内存里记，
/// 进程重启后重新探测一次没有代价。
///
/// extension 不能声明实例字段，故提到库级共享；键是 `itemId|toneId`，
/// 不同书/音色互不影响。
final Set<String> _timePointFallbacks = <String>{};

extension ApiClientRich on ApiClient {
  Future<BookCommentPage> bookComments(
    String bookId, {
    int count = 10,
    int offset = 0,
  }) async {
    final response = await _get(
      _url('/api/v1/books/${Uri.encodeComponent(bookId)}/comments', {
        'count': '$count',
        'offset': '$offset',
      }),
    );
    final status = response.statusCode;
    final bytes = response.bodyBytes;
    return Isolate.run(
      () => BookCommentPage.fromPayload(_decodeEnvelope(status, bytes)),
    );
  }

  /// Companion works: the original novel and any short-drama adaptation.
  Future<List<RelatedWork>> relatedWorks(String bookId) async {
    final response = await _get(
      _url('/api/v1/books/${Uri.encodeComponent(bookId)}/related', {}),
    );
    final status = response.statusCode;
    final bytes = response.bodyBytes;
    return Isolate.run(
      () => RelatedWork.fromPayload(_decodeEnvelope(status, bytes)),
    );
  }

  /// 智能朗读 / 真人讲书 voices with their display names.
  Future<AudioToneSet> bookTones(String bookId) async {
    final response = await _get(
      _url('/api/v1/books/${Uri.encodeComponent(bookId)}/tones', {}),
    );
    final status = response.statusCode;
    final bytes = response.bodyBytes;
    return Isolate.run(
      () => AudioToneSet.fromPayload(_decodeEnvelope(status, bytes)),
    );
  }

  /// 边听边读 subtitles for one chapter.
  ///
  /// `genre` and `tone_id` are mandatory for a usable answer: the backend
  /// defaults (`genre=4`, `tone_id=99`) always return `1301008 no available
  /// speech text`, while a real tone id with `genre=1` returns the track. A
  /// book without generated speech text yields [SubtitleTrack.empty].
  Future<SubtitleTrack> chapterTimeline(
    String itemId, {
    String toneId = '1',
    int genre = 1,
  }) async {
    try {
      final response = await _get(
        _url('/api/v1/chapters/${Uri.encodeComponent(itemId)}/timeline', {
          'genre': '$genre',
          'tone_id': toneId,
        }),
      );
      final status = response.statusCode;
      final bytes = response.bodyBytes;
      return await Isolate.run(() {
        final payload = _decodeEnvelope(status, bytes);
        // "No speech text" is a normal, expected answer, not a failure.
        if (isUnavailableCode(payload['code'])) return SubtitleTrack.empty;
        return SubtitleTrack.fromPayload(payload);
      });
    } on Exception {
      return SubtitleTrack.empty;
    }
  }

  /// 听书 → 正文的同步映射（官方 AudioTimePoint）。
  ///
  /// 阅读页的朗读高亮靠它：上游按音频毫秒直出「第几段第几个字符」，客户端
  /// 不需要做句子匹配。没有生成过时间轴的书返回 [AudioTimeTrack.empty]，
  /// 这是正常应答而不是失败。
  ///
  /// [reqType] 默认 3：实测只有 3 会返回可用的偏移。1 对无 TTS 的书回
  /// `101049`，2 回 `101002`，4 虽然 `code:0` 但偏移全为 0。
  ///
  /// 真人讲书用 2 取音频时间轴；这一版上游对部分书直接拒绝（`101002
  /// NOVEL_DATA_GET_ERROR`）或给空轨。失败的那一章随即改用 3 再取一次，并
  /// 记住回落结果：同一章之后直接取 3，不反复试错。
  Future<AudioTimeTrack> chapterTimePoints(
    String bookId,
    String itemId, {
    String toneId = '0',
    int reqType = 3,
  }) async {
    if (reqType != 2) {
      return _chapterTimePoints(bookId, itemId, toneId, reqType);
    }
    final fallbackKey = '$itemId|$toneId';
    if (_timePointFallbacks.contains(fallbackKey)) {
      return _chapterTimePoints(bookId, itemId, toneId, 3);
    }
    final direct = await _chapterTimePoints(bookId, itemId, toneId, 2);
    if (direct.isNotEmpty) return direct;
    _timePointFallbacks.add(fallbackKey);
    return _chapterTimePoints(bookId, itemId, toneId, 3);
  }

  Future<AudioTimeTrack> _chapterTimePoints(
    String bookId,
    String itemId,
    String toneId,
    int reqType,
  ) async {
    try {
      final response = await _get(
        _url('/api/v1/chapters/${Uri.encodeComponent(itemId)}/timepoints', {
          'book_id': bookId,
          'tone_id': toneId,
          'req_type': '$reqType',
        }),
      );
      final status = response.statusCode;
      final bytes = response.bodyBytes;
      return await Isolate.run(() {
        final payload = _decodeEnvelope(status, bytes);
        if (isUnavailableCode(payload['code'])) return AudioTimeTrack.empty;
        return AudioTimeTrack.fromPayload(payload, audioItemId: itemId);
      });
    } on Exception {
      return AudioTimeTrack.empty;
    }
  }

  /// Chapter ideas (段评 / 章评): per-paragraph counts and comment ids.
  /// These come from the item-ideas service, not the book review list — the
  /// latter rejects the item and paragraph comment types outright. The payload
  /// carries counts and comment ids only; comment bodies need a second call
  /// through [bookReviews] with the paragraph recipe.
  Future<ChapterIdeas> chapterIdeas(
    String itemId, {
    String? itemVersion,
    int commentSource = 3,
  }) async {
    try {
      final response = await _get(
        _url('/api/v1/chapters/${Uri.encodeComponent(itemId)}/reviews', {
          'comment_source': '$commentSource',
          if (itemVersion != null && itemVersion.isNotEmpty)
            'item_version': itemVersion,
        }),
      );
      final status = response.statusCode;
      final bytes = response.bodyBytes;
      return await Isolate.run(() {
        final payload = _decodeEnvelope(status, bytes);
        if (isUnavailableIdeaCode(payload['code'])) return ChapterIdeas.empty;
        return ChapterIdeas.fromPayload(payload);
      });
    } on Exception {
      // Ideas are decoration; a failure must not break chapter loading.
      return ChapterIdeas.empty;
    }
  }

  /// Comment bodies for one paragraph.
  ///
  /// Note: `server_channel` must be **38**, not the 43 the official presenter
  /// assigns — see
  /// .agents/notes/implemented/feature/2026-09-11-reader-paragraph-bubble.md
  ///
  /// This is the official client's paragraph-comment recipe, with one field
  /// corrected against live data. 43 (the decompiled presenter's value) is
  /// accepted (`code=0`) but always answers `total=0`. Channel 39 was the first
  /// fix — it matched the idea count on the two books verified then — but on
  /// other books (e.g. 7276384138653862966, 我不是戏神) it returns `total=0`
  /// while the idea list reports 77519. Channel **38** matches the idea count
  /// on every book tested, including those two, so it is the real paragraph
  /// channel and 39 was a partial mirror.
  ///
  /// The container is the **chapter item id** while `business_param.book_id`
  /// stays the real book id. All three of `book_id`, [itemVersion] and
  /// [paraIndex] are required: the upstream rejects the request with
  /// `103001 book_id, item_version, or para_index invalid` unless each is usable.
  Future<BookCommentPage> paragraphComments(
    String bookId,
    String itemId, {
    required String itemVersion,
    required int paraIndex,
    int count = 20,
    String? cursor,
  }) async {
    // Old saved catalogues have no version. Refresh it on demand instead of
    // turning a paragraph with a nonzero bubble count into an empty page.
    var version = itemVersion.trim();
    if (version.isEmpty) {
      final volumes = await directoryChapters(bookId);
      for (final chapter in volumes.expand((volume) => volume)) {
        if (chapter.itemId == itemId) {
          version = chapter.version.trim();
          break;
        }
      }
      if (version.isEmpty) {
        throw const ApiException('章节信息暂时无法加载');
      }
    }
    final response = await _get(
      _url('/api/v1/books/${Uri.encodeComponent(bookId)}/reviews', {
        'book_id': bookId,
        'group_id': itemId,
        'group_type': '15',
        'comment_source': '2',
        'comment_type': '1',
        // 38 is the paragraph-comment channel that matches the idea count on
        // every book tested. 43 (the official presenter's value) is accepted
        // but always yields an empty list; 39 matched only some books.
        'server_channel': '38',
        'para_index': '$paraIndex',
        'item_version': version,
        'count': '$count',
        // Pagination token: the numeric `common_list_info.cursor` of the
        // previous page. Omitted on the first request so it stays byte for
        // byte identical with the verified recipe.
        if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
      }),
    );
    final status = response.statusCode;
    final bytes = response.bodyBytes;
    return Isolate.run(
      () => parseParagraphComments(_decodeEnvelope(status, bytes)),
    );
  }

  // --- Discovery: suggestions, hot search, authors, ranks ------------------

  /// Query suggestions for the text being typed. Returns an empty list on
  /// failure: the field is an aid, never a blocker to searching.
  Future<List<SearchSuggestion>> searchSuggestions(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    try {
      final response = await _get(
        _url('/api/v1/search/suggest', {'q': trimmed}),
        timeout: const Duration(seconds: 10),
      );
      final status = response.statusCode;
      final bytes = response.bodyBytes;
      return await Isolate.run(
        () => SearchSuggestion.fromPayload(_decodeEnvelope(status, bytes)),
      );
    } on Exception {
      return const [];
    }
  }

  /// The hot search board, used to fill the empty search screen.
  Future<HotSearch> hotSearch() async {
    try {
      final response = await _get(_url('/api/v1/search/hot', {}));
      final status = response.statusCode;
      final bytes = response.bodyBytes;
      return await Isolate.run(
        () => HotSearch.fromPayload(_decodeEnvelope(status, bytes)),
      );
    } on Exception {
      return HotSearch.empty;
    }
  }

  /// The category front page (left-rail channels + tiles).
  ///
  /// Returns [CategoryFront.empty] on failure: the category entry then shows
  /// its error state instead of blocking the home page.
  Future<CategoryFront> categoryFront({int tab = 1}) async {
    try {
      final response = await _get(
        _url('/api/v1/category', {'category_tab': '$tab'}),
        timeout: const Duration(seconds: 15),
      );
      final status = response.statusCode;
      final bytes = response.bodyBytes;
      return await Isolate.run(
        () => CategoryFront.fromPayload(_decodeEnvelope(status, bytes)),
      );
    } on Exception {
      return CategoryFront.empty;
    }
  }

  /// The bookstore search-bar cue words, rotated in the home search box.
  /// Returns [SearchCue.empty] on failure: the box then keeps its static hint.
  Future<SearchCue> searchCue({int tabType = 2, String tabName = ''}) async {
    try {
      final response = await _get(
        _url('/api/v1/search/cue', {
          'tab_type': '$tabType',
          if (tabName.isNotEmpty) 'tab_name': tabName,
        }),
      );
      final status = response.statusCode;
      final bytes = response.bodyBytes;
      return await Isolate.run(
        () => SearchCue.fromPayload(_decodeEnvelope(status, bytes)),
      );
    } on Exception {
      return SearchCue.empty;
    }
  }

  /// Author profile plus their catalogue. Returns [AuthorProfile.empty] on
  /// failure so the page can show a retry instead of crashing.
  Future<AuthorProfile> authorProfile(String authorId) async {
    final response = await _get(
      _url('/api/v1/authors/${Uri.encodeComponent(authorId)}', {}),
    );
    final status = response.statusCode;
    final bytes = response.bodyBytes;
    return Isolate.run(
      () => AuthorProfile.fromPayload(_decodeEnvelope(status, bytes)),
    );
  }

  /// The rank catalogue, which the upstream ships inside the novel homepage
  /// payload rather than on an endpoint of its own.
  Future<RankCatalog> rankCatalog() async {
    try {
      final response = await _get(_homepageUrl(2, 0, null));
      final status = response.statusCode;
      final bytes = response.bodyBytes;
      return await Isolate.run(
        () => RankCatalog.fromHomepagePayload(_decodeEnvelope(status, bytes)),
      );
    } on Exception {
      return RankCatalog.empty;
    }
  }

  /// One page of a rank. [algo] is the catalogue's `rank_algo`, [categoryId] its
  /// `info_id` (0 = 全部).
  Future<RankBoard> rankBoard({
    required String rankId,
    required int algo,
    int categoryId = 0,
    int offset = 0,
    int startAt = 1,
  }) async {
    final response = await _get(
      _url('/api/v1/rank/${Uri.encodeComponent(rankId)}', {
        'algo_type': '$algo',
        'rank_sub_info_id': '$categoryId',
        if (offset > 0) 'offset': '$offset',
      }),
    );
    final status = response.statusCode;
    final bytes = response.bodyBytes;
    return Isolate.run(
      () => RankCatalog.parsePage(
        _decodeEnvelope(status, bytes),
        startAt: startAt,
      ),
    );
  }

  /// Replies to one review. All three ids are required by the backend.
  ///
  /// [commentSource] 是上游的评论命名空间：书评 `501`、段评 `503`（官方 7.0.9.32
  /// 抓包）。传错空间不会报错，只会拿到空的 `reply_list` 和 `total=0`，看起来就像
  /// 这条评论没有回复。
  Future<CommentReplyPage> commentReplies(
    String bookId,
    String commentId, {
    required String groupId,
    int commentSource = 501,
    int count = 20,
  }) async {
    final response = await _get(
      _url('/api/v1/comments/${Uri.encodeComponent(commentId)}/replies', {
        'comment_id': commentId,
        'group_id': groupId,
        'book_id': bookId,
        'comment_source': '$commentSource',
        'count': '$count',
      }),
      method: 'POST',
    );
    final status = response.statusCode;
    final bytes = response.bodyBytes;
    return Isolate.run(
      () => CommentReplyPage.fromPayload(_decodeEnvelope(status, bytes)),
    );
  }

  Future<CommentReplyPage> paragraphCommentReplies(
    String bookId,
    String chapterId,
    BookComment comment,
  ) async {
    final groups = {
      if (comment.groupId.isNotEmpty) comment.groupId,
      bookId,
      if (chapterId.isNotEmpty) chapterId,
    };
    // Older lists may omit the group ID. Empty results can also mean that
    // the reply lookup received the wrong group for the comment.
    for (final group in groups) {
      final page = await commentReplies(
        bookId,
        comment.id,
        groupId: group,
        commentSource: 503,
      );
      if (page.isNotEmpty) return page;
    }
    return CommentReplyPage.empty;
  }

  /// Chapter previews for the given chapter item ids.
  Future<ChapterSummary> chapterSummaries(
    String bookId,
    List<String> itemIds,
  ) async {
    if (itemIds.isEmpty) return ChapterSummary.empty;
    try {
      final response = await _get(
        _url('/api/v1/books/${Uri.encodeComponent(bookId)}/chapters/summary', {
          'item_ids': itemIds.join(','),
        }),
      );
      final status = response.statusCode;
      final bytes = response.bodyBytes;
      return await Isolate.run(
        () => ChapterSummary.fromPayload(_decodeEnvelope(status, bytes)),
      );
    } on Exception {
      return ChapterSummary.empty;
    }
  }

  /// Resolves specific comment bodies by id.  ///
  /// The idea list returns comment ids without bodies, so this is the second
  /// hop of the chapter-ideas chain: `insert_comment_ids` asks the comment list
  /// for exactly those entries. The container stays the chapter item id, which
  /// is what the upstream expects for comments anchored to a chapter.
  Future<BookCommentPage> commentsByIds(
    String bookId,
    String itemId,
    List<String> commentIds,
  ) async {
    if (commentIds.isEmpty) return const BookCommentPage();
    final response = await _get(
      _url('/api/v1/books/${Uri.encodeComponent(bookId)}/reviews', {
        'book_id': bookId,
        'group_id': itemId,
        'insert_comment_ids': commentIds.join(','),
        'count': '${commentIds.length}',
      }),
    );
    final status = response.statusCode;
    final bytes = response.bodyBytes;
    return Isolate.run(
      () => parseParagraphComments(_decodeEnvelope(status, bytes)),
    );
  }

  /// 短剧剧评（官方 `gx1/m.java:168-181`）：`:group_id` 是剧集 id。
  ///
  /// [sort] 1=最热（「全部」）、3=最新；[tag] 是服务端筛选标签，
  /// 非空时官方同时改用最新排序。
  Future<PlayletCommentPage> playletComments(
    String seriesId, {
    int sort = UgcSort.smartHot,
    int count = 10,
    String cursor = '',
    String tag = '',
    String insertCommentIds = '',
  }) async {
    final response = await _get(
      _url('/api/v1/series/${Uri.encodeComponent(seriesId)}/comments', {
        'sort': '$sort',
        'count': '$count',
        if (cursor.isNotEmpty) 'cursor': cursor,
        if (tag.isNotEmpty) 'tag': tag,
        // 官方从热评进入时把它插进列表（`gx1/m.java:236-241`）。
        if (insertCommentIds.isNotEmpty) 'insert_comment_ids': insertCommentIds,
      }),
    );
    final status = response.statusCode;
    final bytes = response.bodyBytes;
    return Isolate.run(
      () => PlayletCommentPage.fromPayload(_decodeEnvelope(status, bytes)),
    );
  }

  /// 短剧回复读取使用 Book/NovelBookReply 参数，不能走小说段评回复接口。
  ///
  /// [refReplyId] 非空时走官方定点读：comment_source=1002，business_param
  /// 追加 `ref_reply_id`/`insert_reply_ids`（`y.java` L():1163-1203），
  /// 用于回复型热评定位到具体楼层。
  Future<CommentReplyPage> playletCommentReplies(
    String seriesId,
    String commentId, {
    int count = 5,
    String cursor = '',
    String refReplyId = '',
  }) async {
    final response = await _get(
      _url(
        '/api/v1/series/${Uri.encodeComponent(seriesId)}/comments/'
        '${Uri.encodeComponent(commentId)}/replies',
        {
          'count': '$count',
          if (cursor.isNotEmpty) 'cursor': cursor,
          if (refReplyId.isNotEmpty) 'ref_reply_id': refReplyId,
        },
      ),
    );
    final status = response.statusCode;
    final bytes = response.bodyBytes;
    return Isolate.run(
      () => CommentReplyPage.fromPayload(_decodeEnvelope(status, bytes)),
    );
  }

  /// 短剧弹幕取数（官方 `DanmakuRequestHelper.java:314-329`）。
  ///
  /// [vid] 是当前视频 id（官方把它当 path 的 group_id），[seriesId] 进
  /// `business_param.book_id`；时间单位是毫秒。
  Future<PlayletCommentPage> playletDanmaku(
    String vid, {
    required String seriesId,
    int startOffsetMs = 0,
    Duration duration = Duration.zero,
    String cursor = '',
  }) async {
    final response = await _get(
      _url('/api/v1/videos/${Uri.encodeComponent(vid)}/danmaku', {
        'series_id': seriesId,
        'start_offset_time': '$startOffsetMs',
        'playlet_item_duration': '${duration.inSeconds}',
        if (cursor.isNotEmpty) 'cursor': cursor,
      }),
    );
    final status = response.statusCode;
    final bytes = response.bodyBytes;
    return Isolate.run(
      () =>
          PlayletCommentPage.fromDanmakuPayload(_decodeEnvelope(status, bytes)),
    );
  }

  /// 官方热评 + 右栏评论计数（`a13/w.java:563-599`）。
  ///
  /// 热评与剧评共用一条列表接口，这里固定 `comment_source=4`、
  /// `comment_type=4`、`group_type=30`、`count=20`；返回
  /// `common_list_info.total` 就是右栏评论计数，列表则由 [hotOf] 在本地筛。
  ///
  /// [vid] 为空时退化成剧集 id（官方 `jVar.C()` 的书场景分支）。
  Future<PlayletCommentPage> playletHotComments(
    String seriesId, {
    String vid = '',
    int serverChannel = 17,
  }) async {
    final response = await _get(
      _url('/api/v1/series/${Uri.encodeComponent(seriesId)}/hot-comments', {
        if (vid.isNotEmpty) 'vid': vid,
        'server_channel': '$serverChannel',
      }),
    );
    final status = response.statusCode;
    final bytes = response.bodyBytes;
    return Isolate.run(
      () => PlayletCommentPage.fromPayload(_decodeEnvelope(status, bytes)),
    );
  }

  /// 发短剧评论（官方 `comment/add`，`community/.../playlet/editor/p0.java:211-256`）。
  ///
  /// [dataType] 官方由调用点给：列表页普通具评用 `Book(2)`，
  /// 快捷评星用 `FakeBook(3)`（`kr1/n.java:241`）。
  Future<void> addPlayletComment(
    String seriesId,
    String text, {
    int dataType = 2,
    int score = 0,
  }) async {
    final response = await _get(
      _url('/api/v1/series/${Uri.encodeComponent(seriesId)}/comments/add', {
        'text': text,
        'data_type': '$dataType',
        'score': '$score',
      }),
      method: 'POST',
    );
    _checkWrite(response);
  }

  /// 发弹幕（官方 `hy1/l.java:86-113`）：`group_id` 是 vid，时间毫秒。
  Future<void> addPlayletDanmaku(
    String vid, {
    required String seriesId,
    required String text,
    required int offsetMs,
  }) async {
    final response = await _get(
      _url('/api/v1/videos/${Uri.encodeComponent(vid)}/danmaku/add', {
        'text': text,
        'series_id': seriesId,
        'offset': '$offsetMs',
      }),
      method: 'POST',
    );
    _checkWrite(response);
  }

  /// 回复短剧评论（官方 `nx1/d.java:217-231`）。
  Future<void> replyPlayletComment(
    String commentId, {
    required String seriesId,
    required String text,
    String replyToReplyId = '',
    String replyToUserId = '',
  }) async {
    final response = await _get(
      _url('/api/v1/comments/${Uri.encodeComponent(commentId)}/reply', {
        'text': text,
        'series_id': seriesId,
        if (replyToReplyId.isNotEmpty) 'reply_to_reply_id': replyToReplyId,
        if (replyToUserId.isNotEmpty) 'reply_to_user_id': replyToUserId,
      }),
      method: 'POST',
    );
    _checkWrite(response);
  }

  /// 点赞/取消点赞短剧评论（官方独立 digg 接口，`social/t.java:803-831`）。
  ///
  /// [targetType] 官方 `DiggTargetType`：Comment=1 / Reply=2 / PlayletComment=5；
  /// 短剧评论该用哪个**未取证**，所以由调用方给。
  Future<void> diggPlayletComment(
    String commentId, {
    required bool liked,
    String bookId = '',
    int targetType = 1,
  }) async {
    final response = await _get(
      _url('/api/v1/comments/${Uri.encodeComponent(commentId)}/digg', {
        'liked': liked ? 'true' : 'false',
        'target_type': '$targetType',
        if (bookId.isNotEmpty) 'book_id': bookId,
      }),
      method: 'POST',
    );
    _checkWrite(response);
  }

  /// 写接口的业务码检查：HTTP 200 里也会带回业务错误，不能只看状态码。
  /// 与只读接口一致，把上游带出来的业务码放进 `upstreamCode`。
  void _checkWrite(http.Response response) {
    final status = response.statusCode;
    if (status != 200) {
      throw ApiException('写入失败', statusCode: status);
    }
    final payload = jsonDecode(utf8.decode(response.bodyBytes));
    if (payload is! Map) return;
    final code = payload['code'];
    if (code == null || code == 0 || code == 200) return;
    throw ApiException(
      '${payload['message'] ?? '写入失败'}',
      statusCode: status,
      upstreamCode: code is int ? code : int.tryParse('$code'),
    );
  }

  /// 短剧分享信息（官方 `m0.java:930-957`，`share_type=7`）。
  ///
  /// 官方的 `share_url`/`short_url`/`schema` 全部由服务端下发，客户端不下发
  /// 字面量，所以这里只回传原始 JSON 供页面取字段。
  Future<Map<String, dynamic>> playletShare(
    String seriesId, {
    String currentChapterId = '',
    String firstChapterId = '',
    String shareTimestamp = '',
    String entrance = '',
  }) async {
    final response = await _get(
      _url('/api/v1/series/${Uri.encodeComponent(seriesId)}/share', {
        if (currentChapterId.isNotEmpty) 'current_chapter_id': currentChapterId,
        if (firstChapterId.isNotEmpty) 'first_chapter_id': firstChapterId,
        if (shareTimestamp.isNotEmpty) 'share_timestamp': shareTimestamp,
        if (entrance.isNotEmpty) 'entrance': entrance,
      }),
    );
    final status = response.statusCode;
    final bytes = response.bodyBytes;
    return Isolate.run(() => _decodeEnvelope(status, bytes));
  }

  /// 复制链接的短链兜底（官方 `LinkShareItem.java:86-104` 的
  /// `GET /reading/user/share/short_url/`）。失败由调用方回落长链。
  Future<String> shareShortUrl(String target) async {
    final response = await _get(
      _url('/api/v1/share/short-url', {'target': target}),
    );
    final status = response.statusCode;
    final bytes = response.bodyBytes;
    final payload = await Isolate.run(() => _decodeEnvelope(status, bytes));
    final data = payload['data'];
    if (data is String) return data.trim();
    if (data is Map && data['short_url'] != null) {
      return '${data['short_url']}'.trim();
    }
    return '';
  }

  /// Short-drama series detail, including the cast list.
  ///
  /// The reading-API detail and directory responses carry no cast data, so the
  /// actor row needs this call. A failure yields [SeriesDetail.empty] — the row
  /// is decoration and must not break a playable series. Detail pages use
  /// [strict] to expose failures for local retry instead of rendering emptiness.
  Future<SeriesDetail> seriesDetail(
    String seriesId, {
    bool strict = false,
  }) async {
    try {
      final response = await _get(
        _url('/api/v1/series/${Uri.encodeComponent(seriesId)}', {}),
      );
      final status = response.statusCode;
      final bytes = response.bodyBytes;
      final detail = await Isolate.run(
        () => SeriesDetail.fromPayload(_decodeEnvelope(status, bytes)),
      );
      if (strict && detail.isEmpty) {
        throw const ApiException('剧集详情暂时无法加载');
      }
      return detail;
    } on Exception {
      if (strict) rethrow;
      return SeriesDetail.empty;
    }
  }

  /// Series detail, raw decoded envelope.
  ///
  /// [seriesDetail] parses the payload into display fields and drops
  /// `data.video_data.video_list`; the Hongguo primary resolver needs that
  /// full episode vid table, so this returns the envelope untouched.
  /// Failures throw (the resolver treats any failure as a miss).
  Future<Map<String, dynamic>> seriesRawPayload(String seriesId) async {
    final response = await _get(
      _url('/api/v1/series/${Uri.encodeComponent(seriesId)}', {}),
    );
    return _decodeEnvelope(response.statusCode, response.bodyBytes);
  }

  /// Pushes the app layer's validated Hongguo upstream bundle (routes +
  /// protocol constants) into the core; the core re-validates every value
  /// before anything takes effect. Throws on failure — the sync service
  /// treats any throw as "keep the last known-good configuration".
  Future<void> hongguoUpstreamSet(String configJson) async {
    final response = await _get(
      _url('/api/v1/hongguo/upstream', {}),
      method: 'POST',
      body: utf8.encode(configJson),
    );
    await _decodeAsync(response);
  }

  /// Runs one assembled Hiker driver script inside the core's embedded
  /// QuickJS (`POST /api/v1/hiker/eval`) and returns the raw outcome
  /// payload. The payload is NOT envelope-decoded: a JS error comes back
  /// as `success: false` data (the script ran; its error text is the
  /// result), while an old core without the route answers 404, which
  /// surfaces here as an [ApiException] with `statusCode == 404` so the
  /// caller can latch the core path off and fall back.
  Future<Map<String, dynamic>> hikerCoreEval(
    String requestJson, {
    required Duration timeout,
  }) async {
    final response = await _get(
      _url('/api/v1/hiker/eval', {}),
      method: 'POST',
      body: utf8.encode(requestJson),
      timeout: timeout,
    );
    if (response.statusCode == 404) {
      throw const ApiException('核心未提供海阔引擎路由', statusCode: 404);
    }
    if (response.statusCode != 200) {
      throw ApiException('海阔核心引擎请求失败', statusCode: response.statusCode);
    }
    final decoded = JsonUtils.parse(utf8.decode(response.bodyBytes));
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    throw const ApiException('海阔核心引擎响应格式错误');
  }

  /// Reads back the Hongguo upstream bundle currently in force in the
  /// core (an empty map when nothing was ever pushed, i.e. the core runs
  /// purely on its compiled-in baselines).
  Future<Map<String, dynamic>> hongguoUpstreamGet() async {
    final response = await _get(_url('/api/v1/hongguo/upstream', {}));
    final payload = await _decodeAsync(response);
    final config = payload['config'];
    return config is Map ? Map<String, dynamic>.from(config) : <String, dynamic>{};
  }

  /// Hongguo 「全部季」 related works, raw decoded envelope.
  ///
  /// Rides the core's `hongguo_related` route (plan/v with
  /// `from=detail_page_more_related`). The payload shape is upstream's,
  /// not the typed [RelatedSeries] model — the seasons aggregation in
  /// `hongguo_seasons.dart` parses it tolerantly, so this returns the
  /// envelope untouched. Failures throw (the caller treats any failure
  /// as "no seasons row").
  Future<Map<String, dynamic>> hongguoRelatedRaw(String seriesId) async {
    final response = await _get(
      _url('/api/v1/series/${Uri.encodeComponent(seriesId)}/hongguo-related', {}),
    );
    return _decodeEnvelope(response.statusCode, response.bodyBytes);
  }

  /// Hongguo playback device identity snapshot from the core
  /// (`GET /api/v1/hongguo/identity`). Read-only: the core never
  /// registers on this route, so an unregistered process reports
  /// `registered: false` with empty ids. Failures throw.
  Future<Map<String, dynamic>> hongguoIdentityStatus() async {
    final response = await _get(_url('/api/v1/hongguo/identity', {}));
    final payload = await _decodeAsync(response);
    return payload;
  }

  /// Resets the Hongguo playback device identity in the core
  /// (`POST /api/v1/hongguo/identity`, action=reset): the cached device
  /// is dropped and the generation bumps; the next playback registers
  /// fresh. Returns the new generation. Failures throw.
  Future<int> hongguoIdentityReset() async {
    final response = await _get(
      _url('/api/v1/hongguo/identity', {}),
      method: 'POST',
      body: utf8.encode('{"action":"reset"}'),
    );
    final payload = await _decodeAsync(response);
    final generation = payload['generation'];
    return generation is num ? generation.toInt() : 0;
  }

  Future<List<RelatedSeries>> relatedSeries(String seriesId) async {
    final response = await _get(
      _url('/api/v1/series/${Uri.encodeComponent(seriesId)}/related', {}),
    );
    final status = response.statusCode;
    final bytes = response.bodyBytes;
    return Isolate.run(
      () => RelatedSeries.fromPayload(
        _decodeEnvelope(status, bytes),
        currentSeriesId: seriesId,
      ),
    );
  }

  /// Returns comic pages in backend order with absolute HTTP(S) URLs.
}


/// 响应信封解码助手（主类与各 part 共用，同 library 顶层）。
String? _errorMessageFromBody(List<int> bodyBytes) {
  if (bodyBytes.isEmpty) return null;
  try {
    final decoded = jsonDecode(utf8.decode(bodyBytes));
    if (decoded is Map) {
      final payload = Map<String, dynamic>.from(decoded);
      for (final key in ['error', 'message']) {
        final value = payload[key];
        if (value is String && value.trim().isNotEmpty) return value.trim();
      }
    }
  } catch (_) {
    // Not a JSON error envelope; keep the HTTP status as the message.
  }
  return null;
}

Map<String, dynamic> _decodeEnvelope(int statusCode, List<int> bodyBytes) {
  if (statusCode != 200) {
    throw ApiException(
      _errorMessageFromBody(bodyBytes) ?? 'HTTP $statusCode',
      statusCode: statusCode,
    );
  }
  final decoded = jsonDecode(utf8.decode(bodyBytes));
  if (decoded is! Map) throw ApiException('响应格式错误');
  final payload = Map<String, dynamic>.from(decoded);
  // The web bridge uses code=200; REST upstream-compatible endpoints use
  // code=0. Both are successful envelopes.
  //
  // The "unavailable" codes are exempted rather than thrown: they mean "this
  // item has no subtitles / no paragraph comments", which the subtitle and
  // chapter-idea callers answer with an empty result. Throwing here made their
  // `isUnavailableCode`/`isUnavailableIdeaCode` guards unreachable dead code -
  // they only ever saw the exception path.
  if (payload['code'] != null &&
      payload['code'] != 200 &&
      payload['code'] != 0 &&
      !isUnavailableCode(payload['code']) &&
      !isUnavailableIdeaCode(payload['code'])) {
    throw ApiException(
      '${payload['message'] ?? '请求失败'}',
      upstreamCode: payload['code'] is int ? payload['code'] as int : null,
    );
  }
  if (payload['success'] == false) {
    throw ApiException('${payload['error'] ?? payload['message'] ?? '请求失败'}');
  }
  return payload;
}

String _extractChapterText(Map<String, dynamic> payload) {
  String visit(dynamic value, [int depth = 0]) {
    if (depth > 7 || value == null) return '';
    if (value is Map) {
      for (final key in ['content', 'text', 'article_content', 'body']) {
        final candidate = value[key];
        if (candidate is String && candidate.trim().isNotEmpty) {
          return normalizeChapterText(candidate);
        }
      }
      for (final nested in value.values) {
        final result = visit(nested, depth + 1);
        if (result.isNotEmpty) return result;
      }
    } else if (value is List) {
      for (final nested in value) {
        final result = visit(nested, depth + 1);
        if (result.isNotEmpty) return result;
      }
    }
    return '';
  }

  return visit(payload);
}

class ApiException implements Exception {
  final String message;
  final int? statusCode;
  final int? upstreamCode;

  const ApiException(this.message, {this.statusCode, this.upstreamCode});

  @override
  String toString() => message;
}

/// 递归找第一个非空的字符串字段。官方 feed 的 cell id 藏在深层 cell 里，且
/// 数字写法会丢精度，只能按名字取字符串值。
String? _firstStringField(dynamic node, String key, [int depth = 0]) {
  if (depth > 16 || node == null) return null;
  if (node is Iterable) {
    for (final child in node) {
      final found = _firstStringField(child, key, depth + 1);
      if (found != null) return found;
    }
    return null;
  }
  if (node is! Map) return null;
  final value = node[key];
  if (value is String && value.isNotEmpty) return value;
  if (value != null && value is num) return value.toString();
  for (final child in node.values) {
    final found = _firstStringField(child, key, depth + 1);
    if (found != null) return found;
  }
  return null;
}

/// 短剧 feed 里走官方第二段（`bookmall/cell/change`）的频道：推荐 16 / 看剧 8 / 漫剧 24。
///
/// 推荐频道尤其需要第二段：第一段只回 2 张卡且没有翻页游标，第二段回 5 张并给出游标
/// （实测 `series_title`/`video_data` 计数 2→5）。它的卡是模板卡（`show_type=407`），
/// 标题/封面走 `series_title`/`series_cover` 而不是 `title`/`cover`，且精确的系列 id
/// 在 `series_id_str`（数字型 `series_id` 已被上游截断）—— 这三处映射在
/// `models/media_item.dart` 的 `MediaItem.fromRaw` 里处理。
const _seriesFlowTabs = {8, 16, 24};
