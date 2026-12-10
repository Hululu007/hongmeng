import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/density.dart';
import 'package:ds_player/common/widgets/source_icon.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/common/focus/ds_focusable.dart';
import 'package:ds_player/pages/shared/site_picker_zones.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/pages/shared/site_repair_chip.dart';
import 'package:ds_player/pages/shared/site_thumb_image.dart';
import 'package:ds_player/services/site/site_thumb_service.dart';

/// 选站弹层「分区列表区」（多源合映规格单第四节，2026-12-01 第三批）：
/// 只占弹层固定头三行**下方**的列表区——区位指示条是列表区自带
/// 的首行，不动标题/搜索/tag 三行与弹层骨架。
///
/// 两区横向翻页：PageView 默认横滑（新区滑入、旧区滑出、像翻书
/// 页），页序 0=扩展区 / 1=导入区；点区位指示条或左右滑都可切，
/// 动画 280ms（kSitePickerZoneFlipDuration）。全程无 rotateY /
/// Matrix4 透视变换（用户已废止立方体形态）。
///
/// 区内一律三列透视卡：一站一卡，上 16:9 站内随机封面（懒加载，
/// 见 SiteThumbImage/SiteThumbService）、下站名；取不到封面回落
/// 站标，死站不阻塞列表。导入区原四布局（list/grid/compact/
/// icons）形态允许同改——分区启用时两区统一透视卡（V3 定版：
/// 列表区形态 = 两区翻页 × 透视卡）；分区不成立（无插件站）时
/// 本组件根本不挂载，弹层回原四布局零回归。
///
/// 导入区首格是「+」导入瓦片（用户 2026-12-02 令，凡人口径）：
/// 宿主传 [onImportTap] 才出，点开共用导入面板；导入区为空时
/// 瓦片独立成格、不被空态文案顶掉。瓦片占格口径（可见性/项数/
/// 下标偏移）全在 site_picker_zones 的纯函数里，弹层定位同源。
class SitePickerListArea extends StatelessWidget {
  const SitePickerListArea({
    super.key,
    required this.pluginSites,
    required this.importSites,
    required this.zoneIndex,
    required this.onZoneChanged,
    required this.pageController,
    required this.pluginListController,
    required this.importListController,
    required this.currentKey,
    required this.onPick,
    required this.onShowActions,
    required this.emptyText,
    this.thumbService,
    this.favoriteKeys = const [],
    this.onImportTap,
  });

  /// 当前过滤（tag/关键词）后的扩展区名单。
  final List<T4Site> pluginSites;

  /// 当前过滤后的导入区名单。
  final List<T4Site> importSites;

  final int zoneIndex;
  final ValueChanged<int> onZoneChanged;
  final PageController pageController;
  final ScrollController pluginListController;
  final ScrollController importListController;

  /// 「当前使用」高亮归属 key（null = 无高亮）。
  final String? currentKey;

  final void Function(T4Site site) onPick;
  final void Function(T4Site site) onShowActions;

  /// 区内名单为空时的占位文案（弹层按筛选状态给出）。
  final String emptyText;

  final SiteThumbService? thumbService;

  /// 收藏 key 表（弹层 Obx 同步段快照后传入）：命中的卡在封面
  /// 左上角打星标（当前源角标在右上，互不遮挡）。
  final List<String> favoriteKeys;

  /// 导入区「+」瓦片点按（null = 不出瓦片，导入区回落原空态/网格）。
  final VoidCallback? onImportTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _zoneIndicator(context),
        const SizedBox(height: 6),
        Expanded(
          child: PageView(
            controller: pageController,
            onPageChanged: onZoneChanged,
            children: [
              // 不可见页排除焦点（弹层 DsFocusScope 困焦纪律：
              // 焦点不许落到翻到屏外的另一区卡片上）
              ExcludeFocus(
                excluding: zoneIndex != kSitePickerZonePlugin,
                child: _zoneGrid(
                  context,
                  kSitePickerZonePlugin,
                  pluginSites,
                  pluginListController,
                ),
              ),
              ExcludeFocus(
                excluding: zoneIndex != kSitePickerZoneImport,
                child: _zoneGrid(
                  context,
                  kSitePickerZoneImport,
                  importSites,
                  importListController,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 区位指示条：两段分段（扩展区 N / 导入区 M，N/M = 当前过滤后
  /// 区内数），点按切区（走 PageController 280ms 动画，与手势滑
  /// 动同路）。它属于列表区，不是固定头的一部分。
  Widget _zoneIndicator(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget segment(int zone, String label, int count) {
      final selected = zoneIndex == zone;
      return Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () {
            if (zone == zoneIndex) return;
            pageController.animateToPage(
              zone,
              duration: kSitePickerZoneFlipDuration,
              curve: Curves.easeInOut,
            );
          },
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 5),
            decoration: BoxDecoration(
              color: selected
                  ? cs.primary.withValues(alpha: 0.12)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '$label $count',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: Ds.fsCaption,
                color: selected ? cs.primary : cs.outline,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          segment(kSitePickerZonePlugin, '扩展区', pluginSites.length),
          segment(kSitePickerZoneImport, '导入区', importSites.length),
        ],
      ),
    );
  }

  Widget _zoneGrid(
    BuildContext context,
    int zone,
    List<T4Site> sites,
    ScrollController controller,
  ) {
    final cs = Theme.of(context).colorScheme;
    final showTile = pickerImportTileVisible(
      zone: zone,
      hasImportAction: onImportTap != null,
    );
    // 导入区为空但有瓦片时不走空态文案：瓦片独立成格（空区正是
    // 用户要点「+」导入的场景）；其余空区沿原空态。
    if (sites.isEmpty && !showTile) {
      return Center(
        child: Text(
          emptyText,
          style: TextStyle(fontSize: Ds.fsBody, color: cs.outline),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        return GridView.builder(
          controller: controller,
          padding: const EdgeInsets.only(top: 2, bottom: 4),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: kSitePickerPerspectivePerRow,
            mainAxisSpacing: kSitePickerPerspectiveMainSpacing,
            crossAxisSpacing: kSitePickerPerspectiveSpacing,
            mainAxisExtent:
                sitePickerPerspectiveCardExtent(constraints.maxWidth),
          ),
          itemCount: pickerZoneGridItemCount(
            zone: zone,
            siteCount: sites.length,
            hasImportAction: onImportTap != null,
          ),
          itemBuilder: (context, i) {
            if (showTile && i == 0) return _importTile(context);
            return _perspectiveCard(context, sites[showTile ? i - 1 : i]);
          },
        );
      },
    );
  }

  /// 导入区首格「+」瓦片：与透视卡同格同高（16:9 区大「+」、
  /// 站名区「导入源」），点开共用导入面板（宿主经 onImportTap
  /// 注入 showSiteImportPanel）。描边用主题色淡线与普通站卡区分，
  /// 不抢当前源高亮的实线语义。
  Widget _importTile(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return DsFocusable(
      showBadge: false,
      borderRadius: 12,
      onActivate: () => onImportTap?.call(),
      child: Material(
        color: cs.surface,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => onImportTap?.call(),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: cs.primary.withValues(alpha: 0.45),
                width: 1,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Center(
                    child: Icon(Icons.add, size: 40, color: cs.primary),
                  ),
                ),
                const SizedBox(height: 4),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: Text(
                        '导入源',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.2,
                          color: cs.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 透视卡：上 16:9 封面区（站内随机封面，可见才懒加载；取不到
  /// 回落 SourceIcon 站标块、卡片不塌），下站名（至多两行）。
  /// 当前源：描边 + 封面右上角标（与原 grid 布局同语义）。
  Widget _perspectiveCard(BuildContext context, T4Site s) {
    final cs = Theme.of(context).colorScheme;
    final isCurrent = currentKey == s.key;
    return DsFocusable(
      showBadge: false,
      borderRadius: 12,
      onActivate: () => onPick(s),
      onMenu: () => onShowActions(s),
      onLongPressActivate: () => onShowActions(s),
      child: Material(
        color: isCurrent ? cs.primary.withValues(alpha: 0.08) : cs.surface,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => onPick(s),
          onLongPress: () => onShowActions(s),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isCurrent
                    ? cs.primary
                    : cs.outline.withValues(alpha: 0.2),
                width: isCurrent ? 1.2 : 1,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      SiteThumbImage(
                        site: s,
                        service: thumbService,
                        fallback: Container(
                          color: cs.surfaceContainerHigh,
                          alignment: Alignment.center,
                          child: SourceIcon(s, size: 40, radius: 10),
                        ),
                      ),
                      if (isCurrent)
                        Positioned(
                          right: 4,
                          top: 4,
                          child: Icon(
                            Icons.check_circle,
                            size: 16,
                            color: cs.primary,
                          ),
                        ),
                      if (favoriteKeys.contains(s.key))
                        Positioned(
                          left: 4,
                          top: 4,
                          child: Icon(
                            Icons.star_rounded,
                            size: 16,
                            color: AppColors.warning,
                          ),
                        ),
                      // AI 修复状态角标（坏站出「AI 一键修复」入口，
                      // 好站为空不占位）——封面左下
                      Positioned(
                        left: 4,
                        bottom: 4,
                        child: SiteRepairChip(site: s, compact: true),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: Text(
                        s.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.2,
                          color: isCurrent ? cs.primary : cs.onSurface,
                          fontWeight:
                              isCurrent ? FontWeight.w600 : FontWeight.w400,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
