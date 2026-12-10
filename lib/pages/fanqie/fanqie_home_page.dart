/// 番茄首页（多源合映一期）：DS 首页槽位（nav.home）的落点。
///
/// 页面层按 DS 风格新写（不整搬凡人 home_page——它与凡人站表/源
/// 登记/网盘体耦合近四成），数据与组件全用凡人原件：homeProvider
/// 供流、首页组件簇（tab 条/英雄区/区块/魔蚁卡/骨架/状态）原样复用。
/// 分类 = 纯番茄六档（推荐/小说/短剧/漫剧/漫画/听书；2026-12-04
/// 用户令对齐鸿蒙影视，去掉「视频」档）。
///
/// 卡片点击分发：小说/漫画/听书 → DS 详情页（番茄虚拟站，见
/// fanqie_sites）；短剧/漫剧 → 二期（播放链未接，点按给中文
/// 提示，不假跳）。
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import '../../common/widgets/vod_card.dart';
import '../../common/widgets/vod_grid.dart';
import '../../models/fanqie/home_cell.dart';
import '../../models/fanqie/media_item.dart';
import '../../models/t4/t4.dart';
import '../../services/fanqie/api_client.dart';
import '../../services/fanqie/drama_adult_channel.dart';
import '../../services/fanqie/fanqie_tab_signal.dart';
import '../../services/fanqie/home_auto_refresh_gate.dart';
import '../../services/site/site_service.dart';
import '../../services/site/site_thumb_service.dart';
import '../../services/site/zone_browse_sources.dart';
import '../../services/site/zone_current_site_store.dart';
import '../../utils/site_zone.dart';
import '../shared/vod_entry.dart';
import '../shared/zone_source_dialog.dart';
import '../zone_browse/zone_browse_controller.dart';
import '../zone_browse/zone_browse_page.dart';
import 'fanqie_category_page.dart';
import 'fanqie_open.dart';
import 'fanqie_rank_page.dart';
import 'fanqie_search_page.dart';
import 'home_provider.dart';
import 'widgets/home_cell_blocks.dart';
import 'widgets/home_cell_renderers.dart';
import 'widgets/home_design.dart';
import 'widgets/home_feed_states.dart';
import 'widgets/home_hero.dart';
import 'widgets/home_moyi_card.dart';
import 'widgets/home_reading_row.dart';
import 'widgets/home_moyi_carousel.dart';
import 'widgets/home_shelf.dart';
import 'widgets/home_skeleton.dart';
import 'widgets/home_stream_footer.dart';
import 'widgets/home_tab_bar.dart';
import 'widgets/tab_swipe_area.dart';

class FanqieHomePage extends ConsumerStatefulWidget {
  const FanqieHomePage({super.key});

  @override
  ConsumerState<FanqieHomePage> createState() => _FanqieHomePageState();
}

class _FanqieHomePageState extends ConsumerState<FanqieHomePage>
    with WidgetsBindingObserver {
  final ScrollController _scroll = ScrollController();

  /// 自动刷新节流门（凡人口径，5 分钟）：页面创建时落定（构造即记
  /// 一次「刚刷过」——首载就是这一刷，紧接着的切回/回前台不叠加）。
  final HomeAutoRefreshGate _autoRefreshGate = HomeAutoRefreshGate();

  /// 成人档门禁随站表变：站表（装/卸站）与禁用集（禁用切换）的
  /// Rx 订阅，任一变化重算频道条显隐。worker 生命周期挂在常驻的
  /// SiteController 上，必须在 dispose 里亲手取消（仓库纪律）。
  Worker? _sitesWorker;
  Worker? _disabledWorker;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    registerDefaultHomeCells(
      // 完整榜单页（凡人 RankPage 口径，2026-12-02 移植批落地）：
      // 此前是「随二期接入」toast 占位，数据层早已备齐
      onOpenRankBoard: () => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const FanqieRankPage()),
      ),
      loadBoard: _loadRankPreview,
    );
    // 自动刷新（凡人口径，2026-12-02 用户两度报「首页要自动刷新」）：
    // 三个触发点——
    // ① 页面创建（冷启、进程被系统杀后重启进首页）：首帧后 load()；
    // ② 从别的页签切回首页：壳 switchTab 写 HomeForegroundSignal，
    //    本页订阅事件戳触发（壳是 LazyIndexedStack 保活、本页一进程
    //    只建一次，initState 不重跑，没有这条信号切回永不刷新）；
    // ③ App 从后台回前台（进程未死）：didChangeAppLifecycleState 的
    //    resumed 触发，且首页页签正选中、上层没有路由盖着才算数。
    // ②③ 都先过节流门（5 分钟，跳过不重置计时），再走
    // load(silent:)：快照/现内容先留屏、新数据到了整页换，失败
    // 静默不弹错。退出走 moveTaskToBack、进程常驻，「重开 App」
    // 多数不是冷启——②③ 才是日常真正命中的自动刷新。
    // - load() 本身是 stale-while-revalidate：本地快照（3 天 TTL）
    //   先顶上、网络回包换第一页，不清屏；
    // - 已选页签不动（load 只作用于 state.tabIndex）、滚动位置
    //   不重置（页面 ScrollController 与 load 解耦）；
    // - 手动刷新（下拉/右上角钮/错误重试）走 _manualRefresh：
    //   必刷，且完成时重置节流计时。
    WidgetsBinding.instance.addObserver(this);
    // 成人档进不进条取决于站池（装/卸成人短剧站、禁用切换都会改
    // 池）：盯住站表与禁用集，变化即重算（见 _onSitesChanged）。
    // SiteController 由 main 装配先于壳建页注册，与 _heroSliver
    // 直用 SiteController.to 同口径。
    _sitesWorker = ever<List<T4Site>>(
      SiteController.to.sites,
      (_) => _onSitesChanged(),
    );
    _disabledWorker = ever<Set<String>>(
      SiteController.to.disabledKeys,
      (_) => _onSitesChanged(),
    );
    HomeForegroundSignal.returnStamp.addListener(_onReturnedHome);
    // 区域浏览面选了番茄虚拟站的交接：在区域面点番茄条目 → 写
    // FanqieTabSignal → 壳切回首页 tab → 本页消费信号切对应 tab。
    FanqieTabSignal.pendingKind.addListener(_onFanqieTabRequest);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(homeProvider.notifier).load();
      _onFanqieTabRequest();
    });
  }

  @override
  void dispose() {
    _sitesWorker?.dispose();
    _disabledWorker?.dispose();
    WidgetsBinding.instance.removeObserver(this);
    HomeForegroundSignal.returnStamp.removeListener(_onReturnedHome);
    FanqieTabSignal.pendingKind.removeListener(_onFanqieTabRequest);
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _maybeAutoRefresh();
  }

  void _onReturnedHome() => _maybeAutoRefresh();

  /// 区域浏览面的番茄交接消费：按 kind 找 tab（identityOf 对位，
  /// 含服务端 tab 形态）并切过去；无信号/无对应 tab 静默。
  void _onFanqieTabRequest() {
    final kind = FanqieTabSignal.take();
    if (kind == null || !mounted) return;
    final notifier = ref.read(homeProvider.notifier);
    for (var i = 0; i < HomeNotifier.tabs.length; i++) {
      if (notifier.identityOf(i).kind == kind) {
        notifier.selectTab(i);
        return;
      }
    }
  }

  /// 成人档站池（本壳既有成人信号组池，判据单点在
  /// drama_adult_channel）：非空才进频道条——与其他成人面同一把
  /// 锁，本档不另造门禁；池空整档摘除、不留灰置占位（番茄原形态
  /// adultGatedChannels 同口径）。
  List<T4Site> _adultPool() => adultDramaPool(
    SiteController.to.activeSites,
    SiteThumbService.instance.lockedKeys,
  );

  /// 站表/禁用集变化：重算频道条显隐；正停在成人档而池变空时落回
  /// 推荐，不留一个进不去内容的选中档。
  void _onSitesChanged() {
    if (!mounted) return;
    final notifier = ref.read(homeProvider.notifier);
    if (notifier.isAdultTab(ref.read(homeProvider).tabIndex) &&
        _adultPool().isEmpty) {
      notifier.selectTab(0);
    }
    setState(() {});
  }

  /// 顶栏点选与横滑共用的选档入口：成人档池空时不进条，横滑落点
  /// 命中它就跳到它外侧的相邻档（与频道条显隐同一口径），不让
  /// 内容滑进一个条上不存在的档。
  void _selectHomeTab(int index) {
    final notifier = ref.read(homeProvider.notifier);
    var target = index;
    if (notifier.isAdultTab(index) && _adultPool().isEmpty) {
      final current = ref.read(homeProvider).tabIndex;
      target = index > current ? index + 1 : index - 1;
      if (target < 0 ||
          target >= HomeNotifier.tabs.length ||
          notifier.isAdultTab(target)) {
        return;
      }
    }
    notifier.selectTab(target);
  }

  /// 频道条可见下标：成人池非空全显（null）；池空只摘成人档一格，
  /// 其余下标不重排（delegate 的 visibleIndices 口径）。
  Set<int>? _homeVisibleIndices(HomeNotifier notifier) {
    if (_adultPool().isNotEmpty) return null;
    return {
      for (var i = 0; i < HomeNotifier.tabs.length; i++)
        if (i != notifier.adultTabIndex) i,
    };
  }

  /// 品牌行头像切源（番茄式，2026-12-04 21:01 用户令）：轮播上
  /// 方那条源切换条已整条摘除，切换入口收进品牌行——副标题显示
  /// 本区当前源名（本面当前源恒是番茄，显番茄虚拟站名），点头
  /// 像弹居中切换弹窗（showZoneSourceDialog）。挂载口径与旧条
  /// 一致：仅小说/漫画/听书区 tab、且区内有装入源时头像可点；
  /// 区内无装入源头像不可点（单源不弹空列表的既有口径：番茄就
  /// 是该区默认源，没有第二个源可切）。非区域 tab 头像不可点、
  /// 副标题维持分类名。
  Widget _heroSliver(HomeState state, String tabLabel) {
    final kind =
        ref.read(homeProvider.notifier).identityOf(state.tabIndex).kind;
    final zone = zoneForFanqieKind(kind);
    return SliverToBoxAdapter(
      child: Obx(() {
        // 同步段先快照站点表（Obx 依赖注册口径：恒读 Rx，不留零
        // 依赖分支）；SiteController 由 main 装配先于壳建页注册，
        // 与各页直用 SiteController.to 同口径，不另设守卫。
        final installed = zone == null
            ? const <T4Site>[]
            : sitesInZone(SiteController.to.activeSites, zone);
        final canSwitch = zone != null && installed.isNotEmpty;
        return HomeHero(
          onSearch: _openSearch,
          onRefresh: () => unawaited(_manualRefresh()),
          // 分类圆钮（凡人品牌行同位）：槽位一期已备、本批接真页
          onCategory: _openCategory,
          brandSubtitle: zone != null
              ? fanqieSiteForZone(zone)!.name
              : (tabLabel == '全部' ? '推荐' : tabLabel),
          onSiteTap: canSwitch ? () => _pickZoneSource(zone) : null,
        );
      }),
    );
  }

  /// 区域切换弹窗选源：番茄条目 = 已在番茄面，无动作；装入源记
  /// 账区域当前源后打开区域浏览面（分类/推荐/搜索跟随该源）。
  Future<void> _pickZoneSource(SiteZone zone) async {
    final entry = await showZoneSourceDialog(
      context,
      zone: zone,
      currentSiteKey: fanqieSiteForZone(zone)?.key,
    );
    if (entry == null || entry.isFanqie || !mounted) return;
    ZoneCurrentSiteStore.setKey(zone, entry.site.key);
    Get.to(
      () => ZoneBrowsePage(
        args: ZoneBrowseArgs(zone: zone, initialSite: entry.site),
      ),
    );
  }

  /// 自动刷新判断（切回首页/回前台共用）：首页没在台前（停在别的
  /// 页签退后台再回来）、上面盖着二级路由、节流窗没满——任一命中
  /// 直接跳过。
  void _maybeAutoRefresh() {
    if (!mounted) return;
    if (!HomeForegroundSignal.homeSelected.value) return;
    if (ModalRoute.of(context)?.isCurrent == false) return;
    if (!_autoRefreshGate.tryClaim()) return;
    unawaited(ref.read(homeProvider.notifier).load(silent: true));
  }

  /// 手动刷新：必刷整页，完成时重置自动刷新节流计时（凡人
  /// markRefreshed 口径——刚手刷过，切回/回前台不立刻再刷一次）。
  Future<void> _manualRefresh() async {
    await ref.read(homeProvider.notifier).load(manualRefresh: true);
    _autoRefreshGate.markRefreshed();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.extentAfter < 500) {
      unawaited(ref.read(homeProvider.notifier).loadMore());
    }
  }

  Future<List<MediaItem>> _loadRankPreview(String rankId, int algo) async {
    final board = await ApiClient.instance.rankBoard(
      rankId: rankId,
      algo: algo,
    );
    return [
      for (final entry in board.entries)
        if (entry.id.isNotEmpty) entry.toMediaItem(),
    ];
  }

  void _openSearch() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const FanqieSearchPage()),
    );
  }

  void _openCategory() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const FanqieCategoryPage()),
    );
  }

  /// 卡片分发见 fanqie_open.dart（与搜索页共用同一口径）。
  void _openItem(MediaItem item) => openFanqieItem(context, item);

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(homeProvider);
    final notifier = ref.read(homeProvider.notifier);
    final palette = HomePalette.of(context);
    final tabLabel =
        state.tabIndex >= 0 && state.tabIndex < HomeNotifier.tabs.length
        ? HomeNotifier.tabs[state.tabIndex]
        : '';
    return FanqiePageBackground(
      child: SafeArea(
        bottom: false,
        child: TabSwipeArea(
          index: state.tabIndex,
          count: HomeNotifier.tabs.length,
          onSelect: _selectHomeTab,
          child: RefreshIndicator(
            onRefresh: _manualRefresh,
            child: CustomScrollView(
              controller: _scroll,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                // 品牌行：头像切源（番茄式）＋副标题当前源名，见
                // _heroSliver；原轮播上方源切换条已摘（2026-12-04
                // 21:01 用户令）。
                _heroSliver(state, tabLabel),
                SliverPersistentHeader(
                  pinned: true,
                  delegate: HomeTabBarDelegate(
                    selectedIndex: state.tabIndex,
                    onSelect: _selectHomeTab,
                    visibleIndices: _homeVisibleIndices(notifier),
                    dark: palette.dark,
                  ),
                ),
                ..._contentSlivers(state),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _contentSlivers(HomeState state) {
    // 成人档自带内容面（站表跨站混合流），不走番茄区块管线，
    // 先于骨架/错误判读分流。
    if (ref.read(homeProvider.notifier).isAdultTab(state.tabIndex)) {
      return _adultSlivers(state);
    }
    if (state.isLoading && state.items.isEmpty && state.cells.isEmpty) {
      return const [
        SliverToBoxAdapter(child: HomeSkeleton()),
      ];
    }
    if (state.error != null && state.items.isEmpty && state.cells.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: HomeFeedError(
            headline: '加载失败',
            message: '番茄服务暂时连不上',
            detail: state.error!,
            onRetry: () => _manualRefresh(),
          ),
        ),
      ];
    }
    final slivers = <Widget>[];
    // 继续阅读行（凡人口径：仅推荐页签、有阅读史才出现、一行文字、
    // 可关持久化；2026-12-02 移植批补，一期 seam 收口）。
    if (state.tabIndex == 0) {
      slivers.add(
        SliverToBoxAdapter(child: HomeReadingRowSection(onOpen: _openItem)),
      );
    }
    // 推荐页魔蚁式大轮播：推荐流前若干张有封面的（组件口径原件）。
    if (state.tabIndex == 0) {
      final carousel = moyiCarouselItems(state.items);
      if (carousel.isNotEmpty) {
        slivers.add(
          SliverToBoxAdapter(
            child: MoyiHeroCarousel(items: carousel, onOpen: _openItem),
          ),
        );
      }
    }
    slivers.addAll(_cellSlivers(state));
    if (slivers.isEmpty) {
      // 无区块数据时用条目流兜底网格（凡人同口径）。
      final grid = _gridSliver(state, state.items);
      if (grid != null) slivers.add(grid);
    }
    if (slivers.isEmpty) {
      slivers.add(
        SliverToBoxAdapter(
          child: HomeFeedEmpty(
            title: '暂无内容',
            message: '这个分类暂时没有拉到内容，下拉刷新再试',
            actionLabel: '刷新',
            onRefresh: () => _manualRefresh(),
          ),
        ),
      );
      return slivers;
    }
    // 流尾：加载更多 / 重试 / 已显示全部。
    if (state.isLoadMore) {
      slivers.add(const SliverToBoxAdapter(child: HomeStreamFooter.loading()));
    } else if (!state.hasMore && state.items.isNotEmpty) {
      slivers.add(const SliverToBoxAdapter(child: HomeStreamFooter.done()));
    }
    return slivers;
  }

  /// 成人档内容面（番茄原形态对位）：三列海报格、与看剧/漫剧同一
  /// 张 VodCard；点开走 openVod 统一分发落原站详情链，不新造详情
  /// 页。加载文案「正在刷新内容」、空态「暂无内容」与原形态同词；
  /// 下拉刷新走页面级 RefreshIndicator → load() 重新组池洗牌。
  List<Widget> _adultSlivers(HomeState state) {
    final entries = state.adultEntriesTabIndex == state.tabIndex
        ? state.adultEntries
        : const <AdultDramaEntry>[];
    if (state.isLoading && entries.isEmpty) {
      return const [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(),
                SizedBox(height: 12),
                Text('正在刷新内容'),
              ],
            ),
          ),
        ),
      ];
    }
    if (state.error != null && entries.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: HomeFeedError(
            headline: '加载失败',
            message: '成人短剧暂时拉不到内容',
            detail: state.error!,
            onRetry: () => _manualRefresh(),
          ),
        ),
      ];
    }
    if (entries.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: HomeFeedEmpty(
            title: '暂无内容',
            message: '成人短剧站暂时没有拉到内容，下拉刷新再试',
            actionLabel: '刷新',
            onRefresh: () => _manualRefresh(),
          ),
        ),
      ];
    }
    return [
      SliverLayoutBuilder(
        builder: (context, constraints) => SliverPadding(
          padding: const EdgeInsets.all(8),
          sliver: SliverGrid.builder(
            gridDelegate: vodGridDelegate(
              constraints.crossAxisExtent,
              padding: const EdgeInsets.all(8),
            ),
            itemCount: entries.length,
            itemBuilder: (context, index) {
              final entry = entries[index];
              final remarks = entry.vod.vodRemarks.trim();
              return VodCard(
                vod: entry.vod,
                fanrenPoster: true,
                subtitle: remarks.isEmpty
                    ? entry.site.name
                    : '${entry.site.name} · $remarks',
                onTap: () => openVod(
                  context,
                  entry.site,
                  entry.vod,
                  onAction: (_) {},
                ),
              );
            },
          ),
        ),
      ),
    ];
  }

  /// 区块管线（凡人口径）：登记过的区块（排行榜 511）自绘；网格块
  /// （384/385）的卡按当前分类种类过滤、去重后并成一个网格。
  List<Widget> _cellSlivers(HomeState state) {
    if (state.cells.isEmpty) return const [];
    if (state.cellsTabIndex != null && state.cellsTabIndex != state.tabIndex) {
      return const [];
    }
    final tabName = HomeNotifier.tabs[state.tabIndex];
    final kind = state.tabIndex == 0
        ? 'book'
        : HomeNotifier.tabKinds[tabName];
    final slivers = <Widget>[];
    final entries = <MediaItem>[];
    final seen = <String>{};
    var rendered = false;
    for (final cell in state.cells) {
      final custom = HomeCellRenderers.handles(cell.showType)
          ? HomeCellRenderers.build(context, cell, onOpen: _openItem)
          : null;
      if (custom != null) {
        slivers.add(SliverToBoxAdapter(child: custom));
        rendered = true;
        continue;
      }
      if (!isHomeGridBlock(cell)) continue;
      for (final item in homeCellEntries(cell)) {
        if (kind != null && item.kind != kind) continue;
        if (!seen.add('${item.kind}:${item.id}')) continue;
        entries.add(item);
      }
    }
    if (entries.isNotEmpty) {
      slivers.add(
        SliverToBoxAdapter(
          child: HomeSectionHeader(
            title: state.tabIndex == 0 ? '猜你想看' : tabName,
          ),
        ),
      );
      final grid = _gridSliver(state, entries);
      if (grid != null) slivers.add(grid);
      rendered = true;
    }
    return rendered ? slivers : const [];
  }

  Widget? _gridSliver(HomeState state, List<MediaItem> items) {
    if (items.isEmpty) return null;
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(homeGutter, 4, homeGutter, 8),
      sliver: SliverGrid.builder(
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 132,
          mainAxisSpacing: 14,
          crossAxisSpacing: 12,
          childAspectRatio: 0.52,
        ),
        itemCount: items.length,
        itemBuilder: (context, index) {
          final item = items[index];
          return MoyiMediaCard(item: item, onTap: () => _openItem(item));
        },
      ),
    );
  }
}
