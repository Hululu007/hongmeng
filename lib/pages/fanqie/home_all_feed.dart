part of 'home_provider.dart';

/// 「全部」tab 的合并流（推荐流为主、失败时多源交织降级）——
/// 与主类同 library 的 extension 拆分（DS 文件体量规矩），
/// 私有成员共用，行为与凡人原件一致。
extension _AllFeed on HomeNotifier {
  /// "全部" combines the novel recommendation stream with first pages for
  /// the other supported categories.
  /// Loads the "全部" tab.
  ///
  /// The official bookstore tab (`tab_type=2`) shows its own blocks and nothing
  /// else, so once the recommendation stream answers we stop there: the former
  /// cross-media interleave — mixing short drama, manju, manga and audio search
  /// results into the same card list — is gone. Those sources keep their own
  /// tabs.
  ///
  /// The interleave survives as a degraded path only: when the recommendation
  /// stream fails outright, mixing the other sources keeps the tab usable
  /// instead of blanking it.
  Future<_FetchedFeed> _loadAllInitial() async {
    // 成人推荐与小说推荐流并行取：门禁未开或取不到源时为空；整体 10 秒
    // 封顶——登记或门禁读取万一拖住，也不挡主链路出首屏。
    final adultFuture = _adultRecommendations()
        .timeout(
      const Duration(seconds: 10),
      onTimeout: () => const <MediaItem>[],
    );
    final recommendation = await _attempt(_loadInitial(1));
    final page = recommendation.value;
    if (page != null && (page.items.isNotEmpty || page.cells.isNotEmpty)) {
      final adultItems = await adultFuture;
      return _FetchedFeed(
        items: [...adultItems, ...page.items],
        cells: page.cells,
        tabs: page.tabs,
        nextOffset: page.nextOffset,
        sessionId: page.sessionId,
        searchPage: page.searchPage,
        searchPages: {'小说': page.searchPage},
        recommendExhausted: page.recommendExhausted,
        hasMore: page.items.isNotEmpty || page.nextOffset != null,
      );
    }
    return _loadAllInterleaved(recommendation, adultFuture);
  }

  /// Degraded path for [loadAll]: the recommendation stream is unavailable, so
  /// mix whatever the other sources returned.
  /// 成人卡与主链路一样只在首屏前置：[adultFuture] 是 _loadAllInitial 里
  /// 已启动的那一份，不重复取；翻页不走这里，不会每页重复前置。
  Future<_FetchedFeed> _loadAllInterleaved(
    _Attempt<_FetchedFeed> recommendation,
    Future<List<MediaItem>> adultFuture,
  ) => _assembleAllSources(
    recommendationFuture: Future.value(recommendation),
    videoFuture: _attempt(_searchLoader('短剧')),
    manjuFuture: _attempt(_loadAllManju()),
    mangaFuture: _attempt(_mangaSearchLoader()),
    audioFuture: _attempt(_searchLoader('听书')),
    adultFuture: adultFuture,
    previous: null,
  );

  /// 「全部」多源兜底页的公共组装。
  ///
  /// 首次页（[previous] 为 null）与翻页只在来源的请求参数和上一页游标上
  /// 不同：等待、全失败时的错误透传、各来源的分组顺序与交错、结果游标的
  /// 组装都走这一份实现。
  Future<_FetchedFeed> _assembleAllSources({
    required Future<_Attempt<_FetchedFeed>> recommendationFuture,
    required Future<_Attempt<List<SearchTab>>> videoFuture,
    required Future<_Attempt<_AllManjuGroup>> manjuFuture,
    required Future<_Attempt<List<SearchTab>>> mangaFuture,
    required Future<_Attempt<List<SearchTab>>> audioFuture,
    required Future<List<MediaItem>> adultFuture,
    required _TabFeed? previous,
  }) async {
    final initial = previous == null;
    final videoPage = (previous?.searchPages['短剧'] ?? 0) + 1;
    final audioPage = (previous?.searchPages['听书'] ?? 0) + 1;
    final recommendation = await recommendationFuture;
    final video = await videoFuture;
    final manju = await manjuFuture;
    final manga = await mangaFuture;
    final audio = await audioFuture;
    List<MediaItem> adultItems = const [];
    try {
      adultItems = await adultFuture;
    } catch (_) {
      adultItems = const [];
    }
    if (recommendation.value == null &&
        video.value == null &&
        manju.value == null &&
        manga.value == null &&
        audio.value == null) {
      throw recommendation.error ??
          video.error ??
          manju.error ??
          manga.error ??
          audio.error ??
          StateError(initial ? '首页加载失败' : '首页分页失败');
    }

    final manjuGroup = manju.value;
    final manjuItems = manjuGroup?.items ?? const <MediaItem>[];
    final mangaItems = _searchItems(
      manga.value ?? const <SearchTab>[],
      '漫画',
      'manga',
    );
    final mangaProgress = _searchProgress(
      manga.value ?? const <SearchTab>[],
      '漫画',
      mangaItems,
      offset: previous?.searchOffsets['漫画'] ?? 0,
    );
    final groups = <List<MediaItem>>[
      if (recommendation.value != null) recommendation.value!.items,
      if (video.value != null) _searchItems(video.value!, '短剧', 'video'),
      manjuItems,
      mangaItems,
      if (audio.value != null) _searchItems(audio.value!, '听书', 'audio'),
    ];
    final recommendationPage = recommendation.value;
    // 成人卡与主链路一样放最前面；翻页传的是空 future，这里不产生重复。
    final items = [...adultItems, ..._interleave(groups)];
    // 翻页时推荐源失败、其余兜底源也没产出，不能当成一页空「成功」——否则
    // loadMore 的成功状态会让流尾把加载失败谎报成「已显示全部内容」。
    if (!initial && items.isEmpty && recommendationPage == null) {
      throw recommendation.error ?? StateError('翻页失败');
    }
    final novelPage = recommendationPage?.searchPage ?? (initial ? 0 : null);
    return _FetchedFeed(
      items: items,
      nextOffset: recommendationPage?.nextOffset,
      sessionId: recommendationPage?.sessionId ?? previous?.sessionId,
      searchPage: (previous?.searchPage ?? 0) + 1,
      searchPages: {
        ...?previous?.searchPages,
        '小说': ?novelPage,
        if (video.value != null) '短剧': videoPage,
        if (audio.value != null) '听书': audioPage,
      },
      searchOffsets: {
        ...?previous?.searchOffsets,
        if (manjuGroup?.searchOffset != null) '漫剧': manjuGroup!.searchOffset!,
        if (mangaProgress.nextOffset != null) '漫画': mangaProgress.nextOffset!,
      },
      searchCanAdvance:
          (manjuGroup?.searchCanAdvance ?? false) || mangaProgress.hasCursor,
      manjuSearchExhausted:
          (previous?.manjuSearchExhausted ?? false) ||
          (manjuGroup?.searchExhausted ?? false),
      mangaSearchExhausted:
          (previous?.mangaSearchExhausted ?? false) ||
          (manga.value != null && !mangaProgress.hasMore),
      recommendExhausted:
          recommendationPage?.recommendExhausted ??
          (previous?.recommendExhausted ?? true),
      hasMore:
          items.isNotEmpty ||
          recommendationPage?.nextOffset != null ||
          (manjuGroup?.hasMore ?? false) ||
          mangaProgress.hasMore,
    );
  }

  /// The manju group of the combined feed.
  ///
  /// Prefers the dedicated manju stream (`tab_type=24`) over search, for the
  /// same reason the 漫剧 tab already does: the upstream attaches cover badges
  /// to that stream's cards, while search cells carry mostly uncoloured genre
  /// labels. The stream has no page cursor, so search still serves the pages
  /// after the first.
  Future<_AllManjuGroup> _loadAllManju() async {
    try {
      final page = await _fetchHomepage(tabType: HomeNotifier.tabTypes['漫剧']!);
      final items = _forceKind(page.items, 'manju');
      if (items.isNotEmpty) {
        return (
          items: items,
          // Search has not been consulted yet, so paging starts at its first
          // page and there is still a source to advance to.
          searchOffset: 0,
          searchCanAdvance: true,
          searchExhausted: false,
          hasMore: true,
        );
      }
    } catch (_) {
      // Older backends may not expose the stream; fall through to search.
    }
    return _loadManjuSearch();
  }

  /// The manju group served by search alone: the pagination path, and the
  /// fallback when the dedicated stream has no cards.
  Future<_AllManjuGroup> _loadManjuSearch({int offset = 0}) async {
    final tabs = await _manjuSearchLoader(offset: offset);
    final items = _searchItems(tabs, '漫剧', 'manju');
    final progress = _searchProgress(tabs, '漫剧', items, offset: offset);
    return (
      items: items,
      searchOffset: progress.nextOffset,
      searchCanAdvance: progress.hasCursor,
      searchExhausted: !progress.hasMore,
      hasMore: progress.hasMore,
    );
  }
}
