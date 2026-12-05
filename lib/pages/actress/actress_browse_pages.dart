import 'dart:async';

import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/actress/actress_favorites.dart';
import 'package:ds_player/services/actress/actress_library_db.dart';
import 'package:ds_player/services/actress/actress_merge_service.dart';
import 'package:ds_player/services/actress/actress_models.dart';
import 'package:ds_player/services/actress/actress_prefs.dart';

import 'actress_person_page.dart';
import 'actress_widgets.dart';
import 'actress_work_page.dart';

/// 演员库名单页（合并版，照火蚁演员列表）：AvTabText 筛选行
/// （全部＋合并分类，没有的维度不硬造）＋3 列方形头像卡。
/// 名单走合并层：一人一次、计数取大、卡带来源标记；本地分
/// 页流式合并在线名单池（在线独有人只在第一页并入，后续页
/// 只给本地行补双标，不重复出人）。计数口径——本地侧只数真
/// 入库的（actressRoster 按名聚合 video_actress 关联）。
///
/// **本地先行口径（与主页/分类墙一致）**：本地名单与本地分
/// 类页签先行出画，在线池/在线分类名在后台回来后才合并刷
/// 新——旧口径把第一页与页签都扣在在线池返回之后，在线源
/// 一站卡死（底层取页无统一超时）就整页永久转圈、页签永远
/// 只剩「全部」（2026-12-05 真机实报）。在线全灭时本地名单
/// 照常显示，只在页签行下给一行中文说明。
class ActressRosterPage extends StatefulWidget {
  const ActressRosterPage({super.key});

  @override
  State<ActressRosterPage> createState() => _ActressRosterPageState();
}

class _ActressRosterPageState extends State<ActressRosterPage> {
  final _merge = ActressMergeService();
  var _tabs = <String>['全部'];
  var _tab = '全部';
  var _tabsGen = 0;

  /// 网格代次：页签/排序变化与在线池到达都推进它，ValueKey
  /// 换代让 ActressPagedGrid 从第一页重拉（与本地库面的刷新
  /// 代次同一手法）。
  var _gridEpoch = 0;

  /// loader 已服务到的最大页码。在线池到达时若用户还停在
  /// 第一页（≤1），换代合并刷新；已经翻到深页就不换代打断
  /// 滚动——在线独有人在下次切页签/重进本页时并入（深页本
  /// 来也只出本地行，在线独有人恒归第一页）。
  var _pagesServed = 0;

  /// 在线名单池：future 只发一次；快照 null = 还没回来，
  /// loader 先用本地行出画；回来后（含全灭回空）落快照，
  /// loader 从此走完整合并口径。
  Future<List<ActressPerson>>? _poolFuture;
  List<ActressPerson>? _poolSnapshot;

  /// 分类在线池（按分类名存），口径同名单池。
  final _categoryPools = <String, Future<List<ActressPerson>>>{};
  final _categorySnapshots = <String, List<ActressPerson>>{};

  /// 在线提示行：在线开着、有在线源、池回来却是空（全灭）
  /// 时才有内容；本地名单照常显示，不拿它挡画。
  var _onlineNotice = '';

  @override
  void initState() {
    super.initState();
    unawaited(_loadTabs());
    _ensurePool();
  }

  bool get _onlineOn => ActressPrefs.onlineEnabled.value;

  Future<void> _loadTabs() async {
    final gen = ++_tabsGen;
    var localCats = <({String name, int count})>[];
    final db = await ActressLibraryDb.instance.open();
    final shape = ActressLibraryDb.instance.shape;
    if (db != null && shape != null) {
      localCats = await actressCategories(actressQueryFnOf(db), shape);
    }
    if (!mounted || gen != _tabsGen) return;
    // 本地分类先行出片：页签不等在线分类名。
    setState(() {
      _tabs = [
        '全部',
        for (final c in mergeActressCategories(
          local: localCats,
          onlineNames: const [],
        ).take(12))
          c.name,
      ];
    });
    if (!_onlineOn) return;
    final onlineNames = await _merge.onlineCategoryNames();
    if (!mounted || gen != _tabsGen) return;
    setState(() {
      _tabs = [
        '全部',
        for (final c in mergeActressCategories(
          local: localCats,
          onlineNames: onlineNames,
        ).take(12))
          c.name,
      ];
      // 合并后当前页签若不在表内（本地分类序位移的极端情
      // 形），回落「全部」，免网格拿着不存在的页签空转。
      if (!_tabs.contains(_tab)) _tab = '全部';
    });
  }

  /// 发起在线名单池（只发一次）并挂落定处理：落快照、更新
  /// 提示行、还停在第一页时换代合并刷新。
  void _ensurePool() {
    if (!_onlineOn || _poolFuture != null) return;
    final future = _merge.onlinePeoplePool();
    _poolFuture = future;
    unawaited(() async {
      List<ActressPerson> pool;
      try {
        pool = await future;
      } catch (_) {
        // 单源失败已在服务层逐个吞掉，这里兜的是聚合层意
        // 外：按空池落定，本地名单不受影响。
        pool = const [];
      }
      _poolSnapshot = pool;
      if (!mounted) return;
      _refreshOnlineNotice();
      if (_pagesServed <= 1) setState(() => _gridEpoch++);
    }());
  }

  void _refreshOnlineNotice() {
    final pool = _poolSnapshot;
    final notice = actressRosterOnlineNotice(
      onlineOn: _onlineOn,
      poolSettled: pool != null,
      poolEmpty: pool?.isEmpty ?? false,
      hasOnlineSites: _merge.online.onlineSitesInOrder().isNotEmpty,
    );
    if (notice != _onlineNotice) {
      setState(() => _onlineNotice = notice);
    }
  }

  /// 发起某分类的在线池（只发一次），落定处理同名单池。
  void _ensureCategoryPool(String category) {
    if (!_onlineOn || _categoryPools.containsKey(category)) return;
    final future = () async {
      final works = <ActressWork>[];
      for (var pg = 1; pg <= 2; pg++) {
        final entries = await _merge.onlineCategoryWorks(category, pg: pg);
        works.addAll([for (final e in entries) e.work]);
      }
      return actressPeopleFromWorks(works);
    }();
    _categoryPools[category] = future;
    unawaited(() async {
      List<ActressPerson> pool;
      try {
        pool = await future;
      } catch (_) {
        pool = const [];
      }
      _categorySnapshots[category] = pool;
      if (!mounted) return;
      if (_tab == category && _pagesServed <= 1) {
        setState(() => _gridEpoch++);
      }
    }());
  }

  Future<List<ActressMergedPerson>> _loadPage(int page) async {
    if (page > _pagesServed) _pagesServed = page;
    final db = await ActressLibraryDb.instance.open();
    final shape = ActressLibraryDb.instance.shape;
    var local = <ActressPerson>[];
    List<ActressPerson> pool;
    if (_tab == '全部') {
      if (db != null) {
        local = await actressRoster(
          actressQueryFnOf(db),
          offset: (page - 1) * 60,
          limit: 60,
          sort: ActressPrefs.rosterSort.value,
        );
      }
      // 池没回来先用空池合并＝纯本地出画，不许等在线。
      pool = _poolSnapshot ?? const [];
    } else {
      if (db != null && shape != null) {
        local = await actressRosterInCategory(
          actressQueryFnOf(db),
          shape,
          category: _tab,
          offset: (page - 1) * 60,
          limit: 60,
        );
      }
      _ensureCategoryPool(_tab);
      pool = _categorySnapshots[_tab] ?? const [];
    }
    final merged = mergeActressPeople(local: local, online: pool);
    if (page == 1) return merged;
    // 后续页：在线独有人已在第一页并入，只保留本地行（含双标）。
    return [for (final m in merged) if (m.hasLocal) m];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('演员名单'),
        actions: [
          PopupMenuButton<ActressRosterSort>(
            tooltip: '排序',
            initialValue: ActressPrefs.rosterSort.value,
            onSelected: (sort) {
              if (sort == ActressPrefs.rosterSort.value) return;
              ActressPrefs.setRosterSort(sort);
              setState(() {
                _pagesServed = 0;
                _gridEpoch++;
              });
            },
            itemBuilder: (context) => const [
              PopupMenuItem(
                value: ActressRosterSort.worksDesc,
                child: Text('作品最多'),
              ),
              PopupMenuItem(
                value: ActressRosterSort.nameAsc,
                child: Text('按姓名'),
              ),
            ],
            icon: const Icon(Icons.sort),
          ),
        ],
      ),
      body: Column(
        children: [
          SizedBox(
            height: 40,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: _tabs.length,
              separatorBuilder: (_, _) => const SizedBox(width: 18),
              itemBuilder: (context, i) => ActressAvTabText(
                label: _tabs[i],
                selected: _tabs[i] == _tab,
                onTap: () => setState(() {
                  _tab = _tabs[i];
                  _pagesServed = 0;
                }),
              ),
            ),
          ),
          if (_onlineNotice.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _onlineNotice,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ),
          Expanded(
            child: ActressPagedGrid<ActressMergedPerson>(
              key: ValueKey('$_tab#$_gridEpoch'),
              crossAxisCount: 3,
              childAspectRatio: 0.66,
              emptyMessage: '演员库里还没有演员名单',
              loader: _loadPage,
              itemBuilder: (context, merged) => ActressAvPersonCard(
                merged: merged,
                onTap: () => Get.to(
                  () => ActressPersonPage(person: merged.person),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 合并作品墙（分类点进）：本地库该分类分页＋在线同名分类
/// 逐页拉、经合并层去重双标后同墙展示；跨页同作只留首现。
/// 在线开关关时纯本地。分页到底判据＝本地与在线同页皆空。
class ActressMergedWorksListPage extends StatefulWidget {
  const ActressMergedWorksListPage({
    super.key,
    required this.title,
    this.category = '',
  });

  final String title;
  final String category;

  @override
  State<ActressMergedWorksListPage> createState() =>
      _ActressMergedWorksListPageState();
}

class _ActressMergedWorksListPageState
    extends State<ActressMergedWorksListPage> {
  final _merge = ActressMergeService();
  final _seen = <String>{};
  var _cursor = 0;

  /// 本地键集游标（分类点击性能批）：上页本地末行 vod_id；
  /// _cursor 严格顺序递增（含整页重复跳页），游标链与偏移
  /// 页序逐行同序，深页成本恒定。pubdate 出序库形查询层自
  /// 动忽略游标、口径不变。
  String? _localCursor;

  Future<List<ActressMergedWork>> _loadPage(int _) async {
    while (true) {
      _cursor += 1;
      var local = <ActressWork>[];
      final db = await ActressLibraryDb.instance.open();
      final shape = ActressLibraryDb.instance.shape;
      if (db != null && shape != null) {
        local = await actressWorks(
          actressQueryFnOf(db),
          shape,
          category: widget.category,
          offset: (_cursor - 1) * 60,
          limit: 60,
          afterVodId: _localCursor,
        );
        if (local.isNotEmpty) {
          _localCursor = local.last.vodId;
        }
      }
      var online = const <({ActressWork work, T4Site? site})>[];
      if (ActressPrefs.onlineEnabled.value) {
        if (widget.category.isNotEmpty) {
          online = await _merge.onlineCategoryWorks(
            widget.category,
            pg: _cursor,
          );
        } else if (_cursor == 1) {
          // 「全部」墙：在线侧以首页推荐作品并入（只第一页，
          // 后续页本地全量分页接续）。
          online = await _merge.onlineHomeWorks();
        }
      }
      if (local.isEmpty && online.isEmpty) return const [];
      final merged = mergeActressWorks(local: local, online: online);
      final fresh = [
        for (final m in merged)
          if (_seen.add(actressWorkKeyOf(m.work))) m,
      ];
      if (fresh.isNotEmpty) return fresh;
      // 整页都是已见过的同作：继续翻下一页，不许误判到底。
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: ActressPagedGrid<ActressMergedWork>(
        crossAxisCount: 3,
        childAspectRatio: 0.55,
        emptyMessage: '暂无作品',
        loader: _loadPage,
        itemBuilder: (context, merged) => Obx(
          () => ActressAvWorkCard(
            merged: merged,
            isFavorite: ActressFavorites.isFavorite(merged),
            onToggleFavorite: () => ActressFavorites.toggle(merged),
            onTap: () => merged.hasLocal
                ? Get.to(
                    () => ActressWorkPage.local(vodId: merged.work.vodId),
                  )
                : Get.to(
                    () => ActressWorkPage.online(
                      work: merged.work,
                      site: merged.site,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// 作品列表页（本地分类/标签/演员/搜索与在线分类共用骨架）：
/// [localItems] 决定点进详情走本地库还是在线源。
class ActressWorksListPage extends StatelessWidget {
  const ActressWorksListPage({
    super.key,
    required this.title,
    required this.loader,
    this.localItems = true,
    this.site,
  });

  final String title;
  final ActressPageLoader<ActressWork> loader;
  final bool localItems;
  final T4Site? site;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ActressPagedGrid<ActressWork>(
        crossAxisCount: 3,
        childAspectRatio: 0.52,
        emptyMessage: '暂无作品',
        loader: loader,
        itemBuilder: (context, work) => ActressWorkCard(
          work: work,
          onTap: () => Get.to(
            () => localItems
                ? ActressWorkPage.local(vodId: work.vodId)
                : ActressWorkPage.online(work: work, site: site),
          ),
        ),
      ),
    );
  }
}
