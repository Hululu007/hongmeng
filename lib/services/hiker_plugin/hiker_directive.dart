/// 海阔「`::` 区块指令」剥离（移植：番茄 12.54，d9fbe3f）。
///
/// 用户报的现象：详情页的简介（有时连标题）整段显示成代码，形如
///
/// ```
/// ::简介 {var show=storage0.getItem(m,"0");var title=findItem(m).title;…}
/// ```
///
/// 这不是站点把代码当简介返回，而是规则作者用了海阔的区块指令：`::区块名`
/// 后面跟一段 `{JS}`，官方在规则上下文里执行那段脚本、把结果渲染成内容，
/// 所以官方 App 上看到的是正常简介。原生详情页没有规则上下文
/// （`m` / `storage0` / `findItem` 都不在），执行不了，原样显示就成了代码墙。
///
/// 处理原则：
///
/// 1. **剥壳**：`::区块名` 与它的 `{…}` 一起拿掉，绝不把脚本铺给用户；
/// 2. **能救就救**：块内如果有一个像内容的字符串字面量（含中文或 HTML 标签，
///    且不太短），取它——规则作者大量写法是「算一堆变量，最后拼一个字符串」，
///    最后一个内容串往往就是正文；
/// 3. **保守**：拿不准就当没有。少一段简介，比给用户一段代码好；
/// 4. 正常文本（没有 `::` 指令）一个字都不动。
String stripHikerDirectiveBlocks(String raw) {
  if (raw.isEmpty || !raw.contains('::')) return raw;

  final out = StringBuffer();
  var i = 0;
  while (i < raw.length) {
    final idx = raw.indexOf('::', i);
    if (idx < 0) {
      out.write(raw.substring(i));
      break;
    }
    out.write(raw.substring(i, idx));

    final head = _matchHead(raw, idx);
    if (head == null) {
      // 不是指令（普通文本里的双冒号，比如时间 12::30）：原样保留两个字符。
      out.write('::');
      i = idx + 2;
      continue;
    }

    if (head.braceStart < 0) {
      // `::简介 纯文本` 这种没有花括号的：去掉标签，保留后面的文本。
      i = idx + head.labelLength;
      continue;
    }

    final end = _matchBrace(raw, head.braceStart);
    if (end < 0) {
      // 花括号没闭合：后面的东西都不可信，整段丢掉。
      break;
    }
    final body = raw.substring(head.braceStart + 1, end);
    final kept = _contentLiteral(body);
    if (kept != null && kept.isNotEmpty) {
      out.write('\n$kept\n');
    }
    i = end + 1;
  }
  return out.toString();
}

/// 整段是不是「规则脚本残留」（含中文也算）。
///
/// 旧的「无中文才算代码」判据会漏掉带 `"展开"`、`"收起"`、`"简介"` 这类
/// 中文常量的规则脚本——用户看到的代码墙正是这么漏出去的。这里用
/// 「JS 强特征命中 ≥2 处」判定，和有没有中文无关。
bool looksLikeHikerScript(String text) {
  final trimmed = text.trim();
  if (trimmed.length < 30) return false;
  final markers = <RegExp>[
    RegExp(r';\s*var\s+\w+\s*[=;]'),
    RegExp(r';\s*let\s+\w+\s*[=;]'),
    RegExp(r';\s*const\s+\w+\s*[=;]'),
    RegExp(r'\bfunction\s*\w*\s*\('),
    RegExp(r'\bstorage0\.\w+'),
    RegExp(r'\bfindItem\s*\('),
    RegExp(r'\bgetItem\s*\(\s*m\b'),
    RegExp(r'=>\s*[{(]'),
    RegExp(r"\breturn\s+[\w$']"),
    RegExp(r'\}\s*else\s*\{'),
  ];
  var hits = 0;
  for (final marker in markers) {
    if (marker.hasMatch(trimmed)) {
      hits++;
      if (hits >= 2) return true;
    }
  }
  // `var a=1;b=2;` 这种短脚本不一定命中上面两条，再看分号密度。
  final semicolons = ';'.allMatches(trimmed).length;
  final assign = RegExp(r"=\s*[\w$']").allMatches(trimmed).length;
  return trimmed.length > 60 && semicolons >= 3 && assign >= 3;
}

class _Head {
  const _Head({required this.braceStart, required this.labelLength});

  /// `{` 的下标；没有花括号时为 -1。
  final int braceStart;

  /// 从 `::` 起算，标签（含 `::` 与标签名、不含空白）的长度。
  final int labelLength;
}

/// 识别 `::标签` / `::标签 {` 的头部。标签只允许中英文、数字、下划线、连字符。
_Head? _matchHead(String text, int idx) {
  var i = idx + 2;
  // 允许 `:: 简介`（冒号后有空格）。
  while (i < text.length && (text[i] == ' ' || text[i] == '\t')) {
    i++;
  }
  final labelStart = i;
  while (i < text.length && _isLabelChar(text.codeUnitAt(i))) {
    i++;
  }
  final labelLength = i - labelStart;
  if (labelLength < 1 || labelLength > 16) return null;
  // 纯数字标签不算指令：`12::30`、`章节::12` 这种是普通文本。
  final label = text.substring(labelStart, i);
  if (!RegExp(r'[A-Za-z\u4e00-\u9fff]').hasMatch(label)) return null;
  final labelEnd = i;
  // 跳空白后看有没有 `{`。
  var j = i;
  while (j < text.length &&
      (text[j] == ' ' ||
          text[j] == '\t' ||
          text[j] == '\n' ||
          text[j] == '\r')) {
    j++;
  }
  if (j < text.length && text[j] == '{') {
    return _Head(braceStart: j, labelLength: labelEnd - idx);
  }
  return _Head(braceStart: -1, labelLength: labelEnd - idx);
}

bool _isLabelChar(int c) =>
    (c >= 0x4e00 && c <= 0x9fff) || // 中文
    (c >= 0x30 && c <= 0x39) || // 0-9
    (c >= 0x41 && c <= 0x5a) || // A-Z
    (c >= 0x61 && c <= 0x7a) || // a-z
    c == 0x5f || // _
    c == 0x2d || // -
    c == 0x24; // $

/// 从 `{` 开始找配对的 `}`，跳过字符串、模板串、注释、正则字面量。
/// 返回 `}` 的下标；没闭合返回 -1。
int _matchBrace(String text, int openIndex) {
  var depth = 0;
  var i = openIndex;
  while (i < text.length) {
    final ch = text[i];
    if (ch == '"' || ch == "'" || ch == '`') {
      i = _skipString(text, i);
      continue;
    }
    if (ch == '/' && i + 1 < text.length) {
      final next = text[i + 1];
      if (next == '/') {
        final nl = text.indexOf('\n', i);
        i = nl < 0 ? text.length : nl + 1;
        continue;
      }
      if (next == '*') {
        final close = text.indexOf('*/', i + 2);
        i = close < 0 ? text.length : close + 2;
        continue;
      }
      // 正则字面量：上一处非空白是 `=`、`(`、`,`、`:`、`!`、`&`、`|`、`?`、`{`、`;`、`[` 时当作正则。
      final prev = _prevNonSpace(text, i - 1);
      if (prev != null && '=(,:!&|?{;[+'.contains(prev)) {
        i = _skipRegex(text, i);
        continue;
      }
    }
    if (ch == '{') {
      depth++;
      i++;
      continue;
    }
    if (ch == '}') {
      depth--;
      if (depth == 0) return i;
      i++;
      continue;
    }
    i++;
  }
  return -1;
}

String? _prevNonSpace(String text, int from) {
  for (var i = from; i >= 0; i--) {
    final ch = text[i];
    if (ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r') continue;
    return ch;
  }
  return null;
}

/// 跳过字符串字面量（含模板串里的 `${…}` 嵌套），返回结束引号之后的下标。
int _skipString(String text, int start) {
  final quote = text[start];
  var i = start + 1;
  while (i < text.length) {
    final ch = text[i];
    if (ch == '\\') {
      i += 2;
      continue;
    }
    if (ch == quote) return i + 1;
    if (quote == '`' && ch == r'$' && i + 1 < text.length && text[i + 1] == '{') {
      final end = _matchBrace(text, i + 1);
      i = end < 0 ? text.length : end + 1;
      continue;
    }
    i++;
  }
  return text.length;
}

int _skipRegex(String text, int start) {
  var i = start + 1;
  var inClass = false;
  while (i < text.length) {
    final ch = text[i];
    if (ch == '\\') {
      i += 2;
      continue;
    }
    if (ch == '[') inClass = true;
    if (ch == ']') inClass = false;
    if (ch == '/' && !inClass) return i + 1;
    if (ch == '\n') return i; // 不是正则，退回去按普通字符处理
    i++;
  }
  return text.length;
}

/// 从脚本块里捞「像内容」的字符串字面量：取最长的一个。
/// 判据：长度 ≥ 6，且含中文或 HTML 标签。没有就返回 null。
String? _contentLiteral(String body) {
  final literals = <String>[];
  var i = 0;
  while (i < body.length) {
    final ch = body[i];
    if (ch == '"' || ch == "'" || ch == '`') {
      final start = i;
      final end = _skipString(body, start);
      if (end <= start + 2) {
        i = end;
        continue;
      }
      final quoted = body.substring(start, end);
      // 去掉引号，处理转义。
      var inner = quoted.substring(1, quoted.length - 1);
      inner = inner
          .replaceAll(r'\n', '\n')
          .replaceAll(r'\t', '\t')
          .replaceAll(r'\r', '')
          .replaceAllMapped(RegExp(r'\\(.)'), (m) => m.group(1) ?? '');
      if (inner.contains(r'${')) {
        i = end;
        continue; // 模板串里带插值，拼不出来，不当内容
      }
      literals.add(inner);
      i = end;
      continue;
    }
    i++;
  }
  String? best;
  for (final raw in literals) {
    final text = raw.trim();
    if (text.length < 6) continue;
    final hasChinese = RegExp(r'[\u4e00-\u9fff]').hasMatch(text);
    final hasTag = RegExp(r'<(div|span|p|br|img|a|b|strong|em)\b',
            caseSensitive: false)
        .hasMatch(text);
    if (!hasChinese && !hasTag) continue;
    if (looksLikeHikerScript(text)) continue; // 内容串里套脚本，不要
    if (best == null || text.length > best.length) best = text;
  }
  return best;
}
