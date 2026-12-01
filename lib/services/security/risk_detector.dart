import 'dart:convert' show jsonEncode;

import 'package:ds_player/services/security/risk_rule.dart';

/// 源码静态风险审计引擎（docs/security/SOURCE-RISK-CHECK-DESIGN.md）。
///
/// 移植 PythonSourceSecurityAuditor（Java 参考实现）核心设计：
/// - 双视图清洗：去注释（FULL）/ 再把字符串内容置空（CODE）——保偏移
///   等长替换，行号可回溯原文；
/// - v2 评分：HIGH 与启发式铁证按次累加，MEDIUM/LOW 能力型同规则全文件
///   只计一次（防合法协议原语重复计分误报）；
/// - 组合启发式：parts 各组命中行距 ≤window 配对 → 组合铁证；
/// - 判定：≥80 block / ≥30 warn / 其余 pass。
///
/// html 双层扫描：html 规则跑去注释全文（FULL），js 规则跑提取的
/// `<script>` 段（段内 js 双视图清洗，行号映射回原文件）。
class RiskDetector {
  RiskDetector._();

  static const blockScore = 80;
  static const warnScore = 30;

  /// 单文件扫描上限（字符）——超大文件截断保头尾
  static const maxChars = 2 * 1024 * 1024;

  static RiskResult detect(String code, String lang, RiskRulePack pack) {
    if (code.length > maxChars) {
      code = '${code.substring(0, maxChars ~/ 2)}\n/* …[超大文件已截断]… */\n'
          '${code.substring(code.length - maxChars ~/ 2)}';
    }
    final lineStarts = _lineStartsOf(code);
    final findings = <String, RiskFinding>{};

    if (lang == 'html') {
      final full = _stripHtmlComments(code);
      // html 专属规则：FULL 视图全文
      for (final r in pack.rules) {
        if (r.lang != 'html') continue;
        _matchRule(r, r.view == RiskView.full ? full : code, findings,
            original: code, lineStarts: lineStarts);
      }
      _runCounters(pack, 'html', full, findings, code, lineStarts, 0);
      // js 规则与 js 计数器：script 段提取（段内 js 清洗，行号偏移映射回原文）
      final segs = _extractScriptSegments(code);
      for (final seg in segs) {
        final fullSeg = _stripCommentsJs(seg.text);
        final codeSeg = _blankStrings(fullSeg);
        final segStarts = _lineStartsOf(seg.text);
        for (final r in pack.rules) {
          if (r.lang != 'js') continue;
          _matchRule(
            r,
            r.view == RiskView.full ? fullSeg : codeSeg,
            findings,
            lineOffset: seg.startLine - 1,
            original: seg.text,
            lineStarts: segStarts,
          );
        }
        _runCounters(pack, 'js', codeSeg, findings, seg.text, segStarts,
            seg.startLine - 1);
      }
    } else {
      final full = lang == 'py'
          ? _stripCommentsPy(code)
          : lang == 'php'
              ? _stripCommentsPhp(code)
              : _stripCommentsJs(code);
      final codeView = _blankStrings(full);
      for (final r in pack.rules) {
        if (r.lang != lang) continue;
        _matchRule(r, r.view == RiskView.full ? full : codeView, findings,
            original: code, lineStarts: lineStarts);
      }
      _runCounters(pack, lang, codeView, findings, code, lineStarts, 0);
    }

    _runHeuristics(pack, lang, findings, code, lineStarts);

    final score = _scoreOf(findings.values);
    final verdict = score >= blockScore
        ? RiskVerdict.block
        : score >= warnScore
            ? RiskVerdict.warn
            : RiskVerdict.pass;
    return RiskResult(
      findings: findings.values.toList()..sort((a, b) {
        final byLine = a.line.compareTo(b.line);
        return byLine != 0 ? byLine : a.ruleId.compareTo(b.ruleId);
      }),
      score: score,
      verdict: verdict,
      urls: _collectUrls(code),
      totalLines: lineStarts.length,
    );
  }

  // ============ 规则匹配 ============

  /// [lineOffset]：script 段命中的行号偏移（段起始行 - 1）。
  /// [original]/[lineStarts]：行号与 snippet 的计算基准（视图文本与原文
  /// 等长，偏移通用）
  static void _matchRule(
    RiskRule r,
    String text,
    Map<String, RiskFinding> findings, {
    int lineOffset = 0,
    required String original,
    required List<int> lineStarts,
  }) {
    for (final m in r.pattern.allMatches(text)) {
      final line = _lineOf(lineStarts, m.start) + lineOffset;
      final key = '${r.id}@$line';
      findings.putIfAbsent(
          key,
          () => RiskFinding(
                ruleId: r.id,
                category: r.category,
                severity: r.severity,
                line: line,
                snippet: _snippetOf(original, m.start, lineStarts),
                desc: r.desc,
              ));
    }
  }

  static void _runCounters(
    RiskRulePack pack,
    String lang,
    String text,
    Map<String, RiskFinding> findings,
    String original,
    List<int> lineStarts,
    int lineOffset,
  ) {
    for (final c in pack.counters) {
      if (c.lang != lang) continue;
      var count = 0;
      int? firstStart;
      for (final m in c.pattern.allMatches(text)) {
        firstStart ??= m.start;
        count++;
      }
      final start = firstStart;
      if (count >= c.threshold && start != null) {
        final line = _lineOf(lineStarts, start) + lineOffset;
        findings.putIfAbsent(
            '${c.id}@$line',
            () => RiskFinding(
                  ruleId: c.id,
                  category: 'obfuscation',
                  severity: c.severity,
                  line: line,
                  snippet: _snippetOf(original, start, lineStarts),
                  desc: '${c.desc}（共 $count 处，阈值 ${c.threshold}）',
                ));
      }
    }
  }

  static void _runHeuristics(
    RiskRulePack pack,
    String lang,
    Map<String, RiskFinding> findings,
    String original,
    List<int> lineStarts,
  ) {
    for (final h in pack.heuristics) {
      if (h.lang != lang && !(lang == 'html' && h.lang == 'js')) continue;
      // 各 part 组的命中行集合
      final groups = <List<int>>[];
      for (final g in h.parts) {
        final lines = <int>{
          for (final f in findings.values)
            if (g.contains(f.ruleId)) f.line,
        }.toList();
        if (lines.isEmpty) break;
        groups.add(lines);
      }
      if (groups.length != h.parts.length) continue;
      // 跨组邻近配对
      int? hitLine;
      outer:
      for (final a in groups.first) {
        for (var i = 1; i < groups.length; i++) {
          var paired = false;
          for (final b in groups[i]) {
            if ((a - b).abs() <= h.window) {
              paired = true;
              break;
            }
          }
          if (!paired) continue outer;
        }
        hitLine = a;
        break;
      }
      if (hitLine == null) continue;
      findings.putIfAbsent(
          '${h.id}@$hitLine',
          () => RiskFinding(
                ruleId: h.id,
                category: 'heuristic',
                severity: h.severity,
                line: hitLine!,
                snippet: _snippetOfLine(original, hitLine),
                desc: h.desc,
              ));
    }
  }

  // ============ v2 评分 ============

  static int _scoreOf(Iterable<RiskFinding> findings) {
    final counted = <String>{};
    var score = 0;
    for (final f in findings) {
      final hard = f.severity == RiskSeverity.high ||
          f.ruleId.startsWith('HEUR') ||
          f.ruleId.contains('-CNT-');
      if (hard) {
        score += f.severity.weight;
      } else if (counted.add(f.ruleId)) {
        score += f.severity.weight;
      }
    }
    return score > 100 ? 100 : score;
  }

  // ============ 清洗器（保偏移等长，换行原样保留） ============

  /// Python：# 注释 → 空格（' " ''' """ 字符串保留内容）
  static String _stripCommentsPy(String s) {
    final a = s.codeUnits.toList();
    int i = 0, st = 0;
    while (i < a.length) {
      final c = a[i];
      if (st == 0) {
        if (c == 0x27 || c == 0x22) {
          final q = c;
          if (i + 2 < a.length && a[i + 1] == q && a[i + 2] == q) {
            st = q == 0x27 ? 3 : 4;
            i += 3;
          } else {
            st = q == 0x27 ? 1 : 2;
            i++;
          }
        } else if (c == 0x23) {
          while (i < a.length && a[i] != 0x0A) {
            a[i] = 0x20;
            i++;
          }
        } else {
          i++;
        }
      } else if (st == 1 || st == 2) {
        final q = st == 1 ? 0x27 : 0x22;
        if (c == 0x5C) {
          i += 2;
        } else if (c == 0x0A) {
          st = 0;
          i++;
        } else if (c == q) {
          st = 0;
          i++;
        } else {
          i++;
        }
      } else {
        final q = st == 3 ? 0x27 : 0x22;
        if (c == q &&
            i + 2 < a.length &&
            a[i + 1] == q &&
            a[i + 2] == q) {
          st = 0;
          i += 3;
        } else {
          i++;
        }
      }
    }
    return String.fromCharCodes(a);
  }

  /// JS：// 与 /* */ 注释 → 空格；' " ` 字符串保留。正则字面量内的
  /// `//` 序列会被当行注释清洗（内容成空格）——只影响清洗完整性（正则
  /// 内容本就不应按代码扫），不产生误报，接受
  static String _stripCommentsJs(String s) {
    final a = s.codeUnits.toList();
    int i = 0, st = 0; // 0 code 1 ' 2 " 3 ` 4 /* */
    while (i < a.length) {
      final c = a[i];
      if (st == 0) {
        if (c == 0x2F && i + 1 < a.length && a[i + 1] == 0x2F) {
          // 行注释（正则字面量不可能以 // 开头——空正则不合法）
          while (i < a.length && a[i] != 0x0A) {
            a[i] = 0x20;
            i++;
          }
        } else if (c == 0x2F && i + 1 < a.length && a[i + 1] == 0x2A) {
          a[i] = 0x20;
          a[i + 1] = 0x20;
          i += 2;
          st = 4;
        } else {
          if (c == 0x27) {
            st = 1;
          } else if (c == 0x22) {
            st = 2;
          } else if (c == 0x60) {
            st = 3;
          }
          i++;
        }
      } else if (st == 1 || st == 2) {
        final q = st == 1 ? 0x27 : 0x22;
        if (c == 0x5C) {
          i += 2;
        } else if (c == 0x0A) {
          st = 0;
          i++;
        } else if (c == q) {
          st = 0;
          i++;
        } else {
          i++;
        }
      } else if (st == 3) {
        if (c == 0x5C) {
          i += 2;
        } else if (c == 0x60) {
          st = 0;
          i++;
        } else {
          i++;
        }
      } else {
        if (c == 0x2A && i + 1 < a.length && a[i + 1] == 0x2F) {
          a[i] = 0x20;
          a[i + 1] = 0x20;
          st = 0;
          i += 2;
        } else {
          if (c != 0x0A) a[i] = 0x20;
          i++;
        }
      }
    }
    return String.fromCharCodes(a);
  }

  /// PHP：// 与 # 注释、/* */、' " 字符串、heredoc/nowdoc 内容保留
  static String _stripCommentsPhp(String s) {
    final a = s.codeUnits.toList();
    int i = 0, st = 0; // 0 code 1 ' 2 " 4 /* */ 5 heredoc
    String? heredocTag;
    while (i < a.length) {
      final c = a[i];
      if (st == 0) {
        if (c == 0x2F && i + 1 < a.length && a[i + 1] == 0x2F) {
          while (i < a.length && a[i] != 0x0A) {
            a[i] = 0x20;
            i++;
          }
        } else if (c == 0x23) {
          while (i < a.length && a[i] != 0x0A) {
            a[i] = 0x20;
            i++;
          }
        } else if (c == 0x2F && i + 1 < a.length && a[i + 1] == 0x2A) {
          a[i] = 0x20;
          a[i + 1] = 0x20;
          i += 2;
          st = 4;
        } else if (c == 0x27) {
          st = 1;
          i++;
        } else if (c == 0x22) {
          st = 2;
          i++;
        } else if (c == 0x3C && s.startsWith('<<<', i)) {
          // heredoc/nowdoc 头：<<<IDENT 或 <<<'IDENT'
          final rest = s.substring(i + 3, i + 40 < s.length ? i + 40 : s.length);
          final m = RegExp("^'?([A-Za-z_][A-Za-z0-9_]*)").firstMatch(rest);
          if (m != null) {
            heredocTag = m.group(1)!;
            final headerLen = 3 + m.end;
            i += headerLen;
            // 跳过行尾换行
            while (i < a.length && a[i] != 0x0A) {
              i++;
            }
            st = 5;
            continue;
          }
          i++;
        } else {
          i++;
        }
      } else if (st == 1 || st == 2) {
        final q = st == 1 ? 0x27 : 0x22;
        if (c == 0x5C) {
          i += 2;
        } else if (c == 0x0A) {
          st = 0;
          i++;
        } else if (c == q) {
          st = 0;
          i++;
        } else {
          i++;
        }
      } else if (st == 4) {
        if (c == 0x2A && i + 1 < a.length && a[i + 1] == 0x2F) {
          a[i] = 0x20;
          a[i + 1] = 0x20;
          st = 0;
          i += 2;
        } else {
          if (c != 0x0A) a[i] = 0x20;
          i++;
        }
      } else if (st == 5) {
        // heredoc 体：直到行首 tag;
        if (heredocTag != null && s.startsWith(heredocTag, i)) {
          st = 0;
          i += heredocTag.length;
        } else {
          while (i < a.length && a[i] != 0x0A) {
            i++;
          }
          if (i < a.length) i++;
        }
      }
    }
    return String.fromCharCodes(a);
  }

  /// HTML：<!-- --> 注释 → 空格（保偏移等长，换行原样保留）
  static String _stripHtmlComments(String s) {
    return s.replaceAllMapped(RegExp(r'<!--[\s\S]*?-->'), (m) {
      return m[0]!.replaceAll(RegExp(r'[^\n]'), ' ');
    });
  }

  /// 在去注释结果上把字符串内容置空（保留引号骨架与换行）→ CODE 视图。
  /// 覆盖 py（' " ''' """）、js（' " `）、php（' "）三种引号形态
  static String _blankStrings(String s) {
    final a = s.codeUnits.toList();
    int i = 0, st = 0;
    while (i < a.length) {
      final c = a[i];
      if (st == 0) {
        if (c == 0x27) {
          if (i + 2 < a.length && a[i + 1] == 0x27 && a[i + 2] == 0x27) {
            st = 3;
            i += 3;
          } else {
            st = 1;
            i++;
          }
        } else if (c == 0x22) {
          if (i + 2 < a.length && a[i + 1] == 0x22 && a[i + 2] == 0x22) {
            st = 4;
            i += 3;
          } else {
            st = 2;
            i++;
          }
        } else if (c == 0x60) {
          st = 5; // js 模板串
          i++;
        } else {
          i++;
        }
      } else if (st == 1 || st == 2) {
        final q = st == 1 ? 0x27 : 0x22;
        if (c == q) {
          st = 0;
          i++;
        } else if (c == 0x5C) {
          a[i] = 0x20;
          if (i + 1 < a.length && a[i + 1] != 0x0A) a[i + 1] = 0x20;
          i += 2;
        } else {
          if (c != 0x0A) a[i] = 0x20;
          i++;
        }
      } else if (st == 3 || st == 4) {
        final q = st == 3 ? 0x27 : 0x22;
        if (c == q && i + 2 < a.length && a[i + 1] == q && a[i + 2] == q) {
          st = 0;
          i += 3;
        } else {
          if (c != 0x0A) a[i] = 0x20;
          i++;
        }
      } else {
        // 模板串（js）：${...} 插值段内容保留复杂度不划算，整体置空
        if (c == 0x5C) {
          a[i] = 0x20;
          if (i + 1 < a.length && a[i + 1] != 0x0A) a[i + 1] = 0x20;
          i += 2;
        } else if (c == 0x60) {
          st = 0;
          i++;
        } else {
          if (c != 0x0A) a[i] = 0x20;
          i++;
        }
      }
    }
    return String.fromCharCodes(a);
  }

  // ============ html script 段提取 ============

  static final _scriptRe = RegExp(r'<script\b[^>]*>([\s\S]*?)</script>',
      caseSensitive: false);

  static List<({String text, int startLine})> _extractScriptSegments(
      String code) {
    final out = <({String text, int startLine})>[];
    for (final m in _scriptRe.allMatches(code)) {
      final body = m.group(1);
      if (body == null || body.trim().isEmpty) continue;
      final startLine = '\n'.allMatches(code.substring(0, m.start)).length + 2;
      out.add((text: body, startLine: startLine));
    }
    return out;
  }

  // ============ 工具 ============

  static final _urlRe =
      RegExp('\\b(?:https?|ftps?)://[^\\s\'"<>\\)\\]\\\\]+');

  static List<String> _collectUrls(String text) {
    final out = <String>{};
    for (final m in _urlRe.allMatches(text)) {
      final u = m[0]!.replaceAll(RegExp(r'[.,;:!?]+$'), '');
      if (u.length > 6) out.add(u);
      if (out.length >= 64) break;
    }
    return out.toList();
  }

  /// 换行起始偏移表（lineStarts[n] = 第 n+1 行首偏移）
  static List<int> _lineStartsOf(String s) {
    final out = <int>[0];
    for (var i = 0; i < s.length; i++) {
      if (s.codeUnitAt(i) == 0x0A) out.add(i + 1);
    }
    return out;
  }

  static int _lineOf(List<int> lineStarts, int offset) {
    var lo = 0, hi = lineStarts.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (lineStarts[mid] <= offset) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo + 1;
  }

  /// 命中行整行片段（≤200 字符）
  static String _snippetOf(String original, int offset, List<int> lineStarts) {
    final line = _lineOf(lineStarts, offset);
    return _snippetOfLine(original, line);
  }

  static String _snippetOfLine(String code, int line) {
    if (line <= 0) return '';
    final starts = _lineStartsOf(code);
    if (line > starts.length) return '';
    final from = starts[line - 1];
    var to = code.indexOf('\n', from);
    if (to < 0) to = code.length;
    var s = code.substring(from, to).trim();
    if (s.length > 200) s = '${s.substring(0, 200)}…';
    return s;
  }
}

enum RiskVerdict { pass, warn, block }

class RiskFinding {
  const RiskFinding({
    required this.ruleId,
    required this.category,
    required this.severity,
    required this.line,
    required this.snippet,
    required this.desc,
  });

  final String ruleId;
  final String category;
  final RiskSeverity severity;
  final int line;
  final String snippet;
  final String desc;

  Map<String, dynamic> toJson() => {
        'rule': ruleId,
        'category': category,
        'severity': severity.name,
        'line': line,
        'desc': desc,
        'snippet': snippet,
      };

  static RiskFinding fromJson(Map json) => RiskFinding(
        ruleId: json['rule']?.toString() ?? '',
        category: json['category']?.toString() ?? 'other',
        severity: RiskSeverity.of(json['severity']?.toString()),
        line: (json['line'] as num?)?.toInt() ?? 0,
        snippet: json['snippet']?.toString() ?? '',
        desc: json['desc']?.toString() ?? '',
      );

  @override
  String toString() => '[${severity.name}] $ruleId L$line $desc → $snippet';
}

class RiskResult {
  const RiskResult({
    required this.findings,
    required this.score,
    required this.verdict,
    required this.urls,
    required this.totalLines,
  });

  final List<RiskFinding> findings;
  final int score;
  final RiskVerdict verdict;
  final List<String> urls;
  final int totalLines;

  Map<String, dynamic> toJson() => {
        'score': score,
        'verdict': verdict.name,
        'totalLines': totalLines,
        'findings': [for (final f in findings) f.toJson()],
        'urls': urls,
      };

  static RiskResult fromJson(Map json) => RiskResult(
        findings: [
          for (final f in (json['findings'] as List? ?? const []))
            if (f is Map) RiskFinding.fromJson(f),
        ],
        score: (json['score'] as num?)?.toInt() ?? 0,
        verdict: switch (json['verdict']?.toString()) {
          'block' => RiskVerdict.block,
          'warn' => RiskVerdict.warn,
          _ => RiskVerdict.pass,
        },
        urls: [
          for (final u in (json['urls'] as List? ?? const []))
            u.toString(),
        ],
        totalLines: (json['totalLines'] as num?)?.toInt() ?? 0,
      );

  String get summary => jsonEncode(toJson());
}
