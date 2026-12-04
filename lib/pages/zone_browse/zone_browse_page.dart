import 'package:ds_player/common/widgets/clearable_text_field.dart';
import 'package:ds_player/common/widgets/dialog_actions.dart';
import 'package:ds_player/common/widgets/paged_vod_scroll_view.dart';
import 'package:ds_player/common/widgets/source_icon.dart';
import 'package:ds_player/common/widgets/states.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';
import 'package:ds_player/pages/action/action_entry.dart';
import 'package:ds_player/pages/action/self_search_page.dart';
import 'package:ds_player/pages/shared/category_chips_bar.dart';
import 'package:ds_player/pages/shared/vod_entry.dart';
import 'package:ds_player/pages/shared/zone_source_dialog.dart';
import 'package:ds_player/pages/shell/shell_page.dart';
import 'package:ds_player/pages/zone_browse/zone_browse_controller.dart';
import 'package:ds_player/router/app_pages.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/services/fanqie/fanqie_tab_signal.dart';
import 'package:ds_player/services/site/zone_browse_sources.dart';
import 'package:ds_player/utils/app_background.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 区域浏览面（小说/听书/漫画共用一页，zone 参数化）：装入源的
/// 分类/推荐/搜索/详情承接面。此前装入的小说站只在详情页「换源」
/// 里露面、换源后无处看新源的分类，本页补上这个缺环（用户
/// 2026-12-02 17:43 令）。顶部源瓦片点开区域切换面；在本面选了
/// 番茄条目则回番茄首页对应 tab（番茄内容不在本页重绘）。卡片点
/// 击走 openVod 统一分发进详情，阅读/播放链与详情页既有链相同。
class ZoneBrowsePage extends StatefulWidget {
  const ZoneBrowsePage({super.key, required this.args});

  final ZoneBrowseArgs args;

  @override
  State<ZoneBrowsePage> createState() => _ZoneBrowsePageState();
}

class _ZoneBrowsePageState extends State<ZoneBrowsePage> {
  late final String _tag =
      'zone_browse_${widget.args.zone.name}_${DateTime.now().microsecondsSinceEpoch}';
  late final ZoneBrowseController controller =
      Get.put(ZoneBrowseController(widget.args), tag: _tag);

  @override
  void initState() {
    super.initState();
    UiActions.bindScope('zone_browse', {
      'zone_browse.pick_source': _pickSource,
      'zone_browse.search': _promptSearch,
      'zone_browse.retry': () => controller.retry(),
      'zone_browse.back': () => Get.back<void>(),
    });
  }

  @override
  void dispose() {
    UiActions.unbindOwner('zone_browse');
    Get.delete<ZoneBrowseController>(tag: _tag);
    super.dispose();
  }

  Future<void> _pickSource() async {
    final entry = await showZoneSourceDialog(
      context,
      zone: widget.args.zone,
      currentSiteKey: controller.site.key,
    );
    if (entry == null || !mounted) return;
    if (entry.isFanqie) {
      _handoffToFanqie();
      return;
    }
    await controller.switchSite(entry.site);
  }

  /// 选了番茄：写交接信号 → 壳切回首页 tab → 本页退出；番茄首页
  /// 收到信号切到对应 tab（小说/漫画/听书）。
  void _handoffToFanqie() {
    final kind = fanqieKindForZone(widget.args.zone);
    if (kind != null) FanqieTabSignal.request(kind);
    if (Get.isRegistered<ShellController>()) {
      ShellController.to.switchToId('nav.home');
    }
    Get.back<void>();
  }

  /// 源内搜索：先问关键词，再走既有源内搜索页（SelfSearchPage，
  /// 搜索范围 = 本面当前源，跟随切源）。
  Future<void> _promptSearch() async {
    final ctrl = TextEditingController();
    final keyword = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return XpDialog(
          title: '在「${controller.site.name}」内搜索',
          content: ClearableTextField(
            controller: ctrl,
            autofocus: true,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(hintText: '输入书名/片名'),
            onSubmitted: (v) => Navigator.of(dialogContext).pop(v),
          ),
          actions: [
            dialogActionRow([
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(ctrl.text),
                child: const Text('搜索'),
              ),
            ]),
          ],
        );
      },
    );
    final kw = keyword?.trim() ?? '';
    if (kw.isEmpty || !mounted) return;
    Get.toNamed(
      Routes.actionSearch,
      arguments: SelfSearchPageArgs(site: controller.site, keyword: kw),
    );
  }

  void _onVodAction(ActionExitSignal signal) {
    if (signal.refresh) controller.reload();
    final ss = signal.selfSearch;
    if (ss != null) {
      Get.toNamed(
        Routes.actionSearch,
        arguments: SelfSearchPageArgs(
          site: controller.site,
          keyword: ss.keyword,
          tid: ss.tid,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppBackground.scaffoldColor,
      appBar: AppBar(
        titleSpacing: 8,
        title: Obx(
          () => InkWell(
            onTap: _pickSource,
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SourceIcon(controller.site, size: 28, radius: 7),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      controller.site.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const Icon(Icons.arrow_drop_down, size: 20),
                ],
              ),
            ),
          ),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.search),
            tooltip: '源内搜索',
            onPressed: _promptSearch,
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(30),
          child: Obx(
            () => CategoryChipsBar(
              scope: _tag,
              tabs: controller.chipTabs,
              selectedIndex: controller.chipIndex,
              onSelect: (i) =>
                  controller.switchTab(controller.tabIndexFromChip(i)),
              skeleton: controller.classes.isEmpty && controller.loading.value,
            ),
          ),
        ),
      ),
      body: SafeArea(
        child: Obx(() {
          final error = controller.error.value;
          if (error.isNotEmpty) {
            return ErrorRetry(error, onRetry: controller.retry);
          }
          return PagedVodScrollView(
            controller: controller,
            onTap: (vod) => openVod(
              context,
              controller.site,
              vod,
              categoryTid:
                  controller.currentTid.isEmpty ? null : controller.currentTid,
              onAction: _onVodAction,
            ),
            emptyText: '暂无内容',
          );
        }),
      ),
    );
  }
}
