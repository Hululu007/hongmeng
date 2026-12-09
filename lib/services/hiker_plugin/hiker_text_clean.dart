import 'dart:convert';

import 'package:ds_player/services/legado/legado_gbk.dart' show gbkDecode;

import 'hiker_directive.dart';
import 'hiker_entities.dart';

/// 海阔文本清洗：把规则里常见的「乱码代码」还原成人话（移植：番茄 12.53，2dc9571；
/// 指令剥壳一步由 12.54，d9fbe3f，补入）。
///
/// 用户报的现象：部分海阔站点规则，详情页的**简介显示成乱码代码**。规则
/// 把页面上的简介原样塞进 `title`/`desc` 时，可能带出这几种东西：
///
/// 1. **转义序列**：`\u5267\u60c5`、`\xE5\x89\xA7`、`\r\n`——JSON 里套了一层
///    再套一层，转义没被解，界面就照字面画出反斜杠；
/// 2. **URL 编码**：`%E5%89%A7%E6%83%85`（不少站把简介塞进 query 再拼回来）；
/// 3. **HTML 实体嵌套**：`&amp;nbsp;`、`&amp;#x5267;`（转义了两层，解一遍
///    还剩一遍，于是满屏 `&nbsp;` 与标签）；
/// 4. **base64**：整段简介被编码后当文本返回；
/// 5. **GBK 被当 Latin-1 解**：页是 GBK，某条通道按 latin1 解了一遍，
///    中文变成 `¾çÇé` 这种拉丁字母乱码；
/// 6. **标签没剥**：`<div class="desc">…`、`<script>` 片段直接进简介。
/// 7. **区块指令**：`::简介 {JS}`（规则作者的海阔区块语法，官方在规则
///    上下文里执行、原生页没有该上下文，见 [stripHikerDirectiveBlocks]）。
///
/// 处理顺序就是上面这个顺序，但每一步都**先判形态再动手**——正常中文简介
/// 一个字都不会被改（每个分支都要求命中特征才执行），宁可放过不误伤。

/// 简介正文清洗（多行、保留换行）。
///
/// 清完还不像人话（整段是 JS 片段 / 代码）时返回空串——规则选错字段时
/// 详情页原本会把脚本正文当简介铺出来，那比没有简介更糟。
String cleanHikerRichText(String raw) {
  final text = _clean(raw, keepNewlines: true);
  if (_looksLikeCode(text) || looksLikeHikerScript(text)) return '';
  return text;
}

/// 单行文本清洗（标题 / 备注 / 线路名）。
///
/// `::区块名 {JS}` 指令（海阔区块语法）先剥壳；剥完还像脚本的标题直接给空，
/// 宁可让上层换字段兜底，也不把 `var show=…` 当标题显示。
String cleanHikerText(String raw) {
  final text = _clean(raw, keepNewlines: false);
  return looksLikeHikerScript(text) ? '' : text;
}

String _clean(String raw, {required bool keepNewlines}) {
  var text = raw;
  if (text.isEmpty) return '';
  // 0. 海阔区块指令 `::简介 {JS}`：官方在规则上下文里执行，我们这里剥壳 + 能救就救。
  text = stripHikerDirectiveBlocks(text);
  text = _decodeEscapes(text);
  text = _decodePercent(text);
  text = _decodeBase64IfWhole(text);
  text = _decodeEntitiesDeep(text);
  text = _stripScripts(text);
  text = _stripTags(text, keepNewlines: keepNewlines);
  text = _repairMojibake(text);
  text = _tidy(text, keepNewlines: keepNewlines);
  return text;
}

// ---------------------------------------------------------------------------
// 1. 转义序列
// ---------------------------------------------------------------------------

/// 字面量转义：`\uXXXX`、`\xXX`、`\/`、`\n`、`\t`、`\r`。
///
/// 只在真的出现反斜杠时才跑（`text.contains(r'\')`），正常文本零开销。
String _decodeEscapes(String text) {
  if (!text.contains(r'\')) return text;
  var out = text;
  if (RegExp(r'\\u[0-9a-fA-F]{4}').hasMatch(out)) {
    out = out.replaceAllMapped(RegExp(r'\\u([0-9a-fA-F]{4})'), (m) {
      final code = int.tryParse(m.group(1)!, radix: 16);
      if (code == null) return m.group(0)!;
      try {
        return String.fromCharCode(code);
      } catch (_) {
        return m.group(0)!;
      }
    });
  }
  if (RegExp(r'\\x[0-9a-fA-F]{2}').hasMatch(out)) {
    // `\xE5\x89\xA7` 这种是 UTF-8 字节流，攒成字节再解，不能逐字节转字符。
    final bytes = <int>[];
    final buffer = StringBuffer();
    var i = 0;
    while (i < out.length) {
      final escape =
          RegExp(r'^\\x([0-9a-fA-F]{2})').firstMatch(out.substring(i));
      if (escape != null) {
        bytes.add(int.parse(escape.group(1)!, radix: 16));
        i += escape.group(0)!.length;
        continue;
      }
      if (bytes.isNotEmpty) {
        buffer.write(_decodeBytesAuto(bytes.sublist(0)));
        bytes.clear();
      }
      buffer.write(out[i]);
      i++;
    }
    if (bytes.isNotEmpty) buffer.write(_decodeBytesAuto(bytes));
    out = buffer.toString();
  }
  return out
      .replaceAll(r'\r\n', '\n')
      .replaceAll(r'\n', '\n')
      .replaceAll(r'\t', ' ')
      .replaceAll(r'\/', '/');
}

String _decodeBytesAuto(List<int> bytes) {
  try {
    return utf8.decode(bytes);
  } on FormatException {
    try {
      return gbkDecode(bytes);
    } catch (_) {
      return latin1.decode(bytes, allowInvalid: true);
    }
  }
}

// ---------------------------------------------------------------------------
// 2. URL 编码
// ---------------------------------------------------------------------------

/// 整段或大段被 URL 编码（`%E5%89%A7…`）：解一次再判一次，最多两轮
/// （有些站编了两层）。
String _decodePercent(String text) {
  if (!text.contains('%')) return text;
  var out = text;
  for (var pass = 0; pass < 2; pass++) {
    final matches = RegExp(r'(?:%[0-9a-fA-F]{2})+').allMatches(out).toList();
    if (matches.isEmpty) break;
    final encodedChars = matches.fold<int>(
      0,
      (sum, match) => sum + match.group(0)!.length,
    );
    // 编码片段要占得上一半，才认为这整段是「被编码的文本」；正文里偶尔
    // 出现一个 %20 不动它。
    if (encodedChars * 2 < out.length) break;
    final buffer = StringBuffer();
    var last = 0;
    for (final match in matches) {
      buffer.write(out.substring(last, match.start));
      final bytes = <int>[];
      final chunk = match.group(0)!;
      for (var i = 0; i < chunk.length; i += 3) {
        bytes.add(int.parse(chunk.substring(i + 1, i + 3), radix: 16));
      }
      buffer.write(_decodeBytesAuto(bytes));
      last = match.end;
    }
    buffer.write(out.substring(last));
    out = buffer.toString();
  }
  return out;
}

// ---------------------------------------------------------------------------
// 3. base64
// ---------------------------------------------------------------------------

/// 整段就是个 base64（中间没空格、长度够、解出来像文本）→ 用解码结果。
String _decodeBase64IfWhole(String text) {
  final trimmed = text.trim();
  if (trimmed.length < 16 || trimmed.length % 4 != 0) return text;
  if (RegExp(r'\s').hasMatch(trimmed)) return text;
  if (!RegExp(r'^[A-Za-z0-9+/\-_]+={0,2}$').hasMatch(trimmed)) return text;
  // 纯字母数字也可能是正常英文句子，要求里头有数字或 +/= 才算 base64。
  if (!RegExp(r'[0-9+/=]').hasMatch(trimmed)) return text;
  try {
    final normalized = base64.normalize(trimmed);
    final bytes = base64.decode(normalized);
    final decoded = _decodeBytesAuto(bytes);
    if (!_looksLikeText(decoded)) return text;
    return decoded;
  } catch (_) {
    return text;
  }
}

/// 解码结果像不像人话：中文占比高，或可打印英文占比高。
bool _looksLikeText(String text) {
  if (text.isEmpty) return false;
  var cjk = 0;
  var printable = 0;
  for (final rune in text.runes) {
    if (rune >= 0x4E00 && rune <= 0x9FFF) {
      cjk++;
      printable++;
    } else if (rune == 0x0A || rune == 0x0D || rune == 0x09) {
      printable++;
    } else if (rune >= 0x20 && rune <= 0x7E) {
      printable++;
    }
  }
  if (cjk >= 2) return true;
  return printable / text.length > 0.9;
}

// ---------------------------------------------------------------------------
// 4. HTML 实体（可能套了两层）
// ---------------------------------------------------------------------------

/// 实体解码，最多两轮：`&amp;nbsp;` → `&nbsp;` → 空格。
String _decodeEntitiesDeep(String text) {
  if (!text.contains('&')) return text;
  var out = text;
  for (var pass = 0; pass < 2; pass++) {
    final next = decodeHikerEntities(out);
    if (next == out) break;
    out = next;
  }
  return out;
}

// ---------------------------------------------------------------------------
// 5. 标签 / 脚本
// ---------------------------------------------------------------------------

String _stripScripts(String text) {
  if (!text.contains('<')) return text;
  return text
      .replaceAll(
        RegExp(r'<script[\s\S]*?</script>', caseSensitive: false),
        '',
      )
      .replaceAll(
        RegExp(r'<style[\s\S]*?</style>', caseSensitive: false),
        '',
      );
}

String _stripTags(String text, {required bool keepNewlines}) {
  if (!text.contains('<')) return text;
  var out = text.replaceAll(
    RegExp(r'<br\s*/?>', caseSensitive: false),
    keepNewlines ? '\n' : ' ',
  );
  out = out.replaceAll(
    RegExp(r'</(p|div|li|tr|h[1-6])\s*>', caseSensitive: false),
    keepNewlines ? '\n' : ' ',
  );
  out = out.replaceAll(RegExp(r'<[^>]+>'), '');
  return out;
}

// ---------------------------------------------------------------------------
// 6. GBK 被当 Latin-1 解
// ---------------------------------------------------------------------------

/// 拉丁字母乱码修复：整段没有中文、却有一堆 `0x80–0xFF` 的字符时，
/// 按 latin1 还原成字节再用 GBK 解一遍；解出来中文明显变多才采用。
String _repairMojibake(String text) {
  if (text.isEmpty) return text;
  var cjk = 0;
  var highLatin = 0;
  var ascii = 0;
  for (final rune in text.runes) {
    if (rune >= 0x4E00 && rune <= 0x9FFF) {
      cjk++;
    } else if (rune >= 0x80 && rune <= 0xFF) {
      highLatin++;
    } else if (rune < 0x80) {
      ascii++;
    }
  }
  if (cjk > 0 || highLatin < 4) return text;
  if (highLatin < ascii) return text;
  final bytes = <int>[];
  for (final rune in text.runes) {
    if (rune > 0xFF) return text; // 混杂了别的字符，不动
    bytes.add(rune);
  }
  String decoded;
  try {
    decoded = gbkDecode(bytes);
  } catch (_) {
    return text;
  }
  var decodedCjk = 0;
  for (final rune in decoded.runes) {
    if (rune >= 0x4E00 && rune <= 0x9FFF) decodedCjk++;
  }
  // 解出来中文得占得住脚（至少 2 个且不低于总长的 1/4），否则原样返回。
  if (decodedCjk < 2 || decodedCjk * 4 < decoded.length) return text;
  return decoded;
}

// ---------------------------------------------------------------------------
// 7. 收尾
// ---------------------------------------------------------------------------

String _tidy(String text, {required bool keepNewlines}) {
  var out = text.replaceAll('\u00a0', ' ');
  if (keepNewlines) {
    out = out.replaceAll(RegExp(r'[ \t]+'), ' ');
    out = out.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return out.trim();
  }
  return out.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// 整段是不是代码：一个中文都没有，且命中多处代码特征。
///
/// 判据故意苛刻（要 2 处以上 + 长度门槛），正常英文简介不会被误杀。
/// 含中文的脚本残留由 [looksLikeHikerScript] 另判（见 [cleanHikerRichText]）。
bool _looksLikeCode(String text) {
  final trimmed = text.trim();
  if (trimmed.length < 40) return false;
  if (RegExp(r'[\u4e00-\u9fff]').hasMatch(trimmed)) return false;
  final markers = [
    RegExp(r'function\s*\('),
    RegExp(r'\bvar\s+\w+\s*='),
    RegExp(r'\blet\s+\w+\s*='),
    RegExp(r'=>'),
    RegExp(r'document\.'),
    RegExp(r'window\.'),
    RegExp(r'\$\('),
    RegExp(r'\}\)?;'),
    RegExp(r'\breturn\s+'),
    RegExp(r'===|!=='),
  ];
  var hits = 0;
  for (final marker in markers) {
    if (marker.hasMatch(trimmed)) hits++;
    if (hits >= 2) return true;
  }
  return false;
}
