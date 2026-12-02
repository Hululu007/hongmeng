/// 检测报告按站历史存档（setting box `siteCheckHistory`）。
///
/// 主报告（SiteCheckReport）只留最新一轮整表；本存档按站留最近
/// [maxPerSite] 次结果（带各自 checkedAt），供「修后复检」前后对比
/// （site_recheck）与助手回看某站的历史判定。低危可再生数据，不进
/// siteBackup 三层防护（与主报告同档）。
library;

import 'package:collection/collection.dart';
import 'package:ds_player/services/site/site_checker.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_key.dart';

abstract final class SiteCheckHistory {
  /// 每站保留上限（够前后对比 + 看趋势，不无限涨）
  static const int maxPerSite = 5;

  /// 存档站数上限（超出时淘汰最新结果最旧的站）
  static const int maxSites = 300;

  /// 纯变换：把 [fresh] 并入 [current]（siteKey → 最新在前的结果列），
  /// 返回新表（不改入参）。去重键 (siteKey, checkedAt)：检测页的合并
  /// 保存会把旧结果原样再存一遍，同键不重复入档。契约测试直入。
  static Map<String, List<SiteCheckResult>> mergeInto(
    Map<String, List<SiteCheckResult>> current,
    Iterable<SiteCheckResult> fresh,
  ) {
    final out = <String, List<SiteCheckResult>>{
      for (final e in current.entries) e.key: List.of(e.value),
    };
    for (final r in fresh) {
      if (r.siteKey.isEmpty) continue;
      final list = out.putIfAbsent(r.siteKey, () => <SiteCheckResult>[]);
      if (list.any((e) => e.checkedAt == r.checkedAt)) continue;
      list.add(r);
      list.sort((a, b) => b.checkedAt.compareTo(a.checkedAt));
      if (list.length > maxPerSite) list.removeRange(maxPerSite, list.length);
    }
    if (out.length > maxSites) {
      final keysByOldest = out.entries.toList()
        ..sort((a, b) => (a.value.firstOrNull?.checkedAt ?? 0)
            .compareTo(b.value.firstOrNull?.checkedAt ?? 0));
      for (final e in keysByOldest.take(out.length - maxSites)) {
        out.remove(e.key);
      }
    }
    return out;
  }

  static Map<String, List<SiteCheckResult>> loadAll() {
    final raw = GStorage.setting.get(SettingBoxKey.siteCheckHistory);
    if (raw is! String || raw.isEmpty) return {};
    final json = JsonUtils.parseStrict(raw);
    if (json is! Map) return {};
    final sites = json['sites'];
    if (sites is! Map) return {};
    return {
      for (final e in sites.entries)
        e.key.toString(): (e.value as List? ?? const [])
            .whereType<Map>()
            .map(SiteCheckResult.fromJson)
            .toList(),
    };
  }

  /// 某站历史（最新在前）；无存档返回空表
  static List<SiteCheckResult> ofSite(String siteKey) =>
      loadAll()[siteKey] ?? const [];

  /// 一批结果入档（报告保存点调用：批量检测落报告处 + 检测页保存处 +
  /// site_recheck）。失败静默——历史是辅助数据，绝不拖垮主报告保存。
  static void appendAll(Iterable<SiteCheckResult> results) {
    try {
      final merged = mergeInto(loadAll(), results);
      GStorage.setting.put(
        SettingBoxKey.siteCheckHistory,
        JsonUtils.encode({
          'sites': {
            for (final e in merged.entries)
              e.key: e.value.map((r) => r.toJson()).toList(),
          },
        }),
      );
    } catch (_) {}
  }
}
