/// 红果「全部季」：plan/v 相关作品（from=detail_page_more_related）→
/// 标题词干聚合 → 详情页横列；未上线季预约双路（账号真接口接缝＋
/// 本地账本实活路）。
///
/// 本壳没有系列 ID 概念，同一部剧的各季只能靠标题词干认亲：剥
/// 「第X季/第X部」标记（阿拉伯＋中文数字）后同词干成组，季号三级
/// 互校（标题标记 > 标签标记 > season_index 提示）。plan/v 回包结构
/// 属二手规格（鸿蒙影视线凭容忍读法落码、未见真回包），本文件解析
/// 全程容忍：递归收集一切 video_data 列表、字段多键族回落，认不出
/// 就少认，绝不因形状意外抛错挡详情页。
library;

import '../../utils/json_utils.dart';
import '../../utils/storage.dart';

/// 未上线判据：content_type == 1007（二手规格，沿用唐三果研读口径；
/// 本机出口未能实拉真回包复核，解析侧只把它当唯一未上线信号）。
const int hongguoUnreleasedContentType = 1007;

/// 相关作品一行（聚合前的原始认亲材料）。
class HongguoRelatedWork {
const HongguoRelatedWork({
required this.id,
required this.title,
this.cover = '',
this.contentType = 0,
this.seasonIndexHint,
this.tags = const [],
this.reservedHint = false,
});

final String id;
final String title;
final String cover;

/// 上游 content_type；== [hongguoUnreleasedContentType] 为未上线。
final int contentType;

/// 上游 season_index 类字段（>0 才作数，且只是三级互校的末级提示）。
final int? seasonIndexHint;

/// 标签原文（季号互校的第二级来源）。
final List<String> tags;

/// 回包自带的预约标记（键族容忍读：subscribed/is_subscribed/
/// reserved 任一为真）。
final bool reservedHint;

bool get online => contentType!= hongguoUnreleasedContentType;
}

/// 递归收集 payload 里一切 `video_data` 列表并解析成相关作品。
///
/// 结构容忍：data 层可深可浅、video_data 可单可多；行字段优先
/// series_* 族（series_id/series_name/series_cover…），回落
/// book_id/book_name 族；id 必须纯数字才认（与芯路由的 series_id
/// 校验同口径）。同 id 去重、先到先留。
List<HongguoRelatedWork> parseHongguoRelatedWorks(
Map<String, dynamic> payload,
) {
final rows = <Map<String, dynamic>>[];
void collect(Object? node) {
if (node is Map) {
for (final entry in node.entries) {
if (entry.key == 'video_data' && entry.value is List) {
for (final row in entry.value as List) {
if (row is Map) {
rows.add(row.map((k, v) => MapEntry(k.toString(), v)));
}
}
} else {
collect(entry.value);
}
}
} else if (node is List) {
for (final item in node) {
collect(item);
}
}
}

collect(payload['data']?? payload);
final seen = <String>{};
final works = <HongguoRelatedWork>[];
for (final row in rows) {
final work = _workFromRow(row);
if (work!= null && seen.add(work.id)) works.add(work);
}
return works;
}

HongguoRelatedWork? _workFromRow(Map<String, dynamic> row) {
final id = _stringOf(
row['series_id']?? row['series_id_str']?? row['book_id']?? row['id'],
);
if (!RegExp(r'^\d+$').hasMatch(id)) return null;
final title = _stringOf(
row['series_name']??
row['series_title']??
row['book_name']??
row['title']??
row['name'],
);
if (title.isEmpty) return null;
final cover = _stringOf(
row['series_cover']??
row['cover']??
row['book_cover']??
row['thumb_url']??
row['poster'],
);
final seasonHint = _intOf(
row['season_index']??
row['season_no']??
row['season_number']??
row['season'],
);
return HongguoRelatedWork(
id: id,
title: title,
cover: cover,
contentType: _intOf(row['content_type'] ?? row['contentType']) ?? 0,
seasonIndexHint: (seasonHint!= null && seasonHint > 0)? seasonHint: null,
tags: _tagsOf(row),
reservedHint:
row['subscribed'] == true ||
row['is_subscribed'] == true ||
row['reserved'] == true ||
row['is_reserved'] == true,
);
}

List<String> _tagsOf(Map<String, dynamic> row) {
final raw =
row['tags']??
row['tag_list']??
row['series_tag']??
row['label_list']??
row['labels'];
final tags = <String>[];
if (raw is String) {
for (final part in raw.split(RegExp(r'[,，、/]'))) {
final tag = part.trim();
if (tag.isNotEmpty) tags.add(tag);
}
} else if (raw is List) {
for (final item in raw) {
if (item is String) {
if (item.trim().isNotEmpty) tags.add(item.trim());
} else if (item is Map) {
final name = _stringOf(item['name']?? item['tag_name']?? item['label']);
if (name.isNotEmpty) tags.add(name);
}
}
}
return tags;
}

String _stringOf(Object? value) => value == null? '': '$value'.trim();

int? _intOf(Object? value) {
if (value is int) return value;
if (value is num) return value.toInt();
if (value is String) return int.tryParse(value.trim());
return null;
}

/// 「第X季/第X部」标记：X 为阿拉伯数字或中文数字（一..九十九，含两）。
final RegExp _seasonMarker = RegExp(
r'第\s*([0-9]+|[一二两三四五六七八九十]+)\s*[季部]',
);

/// 中文数字 → 整数（一..九十九，含「两」；认不出回 null）。
int? parseChineseSeasonNumber(String text) {
const digits = {
'一': 1,
'二': 2,
'两': 2,
'三': 3,
'四': 4,
'五': 5,
'六': 6,
'七': 7,
'八': 8,
'九': 9,
};
final s = text.trim();
if (s.isEmpty) return null;
if (s == '十') return 10;
final tenAt = s.indexOf('十');
if (tenAt >= 0) {
final head = tenAt == 0? 1: digits[s.substring(0, tenAt)];
if (head == null) return null;
final tailText = s.substring(tenAt + 1);
if (tailText.isEmpty) return head * 10;
final tail = digits[tailText];
if (tail == null) return null;
return head * 10 + tail;
}
return digits[s];
}

int? _seasonNumberFromMarker(String token) {
final arabic = int.tryParse(token);
if (arabic!= null) return arabic;
return parseChineseSeasonNumber(token);
}

/// 标题里的季标记号（无标记回 null）。
int? hongguoSeasonNumberInTitle(String title) {
final match = _seasonMarker.firstMatch(title);
if (match == null) return null;
return _seasonNumberFromMarker(match.group(1)!);
}

/// 标题词干：剥季标记 → 清空括号与散括号 → 剥尾缀
/// （完结篇/完结/大结局）→ 折叠空白。认亲只认词干全等。
String hongguoSeasonStem(String title) {
var stem = title.replaceAll(_seasonMarker, '');
// 空括号（标记剥掉后留下的（）/等）与散落的括号字符一并清掉。
stem = stem.replaceAll(RegExp(r'[（(]\s*[）)]'), '');
stem = stem.replaceAll(RegExp(r'[\]]'), '');
stem = stem.replaceAll(RegExp(r'[（）()\[\]《》]'), '');
// 标记剥离后残留的连接符/分隔符（「· - ：:」等）收尾清理。
stem = stem.replaceAll(RegExp(r'[\s·・\-—_：:、，,]+$'), '');
stem = stem.trim();
for (final suffix in const ['完结篇', '大结局', '完结']) {
if (stem.endsWith(suffix) && stem.length > suffix.length) {
stem = stem.substring(0, stem.length - suffix.length).trim();
break;
}
}
stem = stem.replaceAll(RegExp(r'\s+'), ' ');
return stem.trim();
}

/// 季号三级互校：标题标记 > 标签标记 > season_index 提示。
int? hongguoSeasonNumberOf(HongguoRelatedWork work) {
final fromTitle = hongguoSeasonNumberInTitle(work.title);
if (fromTitle!= null) return fromTitle;
for (final tag in work.tags) {
final fromTag = hongguoSeasonNumberInTitle(tag);
if (fromTag!= null) return fromTag;
}
final hint = work.seasonIndexHint;
if (hint!= null && hint > 0) return hint;
return null;
}

/// 横列里的一季。
class HongguoSeasonEntry {
const HongguoSeasonEntry({
required this.work,
required this.seasonNumber,
required this.isCurrent,
this.reserved = false,
});

final HongguoRelatedWork work;
final int? seasonNumber;
final bool isCurrent;
final bool reserved;

bool get online => work.online;

HongguoSeasonEntry copyWith({bool? reserved}) => HongguoSeasonEntry(
work: work,
seasonNumber: seasonNumber,
isCurrent: isCurrent,
reserved: reserved?? this.reserved,
);
}

/// 词干聚合：与 [current] 同词干的相关作品＋当前作自身成列。
///
/// 当前作必入列（回包没带就按当前作合成一条，isCurrent 以 id 对位、
/// 回包行与当前同 id 时以回包行为准）；按 id 去重；排序：季号升序、
/// 无号垫底、同号按标题。调用方在结果 <2 时不渲染横列。
List<HongguoSeasonEntry> hongguoSeasonAggregate({
required HongguoRelatedWork current,
required List<HongguoRelatedWork> works,
}) {
final stem = hongguoSeasonStem(current.title);
final byId = <String, HongguoRelatedWork>{};
for (final work in works) {
if (work.title.isEmpty) continue;
if (hongguoSeasonStem(work.title)!= stem) continue;
byId[work.id] = work;
}
byId.putIfAbsent(current.id, () => current);
final entries = [
for (final work in byId.values)
HongguoSeasonEntry(
work: work,
seasonNumber: hongguoSeasonNumberOf(work),
isCurrent: work.id == current.id,
),
];
entries.sort((a, b) {
final an = a.seasonNumber;
final bn = b.seasonNumber;
if (an!= null && bn!= null && an!= bn) return an.compareTo(bn);
if (an!= null && bn == null) return -1;
if (an == null && bn!= null) return 1;
return a.work.title.compareTo(b.work.title);
});
return entries;
}

/// 预约请求体（uncover_subscribe 形状，二手规格）：预约 op_type=1、
/// 取消 op_type=2，item_type 固定 3、subscribe_source 固定 0。
/// 账号路与本地路的对称性靠这一口形状＋服务编排钉住。
Map<String, dynamic> hongguoSubscribeBody({
required String seriesId,
required bool reserve,
}) => {
'item_id': int.tryParse(seriesId)?? 0,
'item_type': 3,
'op_type': reserve? 1: 2,
'subscribe_source': 0,
};

/// 预约账号传输接缝：登录态下走官方 uncover_subscribe 接口
/// （POST /reading/bookapi/search/uncover_subscribe/v1/、gzip、
/// 写后回读校验）。**本壳当前没有红果账号会话**（红果链全程匿名），
/// 没有任何实现注入此接缝——预约的实活路是本地账本；将来账号体系
/// 落地时按此接缝接真传输，服务编排与 UI 不用改。
abstract interface class HongguoReserveTransport {
/// 预约（op_type=1）；成功回 true。
Future<bool> reserve(String seriesId);

/// 取消预约（op_type=2，与 reserve 对称）；成功回 true。
Future<bool> unreserve(String seriesId);
}

/// 未上线季预约的本地账本（GStorage 单键 JSON，照 DramaHistory 存法）：
/// 行 {seriesId,title,cover,reservedAtMs}，按 seriesId 去重。
abstract final class HongguoLocalReservations {
static const String storageKey = 'hongguo_local_reservations_v1';

static List<Map<String, dynamic>> _readAll() {
try {
final raw = GStorage.localCache.get(storageKey);
if (raw is String && raw.isNotEmpty) {
final decoded = JsonUtils.parse(raw);
if (decoded is List) {
return [
for (final row in decoded)
if (row is Map)
row.map((k, v) => MapEntry(k.toString(), v)),
];
}
}
} catch (_) {
// 存储未就绪：当作空账本。
}
return <Map<String, dynamic>>[];
}

static void _writeAll(List<Map<String, dynamic>> rows) {
try {
GStorage.localCache.put(storageKey, JsonUtils.encode(rows));
} catch (_) {
// 存储未就绪：记不下不挡操作（本次会话内以回包标记为准）。
}
}

static bool isReserved(String seriesId) =>
_readAll().any((row) => row['seriesId'] == seriesId);

static void add(HongguoRelatedWork work) {
final rows = _readAll()
..removeWhere((row) => row['seriesId'] == work.id);
rows.add({
'seriesId': work.id,
'title': work.title,
'cover': work.cover,
'reservedAtMs': DateTime.now().millisecondsSinceEpoch,
});
_writeAll(rows);
}

static void remove(String seriesId) {
final rows = _readAll()
..removeWhere((row) => row['seriesId'] == seriesId);
_writeAll(rows);
}
}

/// 预约编排：isReserved 任一来源命中（本地账本 ∨ 回包标记 ∨ 账号路
/// 成功后同步落的本地行）；切换时取消先清本地再走账号路、预约先走
/// 账号路再落本地（与鸿蒙影视线编排同口径）。无账号传输注入时全程
/// 本地账本——本壳现状。
class HongguoReservations {
HongguoReservations({HongguoReserveTransport? accountTransport})
: _accountTransport = accountTransport;

final HongguoReserveTransport? _accountTransport;

/// 是否有账号路（本壳现状恒 false：无红果账号会话）。
bool get hasAccountPath => _accountTransport!= null;

bool isReserved(HongguoRelatedWork work) =>
work.reservedHint || HongguoLocalReservations.isReserved(work.id);

/// 切换预约态，回切换后的状态（true=已预约）。
Future<bool> toggle(HongguoRelatedWork work) async {
if (isReserved(work)) {
// 取消：先清本地账本，再走账号路（对称件 op_type=2）。
HongguoLocalReservations.remove(work.id);
final transport = _accountTransport;
if (transport!= null) {
try {
await transport.unreserve(work.id);
} catch (_) {
// 账号路故障不回滚本地取消：本地已清即用户意图达成，
// 账号侧下次拉回包标记时自然对齐。
}
}
return false;
}
// 预约：先走账号路（op_type=1），再落本地账本。
final transport = _accountTransport;
if (transport!= null) {
var ok = false;
try {
ok = await transport.reserve(work.id);
} catch (_) {
ok = false;
}
if (!ok) return false; // 账号路明确失败：不落本地假预约。
}
HongguoLocalReservations.add(work);
return true;
}
}
