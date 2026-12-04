import 'package:ds_player/common/widgets/source_icon.dart';
import 'package:ds_player/common/widgets/xp_window_kit.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/site/zone_browse_sources.dart';
import 'package:ds_player/utils/site_zone.dart';
import 'package:material_ui/material_ui.dart';

/// 区域源切换弹窗（小说/听书/漫画共用）：番茄虚拟站居首＋区内
/// 装入源同列，点选即回所选条目（由调用方决定去向：番茄条目
/// → 回番茄首页对应 tab；装入源 → 区域浏览面切源）。
///
/// 形态（2026-12-04 21:01 用户令，照鸿蒙番茄 showSiteGridDialog
/// 同形态）：居中弹窗（本壳 XP 窗框）＋标题栏＋搜索框＋四列头像
/// 网格，点一项即选中关闭。此前是底部弹层（showAppSheet）、入
/// 口挂在番茄首页轮播上方的源切换条上；用户令摘条、切换改番茄
/// 式——入口收进品牌行头像（HomeHero.onSiteTap，副标题显示当前
/// 源名），弹层改居中弹窗（本文件由 zone_source_sheet.dart 改名
/// 而来）。番茄式弹窗的分区签与长按删/藏不搬：本名单是单区名
/// 单（zoneBrowseSources 只出本区、无区可翻），删/藏是站表管理
/// 面（站源管理/插件中心）的事，不在本面。
///
/// 与选站弹层（showSitePicker）的分工不变：那边吃站点表基集、
/// 番茄定版不进；这边是区域专用名单（zoneBrowseSources），只
/// 服务本面，不动弹层基集口径。名单恒含番茄条目故永不空表；
/// 区内无装入源时入口层不挂面（不弹「只有番茄」的空壳列表）。
Future<ZoneSourceEntry?> showZoneSourceDialog(
  BuildContext context, {
  required SiteZone zone,
  String? currentSiteKey,
}) {
  final entries = zoneBrowseSources(zone, SiteController.to.activeSites);
  return showDialog<ZoneSourceEntry>(
    context: context,
    builder: (_) => _ZoneSourceDialog(
      zone: zone,
      entries: entries,
      currentSiteKey: currentSiteKey,
    ),
  );
}

/// 名称过滤（纯函数，弹窗搜索框用）：空查询回全表；否则按站名
/// 包含（大小写不敏感）过滤，保序。
List<ZoneSourceEntry> filterZoneSourceEntries(
  List<ZoneSourceEntry> entries,
  String query,
) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return entries;
  return [
    for (final e in entries)
      if (e.site.name.toLowerCase().contains(q)) e,
  ];
}

class _ZoneSourceDialog extends StatefulWidget {
  const _ZoneSourceDialog({
    required this.zone,
    required this.entries,
    this.currentSiteKey,
  });

  final SiteZone zone;
  final List<ZoneSourceEntry> entries;
  final String? currentSiteKey;

  @override
  State<_ZoneSourceDialog> createState() => _ZoneSourceDialogState();
}

class _ZoneSourceDialogState extends State<_ZoneSourceDialog> {
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visible = filterZoneSourceEntries(widget.entries, _query);
    return XpWindowFrame(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          XpTitleBar(
            title: '选择${siteZoneLabel(widget.zone)}源',
            onClose: () => Navigator.of(context).pop(),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _searchController,
                  onChanged: (value) => setState(() => _query = value),
                  decoration: InputDecoration(
                    hintText: '搜索站点名称',
                    prefixIcon: const Icon(Icons.search, size: 20),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.clear, size: 18),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _query = '');
                            },
                          ),
                    filled: true,
                    fillColor: Colors.white,
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(
                        color: XpPalette.panelBorder,
                      ),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(
                        color: XpPalette.panelBorder,
                      ),
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * 0.52,
                  ),
                  child: visible.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.symmetric(vertical: 24),
                          child: Text(
                            '没有匹配的站点',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              color: Color(0xFF5A5648),
                            ),
                          ),
                        )
                      : GridView.builder(
                          shrinkWrap: true,
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 4,
                                mainAxisSpacing: 10,
                                crossAxisSpacing: 10,
                                childAspectRatio: 0.76,
                              ),
                          itemCount: visible.length,
                          itemBuilder: (context, i) {
                            final entry = visible[i];
                            return _ZoneSourceTile(
                              entry: entry,
                              selected: entry.key == widget.currentSiteKey,
                              onTap: () =>
                                  Navigator.of(context).pop(entry),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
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
