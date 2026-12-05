import 'dart:async';

import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/density.dart';
import 'package:ds_player/services/actress/actress_library_db.dart';
import 'package:ds_player/services/actress/actress_models.dart';
import 'package:ds_player/services/actress/mounted_library.dart';
import 'package:ds_player/utils/app_colors.dart';

import 'actress_db_focus.dart';
import 'actress_db_manage_page.dart';
import 'actress_mounted_pages.dart';
import 'actress_widgets.dart';
import 'actress_work_page.dart';

/// 「本地数据库」同页切面（用户 2026-12-04 21:03/21:04 令：
/// 功能行五件里排行榜右边的独立入口，**点它不跳页、直接在
/// 本页面显示**）：演员库主页切到本地库面——状态行（导入库/
/// 自动挂载：<路径>/还没找到本地库＋认不过的候选带中文原因）
/// ＋纯本地作品网格＋挂载库同页内嵌浏览。点「全部」同页切
/// 回合并墙（主页侧接线）。
///
/// 数据全走既有单点：工作库经 ActressLibraryDb 解析（槽优
/// 先＋MYTV/db 自动挂载直读），挂载库经 MountedLibraryStore
/// 登记账＋ActressMountedBrowseView 内嵌浏览（与独立挂载页
/// 同一份实现），不另立第二本账。
///
/// 刷新接线（2026-12-05 挂载不显修复，照番茄回面必刷口径）：
/// 本面每次（重）载都走登记账的显式重读（reload，读盘上最
/// 新账）；从本面的「数据库管理」回来即重载；主页递增
/// [refreshToken]（右上角菜单进管理页返回、或功能行再点已
/// 选中的「本地数据库」）时 didUpdateWidget 同样触发重载——
/// 进面＝自动读账、自动开库，不留一次性快照。
///
/// 选库焦点（2026-12-05 13:27 令「选择数据库不能跳转页面，
/// 要在当前页面显示」）：管理页点挂载条目不再跳独立浏览
/// 页，改登记 ActressDbFocus 一次性意图后返回；本面每次
/// （重）载在 _load 里消费意图，命中即切「挂载库」子面并
/// 选中该库、内容本页换显（决策走纯函数
/// actressMountSelectionFor，见 actress_db_focus.dart）。
class ActressLocalDbView extends StatefulWidget {
  const ActressLocalDbView({super.key, this.refreshToken = 0});

  /// 主页持有的刷新代次：变了就重跑 _load（回面/再点触发）。
  final int refreshToken;

  @override
  State<ActressLocalDbView> createState() => _ActressLocalDbViewState();
}

class _ActressLocalDbViewState extends State<ActressLocalDbView> {
  var _loading = true;
  ActressLibraryResolution? _resolution;
  ActressCounts? _counts;
  var _mounts = <MountedLibraryEntry>[];

  /// 子面：0 本地作品 / 1 挂载库。
  var _tab = 0;
  MountedLibraryEntry? _selectedMount;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant ActressLocalDbView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshToken != widget.refreshToken) {
      unawaited(_load());
    }
  }

  /// （重）载：登记账走显式重读（盘上最新账）；重载时不回退
  /// 整页转圈——_loading 只在首载为真，旧内容保留到新数据到
  /// 再整段换上。选中条目在新账里还在就保留（浏览面按路径
  /// 做 key，不重开），不在了回落第一条。
  Future<void> _load() async {
    final resolution = await ActressLibraryDb.instance.resolveLibrary();
    ActressCounts? counts;
    if (resolution.hasLibrary) {
      final db = await ActressLibraryDb.instance.open();
      if (db != null) {
        try {
          counts = await actressCounts(actressQueryFnOf(db));
        } catch (_) {
          counts = null;
        }
      }
    }
    final mounts = await MountedLibraryStore.instance.reload();
    if (!mounted) return;
    // 选中决策（纯函数 actressMountSelectionFor）：选库焦点
    // 命中优先——切「挂载库」子面选中该库本页换显；没焦点
    // 时上次选中按路径保留、失效回落第一条（既有口径）。
    final selection = actressMountSelectionFor(
      [for (final entry in mounts) entry.path],
      previousPath: _selectedMount?.path,
      focusPath: ActressDbFocus.takePendingMountPath(),
    );
    MountedLibraryEntry? selected;
    for (final entry in mounts) {
      if (entry.path == selection.selectedPath) {
        selected = entry;
        break;
      }
    }
    setState(() {
      _resolution = resolution;
      _counts = counts;
      _mounts = mounts;
      _selectedMount = selected;
      if (selection.focusHit) _tab = 1;
      _loading = false;
    });
  }

  /// 进数据库管理：回来必重载（番茄 _openManage 同款接线）——
  /// 在管理页新挂/取消的库，回到本面立刻按新账显示。
  Future<void> _openManage() async {
    await Get.to(() => const ActressDbManagePage());
    if (!mounted) return;
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final resolution = _resolution!;
    return Column(
      children: [
        _statusBlock(resolution),
        _tabRow(),
        Expanded(child: _tabBody(resolution)),
      ],
    );
  }

  Widget _statusBlock(ActressLibraryResolution resolution) {
    final counts = _counts;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Ds.sp6, Ds.sp4, Ds.sp6, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.storage_rounded,
                size: 18,
                color: AppColors.text1,
              ),
              const SizedBox(width: Ds.sp3),
              Expanded(
                child: Text(
                  resolution.statusText,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: Ds.fsBody,
                    fontWeight: FontWeight.w600,
                    color: AppColors.text1,
                  ),
                ),
              ),
              TextButton(
                style: Ds.compactButton(),
                onPressed: () => unawaited(_openManage()),
                child: const Text('数据库管理'),
              ),
            ],
          ),
          if (counts != null)
            Text(
              '本地库：${counts.videos} 部作品 · ${counts.actresses} 位演员'
              ' · ${counts.playUrls} 条播放地址',
              style: TextStyle(
                fontSize: Ds.fsCaption,
                color: AppColors.text2,
              ),
            ),
          for (final bad in resolution.badCandidates)
            Text(
              '「${bad.path.split('/').last}」不能用：${bad.reason}',
              style: TextStyle(
                fontSize: Ds.fsCaption,
                color: AppColors.warning,
              ),
            ),
          if (!resolution.hasLibrary)
            Text(
              '把女优库的 .db 文件放进手机根目录的「MYTV/db」文件夹，'
              '进演员库就会自动挂载直读，不用手动导入；也可以在数据库'
              '管理里导入或挂载。',
              style: TextStyle(
                fontSize: Ds.fsCaption,
                color: AppColors.text2,
              ),
            ),
        ],
      ),
    );
  }

  Widget _tabRow() {
    return Padding(
      padding: const EdgeInsets.only(top: Ds.sp4),
      child: Row(
        children: [
          const SizedBox(width: Ds.sp6),
          ActressAvPill(
            label: '本地作品',
            selected: _tab == 0,
            onTap: () => setState(() => _tab = 0),
          ),
          const SizedBox(width: Ds.sp3),
          ActressAvPill(
            label: '挂载库（${_mounts.length}）',
            selected: _tab == 1,
            onTap: () => setState(() => _tab = 1),
          ),
        ],
      ),
    );
  }

  Widget _tabBody(ActressLibraryResolution resolution) {
    if (_tab == 1) return _mountsBody();
    if (!resolution.hasLibrary) {
      return const ActressEmptyState(
        icon: Icons.storage_outlined,
        message: '还没找到本地库',
      );
    }
    return ActressPagedGrid<ActressWork>(
      crossAxisCount: 3,
      childAspectRatio: 0.52,
      emptyMessage: '本地库里还没有作品',
      loader: (page) async {
        final db = await ActressLibraryDb.instance.open();
        final shape = ActressLibraryDb.instance.shape;
        if (db == null || shape == null) return const [];
        return actressWorks(
          actressQueryFnOf(db),
          shape,
          offset: (page - 1) * 60,
          limit: 60,
        );
      },
      itemBuilder: (context, work) => ActressWorkCard(
        work: work,
        onTap: () => Get.to(() => ActressWorkPage.local(vodId: work.vodId)),
      ),
    );
  }

  Widget _mountsBody() {
    final selected = _selectedMount;
    if (_mounts.isEmpty || selected == null) {
      return const ActressEmptyState(
        icon: Icons.storage_outlined,
        message: '还没有挂载库，在数据库管理里添加',
      );
    }
    return Column(
      children: [
        SizedBox(
          height: 36,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: Ds.sp6),
            itemCount: _mounts.length,
            separatorBuilder: (_, _) => const SizedBox(width: Ds.sp3),
            itemBuilder: (context, i) {
              final entry = _mounts[i];
              return ActressAvPill(
                label: entry.name,
                selected: entry.path == selected.path,
                onTap: () => setState(() => _selectedMount = entry),
              );
            },
          ),
        ),
        Expanded(
          child: ActressMountedBrowseView(
            key: ValueKey(selected.path),
            entry: selected,
          ),
        ),
      ],
    );
  }
}
