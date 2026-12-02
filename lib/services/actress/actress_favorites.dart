import 'dart:convert';

import 'package:get/get.dart';

import 'package:ds_player/services/actress/actress_merge_service.dart';
import 'package:ds_player/services/site/detail_enrich_service.dart'
    show extractDetailAvCode;
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_key.dart' show SettingBoxKey;

/// 演员库作品收藏条目（快照式：收藏当时的标题/封面/番号/
/// 来源标记一并落账，收藏页不依赖原作品还在不在列表里；
/// 照火蚁 _FavItem 的账面形状，id/source/title/cover/code）。
class ActressFavoriteEntry {
  const ActressFavoriteEntry({
    required this.id,
    required this.isLocal,
    this.siteKey = '',
    required this.title,
    this.pic = '',
    this.code = '',
    this.marks = const [],
    this.time = 0,
  });

  /// 作品 id（本地＝库内 vod_id；在线＝站内 vod id）。
  final String id;

  /// true＝本地库作品；false＝在线站作品（[siteKey] 为来源站）。
  final bool isLocal;
  final String siteKey;
  final String title;
  final String pic;

  /// 番号（提不出为空串，卡上不显示空番号行由卡组件处理）。
  final String code;

  /// 来源标记名（ActressSourceMark.name 列表，卡角标/「有资源」
  /// 判定用）。
  final List<String> marks;

  /// 收藏时间（毫秒），列表按收藏序（新在前）存，不靠它排序。
  final int time;

  /// 收藏身份键：本地与在线同 id 不撞账（本地库 vod_id 与站内
  /// id 是两套编号）。
  String get key => actressFavoriteKeyOf(
        isLocal: isLocal,
        id: id,
        siteKey: siteKey,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'isLocal': isLocal,
        'siteKey': siteKey,
        'title': title,
        'pic': pic,
        'code': code,
        'marks': marks,
        'time': time,
      };

  factory ActressFavoriteEntry.fromJson(Map<String, dynamic> json) =>
      ActressFavoriteEntry(
        id: json['id'] as String? ?? '',
        isLocal: json['isLocal'] as bool? ?? true,
        siteKey: json['siteKey'] as String? ?? '',
        title: json['title'] as String? ?? '',
        pic: json['pic'] as String? ?? '',
        code: json['code'] as String? ?? '',
        marks: [
          for (final m in (json['marks'] as List? ?? const []))
            m.toString(),
        ],
        time: (json['time'] as num?)?.toInt() ?? 0,
      );
}

/// 收藏身份键纯函数：本地 `local:<id>`、在线
/// `online:<siteKey>:<id>`。
String actressFavoriteKeyOf({
  required bool isLocal,
  required String id,
  String siteKey = '',
}) =>
    isLocal ? 'local:$id' : 'online:$siteKey:$id';

/// 切换纯函数：账里已有同键条目→移除；没有→新条目插到
/// 表头（新收藏在前，与全局收藏/火蚁收藏同序）。不改入参。
List<ActressFavoriteEntry> toggleActressFavorite(
  List<ActressFavoriteEntry> current,
  ActressFavoriteEntry entry,
) {
  final next = List<ActressFavoriteEntry>.of(current);
  final hit = next.indexWhere((row) => row.key == entry.key);
  if (hit >= 0) {
    next.removeAt(hit);
  } else {
    next.insert(0, entry);
  }
  return next;
}

/// 合并作品→收藏条目（纯函数）：带本地标记的行记本地账
/// （双有作品点开走本地作品页，身份归本地）；纯在线行记
/// 在线账并带来源站 key。番号从标题提取、提不出留空不编。
ActressFavoriteEntry actressFavoriteEntryOf(
  ActressMergedWork merged, {
  int time = 0,
}) {
  final work = merged.work;
  final isLocal = merged.hasLocal;
  return ActressFavoriteEntry(
    id: work.vodId,
    isLocal: isLocal,
    siteKey: isLocal ? '' : (merged.site?.key ?? ''),
    title: work.title,
    pic: work.picUrl,
    code: extractDetailAvCode(work.title, id: work.vodId) ?? '',
    marks: [for (final mark in merged.marks) mark.name],
    time: time,
  );
}

/// 演员库作品收藏账（模块内建账，2026-12-02 合并批按用户
/// 17:51 令落实真收藏）：Rx 镜像＋设置箱 JSON 落盘双写，
/// 与 [ActressPrefs] 同范式（常驻页订阅即时联动）。
///
/// 为什么不接全局 FavoriteService：那本账按 siteKey:vodId
/// 记账、值里要站点三元组，只覆盖在线站作品；本地库作品
/// 没有站点元组、进不了那本账。演员库本地＋在线是一个整
/// 体，故模块内建一本账（火蚁演员库亦是自有收藏账）。
abstract final class ActressFavorites {
  static final RxList<ActressFavoriteEntry> entries =
      RxList<ActressFavoriteEntry>(_load());

  static List<ActressFavoriteEntry> _load() {
    try {
      final raw = GStorage.setting.get(SettingBoxKey.actressFavoriteWorks);
      if (raw is! String || raw.isEmpty) return const [];
      final rows = jsonDecode(raw) as List;
      return [
        for (final row in rows)
          if (row is Map)
            ActressFavoriteEntry.fromJson(
              Map<String, dynamic>.from(row),
            ),
      ];
    } catch (_) {
      // 坏数据当空账，不挡页面。
      return const [];
    }
  }

  static void _save() {
    GStorage.setting.put(
      SettingBoxKey.actressFavoriteWorks,
      jsonEncode([for (final row in entries) row.toJson()]),
    );
  }

  static bool isFavorite(ActressMergedWork merged) {
    final key = actressFavoriteEntryOf(merged).key;
    return entries.any((row) => row.key == key);
  }

  static bool isFavoriteEntry(ActressFavoriteEntry entry) =>
      entries.any((row) => row.key == entry.key);

  /// 切换收藏，返回切换后是否已收藏（页面给中文反馈用）。
  static bool toggle(ActressMergedWork merged) {
    final entry = actressFavoriteEntryOf(
      merged,
      time: DateTime.now().millisecondsSinceEpoch,
    );
    final next = toggleActressFavorite(entries, entry);
    entries.assignAll(next);
    _save();
    return entries.any((row) => row.key == entry.key);
  }

  /// 收藏页内直接对条目切换（取消收藏）。
  static void toggleEntry(ActressFavoriteEntry entry) {
    entries.assignAll(toggleActressFavorite(entries, entry));
    _save();
  }
}
