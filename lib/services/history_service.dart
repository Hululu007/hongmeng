import 'package:ds_player/utils/json_utils.dart';
import 'dart:convert' show jsonEncode, utf8;

import 'package:crypto/crypto.dart' show sha1;
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/box_backup.dart';
import 'package:ds_player/utils/history_backup.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:get/get.dart';

/// Hive String key 上限 255：vodId 可能是超长 URL/JSON（如设置中心 action
/// 条目），超限时降级为 sha1 摘要；读写两侧同走本函数保证一致
String _boxKey(String siteKey, String vodId) {
  final raw = '$siteKey:$vodId';
  return raw.length <= 255 ? raw : 'h:${sha1.convert(utf8.encode(raw))}';
}

/// 收藏：box key = siteKey:vodId，值含 site 三元组 + vod 精简字段 + 时间
class FavoriteService extends GetxService {
  static FavoriteService get to => Get.find();

  final favorites = RxMap<String, dynamic>();

  @override
  void onInit() {
    super.onInit();
    _load();
  }

  void _load() {
    // 显式 clear+addAll+refresh：RxMap.assignAll 在「清空」场景不可靠
    // （旧条目残留且不通知 UI，收藏清空要执行两次才生效的实锤根因）
    favorites
      ..clear()
      ..addAll(Map<String, dynamic>.from(GStorage.favorite.toMap()))
      ..refresh();
  }

  /// 备份恢复后的重载入口（BACKUP-RESTORE §5.5 分发重载）
  void reloadFromBox() => _load();

  static String _key(String siteKey, String vodId) => _boxKey(siteKey, vodId);

  bool isFav(String siteKey, String vodId) =>
      GStorage.favorite.containsKey(_key(siteKey, vodId));

  void toggle(SiteTuple tuple, T4Vod vod) {
    final key = _key(tuple.key, vod.vodId);
    // 增量更新（PERF B2-2，对照 History.record 模式）：单键增删 RxMap 直接
    // 通知，不再全量 _load 重建（收藏数千条时点收藏几十 ms 卡顿）；clear
    // 场景保留 _load——RxMap 清空 assignAll 不可靠是实锤
    if (isFav(tuple.key, vod.vodId)) {
      GStorage.favorite.delete(key);
      favorites.remove(key);
    } else {
      final entry = {
        'site': tuple.toMap(),
        'vodId': vod.vodId,
        'vodName': vod.vodName,
        'vodPic': vod.vodPic,
        'vodRemarks': vod.vodRemarks,
        'time': DateTime.now().millisecondsSinceEpoch,
      };
      GStorage.favorite.put(key, entry);
      favorites[key] = entry;
    }
  }

  void remove(String key) {
    GStorage.favorite.delete(key);
    favorites.remove(key);
  }

  /// 清空必须 await box.clear()：hive_ce 的 clear 实现是「await backend 清
  /// 文件之后才清 keystore（内存）」——不 await 就跑 _load 的话，toMap 读到
  /// 的还是未清的内存旧条目，整箱搬回 RxMap（「清空要操作两遍才生效」实锤
  /// 根因：第一遍只清了磁盘，第二遍内存已空才显示正常）
  Future<void> clear() async {
    await GStorage.favorite.clear();
    // 清空语义闭环（G2d）：作废 L1 备份，防「清空后下次启动整箱复活」
    BoxBackups.favorite.discard();
    _load();
  }

  // ignore: invalid_use_of_protected_member
  String exportJson() => jsonEncode({'favorites': favorites.value});

  /// 返回导入条数
  int importJson(String content) {
    final json = JsonUtils.parseStrict(content);
    if (json is! Map || json['favorites'] is! Map) {
      throw const FormatException('格式错误：缺少 favorites');
    }
    var count = 0;
    (json['favorites'] as Map).forEach((key, value) {
      if (value is Map) {
        GStorage.favorite.put(key.toString(), value);
        count++;
      }
    });
    _load();
    return count;
  }
}

/// 历史：box key = siteKey:vodId（同键覆盖），含线路/集数/进度。
/// 条目上限 500（LRU 按 time 驱逐最旧，超出即删且不墓碑——用户重看会重新
/// record 进来），防 Hive box 无限膨胀（docs/infra/CODE-AUDIT-2026-09-21.md §四.9）
class HistoryService extends GetxService {
  /// 历史条目上限（超出按 time 升序驱逐最旧）
  static const int _maxEntries = 500;

  /// 崩溃兜底备份节流间隔（record 每 5 秒一次，全量快照按 60s 节流；
  /// 退后台另有无条件拍点，见 main.dart AppLifecycleListener）
  static const Duration _backupInterval = Duration(seconds: 60);
  DateTime _lastBackupAt = DateTime.now();

  static HistoryService get to => Get.find();

  final histories = RxMap<String, dynamic>();

  /// 播放中用户删除的条目墓碑：DetailController 播放期间每 5 秒 record()
  /// 写回历史，不拦的话删除后条目立刻复活（「删两次才生效」实锤根因）。
  /// 重新进详情页观看时 [revive] 解除
  final Set<String> _removedTombstones = {};

  @override
  void onInit() {
    super.onInit();
    _load();
  }

  void _load() {
    // 同 FavoriteService：assignAll 清空场景不可靠，显式重建+refresh
    histories
      ..clear()
      ..addAll(Map<String, dynamic>.from(GStorage.history.toMap()))
      ..refresh();
  }

  /// 备份恢复后的重载入口（BACKUP-RESTORE §5.5 分发重载）
  void reloadFromBox() => _load();

  List<MapEntry<String, Map<String, dynamic>>> get sortedEntries {
    // 必须经 .value 读取：RxMap 的 entries 等 MapMixin 成员不经 value
    // getter 拦截，Obx 不注册依赖（页面删除不刷新的实锤根因）
    // ignore: invalid_use_of_protected_member
    final entries = histories.value.entries
        .map((e) => MapEntry(e.key, Map<String, dynamic>.from(e.value as Map)))
        .toList()
      ..sort((a, b) => ((b.value['time'] as int?) ?? 0)
          .compareTo((a.value['time'] as int?) ?? 0));
    return entries;
  }

  void record({
    required SiteTuple tuple,
    required T4Vod vod,
    required int lineIndex,
    required int episodeIndex,
    required int positionSeconds,
    int? durationSeconds,
    int? headSkip,
    int? tailSkip,
    double? readerScrollRatio,
    int? readerPage,
    String? mergeVodId,
    String? mergeTid,
    String? mergeCategoryName,
    String? historyKey,
  }) {
    if (vod.vodId.isEmpty || tuple.key.isEmpty) return;
    // historyKey：merge 模式传入口条目 id——部分源 detail 回显的 vod_id
    // 与列表条目 id 不一致，回显 id 做 key 恢复时查不到历史
    final key = _boxKey(tuple.key, historyKey ?? vod.vodId);
    // 播放中已被用户删除的条目不写回（墓碑拦截，防复活）
    if (_removedTombstones.contains(key)) return;
    // 未显式传跳过设置时沿用该片已有记忆（docs/player/PLAYER-ENHANCE.md §一）
    final existing = GStorage.history.get(key) is Map
        ? Map<String, dynamic>.from(GStorage.history.get(key) as Map)
        : null;
    GStorage.history.put(key, {
      'site': tuple.toMap(),
      'vodId': vod.vodId,
      'vodName': vod.vodName,
      'vodPic': vod.vodPic,
      'vodRemarks': vod.vodRemarks,
      'lineIndex': lineIndex,
      'episodeIndex': episodeIndex,
      'position': positionSeconds,
      'duration': durationSeconds ?? 0,
      'headSkip': headSkip ?? existing?['headSkip'],
      'tailSkip': tailSkip ?? existing?['tailSkip'],
      // 阅读进度（docs/reader/READER-DESIGN.md §3.5）：旧记录缺字段按 null 存，
      // 读取侧 ?? 0 兼容；不显式传时沿用已有记忆防翻页抖动抹掉进度
      'readerScrollRatio':
          readerScrollRatio ?? existing?['readerScrollRatio'],
      'readerPage': readerPage ?? existing?['readerPage'],
      // mergeList 合并分类锚点（docs/t4/MERGE-LIST-DESIGN.md §三）：恢复时
      // 优先按 mergeVodId 匹配合并列表索引，mergeTid 供历史页重进重建线路；
      // 非 merge 播放显式清空，防旧 merge 记忆残留错位
      'mergeVodId': mergeVodId,
      'mergeTid': mergeTid,
      'mergeCategoryName': mergeCategoryName,
      'time': DateTime.now().millisecondsSinceEpoch,
    });
    // 增量更新内存 RxMap：不再 _load() 整箱 clear+addAll 重建（播放中每
    // 5 秒 record 一次，全量重建是持续 O(n) 写放大）。同键覆盖 GetX 相等
    // 短路不通知，refresh 强制发一次保证 UI 刷新
    histories[key] = Map<String, dynamic>.from(GStorage.history.get(key) as Map);
    histories.refresh();
    _evictOverflow();
    _maybeBackup();
  }

  /// 崩溃兜底快照（lib/utils/history_backup.dart）：record 高频，60s 节流
  void _maybeBackup() {
    final now = DateTime.now();
    if (now.difference(_lastBackupAt) < _backupInterval) return;
    _lastBackupAt = now;
    HistoryBackup.save();
  }

  /// LRU 驱逐：超出上限时按 time 升序删除最旧条目，同步移出内存 RxMap。
  /// 驱逐条目**不加墓碑**——墓碑语义是「用户删除不写回」，LRU 驱逐后用户
  /// 重新观看应重新记入历史
  void _evictOverflow() {
    final overflow = GStorage.history.length - _maxEntries;
    if (overflow <= 0) return;
    // 必须经 .value 读取（同 sortedEntries：MapMixin 成员不经 Obx 依赖拦截）
    // ignore: invalid_use_of_protected_member
    final entries = histories.value.entries.toList()
      ..sort((a, b) => ((a.value['time'] as int?) ?? 0)
          .compareTo((b.value['time'] as int?) ?? 0));
    for (final e in entries.take(overflow)) {
      GStorage.history.delete(e.key);
      histories.remove(e.key);
    }
    histories.refresh();
  }

  Map<String, dynamic>? get(String siteKey, String vodId) =>
      GStorage.history.get(_boxKey(siteKey, vodId)) is Map
          ? Map<String, dynamic>.from(
              GStorage.history.get(_boxKey(siteKey, vodId)) as Map,
            )
          : null;

  void remove(String key) {
    GStorage.history.delete(key);
    _removedTombstones.add(key);
    _load();
    // 删至空箱同步作废备份，防下次启动整箱复活（同 clear）
    if (GStorage.history.isEmpty) HistoryBackup.discard();
  }

  /// 重新观看已删除的影片（进详情页）时解除墓碑，恢复历史记录
  void revive(String siteKey, String vodId) =>
      _removedTombstones.remove(_boxKey(siteKey, vodId));

  /// 条目 box key（详情页/外部对齐墓碑用）
  static String keyOf(String siteKey, String vodId) => _boxKey(siteKey, vodId);

  /// 同 FavoriteService.clear：必须 await box.clear()（hive_ce 的 keystore
  /// 内存清空在 await backend 之后，不 await 则 _load 把旧条目整箱搬回）
  Future<void> clear() async {
    // 全量墓碑：清空确认后，播放中影片同样不得被 record 复活
    // ignore: invalid_use_of_protected_member
    _removedTombstones.addAll(histories.value.keys.cast<String>());
    await GStorage.history.clear();
    _load();
    HistoryBackup.discard(); // 同步作废备份，防「清空后启动复活」
  }

  // ignore: invalid_use_of_protected_member
  String exportJson() => jsonEncode({'histories': histories.value});

  /// 返回导入条数
  int importJson(String content) {
    final json = JsonUtils.parseStrict(content);
    if (json is! Map || json['histories'] is! Map) {
      throw const FormatException('格式错误：缺少 histories');
    }
    var count = 0;
    (json['histories'] as Map).forEach((key, value) {
      if (value is Map) {
        GStorage.history.put(key.toString(), value);
        count++;
      }
    });
    _load();
    HistoryBackup.save(); // 批量导入是大变更，立即拍快照
    return count;
  }
}
