import 'dart:convert';

import 'package:crypto/crypto.dart';

/// 女优库索引数据包的累积索引库存储层（2026-12-04 索引包导入路批）：
/// 与女优库.db 槽位分开的独立累积库——槽位库「内容变更只经换库
/// 文件」的既定口径不动，索引库按累积口径增量合并（对键三态：
/// 同键同内容跳过 / 同键异内容更新 / 新键追加）。
///
/// 本文件是存储接缝：抽象 [ActressIndexStore] + 内存实现（测试/
/// sim 用）；生产 sqflite 实现在 actress_index_store_sql.dart。
/// 合并判定不比对整行原文、比对行摘要（[actressIndexRowDigest]），
/// 导入服务与读时复算共用同一套摘要口径，防两处各算一套漂移。

/// 索引库各表的计数快照（导入前后对账用）。
class ActressIndexCounts {
  const ActressIndexCounts({
    required this.videos,
    required this.actresses,
    required this.pairs,
    required this.codeMeta,
    required this.categories,
  });

  /// 番号数（idx_videos 去重 code 行数）。
  final int videos;

  /// 演员数（idx_actress_map 去重演员名数）。
  final int actresses;

  /// 番号-演员配对数。
  final int pairs;

  /// 番号元数据行数。
  final int codeMeta;

  /// 分类条目数（分类名/标签名键数）。
  final int categories;

  static const zero = ActressIndexCounts(
    videos: 0,
    actresses: 0,
    pairs: 0,
    codeMeta: 0,
    categories: 0,
  );
}

/// 一行内容的摘要（字段以 \x00 拼接后 sha256）：合并三态判定与
/// 逐行复算的统一口径。
String actressIndexRowDigest(List<String> fields) =>
    sha256.convert(utf8.encode(fields.join('\x00'))).toString();

/// 整表摘要（键→行摘要 的映射按 键排序逐行喂 sha256）：导入收尾
/// 时落 meta 作基准，读时复算与之比对——落盘后被改动/写坏的表
/// 摘要必然对不上，消费侧据此拒绝静默使用（见本文件
/// [checkActressIndexIntegrity]）。
String actressIndexTableDigest(Map<String, String> rowDigests) {
  final keys = rowDigests.keys.toList()..sort();
  final buffer = StringBuffer();
  for (final key in keys) {
    buffer
      ..write(key)
      ..write('\x00')
      ..write(rowDigests[key])
      ..write('\n');
  }
  return sha256.convert(utf8.encode(buffer.toString())).toString();
}

/// 索引库的四张数据表名（meta 摘要键与完整性报告共用）。
const actressIndexTables = [
  'idx_videos',
  'idx_actress_map',
  'idx_code_meta',
  'idx_categories',
];

/// 整表摘要基准在 meta 里的键（导入收尾写、读时复算读）。
String actressIndexDigestMetaKey(String table) => 'digest:$table';

/// 逐文件哈希在 meta 里的键（导入时逐个验完落账，作来源凭证）。
String actressIndexFileHashMetaKey(String fileName) => 'file_sha256:$fileName';

/// 读时复算报告：导入时落的整表摘要基准 vs 当前库现算摘要。
class ActressIndexIntegrity {
  const ActressIndexIntegrity({
    required this.hasBaseline,
    required this.failedTables,
  });

  /// 有没有导入基准（从没导入过 = 无基准，区别于「导入过但坏了」）。
  final bool hasBaseline;

  /// 摘要对不上的表（空 = 全对得上）。
  final List<String> failedTables;

  bool get ok => hasBaseline && failedTables.isEmpty;
}

/// 读时复算（统一市场规格「data 数据路」三件之一）：逐表按当前
/// 内容现算摘要、与导入收尾落盘的基准比对——索引库落盘后被动
/// 过/写坏时摘要必然漂移，消费侧据此拒绝静默使用。配对表按
/// 复合键集合作「行」算摘要（键本身即内容）。
Future<ActressIndexIntegrity> checkActressIndexIntegrity(
  ActressIndexStore store,
) async {
  final baselines = <String, String?>{};
  var hasBaseline = false;
  for (final table in actressIndexTables) {
    baselines[table] = await store.getMeta(actressIndexDigestMetaKey(table));
    if (baselines[table] != null) hasBaseline = true;
  }
  if (!hasBaseline) {
    return const ActressIndexIntegrity(hasBaseline: false, failedTables: []);
  }
  final current = <String, String>{};
  current['idx_videos'] = actressIndexTableDigest(await store.videoDigests());
  final pairKeys = await store.actressPairKeys();
  current['idx_actress_map'] = actressIndexTableDigest({
    for (final key in pairKeys) key: actressIndexRowDigest([key]),
  });
  current['idx_code_meta'] =
      actressIndexTableDigest(await store.codeMetaDigests());
  current['idx_categories'] =
      actressIndexTableDigest(await store.categoryDigests());
  final failed = <String>[
    for (final table in actressIndexTables)
      if (baselines[table] != current[table]) table,
  ];
  return ActressIndexIntegrity(hasBaseline: true, failedTables: failed);
}

/// 索引库存储接缝（导入服务只依赖本抽象；生产实现走 sqflite，
/// 测试/sim 绑内存实现）。
abstract class ActressIndexStore {
  Future<void> open();
  Future<void> close();

  /// 元信息（逐文件哈希、整表摘要基准、导入时刻）。
  Future<String?> getMeta(String key);
  Future<void> setMeta(String key, String value);

  /// 番号目录：code → 行摘要（title/cover/m3u8 三字段摘要）。
  Future<Map<String, String>> videoDigests();

  /// 批量写入番号行（同 code 覆盖，调用方已按三态筛过）。
  Future<void> upsertVideos(
    List<({String code, String title, String cover, String m3u8})> rows,
  );

  /// 番号-演员配对全集（'code\x00actress' 复合键）。
  Future<Set<String>> actressPairKeys();

  /// 批量追加配对（已存在的由实现层忽略）。
  Future<void> insertPairs(List<({String code, String actress})> rows);

  /// 番号元数据：code → 原始行摘要。
  Future<Map<String, String>> codeMetaDigests();

  /// 批量写入番号元数据原始行（同 code 覆盖）。
  Future<void> upsertCodeMeta(List<({String code, String raw})> rows);

  /// 分类条目：条目键 → 内容摘要（条目键 = 'categories:<名>' /
  /// 'tags:<名>'，见导入服务的分类表解析）。
  Future<Map<String, String>> categoryDigests();

  /// 批量写入分类条目（同键覆盖）。
  Future<void> upsertCategories(List<({String key, String payload})> rows);

  /// 四表计数快照。
  Future<ActressIndexCounts> counts();
}

/// 内存实现（测试/sim 用；语义与 sqflite 实现逐条对齐：upsert
/// 覆盖、配对追加忽略已有、计数按去重口径）。
class InMemoryActressIndexStore implements ActressIndexStore {
  final Map<String, String> _meta = {};
  final Map<String, ({String title, String cover, String m3u8})> _videos = {};
  final Set<String> _pairs = {};
  final Map<String, String> _codeMeta = {};
  final Map<String, String> _categories = {};

  @override
  Future<void> open() async {}

  @override
  Future<void> close() async {}

  @override
  Future<String?> getMeta(String key) async => _meta[key];

  @override
  Future<void> setMeta(String key, String value) async {
    _meta[key] = value;
  }

  @override
  Future<Map<String, String>> videoDigests() async => {
    for (final e in _videos.entries)
      e.key: actressIndexRowDigest([e.value.title, e.value.cover, e.value.m3u8]),
  };

  @override
  Future<void> upsertVideos(
    List<({String code, String title, String cover, String m3u8})> rows,
  ) async {
    for (final row in rows) {
      _videos[row.code] = (
        title: row.title,
        cover: row.cover,
        m3u8: row.m3u8,
      );
    }
  }

  @override
  Future<Set<String>> actressPairKeys() async => Set.of(_pairs);

  @override
  Future<void> insertPairs(List<({String code, String actress})> rows) async {
    for (final row in rows) {
      _pairs.add('${row.code}\x00${row.actress}');
    }
  }

  @override
  Future<Map<String, String>> codeMetaDigests() async => {
    for (final e in _codeMeta.entries) e.key: actressIndexRowDigest([e.value]),
  };

  @override
  Future<void> upsertCodeMeta(List<({String code, String raw})> rows) async {
    for (final row in rows) {
      _codeMeta[row.code] = row.raw;
    }
  }

  @override
  Future<Map<String, String>> categoryDigests() async => {
    for (final e in _categories.entries)
      e.key: actressIndexRowDigest([e.value]),
  };

  @override
  Future<void> upsertCategories(List<({String key, String payload})> rows) async {
    for (final row in rows) {
      _categories[row.key] = row.payload;
    }
  }

  @override
  Future<ActressIndexCounts> counts() async {
    final actresses = <String>{};
    for (final pair in _pairs) {
      actresses.add(pair.split('\x00')[1]);
    }
    return ActressIndexCounts(
      videos: _videos.length,
      actresses: actresses.length,
      pairs: _pairs.length,
      codeMeta: _codeMeta.length,
      categories: _categories.length,
    );
  }

  /// 测试/sim 专用：直接篡改一行（验读时复算能逮住落盘后改动）。
  void debugTamperVideo(String code, String title) {
    final old = _videos[code];
    if (old == null) return;
    _videos[code] = (title: title, cover: old.cover, m3u8: old.m3u8);
  }
}
