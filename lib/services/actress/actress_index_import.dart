import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../utils/json_utils.dart';
import 'actress_index_store.dart';

/// 女优库索引数据包导入服务（2026-12-04）：吃格式层提取出的
/// data 载荷（多段），按统一市场规格「data 数据路」三件落——
/// ①载荷文件白名单（四段文件名/形态定版，表外整包拒）；
/// ②逐文件哈希校验（格式层提取时已逐段验头部登记哈希，本层
/// 再逐个复算并落 meta 作来源凭证）；③读时复算（整表摘要基准
/// 在导入收尾落 meta，消费侧打开时复算比对，见存储层
/// checkActressIndexIntegrity / openActressIndexStoreForRead）。
/// 合并走累积口径：独立索引库（不碰女优库.db 槽位）、对键三态
/// （同键同内容跳过 / 同键异内容更新 / 新键追加；配对表只有
/// 追加与跳过——累积口径不删旧配对），导入前后计数对账进回执。

/// 索引包载荷种类（白名单四件）。
enum ActressIndexPayloadKind {
  /// who's 视频目录：番号||标题||封面||播放地址。
  videoCatalog,

  /// who's 演员映射：番号||演员1;演员2。
  actressMap,

  /// 番号元数据：番号||标题||别名||年份||导演||厂商||女优||
  /// 男优||女优头像||男优头像（原始行整行存，列义见
  /// jav_code_meta 参照解析器）。
  codeMeta,

  /// 站点分类表 v2（JSON）：categories/tags 两节，条目键→站点
  /// 列表；按节名+条目键落 idx_categories。
  categories,
}

/// 载荷文件白名单（文件名末段 → 种类）：统一规格「白名单」件。
/// 表外文件整包拒绝——数据路只认这四件，混进别的文件说明包
/// 不是索引数据包（或版本对不上），不许猜着吃。
const Map<String, ActressIndexPayloadKind> actressIndexPayloadWhitelist = {
  'whos_video_catalog.txtgz': ActressIndexPayloadKind.videoCatalog,
  'whos_actress_map.txtgz': ActressIndexPayloadKind.actressMap,
  'jav_code_meta.txtgz': ActressIndexPayloadKind.codeMeta,
  'unified_video_categories.json': ActressIndexPayloadKind.categories,
};

/// 缺了就整包拒绝的核心文件（目录与映射是索引的骨架；元数据
/// 与分类表缺了只在回执里提醒、不拦导入）。
const Set<String> actressIndexCorePayloads = {
  'whos_video_catalog.txtgz',
  'whos_actress_map.txtgz',
};

/// 导入被取消（任务层据此按「已取消」收尾；累积合并幂等，
/// 已合并的部分保留、重导自动补齐）。
class ActressIndexImportCancelled implements Exception {
  const ActressIndexImportCancelled();
}

/// 导入拒绝（白名单/形态/结构问题）：message 是给用户看的
/// 中文原因。
class ActressIndexImportException implements Exception {
  const ActressIndexImportException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 单个文件的合并统计。
class ActressIndexFileStat {
  const ActressIndexFileStat({
    required this.name,
    required this.added,
    required this.updated,
    required this.skipped,
    required this.malformed,
  });

  final String name;
  final int added;
  final int updated;
  final int skipped;

  /// 格式不对被跳过的行数（字段不足/番号为空）。
  final int malformed;
}

/// 索引导入结果：成功带逐文件统计与前后计数对账、回执全文；
/// 失败 error 是中文原因。
class ActressIndexImportOutcome {
  const ActressIndexImportOutcome({
    required this.ok,
    this.error,
    this.files = const [],
    this.before = ActressIndexCounts.zero,
    this.after = ActressIndexCounts.zero,
    this.warnings = const [],
    this.receipt = '',
  });

  final bool ok;
  final String? error;
  final List<ActressIndexFileStat> files;
  final ActressIndexCounts before;
  final ActressIndexCounts after;
  final List<String> warnings;

  /// 回执全文（呈现器摘要优先用它，见 actress_import_presenter）。
  final String receipt;
}

/// 进度回调（阶段 + 已处理行数 + 总行数，任务层映射到
/// ActressImportProgress）。
typedef ActressIndexProgressSink = void Function(
  String phase,
  int done,
  int total,
);

/// 解码一段载荷为文本：.txtgz 按魔数嗅探（1f 8b 才 gunzip，
/// 明文直解——与资产 .txtgz 改名批同一教训：不按后缀猜）；
/// .json 必须是明文 JSON（带 gzip 魔数 = 形态不对，拒绝）。
String decodeActressIndexPayload(String name, List<int> bytes) {
  final isGzip =
      bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b;
  if (name.endsWith('.json')) {
    if (isGzip) {
      throw ActressIndexImportException('数据文件 $name 形态不对（应为明文 JSON）');
    }
    return utf8.decode(bytes, allowMalformed: true);
  }
  final raw = isGzip ? gzip.decode(bytes) : bytes;
  return utf8.decode(raw, allowMalformed: true);
}

/// 索引导入服务（无状态，存储经 [ActressIndexStore] 接缝注入）。
class ActressIndexImportService {
  const ActressIndexImportService();

  /// 导入一批提取出的载荷（登记顺序任意，内部按固定序合并）。
  /// 白名单/核心缺失/形态问题在动库之前整包拒绝（库一字不动）；
  /// 合并中途取消按已合并部分保留收尾（累积幂等）。
  Future<ActressIndexImportOutcome> importPayloads(
    ActressIndexStore store,
    List<({String name, List<int> bytes})> payloads, {
    ActressIndexProgressSink? onProgress,
    bool Function()? isCancelled,
  }) async {
    void checkCancelled() {
      if (isCancelled != null && isCancelled()) {
        throw const ActressIndexImportCancelled();
      }
    }

    // —— 认领与白名单（动库前整包判）——
    final claimed = <String, ({ActressIndexPayloadKind kind, List<int> bytes})>{};
    for (final payload in payloads) {
      final base = payload.name.split('/').last;
      final kind = actressIndexPayloadWhitelist[base];
      if (kind == null) {
        return ActressIndexImportOutcome(
          ok: false,
          error: '索引数据包里有白名单外的文件「$base」，不是现行索引包的'
              '构成，已整包拒绝（索引库未改动）',
        );
      }
      if (claimed.containsKey(base)) {
        return ActressIndexImportOutcome(
          ok: false,
          error: '索引数据包里文件「$base」出现两次，已整包拒绝（索引库未改动）',
        );
      }
      claimed[base] = (kind: kind, bytes: payload.bytes);
    }
    for (final core in actressIndexCorePayloads) {
      if (!claimed.containsKey(core)) {
        return const ActressIndexImportOutcome(
          ok: false,
          error: '索引数据包缺少核心文件（视频目录/演员映射），不是完整的'
              '索引包，已拒绝（索引库未改动）',
        );
      }
    }
    final warnings = <String>[
      for (final name in actressIndexPayloadWhitelist.keys)
        if (!claimed.containsKey(name) && !actressIndexCorePayloads.contains(name))
          '本次包里没有「$name」，该部分索引未更新',
    ];

    // —— 逐文件哈希（复算并落账，作来源凭证）——
    final fileHashes = <String, String>{
      for (final e in claimed.entries)
        e.key: sha256.convert(e.value.bytes).toString(),
    };

    final before = await store.counts();
    final stats = <ActressIndexFileStat>[];
    var mergedAny = false;
    try {
      // 固定合并序：目录 → 映射 → 元数据 → 分类表。
      for (final name in actressIndexPayloadWhitelist.keys) {
        final entry = claimed[name];
        if (entry == null) continue;
        checkCancelled();
        onProgress?.call('正在导入', 0, 0);
        final stat = switch (entry.kind) {
          ActressIndexPayloadKind.videoCatalog => await _mergeVideoCatalog(
              store, name, entry.bytes,
              onProgress: onProgress, isCancelled: isCancelled),
          ActressIndexPayloadKind.actressMap => await _mergeActressMap(
              store, name, entry.bytes,
              onProgress: onProgress, isCancelled: isCancelled),
          ActressIndexPayloadKind.codeMeta => await _mergeCodeMeta(
              store, name, entry.bytes,
              onProgress: onProgress, isCancelled: isCancelled),
          ActressIndexPayloadKind.categories => await _mergeCategories(
              store, name, entry.bytes),
        };
        stats.add(stat);
        mergedAny = true;
      }
    } on ActressIndexImportCancelled {
      // 已合并过文件才刷新基准：保证「基准恒与内容一致」，读时
      // 复算不会把一次半途取消误报成库损坏；零合并则不落基准。
      if (mergedAny) await _writeBaselines(store, fileHashes);
      return const ActressIndexImportOutcome(
        ok: false,
        error: '已取消索引导入（已合并的部分保留，重新导入会自动补齐）',
      );
    } on ActressIndexImportException catch (e) {
      if (mergedAny) await _writeBaselines(store, fileHashes);
      return ActressIndexImportOutcome(ok: false, error: e.message);
    }

    // —— 收尾落账：逐文件哈希 + 整表摘要基准（读时复算的基准）——
    onProgress?.call('正在校验', 0, 0);
    await _writeBaselines(store, fileHashes);

    final after = await store.counts();
    return ActressIndexImportOutcome(
      ok: true,
      files: stats,
      before: before,
      after: after,
      warnings: warnings,
      receipt: _buildReceipt(stats, before, after, warnings),
    );
  }

  /// 落账：逐文件哈希（来源凭证）+ 四表整表摘要基准 + 导入
  /// 时刻。成功收尾与「已合并部分文件后失败/取消」共用——基准
  /// 恒与库内容一致是读时复算成立的前提。
  Future<void> _writeBaselines(
    ActressIndexStore store,
    Map<String, String> fileHashes,
  ) async {
    for (final e in fileHashes.entries) {
      await store.setMeta(actressIndexFileHashMetaKey(e.key), e.value);
    }
    await store.setMeta(
      actressIndexDigestMetaKey('idx_videos'),
      actressIndexTableDigest(await store.videoDigests()),
    );
    final pairKeys = await store.actressPairKeys();
    await store.setMeta(
      actressIndexDigestMetaKey('idx_actress_map'),
      actressIndexTableDigest({
        for (final key in pairKeys) key: actressIndexRowDigest([key]),
      }),
    );
    await store.setMeta(
      actressIndexDigestMetaKey('idx_code_meta'),
      actressIndexTableDigest(await store.codeMetaDigests()),
    );
    await store.setMeta(
      actressIndexDigestMetaKey('idx_categories'),
      actressIndexTableDigest(await store.categoryDigests()),
    );
    await store.setMeta(
      'last_imported_at',
      DateTime.now().toIso8601String(),
    );
  }

  String _buildReceipt(
    List<ActressIndexFileStat> files,
    ActressIndexCounts before,
    ActressIndexCounts after,
    List<String> warnings,
  ) {
    ActressIndexFileStat? statOf(String name) {
      for (final f in files) {
        if (f.name == name) return f;
      }
      return null;
    }

    String seg(String label, ActressIndexFileStat? stat, String tail) {
      if (stat == null) return '';
      return '$label 新增 ${stat.added} / 更新 ${stat.updated} / '
          '跳过 ${stat.skipped}'
          '${stat.malformed > 0 ? ' / 坏行 ${stat.malformed}' : ''}$tail';
    }

    final lines = <String>[
      '索引导入完成：番号 ${before.videos} → ${after.videos} 条 · '
          '演员 ${before.actresses} → ${after.actresses} 位',
      seg('· 视频目录', statOf('whos_video_catalog.txtgz'), ''),
      seg('· 演员映射（配对）', statOf('whos_actress_map.txtgz'), ''),
      seg('· 番号元数据', statOf('jav_code_meta.txtgz'), ''),
      seg('· 站点分类', statOf('unified_video_categories.json'), ''),
      for (final w in warnings) '· $w',
    ];
    return lines.where((l) => l.isNotEmpty).join('\n');
  }

  /// 文本按行切（剥 \r 与空行）。
  List<String> _lines(String text) => [
    for (final raw in text.split('\n'))
      if (raw.trim().isNotEmpty) raw.endsWith('\r') ? raw.substring(0, raw.length - 1) : raw,
  ];

  Future<ActressIndexFileStat> _mergeVideoCatalog(
    ActressIndexStore store,
    String name,
    List<int> bytes, {
    ActressIndexProgressSink? onProgress,
    bool Function()? isCancelled,
  }) async {
    final lines = _lines(decodeActressIndexPayload(name, bytes));
    final existing = await store.videoDigests();
    final upserts = <({String code, String title, String cover, String m3u8})>[];
    var added = 0, updated = 0, skipped = 0, malformed = 0;
    for (var i = 0; i < lines.length; i++) {
      if (i % 5000 == 0) {
        if (isCancelled != null && isCancelled()) {
          throw const ActressIndexImportCancelled();
        }
        onProgress?.call('正在导入', i, lines.length);
      }
      final parts = lines[i].split('||');
      if (parts.length < 4) {
        malformed++;
        continue;
      }
      final code = parts[0].trim();
      if (code.isEmpty) {
        malformed++;
        continue;
      }
      final title = parts[1];
      final cover = parts[2];
      final m3u8 = parts.sublist(3).join('||');
      final digest = actressIndexRowDigest([title, cover, m3u8]);
      final old = existing[code];
      if (old == null) {
        added++;
        upserts.add((code: code, title: title, cover: cover, m3u8: m3u8));
        existing[code] = digest;
      } else if (old == digest) {
        skipped++;
      } else {
        updated++;
        upserts.add((code: code, title: title, cover: cover, m3u8: m3u8));
        existing[code] = digest;
      }
    }
    await store.upsertVideos(upserts);
    return ActressIndexFileStat(
      name: name,
      added: added,
      updated: updated,
      skipped: skipped,
      malformed: malformed,
    );
  }

  Future<ActressIndexFileStat> _mergeActressMap(
    ActressIndexStore store,
    String name,
    List<int> bytes, {
    ActressIndexProgressSink? onProgress,
    bool Function()? isCancelled,
  }) async {
    final lines = _lines(decodeActressIndexPayload(name, bytes));
    final existing = await store.actressPairKeys();
    final inserts = <({String code, String actress})>[];
    var added = 0, skipped = 0, malformed = 0;
    for (var i = 0; i < lines.length; i++) {
      if (i % 5000 == 0) {
        if (isCancelled != null && isCancelled()) {
          throw const ActressIndexImportCancelled();
        }
        onProgress?.call('正在导入', i, lines.length);
      }
      final parts = lines[i].split('||');
      if (parts.length < 2) {
        malformed++;
        continue;
      }
      final code = parts[0].trim();
      if (code.isEmpty) {
        malformed++;
        continue;
      }
      var lineHasPair = false;
      for (final rawName in parts[1].split(';')) {
        final actress = rawName.trim();
        if (actress.isEmpty) continue;
        lineHasPair = true;
        final key = '$code\x00$actress';
        if (existing.contains(key)) {
          skipped++;
        } else {
          added++;
          existing.add(key);
          inserts.add((code: code, actress: actress));
        }
      }
      if (!lineHasPair) malformed++;
    }
    await store.insertPairs(inserts);
    // 配对只有追加/跳过（累积口径不删旧配对），updated 恒 0。
    return ActressIndexFileStat(
      name: name,
      added: added,
      updated: 0,
      skipped: skipped,
      malformed: malformed,
    );
  }

  Future<ActressIndexFileStat> _mergeCodeMeta(
    ActressIndexStore store,
    String name,
    List<int> bytes, {
    ActressIndexProgressSink? onProgress,
    bool Function()? isCancelled,
  }) async {
    final lines = _lines(decodeActressIndexPayload(name, bytes));
    final existing = await store.codeMetaDigests();
    final upserts = <({String code, String raw})>[];
    var added = 0, updated = 0, skipped = 0, malformed = 0;
    for (var i = 0; i < lines.length; i++) {
      if (i % 5000 == 0) {
        if (isCancelled != null && isCancelled()) {
          throw const ActressIndexImportCancelled();
        }
        onProgress?.call('正在导入', i, lines.length);
      }
      final line = lines[i];
      final sep = line.indexOf('||');
      final code = (sep < 0 ? line : line.substring(0, sep)).trim();
      if (code.isEmpty) {
        malformed++;
        continue;
      }
      final digest = actressIndexRowDigest([line]);
      final old = existing[code];
      if (old == null) {
        added++;
        upserts.add((code: code, raw: line));
        existing[code] = digest;
      } else if (old == digest) {
        skipped++;
      } else {
        updated++;
        upserts.add((code: code, raw: line));
        existing[code] = digest;
      }
    }
    await store.upsertCodeMeta(upserts);
    return ActressIndexFileStat(
      name: name,
      added: added,
      updated: updated,
      skipped: skipped,
      malformed: malformed,
    );
  }

  Future<ActressIndexFileStat> _mergeCategories(
    ActressIndexStore store,
    String name,
    List<int> bytes,
  ) async {
    final text = decodeActressIndexPayload(name, bytes);
    final decoded = JsonUtils.parse(text);
    if (decoded is! Map) {
      throw ActressIndexImportException('数据文件 $name 结构不对（不是分类表），已拒绝');
    }
    final entries = <({String key, String payload})>[];
    for (final section in const ['categories', 'tags']) {
      final map = decoded[section];
      if (map is! Map) continue;
      for (final e in map.entries) {
        entries.add((
          key: '$section:${e.key}',
          payload: JsonUtils.encode(e.value),
        ));
      }
    }
    if (entries.isEmpty) {
      throw ActressIndexImportException('数据文件 $name 里没有分类条目，已拒绝');
    }
    final existing = await store.categoryDigests();
    final upserts = <({String key, String payload})>[];
    var added = 0, updated = 0, skipped = 0;
    for (final entry in entries) {
      final digest = actressIndexRowDigest([entry.payload]);
      final old = existing[entry.key];
      if (old == null) {
        added++;
        upserts.add(entry);
      } else if (old == digest) {
        skipped++;
      } else {
        updated++;
        upserts.add(entry);
      }
    }
    await store.upsertCategories(upserts);
    return ActressIndexFileStat(
      name: name,
      added: added,
      updated: updated,
      skipped: skipped,
      malformed: 0,
    );
  }
}
