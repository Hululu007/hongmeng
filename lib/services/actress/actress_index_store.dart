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

/// 摘要喂料口：存储实现把 (key, 行摘要) 按 key 的 Dart 字符串
/// 序逐条同步喂给回调（实现内部只在分页读盘处异步）。不用逐条
/// 异步流喂——百万行量级逐条异步事件的调度开销实测能把整表
/// 复算拖到分钟级（2026-12-04 闪退加固 sim 实测教训）。
typedef ActressDigestFeeder =
    Future<void> Function(
      void Function(({String key, String digest}) row) add,
    );

/// 流式整表摘要：行摘要按 key 升序逐行喂增量 sha256，结果与
/// [actressIndexTableDigest] 对同一行集逐字一致（同一字节序），
/// 但全程不把整表行摘要 Map 与整表拼接串驻留内存——2026-12-04
/// 闪退加固：旧口径在导入收尾与读时复算各把四表全量物化一遍
/// （行 Map＋摘要 Map＋拼接大串），是低内存机型被杀的一环。
/// [feed] 必须按 key 的 Dart 字符串序升序喂（与 Map 口径的
/// sort() 同序），实现层负责排好序再喂。
Future<String> actressIndexTableDigestFrom(ActressDigestFeeder feed) async {
  final sink = _ActressDigestSink();
  final input = sha256.startChunkedConversion(sink);
  await feed(
    (row) => input.add(utf8.encode('${row.key}\x00${row.digest}\n')),
  );
  input.close();
  return sink.value.toString();
}

class _ActressDigestSink implements Sink<Digest> {
  Digest? _value;

  Digest get value => _value!;

  @override
  void add(Digest data) => _value = data;

  @override
  void close() {}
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
  // 流式复算：逐表分页现算摘要，不再把四表全量行/摘要物化进
  // 内存（旧口径在每次打开索引库时重演一遍导入级的内存峰值）。
  final current = <String, String>{
    'idx_videos': await actressIndexTableDigestFrom(
      store.forEachVideoDigestEntry,
    ),
    'idx_actress_map': await actressIndexTableDigestFrom(
      store.forEachPairDigestEntry,
    ),
    'idx_code_meta': await actressIndexTableDigestFrom(
      store.forEachCodeMetaDigestEntry,
    ),
    'idx_categories': await actressIndexTableDigestFrom(
      store.forEachCategoryDigestEntry,
    ),
  };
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

  /// 分块查番号行摘要（只查 [codes] 命中的行）：流式合并按块
  /// 比对用，替代整表 [videoDigests] 物化（闪退加固）。
  Future<Map<String, String>> videoDigestsFor(List<String> codes);

  /// 批量写入番号行（同 code 覆盖，调用方已按三态筛过）。
  Future<void> upsertVideos(
    List<({String code, String title, String cover, String m3u8})> rows,
  );

  /// 番号-演员配对全集（'code\x00actress' 复合键）。
  Future<Set<String>> actressPairKeys();

  /// 分块查配对键（只查 code 在 [codes] 内的配对）：流式合并
  /// 按块比对用，替代整表 [actressPairKeys] 物化。
  Future<Set<String>> pairKeysForCodes(List<String> codes);

  /// 批量追加配对（已存在的由实现层忽略）。
  Future<void> insertPairs(List<({String code, String actress})> rows);

  /// 番号元数据：code → 原始行摘要。
  Future<Map<String, String>> codeMetaDigests();

  /// 分块查番号元数据行摘要（只查 [codes] 命中的行）。
  Future<Map<String, String>> codeMetaDigestsFor(List<String> codes);

  /// 批量写入番号元数据原始行（同 code 覆盖）。
  Future<void> upsertCodeMeta(List<({String code, String raw})> rows);

  /// 分类条目：条目键 → 内容摘要（条目键 = 'categories:<名>' /
  /// 'tags:<名>'，见导入服务的分类表解析）。
  Future<Map<String, String>> categoryDigests();

  /// 分块查分类条目摘要（只查 [keys] 命中的条目）。
  Future<Map<String, String>> categoryDigestsFor(List<String> keys);

  /// 批量写入分类条目（同键覆盖）。
  Future<void> upsertCategories(List<({String key, String payload})> rows);

  /// 番号表摘要喂料口：(key, 行摘要) 按 Dart 字符串序逐条喂，
  /// 供流式整表摘要（落基准/读时复算），不整表物化。
  ActressDigestFeeder get forEachVideoDigestEntry;

  /// 配对表摘要喂料口：(复合键, 键自身摘要)，口径同上。
  ActressDigestFeeder get forEachPairDigestEntry;

  /// 番号元数据表摘要喂料口：口径同上。
  ActressDigestFeeder get forEachCodeMetaDigestEntry;

  /// 分类表摘要喂料口：口径同上。
  ActressDigestFeeder get forEachCategoryDigestEntry;

  /// 四表计数快照。
  Future<ActressIndexCounts> counts();
}

/// 内存实现（测试/sim 用；语义与 sqflite 实现逐条对齐：upsert
/// 覆盖、配对追加忽略已有、计数按去重口径）。
class InMemoryActressIndexStore implements ActressIndexStore {
  final Map<String, String> _meta = {};
  final Map<String, ({String title, String cover, String m3u8})> _videos = {};
  final Set<String> _pairs = {};

  /// 配对的 code 索引（pairKeysForCodes 分块查用，与 _pairs 同步维护）。
  final Map<String, Set<String>> _pairsByCode = {};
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
  Future<Map<String, String>> videoDigestsFor(List<String> codes) async => {
    for (final code in codes)
      if (_videos.containsKey(code))
        code: actressIndexRowDigest([
          _videos[code]!.title,
          _videos[code]!.cover,
          _videos[code]!.m3u8,
        ]),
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
  Future<Set<String>> pairKeysForCodes(List<String> codes) async {
    // 走 code 索引直查，不全表扫（全表扫在 55 万配对量级按块
    // 调用是平方级开销，sim 实测导入被拖到分钟级）。
    return {
      for (final code in codes)
        if (_pairsByCode[code] != null)
          for (final actress in _pairsByCode[code]!) '$code\x00$actress',
    };
  }

  @override
  Future<void> insertPairs(List<({String code, String actress})> rows) async {
    for (final row in rows) {
      _pairs.add('${row.code}\x00${row.actress}');
      (_pairsByCode[row.code] ??= {}).add(row.actress);
    }
  }

  @override
  Future<Map<String, String>> codeMetaDigests() async => {
    for (final e in _codeMeta.entries) e.key: actressIndexRowDigest([e.value]),
  };

  @override
  Future<Map<String, String>> codeMetaDigestsFor(List<String> codes) async => {
    for (final code in codes)
      if (_codeMeta.containsKey(code))
        code: actressIndexRowDigest([_codeMeta[code]!]),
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
  Future<Map<String, String>> categoryDigestsFor(List<String> keys) async => {
    for (final key in keys)
      if (_categories.containsKey(key))
        key: actressIndexRowDigest([_categories[key]!]),
  };

  @override
  ActressDigestFeeder get forEachVideoDigestEntry => (add) async {
    final keys = _videos.keys.toList()..sort();
    for (final key in keys) {
      final row = _videos[key]!;
      add((
        key: key,
        digest: actressIndexRowDigest([row.title, row.cover, row.m3u8]),
      ));
    }
  };

  @override
  ActressDigestFeeder get forEachPairDigestEntry => (add) async {
    final keys = _pairs.toList()..sort();
    for (final key in keys) {
      add((key: key, digest: actressIndexRowDigest([key])));
    }
  };

  @override
  ActressDigestFeeder get forEachCodeMetaDigestEntry => (add) async {
    final keys = _codeMeta.keys.toList()..sort();
    for (final key in keys) {
      add((key: key, digest: actressIndexRowDigest([_codeMeta[key]!])));
    }
  };

  @override
  ActressDigestFeeder get forEachCategoryDigestEntry => (add) async {
    final keys = _categories.keys.toList()..sort();
    for (final key in keys) {
      add((key: key, digest: actressIndexRowDigest([_categories[key]!])));
    }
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
