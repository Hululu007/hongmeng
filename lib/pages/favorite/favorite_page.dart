import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/common/widgets/confirm.dart';
import 'package:ds_player/pages/common/scope_args.dart';
import 'package:ds_player/common/widgets/states.dart';
import 'package:ds_player/common/widgets/vod_card.dart'
    show VodCardLayout, vodCardLayoutFromPref;
import 'package:ds_player/common/widgets/vod_grid.dart';
import 'package:ds_player/pages/shared/vod_layout_sheet.dart';
import 'package:ds_player/pages/shared/vod_entry.dart';
import 'package:ds_player/router/app_pages.dart';
import 'package:ds_player/services/history_service.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';

class FavoritePage extends StatefulWidget {
  const FavoritePage({super.key});

  @override
  State<FavoritePage> createState() => _FavoritePageState();
}

class _FavoritePageState extends State<FavoritePage> with ScopeArgsMixin {
  final FavoriteService service = Get.find<FavoriteService>();

  @override
  String get scopeFullRoute => Routes.favorite;

  @override
  void initState() {
    super.initState();
    parseScopeArgs();
    UiActions.bindScope('fav', {
      'fav.layout': _pickLayout,
      'fav.view_all': viewAll,
      'fav.clear': _confirmClear,
    });
  }

  /// 清空全部收藏（确认框 → service.clear）
  Future<void> _confirmClear() async {
    if (await confirmAction(
      context,
      content: '确定清空全部收藏？',
      confirmText: '清空',
    )) {
      await service.clear();
    }
  }

  /// 布局以 State 字段驱动（setState 必然刷新）；Pref 仅做持久化
  /// 页内布局 Rx：Obx 消费依赖读取，切布局自动重建（不再 forceAppUpdate）
  final Rx<VodCardLayout> _layout = vodCardLayoutFromPref(Pref.favCardLayout)
      .obs;

  Future<void> _pickLayout() async {
    final picked = await showVodLayoutPicker<VodCardLayout>(
      context,
      current: _layout.value,
    );
    if (picked == null || picked == _layout.value) return;
    _layout.value = picked;
    Pref.setFavCardLayout(picked.name);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Text(scopeFiltered ? '我的收藏 · $scopeLabel' : '我的收藏'),
        bottom: scopeBar(context),
        actions: [
          IconButton(
            tooltip: '布局',
            icon: const Icon(Icons.grid_view_outlined, size: 20),
            onPressed: _pickLayout,
          ),
          // 清空按钮仅全量态显示：过滤态下语义歧义（清全部还是清范围）
          // 且易误删范围外收藏——隐藏是最不破坏现状的裁决。
          // ⚠️ 必须先读 Rx 再判 scopeFiltered：&& 短路会让过滤态的 Obx
          // 零依赖 → GetX improper use 红条盖 AppBar（2026-10-03 实锤）
          Obx(
            () {
              // ignore: invalid_use_of_protected_member
              final hasItems = service.favorites.value.isNotEmpty;
              if (scopeFiltered || !hasItems) return const SizedBox.shrink();
              return IconButton(
                tooltip: '清空收藏',
                icon: const Icon(Icons.delete_outline, size: 20),
                onPressed: _confirmClear,
              );
            },
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Obx(() {
          // 必须经 .value 读取：RxMap 的 entries/isNotEmpty 等 MapMixin 成员
          // 不经 value getter 拦截，Obx 不注册依赖——删除后 refresh() 无人
          // 接收，列表不刷新（「删两次才生效」实锤根因）
          // ignore: invalid_use_of_protected_member
          final entries = filterByScope(
            // ignore: invalid_use_of_protected_member
            service.favorites.value.entries.toList()..sort(
              (a, b) => ((b.value['time'] as int?) ?? 0).compareTo(
                (a.value['time'] as int?) ?? 0,
              ),
            ),
          );
          if (entries.isEmpty) {
            // 过滤态空态差异化（§五）：范围内无收藏是预期行为，小说/漫画源
            // 的收藏走书架体系，追加引导文案
            if (scopeFiltered) {
              return EmptyState(
                scopeHasNovelOrComic ? '该范围内暂无收藏\n小说/漫画的收藏可在书架查看' : '该范围内暂无收藏',
              );
            }
            return const EmptyState('暂无收藏');
          }
          final layout = _layout.value;
          final width = MediaQuery.sizeOf(context).width;
          final isGrid =
              layout == VodCardLayout.grid ||
              layout == VodCardLayout.posterLarge ||
              layout == VodCardLayout.still;

          Widget entryCard(Map item, String entryKey) {
            final site = SiteController.to.byKey(
              (item['site'] is Map ? item['site']['key']?.toString() : null) ??
                  '',
            );
            final time = DateTime.fromMillisecondsSinceEpoch(
              item['time'] as int? ?? 0,
            );
            final sourceName = site?.name ?? '源已删除';
            final vod = T4Vod(
              vodId: item['vodId']?.toString() ?? '',
              vodName: item['vodName']?.toString() ?? '',
              vodPic: item['vodPic']?.toString() ?? '',
              vodRemarks: item['vodRemarks']?.toString() ?? '',
            );
            void open() {
              if (site == null) {
                SmartDialog.showToast('原源已删除，无法打开');
                return;
              }
              // 搜索页/收藏页现状丢弃 action 信号：传空闭包保持现状
              // （docs/t4/FOLDER-DESIGN.md §3.2）。folder 分支是防御性代码
              // （收藏只可能来自详情页，folder 到不了详情），openVod 统一后无害
              openVod(context, site, vod, onAction: (_) {});
            }

            final subtitle =
                '$sourceName${vod.vodRemarks.isNotEmpty ? ' · ${vod.vodRemarks}' : ''}'
                ' · ${time.month}/${time.day}';
            // 长按删除（与历史页统一）：走卡片内建通道（OK 长按/触摸长按
            // 同源，2026-10-07 焦点审计——外层裸 GD 的长按遥控不可达）
            return isGrid
                ? vodGridCardOf(
                    layout,
                    vod,
                    onTap: (_) => open(),
                    subtitle: sourceName,
                    onLongPress: () => service.remove(entryKey),
                  )
                : vodListCardOf(
                    layout,
                    vod,
                    onTap: (_) => open(),
                    subtitle: subtitle,
                    onLongPress: () => service.remove(entryKey),
                  );
          }

          return isGrid
              ? GridView.builder(
                  padding: const EdgeInsets.all(8),
                  gridDelegate: vodLayoutDelegate(
                    layout,
                    width,
                    padding: const EdgeInsets.all(8),
                  ),
                  itemCount: entries.length,
                  itemBuilder: (context, i) =>
                      entryCard(entries[i].value, entries[i].key),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(8),
                  itemCount: entries.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, i) =>
                      entryCard(entries[i].value, entries[i].key),
                );
        }),
      ),
    );
  }
}
