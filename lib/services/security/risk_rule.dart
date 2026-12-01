/// 源码风险检测规则模型（docs/security/SOURCE-RISK-CHECK-DESIGN.md）。
///
/// 规则集以 JSON 规则包分发（插件化：内置 assets 基线 + 用户导入整体
/// 替换），引擎（RiskDetector）只消费这里的模型——规则可持续更新而
/// 壳子零改动。评分口径移植 PythonSourceSecurityAuditor（Java 参考
/// 实现）的 v2 模型。
library;

import 'package:flutter/foundation.dart' show debugPrint;

/// 严重度（weight 参与评分：铁证型按次累加，能力型同规则只计一次）
enum RiskSeverity {
  high(40, '高危'),
  medium(12, '中危'),
  low(4, '低危'),
  info(0, '提示');

  const RiskSeverity(this.weight, this.label);
  final int weight;
  final String label;

  static RiskSeverity of(String? raw) => switch (raw?.toLowerCase()) {
        'high' => RiskSeverity.high,
        'medium' => RiskSeverity.medium,
        'info' => RiskSeverity.info,
        _ => RiskSeverity.low,
      };
}

/// 规则作用视图：code=去注释+字符串内容置空（调用类规则）；full=仅去
/// 注释（字符串字面量类规则，如敏感路径硬编码/webhook 关键词）
enum RiskView { code, full }

/// 语言（html 的 js 规则跑 <script> 段提取，见 RiskDetector）
const riskLangs = {'py', 'js', 'php', 'html'};

class RiskRule {
  const RiskRule({
    required this.id,
    required this.lang,
    required this.category,
    required this.severity,
    required this.view,
    required this.desc,
    required this.pattern,
  });

  final String id;
  final String lang;
  final String category;
  final RiskSeverity severity;
  final RiskView view;
  final String desc;
  final RegExp pattern;

  static RiskRule? parse(Map json) {
    final id = json['id']?.toString() ?? '';
    final regex = json['regex']?.toString() ?? '';
    final lang = json['lang']?.toString() ?? '';
    if (id.isEmpty || regex.isEmpty || !riskLangs.contains(lang)) return null;
    final RegExp pat;
    try {
      pat = RegExp(regex, caseSensitive: false);
    } catch (e) {
      debugPrint('[risk-rule] bad regex $id: $e');
      return null;
    }
    return RiskRule(
      id: id,
      lang: lang,
      category: json['category']?.toString() ?? 'other',
      severity: RiskSeverity.of(json['severity']?.toString()),
      view: json['view']?.toString() == 'full' ? RiskView.full : RiskView.code,
      desc: json['desc']?.toString() ?? id,
      pattern: pat,
    );
  }
}

/// 组合启发式：parts 每组（组内任一 ruleId 的命中行集合）都非空且跨组
/// 存在行距 ≤window 的配对 → 产出一条 [severity] 铁证（按次累加计分）
class RiskHeuristic {
  const RiskHeuristic({
    required this.id,
    required this.lang,
    required this.severity,
    required this.window,
    required this.desc,
    required this.parts,
  });

  final String id;
  final String lang;
  final RiskSeverity severity;
  final int window;
  final String desc;
  final List<List<String>> parts;

  static RiskHeuristic? parse(Map json) {
    final id = json['id']?.toString() ?? '';
    final lang = json['lang']?.toString() ?? '';
    final rawParts = json['parts'];
    if (id.isEmpty || !riskLangs.contains(lang) || rawParts is! List) {
      return null;
    }
    final parts = <List<String>>[
      for (final g in rawParts)
        if (g is List)
          [for (final r in g) r.toString()],
    ];
    if (parts.any((g) => g.isEmpty)) return null;
    return RiskHeuristic(
      id: id,
      lang: lang,
      severity: RiskSeverity.of(json['severity']?.toString()),
      window: (json['window'] as num?)?.toInt() ?? 8,
      desc: json['desc']?.toString() ?? id,
      parts: parts,
    );
  }
}

/// 计数器型规则：[pattern] 全文命中 ≥[threshold] → 一条铁证/发现
/// （\xHH 密度、chr()/fromCharCode 拼接密度等混淆特征）
class RiskCounter {
  const RiskCounter({
    required this.id,
    required this.lang,
    required this.severity,
    required this.threshold,
    required this.desc,
    required this.pattern,
  });

  final String id;
  final String lang;
  final RiskSeverity severity;
  final int threshold;
  final String desc;
  final RegExp pattern;

  static RiskCounter? parse(Map json) {
    final id = json['id']?.toString() ?? '';
    final regex = json['pattern']?.toString() ?? '';
    final lang = json['lang']?.toString() ?? '';
    if (id.isEmpty || regex.isEmpty || !riskLangs.contains(lang)) return null;
    return RiskCounter(
      id: id,
      lang: lang,
      severity: RiskSeverity.of(json['severity']?.toString()),
      threshold: (json['threshold'] as num?)?.toInt() ?? 10,
      desc: json['desc']?.toString() ?? id,
      pattern: RegExp(regex, caseSensitive: false),
    );
  }
}

/// 规则包（完整规则集快照——用户导入的包整体替换内置，不做逐条合并）
class RiskRulePack {
  const RiskRulePack({
    required this.version,
    required this.rules,
    required this.heuristics,
    required this.counters,
    required this.builtin,
  });

  final String version;
  final List<RiskRule> rules;
  final List<RiskHeuristic> heuristics;
  final List<RiskCounter> counters;

  /// true = assets 内置基线；false = 用户导入包
  final bool builtin;

  static RiskRulePack? parse(Map json, {required bool builtin}) {
    final rawRules = json['rules'] as List? ?? const [];
    final rules = <RiskRule>[
      for (final r in rawRules)
        ?(r is Map ? RiskRule.parse(r) : null),
    ];
    if (rules.isEmpty) return null;
    return RiskRulePack(
      version: json['version']?.toString() ?? '0',
      rules: rules,
      heuristics: [
        for (final h in (json['heuristics'] as List? ?? const []))
          ?(h is Map ? RiskHeuristic.parse(h) : null),
      ],
      counters: [
        for (final c in (json['counters'] as List? ?? const []))
          ?(c is Map ? RiskCounter.parse(c) : null),
      ],
      builtin: builtin,
    );
  }
}
