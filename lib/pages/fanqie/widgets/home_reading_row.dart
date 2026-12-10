import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import '../../../models/fanqie/media_item.dart';
import '../../../services/fanqie/fanqie_sites.dart';
import '../../../services/history_service.dart';
import '../../../utils/storage_pref.dart';
import 'home_design.dart';
import 'home_shelf.dart';

/// 首页继续阅读行（凡人口径，2026-12-02 移植批补）：
/// 仅推荐页签、有阅读史时出现**一行文字**（无封面无卡），点进
/// 按阅读史续读；可关（Pref.homeReadingRowClosed 持久化）。
/// 凡人原实现 widgets/home/home_reading_row.dart；多源合映一期只落
/// 了 home_shelf 版式注释、行本体未随迁（phase-2 seam），本批补齐。
/// 数据走 HistoryService 通用账：番茄小说/漫画站键的条目且带
/// 阅读进度（滚动比/漫画页/章序任一）才算「在读」。

/// 一条可续读的阅读史（纯数据，供数逻辑可单测）。
class ReadingResumeEntry {
  const ReadingResumeEntry({
    required this.bookId,
    required this.title,
    required this.cover,
    required this.kind,
    required this.episodeIndex,
  });

  final String bookId;
  final String title;
  final String cover;

  /// MediaItem.kind：小说 'book' / 漫画 'manga'。
  final String kind;
  final int episodeIndex;

  MediaItem toMediaItem() =>
      MediaItem(id: bookId, title: title, cover: cover, author: '', badge: '', ep: '', kind: kind);
}

/// 从按时间倒序的历史条目里挑最近一条「在读」的番茄小说/漫画。
/// [sorted] 形状与 HistoryService.sortedEntries 一致。
ReadingResumeEntry? pickReadingResume(
  List<MapEntry<String, Map<String, dynamic>>> sorted,
) {
  for (final e in sorted) {
    final v = e.value;
    final site = v['site'];
    final key = site is Map ? site['key']?.toString() ?? '' : '';
    final kind = switch (key) {
      FanqieSites.novelKey => 'book',
      FanqieSites.comicKey => 'manga',
      _ => null,
    };
    if (kind == null) continue;
    final ratio = v['readerScrollRatio'];
    final page = v['readerPage'];
    final ep = (v['episodeIndex'] as num?)?.toInt() ?? 0;
    final hasProgress =
        (ratio is num && ratio > 0) || (page is num && page > 0) || ep > 0;
    if (!hasProgress) continue;
    final id = v['vodId']?.toString() ?? '';
    if (id.isEmpty) continue;
    return ReadingResumeEntry(
      bookId: id,
      title: v['vodName']?.toString() ?? '',
      cover: v['vodPic']?.toString() ?? '',
      kind: kind,
      episodeIndex: ep,
    );
  }
  return null;
}

/// 继续阅读行区块（自持关闭态；历史变化经 Obx 跟随）。
class HomeReadingRowSection extends StatefulWidget {
  const HomeReadingRowSection({super.key, required this.onOpen});

  final void Function(MediaItem item) onOpen;

  @override
  State<HomeReadingRowSection> createState() => _HomeReadingRowSectionState();
}

class _HomeReadingRowSectionState extends State<HomeReadingRowSection> {
  bool _closed = Pref.homeReadingRowClosed;

  void _close() {
    Pref.homeReadingRowClosed = true;
    setState(() => _closed = true);
  }

  @override
  Widget build(BuildContext context) {
    if (_closed) return const SizedBox.shrink();
    if (!Get.isRegistered<HistoryService>()) {
      return const SizedBox.shrink();
    }
    final palette = HomePalette.of(context);
    return Obx(() {
      final entry = pickReadingResume(HistoryService.to.sortedEntries);
      if (entry == null) return const SizedBox.shrink();
      final label = entry.episodeIndex > 0
          ? '继续阅读：《${entry.title}》 · 第 ${entry.episodeIndex + 1} 章'
          : '继续阅读：《${entry.title}》';
      return Padding(
        padding: const EdgeInsets.fromLTRB(homeGutter, 10, homeGutter, 2),
        child: Row(
          children: [
            Icon(
              Icons.menu_book_outlined,
              size: 17,
              color: HomePalette.accentStrong,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: InkWell(
                onTap: () => widget.onOpen(entry.toMediaItem()),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13.5, color: palette.ink),
                ),
              ),
            ),
            IconButton(
              onPressed: _close,
              icon: Icon(Icons.close, size: 16, color: palette.muted),
              tooltip: '关闭',
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            ),
          ],
        ),
      );
    });
  }
}
