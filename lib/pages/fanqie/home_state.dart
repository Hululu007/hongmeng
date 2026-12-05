part of 'home_provider.dart';

typedef HomepageLoader =
    Future<HomepagePage> Function({int tabType, int offset, String? sessionId});

/// 生产加载器（[ApiClient.homepagePage]）的形状。
///
/// 顶栏选中下标是这一页自己的状态，测试里的 loader 只关心 `tabType`，
/// 所以注入点保持 [HomepageLoader] 的宽签名，真正要下发的下标在
/// [_loadInitial] / [_loadNext] 里按形状喂给生产加载器。
typedef HomepageLoaderWithIndex =
    Future<HomepagePage> Function({
      int tabType,
      int offset,
      String? sessionId,
      int? tabIndex,
      int? lastTabIndex,
    });
typedef SearchTabsLoader =
    Future<List<SearchTab>> Function(String query, {int page});
typedef CategorySearchLoader = Future<List<SearchTab>> Function({int offset});

/// 首页「成人」档（短剧区成人频道）的混合加载器：生产走
/// drama_adult_channel 的登记表组池＋跨站混合，测试注入假混合。
typedef AdultDramaLoader = Future<List<AdultDramaEntry>> Function();

/// Immutable view-model of the home recommendation feed.
class HomeState {
  final List<MediaItem> items;

  /// The same page keeping upstream block boundaries (see [HomeCell]).
  ///
  /// Empty when the payload had no recognisable blocks, or when the page came
  /// from the disk cache. Callers that render blocks must fall back to [items]
  /// rather than showing nothing.
  final List<HomeCell> cells;

  /// 这份 [cells] 属于哪个顶栏分类（加载它的那个 tab 的下标）。
  ///
  /// 渲染区块前必须拿它和 [tabIndex] 比一次：上游曾把 `tab_index` 写死成 0，
  /// 于是「听书」里画出了推荐榜。请求侧已经修好，这里让数据自己声明归属，
  /// 页面就不必猜这份区块是谁的。`null` 表示来源没有声明（旧快照/测试构造），
  /// 此时按原来的方式照常渲染。
  final int? cellsTabIndex;

  /// 「成人」档的跨站混合条目；只在 [adultEntriesTabIndex] ==
  /// 当前 [tabIndex] 时有效（与 [cells] 同一套防串话口径）。
  final List<AdultDramaEntry> adultEntries;

  /// [adultEntries] 所属的顶栏分类下标；`null` 表示没有成人档数据在屏。
  final int? adultEntriesTabIndex;

  final int tabIndex;

  /// 服务端下发的顶栏分类（`data.tab_item`）。空时调用方用 [HomeNotifier.tabs]
  /// 的本地兜底表。
  final List<HomeTabItem> tabs;

  final bool isLoading;
  final bool isLoadMore;
  final bool hasMore;
  final String? error;

  const HomeState({
    this.items = const [],
    this.cells = const [],
    this.cellsTabIndex,
    this.adultEntries = const [],
    this.adultEntriesTabIndex,
    this.tabs = const [],
    this.tabIndex = 0,
    this.isLoading = false,
    this.isLoadMore = false,
    this.hasMore = true,
    this.error,
  });

  HomeState copyWith({
    List<MediaItem>? items,
    List<HomeCell>? cells,
    int? cellsTabIndex,
    bool clearCellsTabIndex = false,
    List<AdultDramaEntry>? adultEntries,
    int? adultEntriesTabIndex,
    bool clearAdultEntriesTabIndex = false,
    List<HomeTabItem>? tabs,
    int? tabIndex,
    bool? isLoading,
    bool? isLoadMore,
    bool? hasMore,
    String? error,
    bool clearError = false,
  }) {
    return HomeState(
      items: items ?? this.items,
      cells: cells ?? this.cells,
      // 区块换了归属要能一起改；没给就沿用上一次的归属。
      cellsTabIndex: clearCellsTabIndex
          ? null
          : (cellsTabIndex ?? this.cellsTabIndex),
      adultEntries: adultEntries ?? this.adultEntries,
      adultEntriesTabIndex: clearAdultEntriesTabIndex
          ? null
          : (adultEntriesTabIndex ?? this.adultEntriesTabIndex),
      tabs: tabs ?? this.tabs,
      tabIndex: tabIndex ?? this.tabIndex,
      isLoading: isLoading ?? this.isLoading,
      isLoadMore: isLoadMore ?? this.isLoadMore,
      hasMore: hasMore ?? this.hasMore,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// Mutable pagination state owned by exactly one tab.
class _TabFeed {
  List<MediaItem> items = [];

  /// Upstream blocks for the current page; empty when none were recognised.
  List<HomeCell> cells = [];

  /// 「成人」档本轮混合结果（整轮一页、不分页）；只在该档自己的
  /// feed 上有意义，其他档恒为空。
  List<AdultDramaEntry> adultEntries = [];

  /// 追加页的书：区块管线渲染 `cells`，而分页响应不再带区块结构，新拉的
  /// 书若只进 [items] 就永远进不了网格。这里按去重顺序攒着，发布 state
  /// 时拼进流区块（见 [_streamCellsFor]）。
  final List<MediaItem> appendedStreamItems = [];

  /// 服务端下发的顶栏分类，跟区块一起按整页替换（分页响应里只有第一页
  /// 带 `tab_item`，跟其他光标字段一样不能在追加时被空值冲掉）。
  List<HomeTabItem> tabs = [];
  int offset = 0;
  String? sessionId;
  int searchPage = 0;
  Map<String, int> searchPages = const {};
  Map<String, int> searchOffsets = const {};
  bool manjuSearchExhausted = false;
  bool mangaSearchExhausted = false;
  final Set<String> seen = {};
  bool recommendExhausted = false;
  bool hasMore = true;
  bool loaded = false;

  /// The card the user is currently on, reported by the page as it renders
  /// feeds. Persisted with the snapshot so the next cold start can resume from
  /// it (officially the landing cache keeps one video plus its position,
  /// `recordNextVideoData`, and consumes it once on the first response).
  String? lastVid;

  /// Set when a load seeded its list from the snapshot's resume point; the
  /// first network response then appends instead of replacing (official
  /// `onMoreDataLoaded` path, `Te` → `uf`), and is cleared right after.
  String? resumedVid;

  void reset() {
    items = [];
    cells = [];
    adultEntries = [];
    appendedStreamItems.clear();
    offset = 0;
    sessionId = null;
    searchPage = 0;
    searchPages = const {};
    searchOffsets = const {};
    manjuSearchExhausted = false;
    mangaSearchExhausted = false;
    seen.clear();
    recommendExhausted = false;
    hasMore = true;
    loaded = false;
    // A cancelled load must not leave its resume intent behind; lastVid is
    // deliberately kept — it tracks the card on screen across refreshes.
    resumedVid = null;
  }

  /// 发布给 UI 的区块：流区块（384/385 家族）的卡片后面接上追加页的书。
  ///
  /// 只补「无限流」那一个区块——追加页的书本来就是它的续页；其他区块
  /// （排行榜等）保持上游原样。快照缓存存的也是这份拼好的（恢复后网格
  /// 与滚动位置所见一致）。
  List<HomeCell> cellsForView() {
    if (appendedStreamItems.isEmpty) return cells;
    return [
      for (final cell in cells)
        switch (cell.showType) {
          384 => HomeCell(
            showType: cell.showType,
            name: cell.name,
            id: cell.id,
            style: cell.style,
            items: cell.items,
            children: [
              for (final child in cell.children)
                child.showType == 385
                    ? HomeCell(
                        showType: child.showType,
                        name: child.name,
                        id: child.id,
                        style: child.style,
                        items: [...child.items, ...appendedStreamItems],
                        children: child.children,
                        url: child.url,
                        extra: child.extra,
                      )
                    : child,
            ],
            url: cell.url,
            extra: cell.extra,
          ),
          _ => cell,
        },
    ];
  }
}

class _FetchedFeed {
  final List<MediaItem> items;

  /// Upstream blocks, when this page came from the bookstore tab feed.
  /// Empty for search/other sources, which have no block structure.
  final List<HomeCell> cells;

  /// 服务端下发的顶栏分类；空表示这页没带 `tab_item`。
  final List<HomeTabItem> tabs;
  final int? nextOffset;
  final String? sessionId;
  final int searchPage;
  final Map<String, int> searchPages;
  final Map<String, int> searchOffsets;
  final bool manjuSearchExhausted;
  final bool mangaSearchExhausted;
  final bool searchCanAdvance;
  final bool recommendExhausted;
  final bool hasMore;

  const _FetchedFeed({
    required this.items,
    this.cells = const [],
    this.tabs = const [],
    required this.nextOffset,
    required this.sessionId,
    required this.searchPage,
    this.searchPages = const {},
    this.searchOffsets = const {},
    this.manjuSearchExhausted = false,
    this.mangaSearchExhausted = false,
    this.searchCanAdvance = false,
    required this.recommendExhausted,
    required this.hasMore,
  });
}

class _Attempt<T> {
  final T? value;
  final Object? error;

  const _Attempt.value(T this.value) : error = null;
  const _Attempt.error(this.error) : value = null;
}

Future<_Attempt<T>> _attempt<T>(Future<T> future) async {
  try {
    return _Attempt<T>.value(await future);
  } catch (error) {
    return _Attempt<T>.error(error);
  }
}

/// The manju group of the combined feed, with the search cursor state that
/// continues it once the uncursored recommendation stream runs out.
typedef _AllManjuGroup = ({
  List<MediaItem> items,
  int? searchOffset,
  bool searchCanAdvance,
  bool searchExhausted,
  bool hasMore,
});

/// The manju group once the previous page already exhausted its search cursor:
/// empty, with no page left to advance to.
const _AllManjuGroup _emptyManjuGroup = (
  items: <MediaItem>[],
  searchOffset: null,
  searchCanAdvance: false,
  searchExhausted: true,
  hasMore: false,
);
