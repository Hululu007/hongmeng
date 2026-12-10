import 'dart:convert' show base64, base64Encode, utf8;
import 'dart:typed_data' show Uint8List;

import 'package:crypto/crypto.dart' show sha1;

import 'package:ds_player/utils/json_utils.dart';

import 'hiker_rule.dart';

/// 海阔口令编解码与剪切板候选扫描（多源合映海阔对齐批·件1/件6）：
/// 番茄 HaikuoCodec / HaikuoClipboardScan 的口令面移植并对本壳
/// 规则模型收口——口令只认 JSON 文本规则（gzip/zip 是小程序包
/// 形态、本壳规则口令不收）；JSON 解析走 JsonUtils（仓规矩，
/// 不直连 jsonDecode）；命中判定以 [isHikerRuleMap] 为唯一口径。
///
/// 本文件全纯函数（无 Flutter 依赖），供导入服务、剪切板服务
/// 与契约测试/sim 共用同一实现。

/// 口令解析失败（原因恒中文，UI 直接展示）。
class HikerTokenException implements Exception {
const HikerTokenException(this.message);

final String message;

@override
String toString() => message;
}

/// 剪切板/批量文本里扫出的一个可导入候选：[text] 是交给导入
/// 链的原始口令段；[label] 是弹窗/汇总里显示的名字（能离线解
/// 出规则名就用规则名，解不出用口令前半截）。
class HikerTokenCandidate {
const HikerTokenCandidate({required this.text, required this.label});

final String text;
final String label;
}

abstract final class HikerToken {
static final _urlPattern = RegExp(
r'''https?://[^\s，。、"',<>（）()\[\]]+''',
caseSensitive: false,
);

static bool looksLikeJson(String text) {
final trimmed = text.trim();
return trimmed.startsWith('{') || trimmed.startsWith('[');
}

/// 字节解文本：UTF-8 容错（口令生态以 UTF-8 为准；番茄侧的
/// GBK 兜底是其小程序包历史形态，本壳规则口令不覆盖）。
static String decodeText(List<int> bytes) =>
utf8.decode(bytes, allowMalformed: true);

static Uint8List? tryBase64(String text) {
var value = text.trim();
if (value.isEmpty) return null;
if (value.startsWith('data:') && value.contains(',')) {
value = value.substring(value.indexOf(',') + 1);
}
value = value.replaceAll(RegExp(r'\s'), '');
if (value.length < 8) return null;
if (!RegExp(r'^[A-Za-z0-9+/\-_]+=*$').hasMatch(value)) return null;
var normalized = value.replaceAll('-', '+').replaceAll('_', '/');
final remainder = normalized.length % 4;
if (remainder == 2) {
normalized += '==';
} else if (remainder == 3) {
normalized += '=';
} else if (remainder!= 0) {
return null;
}
try {
return base64.decode(normalized);
} catch (_) {
return null;
}
}

/// 从口令文本里抽出所有值得尝试的载荷（对照海阔官方分享
/// 口令三形态：￥ 分段 / rule:// 整段 base64 /
/// base64://@标题@ 载荷，另加深链参数与「前缀：」剥离）。
static List<String> extractCandidates(String raw) {
final text = raw.trim();
final candidates = <String>[];
void add(String value) {
var v = value.trim();
while (v.endsWith('￥') || v.endsWith('|')) {
v = v.substring(0, v.length - 1).trim();
}
if (v.isEmpty) return;
if (!candidates.contains(v)) candidates.add(v);
}

add(text);
if (text.toLowerCase().startsWith('rule://')) {
final decoded = tryBase64(text.substring('rule://'.length));
if (decoded!= null && decoded.isNotEmpty) {
for (final nested in extractCandidates(decodeText(decoded))) {
add(nested);
}
}
}
if (text.contains('base64://@')) {
final parts = text.split('@');
for (final part in parts) {
final trimmedPart = part.trim().replaceAll('base64://', '');
if (trimmedPart.length > 24) {
final decoded = tryBase64(trimmedPart);
if (decoded!= null && decoded.isNotEmpty) {
final inner = decodeText(decoded).trim();
if (looksLikeJson(inner)) add(inner);
}
}
}
}
if (text.contains('￥')) {
final segments = text.split('￥');
if (segments.length >= 3) {
add(segments.sublist(2).join('￥'));
for (final segment in segments.sublist(2)) {
add(segment);
}
}
for (final segment in segments) {
add(segment);
}
}
for (final match in _urlPattern.allMatches(text)) {
add(match.group(0)?? '');
}
final deepLink = RegExp(
r'''(?:hiker|haikuo|haik|海阔)://[^\s，。、"',<>（）]+''',
caseSensitive: false,
);
for (final match in deepLink.allMatches(text)) {
final link = match.group(0)?? '';
add(link);
try {
final uri = Uri.parse(link);
for (final key in const ['url', 'u', 'code', 'data', 'json', 'src']) {
final value = uri.queryParameters[key];
if (value!= null && value.isNotEmpty) add(value);
}
final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
for (final segment in segments) {
if (segment.length > 12) add(segment);
}
} catch (_) {
// 深链解析失败就当普通文本处理
}
}
for (final separator in const ['：', ':', '】', ']', '>']) {
final index = text.indexOf(separator);
if (index > 0 && index < text.length - 8) {
add(text.substring(index + 1));
}
}
return candidates;
}

/// 把一段口令文本解成规则对象列表（一个口令可含多条规则：
/// 数组/包裹形态全量收集）。候选逐个试，第一条解出规则的
/// 候选胜出；全灭抛 [HikerTokenException]（收首条原因）。
static List<Map<String, dynamic>> decodeTokenToRuleMaps(String raw) {
String? firstError;
for (final candidate in extractCandidates(raw)) {
final value = candidate.trim();
if (value.isEmpty) continue;
final lower = value.toLowerCase();
if (lower.startsWith('http://') || lower.startsWith('https://')) {
continue; // 裸链接不是规则口令（云短码在导入服务层先行取回）
}
try {
final maps = _rulesFromCandidate(value);
if (maps.isNotEmpty) return maps;
} on HikerTokenException catch (e) {
firstError??= e.message;
}
}
throw HikerTokenException(firstError?? '没认出这是海阔口令，请确认复制完整');
}

static List<Map<String, dynamic>> _rulesFromCandidate(String value) {
if (looksLikeJson(value)) {
return _collectRules(JsonUtils.parse(value));
}
final decoded = tryBase64(value);
if (decoded!= null && decoded.isNotEmpty) {
final inner = decodeText(decoded).trim();
if (looksLikeJson(inner)) {
return _collectRules(JsonUtils.parse(inner));
}
throw const HikerTokenException('口令解开后不是规则内容');
}
throw const HikerTokenException('没认出这是海阔口令，请确认复制完整');
}

/// 结构收集：单规则对象直收；数组逐项；包裹对象钻一层
/// （data/list/items/rules/result/results/payload）。
static List<Map<String, dynamic>> _collectRules(
dynamic decoded, {
int depth = 0,
}) {
final out = <Map<String, dynamic>>[];
if (depth > 4 || decoded == null) return out;
if (decoded is List) {
for (final item in decoded) {
out.addAll(_collectRules(item, depth: depth + 1));
}
return out;
}
if (decoded is String) {
final trimmed = decoded.trim();
if (looksLikeJson(trimmed)) {
return _collectRules(JsonUtils.parse(trimmed), depth: depth + 1);
}
return out;
}
if (decoded is! Map) return out;
final map = Map<String, dynamic>.from(decoded);
if (isHikerRuleMap(map)) {
out.add(map);
return out;
}
for (final key in const [
'data',
'list',
'items',
'rules',
'result',
'results',
'payload',
]) {
final child = map[key];
if (child!= null) {
out.addAll(_collectRules(child, depth: depth + 1));
}
}
return out;
}

/// 生成分享口令：官方 ￥ 形态，载荷 = 规则 JSON 的 base64。
/// 本壳导入链（extractCandidates → decodeTokenToRuleMaps）
/// 能原样认回，往返不丢字段。
static String buildShareCode(String ruleJsonText) {
final payload = base64Encode(utf8.encode(ruleJsonText));
return '海阔视界规则分享，当前分享的是：小程序￥home_rule￥$payload￥';
}

// —— 云口令短码（云<N>oooole/<短码>）——
// 已验证映射（番茄侧实测取回）：云 6 = pasteme.tyrantg.com，
// 短码取最后一个 `/` 后段（@密码须原样带进取回地址）；其他
// 云编号取回地址未公开（官方导入器闭源），不硬猜、报明原因。

static final _cloudCodePattern = RegExp(
r'云\s*(\d+)\s*oooole\s*/\s*([A-Za-z0-9_.\-/@]+)',
caseSensitive: false,
);

static Iterable<RegExpMatch> cloudCodeMatches(String text) =>
_cloudCodePattern.allMatches(text);

static bool hasCloudCode(String text) =>
_cloudCodePattern.hasMatch(text);

/// 文本里有云短码时返回取回接口地址；没有返回 null；
/// 未知云编号直接抛中文原因（不让调用方当普通口令再试一圈）。
static String? cloudApiUrl(String text) {
final match = _cloudCodePattern.firstMatch(text);
if (match == null) return null;
final cloud = int.tryParse(match.group(1)?? '')?? 0;
final tail = match.group(2)?? '';
final code = tail
.split('/')
.lastWhere((segment) => segment.isNotEmpty, orElse: () => '');
if (code.isEmpty) return null;
if (cloud == 6) {
return 'https://pasteme.tyrantg.com/api/getContent/$code';
}
throw HikerTokenException(
'云剪贴板$cloud 的取回地址未公开（官方导入器闭源），暂不能直接解析；'
'请用 JSON 文件、明文口令或云剪贴板 6 的口令导入',
);
}

/// 解析云剪贴板接口返回体，取出里面的标准口令文本。
static String parseCloudApiResponse(String body) {
final decoded = JsonUtils.parse(body);
if (decoded is! Map) {
throw const HikerTokenException('云剪贴板返回的内容无法解析');
}
if (decoded['return_code']!= 0) {
if (decoded['return_code'] == 4001) {
throw const HikerTokenException(
'云剪贴板 6 密码不对：这条分享带密码，取回时须带上 @密码，'
'请确认分享文本完整复制（含 @ 后面那段）',
);
}
throw const HikerTokenException('云剪贴板没找到这条内容，可能已过期或被删除');
}
final data = decoded['data'];
if (data is! String || data.trim().isEmpty) {
throw const HikerTokenException('云剪贴板没找到这条内容，可能已过期或被删除');
}
return data;
}

/// 剪贴板全文摘要（去首尾空白后 sha1）：「同一内容只弹
/// 一次」的比对依据，剪切板服务与分享出口共用同一算法。
static String digestOf(String? raw) {
final text = raw?.trim()?? '';
return sha1.convert(utf8.encode(text)).toString();
}
}

/// 剪切板/批量文本候选扫描（纯函数）：只认导入链已支持的
/// 形态（官方 ￥ 口令、rule://、base64://、海阔深链、云短码、
/// JSON 段）；裸 http(s) 链接故意不认（剪贴板里任何链接都
/// 弹窗太骚扰，链接导入仍走手动路）。整段就是一份 JSON 时
/// 只当一个候选、不再拆段找口令；落在已解析 JSON 段内部的
/// 口令形态不重复计。
abstract final class HikerTokenScan {
static final _yenCodePattern = RegExp(r'[^\s]*￥[^\s]*￥[^\s]*');
static final _ruleLinkPattern = RegExp(
r'rule://[^\s，。、]+',
caseSensitive: false,
);
static final _base64LinkPattern = RegExp(
r'base64://[^\s，。、]+',
caseSensitive: false,
);
static final _deepLinkPattern = RegExp(
r'''(?:hiker|haikuo|haik|海阔)://[^\s，。、"',<>（）]+''',
caseSensitive: false,
);

static const _trailingJunk = '，。、；：！？,.!?:;」』】)）';
static const _maxCandidates = 50;

static List<HikerTokenCandidate> extract(String? raw) {
final text = raw?.trim()?? '';
if (text.isEmpty) return const [];

if (HikerToken.looksLikeJson(text)) {
final rules = _tryDecode(text);
if (rules!= null) {
return [
HikerTokenCandidate(text: text, label: _namesLabel(rules)),
];
}
}

final spans = <_Span>[];
void addSpan(int start, int end, String value) {
final cleaned = _cleanSpan(value);
if (cleaned.isEmpty) return;
spans.add(_Span(start, end, cleaned));
}

for (final match in _yenCodePattern.allMatches(text)) {
addSpan(match.start, match.end, match.group(0)?? '');
}
for (final match in _ruleLinkPattern.allMatches(text)) {
addSpan(match.start, match.end, match.group(0)?? '');
}
for (final match in _base64LinkPattern.allMatches(text)) {
addSpan(match.start, match.end, match.group(0)?? '');
}
for (final match in _deepLinkPattern.allMatches(text)) {
addSpan(match.start, match.end, match.group(0)?? '');
}
for (final match in HikerToken.cloudCodeMatches(text)) {
addSpan(match.start, match.end, match.group(0)?? '');
}
for (final jsonSpan in _findJsonSpans(text)) {
spans.add(jsonSpan);
}

final jsonSpans = spans.where((span) => span.rules!= null).toList();
for (final json in jsonSpans) {
spans.removeWhere(
(span) =>
!identical(span, json) &&
span.start >= json.start &&
span.end <= json.end &&
(json.end - json.start) > (span.end - span.start),
);
}
spans.sort((a, b) => a.start.compareTo(b.start));

final seen = <String>{};
final out = <HikerTokenCandidate>[];
for (final span in spans) {
final value = span.text;
if (!_looksImportable(value)) continue;
if (!seen.add(value)) continue;
out.add(
HikerTokenCandidate(
text: value,
label: span.rules!= null
? _namesLabel(span.rules!)
: _labelFor(value),
),
);
if (out.length >= _maxCandidates) break;
}
return out;
}

static bool _looksImportable(String value) {
if (value.contains('￥')) {
final segments = value.split('￥');
return segments.length >= 3 && segments[2].trim().length >= 8;
}
final lower = value.toLowerCase();
if (lower.startsWith('rule://')) {
return value.length > 'rule://'.length + 8;
}
if (lower.contains('base64://')) return value.length >= 24;
if (_deepLinkPattern.hasMatch(value)) return value.length >= 12;
if (HikerToken.cloudCodeMatches(value).isNotEmpty) return true;
if (HikerToken.looksLikeJson(value)) return _tryDecode(value)!= null;
return false;
}

/// 名字提取：离线试解码取规则名（不联网，云短码解不出就
/// 回落口令前半截预览）。
static String _labelFor(String span) {
final rules = _tryDecode(span);
if (rules!= null && rules.isNotEmpty) return _namesLabel(rules);
return _preview(span);
}

static List<Map<String, dynamic>>? _tryDecode(String text) {
try {
final rules = HikerToken.decodeTokenToRuleMaps(text);
return rules.isEmpty? null: rules;
} catch (_) {
return null;
}
}

static String _namesLabel(List<Map<String, dynamic>> rules) {
final names = rules
.map((rule) => rule['title']?.toString().trim()?? '')
.where((name) => name.isNotEmpty)
.toList();
if (names.isEmpty) return '海阔规则';
if (names.length <= 3) return names.join('、');
return '${names.take(3).join('、')}等 ${names.length} 个';
}

static String _preview(String span) {
const maxLength = 24;
final runes = span.runes.toList();
if (runes.length <= maxLength) return span;
return '${String.fromCharCodes(runes.take(maxLength))}…';
}

static String _cleanSpan(String value) {
var cleaned = value.trim();
while (cleaned.isNotEmpty &&
_trailingJunk.contains(cleaned[cleaned.length - 1])) {
cleaned = cleaned.substring(0, cleaned.length - 1);
}
// 口令后的中文正文（如“，快导入”）不是口令的一部分
final lastYen = cleaned.lastIndexOf('￥');
if (lastYen >= 0 && lastYen < cleaned.length - 1) {
final tail = cleaned.substring(lastYen + 1);
if (tail.contains(RegExp(r'[，。、；：！？]'))) {
cleaned = cleaned.substring(0, lastYen + 1);
}
}
return cleaned.trim();
}

/// 嵌在正文里的 JSON：先试「第一个 { 或 [ 到最后一个} 或
///]」的切片，再逐行试单行 JSON（多条 JSON 各占一行时）。
static List<_Span> _findJsonSpans(String text) {
final spans = <_Span>[];
final slice = _jsonSlice(text);
if (slice!= null) {
final rules = _tryDecode(slice.$3);
if (rules!= null) {
spans.add(_Span(slice.$1, slice.$2, slice.$3, rules));
}
}
var offset = 0;
for (final line in text.split('\n')) {
final start = text.indexOf(line, offset);
offset = start + line.length;
final trimmed = line.trim();
if (trimmed.isEmpty) continue;
if (!HikerToken.looksLikeJson(trimmed)) continue;
final rules = _tryDecode(trimmed);
if (rules!= null) {
spans.add(_Span(start, start + line.length, trimmed, rules));
}
}
return spans;
}

static (int, int, String)? _jsonSlice(String text) {
final openCurly = text.indexOf('{');
final openSquare = text.indexOf('[');
if (openCurly == -1 && openSquare == -1) return null;
final int start;
final String close;
if (openCurly == -1 || (openSquare!= -1 && openSquare < openCurly)) {
start = openSquare;
close = ']';
} else {
start = openCurly;
close = '}';
}
final end = text.lastIndexOf(close);
if (end <= start) return null;
return (start, end + 1, text.substring(start, end + 1));
}
}

class _Span {
const _Span(this.start, this.end, this.text, [this.rules]);

final int start;
final int end;
final String text;

/// 已验证能解出的规则（仅 JSON 段有）；名字直接取规则名。
final List<Map<String, dynamic>>? rules;
}
