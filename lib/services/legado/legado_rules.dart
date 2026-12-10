/// legado 规则求值层（多源合映 legado 批）：自凡人 legado_content.dart
/// 的求值段与 xbpq_content.dart 的两个文本助手原样移植，覆盖面照
/// 凡人引擎现状，不扩写新语法（逐项清单见 REPORT_LEGADO.md）。
///
/// 与凡人的差异只有两处接缝：
/// - JSON 一律走 DS 的 JsonUtils（本仓纪律，禁止新代码直连
///   jsonDecode/jsonEncode）；
/// - JS 求值改接 DS 的 QjsRunnerPool.evalScript（凡人走其自有
///   JsBridge MethodChannel）。脚本组装口径：凡人前导变量
///   （result/baseUrl/key/page + java/cookie 桩 + jsLib）原样保留，
///   规则本体经嵌套 eval 执行取完成值，完成值为空时回退 result
///   变量——表达式型与赋值型两种 legado 写法都覆盖。
import 'package:html/dom.dart' as dom;

import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/services/qjs_plugin/qjs_runner_pool.dart';

// ---------------------------------------------------------------------------
// 文本助手（凡人 xbpqResolve / xbpqStripTags 原样）
// ---------------------------------------------------------------------------

String legadoStripTags(String value) {
  var text = value.replaceAll(RegExp(r'<[^>]*>'), '');
  text = text
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&nbsp;', ' ')
      .trim();
  return text;
}

String legadoResolveUrl(String base, String ref) {
  if (ref.isEmpty) return '';
  if (ref.startsWith('//')) return 'https:$ref';
  try {
    return Uri.parse(base).resolve(ref).toString();
  } catch (_) {
    return ref;
  }
}

// ---------------------------------------------------------------------------
// JS 规则（@js: 前缀 / <js>...</js> 包裹）
// ---------------------------------------------------------------------------

/// JS 求值器接缝（单测注入假实现；null 走 DS qjs 引擎池）。
typedef LegadoJsEvaluator = Future<Object?> Function(String script);

LegadoJsEvaluator? legadoJsEvaluatorForTest;

Future<Object?> _evalViaQjs(String script) async {
  final res = await QjsRunnerPool.instance.evalScript(script);
  return res?['result'];
}

String _jsString(dynamic value) {
  if (value == null) return '';
  if (value is String) return value;
  if (value is num || value is bool) return '$value';
  return JsonUtils.encode(value);
}

String legadoStripJsPrefix(String rule) {
  var code = rule.trim();
  if (code.startsWith('@js:')) return code.substring(4);
  if (code.startsWith('<js>')) {
    code = code.substring(4);
    if (code.endsWith('</js>')) {
      code = code.substring(0, code.length - 5);
    }
  }
  return code;
}

bool legadoIsJsRule(String rule) {
  final trimmed = rule.trim();
  return trimmed.startsWith('@js:') || trimmed.startsWith('<js>');
}

Future<String> legadoEvalJs(
  String rule, {
  required String result,
  required String baseUrl,
  String key = '',
  int page = 1,
  String jsLib = '',
}) async {
  final code = legadoStripJsPrefix(rule);
  final script = StringBuffer()
    ..writeln('var result = ${JsonUtils.encode(result)};')
    ..writeln('var baseUrl = ${JsonUtils.encode(baseUrl)};')
    ..writeln('var key = ${JsonUtils.encode(key)};')
    ..writeln('var page = $page;')
    ..writeln(
      'var java = {ajax: function(u){ try { return fetch(u); } catch(e) { return ""; } }};',
    )
    ..writeln(
      'var cookie = {setCookie:function(){}, getCookie:function(){return "";}, deleteCookie:function(){}};',
    );
  if (jsLib.trim().isNotEmpty) script.writeln(jsLib);
  // 嵌套 eval 取完成值：表达式型规则用完成值，赋值型规则完成值即
  // 新 result；两者都空才回退 result 变量本身。
  script
    ..writeln('var __legadoComp = eval(${JsonUtils.encode(code)});')
    ..writeln(
      '(__legadoComp !== undefined && __legadoComp !== null && __legadoComp !== "") '
      '? __legadoComp : result;',
    );
  final evaluate = legadoJsEvaluatorForTest ?? _evalViaQjs;
  final value = await evaluate(script.toString());
  return _jsString(value);
}

// ---------------------------------------------------------------------------
// 备选与正则替换（|| 备选、##正则##替换）
// ---------------------------------------------------------------------------

List<String> legadoSplitAlternatives(String rule) {
  if (legadoIsJsRule(rule)) return [rule];
  return rule.split('||');
}

List<String> _splitRegexParts(String rule) {
  return rule.split('##');
}

/// 正则段在规则求值层的公开入口（客户端 JSON 分支同口径调用）。
List<String> legadoSplitRegexParts(String rule) => _splitRegexParts(rule);

String legadoApplyRegexParts(String value, List<String> parts) {
  var result = value;
  for (var i = 1; i + 1 < parts.length; i += 2) {
    try {
      final pattern = RegExp(parts[i]);
      final template = parts[i + 1];
      // Legado ## 段的真语义是「正则替换」：全文每处命中都按
      // 模板（$1…$n 逐命中回填）替换，不是取首个命中整串顶替
      // ——原实现照凡人原版的首命中顶替写法，`##第\d+版##`
      // 这类「删词缀」规则会把整串正文丢掉（Run 3 CI 实败点，
      // 2026-12-02 接手批按 Legado 文档语义改，与凡人原版的
      // 差异登记在接手报告）。
      result = result.replaceAllMapped(pattern, (match) {
        var replaced = template;
        for (var g = 1; g <= match.groupCount; g++) {
          replaced = replaced.replaceAll('\$$g', match.group(g) ?? '');
        }
        return replaced;
      });
    } catch (_) {}
  }
  return result.trim();
}

// ---------------------------------------------------------------------------
// CSS 链（&& / @ 分段、querySelectorAll、:eq(n)、提取词）
// ---------------------------------------------------------------------------

bool _isExtractionToken(String token) {
  const keywords = {
    'text',
    'html',
    'outerHtml',
    'href',
    'src',
    'content',
    'title',
    'alt',
    'value',
  };
  return keywords.contains(token) || token.startsWith('data-');
}

dom.Element? _asElement(dom.Node node) => node is dom.Element ? node : null;

List<dom.Element> _selectAll(dom.Node root, String selector) {
  var base = selector.trim();
  var eqIndex = -1;
  final eqMatch = RegExp(r'^(.*):eq\((\d+)\)$').firstMatch(base);
  if (eqMatch != null) {
    base = eqMatch.group(1)!;
    eqIndex = int.tryParse(eqMatch.group(2)!) ?? -1;
  }
  // Legado 简写选择器翻译：class.x → .x、id.x → #x、tag.x → x。
  // 真实书源与本批契约测试都用简写，原样喂 querySelectorAll
  // 必然零命中（Run 3 CI 实败点，2026-12-02 接手批补；与凡人
  // 原版「不翻译」的差异登记在接手报告）。
  if (base.startsWith('class.')) {
    base = '.${base.substring(6)}';
  } else if (base.startsWith('id.')) {
    base = '#${base.substring(3)}';
  } else if (base.startsWith('tag.')) {
    base = base.substring(4);
  }
  List<dom.Element> found;
  if (root is dom.Document) {
    found = root.querySelectorAll(base);
  } else if (root is dom.Element) {
    found = root.querySelectorAll(base);
  } else {
    found = const [];
  }
  if (eqIndex >= 0) {
    if (eqIndex < found.length) return [found[eqIndex]];
    return const [];
  }
  return found;
}

String _extractFromNodes(List<dom.Element> nodes, String token) {
  if (nodes.isEmpty) return '';
  if (token == 'text') {
    return nodes.map((e) => e.text.trim()).where((t) => t.isNotEmpty).join('\n');
  }
  if (token == 'html') {
    return nodes.map((e) => e.innerHtml.trim()).join('\n');
  }
  if (token == 'outerHtml') {
    return nodes.map((e) => e.outerHtml.trim()).join('\n');
  }
  return nodes
      .map((e) => (e.attributes[token] ?? '').trim())
      .where((t) => t.isNotEmpty)
      .join('\n');
}

List<String> _chainTokens(String chain) {
  final tokens = <String>[];
  for (final segment in chain.split('&&')) {
    for (final part in segment.split('@')) {
      final token = part.trim();
      if (token.isNotEmpty) tokens.add(token);
    }
  }
  return tokens;
}

List<dom.Element> legadoSelectElements(dom.Node root, String chain) {
  var current = <dom.Node>[root];
  final tokens = _chainTokens(chain);
  for (var i = 0; i < tokens.length; i++) {
    final token = tokens[i];
    if (i == tokens.length - 1 && _isExtractionToken(token)) break;
    final next = <dom.Node>[];
    for (final node in current) {
      next.addAll(_selectAll(node, token));
    }
    current = next;
    if (current.isEmpty) break;
  }
  return [
    for (final node in current)
      if (_asElement(node) != null) node as dom.Element
  ];
}

/// CSS 备选切分（括号深度感知，避免 :eq(...) 内的 || 误切）。
List<String> _splitCssAlternatives(String rule) {
  final alternatives = <String>[];
  var depth = 0;
  var start = 0;
  for (var i = 0; i + 1 < rule.length; i++) {
    final ch = rule[i];
    if (ch == '(') depth++;
    if (ch == ')' && depth > 0) depth--;
    if (depth == 0 && ch == '|' && rule[i + 1] == '|') {
      alternatives.add(rule.substring(start, i));
      start = i + 2;
      i++;
    }
  }
  alternatives.add(rule.substring(start));
  return alternatives;
}

String _legadoEvalCssTextOne(dom.Node root, String rule) {
  final parts = _splitRegexParts(rule);
  final chain = parts.first;
  final tokens = _chainTokens(chain);
  final last = tokens.isEmpty ? '' : tokens.last;
  final nodes = legadoSelectElements(root, chain);
  String value;
  if (tokens.isNotEmpty && _isExtractionToken(last)) {
    value = _extractFromNodes(nodes, last);
  } else {
    value = _extractFromNodes(nodes, 'text');
  }
  return legadoApplyRegexParts(value, parts);
}

String legadoEvalCssText(dom.Node root, String rule) {
  for (final alternative in _splitCssAlternatives(rule)) {
    final value = _legadoEvalCssTextOne(root, alternative);
    if (value.isNotEmpty) return value;
  }
  return '';
}

List<dom.Element> legadoEvalCssList(dom.Node root, String rule) {
  for (final alternative in _splitCssAlternatives(rule)) {
    final parts = _splitRegexParts(alternative);
    final nodes = legadoSelectElements(root, parts.first);
    if (nodes.isNotEmpty) return nodes;
  }
  return const [];
}

// ---------------------------------------------------------------------------
// JSONPath（简化子集：$. 开头、点分段、key[下标]、key[*]）
// ---------------------------------------------------------------------------

dynamic _jsonPathWalk(dynamic data, List<String> segments) {
  var current = <dynamic>[data];
  for (final segment in segments) {
    final next = <dynamic>[];
    final bracket = RegExp(r'^([^\[]*)\[(\d+|\*)\]$').firstMatch(segment);
    String key = segment;
    String? indexPart;
    if (bracket != null) {
      key = bracket.group(1)!;
      indexPart = bracket.group(2);
    }
    for (final item in current) {
      dynamic value = item;
      if (key.isNotEmpty) {
        if (value is Map && value.containsKey(key)) {
          value = value[key];
        } else {
          continue;
        }
      }
      if (indexPart != null) {
        if (value is List) {
          if (indexPart == '*') {
            next.addAll(value);
          } else {
            final index = int.tryParse(indexPart) ?? -1;
            if (index >= 0 && index < value.length) next.add(value[index]);
          }
        }
      } else {
        next.add(value);
      }
    }
    current = next;
    if (current.isEmpty) break;
  }
  return current;
}

/// 文档级 JSONPath 求值：单值回单值、多值回列表、无命中回 null。
dynamic legadoEvalJson(dynamic data, String rule) {
  final parts = _splitRegexParts(rule);
  final path = parts.first.trim();
  if (!path.startsWith(r'$.')) return null;
  final segments = path.substring(2).split('.');
  final values = _jsonPathWalk(data, segments) as List<dynamic>;
  if (values.isEmpty) return null;
  if (values.length == 1) return values.first;
  return values;
}

String legadoJsonValueToString(dynamic value) {
  if (value == null) return '';
  if (value is String) return value;
  if (value is num || value is bool) return '$value';
  if (value is List) {
    return value
        .map(legadoJsonValueToString)
        .where((t) => t.isNotEmpty)
        .join('\n');
  }
  return JsonUtils.encode(value);
}

/// 列表条目内的子路径求值（相对路径，可省略 $. 前缀）。
dynamic legadoJsonSubValue(dynamic item, String rule) {
  var path = rule.trim();
  if (path.startsWith(r'$.')) path = path.substring(2);
  if (path.isEmpty) return item;
  dynamic current = item;
  for (final segment in path.split('.')) {
    if (current is Map && current.containsKey(segment)) {
      current = current[segment];
    } else if (current is List) {
      final index = int.tryParse(segment) ?? -1;
      if (index >= 0 && index < current.length) {
        current = current[index];
      } else {
        return null;
      }
    } else {
      return null;
    }
  }
  return current;
}
