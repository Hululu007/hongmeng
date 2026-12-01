import 'package:ds_player/utils/storage.dart' show GStorage;
import 'package:ds_player/utils/storage_key.dart' show SettingBoxKey;

/// 风险检测行模型与报告持久化（docs/security/SOURCE-RISK-CHECK-DESIGN.md）。
///
/// 从 `pages/source_check/risk_check_controller.dart` 抽出（2026-10-22）：
/// 服务端托管页的桥也需要读写同一份报告，页面控制器是 UI 层，服务层不应
/// 反向依赖它。存储键与 JSON 结构保持不变（老报告可直接读）。
class RiskRow {
  const RiskRow({
    required this.siteKey,
    required this.siteName,
    required this.lang,
    required this.path,
    required this.verdict,
    required this.score,
    required this.findings,
    required this.urls,
    required this.skippedReason,
    required this.checkedAt,
  });

  final String siteKey;
  final String siteName;
  final String lang;
  final String? path;
  final String verdict; // safe/warn/block/skipped
  final int score;
  final List<Map<String, dynamic>>? findings;
  final List<String> urls;
  final String? skippedReason;
  final int checkedAt;

  Map<String, dynamic> toJson() => {
        'key': siteKey,
        'name': siteName,
        'lang': lang,
        'path': path,
        'verdict': verdict,
        'score': score,
        'findings': findings,
        'urls': urls,
        'skipped': skippedReason,
        'at': checkedAt,
      };

  static RiskRow fromJson(Map json) => RiskRow(
        siteKey: json['key']?.toString() ?? '',
        siteName: json['name']?.toString() ?? '',
        lang: json['lang']?.toString() ?? '',
        path: json['path']?.toString(),
        verdict: json['verdict']?.toString() ?? 'safe',
        score: (json['score'] as num?)?.toInt() ?? 0,
        findings: [
          for (final f in (json['findings'] as List? ?? const []))
            if (f is Map) Map<String, dynamic>.from(f),
        ],
        urls: [
          for (final u in (json['urls'] as List? ?? const [])) u.toString(),
        ],
        skippedReason: json['skipped']?.toString(),
        checkedAt: (json['at'] as num?)?.toInt() ?? 0,
      );
}

/// 风险检测报告（setting box `riskCheckReport` 整表 JSON）
class RiskCheckReport {
  const RiskCheckReport({
    required this.checkedAt,
    required this.packVersion,
    required this.results,
  });

  final int checkedAt;
  final String packVersion;
  final List<RiskRow> results;

  static const _boxKey = SettingBoxKey.riskCheckReport;

  void save() {
    GStorage.setting.put(_boxKey, {
      'checkedAt': checkedAt,
      'packVersion': packVersion,
      'results': [for (final r in results) r.toJson()],
    });
  }

  static RiskCheckReport? load() {
    final raw = GStorage.setting.get(_boxKey);
    if (raw is! Map) return null;
    final list = (raw['results'] as List? ?? const [])
        .whereType<Map>()
        .map(RiskRow.fromJson)
        .toList();
    if (list.isEmpty) return null;
    return RiskCheckReport(
      checkedAt: (raw['checkedAt'] as num?)?.toInt() ?? 0,
      packVersion: raw['packVersion']?.toString() ?? '',
      results: list,
    );
  }

  static void clear() => GStorage.setting.delete(_boxKey);
}
