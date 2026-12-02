import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/common/widgets/source_icon.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/site/zone_browse_sources.dart';
import 'package:ds_player/utils/site_zone.dart';
import 'package:material_ui/material_ui.dart';

/// 区域源切换面（小说/听书/漫画共用，凡人式头像网格）：番茄虚拟站
/// 居首＋区内装入源同列，点选即回所选条目（由调用方决定去向：
/// 番茄条目 → 回番茄首页对应 tab；装入源 → 区域浏览面切源）。
///
/// 与选站弹层（showSitePicker）的分工：那边吃站点表基集、番茄定
/// 版不进；这边是区域浏览/切换专用名单（zoneBrowseSources），只
/// 服务本面，不动弹层基集口径。名单恒含番茄条目故永不空表；区内
/// 无装入源时入口层不挂面（不弹「只有番茄」的空壳列表）。
Future<ZoneSourceEntry?> showZoneSourceSheet(
  BuildContext context, {
  required SiteZone zone,
  String? currentSiteKey,
}) {
  final entries = zoneBrowseSources(zone, SiteController.to.activeSites);
  return showAppSheet<ZoneSourceEntry>(
    context,
    title: '选择${siteZoneLabel(zone)}源',
    heightFactor: 0.52,
    child: GridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 4,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 0.76,
      ),
      itemCount: entries.length,
      itemBuilder: (context, i) {
        final entry = entries[i];
        final selected = entry.key == currentSiteKey;
        return _ZoneSourceTile(
          entry: entry,
          selected: selected,
          onTap: () => Navigator.of(context).pop(entry),
        );
      },
    ),
  );
}

/// 源瓦片：头像（SourceIcon）＋站名，选中态描边＋对勾角标。
class _ZoneSourceTile extends StatelessWidget {
  const _ZoneSourceTile({
    required this.entry,
    required this.selected,
    required this.onTap,
  });

  final ZoneSourceEntry entry;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? cs.primary : cs.outlineVariant,
            width: selected ? 1.6 : 1,
          ),
          color: selected ? cs.primary.withValues(alpha: 0.07) : null,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                SourceIcon(entry.site, size: 42, radius: 10),
                if (selected)
                  Positioned(
                    right: -5,
                    top: -5,
                    child: Container(
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                        color: cs.primary,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.check,
                        size: 11,
                        color: cs.onPrimary,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              entry.site.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                color: selected ? cs.primary : cs.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
