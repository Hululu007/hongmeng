import 'dart:async';

import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/t4_image.dart';
import 'package:ds_player/services/drive/cloud_drive_types.dart';
import 'package:ds_player/services/drive/cloud_providers.dart';
import 'package:ds_player/services/drive/drive_history_store.dart';
import 'package:ds_player/services/drive/drive_wall_model.dart';
import 'package:ds_player/services/drive/pan_scrape_ad_disposal.dart';
import 'package:ds_player/services/drive/pan_scrape_auto_queue.dart';
import 'package:ds_player/services/drive/pan_scrape_settings.dart';
import 'package:ds_player/utils/app_colors.dart';

import 'drive_ad_page.dart';
import 'drive_detail_page.dart';
import 'drive_wall_section_page.dart';

/// 媒体墙（19:17 定版＋火蚁段式）：hero 评分降序轮播（≤8）
/// → 继续观看 → 最近更新 → 按网盘分库 → 分型分组（末尾
/// 广告集中入口卡）→ 国家 → 年代。只显有内容的段、计数
/// 真数；卡面横版 16:9、左上真评分角标、标题年份在卡下；
/// 图源 fanart 横版大图优先。
class DriveMediaWall extends StatefulWidget {
  const DriveMediaWall({super.key});

  @override
  State<DriveMediaWall> createState() => DriveMediaWallState();
}

class DriveMediaWallState extends State<DriveMediaWall> {
  /// 刮削记录损坏提示进程内只弹一次（缓存 loadError 标
  /// 记，2026-12-04 重刮修复批，与凡人线同口径）。
  static var _corruptWarned = false;

  List<DriveWallEntry> _entries = const [];
  List<DriveHistoryEntry> _resume = const [];
  var _disposedCount = 0;
  var _loaded = false;

  final _providerNames = {
    for (final p in createCloudDriveProviders()) p.id: p.displayName,
  };

  @override
  void initState() {
    super.initState();
    unawaited(reload());
  }

  /// 重读刮削记录/处置集/断点（网盘主页返回时也会调）。
  Future<void> reload() async {
    try {
      final settings = await PanScrapeSettingsStore().load();
      final cache = PanScrapeAutoQueue.sharedCacheFor(settings);
      final records = await cache.allRecords();
      // 损坏不静默：首载发现记录损坏时给一次中文提示
      // （坏账已由缓存层留底＋备份恢复，此处只负责让用
      // 户知道发生过）。
      final loadError = cache.loadError;
      if (loadError != null && !_corruptWarned) {
        _corruptWarned = true;
        SmartDialog.showToast(loadError);
      }
      final disposals = await PanAdDisposalPrefsStore().all();
      final hidden = {
        for (final r in disposals)
          if (!r.restored) r.itemKey,
      };
      if (!mounted) return;
      setState(() {
        _entries = buildDriveWallEntries(records, hiddenKeys: hidden);
        _resume = DriveHistoryStore.resumeList();
        _disposedCount = hidden.length;
        _loaded = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loaded = true);
    }
  }

  void _openEntry(DriveWallEntry entry) {
    final fileName = entry.record.fileName;
    if (fileName.isEmpty) {
      SmartDialog.showToast('这条记录缺文件名，进文件夹打开一次后重刮就能补上');
      return;
    }
    unawaited(
      openDriveFile(
        context,
        providerId: entry.providerId,
        file: CloudDriveFile(
          id: entry.fileId,
          name: fileName,
          isFolder: false,
          kind: CloudFileKind.video,
        ),
      ),
    );
  }

  void _openSection(String title, List<DriveWallEntry> entries) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DriveWallSectionPage(
          title: title,
          entries: entries,
          onOpen: _openEntry,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_entries.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Center(
          child: Text(
            '登录网盘后，刮削好的影片会出现在这里',
            style: TextStyle(color: AppColors.text2),
          ),
        ),
      );
    }
    final nowYear = DateTime.now().year;
    final heroes = driveWallHeroEntries(_entries);
    final byKey = {for (final e in _entries) '${e.providerId}|${e.fileId}': e};
    final continueEntries = <(DriveWallEntry, DriveHistoryEntry)>[
      for (final h in _resume)
        if (byKey['${h.providerId}|${h.fileId}'] != null)
          (byKey['${h.providerId}|${h.fileId}']!, h),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (heroes.isNotEmpty) _HeroCarousel(entries: heroes, onOpen: _openEntry),
        if (continueEntries.isNotEmpty)
          _section(
            '继续观看',
            continueEntries.map((e) => e.$1).toList(),
            cardBuilder: (entry) {
              final history = continueEntries
                  .firstWhere((e) => e.$1 == entry)
                  .$2;
              return DriveWallCard(
                entry: entry,
                onTap: () => _openEntry(entry),
                progress: history.durationSeconds > 0
                    ? history.positionSeconds / history.durationSeconds
                    : null,
                footerExtra: history.durationSeconds > 0
                    ? '已看 ${(history.positionSeconds * 100 / history.durationSeconds).round()}%'
                    : '继续观看',
              );
            },
          ),
        _section('最近更新', _entries.take(20).toList()),
        for (final (providerId, group) in driveWallGroupByProvider(_entries))
          _section(_providerNames[providerId] ?? providerId, group),
        for (final (kind, group) in driveWallGroupByKind(_entries))
          _section(driveWallKindLabel(kind), group),
        if (_disposedCount > 0) _adEntryCard(),
        for (final (country, group) in driveWallGroupByCountry(_entries))
          _section(country, group),
        for (final (bucket, group) in driveWallGroupByYear(_entries, nowYear))
          _section(bucket, group),
      ],
    );
  }

  Widget _section(
    String title,
    List<DriveWallEntry> entries, {
    Widget Function(DriveWallEntry entry)? cardBuilder,
  }) {
    if (entries.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => _openSection(title, entries),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
            child: Row(
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: AppColors.text1,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '${entries.length}',
                  style: TextStyle(fontSize: 12, color: AppColors.text2),
                ),
                const Icon(Icons.chevron_right, size: 18),
              ],
            ),
          ),
        ),
        SizedBox(
          height: 132,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: entries.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final entry = entries[index];
              return cardBuilder?.call(entry) ??
                  DriveWallCard(entry: entry, onTap: () => _openEntry(entry));
            },
          ),
        ),
      ],
    );
  }

  Widget _adEntryCard() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Card(
        child: ListTile(
          leading: const Icon(Icons.block_outlined),
          title: const Text('广告集中区'),
          subtitle: Text('已集中的广告文件 $_disposedCount 个，可逐个恢复'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            await Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const DriveAdPage()),
            );
            if (mounted) unawaited(reload());
          },
        ),
      ),
    );
  }
}

/// 横版 16:9 卡（19:17 呈现标准）：图源横版大图优先、左上
/// 真评分角标（没评分不显）、标题与年份在卡下。
class DriveWallCard extends StatelessWidget {
  const DriveWallCard({
    super.key,
    required this.entry,
    required this.onTap,
    this.progress,
    this.footerExtra = '',
    this.width,
  });

  final DriveWallEntry entry;
  final VoidCallback onTap;

  /// 卡宽（横滑行内固定 160；整页网格传 double.infinity 撑满格）。 
  final double? width;

  /// 继续观看进度（0–1）；为空不画进度条。
  final double? progress;
  final String footerExtra;

  @override
  Widget build(BuildContext context) {
    final image = entry.landscapeImage.isNotEmpty
        ? entry.landscapeImage
        : entry.cardCover;
    return SizedBox(
      width: width ?? 160,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (image.isNotEmpty)
                      T4Image(image, fit: BoxFit.cover)
                    else
                      ColoredBox(color: AppColors.surfaceVariant),
                    if (entry.ratingValue > 0)
                      Positioned(
                        left: 6,
                        top: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.62),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            entry.ratingValue.toStringAsFixed(1),
                            style: const TextStyle(
                              color: Colors.amber,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    if (progress != null)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: LinearProgressIndicator(
                          value: progress!.clamp(0.0, 1.0),
                          minHeight: 3,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              entry.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: AppColors.text1),
            ),
            Text(
              [entry.infoLine, if (footerExtra.isNotEmpty) footerExtra]
                  .where((s) => s.isNotEmpty)
                  .join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: AppColors.text2),
            ),
          ],
        ),
      ),
    );
  }
}

/// hero 轮播：评分降序大图（≤8），5 秒自动翻页，底部标题与
/// 信息行；点图进详情。
class _HeroCarousel extends StatefulWidget {
  const _HeroCarousel({required this.entries, required this.onOpen});

  final List<DriveWallEntry> entries;
  final void Function(DriveWallEntry entry) onOpen;

  @override
  State<_HeroCarousel> createState() => _HeroCarouselState();
}

class _HeroCarouselState extends State<_HeroCarousel> {
  final _controller = PageController();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || widget.entries.length < 2 || !_controller.hasClients) {
        return;
      }
      final page = (_controller.page?.round() ?? 0) + 1;
      _controller.animateToPage(
        page % widget.entries.length,
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeInOut,
      );
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 210,
      child: PageView.builder(
        controller: _controller,
        itemCount: widget.entries.length,
        itemBuilder: (context, index) {
          final entry = widget.entries[index];
          return InkWell(
            onTap: () => widget.onOpen(entry),
            child: Stack(
              fit: StackFit.expand,
              children: [
                T4Image(entry.backdropImage, fit: BoxFit.cover),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(16, 24, 16, 10),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Colors.black87],
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          entry.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          entry.infoLine,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
