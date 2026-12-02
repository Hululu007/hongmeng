/// 番茄首页（鸿蒙一期）：DS 首页槽位（nav.home）的落点。
///
/// 页面层按 DS 风格新写（不整搬凡人 home_page——它与凡人站表/源
/// 登记/网盘体耦合近四成），数据与组件全用凡人原件：homeProvider
/// 供流、首页组件簇（tab 条/英雄区/区块/魔蚁卡/骨架/状态）原样复用。
/// 分类 = 纯番茄七档（推荐/小说/短剧/漫剧/漫画/听书/视频）。
///
/// 卡片点击分发：小说/漫画/听书 → DS 详情页（番茄虚拟站，见
/// fanqie_sites）；短剧/漫剧/视频 → 二期（播放链未接，点按给中文
/// 提示，不假跳）。
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/fanqie/home_cell.dart';
import '../../models/fanqie/media_item.dart';
import '../../services/fanqie/api_client.dart';
import 'fanqie_open.dart';
import 'fanqie_search_page.dart';
import 'home_provider.dart';
import 'widgets/home_cell_blocks.dart';
import 'widgets/home_cell_renderers.dart';
import 'widgets/home_design.dart';
import 'widgets/home_feed_states.dart';
import 'widgets/home_hero.dart';
import 'widgets/home_moyi_card.dart';
import 'widgets/home_moyi_carousel.dart';
import 'widgets/home_shelf.dart';
import 'widgets/home_skeleton.dart';
import 'widgets/home_stream_footer.dart';
import 'widgets/home_tab_bar.dart';
import 'widgets/moyi_detail_theme.dart';
import 'widgets/tab_swipe_area.dart';

class FanqieHomePage extends ConsumerStatefulWidget {
  const FanqieHomePage({super.key});

  @override
  ConsumerState<FanqieHomePage> createState() => _FanqieHomePageState();
}

class _FanqieHomePageState extends ConsumerState<FanqieHomePage> {
  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    registerDefaultHomeCells(
      onOpenRankBoard: () =>
          SmartDialog.showToast('完整榜单页随二期接入'),
      loadBoard: _loadRankPreview,
    );
    // 自动刷新（凡人口径，2026-12-02 用户报「首页没有自动刷新」补回）：
    // 凡人 HomePage 在 initState 首帧后调一次 load()，鸿蒙移植时漏掉
    // 这一句——冷启/进程重启后首页只剩旧快照（或空态），必须手点
    // 刷新钮才换。触发口径与凡人逐项一致：
    // - 触发点只有「页面创建」（冷启、进程被系统杀后重启进首页）；
    //   壳是 LazyIndexedStack 保活、本页一进程只建一次，所以切到
    //   别的页签再回来不重拉、App 从后台回前台（进程未死）也不刷；
    // - load() 本身是 stale-while-revalidate：本地快照（3 天 TTL）
    //   先顶上、网络回包换第一页，不清屏；
    // - 已选页签不动（load 只作用于 state.tabIndex）、滚动位置
    //   不重置（页面 ScrollController 与 load 解耦）；
    // - 手动刷新钮（右上角）与下拉刷新保持原样（manualRefresh）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(homeProvider.notifier).load();
    });
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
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
          onSelect: notifier.selectTab,
          child: RefreshIndicator(
            onRefresh: () => notifier.load(manualRefresh: true),
            child: CustomScrollView(
              controller: _scroll,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(
                  child: HomeHero(
                    onSearch: _openSearch,
                    onRefresh: () =>
                        unawaited(notifier.load(manualRefresh: true)),
                    brandSubtitle: tabLabel == '全部' ? '推荐' : tabLabel,
                  ),
                ),
                SliverPersistentHeader(
                  pinned: true,
                  delegate: HomeTabBarDelegate(
                    selectedIndex: state.tabIndex,
                    onSelect: notifier.selectTab,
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
    final notifier = ref.read(homeProvider.notifier);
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
            onRetry: () => notifier.load(manualRefresh: true),
          ),
        ),
      ];
    }
    final slivers = <Widget>[];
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
            onRefresh: () => notifier.load(manualRefresh: true),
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
