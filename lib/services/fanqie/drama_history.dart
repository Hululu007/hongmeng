/// 番茄短剧/漫剧观看记忆（本地）：每部剧记最后看到的集与位置，
/// 详情页/全屏流据此续播；看完（距结尾 <30 秒）自清断点只留集号。
///
/// 存法与网盘历史（DriveHistoryStore）同款：GStorage.localCache
/// 单键 JSON，上限 100 部（按更新时间淘汰最旧）。存储未就绪
/// （测试环境）时读写静默跳过，不抛。
library;

import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/storage.dart';

/// 一部剧的观看断点。
class DramaHistoryEntry {
  final int episodeIndex;
  final int positionSeconds;
  final int durationSeconds;
  final String title;
  final String cover;
  final int updatedAt;

  const DramaHistoryEntry({
    required this.episodeIndex,
    required this.positionSeconds,
    required this.durationSeconds,
    required this.title,
    required this.cover,
    required this.updatedAt,
  });

  /// 有可续播位置（没看完且已播过一小段）。
  bool get hasResumePoint =>
      positionSeconds >= 3 &&
      (durationSeconds <= 0 || durationSeconds - positionSeconds >= 30);

  Map<String, dynamic> toJson() => {
    'episodeIndex': episodeIndex,
    'positionSeconds': positionSeconds,
    'durationSeconds': durationSeconds,
    'title': title,
    'cover': cover,
    'updatedAt': updatedAt,
  };

  static DramaHistoryEntry? fromJson(Object? value) {
    if (value is! Map) return null;
    final map = value.map((k, v) => MapEntry(k.toString(), v));
    return DramaHistoryEntry(
      episodeIndex: (map['episodeIndex'] as num?)?.toInt() ?? 0,
      positionSeconds: (map['positionSeconds'] as num?)?.toInt() ?? 0,
      durationSeconds: (map['durationSeconds'] as num?)?.toInt() ?? 0,
      title: (map['title'] ?? '').toString(),
      cover: (map['cover'] ?? '').toString(),
      updatedAt: (map['updatedAt'] as num?)?.toInt() ?? 0,
    );
  }
}

abstract final class DramaHistory {
  static const String storageKey = 'fanqie_drama_history_v1';
  static const int _maxEntries = 100;

  static Map<String, dynamic> _readAll() {
    try {
      final raw = GStorage.localCache.get(storageKey);
      if (raw is String && raw.isNotEmpty) {
        final decoded = JsonUtils.parse(raw);
        if (decoded is Map) {
          return decoded.map((k, v) => MapEntry(k.toString(), v));
        }
      }
    } catch (_) {
      // 存储未就绪：当作无历史。
    }
    return <String, dynamic>{};
  }

  static DramaHistoryEntry? entryOf(String seriesId) {
    if (seriesId.isEmpty) return null;
    return DramaHistoryEntry.fromJson(_readAll()[seriesId]);
  }

  /// 最近观看的剧（按更新时间倒序，最多 [limit] 部），键为 seriesId。
  ///
  /// 红果设备检测的候选源：唐三果口径优先最近观看，本壳短剧历史现成，
  /// 检测先拿真看过的剧走裁决，比首页候选更贴实测语义。存储未就绪回空表。
  static List<MapEntry<String, DramaHistoryEntry>> recentEntries({
    int limit = 3,
  }) {
    final all = _readAll();
    final entries = <MapEntry<String, DramaHistoryEntry>>[];
    for (final e in all.entries) {
      final parsed = DramaHistoryEntry.fromJson(e.value);
      if (parsed != null && e.key.isNotEmpty) {
        entries.add(MapEntry(e.key, parsed));
      }
    }
    entries.sort((a, b) => b.value.updatedAt.compareTo(a.value.updatedAt));
    return entries.take(limit).toList();
  }

  static void record({
    required String seriesId,
    required int episodeIndex,
    required int positionSeconds,
    required int durationSeconds,
    required String title,
    required String cover,
  }) {
    if (seriesId.isEmpty) return;
    try {
      final all = _readAll();
      // 看完自清断点：距结尾 <30 秒只留集号，位置归零。
      final finished =
          durationSeconds > 0 && durationSeconds - positionSeconds < 30;
      all[seriesId] = DramaHistoryEntry(
        episodeIndex: episodeIndex,
        positionSeconds: finished ? 0 : positionSeconds,
        durationSeconds: durationSeconds,
        title: title,
        cover: cover,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ).toJson();
      if (all.length > _maxEntries) {
        final sorted = all.entries.toList()
          ..sort((a, b) {
            final ea = DramaHistoryEntry.fromJson(a.value);
            final eb = DramaHistoryEntry.fromJson(b.value);
            return (ea?.updatedAt ?? 0).compareTo(eb?.updatedAt ?? 0);
          });
        for (final e in sorted.take(all.length - _maxEntries)) {
          all.remove(e.key);
        }
      }
      GStorage.localCache.put(storageKey, JsonUtils.encode(all));
    } catch (_) {
      // 存储未就绪：记不下不挡播放。
    }
  }
}
