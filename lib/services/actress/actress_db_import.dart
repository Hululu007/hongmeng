import 'dart:async';
import 'dart:io';

import 'package:sqflite/sqflite.dart';

import 'actress_db_indexes.dart';
import 'actress_derived_tables.dart';
import 'actress_db_kind.dart';
import 'actress_library_db.dart';
import 'actress_models.dart';
import 'actress_sql_import.dart';

/// 演员库导入层（多源合映规格单第八节）：统一入口按内容认库分路——
/// 二进制 .db/.db.gz 走直导（流式解压落临时文件 → 只读校验 →
/// 换库），SQL 文本走回放导入（actress_sql_import.dart），站点
/// 库/磁力库/认不出的文件当场给中文原因。无版本门：收不收只看
/// 结构完整性（必备四表齐 + 作品数 > 0 + 播放地址数 > 0）。
/// 校验不过/取消/出错都在换库之前停下：原库一字不动、临时
/// 文件删掉。库只读消费——本层是全模块唯一写槽文件的路径，
/// 且只写「换库」这一种写。

/// 文件不完整/已损坏时的统一用户话术（预检拒收、导入中途格式
/// 异常共用这一句）：是下载没下完最常见，让用户删掉重下，别
/// 对着坏文件反复重试。
const actressDbFileDamagedMessage =
    '文件不完整或已损坏，多半是下载没下完。请删掉这个文件、重新下载一份再导（原数据库没有改动）';

/// 导入进度：阶段 + 已执行语句数 + 已读字节 + 文件总字节。
class ActressImportProgress {
  const ActressImportProgress({
    required this.phase,
    this.statements = 0,
    this.bytesRead = 0,
    this.totalBytes = 0,
  });

  /// 阶段：正在识别 / 正在导入 / 正在归一化 / 正在校验 / 正在换库。
  final String phase;
  final int statements;
  final int bytesRead;
  final int totalBytes;

  /// 0..1：按已读字节算的进度（识别阶段无语句数时也走得动）。
  double get fraction =>
      totalBytes <= 0 ? 0 : (bytesRead / totalBytes).clamp(0, 1);
}

/// 导入结果：成功时带验收数；失败时 [error] 非空、原库不动。
class ActressImportResult {
  const ActressImportResult({
    required this.ok,
    this.error,
    this.videos = 0,
    this.actresses = 0,
    this.playUrls = 0,
    this.covers = 0,
    this.avatars = 0,
    this.skipped = 0,
    this.warnings = const [],
    this.slimLibrary = false,
    this.receipt,
  });

  final bool ok;

  /// 失败原因（成功时为空）。取消也走这里。
  final String? error;

  /// 作品数（videos 表行数）。
  final int videos;

  /// 人数（actresses 表行数）。
  final int actresses;

  /// 播放地址行数（video_play_urls 表行数）。
  final int playUrls;

  /// 有封面的作品数（pic_url 非空）。
  final int covers;

  /// 有头像的人数（avatar 非空）。
  final int avatars;

  /// 归一化时跳过的行数（没有播放地址的行，不进库）。
  final int skipped;

  /// 非致命提醒（例如封面/头像数为 0 时写在这里，不拦导入）。
  final List<String> warnings;

  /// 导入的是瘦身库（界面提示用）。
  final bool slimLibrary;

  /// 回执全文（可选，索引数据包导入用）：非空时呈现器摘要优先
  /// 用它（索引导入的验收口径是逐文件三态统计＋前后计数对账，
  /// 塞不进作品/演员/播放地址的固定摘要式）。数据库导入不填。
  final String? receipt;
}

/// 取消导入：导入链检查 isCancelled 时抛这个，调用方按「已取消，
/// 数据库未改动」收尾。
class ActressImportCancelled implements Exception {}

/// 导入执行器：真正往库里写/查 SQL 的那一层。生产用 sqflite，
/// 测试用假实现（不碰真 sqlite，flutter test 里 sqflite 跑不起来）。
abstract class SqlImportExecutor {
  /// 执行一条非 INSERT 语句（建表、建索引、PRAGMA）。
  Future<void> execute(String sql);

  /// 一批 INSERT（一个事务内执行完）。
  Future<void> executeBatch(List<String> statements);

  /// 查若干行（校验/归一化用）。
  Future<List<Map<String, Object?>>> query(String sql);

  Future<void> close();
}

/// sqflite 实现：批处理走 Batch，一次通道调用交一整批。
class SqfliteImportExecutor implements SqlImportExecutor {
  SqfliteImportExecutor(this._db);

  final Database _db;

  @override
  Future<void> execute(String sql) => _db.execute(sql);

  @override
  Future<void> executeBatch(List<String> statements) async {
    final batch = _db.batch();
    for (final statement in statements) {
      batch.execute(statement);
    }
    await batch.commit(noResult: true);
  }

  @override
  Future<List<Map<String, Object?>>> query(String sql) => _db.rawQuery(sql);

  @override
  Future<void> close() => _db.close();
}

/// 女优库必备四表（缺一不是女优库）。
const actressRequiredTables = {
  'videos',
  'actresses',
  'video_actress',
  'video_play_urls',
};

/// 结构校验（直导与 SQL 导入共用）：四张必备表都在、作品与
/// 播放地址都大于 0。人数可为 0（只在结果里警告、不拦：没演员
/// 信息的库作品仍可通过分类看）。失败抛 StateError（中文原因，
/// 调用方按「原库不动」收尾）。
Future<({ActressCounts counts, int covers, int avatars})>
validateActressLibrary(SqlImportExecutor executor) async {
  final tableRows = await executor.query(
    "SELECT name FROM sqlite_master WHERE type='table'",
  );
  final tables = {for (final row in tableRows) '${row['name']}'};
  final missing = actressRequiredTables.difference(tables);
  if (missing.isNotEmpty) {
    throw StateError('缺表：${missing.join('、')}，不是女优库');
  }
  Future<int> count(String sql) async {
    final rows = await executor.query(sql);
    if (rows.isEmpty) return 0;
    return (rows.first.values.first as num?)?.toInt() ?? 0;
  }

  final videos = await count('SELECT COUNT(*) FROM videos');
  final actresses = await count('SELECT COUNT(*) FROM actresses');
  final playUrls = await count('SELECT COUNT(*) FROM video_play_urls');
  final covers = await count(
    "SELECT COUNT(*) FROM videos WHERE pic_url IS NOT NULL AND pic_url <> ''",
  );
  final avatars = await count(
    "SELECT COUNT(*) FROM actresses WHERE avatar IS NOT NULL AND avatar <> ''",
  );
  if (videos == 0) throw StateError('导入的库里没有作品');
  if (playUrls == 0) throw StateError('导入的库里没有播放地址');
  return (
    counts: ActressCounts(
      videos: videos,
      actresses: actresses,
      playUrls: playUrls,
    ),
    covers: covers,
    avatars: avatars,
  );
}

/// 校验后的收尾警告（封面/头像/演员为 0 只提醒不拦）。
List<String> actressImportWarnings({
  required int covers,
  required int avatars,
  required int actresses,
  int skipped = 0,
}) {
  final warnings = <String>[];
  if (covers == 0) warnings.add('导入的库里没有封面');
  if (avatars == 0) warnings.add('导入的库里没有头像');
  if (actresses == 0) warnings.add('导入的库里没有演员信息');
  if (skipped > 0) warnings.add('跳过 $skipped 行（没有播放地址）');
  return warnings;
}

/// 换库（直导与 SQL 导入共用，原子化）：现库先改名成 .bak、临
/// 时库再改名就位——全程改名不拷贝（950MB 级整份拷贝慢且额外
/// 占盘，拷贝途中进程被杀还会留下半份 .bak）。换库失败时现库
/// 还在就不用动、现库没了就从 .bak 改名恢复。返回 null = 成功，
/// 非空 = 中文失败原因。
Future<String?> swapActressDbFile({
  required String tempPath,
  required String dbPath,
  required Future<void> Function() closeDatabase,
}) async {
  try {
    await closeDatabase();
  } catch (_) {
    // 关连接失败不拦换库（文件改名才是关键一步）。
  }
  final liveFile = File(dbPath);
  final bakFile = File('$dbPath.bak');
  final tempFile = File(tempPath);
  final liveExists = await liveFile.exists();
  try {
    if (liveExists) {
      if (await bakFile.exists()) await bakFile.delete();
      await liveFile.rename(bakFile.path);
    }
    await tempFile.rename(dbPath);
    return null;
  } catch (e) {
    if (!await liveFile.exists() && liveExists) {
      try {
        await bakFile.rename(dbPath);
      } catch (_) {}
    }
    return '换库失败：$e（已恢复原库）';
  }
}

/// 二进制库直导：流式解压/拷贝到临时文件（不整本进内存）→
/// SQLite 魔数复检 → 只读打开校验 → 换库。
Future<ActressImportResult> importActressDbBinary({
  required String sourcePath,
  required String dbPath,
  required Future<void> Function() closeDatabase,
  required void Function(ActressImportProgress) onProgress,
  bool Function()? isCancelled,
}) async {
  final source = File(sourcePath);
  final totalBytes = await source.length();
  final tempPath = '$dbPath.importing';
  final tempFile = File(tempPath);
  try {
    if (await tempFile.exists()) await tempFile.delete();
  } catch (_) {
    return const ActressImportResult(
      ok: false,
      error: '临时库文件删不掉，请先确认没有别的导入在跑',
    );
  }
  void checkCancelled() {
    if (isCancelled != null && isCancelled()) {
      throw ActressImportCancelled();
    }
  }

  try {
    // gzip 按内容魔数认（不信后缀）。
    final raf = await source.open();
    final head2 = await raf.read(2);
    await raf.close();
    final isGz = head2.length >= 2 && head2[0] == 0x1f && head2[1] == 0x8b;
    var readBytes = 0;
    Stream<List<int>> stream = source.openRead().map((chunk) {
      readBytes += chunk.length;
      return chunk;
    });
    if (isGz) stream = stream.transform(gzip.decoder);
    final sink = tempFile.openWrite();
    try {
      await for (final chunk in stream) {
        checkCancelled();
        sink.add(chunk);
        onProgress(
          ActressImportProgress(
            phase: '正在导入',
            bytesRead: readBytes,
            totalBytes: totalBytes,
          ),
        );
      }
    } finally {
      await sink.close();
    }
    checkCancelled();
    // 魔数复检：解压出来不是 SQLite 本体 = 文件坏了/认错了。
    final headRaf = await tempFile.open();
    final head = await headRaf.read(16);
    await headRaf.close();
    if (!startsWithSqliteMagic(head)) {
      return const ActressImportResult(
        ok: false,
        error: actressDbFileDamagedMessage,
      );
    }
    onProgress(
      ActressImportProgress(
        phase: '正在校验',
        bytesRead: totalBytes,
        totalBytes: totalBytes,
      ),
    );
    final db = await openDatabase(
      tempPath,
      readOnly: true,
      singleInstance: false,
    );
    final executor = SqfliteImportExecutor(db);
    final validated = await validateActressLibrary(executor);
    await executor.close();
    // 索引补建（DB 优化批）：临时库已校验过、换库后即自有
    // 副本，在此把索引地板补齐（源文件自带什么不定）；失败
    // 不挡导入（降级无索引、查询口径不变），结果只记不用拦。
    await ensureActressPerfIndexesOnFile(tempPath);
    // 派生表补建（分类点击性能批）：瘦身库的标签成员/计数
    // 与演员×分类计数派生表在此一并建好（完整库不适用、自
    // 动跳过）；失败同样不挡导入（查询层降级原口径）。
    await ensureActressDerivedTablesOnFile(tempPath);
    onProgress(
      ActressImportProgress(
        phase: '正在换库',
        bytesRead: totalBytes,
        totalBytes: totalBytes,
      ),
    );
    final swapError = await swapActressDbFile(
      tempPath: tempPath,
      dbPath: dbPath,
      closeDatabase: closeDatabase,
    );
    if (swapError != null) {
      return ActressImportResult(ok: false, error: swapError);
    }
    return ActressImportResult(
      ok: true,
      videos: validated.counts.videos,
      actresses: validated.counts.actresses,
      playUrls: validated.counts.playUrls,
      covers: validated.covers,
      avatars: validated.avatars,
      warnings: actressImportWarnings(
        covers: validated.covers,
        avatars: validated.avatars,
        actresses: validated.counts.actresses,
      ),
    );
  } on ActressImportCancelled {
    return const ActressImportResult(ok: false, error: '已取消，数据库未改动');
  } on StateError catch (e) {
    return ActressImportResult(ok: false, error: e.message);
  } catch (_) {
    return const ActressImportResult(
      ok: false,
      error: actressDbFileDamagedMessage,
    );
  } finally {
    try {
      if (await tempFile.exists()) await tempFile.delete();
    } catch (_) {}
  }
}

/// 演员库导入统一门面：认库分路 + 落槽 + 换库后通知读层重读。
class ActressDbImportService {
  const ActressDbImportService();

  Future<ActressImportResult> importFile({
    required String sourcePath,
    required void Function(ActressImportProgress) onProgress,
    bool Function()? isCancelled,
  }) async {
    final file = File(sourcePath);
    if (!await file.exists() || await file.length() == 0) {
      return const ActressImportResult(
        ok: false,
        error: '选中的文件不存在或为空',
      );
    }
    final totalBytes = await file.length();
    final ActressDbFileKindDetail detail;
    try {
      detail = await detectActressDbFileKindDetail(
        sourcePath,
        onProgress: (fraction) => onProgress(
          ActressImportProgress(
            phase: '正在识别',
            bytesRead: (fraction * totalBytes).round(),
            totalBytes: totalBytes,
          ),
        ),
      );
    } catch (_) {
      return const ActressImportResult(
        ok: false,
        error: actressDbFileDamagedMessage,
      );
    }
    final dbPath = await ActressLibraryDb.instance.slotPath();
    final ActressImportResult result;
    switch (detail.kind) {
      case ActressDbFileKind.actressDb:
        result = await importActressDbBinary(
          sourcePath: sourcePath,
          dbPath: dbPath,
          closeDatabase: () => ActressLibraryDb.instance.close(),
          onProgress: onProgress,
          isCancelled: isCancelled,
        );
      case ActressDbFileKind.actress:
        result = await ActressSqlImporter().importFile(
          sqlPath: sourcePath,
          dbPath: dbPath,
          closeDatabase: () => ActressLibraryDb.instance.close(),
          onProgress: onProgress,
          isCancelled: isCancelled,
        );
      case ActressDbFileKind.station:
        return const ActressImportResult(
          ok: false,
          error: '这是站点库文件，站点请通过插件包（.exe）安装，不能当演员库导入',
        );
      case ActressDbFileKind.magnet:
        return const ActressImportResult(
          ok: false,
          error: '这是磁力库，多源合映暂不支持磁力库导入；演员库请导入女优库的 .sql / .db 文件',
        );
      case ActressDbFileKind.unknown:
        return const ActressImportResult(
          ok: false,
          error: '认不出这个文件：不是演员库数据库（只认女优库的 .sql / .sql.gz / .db / .db.gz）',
        );
    }
    if (result.ok) {
      await ActressLibraryDb.instance.reload();
      if (detail.slimLibrary && !result.slimLibrary) {
        return ActressImportResult(
          ok: true,
          videos: result.videos,
          actresses: result.actresses,
          playUrls: result.playUrls,
          covers: result.covers,
          avatars: result.avatars,
          skipped: result.skipped,
          warnings: result.warnings,
          slimLibrary: true,
        );
      }
    }
    return result;
  }
}
