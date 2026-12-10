import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/storage.dart';

/// 网盘播放历史（多源合映网盘批）：媒体墙「继续观看」段的数据源。
///
/// 凡人侧墙面读壳的播放历史筛网盘作品；DS 的全局历史是站点维度
/// 的模型，网盘文件套不进去，故网盘自带一份轻历史：按
/// `providerId|fileId` 记标题/封面/断点/时长/更新时刻，落
/// GStorage.localCache 单键 JSON。看完（断点距结尾 <30 秒或
/// ≥95%）自动清条目，与全线「看完自清」口径一致。
class DriveHistoryEntry {
  const DriveHistoryEntry({
    required this.providerId,
    required this.fileId,
    required this.title,
    required this.cover,
    required this.positionSeconds,
    required this.durationSeconds,
    required this.updatedAtMs,
  });

  final String providerId;
  final String fileId;
  final String title;
  final String cover;
  final int positionSeconds;
  final int durationSeconds;
  final int updatedAtMs;

  String get key => '$providerId|$fileId';

  /// 有真断点才进继续观看（起播即退出不算）。
  bool get hasResumePoint =>
      positionSeconds >= 10 &&
      (durationSeconds <= 0 || positionSeconds < durationSeconds - 30);

  Map<String, dynamic> toJson() => {
        'providerId': providerId,
        'fileId': fileId,
        'title': title,
        'cover': cover,
        'positionSeconds': positionSeconds,
        'durationSeconds': durationSeconds,
        'updatedAtMs': updatedAtMs,
      };

  static DriveHistoryEntry? fromJson(Object? value) {
    if (value is! Map) return null;
    final map = Map<String, dynamic>.from(value);
    final providerId = map['providerId']?.toString() ?? '';
    final fileId = map['fileId']?.toString() ?? '';
    if (providerId.isEmpty || fileId.isEmpty) return null;
    return DriveHistoryEntry(
      providerId: providerId,
      fileId: fileId,
      title: map['title']?.toString() ?? '',
      cover: map['cover']?.toString() ?? '',
      positionSeconds: (map['positionSeconds'] as num?)?.toInt() ?? 0,
      durationSeconds: (map['durationSeconds'] as num?)?.toInt() ?? 0,
      updatedAtMs: (map['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

abstract final class DriveHistoryStore {
  static const String storageKey = 'drive_play_history_v1';

  /// 测试接缝：非空时全走内存表。
  static Map<String, DriveHistoryEntry>? debugMemoryOverride;

  static Map<String, DriveHistoryEntry> _readAll() {
    final mem = debugMemoryOverride;
    if (mem != null) return Map.of(mem);
    final raw = GStorage.localCache.get(storageKey);
    if (raw is! String || raw.isEmpty) return {};
    final decoded = JsonUtils.parse(raw);
    if (decoded is! Map) return {};
    final out = <String, DriveHistoryEntry>{};
    for (final value in decoded.values) {
      final entry = DriveHistoryEntry.fromJson(value);
      if (entry != null) out[entry.key] = entry;
    }
    return out;
  }

  static void _writeAll(Map<String, DriveHistoryEntry> all) {
    final mem = debugMemoryOverride;
    if (mem != null) {
      mem
        ..clear()
        ..addAll(all);
      return;
    }
    final map = {for (final e in all.entries) e.key: e.value.toJson()};
    GStorage.localCache.put(storageKey, JsonUtils.encode(map));
  }

  /// 全部条目（按更新时刻倒序）。
  static List<DriveHistoryEntry> all() {
    final entries = _readAll().values.toList()
      ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
    return entries;
  }

  /// 继续观看名单（有断点的，最多 [limit] 条）。
  static List<DriveHistoryEntry> resumeList({int limit = 20}) =>
      [for (final e in all()) if (e.hasResumePoint) e].take(limit).toList();

  static DriveHistoryEntry? entryOf(String providerId, String fileId) =>
      _readAll()['$providerId|$fileId'];

  /// 记一次进度；看完自动清条目。
  static void record({
    required String providerId,
    required String fileId,
    required String title,
    required String cover,
    required int positionSeconds,
    required int durationSeconds,
  }) {
    if (fileId.isEmpty) return;
    final all = _readAll();
    final key = '$providerId|$fileId';
    final finished = durationSeconds > 0 &&
        (positionSeconds >= durationSeconds - 30 ||
            positionSeconds * 20 >= durationSeconds * 19);
    if (finished) {
      if (all.remove(key) != null) _writeAll(all);
      return;
    }
    if (positionSeconds < 5) return;
    all[key] = DriveHistoryEntry(
      providerId: providerId,
      fileId: fileId,
      title: title,
      cover: cover,
      positionSeconds: positionSeconds,
      durationSeconds: durationSeconds,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    // 上限 200 条，淘汰最旧。
    if (all.length > 200) {
      final sorted = all.values.toList()
        ..sort((a, b) => a.updatedAtMs.compareTo(b.updatedAtMs));
      for (final e in sorted.take(all.length - 200)) {
        all.remove(e.key);
      }
    }
    _writeAll(all);
  }

  static void remove(String providerId, String fileId) {
    final all = _readAll();
    if (all.remove('$providerId|$fileId') != null) _writeAll(all);
  }
}
