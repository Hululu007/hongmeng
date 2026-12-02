import 'dart:async';

import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/density.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/actress/actress_library_db.dart';
import 'package:ds_player/services/actress/actress_models.dart';
import 'package:ds_player/services/actress/actress_module_manager.dart';
import 'package:ds_player/services/actress/actress_online_service.dart';
import 'package:ds_player/services/actress/actress_prefs.dart';
import 'package:ds_player/utils/app_colors.dart';

import 'actress_browse_pages.dart';
import 'actress_db_manage_page.dart';
import 'actress_settings_page.dart';
import 'actress_person_page.dart';
import 'actress_search_page.dart';
import 'actress_widgets.dart';
import 'actress_work_page.dart';

/// 演员库模块主页（壳内页签，模块装上且外观开关开时才挂载）。
/// 两段：本地库（名单/分类/标签/最新——计数只数真入库的）与
/// 在线（1wk 主站 + 模块 py 源的分类框架；取数主链在作品
/// 详情里按番号走，JavDB 只兜底）。没导库时本地段给导入空态，
/// 在线段照常可用。
class ActressHomePage extends StatefulWidget {
  const ActressHomePage({super.key});

  @override
  State<ActressHomePage> createState() => _ActressHomePageState();
}

class _ActressHomePageState extends State<ActressHomePage> {
  final _service = ActressOnlineService();
  var _segment = 0;
  var _loading = true;
  var _loadFailed = false;
  var _hasDb = false;
  ActressCounts? _counts;
  var _roster = <ActressPerson>[];
  var _categories = <({String name, int count})>[];
  var _tags = <({String name, int count})>[];
  var _latest = <ActressWork>[];
  var _onlineSites = <T4Site>[];
  final _onlineCategories = <String, List<({String tid, String name})>>{};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  /// 整体收口：读库抛错或卡住都落失败态，不许无限转圈。
  Future<void> _load() async {
    try {
      await _loadInner().timeout(const Duration(seconds: 25));
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadFailed = true;
        });
      }
    }
  }

  void _retryLoad() {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    unawaited(_load());
  }

  Future<void> _loadInner() async {
    _onlineSites = _service.onlineSitesInOrder();
    _hasDb = await ActressLibraryDb.instance.hasDbFile();
    if (_hasDb) {
      final db = await ActressLibraryDb.instance.open();
      final shape = ActressLibraryDb.instance.shape;
      if (db != null && shape != null) {
        final q = actressQueryFnOf(db);
        _counts = await actressCounts(q);
        _roster = await actressRoster(
          q,
          limit: 12,
          sort: ActressPrefs.rosterSort.value,
        );
        _categories = await actressCategories(q, shape);
        _tags = await actressTags(q, shape, limit: 24);
        _latest = await actressWorks(q, shape, limit: 12);
      }
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _loadFailed = false;
    });
    // 在线分类懒拉（第一个站先行，其余点开段时按需）；
    // 在线段被设置关掉时不预拉。
    if (_onlineSites.isNotEmpty && ActressPrefs.onlineEnabled.value) {
      unawaited(_loadOnlineCategories(_onlineSites.first));
    }
  }

  Future<void> _loadOnlineCategories(T4Site site) async {
    if (_onlineCategories.containsKey(site.key)) return;
    final cats = await _service.categoriesOf(site);
    if (!mounted) return;
    setState(() => _onlineCategories[site.key] = cats);
  }

  @override
  Widget build(BuildContext context) {
    final manager = ActressModuleManager.isRegistered
        ? ActressModuleManager.instance
        : null;
    return Scaffold(
      appBar: AppBar(
        title: const Text('演员库'),
        actions: [
          IconButton(
            icon: const Icon(Icons.search, size: 20),
            tooltip: '搜索',
            onPressed: () => Get.to(() => const ActressSearchPage()),
          ),
          IconButton(
            icon: const Icon(Icons.storage_outlined, size: 20),
            tooltip: '数据库管理',
            onPressed: () => Get.to(() => const ActressDbManagePage()),
          ),
          IconButton(
            icon: const Icon(Icons.settings_outlined, size: 20),
            tooltip: '演员库设置',
            onPressed: () async {
              await Get.to(() => const ActressSettingsPage());
              // 设置页可能改了排序/导入了新库：回来整页重读。
              if (!mounted) return;
              setState(() => _loading = true);
              unawaited(_load());
            },
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadFailed
          ? ActressEmptyState(
              icon: Icons.cloud_off_outlined,
              message: '加载失败，网络或数据库读取出错',
              actionText: '重试',
              onAction: _retryLoad,
            )
          : Column(
              children: [
                if (manager != null && manager.descriptor.value == null)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(Ds.sp5),
                    color: AppColors.warning.withValues(alpha: 0.12),
                    child: Text(
                      '模块包描述读取失败：在线源不可用，本地库不受影响。',
                      style: TextStyle(
                        fontSize: Ds.fsCaption,
                        color: AppColors.text1,
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    Ds.sp6,
                    Ds.sp5,
                    Ds.sp6,
                    Ds.sp3,
                  ),
                  child: SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: 0, label: Text('本地库')),
                      ButtonSegment(value: 1, label: Text('在线')),
                    ],
                    selected: {_segment},
                    onSelectionChanged: (s) =>
                        setState(() => _segment = s.first),
                  ),
                ),
                Expanded(
                  child: _segment == 0 ? _localBody(context) : _onlineBody(context),
                ),
              ],
            ),
    );
  }

  Widget _localBody(BuildContext context) {
    if (!_hasDb) {
      return ActressEmptyState(
        icon: Icons.storage_outlined,
        message: '还没有导入演员库数据库。\n导入女优库的 .db / .sql（支持 .gz）后，'
            '名单、分类、作品都在这里。',
        actionText: '去导入数据库',
        onAction: () => Get.to(() => const ActressDbManagePage()),
      );
    }
    final counts = _counts;
    return ListView(
      children: [
        if (counts != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              Ds.sp6,
              Ds.sp4,
              Ds.sp6,
              0,
            ),
            child: Text(
              '本地库：${counts.videos} 部作品 · ${counts.actresses} 位演员'
              ' · ${counts.playUrls} 条播放地址',
              style: TextStyle(
                fontSize: Ds.fsCaption,
                color: AppColors.text2,
              ),
            ),
          ),
        if (_roster.isNotEmpty) ...[
          ActressSectionHeader(
            title: '演员名单',
            onMore: () => Get.to(() => const ActressRosterPage()),
          ),
          SizedBox(
            height: 118,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: Ds.sp6),
              itemCount: _roster.length,
              separatorBuilder: (_, _) => const SizedBox(width: Ds.sp5),
              itemBuilder: (context, i) => SizedBox(
                width: 76,
                child: ActressPersonCard(
                  person: _roster[i],
                  onTap: () => Get.to(
                    () => ActressPersonPage(person: _roster[i]),
                  ),
                ),
              ),
            ),
          ),
        ],
        if (_categories.isNotEmpty) ...[
          const ActressSectionHeader(title: '分类'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Ds.sp6),
            child: ActressFilterGrid(
              items: [
                for (final c in _categories)
                  (label: c.name, sub: '${c.count} 部', value: c.name),
              ],
              onTap: (name) =>
                  _openLocalWorks('分类：$name', category: name),
            ),
          ),
        ],
        if (_tags.isNotEmpty) ...[
          const ActressSectionHeader(title: '标签'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Ds.sp6),
            child: ActressFilterGrid(
              items: [
                for (final t in _tags)
                  (label: t.name, sub: '${t.count} 部', value: t.name),
              ],
              onTap: (name) => _openLocalWorks('标签：$name', tag: name),
            ),
          ),
        ],
        if (_latest.isNotEmpty) ...[
          const ActressSectionHeader(title: '最新作品'),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: Ds.sp5),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: Ds.sp5,
              crossAxisSpacing: Ds.sp5,
              childAspectRatio: 0.52,
            ),
            itemCount: _latest.length,
            itemBuilder: (context, i) => ActressWorkCard(
              work: _latest[i],
              onTap: () => Get.to(
                () => ActressWorkPage.local(vodId: _latest[i].vodId),
              ),
            ),
          ),
        ],
        const SizedBox(height: Ds.sp6),
      ],
    );
  }

  void _openLocalWorks(
    String title, {
    String category = '',
    String tag = '',
  }) {
    Get.to(
      () => ActressWorksListPage(
        title: title,
        loader: (page) async {
          final db = await ActressLibraryDb.instance.open();
          final shape = ActressLibraryDb.instance.shape;
          if (db == null || shape == null) return const [];
          return actressWorks(
            actressQueryFnOf(db),
            shape,
            category: category,
            tag: tag,
            offset: (page - 1) * 60,
            limit: 60,
          );
        },
      ),
    );
  }

  Widget _onlineBody(BuildContext context) {
    if (!ActressPrefs.onlineEnabled.value) {
      return ActressEmptyState(
        icon: Icons.cloud_off_outlined,
        message: '在线源已在演员库设置里关闭。\n本地库不受影响，需要在线分类时去设置里打开。',
        actionText: '去设置打开',
        onAction: () async {
          await Get.to(() => const ActressSettingsPage());
          if (!mounted) return;
          setState(() => _loading = true);
          unawaited(_load());
        },
      );
    }
    final oneWk = _service.findOneWkSite();
    if (_onlineSites.isEmpty) {
      return const ActressEmptyState(
        icon: Icons.cloud_off_outlined,
        message: '没有可用的在线源：站点里没找到 1wk 站，模块包也没带在线源。\n'
            '作品详情仍可按番号走 JavDB 兜底取信息与磁力。',
      );
    }
    return ListView(
      children: [
        if (oneWk == null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              Ds.sp6,
              Ds.sp4,
              Ds.sp6,
              0,
            ),
            child: Text(
              '提示：站点里没找到 1wk 站，在线段先用模块源；'
              '作品详情取数会按 1wk → 模块源 → JavDB 的顺序走。',
              style: TextStyle(
                fontSize: Ds.fsCaption,
                color: AppColors.text2,
              ),
            ),
          ),
        for (final site in _onlineSites) ...[
          ActressSectionHeader(
            title: site.name,
            trailing: oneWk?.key == site.key ? '主站（1wk）' : '模块源',
          ),
          Builder(
            builder: (context) {
              final cats = _onlineCategories[site.key];
              if (cats == null) {
                unawaited(_loadOnlineCategories(site));
                return const Padding(
                  padding: EdgeInsets.symmetric(horizontal: Ds.sp6),
                  child: Text('分类加载中…'),
                );
              }
              if (cats.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.symmetric(horizontal: Ds.sp6),
                  child: Text('这个源暂时没拉到分类'),
                );
              }
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: Ds.sp6),
                child: ActressFilterGrid(
                  items: [
                    for (final c in cats)
                      (label: c.name, sub: '', value: c.tid),
                  ],
                  onTap: (tid) {
                    final cat = cats.firstWhere((c) => c.tid == tid);
                    Get.to(
                      () => ActressWorksListPage(
                        title: '${site.name} · ${cat.name}',
                        localItems: false,
                        site: site,
                        loader: (page) async {
                          final result = await _service.categoryWorks(
                            site,
                            tid,
                            pg: page,
                          );
                          return result.works;
                        },
                      ),
                    );
                  },
                ),
              );
            },
          ),
        ],
        const SizedBox(height: Ds.sp6),
      ],
    );
  }
}
