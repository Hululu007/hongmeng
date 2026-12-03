import 'dart:async';

import 'package:ds_player/common/t4_image.dart';
import 'package:ds_player/common/widgets/states.dart';
import 'package:ds_player/models/common/theme/ds_skin.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/shared/home_site_feed.dart';
import 'package:ds_player/pages/shared/site_picker_sheet.dart';
import 'package:ds_player/pages/shared/vod_entry.dart';
import 'package:ds_player/pages/shell/shell_page.dart' show ShellController;
import 'package:ds_player/pages/vod/vod_controller.dart';
import 'package:ds_player/router/app_pages.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/t4/t4_client.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/utils/ds_skin_store.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// DS 形态首页脸（DS 内核对齐第四段，清单 I2）：变身包界面段
/// homeLayoutKey='ds' 时壳子首页槽位换上此脸，恢复内置回番茄
/// 首页。构成按 DS 官方 1.2.7 档案自写——皮肤 home 段变体集
/// （hero carouselStack / header sectionTitle·compactPill·minimal /
/// chips underline·outline·segmented / filters follow·inlineRows /
/// section bar·dot·accent·plain / grid）与 UI-DESIGN §1 的产品
/// 构成（轮播横幅→分类胶囊→板块头→三列海报网格）双据。
///
/// 数据走现行站点体系唯一口：首页源（SiteController.homeSite，
/// 未指定跟随点播当前源）+ HomeSiteFeed 快照（与搜索页同一收敛
/// 点，TTL/单飞/换源失效现成），分类页内浏览走 T4Client
/// .category——不另起数据账。皮肤在用时消费其 home/cards/
/// tokens 令牌，无皮肤时用官方实物众数缺省（DsSkinHomeSpec
/// .defaults）。
///
/// 工具行语义：homeMode/layout/source 为官方 7 件皮肤全同的
/// 三件——homeMode＝页内模式切换（精选⇄分类）、layout＝页内
/// 版式切换（网格⇄列表）、source＝首页源选择；search/history/
/// favorite/categories/filters 在官方动作 id 集内、皮肤声明时
/// 同法渲染（档案未载其细节语义，按现行 DS 风格自拟并在报告
/// 登记）。
/// UiActions id：ds_home.source / ds_home.search / ds_home.mode /
/// ds_home.layout / ds_home.retry
class DsHomePage extends StatefulWidget {
  const DsHomePage({super.key});

  @override
  State<DsHomePage> createState() => _DsHomePageState();
}

class _DsHomePageState extends State<DsHomePage> {
  Worker? _homeKeyWorker;
  Worker? _currentWorker;

  T4Site? _site;
  bool _loading = true;
  String? _error;
  HomeResult? _home;

  /// 页内模式：false＝精选（hero＋推荐），true＝分类浏览。
  bool _categoryMode = false;
  int _categoryIndex = -1;
  Map<String, String> _filterSel = const {};
  List<T4Vod> _categoryItems = const [];
  bool _categoryLoading = false;

  /// 页内版式：'grid' 网格 / 'list' 列表。
  String _layout = 'grid';

  final PageController _heroController = PageController();
  Timer? _heroTimer;
  int _heroPage = 0;

  @override
  void initState() {
    super.initState();
    UiActions.bindScope('ds_home', {
      'ds_home.source': () => unawaited(_pickSource()),
      'ds_home.search': () => Get.toNamed(Routes.search),
      'ds_home.mode': _toggleMode,
      'ds_home.layout': _toggleLayout,
      'ds_home.retry': () => unawaited(_reload(force: true)),
    });
    _homeKeyWorker = ever<String?>(
      SiteController.to.homeSiteKey,
      (_) => unawaited(_reload()),
    );
    _currentWorker = ever<T4Site?>(SiteController.to.current, (_) {
      if ((SiteController.to.homeSiteKey.value ?? '').isEmpty) {
        unawaited(_reload());
      }
    });
    unawaited(_reload());
  }

  @override
  void dispose() {
    UiActions.unbindOwner('ds_home');
    _homeKeyWorker?.dispose();
    _currentWorker?.dispose();
    _heroTimer?.cancel();
    _heroController.dispose();
    super.dispose();
  }

  DsSkin? get _skin => DsSkinStore.activeSkin;

  DsSkinHomeSpec _spec(bool dark) =>
      _skin?.homeSpec(dark: dark) ?? DsSkinHomeSpec.defaults;

  DsSkinTokens? _tokens(bool dark) => _skin?.tokensFor(dark: dark);

  List<T4Vod> get _heroItems {
    final list = _home?.list ?? const <T4Vod>[];
    final withPic = [for (final v in list) if (v.vodPic.isNotEmpty) v];
    final src = withPic.length >= 2 ? withPic : list;
    return src.take(5).toList();
  }

  Future<void> _reload({bool force = false}) async {
    final site = SiteController.to.homeSite;
    _site = site;
    if (site == null) {
      if (mounted) {
        setState(() {
          _loading = false;
          _home = null;
          _error = null;
        });
      }
      return;
    }
    if (mounted) setState(() => _loading = true);
    try {
      final res = await HomeSiteFeed.instance.snapshot(site, force: force);
      if (!mounted) return;
      if (res == null) {
        setState(() {
          _loading = false;
          _error = '首页加载失败，请稍后重试';
        });
        return;
      }
      setState(() {
        _loading = false;
        _error = null;
        _home = res;
        // 换源后分类集可能变小：下标收敛，空集回精选模式
        if (_categoryMode && res.classes.isEmpty) {
          _categoryMode = false;
        } else if (_categoryIndex >= res.classes.length) {
          _categoryIndex = res.classes.length - 1;
        }
      });
      _syncHeroTimer();
      if (_categoryMode) unawaited(_loadCategory());
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '首页加载失败，请检查网络或换个源试试';
      });
    }
  }

  Future<void> _loadCategory() async {
    final site = _site;
    final home = _home;
    if (site == null || home == null) return;
    if (_categoryIndex < 0 || _categoryIndex >= home.classes.length) return;
    final cls = home.classes[_categoryIndex];
    setState(() => _categoryLoading = true);
    try {
      final page = await T4Client(site).category(
        tid: cls.typeId,
        pg: 1,
        ext: _filterSel,
      );
      if (!mounted) return;
      setState(() {
        _categoryLoading = false;
        _categoryItems = page.list;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _categoryLoading = false;
        _categoryItems = const [];
      });
      SmartDialog.showToast('分类加载失败，请稍后重试');
    }
  }

  void _syncHeroTimer() {
    _heroTimer?.cancel();
    final items = _heroItems;
    if (items.length < 2 || _categoryMode) return;
    final dark = AppColors.isDark;
    final spec = _spec(dark);
    final curve = dsSkinCurve(_tokens(dark)?.motion?.curve);
    _heroTimer = Timer.periodic(
      Duration(milliseconds: spec.heroIntervalMs),
      (_) {
        if (!mounted || !_heroController.hasClients) return;
        final next = (_heroPage + 1) % items.length;
        unawaited(
          _heroController.animateToPage(
            next,
            duration: const Duration(milliseconds: 450),
            curve: curve,
          ),
        );
      },
    );
  }

  Future<void> _pickSource() async {
    final picked = await showSitePicker(
      context,
      applyCurrent: false,
      title: '选择首页源',
      currentSiteKey: SiteController.to.homeSite?.key,
    );
    if (picked == null) return;
    SiteController.to.setHomeSiteKey(picked.key);
  }

  void _toggleMode() {
    if (_categoryMode) {
      setState(() => _categoryMode = false);
      _syncHeroTimer();
      return;
    }
    final classes = _home?.classes ?? const [];
    if (classes.isEmpty) {
      SmartDialog.showToast('当前源没有分类');
      return;
    }
    _selectCategory(_categoryIndex >= 0 ? _categoryIndex : 0);
  }

  void _toggleLayout() {
    setState(() => _layout = _layout == 'grid' ? 'list' : 'grid');
  }

  void _selectCategory(int index) {
    setState(() {
      _categoryMode = true;
      _categoryIndex = index;
      _filterSel = const {};
      _categoryItems = const [];
    });
    _heroTimer?.cancel();
    unawaited(_loadCategory());
  }

  void _backToRecommend() {
    setState(() => _categoryMode = false);
    _syncHeroTimer();
  }

  void _openVod(T4Vod vod) {
    final site = _site;
    if (site == null) return;
    unawaited(
      openVod(
        context,
        site,
        vod,
        onAction: (signal) {
          if (signal.refresh) unawaited(_reload(force: true));
        },
      ),
    );
  }

  void _openInVodTab() {
    if (!Get.isRegistered<ShellController>()) return;
    ShellController.to.switchToId('nav.vod');
    if (Get.isRegistered<VodController>()) {
      unawaited(VodController.to.switchTab(_categoryMode ? _categoryIndex + 1 : 0));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final spec = _spec(dark);
    final tokens = _tokens(dark);
    final gradient = spec.canvasMode == 'gradient'
        ? tokens?.gradients['canvas']?.toLinearGradient()
        : null;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.bgApp,
        gradient: gradient,
      ),
      child: _body(context, cs, spec, tokens),
    );
  }

  Widget _body(
    BuildContext context,
    ColorScheme cs,
    DsSkinHomeSpec spec,
    DsSkinTokens? tokens,
  ) {
    if (_loading && _home == null) {
      return const Center(child: LoadingDance());
    }
    if (_site == null) {
      return ErrorRetry(
        '暂无可用片源，先去添加或启用一个源',
        onRetry: () => unawaited(_reload()),
        secondaryLabel: '选择片源',
        onSecondary: () => unawaited(_pickSource()),
      );
    }
    if (_error != null && _home == null) {
      return ErrorRetry(
        _error!,
        onRetry: () => unawaited(_reload(force: true)),
        secondaryLabel: '切换片源',
        onSecondary: () => unawaited(_pickSource()),
      );
    }
    final home = _home;
    if (home == null) {
      return ErrorRetry(
        '首页加载失败，请稍后重试',
        onRetry: () => unawaited(_reload(force: true)),
      );
    }
    final padH = tokens?.density?.padH ?? 14;
    final items = _categoryMode ? _categoryItems : home.list;
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: _header(context, cs, spec, tokens, padH),
        ),
        if (!_categoryMode && _heroItems.isNotEmpty)
          SliverToBoxAdapter(
            child: _hero(context, cs, spec, tokens, padH),
          ),
        SliverToBoxAdapter(child: _chips(context, cs, spec, tokens, padH)),
        if (_categoryMode)
          SliverToBoxAdapter(
            child: _filters(context, cs, spec, tokens, padH),
          ),
        SliverToBoxAdapter(
          child: _sectionHeader(context, cs, spec, tokens, padH, items.length),
        ),
        if (_categoryMode && _categoryLoading)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: LoadingDance()),
            ),
          )
        else if (items.isEmpty)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: EmptyState('暂无内容'),
            ),
          )
        else if (_layout == 'list')
          _listSliver(context, spec, tokens, items, padH)
        else
          _gridSliver(context, spec, tokens, items, padH),
        if (_categoryMode && items.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(padH, 4, padH, 20),
              child: SizedBox(
                height: 40,
                child: FilledButton.tonal(
                  onPressed: _openInVodTab,
                  child: const Text('在点播页查看全部'),
                ),
              ),
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 12)),
      ],
    );
  }

  // ===== 页眉（站源名＋工具行，构成对 UI-DESIGN §1 与皮肤 header 段） =====

  Widget _header(
    BuildContext context,
    ColorScheme cs,
    DsSkinHomeSpec spec,
    DsSkinTokens? tokens,
    double padH,
  ) {
    final siteName = _site?.name ?? '片源';
    Widget title;
    switch (spec.headerVariant) {
      case 'compactPill':
        title = InkWell(
          onTap: () => unawaited(_pickSource()),
          borderRadius: BorderRadius.circular(999),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: AppColors.bgHover,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.dns, size: 15, color: AppColors.primary),
                const SizedBox(width: 6),
                Text(
                  siteName,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.text1,
                  ),
                ),
                Icon(Icons.arrow_drop_down, size: 16, color: AppColors.text3),
              ],
            ),
          ),
        );
      case 'minimal':
        title = InkWell(
          onTap: () => unawaited(_pickSource()),
          child: Text(
            siteName,
            style: TextStyle(fontSize: 13, color: AppColors.text2),
          ),
        );
      default: // sectionTitle
        title = InkWell(
          onTap: () => unawaited(_pickSource()),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    siteName,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: AppColors.text1,
                    ),
                  ),
                  Icon(Icons.arrow_drop_down, size: 18, color: AppColors.text3),
                ],
              ),
              Text(
                '点击站源名切换站源',
                style: TextStyle(fontSize: 11, color: AppColors.text3),
              ),
            ],
          ),
        );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(padH, 12, padH, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: title),
          for (final item in spec.toolbar) _toolbarButton(item),
        ],
      ),
    );
  }

  Widget _toolbarButton(String item) {
    final IconData icon;
    final String tip;
    final VoidCallback action;
    switch (item) {
      case 'homeMode':
        icon = Icons.swap_horiz;
        tip = '首页模式';
        action = _toggleMode;
      case 'layout':
        icon = _layout == 'grid' ? Icons.view_list : Icons.grid_view;
        tip = '切换版式';
        action = _toggleLayout;
      case 'source':
        icon = Icons.dns;
        tip = '切换站源';
        action = () => unawaited(_pickSource());
      case 'search':
        icon = Icons.search;
        tip = '搜索';
        action = () {
          Get.toNamed(Routes.search);
        };
      case 'history':
        icon = Icons.history;
        tip = '历史';
        action = () {
          Get.toNamed(Routes.history);
        };
      case 'favorite':
        icon = Icons.favorite_border;
        tip = '收藏';
        action = () {
          Get.toNamed(Routes.favorite);
        };
      case 'categories':
        icon = Icons.category_outlined;
        tip = '分类';
        action = _toggleMode;
      case 'filters':
      case 'filter':
        icon = Icons.tune;
        tip = '筛选';
        action = _toggleMode;
      default:
        icon = Icons.more_horiz;
        tip = item;
        action = () {};
    }
    return IconButton(
      tooltip: tip,
      icon: Icon(icon, size: 20, color: AppColors.text2),
      onPressed: action,
    );
  }

  // ===== 轮播横幅（hero carouselStack） =====

  Widget _hero(
    BuildContext context,
    ColorScheme cs,
    DsSkinHomeSpec spec,
    DsSkinTokens? tokens,
    double padH,
  ) {
    final items = _heroItems;
    final radius = tokens?.shapes?.cover ?? 12;
    return Padding(
      padding: EdgeInsets.fromLTRB(padH, 8, padH, 4),
      child: SizedBox(
        height: spec.heroHeight,
        child: Stack(
          children: [
            PageView.builder(
              controller: _heroController,
              itemCount: items.length,
              onPageChanged: (i) => setState(() => _heroPage = i),
              itemBuilder: (context, i) {
                final vod = items[i];
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(radius),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        T4Image(vod.vodPic, fit: BoxFit.cover),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.transparent,
                                AppColors.scrim,
                              ],
                            ),
                          ),
                        ),
                        Positioned(
                          left: 12,
                          right: 12,
                          bottom: 10,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                vod.vodName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                              if (vod.vodRemarks.isNotEmpty)
                                Text(
                                  vod.vodRemarks,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Colors.white.withValues(alpha: 0.75),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Material(
                          color: Colors.transparent,
                          child: InkWell(onTap: () => _openVod(vod)),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            if (items.length > 1)
              Positioned(
                right: 10,
                bottom: 10,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < items.length; i++)
                      Container(
                        width: i == _heroPage ? 14 : 6,
                        height: 6,
                        margin: const EdgeInsets.only(left: 4),
                        decoration: BoxDecoration(
                          color: i == _heroPage
                              ? AppColors.primary
                              : Colors.white.withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ===== 分类胶囊行（chips 变体） =====

  Widget _chips(
    BuildContext context,
    ColorScheme cs,
    DsSkinHomeSpec spec,
    DsSkinTokens? tokens,
    double padH,
  ) {
    final classes = _home?.classes ?? const <T4Category>[];
    if (classes.isEmpty) return const SizedBox.shrink();
    final chipType = tokens?.type['chip'];
    final chipHeight = tokens?.density?.chipHeight ?? 36;
    final labels = ['推荐', for (final c in classes) c.name];
    return SizedBox(
      height: chipHeight + 14,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.fromLTRB(padH, 7, padH, 7),
        itemCount: labels.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final selected =
              _categoryMode ? _categoryIndex == i - 1 : i == 0;
          return _chip(
            spec.chipsVariant,
            labels[i],
            selected: selected,
            height: chipHeight,
            fontSize: chipType?.size ?? 13,
            fontWeight: chipType?.fontWeight ?? FontWeight.w600,
            onTap: () => i == 0 ? _backToRecommend() : _selectCategory(i - 1),
          );
        },
      ),
    );
  }

  Widget _chip(
    String variant,
    String label, {
    required bool selected,
    required double height,
    required double fontSize,
    required FontWeight fontWeight,
    required VoidCallback onTap,
  }) {
    final text = Text(
      label,
      style: TextStyle(
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: switch (variant) {
          'segmented' => selected ? AppColors.onAccent : AppColors.text2,
          _ => selected ? AppColors.primary : AppColors.text2,
        },
      ),
    );
    final Widget inner = switch (variant) {
      'underline' => Container(
          height: height,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected ? AppColors.primary : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          child: Center(child: text),
        ),
      'segmented' => Container(
          height: height,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: selected ? AppColors.primary : AppColors.bgHover,
            borderRadius: BorderRadius.circular(height / 2),
          ),
          child: Center(child: text),
        ),
      _ => Container(
          // outline（缺省）
          height: height,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: selected
                ? AppColors.primary.withValues(alpha: 0.10)
                : Colors.transparent,
            border: Border.all(
              color: selected ? AppColors.primary : AppColors.border,
            ),
            borderRadius: BorderRadius.circular(height / 2),
          ),
          child: Center(child: text),
        ),
    };
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(height / 2),
      child: inner,
    );
  }

  // ===== 筛选行（filters 变体，分类模式内） =====

  Widget _filters(
    BuildContext context,
    ColorScheme cs,
    DsSkinHomeSpec spec,
    DsSkinTokens? tokens,
    double padH,
  ) {
    final home = _home;
    if (home == null || _categoryIndex < 0) return const SizedBox.shrink();
    final cls = home.classes[_categoryIndex];
    final groups = home.filters[cls.typeId] ?? const <T4FilterGroup>[];
    if (groups.isEmpty) return const SizedBox.shrink();
    Widget groupRow(T4FilterGroup g) {
      return Padding(
        padding: EdgeInsets.fromLTRB(padH, 2, 0, 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 7, right: 8),
              child: Text(
                g.name,
                style: TextStyle(fontSize: 12, color: AppColors.text3),
              ),
            ),
            Expanded(
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final opt in g.options)
                    _filterChip(g, opt),
                ],
              ),
            ),
          ],
        ),
      );
    }

    if (spec.filtersVariant == 'inlineRows') {
      // inlineRows：每组一行（组名列＋选项换行平铺）
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [for (final g in groups) groupRow(g)],
      );
    }
    // follow：筛选跟在分类行下方——每组压成单行横滑（组名领头）
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final g in groups)
          Padding(
            padding: EdgeInsets.fromLTRB(padH, 2, 0, 2),
            child: SizedBox(
              height: 30,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 6, right: 8),
                    child: Text(
                      g.name,
                      style: TextStyle(fontSize: 12, color: AppColors.text3),
                    ),
                  ),
                  for (final opt in g.options)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: _filterChip(g, opt),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _filterChip(T4FilterGroup group, T4FilterOption opt) {
    final selected = (_filterSel[group.key] ?? '') == opt.value ||
        (opt.value.isEmpty && !_filterSel.containsKey(group.key));
    return InkWell(
      onTap: () {
        final next = Map<String, String>.from(_filterSel);
        if (opt.value.isEmpty) {
          next.remove(group.key);
        } else {
          next[group.key] = opt.value;
        }
        setState(() => _filterSel = next);
        unawaited(_loadCategory());
      },
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.primary.withValues(alpha: 0.10)
              : Colors.transparent,
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.border,
          ),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          opt.label,
          style: TextStyle(
            fontSize: 12,
            color: selected ? AppColors.primary : AppColors.text2,
          ),
        ),
      ),
    );
  }

  // ===== 板块头（section 变体） =====

  Widget _sectionHeader(
    BuildContext context,
    ColorScheme cs,
    DsSkinHomeSpec spec,
    DsSkinTokens? tokens,
    double padH,
    int count,
  ) {
    final classes = _home?.classes ?? const <T4Category>[];
    final title = _categoryMode &&
            _categoryIndex >= 0 &&
            _categoryIndex < classes.length
        ? classes[_categoryIndex].name
        : '推荐';
    final typeSpec = tokens?.type['section'];
    final titleStyle = TextStyle(
      fontSize: typeSpec?.size ?? 15,
      fontWeight: typeSpec?.fontWeight ?? FontWeight.w700,
      color: spec.sectionVariant == 'accent'
          ? AppColors.primary
          : AppColors.text1,
    );
    final marker = switch (spec.sectionVariant) {
      'bar' => Container(
          width: 3.5,
          height: 16,
          decoration: BoxDecoration(
            color: AppColors.primary,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      'dot' => Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(
            color: AppColors.primary,
            shape: BoxShape.circle,
          ),
        ),
      _ => null,
    };
    return Padding(
      padding: EdgeInsets.fromLTRB(padH, 10, padH, 8),
      child: Row(
        children: [
          if (marker != null) ...[marker, const SizedBox(width: 7)],
          Text(title, style: titleStyle),
          const SizedBox(width: 8),
          Text(
            '共 $count 部',
            style: TextStyle(fontSize: 11, color: AppColors.text3),
          ),
        ],
      ),
    );
  }

  // ===== 网格 / 列表 =====

  Widget _gridSliver(
    BuildContext context,
    DsSkinHomeSpec spec,
    DsSkinTokens? tokens,
    List<T4Vod> items,
    double padH,
  ) {
    final width = MediaQuery.sizeOf(context).width;
    final count = (width / 118).floor().clamp(3, 7);
    final cardSpec = _skin?.cardSpec(spec.gridCard);
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(padH, 0, padH, 8),
      sliver: SliverGrid(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: count,
          mainAxisSpacing: spec.gridSpacingY,
          crossAxisSpacing: spec.gridSpacingX,
          childAspectRatio: spec.gridAspect,
        ),
        delegate: SliverChildBuilderDelegate(
          (context, i) => _gridCard(context, items[i], cardSpec, tokens),
          childCount: items.length,
        ),
      ),
    );
  }

  Widget _gridCard(
    BuildContext context,
    T4Vod vod,
    DsSkinCardSpec? cardSpec,
    DsSkinTokens? tokens,
  ) {
    final radius = cardSpec?.radius ?? tokens?.shapes?.cover ?? 12;
    final overlay = cardSpec?.overlay;
    final titleStyle = TextStyle(
      fontSize: cardSpec?.title?.size ?? 12.5,
      fontWeight: cardSpec?.title?.fontWeight ?? FontWeight.w700,
      color: overlay != null
          ? (cardSpec?.title?.color ?? Colors.white)
          : AppColors.text1,
    );
    final metaStyle = TextStyle(
      fontSize: cardSpec?.meta?.size ?? 11,
      fontWeight: cardSpec?.meta?.fontWeight ?? FontWeight.w400,
      color: overlay != null
          ? (cardSpec?.meta?.color ?? Colors.white.withValues(alpha: 0.75))
          : AppColors.text3,
    );
    final cover = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Stack(
        fit: StackFit.expand,
        children: [
          T4Image(
            vod.vodPic,
            fit: BoxFit.cover,
            cacheWidth: (240 * MediaQuery.devicePixelRatioOf(context)).round(),
          ),
          if (overlay != null && overlay.colors.length >= 2)
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: overlay.colors,
                ),
              ),
            ),
          if (overlay != null)
            Positioned(
              left: overlay.padding != null && overlay.padding!.isNotEmpty
                  ? overlay.padding![0]
                  : 8,
              right: overlay.padding != null && overlay.padding!.length > 2
                  ? overlay.padding![2]
                  : 8,
              bottom: overlay.padding != null && overlay.padding!.length > 3
                  ? overlay.padding![3]
                  : 8,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    vod.vodName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: titleStyle,
                  ),
                  if (vod.vodRemarks.isNotEmpty)
                    Text(
                      vod.vodRemarks,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: metaStyle,
                    ),
                ],
              ),
            ),
          if (overlay == null && vod.vodRemarks.isNotEmpty)
            Positioned(
              right: 6,
              bottom: 6,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  vod.vodRemarks,
                  style: const TextStyle(fontSize: 10, color: Colors.white),
                ),
              ),
            ),
        ],
      ),
    );
    return InkWell(
      onTap: () => _openVod(vod),
      borderRadius: BorderRadius.circular(radius),
      child: overlay != null
          ? cover
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: cover),
                const SizedBox(height: 5),
                Text(
                  vod.vodName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: titleStyle,
                ),
                if (vod.vodRemarks.isNotEmpty)
                  Text(
                    vod.vodRemarks,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: metaStyle,
                  ),
              ],
            ),
    );
  }

  Widget _listSliver(
    BuildContext context,
    DsSkinHomeSpec spec,
    DsSkinTokens? tokens,
    List<T4Vod> items,
    double padH,
  ) {
    final cardSpec = _skin?.cardSpec('list');
    final radius = cardSpec?.radius ?? tokens?.shapes?.card ?? 12;
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(padH, 0, padH, 8),
      sliver: SliverList(
        delegate: SliverChildBuilderDelegate(
          (context, i) {
            final vod = items[i];
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: InkWell(
                onTap: () => _openVod(vod),
                borderRadius: BorderRadius.circular(radius),
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppColors.bgSurface,
                    borderRadius: BorderRadius.circular(radius),
                    border: AppColors.cardBorder,
                    boxShadow: AppColors.cardShadow,
                  ),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(radius * 0.7),
                        child: SizedBox(
                          width: 104,
                          height: 66,
                          child: T4Image(vod.vodPic, fit: BoxFit.cover),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              vod.vodName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: cardSpec?.title?.size ?? 13.5,
                                fontWeight: cardSpec?.title?.fontWeight ??
                                    FontWeight.w700,
                                color: cardSpec?.title?.color ?? AppColors.text1,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              [
                                if (vod.vodRemarks.isNotEmpty) vod.vodRemarks,
                                if (vod.vodClass.isNotEmpty) vod.vodClass,
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: cardSpec?.meta?.size ?? 11,
                                color: cardSpec?.meta?.color ?? AppColors.text3,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_right, size: 18, color: AppColors.text3),
                    ],
                  ),
                ),
              ),
            );
          },
          childCount: items.length,
        ),
      ),
    );
  }
}
