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
class ActressRosterPage extends StatefulWidget {
  const ActressRosterPage({super.key});

  @override
  State<ActressRosterPage> createState() => _ActressRosterPageState();
}

class _ActressRosterPageState extends State<ActressRosterPage> {
  final _merge = ActressMergeService();
  var _tabs = <String>['全部'];
  var _tab = '全部';
  Future<List<ActressPerson>>? _poolFuture;
  final _categoryPools = <String, Future<List<ActressPerson>>>{};

  @override
  void initState() {
    super.initState();
    unawaited(_loadTabs());
  }

  bool get _onlineOn => ActressPrefs.onlineEnabled.value;

  Future<void> _loadTabs() async {
    var localCats = <({String name, int count})>[];
    final db = await ActressLibraryDb.instance.open();
    final shape = ActressLibraryDb.instance.shape;
    if (db != null && shape != null) {
      localCats = await actressCategories(actressQueryFnOf(db), shape);
    }
    var onlineNames = const <String>[];
    if (_onlineOn) {
      onlineNames = await _merge.onlineCategoryNames();
    }
    if (!mounted) return;
    final merged = mergeActressCategories(
      local: localCats,
      onlineNames: onlineNames,
    );
    setState(() {
      _tabs = ['全部', for (final c in merged.take(12)) c.name];
    });
  }

  Future<List<ActressPerson>> _pool() {
    return _poolFuture ??= _onlineOn
        ? _merge.onlinePeoplePool()
        : Future.value(const []);
  }

  Future<List<ActressPerson>> _categoryPool(String category) {
    return _categoryPools[category] ??= () async {
      if (!_onlineOn) return const <ActressPerson>[];
      final works = <ActressWork>[];
      for (var pg = 1; pg <= 2; pg++) {
        final entries = await _merge.onlineCategoryWorks(category, pg: pg);
        works.addAll([for (final e in entries) e.work]);
      }
      return actressPeopleFromWorks(works);
    }();
  }

  Future<List<ActressMergedPerson>> _loadPage(int page) async {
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
      pool = await _pool();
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
      pool = await _categoryPool(_tab);
    }
    final merged = mergeActressPeople(local: local, online: pool);
    if (page == 1) return merged;
    // 后续页：在线独有人已在第一页并入，只保留本地行（含双标）。
    return [for (final m in merged) if (m.hasLocal) m];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('演员名单')),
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
                onTap: () => setState(() => _tab = _tabs[i]),
              ),
            ),
          ),
          Expanded(
            child: ActressPagedGrid<ActressMergedPerson>(
              key: ValueKey(_tab),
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
