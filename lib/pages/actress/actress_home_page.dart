import 'dart:async';

import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/density.dart';
import 'package:ds_player/common/t4_image.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/actress/actress_favorites.dart';
import 'package:ds_player/services/actress/actress_library_db.dart';
import 'package:ds_player/services/actress/actress_merge_service.dart';
import 'package:ds_player/services/actress/actress_models.dart';
import 'package:ds_player/services/actress/actress_module_manager.dart';
import 'package:ds_player/services/actress/actress_online_service.dart';
import 'package:ds_player/services/actress/actress_prefs.dart';
import 'package:ds_player/utils/app_colors.dart';

import 'actress_browse_pages.dart';
import 'actress_db_focus.dart';
import 'actress_db_manage_page.dart';
import 'actress_local_db_view.dart';
import 'actress_favorites_page.dart';
import 'actress_ranking_page.dart';
import 'actress_settings_page.dart';
import 'actress_search_page.dart';
import 'actress_widgets.dart';
import 'actress_work_page.dart';

/// 演员库模块主页（壳内页签，模块装上且外观开关开时才挂载）。
/// 构成照火蚁演员库首页（用户 2026-12-02 17:51 令＋截图
/// 17936，只搬版式与功能、配色走多源合映令牌）：顶部搜索框
/// （提示「搜索 番号、影片、演员」，齿轮已摘——2026-12-04
/// 21:01 用户令，演员库设置并入右上角菜单）；五入口瓦片
/// 一排——全部 / 女优 / 排行榜 / 本地数据库 / 收藏（排行榜
/// 与收藏是真页真账；本地数据库不跳页、同页切到本地库面，
/// 用户 2026-12-04 令对齐鸿蒙番茄功能行五件）；分类胶囊行
/// （选中态主色浅底、点选原地切墙）；
/// 「全部作品」段头＋右侧「按发行日期」；作品卡带收藏星。
/// 内容全走合并层（17:11 令删本地/在线分段）：一人一次、
/// 一作一卡、卡打来源标记。没导库时本地侧为空、在线侧照常
/// 合并展示，页顶给导入引导。
class ActressHomePage extends StatefulWidget {
  const ActressHomePage({super.key});

  @override
  State<ActressHomePage> createState() => _ActressHomePageState();
}

class _ActressHomePageState extends State<ActressHomePage> {
  final _online = ActressOnlineService();
  final _merge = ActressMergeService();
  var _loading = true;
  var _loadFailed = false;
  var _hasDb = false;
  ActressCounts? _counts;
  var _categories = <ActressMergedCategory>[];
  var _localCategories = <({String name, int count})>[];
  var _tags = <({String name, int count})>[];
  var _latest = <ActressMergedWork>[];
  var _localLatest = <ActressWork>[];
  var _topAvatar = '';
  var _onlineSiteCount = 0;

  /// 作品墙当前分类（''＝全部）：胶囊行点选原地切墙。
  var _wallCategory = '';

  /// 本地库面开关（功能行「本地数据库」）：true 时本页内容
  /// 区切到本地库面（不跳页），点「全部」切回合并墙。切回
  /// 靠功能行在场：功能行必须两个面都挂载（合并面在
  /// _mergedBody 内、本地库面在 build 的切面分支内）——只
  /// 挂合并面时，一进本地库面切回分支就点不到（2026-12-05
  /// 23:11 真机实报「回不到演员库首页」的根因，本批已补挂）。
  var _showLocalDb = false;

  /// 本地库面刷新代次：功能行再点已选中的「本地数据库」、
  /// 或从数据库管理页回到本地库面时递增，本地库面据此重读
  /// 登记账（进面＝自动读账，不留旧快照）。
  var _localDbRefreshToken = 0;
  final _wallCache = <String, List<ActressMergedWork>>{};
  var _wallLoading = false;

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
    _onlineSiteCount = ActressPrefs.onlineEnabled.value
        ? _online.onlineSitesInOrder().length
        : 0;
    // 有没有本地库按解析口径（槽优先＋标准位置自动挂载），
    // 不再只认导入槽——自动挂载直读的库同样点亮本地侧。
    final resolution = await ActressLibraryDb.instance.resolveLibrary();
    _hasDb = resolution.hasLibrary;
    if (_hasDb) {
      final db = await ActressLibraryDb.instance.open();
      final shape = ActressLibraryDb.instance.shape;
      if (db != null && shape != null) {
        final q = actressQueryFnOf(db);
        // 五项本地查询并行发（DB 优化批）：旧形串行 await，
        // 一项慢拖住整屏首帧。各项独立收口——单项失败只落
        // 该项空缺（计数为空、分类/标签/最新为空表，
        // 页面对应区块不出现），其余照常出，不把整页拖进
        // 失败态；库打不开/整体超时仍走 _load 的失败态
        // （25 秒总超时保留）。roster 一项只取榜首头像
        // （女优瓦片用），口径与合并批最终版一致。
        Future<T?> item<T>(Future<T> future) async {
          try {
            return await future;
          } catch (_) {
            return null;
          }
        }

        final results = await Future.wait<Object?>([
          item(actressCounts(q)),
          item(
            actressRoster(
              q,
              limit: 1,
              sort: ActressRosterSort.worksDesc,
            ),
          ),
          item(actressCategories(q, shape)),
          item(actressTags(q, shape, limit: 24)),
          item(actressWorks(q, shape, limit: 12)),
        ]);
        _counts = results[0] as ActressCounts?;
        final roster = (results[1] as List<ActressPerson>?) ?? [];
        _topAvatar = roster.isNotEmpty ? roster.first.avatar : '';
        _localCategories =
            (results[2] as List<({String name, int count})>?) ?? [];
        _tags = (results[3] as List<({String name, int count})>?) ?? [];
        _localLatest = (results[4] as List<ActressWork>?) ?? [];
      }
    }
    if (!mounted) return;
    _applyMerge();
    setState(() {
      _loading = false;
      _loadFailed = false;
    });
    // 在线侧懒合并：先出本地画面，在线拉到后整页合并刷新
    // （开关关时纯本地、不拉在线）。
    if (_onlineSiteCount > 0) {
      unawaited(_loadOnlineMerge());
    }
  }

  /// 本地数据（＋已拉到的在线数据）→ 合并层出展示行。
  List<({ActressWork work, T4Site? site})> _onlineWorksCache = const [];
  List<String> _onlineCategoryCache = const [];

  void _applyMerge() {
    _categories = mergeActressCategories(
      local: _localCategories,
      onlineNames: _onlineCategoryCache,
    );
    _latest = mergeActressWorks(
      local: _localLatest,
      online: _onlineWorksCache,
    );
  }

  Future<void> _loadOnlineMerge() async {
    try {
      final works = await _merge.onlineHomeWorks();
      final categories = await _merge.onlineCategoryNames();
      if (!mounted) return;
      _onlineWorksCache = works;
      _onlineCategoryCache = categories;
      _wallCache.clear();
      setState(_applyMerge);
      if (_wallCategory.isNotEmpty) {
        unawaited(_loadCategoryWall(_wallCategory));
      }
    } catch (_) {
      // 在线拉不到就保持纯本地合并结果，不挡主页（诚实降级）。
    }
  }

  List<ActressMergedWork> get _wallWorks =>
      _wallCategory.isEmpty
          ? _latest
          : (_wallCache[_wallCategory] ?? const []);

  Future<void> _loadCategoryWall(String category) async {
    if (_wallCache.containsKey(category)) return;
    setState(() => _wallLoading = true);
    var local = <ActressWork>[];
    final db = await ActressLibraryDb.instance.open();
    final shape = ActressLibraryDb.instance.shape;
    if (db != null && shape != null) {
      local = await actressWorks(
        actressQueryFnOf(db),
        shape,
        category: category,
        limit: 12,
      );
    }
    if (!mounted) return;
    // 本地先行（分类点击性能批）：本地分类查询是毫秒级，先
    // 把本地墙面挂上出画——旧口径要等在线分类（每站 20 秒
    // 预算、逐站串行）拉完才 setState，用户点分类后长时间
    // 转圈等的就是这一段（本地结果被在线拉取扣住）。在线到
    // 达后再合并刷新，与主页本地先行口径一致；最终合并内
    // 容与旧口径逐项相同。
    _wallCache[category] = mergeActressWorks(local: local, online: const []);
    if (_wallCategory == category) {
      setState(() => _wallLoading = false);
    }
    if (!ActressPrefs.onlineEnabled.value) return;
    final online = await _merge.onlineCategoryWorks(category, pg: 1);
    if (!mounted) return;
    _wallCache[category] = mergeActressWorks(local: local, online: online);
    if (_wallCategory == category) {
      setState(() => _wallLoading = false);
    }
  }

  void _pickWallCategory(String category) {
    if (category == _wallCategory) return;
    setState(() {
      _wallCategory = category;
      // 选中已缓存（或回「全部」）时没有新加载在跑：清掉
      // 上一个分类遗留的转圈标志，免空墙面悬挂转圈（原口
      // 径靠任意加载完成无条件清标志，这里按选中态精确清）。
      if (category.isEmpty || _wallCache.containsKey(category)) {
        _wallLoading = false;
      }
    });
    if (category.isNotEmpty) {
      unawaited(_loadCategoryWall(category));
    }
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
          // 右上角唯一设置入口：菜单两项——演员库设置（原搜索栏
          // 齿轮的去处，2026-12-04 21:01 用户令摘齿轮后并入此处）
          // 与数据库管理（原右上角直达项）。两去处都保留；演员库
          // 设置回来整页重读（与原齿轮行为一致）；数据库管理回来
          // 若正停在本地库面，递增刷新代次让本地库面重读登记账
          //（挂载账以盘上为准，不留旧快照）。
          PopupMenuButton<String>(
            icon: const Icon(Icons.storage_outlined, size: 20),
            tooltip: '演员库设置与数据库管理',
            onSelected: (value) {
              if (value == 'settings') {
                unawaited(_openSettings());
              } else if (value == 'db') {
                unawaited(_openDbManage());
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem<String>(
                value: 'settings',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.settings_outlined),
                  title: Text('演员库设置'),
                ),
              ),
              PopupMenuItem<String>(
                value: 'db',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.storage_outlined),
                  title: Text('数据库管理'),
                ),
              ),
            ],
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
                Expanded(
                  child: _showLocalDb
                      ? Column(
                          children: [
                            // 功能行在本地库面同样挂一份：回合并墙
                            // 的正路（「全部」瓦片的切回分支）就挂
                            // 在这行上；只挂合并面里，一切到本地库
                            // 面这行就被卸载、切回分支永远点不到，
                            // 用户困在本地库面出不来（2026-12-05
                            // 23:11 真机实报，本批根因）。
                            _entranceRow(context),
                            Expanded(
                              child: ActressLocalDbView(
                                refreshToken: _localDbRefreshToken,
                              ),
                            ),
                          ],
                        )
                      : _mergedBody(context),
                ),
              ],
            ),
    );
  }

  Widget _mergedBody(BuildContext context) {
    final stats = actressMergedStatsLine(
      local: _counts,
      onlineSiteCount: _onlineSiteCount,
    );
    final hasAny = _categories.isNotEmpty || _latest.isNotEmpty;
    if (!_hasDb && !hasAny) {
      return ActressEmptyState(
        icon: Icons.storage_outlined,
        message: '还没有导入演员库数据库，在线源也暂不可用。\n'
            '导入女优库的 .db / .sql（支持 .gz）后，名单、分类、作品都在这里。',
        actionText: '去导入数据库',
        onAction: () => unawaited(_openDbManage()),
      );
    }
    final wall = _wallWorks;
    return ListView(
      children: [
        _searchRow(context),
        if (stats.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(Ds.sp6, Ds.sp3, Ds.sp6, 0),
            child: Text(
              stats,
              style: TextStyle(
                fontSize: Ds.fsCaption,
                color: AppColors.text2,
              ),
            ),
          ),
        if (!_hasDb)
          Padding(
            padding: const EdgeInsets.fromLTRB(Ds.sp6, Ds.sp4, Ds.sp6, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '本地库还没导入，当前只展示在线内容。',
                    style: TextStyle(
                      fontSize: Ds.fsCaption,
                      color: AppColors.text2,
                    ),
                  ),
                ),
                TextButton(
                  style: Ds.compactButton(),
                  onPressed: () => unawaited(_openDbManage()),
                  child: const Text('去导入'),
                ),
              ],
            ),
          ),
        _entranceRow(context),
        if (_categories.isNotEmpty) _categoryPills(context),
        Padding(
          padding: const EdgeInsets.fromLTRB(Ds.sp6, Ds.sp6, Ds.sp6, Ds.sp3),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _wallCategory.isEmpty ? '全部作品' : _wallCategory,
                  style: TextStyle(
                    fontSize: Ds.fsTitle + 3,
                    fontWeight: FontWeight.w700,
                    color: AppColors.text1,
                  ),
                ),
              ),
              Text(
                '按发行日期',
                style: TextStyle(
                  fontSize: Ds.fsCaption,
                  color: AppColors.text2,
                ),
              ),
            ],
          ),
        ),
        if (_wallLoading && wall.isEmpty)
          const Padding(
            padding: EdgeInsets.all(Ds.sp6),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (wall.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(Ds.sp6, Ds.sp3, Ds.sp6, 0),
            child: Text(
              '这个分类暂时没有作品',
              style: TextStyle(
                fontSize: Ds.fsCaption,
                color: AppColors.text2,
              ),
            ),
          )
        else ...[
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: Ds.sp5),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: Ds.sp5,
              crossAxisSpacing: Ds.sp5,
              childAspectRatio: 0.55,
            ),
            itemCount: wall.length,
            itemBuilder: (context, i) => Obx(
              () => ActressAvWorkCard(
                merged: wall[i],
                isFavorite: ActressFavorites.isFavorite(wall[i]),
                onToggleFavorite: () =>
                    ActressFavorites.toggle(wall[i]),
                onTap: () => _openMergedWork(wall[i]),
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              style: Ds.compactButton(),
              onPressed: () => _openMergedWorks(
                _wallCategory.isEmpty
                    ? '全部作品'
                    : '分类：$_wallCategory',
                category: _wallCategory,
              ),
              child: const Text('查看全部'),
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
        const SizedBox(height: Ds.sp6),
      ],
    );
  }

  /// 进演员库设置（右上角菜单）：回来整页重读（排序/新库都
  /// 可能变）——原搜索栏齿轮的行为，齿轮摘除后由菜单项承接。
  /// 设置页里也能进管理页点挂载条目（选库焦点）：意图在时
  /// 回来同样切本地库面消费（见 _showLocalDbWithFocus）。
  Future<void> _openSettings() async {
    await Get.to(() => const ActressSettingsPage());
    if (!mounted) return;
    setState(() => _loading = true);
    unawaited(_load());
    _showLocalDbWithFocus();
  }

  /// 进数据库管理（右上角菜单与主页各「去导入」入口共用）：
  /// 回来时若正停在本地库面，递增刷新代次让本地库面重读
  /// 登记账（在管理页新挂/取消的库立刻算数）；不在本地库
  /// 面则维持原行为、不强制重读。管理页里点了某个挂载库
  /// 条目时（选库焦点在账），改走 _showLocalDbWithFocus：
  /// 切到本地库面并递增代次，本地库面重载时消费意图、在
  /// 本页选中该库换显（2026-12-05 13:27 令，选库不跳页）。
  Future<void> _openDbManage() async {
    await Get.to(() => const ActressDbManagePage());
    if (!mounted) return;
    if (_showLocalDbWithFocus()) return;
    if (_showLocalDb) {
      setState(() => _localDbRefreshToken++);
    }
  }

  /// 选库焦点在账时切本地库面＋递增刷新代次（意图本身留给
  /// 本地库面的重载消费）；不在账返回 false、页面不动。
  bool _showLocalDbWithFocus() {
    if (ActressDbFocus.peekPendingMountPath() == null) return false;
    setState(() {
      _showLocalDb = true;
      _localDbRefreshToken++;
    });
    return true;
  }

  /// 顶部搜索框（照火蚁首页顶栏形态）：搜索框是圆角浅底的
  /// 假输入框，点开演员库搜索页。原右端设置齿轮已按 2026-12-04
  /// 21:01 用户令摘除（与右上角入口重叠），去处并入右上角菜单。
  Widget _searchRow(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Ds.sp6, Ds.sp4, Ds.sp6, 0),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: () => Get.to(() => const ActressSearchPage()),
              borderRadius: BorderRadius.circular(Ds.rCapsule),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: Ds.sp5,
                  vertical: Ds.sp4,
                ),
                decoration: BoxDecoration(
                  color: AppColors.bgHover,
                  borderRadius: BorderRadius.circular(Ds.rCapsule),
                ),
                child: Row(
                  children: [
                    Icon(Icons.search, size: 18, color: AppColors.text2),
                    const SizedBox(width: Ds.sp3),
                    Text(
                      '搜索 番号、影片、演员',
                      style: TextStyle(
                        fontSize: Ds.fsBody,
                        color: AppColors.text2,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 五入口瓦片（照火蚁 _entranceRow 形态：圆角方块、图标在
  /// 上文字在下；出处 tree_104/lib/actress/actress_nvku_
  /// page.dart）：全部＝合并作品墙、女优＝名单页、排行榜＝
  /// 排行榜页、本地数据库＝同页切本地库面（不跳页，用户
  /// 2026-12-04 令）、收藏＝收藏页。女优瓦片图标位用榜首
  /// 演员头像（火蚁是前十轮播，多源合映用静态榜首，形态从简
  /// 已注报告）。
  Widget _entranceRow(BuildContext context) {
    Widget item({
      required Widget iconSlot,
      required String label,
      required VoidCallback onTap,
      bool selected = false,
    }) {
      return Expanded(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(Ds.r4),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: Ds.sp3),
            decoration: BoxDecoration(
              color: selected
                  ? AppColors.primary.withValues(alpha: 0.12)
                  : AppColors.bgSurface,
              borderRadius: BorderRadius.circular(Ds.r4),
              border: Border.all(
                color: selected ? AppColors.primary : AppColors.border,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                iconSlot,
                const SizedBox(height: Ds.sp2),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: Ds.fsCaption,
                    color: AppColors.text1,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    Widget iconOf(IconData icon) =>
        Icon(icon, color: AppColors.text1, size: 20);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Ds.sp6, Ds.sp5, Ds.sp6, 0),
      child: Row(
        children: [
          item(
            iconSlot: iconOf(Icons.grid_view_rounded),
            label: '全部',
            onTap: () {
              // 本地库面里点「全部」＝同页切回合并墙；墙上点
              // 「全部」维持原行为（进合并作品列表页）。
              if (_showLocalDb) {
                setState(() => _showLocalDb = false);
              } else {
                _openMergedWorks('全部作品');
              }
            },
          ),
          const SizedBox(width: Ds.sp4),
          item(
            iconSlot: _topAvatar.isEmpty
                ? iconOf(Icons.face_retouching_natural_outlined)
                : ClipOval(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: T4Image(_topAvatar, fit: BoxFit.cover),
                    ),
                  ),
            label: '女优',
            onTap: () => Get.to(() => const ActressRosterPage()),
          ),
          const SizedBox(width: Ds.sp4),
          item(
            iconSlot: iconOf(Icons.emoji_events_outlined),
            label: '排行榜',
            onTap: () => Get.to(() => const ActressRankingPage()),
          ),
          const SizedBox(width: Ds.sp4),
          item(
            iconSlot: iconOf(Icons.storage_rounded),
            label: '本地数据库',
            selected: _showLocalDb,
            // 点它＝显示＋刷新：已在本地库面时再点也递增代次，
            // 本地库面随即重读登记账（进面自动挂载口径）。
            onTap: () => setState(() {
              _showLocalDb = true;
              _localDbRefreshToken++;
            }),
          ),
          const SizedBox(width: Ds.sp4),
          item(
            iconSlot: iconOf(Icons.star_border_rounded),
            label: '收藏',
            onTap: () => Get.to(() => const ActressFavoritesPage()),
          ),
        ],
      ),
    );
  }

  /// 分类胶囊行（横滑）：全部＋合并分类，选中态主色浅底；
  /// 点选原地切作品墙（照火蚁首页胶囊选流的形态）。
  Widget _categoryPills(BuildContext context) {
    final labels = ['', for (final c in _categories) c.name];
    return Padding(
      padding: const EdgeInsets.only(top: Ds.sp5),
      child: SizedBox(
        height: 36,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: Ds.sp6),
          itemCount: labels.length,
          separatorBuilder: (_, _) => const SizedBox(width: Ds.sp3),
          itemBuilder: (context, i) {
            final name = labels[i];
            return ActressAvPill(
              label: name.isEmpty ? '全部' : name,
              selected: name == _wallCategory,
              onTap: () => _pickWallCategory(name),
            );
          },
        ),
      ),
    );
  }

  void _openMergedWork(ActressMergedWork merged) {
    if (merged.hasLocal) {
      Get.to(() => ActressWorkPage.local(vodId: merged.work.vodId));
    } else {
      Get.to(
        () => ActressWorkPage.online(work: merged.work, site: merged.site),
      );
    }
  }

  void _openMergedWorks(String title, {String category = ''}) {
    Get.to(
      () => ActressMergedWorksListPage(title: title, category: category),
    );
  }

  void _openLocalWorks(String title, {String tag = ''}) {
    // 键集分页（分类点击性能批）：标签作品深页走 vod_id 游
    // 标，免 OFFSET 随页深线性变慢。loader 按页顺序调用，
    // 游标＝上页末行；页码非顺序（回跳/重拉）时游标作废、
    // 退回 OFFSET 口径，结果集逐行不变。
    var cursorPage = 0;
    String? cursor;
    Get.to(
      () => ActressWorksListPage(
        title: title,
        loader: (page) async {
          final db = await ActressLibraryDb.instance.open();
          final shape = ActressLibraryDb.instance.shape;
          if (db == null || shape == null) return const [];
          if (page != cursorPage + 1) {
            cursor = null;
            cursorPage = 0;
          }
          final works = await actressWorks(
            actressQueryFnOf(db),
            shape,
            tag: tag,
            offset: (page - 1) * 60,
            limit: 60,
            afterVodId: cursor,
          );
          if (works.isNotEmpty) {
            cursor = works.last.vodId;
            cursorPage = page;
          }
          return works;
        },
      ),
    );
  }
}
