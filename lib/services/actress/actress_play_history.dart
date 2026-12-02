/// 演员库播放记忆（本地）：按作品/挂载条目记最后成功的线路与
/// 集内位置，重开续播；看完按统一清尾口径（resume_policy）位置
/// 归零、线路号保留（同短剧「看完留集号」）。
///
/// 存法与网盘/短剧轻历史同款：GStorage.localCache 单键 JSON，
/// 上限 200 条（按更新时间淘汰最旧）。不并入站点 HistoryService：
/// 其条目是站点维度模型（SiteTuple＋T4Vod、渲染进历史页），演员
/// 库作品无站点三元组，硬塞会污染站点历史页；领域自带轻历史是
/// 网盘/短剧已有先例，本批同格。存储未就绪（测试环境）时读写
/// 静默跳过，不抛。
library;

import 'package:ds_player/services/resume_policy.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/storage.dart';

/// 一条演员库播放断点。
class ActressPlayHistoryEntry {
  final int lineIndex;
  final int positionSeconds;
  final int durationSeconds;
  final String title;
  final String cover;
  final int updatedAt;

  const ActressPlayHistoryEntry({
    required this.lineIndex,
    required this.positionSeconds,
    required this.durationSeconds,
    required this.title,
    required this.cover,
    required this.updatedAt,
  });

  Map<String, dynamic> toJson() => {
    'lineIndex': lineIndex,
    'positionSeconds': positionSeconds,
    'durationSeconds': durationSeconds,
    'title': title,
    'cover': cover,
    'updatedAt': updatedAt,
  };

  static ActressPlayHistoryEntry? fromJson(Object? value) {
    if (value is! Map) return null;
    final map = value.map((k, v) => MapEntry(k.toString(), v));
    return ActressPlayHistoryEntry(
      lineIndex: (map['lineIndex'] as num?)?.toInt() ?? 0,
      positionSeconds: (map['positionSeconds'] as num?)?.toInt() ?? 0,
      durationSeconds: (map['durationSeconds'] as num?)?.toInt() ?? 0,
      title: (map['title'] ?? '').toString(),
      cover: (map['cover'] ?? '').toString(),
      updatedAt: (map['updatedAt'] as num?)?.toInt() ?? 0,
    );
  }
}

abstract final class ActressPlayHistory {
  static const String storageKey = 'actress_play_history_v1';
  static const int _maxEntries = 200;

  /// 测试接缝：非空时全走内存表（键＝历史键）。
  static Map<String, ActressPlayHistoryEntry>? debugMemoryOverride;

  static Map<String, ActressPlayHistoryEntry> _readAll() {
    final mem = debugMemoryOverride;
    if (mem != null) return Map.of(mem);
    try {
      final raw = GStorage.localCache.get(storageKey);
      if (raw is String && raw.isNotEmpty) {
        final decoded = JsonUtils.parse(raw);
        if (decoded is Map) {
          final out = <String, ActressPlayHistoryEntry>{};
          for (final e in decoded.entries) {
            final entry = ActressPlayHistoryEntry.fromJson(e.value);
            if (entry != null) out[e.key.toString()] = entry;
          }
          return out;
        }
      }
    } catch (_) {
      // 存储未就绪：当作无历史。
    }
    return <String, ActressPlayHistoryEntry>{};
  }

  static void _writeAll(Map<String, ActressPlayHistoryEntry> all) {
    final mem = debugMemoryOverride;
    if (mem != null) {
      mem
        ..clear()
        ..addAll(all);
      return;
    }
    try {
      final map = {for (final e in all.entries) e.key: e.value.toJson()};
      GStorage.localCache.put(storageKey, JsonUtils.encode(map));
    } catch (_) {
      // 存储未就绪：记不下不挡播放。
    }
  }

  static ActressPlayHistoryEntry? entryOf(String key) {
    if (key.isEmpty) return null;
    return _readAll()[key];
  }

  /// 记一次进度。看完（统一清尾口径）位置归零、线路号保留；
  /// 没看完且刚起播（<5 秒）不落账，免起播即退擦掉真断点。
  static void record({
    required String key,
    required int lineIndex,
    required int positionSeconds,
    required int durationSeconds,
    required String title,
    required String cover,
  }) {
    if (key.isEmpty) return;
    final finished = resumeIsFinished(positionSeconds, durationSeconds);
    if (!finished && positionSeconds < 5) return;
    final all = _readAll();
    all[key] = ActressPlayHistoryEntry(
      lineIndex: lineIndex,
      positionSeconds: finished ? 0 : positionSeconds,
      durationSeconds: durationSeconds,
      title: title,
      cover: cover,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    if (all.length > _maxEntries) {
      final sorted = all.entries.toList()
        ..sort((a, b) => a.value.updatedAt.compareTo(b.value.updatedAt));
      for (final e in sorted.take(all.length - _maxEntries)) {
        all.remove(e.key);
      }
    }
    _writeAll(all);
  }

  /// 从一条已存断点算某条线路的起播位置（秒）：
  /// - [acrossLines] 为真（作品页：多线同片）位置跨线有效；
  /// - 为假（挂载页：线即集）只认同线断点，换集回 0。
  /// 命中后一律经统一清尾口径（看完/剩 ≤2 秒归 0）。
  static int resumePositionOf(
    ActressPlayHistoryEntry? entry, {
    required int lineIndex,
    required bool acrossLines,
  }) {
    if (entry == null) return 0;
    if (!acrossLines && entry.lineIndex != lineIndex) return 0;
    return resumeStartFrom(entry.positionSeconds, entry.durationSeconds);
  }
}
