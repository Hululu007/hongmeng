import 'dart:async';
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
/// 只给小载荷（分类表 JSON）与外部/测试用；三个 .txtgz 大文件
/// 的合并走 [_actressIndexLineStream] 流式读行，不再整串解码。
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

/// 流式合并的块长（行）：每攒满一块就「分块查摘要 → 比对 →
/// 落库 → 让行」，内存上界只与块长成正比、与文件总行数无关。
const int _mergeChunkLines = 1000;

/// 解压管道的源切片长（字节）：按片喂解码器，进度按已消费的
/// 源字节报（解压后总行数事先未知，字节口径与呈现层的
/// bytesRead/totalBytes 正好同义）。
const int _decodeSliceBytes = 256 * 1024;

/// 把一段 .txtgz 载荷变成行流：魔数嗅探决定是否过 gzip 解码，
/// 再经 UTF-8 解码（容错）与行切分，全程流式——解压字节、解码
/// 全串、切分行表不再三份同驻（旧实现三份同驻是 93MB 目录文件
/// 在真机导入时把进程压垮的主因，2026-12-04 闪退加固）。
/// [onConsumed] 按已消费的源（压缩）字节回调，作进度口径。
Stream<String> _actressIndexLineStream(
  List<int> bytes, {
  void Function(int consumed)? onConsumed,
}) {
  final isGzip =
      bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b;
  Stream<List<int>> source() async* {
    var offset = 0;
    while (offset < bytes.length) {
      var end = offset + _decodeSliceBytes;
      if (end > bytes.length) end = bytes.length;
      final slice = bytes.sublist(offset, end);
      offset = end;
      onConsumed?.call(offset);
      yield slice;
    }
  }

  Stream<List<int>> decoded = source();
  if (isGzip) decoded = decoded.transform(gzip.decoder);
  return decoded
      .transform(const Utf8Codec(allowMalformed: true).decoder)
      .transform(const LineSplitter());
}

/// 行流读取失败（解压/解码坏包）转中文拒绝：流里冒出的原生
/// 异常一律收成这一句，不许把英文异常原文漏给界面。
ActressIndexImportException _payloadReadFailure(String name) =>
    ActressIndexImportException(
      '数据文件 $name 读取失败（解压或解码出错），多半是这个数据包'
      '下载不完整，请删掉后重新下载再装（索引库未改动的部分不受影响）',
    );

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
    // 逐个算、每个之间让行一次：整包 34MB 的 sha256 连算是一段
    // 无让行的同步重活，与解码同属「主线程长阻塞」防线。
    final fileHashes = <String, String>{};
    for (final e in claimed.entries) {
      fileHashes[e.key] = sha256.convert(e.value.bytes).toString();
      await Future<void>.delayed(Duration.zero);
    }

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
              store, name, entry.bytes,
              onProgress: onProgress, isCancelled: isCancelled),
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
    } catch (_) {
      // 未预期异常（存储层/系统层，如空间不足、数据库忙）：一律
      // 收成中文收尾，绝不让英文异常原文漏到界面、更不许冒泡
      // 成闪退。已合并部分先尽力把基准对齐（对齐失败也不再抛）。
      if (mergedAny) {
        try {
          await _writeBaselines(store, fileHashes);
        } catch (_) {}
      }
      return const ActressIndexImportOutcome(
        ok: false,
        error: '导入时出了问题（可能是手机存储空间不足或系统繁忙），'
            '已经导入的部分保留着，重新导入会接着补齐，索引不会被弄坏',
      );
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
  /// 恒与库内容一致是读时复算成立的前提。整表摘要走流式口径
  /// （actressIndexStreamingTableDigest），不再整表物化。
  Future<void> _writeBaselines(
    ActressIndexStore store,
    Map<String, String> fileHashes,
  ) async {
    for (final e in fileHashes.entries) {
      await store.setMeta(actressIndexFileHashMetaKey(e.key), e.value);
    }
    await store.setMeta(
      actressIndexDigestMetaKey('idx_videos'),
      await actressIndexStreamingTableDigest(store.videoDigestEntries()),
    );
    await store.setMeta(
      actressIndexDigestMetaKey('idx_actress_map'),
      await actressIndexStreamingTableDigest(store.pairDigestEntries()),
    );
    await store.setMeta(
      actressIndexDigestMetaKey('idx_code_meta'),
      await actressIndexStreamingTableDigest(store.codeMetaDigestEntries()),
    );
    await store.setMeta(
      actressIndexDigestMetaKey('idx_categories'),
      await actressIndexStreamingTableDigest(store.categoryDigestEntries()),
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

  /// 块边界公共收尾：查取消 → 报进度 → 让行（把主线程还给
  /// 界面一拍）。流式合并每块必经此处——旧实现整文件解析全程
  /// 无让行点，是「导入中界面冻死、被系统当无响应杀掉」的
  /// 结构性成因之一。
  Future<void> _chunkBoundary(
    ActressIndexProgressSink? onProgress,
    bool Function()? isCancelled,
    int done,
    int total,
  ) async {
    if (isCancelled != null && isCancelled()) {
      throw const ActressIndexImportCancelled();
    }
    onProgress?.call('正在导入', done, total);
    await Future<void>.delayed(Duration.zero);
  }

  Future<ActressIndexFileStat> _mergeVideoCatalog(
    ActressIndexStore store,
    String name,
    List<int> bytes, {
    ActressIndexProgressSink? onProgress,
    bool Function()? isCancelled,
  }) async {
    var added = 0, updated = 0, skipped = 0, malformed = 0;
    var consumed = 0;
    var chunk =
        <({String code, String title, String cover, String m3u8, String digest})>[];

    Future<void> flush() async {
      if (chunk.isEmpty) return;
      final rows = chunk;
      chunk = [];
      final existing = await store.videoDigestsFor([
        for (final row in rows) row.code,
      ]);
      final upserts = <({String code, String title, String cover, String m3u8})>[];
      for (final row in rows) {
        final old = existing[row.code];
        if (old == null) {
          added++;
          upserts.add((
            code: row.code,
            title: row.title,
            cover: row.cover,
            m3u8: row.m3u8,
          ));
          existing[row.code] = row.digest;
        } else if (old == row.digest) {
          skipped++;
        } else {
          updated++;
          upserts.add((
            code: row.code,
            title: row.title,
            cover: row.cover,
            m3u8: row.m3u8,
          ));
          existing[row.code] = row.digest;
        }
      }
      if (upserts.isNotEmpty) await store.upsertVideos(upserts);
    }

    try {
      await for (final line in _actressIndexLineStream(
        bytes,
        onConsumed: (c) => consumed = c,
      )) {
        if (line.trim().isEmpty) continue;
        final parts = line.split('||');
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
        chunk.add((
          code: code,
          title: title,
          cover: cover,
          m3u8: m3u8,
          digest: actressIndexRowDigest([title, cover, m3u8]),
        ));
        if (chunk.length >= _mergeChunkLines) {
          await flush();
          await _chunkBoundary(onProgress, isCancelled, consumed, bytes.length);
        }
      }
    } catch (e) {
      // 只把解压/解码类错误（IO/格式）收成中文坏包提示；存储层
      // 等其它异常原样上抛，归服务层统一中文兜底，不许误译。
      if (e is IOException || e is FormatException) {
        throw _payloadReadFailure(name);
      }
      rethrow;
    }
    await flush();
    onProgress?.call('正在导入', bytes.length, bytes.length);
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
    var added = 0, skipped = 0, malformed = 0;
    var consumed = 0;
    var chunk = <({String code, String actress})>[];

    Future<void> flush() async {
      if (chunk.isEmpty) return;
      final rows = chunk;
      chunk = [];
      final existing = await store.pairKeysForCodes([
        for (final row in rows) row.code,
      ]);
      final inserts = <({String code, String actress})>[];
      for (final row in rows) {
        final key = '${row.code}\x00${row.actress}';
        if (existing.contains(key)) {
          skipped++;
        } else {
          added++;
          existing.add(key);
          inserts.add(row);
        }
      }
      if (inserts.isNotEmpty) await store.insertPairs(inserts);
    }

    try {
      await for (final line in _actressIndexLineStream(
        bytes,
        onConsumed: (c) => consumed = c,
      )) {
        if (line.trim().isEmpty) continue;
        final parts = line.split('||');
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
          chunk.add((code: code, actress: actress));
        }
        if (!lineHasPair) malformed++;
        if (chunk.length >= _mergeChunkLines) {
          await flush();
          await _chunkBoundary(onProgress, isCancelled, consumed, bytes.length);
        }
      }
    } catch (e) {
      // 只把解压/解码类错误（IO/格式）收成中文坏包提示；存储层
      // 等其它异常原样上抛，归服务层统一中文兜底，不许误译。
      if (e is IOException || e is FormatException) {
        throw _payloadReadFailure(name);
      }
      rethrow;
    }
    await flush();
    onProgress?.call('正在导入', bytes.length, bytes.length);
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
    var added = 0, updated = 0, skipped = 0, malformed = 0;
    var consumed = 0;
    var chunk = <({String code, String raw, String digest})>[];

    Future<void> flush() async {
      if (chunk.isEmpty) return;
      final rows = chunk;
      chunk = [];
      final existing = await store.codeMetaDigestsFor([
        for (final row in rows) row.code,
      ]);
      final upserts = <({String code, String raw})>[];
      for (final row in rows) {
        final old = existing[row.code];
        if (old == null) {
          added++;
          upserts.add((code: row.code, raw: row.raw));
          existing[row.code] = row.digest;
        } else if (old == row.digest) {
          skipped++;
        } else {
          updated++;
          upserts.add((code: row.code, raw: row.raw));
          existing[row.code] = row.digest;
        }
      }
      if (upserts.isNotEmpty) await store.upsertCodeMeta(upserts);
    }

    try {
      await for (final line in _actressIndexLineStream(
        bytes,
        onConsumed: (c) => consumed = c,
      )) {
        if (line.trim().isEmpty) continue;
        final sep = line.indexOf('||');
        final code = (sep < 0 ? line : line.substring(0, sep)).trim();
        if (code.isEmpty) {
          malformed++;
          continue;
        }
        chunk.add((
          code: code,
          raw: line,
          digest: actressIndexRowDigest([line]),
        ));
        if (chunk.length >= _mergeChunkLines) {
          await flush();
          await _chunkBoundary(onProgress, isCancelled, consumed, bytes.length);
        }
      }
    } catch (e) {
      // 只把解压/解码类错误（IO/格式）收成中文坏包提示；存储层
      // 等其它异常原样上抛，归服务层统一中文兜底，不许误译。
      if (e is IOException || e is FormatException) {
        throw _payloadReadFailure(name);
      }
      rethrow;
    }
    await flush();
    onProgress?.call('正在导入', bytes.length, bytes.length);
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
    List<int> bytes, {
    ActressIndexProgressSink? onProgress,
    bool Function()? isCancelled,
  }) async {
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
    var added = 0, updated = 0, skipped = 0;
    for (var start = 0; start < entries.length; start += _mergeChunkLines) {
      var end = start + _mergeChunkLines;
      if (end > entries.length) end = entries.length;
      final slice = entries.sublist(start, end);
      final existing = await store.categoryDigestsFor([
        for (final entry in slice) entry.key,
      ]);
      final upserts = <({String key, String payload})>[];
      for (final entry in slice) {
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
      if (upserts.isNotEmpty) await store.upsertCategories(upserts);
      await _chunkBoundary(onProgress, isCancelled, end, entries.length);
    }
    return ActressIndexFileStat(
      name: name,
      added: added,
      updated: updated,
      skipped: skipped,
      malformed: 0,
    );
  }
}
