/// 全局搜索的网盘段检索（19:17 定版）：只搜已刮记录——
/// 刮削缓存里 meta 非空的条目，绝不去网盘现搜文件。
/// 命中口径：标题包含（不分大小写）/ 原始文件名包含 /
/// 番号归一相等或互含（番号先过全应用唯一归一口径）。
library;

import 'drive_code.dart';
import 'drive_wall_model.dart';
import 'pan_scrape_cache.dart';

/// 在刮削记录里搜 [keyword]，结果按更新倒序（与墙面同序）。
List<DriveWallEntry> searchDriveRecords(
  Map<String, PanScrapeCacheRecord> records,
  String keyword, {
  Set<String> hiddenKeys = const {},
}) {
  final kw = keyword.trim();
  if (kw.isEmpty) return const [];
  final kwLower = kw.toLowerCase();
  final kwCanon = actressCanonicalCode(kw);
  final kwAlnum = actressCodeAlnumKey(kw);
  bool matches(DriveWallEntry entry) {
    final meta = entry.meta;
    if (meta.title.toLowerCase().contains(kwLower)) return true;
    if (entry.record.fileName.toLowerCase().contains(kwLower)) return true;
    // 番号归一：查询与记录番号都归一后相等才认精确命中；
    // 查询本身是番号形（归一后非空且与原文同键）时也认
    // 文件名互含（文件名常带番号全形）。
    if (kwCanon.isNotEmpty && meta.code.isNotEmpty) {
      if (actressCanonicalCode(meta.code) == kwCanon) return true;
    }
    if (kwAlnum.length >= 4 &&
        actressCodeAlnumKey(entry.record.fileName).contains(kwAlnum)) {
      return true;
    }
    return false;
  }

  final entries = <DriveWallEntry>[
    for (final entry in records.entries)
      if (entry.value.meta != null && !hiddenKeys.contains(entry.key))
        DriveWallEntry(entry.key, entry.value),
  ]..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
  return [for (final entry in entries) if (matches(entry)) entry];
}
