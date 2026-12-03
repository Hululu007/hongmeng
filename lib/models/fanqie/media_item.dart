/// Normalized content models used by the Flutter client.
///
/// The upstream service returns different field names for novels, short
/// dramas, comics and audio books.  Keep that compatibility code here so the
/// pages only deal with stable, typed values.
library;

import 'dart:isolate';

part 'media_item_search.dart';

bool isVideoKind(String kind) =>
    kind == 'video' || kind == 'manju' || kind == 'film';

/// Runs [parseMediaItems] on a background isolate so deep recursive payload
/// traversal never janks the UI thread.
Future<List<MediaItem>> parseMediaItemsAsync(Map<String, dynamic> payload) =>
    Isolate.run(() => parseMediaItems(payload));

/// Runs [parseSearchTabs] on a background isolate.
Future<List<SearchTab>> parseSearchTabsAsync(Map<String, dynamic> payload) =>
    Isolate.run(() => parseSearchTabs(payload));

/// Runs [parseDirectory] on a background isolate (large chapter lists).
Future<List<List<Chapter>>> parseDirectoryAsync(Map<String, dynamic> payload) =>
    Isolate.run(() => parseDirectory(payload));

class MediaItem {
  static final _videoRe = RegExp(r'短剧|短片|剧集|video|drama', caseSensitive: false);
  static final _mangaRe = RegExp(r'漫画|轻漫|条漫|comic|manga', caseSensitive: false);
  static final _audioRe = RegExp(
    r'有声|听书|音频|朗读|audio|novelfm',
    caseSensitive: false,
  );

  final String id;
  final String title;
  final String cover;
  final String author;
  final String badge;
  final String ep;
  final String kind; // 'book' | 'video' | 'manju' | 'manga' | 'audio' | 'film'
  // 'film' 是外站影视（电影/剧集/JAV 等长视频）：与 'video'（短剧）
  // 同走视频播放链路，但卡片下标「影视」不下标「短剧」。

  /// Novel length (`word_number`) from the search card's `book_data`.
  /// Zero when the card carries none, which is normal for non-novel kinds.
  final int wordNumber;

  /// Upstream rating on a 0–10 scale; absent or invalid ratings stay unknown.
  final double? score;

  /// Decorative corner tag the upstream attaches to some cards, e.g. `上新` or
  /// `爆款`. Null when the card carries none.
  final MediaTag? tag;

  /// For short dramas, seriesId is the ID accepted by the pseries directory
  /// endpoint and episodeId is an optional individual video ID.
  final String? seriesId;
  final String? episodeId;

  /// Series synopsis (`series_intro` in the 短剧 template cell's
  /// `video_detail`). Empty when the card carries none.
  final String intro;

  /// 追剧人数 (`followed_cnt` in `video_detail`), 0 when absent. This is the
  /// count the official right rail shows under the star button.
  final int followerCount;

  /// Category names for the info panel's chip row: `secondary_infos` entries
  /// with `data_type == 3` (categories), falling back to `category_schema`
  /// names. Empty when the card carries neither.
  final List<String> categories;

  /// 排行行副标题：`secondary_info_list` 各条的 `content`（如
  /// 「多人二刷」「9320万热度」），按 `line_idx` 分行后顺序拼接。官方排行块
  /// 的行内 TagLayout（`b8w.xml` `f5p`）渲染的就是它们；空表不渲染该行。
  final List<String> rankTags;

  /// 书卡标签行（`book_data.recommend_reason_list`，服务端模板
  /// `#tag_list_0`）：推荐理由 chips，文字与配色都来自服务端
  /// （`rec_reason_style` 的番茄金是当前线上的统一样式）。
  final List<MediaRecTag> recTags;

  /// 「作者声明：内容由AI生成」行（`video_detail.ai_usage_type > 0`，
  /// 官方播放页信息层按它渲染声明行）。
  final bool aiGenerated;

  /// Server-authored pill copy (`style.episode_list_text`, e.g.
  /// 「观看完整漫剧·全153集」). The feed card's pill builds its own
  /// 「观看全集·N集」 from the episode count, so this is informational.
  final String episodeListText;

  /// 数据源标识：`fanqie`（默认）或 `shuqi`。
  ///
  /// 书旗的 bookId 与番茄同为纯数字，光看 id 无法区分来源，所以来源必须随条目
  /// 一起传递；否则点击书旗结果会被送到番茄详情页去查一本不存在的书。
  /// 见 `models/shuqi_book.dart` 的 `shuqiSourceId`。
  final String source;

  MediaItem({
    required this.id,
    required this.title,
    required this.cover,
    required this.author,
    required this.badge,
    required this.ep,
    required this.kind,
    this.wordNumber = 0,
    this.score,
    this.tag,
    this.seriesId,
    this.episodeId,
    this.intro = '',
    this.followerCount = 0,
    this.categories = const [],
    this.rankTags = const [],
    this.recTags = const [],
    this.episodeListText = '',
    this.aiGenerated = false,
    this.source = 'fanqie',
  });

  /// Copy with selected fields replaced.
  ///
  /// Callers that need to rebuild an item with one field changed (the home feed
  /// forcing a category's kind, for instance) must use this instead of calling
  /// the constructor by hand: a hand-written rebuild silently drops any field
  /// added later, which is exactly how the cover badge went missing on the home
  /// feed. Nullable fields cannot be cleared through this method, which is fine
  /// for its callers and keeps the signature free of sentinels.
  MediaItem copyWith({
    String? id,
    String? title,
    String? cover,
    String? author,
    String? badge,
    String? ep,
    String? kind,
    int? wordNumber,
    double? score,
    MediaTag? tag,
    String? seriesId,
    String? episodeId,
    String? intro,
    int? followerCount,
    List<String>? categories,
    List<String>? rankTags,
    List<MediaRecTag>? recTags,
    String? episodeListText,
    bool? aiGenerated,
    String? source,
  }) => MediaItem(
    id: id ?? this.id,
    title: title ?? this.title,
    cover: cover ?? this.cover,
    author: author ?? this.author,
    badge: badge ?? this.badge,
    ep: ep ?? this.ep,
    kind: kind ?? this.kind,
    wordNumber: wordNumber ?? this.wordNumber,
    score: score ?? this.score,
    tag: tag ?? this.tag,
    seriesId: seriesId ?? this.seriesId,
    episodeId: episodeId ?? this.episodeId,
    intro: intro ?? this.intro,
    followerCount: followerCount ?? this.followerCount,
    categories: categories ?? this.categories,
    rankTags: rankTags ?? this.rankTags,
    recTags: recTags ?? this.recTags,
    episodeListText: episodeListText ?? this.episodeListText,
    aiGenerated: aiGenerated ?? this.aiGenerated,
    source: source ?? this.source,
  );

  factory MediaItem.fromRaw(Map<String, dynamic> item) {
    final bd = _mapFrom(item['book_data']) ?? item;
    final titleObj = item['title'];
    final highlightTitle =
        _dig(item, ['search_high_light', 'title', 'text']) ??
        _dig(titleObj, ['text']);

    final explicitKind = _normalizeKind(item['kind']);
    final kind = explicitKind.isNotEmpty
        ? explicitKind
        : _isManjuItem(item, bd)
        ? 'manju'
        : _isVideoItem(item, bd)
        ? 'video'
        : _isMangaItem(item, bd)
        ? 'manga'
        : _isAudioItem(item, bd)
        ? 'audio'
        : 'book';

    // `series_id_str` first: the numeric `series_id` of the 短剧 template cells is
    // shipped as a JSON double and is already truncated upstream
    // (`…880000` vs the exact `…880409`), so the string form is the only usable
    // identifier for the series detail / episode lookups.
    final seriesKeys = <String>['series_id_str', 'pseries_id', 'series_id'];
    // A search cell can wrap episodes in video_data and expose the series
    // identifier only as its book_id. A standalone video result should keep
    // its video_id instead, because that is what /api/content accepts.
    if (item['video_data'] is List) seriesKeys.add('book_id');
    final seriesId = isVideoKind(kind)
        ? (_firstString(item, ['seriesId']) ??
              _firstString(item, seriesKeys) ??
              _firstString(bd, seriesKeys))
        : null;
    final episodeId = isVideoKind(kind)
        ? (_firstString(item, [
                'episodeId',
                'video_id',
                'vid',
                'item_id',
                'id',
              ]) ??
              _firstString(bd, ['video_id', 'vid', 'item_id', 'id']))
        : null;

    final idKeys = switch (kind) {
      'video' || 'manju' => [
        'series_id_str',
        'video_id',
        'vid',
        'pseries_id',
        'series_id',
        'item_id',
        'id',
        'book_id',
        'cell_id',
      ],
      'manga' => [
        'manga_id',
        'comic_id',
        'book_id',
        'item_id',
        'id',
        'cell_id',
      ],
      'audio' => [
        'audio_book_id',
        'audio_id',
        'album_id',
        'book_id',
        'item_id',
        'id',
        'cell_id',
      ],
      _ => ['book_id', 'item_id', 'id', 'cell_id'],
    };

    // Corner tag. It rides on the card object itself, alongside title/cover,
    // and carries its own label and both light/dark gradients.
    final tagInfo = _mapFrom(item['tag_info']) ?? _mapFrom(bd['tag_info']);

    // 短剧模板卡的信息面板数据：简介/追剧数在 video_detail（visit() 已摊平到
    // item 上），分类 chip 在 secondary_infos（data_type=3），其 fallback 是
    // category_schema 里的 name 列表。style 骑在模板 cell 本体上。
    final followedCount =
        _asInt(item['followed_cnt']) ?? _asInt(bd['followed_cnt']) ?? 0;
    final aiUsageType =
        _asInt(item['ai_usage_type']) ?? _asInt(bd['ai_usage_type']) ?? 0;
    final styleInfo = _mapFrom(item['style']) ?? _mapFrom(bd['style']);
    final episodeListText =
        _firstString(styleInfo ?? const {}, ['episode_list_text']) ?? '';
    final categories = _secondaryCategories(
      item['secondary_infos'] ?? bd['secondary_infos'],
      fallback: item['category_schema'] ?? bd['category_schema'],
    );
    final rankTags = parseRankTags(
      bd['secondary_info_list'] ?? item['secondary_info_list'],
    );
    final recTags = parseRecTags(
      bd['recommend_reason_list'] ?? item['recommend_reason_list'],
    );

    return MediaItem(
      id:
          seriesId ??
          _firstString(bd, idKeys) ??
          _firstString(item, idKeys) ??
          '',
      kind: kind,
      wordNumber: _asInt(bd['word_number']) ?? _asInt(item['word_number']) ?? 0,
      score: _validScore(bd['score'] ?? item['score']),
      seriesId: seriesId,
      episodeId: episodeId,
      tag: MediaTag.fromRaw(tagInfo),
      title:
          highlightTitle ??
          _firstString(item, [
            'series_title',
            'title',
            'name',
            'raw_book_name',
          ]) ??
          _firstString(bd, ['title', 'name', 'raw_book_name', 'book_name']) ??
          _firstString(item, ['book_name']) ??
          _firstString(item, ['cell_name']) ??
          '未知',
      cover:
          _firstString(item, [
            'series_cover',
            'thumb_url',
            'cover',
            'cover_url',
            'poster',
            // 听书条目的封面有时只落在音频版封面字段里（`audio_thumb_url_hd`
            // 是签名图、`audio_thumb_uri` 是源图直址）：主封面键全缺时拿它
            // 兜底，否则条目明明有封面却被画成占位。排在最后，不抢已有
            // 键位的优先级（2026-12-03 真机「听书卡全占位」修复）。
            'audio_thumb_url_hd',
            'audio_thumb_uri',
          ]) ??
          _firstString(bd, [
            'thumb_url',
            'cover',
            'cover_url',
            'poster',
            'audio_thumb_url_hd',
            'audio_thumb_uri',
          ]) ??
          '',
      author:
          _firstString(item, ['author', 'author_name']) ??
          _firstString(bd, ['author', 'author_name']) ??
          '',
      badge:
          _firstString(item, [
            'badge',
            'category',
            'type',
            'cell_alias',
            'card_tips',
            'book_type_name',
          ]) ??
          _firstString(bd, [
            'badge',
            'category',
            'type',
            'cell_alias',
            'card_tips',
            'book_type_name',
          ]) ??
          '',
      ep:
          _firstString(item, [
            'ep',
            'serial_count',
            'item_count',
            'episode_count',
            'episode_cnt',
          ]) ??
          _firstString(bd, [
            'ep',
            'serial_count',
            'item_count',
            'episode_count',
            'episode_cnt',
          ]) ??
          '',
      intro:
          _firstString(item, ['series_intro', 'intro', 'abstract']) ??
          _firstString(bd, ['series_intro', 'intro', 'abstract']) ??
          '',
      followerCount: followedCount,
      categories: categories,
      rankTags: rankTags,
      recTags: recTags,
      episodeListText: episodeListText,
      aiGenerated: aiUsageType > 0,
    );
  }

  static double? _validScore(Object? raw) {
    final value = double.tryParse(raw?.toString().trim() ?? '');
    return value != null && value.isFinite && value > 0 && value <= 10
        ? value
        : null;
  }

  static bool _isVideoItem(Map<String, dynamic> item, Map<String, dynamic> bd) {
    final text = _textBlob([
      item['category'],
      item['type'],
      item['book_type_name'],
      item['cell_alias'],
      item['card_tips'],
      bd['category'],
      bd['type'],
      bd['book_type_name'],
    ]);
    // Work detail records identify short dramas as genre=203 even without
    // the video fields that search cards carry.
    return _matchesGenre(item, 203) ||
        _matchesGenre(bd, 203) ||
        _truthyAny(item, [
          'video_id',
          'vid',
          'pseries_id',
          'series_id',
          'video_platform',
          'use_video_model',
        ]) ||
        _truthyAny(bd, [
          'video_id',
          'vid',
          'pseries_id',
          'series_id',
          'video_platform',
          'use_video_model',
        ]) ||
        _videoRe.hasMatch(text);
  }

  // Note: 漫剧的类型证据与视频接口复用，见
  // .agents/notes/implemented/feature/2026-09-09-manju.md
  static bool _isManjuItem(Map<String, dynamic> item, Map<String, dynamic> bd) {
    bool hasTag(dynamic value) {
      if (value is Map) return hasTag(value['text']);
      if (value is Iterable) return value.any(hasTag);
      return value is String &&
          const {'漫剧', '动态漫', '动态漫画'}.contains(value.trim());
    }

    bool matches(Map<String, dynamic> value) =>
        _matchesGenre(value, 205) ||
        hasTag(value['tag_info']) ||
        hasTag(value['cover_tag_info_list']) ||
        hasTag(value['book_type_name']) ||
        hasTag(value['type']);
    // Titles, synopses and publisher names may mention adaptations. Only
    // structured genre/tag metadata identifies the video itself as a manju.
    return matches(item) || matches(bd);
  }

  static String _normalizeKind(dynamic value) {
    final raw = value?.toString().trim().toLowerCase() ?? '';
    switch (raw) {
      case 'manju':
      case 'comic_drama':
      case '漫剧':
      case '动态漫':
        return 'manju';
      case 'video':
      case 'drama':
      case 'short_drama':
      case 'short-drama':
      case '短剧':
      case '短片':
        return 'video';
      case 'manga':
      case 'comic':
      case '漫画':
        return 'manga';
      case 'audio':
      case 'audiobook':
      case 'audio_book':
      case '听书':
      case '有声':
        return 'audio';
      case 'book':
      case 'novel':
      case '小说':
        return 'book';
      default:
        return '';
    }
  }

  static bool _isMangaItem(Map<String, dynamic> item, Map<String, dynamic> bd) {
    final text = _textBlob([
      item['category'],
      item['type'],
      item['book_type_name'],
      item['cell_alias'],
      item['card_tips'],
      bd['category'],
      bd['type'],
      bd['book_type_name'],
    ]);
    // The dedicated manga search (tab_type=8) uses this numeric genre pair.
    // Genre 6 also contains ordinary publications, so it cannot identify a
    // comic even when a copied search tab is labelled "漫画".
    return _matchesGenre(item, 1, 110) ||
        _matchesGenre(bd, 1, 110) ||
        _truthyAny(item, [
          'manga_id',
          'comic_id',
          'manga_type',
          'manga_info',
          'comic_info',
          'is_manga',
          'is_comic',
        ]) ||
        _truthyAny(bd, [
          'manga_id',
          'comic_id',
          'manga_info',
          'comic_info',
          'is_manga',
          'is_comic',
        ]) ||
        _mangaRe.hasMatch(text);
  }

  static bool _isAudioItem(Map<String, dynamic> item, Map<String, dynamic> bd) {
    final text = _textBlob([
      item['category'],
      item['type'],
      item['book_type_name'],
      item['cell_alias'],
      item['card_tips'],
      bd['category'],
      bd['type'],
      bd['book_type_name'],
    ]);
    // Actual audio-book search cards can have only book_id and genre=4;
    // their title and category need not mention audio or listening.
    return _matchesGenre(item, 4) ||
        _matchesGenre(bd, 4) ||
        _truthyAny(item, [
          'album_id',
          'audio_book_id',
          'audio_id',
          'listen_book_id',
          'audio_info',
          'tone_id',
          'is_audio',
          'is_listen',
        ]) ||
        _truthyAny(bd, [
          'album_id',
          'audio_book_id',
          'audio_id',
          'audio_info',
          'tone_id',
          'is_audio',
          'is_listen',
        ]) ||
        _audioRe.hasMatch(text);
  }

  static bool _matchesGenre(
    Map<String, dynamic> item,
    int genre, [
    int? genreType,
  ]) {
    bool matches(dynamic value, int expected) =>
        value == expected ||
        (value is String && value.trim() == expected.toString());
    return matches(item['genre'], genre) &&
        (genreType == null || matches(item['genre_type'], genreType));
  }

  static bool _truthyAny(Map<String, dynamic> map, List<String> keys) {
    return keys.any((key) => _truthy(map[key]));
  }

  static bool _truthy(dynamic value) {
    if (value == null || value == '' || value == 0 || value == false) {
      return false;
    }
    return true;
  }

  static Map<String, dynamic>? _mapFrom(dynamic value) {
    if (value is Map) return Map<String, dynamic>.from(value);
    if (value is List && value.isNotEmpty && value.first is Map) {
      return Map<String, dynamic>.from(value.first as Map);
    }
    return null;
  }

  static String _textBlob(Iterable<dynamic> values) {
    final out = <String>[];
    void visit(dynamic value) {
      if (value == null) return;
      if (value is Iterable) {
        for (final v in value) {
          visit(v);
        }
      } else if (value is Map) {
        for (final key in [
          'name',
          'title',
          'text',
          'category',
          'type',
          'tag_name',
          'tag_title',
        ]) {
          visit(value[key]);
        }
      } else {
        out.add(value.toString());
      }
    }

    for (final value in values) {
      visit(value);
    }
    return out.join(' ');
  }

  static String? _dig(dynamic value, List<String> keys) {
    dynamic current = value;
    for (final key in keys) {
      if (current is Map) {
        current = current[key];
      } else {
        return null;
      }
    }
    return current is String && current.isNotEmpty ? current : null;
  }

  static String? _firstString(Map<String, dynamic> map, List<String> keys) {
    for (final key in keys) {
      final value = map[key];
      if (value is String && value.trim().isNotEmpty) return value.trim();
      if (value is num && value != 0) return value.toString();
    }
    return null;
  }
}

/// A decorative corner chip the upstream attaches to a card (e.g. `上新`).
///
/// The label and its gradient both come from the payload: `上新` is green while
/// `爆款` is red, so neither can be hardcoded. Colours are kept as hex strings
/// to keep this model free of Flutter types.
class MediaTag {
  final String text;
  final List<String> lightColors;
  final List<String> darkColors;

  const MediaTag({
    required this.text,
    this.lightColors = const [],
    this.darkColors = const [],
  });

  /// Colours to use for [dark], falling back to the other set and then to none
  /// so a payload that only ships one variant still renders.
  List<String> colorsFor({required bool dark}) {
    if (dark) {
      return darkColors.isNotEmpty ? darkColors : lightColors;
    }
    return lightColors.isNotEmpty ? lightColors : darkColors;
  }

  /// Whether the upstream supplied a gradient.
  ///
  /// This is what separates a promotional badge from a plain label: on the
  /// home feed `tag_info` is only ever `上新`/`爆款` (both coloured), while in
  /// search results the same field also carries the kind label (`漫剧`,
  /// `小说改编`) with no colours. Cards already show the kind, so only coloured
  /// tags are rendered as a badge.
  bool get hasColors => lightColors.isNotEmpty || darkColors.isNotEmpty;

  static MediaTag? fromRaw(Map<String, dynamic>? raw) {
    if (raw == null) return null;
    final text = raw['text'];
    final label = text is String ? text.trim() : '';
    if (label.isEmpty) return null;
    return MediaTag(
      text: label,
      lightColors: _hexList(raw['bg_color']),
      darkColors: _hexList(raw['dark_bg_color']),
    );
  }

  /// Keeps only well-formed `#RRGGBB` values, so a malformed payload cannot
  /// produce an unparseable colour later.
  static List<String> _hexList(dynamic value) {
    if (value is! List) return const [];
    final out = <String>[];
    for (final entry in value) {
      if (entry is! String) continue;
      final hex = entry.trim();
      if (RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(hex)) out.add(hex);
    }
    return List.unmodifiable(out);
  }
}

/// A text chapter or short-drama episode in a directory.
class Chapter {
  final String itemId;
  final String title;
  final String volumeName;

  /// Chapter content version from the directory (`item_data_list[i].version`).
  ///
  /// Paragraph comments cannot be listed without it: the upstream answers
  /// `103001 book_id, item_version, or para_index invalid` when it is missing.
  /// Empty for chapters restored from a cache written before it was kept.
  ///
  /// Note: why a novel directory must be read with [Chapter.fromRaw] — see
  /// .agents/notes/implemented/feature/2026-09-11-reader-paragraph-bubble.md
  final String version;

  /// 官方选集格子的元数据（`hj3/r0.java:413-419,539-554` 的
  /// `SaasVideoData` 字段）。JSON 侧的键名**未取证**（Gson 按字段名原样
  /// 读写，上游可能换成下划线风格），因此解析时多种拼写都接受，
  /// 读不到就当 false——这是「宁可不显示角标」而不是「宁可不显示入口」。
  final bool trailer;
  final bool highlight;
  final bool disabled;
  final bool newlyUpdate;

  /// 服务端分集方向（官方 `EpisodeInfo.vertical` / `VideoInfo.vertical`）。
  ///
  /// 播放页「全屏观看」只在 `!isVertical()` 时出现（`wp3/o1.java:301-347`）。
  /// `null` = 回包没有该字段（旧缓存/离线）：与官方一致按「不竖屏」处理，
  /// 保留按钮。官方字段是 primitive `boolean`，Gson 缺字段即为 false，
  /// 所以这里的 null 与 false 在展示上等价，但保留 null 让「未知」可区分。
  final bool? vertical;

  Chapter({
    required this.itemId,
    required this.title,
    required this.volumeName,
    this.version = '',
    this.trailer = false,
    this.highlight = false,
    this.disabled = false,
    this.newlyUpdate = false,
    this.vertical,
  });

  factory Chapter.fromRaw(Map<String, dynamic> m, {int? index}) => Chapter(
    itemId: _entryId(m),
    title: _entryTitle(m, index: index),
    volumeName: (m['volume_name'] ?? m['volumeName'] ?? '').toString(),
    version: (m['version'] ?? '').toString(),
    // 目录行可能带同一批官方选集字段（见 [Episode.fromRaw]）。不在这里
    // 读出来，`_withVersion` 和分卷归一化重建 Chapter 时「预告 / 不可播 /
    // 新」角标就全没了。
    trailer: _flag(m, const [
      'is_preview_material',
      'isPreviewMaterial',
      'is_trailer',
    ]),
    disabled:
        _flag(m, const ['disable_play', 'disablePlay']) ||
        (_asInt(m['item_status']) ?? 0) != 0,
    newlyUpdate: _flag(m, const ['is_newly_update', 'isNewlyUpdate']),
    vertical: _optionalFlag(m, const ['vertical']),
  );
}

/// Explicit short-drama model used by the player and directory parser.
class Episode {
  final String itemId;
  final String title;
  final int index;
  final int durationSeconds;
  final bool trailer;
  final bool highlight;
  final bool disabled;
  final bool newlyUpdate;

  /// 服务端分集方向（官方 `EpisodeInfo.vertical`）。见 [Chapter.vertical]。
  final bool? vertical;

  Episode({
    required this.itemId,
    required this.title,
    required this.index,
    this.durationSeconds = 0,
    this.trailer = false,
    this.highlight = false,
    this.disabled = false,
    this.newlyUpdate = false,
    this.vertical,
  });

  factory Episode.fromRaw(Map<String, dynamic> m, {int index = 0}) => Episode(
    itemId: _entryId(m),
    title: _entryTitle(m, index: index, fallbackPrefix: '第', suffix: '集'),
    index: _asInt(m['index'] ?? m['episode_index'] ?? m['episode_no']) ?? index,
    durationSeconds: _asInt(m['duration'] ?? m['duration_seconds']) ?? 0,
    // 官方字段名（`EpisodeInfo.java` 的 @SerializedName）：
    // 预告 = `is_preview_material`（`th3/e.java:119` 把它映射成
    // `SaasVideoData.isTrailer`）。
    trailer: _flag(m, const [
      'is_preview_material',
      'isPreviewMaterial',
      'is_trailer',
    ]),
    // `is_inserted_from_feed` **不是**接口字段：官方由客户端在插入推荐视频时
    // 自己 set（`wp3/a.java:42`、`yw2/j.java:34`），所以不从 JSON 里读。
    highlight: false,
    // item_status != 0 表示该集不可播（与 chapter_media.dart 对 item_status
    // 的处理同一含义）。
    // 官方 `EpisodeInfo.disable_play`（`th3/e.java:116`）；
    // 目录侧的 `item_status != 0` 是另一条等价信号。
    disabled:
        _flag(m, const ['disable_play', 'disablePlay']) ||
        (_asInt(m['item_status']) ?? 0) != 0,
    // 官方 `EpisodeInfo.is_newly_update`（`th3/e.java:133` 映射到
    // `SaasVideoData.isNewlyUpdate`，选集格子的「新」角标就看它）。
    newlyUpdate: _flag(m, const ['is_newly_update', 'isNewlyUpdate']),
    // 官方 `EpisodeInfo.vertical`（`th3/e.java:95`）原样透传；
    // 缺字段为 null，播放页据此保持「显示全屏观看」的旧行为。
    vertical: _optionalFlag(m, const ['vertical']),
  );

  Chapter toChapter() => Chapter(
    itemId: itemId,
    title: title,
    volumeName: '剧集',
    trailer: trailer,
    highlight: highlight,
    disabled: disabled,
    newlyUpdate: newlyUpdate,
    vertical: vertical,
  );
}


