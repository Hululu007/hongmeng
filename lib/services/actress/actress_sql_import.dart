import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:sqflite/sqflite.dart';

import 'actress_byte_lines.dart';
import 'actress_db_import.dart';
import 'actress_db_indexes.dart';
import 'actress_derived_tables.dart';
import 'actress_generic_db.dart';
import 'actress_library_version.dart';

/// 女优库 .sql 导入器（多源合映规格单第八节，自凡人同名文件移植）：
/// 流式读 SQL（整文件不进内存）→ 临时库分批执行（每批 INSERT
/// 一个事务：条数上限 2000、字节上限 512KB，先到先 flush）→
/// 字段归一化（标准库直接过；瘦身库认标记不重建；字段不一样
/// 的库按字段名宽容映射建成标准表）→ 校验（必备四表 + 作品/
/// 播放地址大于 0）→ 关主库连接 → 换库（改名顶替，见
/// swapActressDbFile）。数据库版本门已全拆：schema_meta 的版本
/// 字段缺失或写任意值都不拒收，导入只剩结构校验。校验不过/
/// 取消/执行出错都在换库之前停下：原库一字不动，临时文件删掉。
///
/// 与凡人的差异（有意，报告登记）：不建导入期名册汇总表——
/// 多源合映读层名单走读时按名字聚合查询（actress_library_db），
/// 口径一致、省一份导入期全量聚合。

/// SQL 文本行流：字节层切行（byteLines）+ 首行 BOM 剥离。
Stream<String> _sqlTextLines(Stream<List<int>> bytes) async* {
  var first = true;
  await for (final line in byteLines(bytes)) {
    if (first) {
      first = false;
      if (line.startsWith('\uFEFF')) {
        yield line.substring(1);
        continue;
      }
    }
    yield line;
  }
}

/// SQL 语句切分器：流式喂行，按分号切语句。
///
/// 只认单引号字符串里的分号（`'a;b'` 不切、`''` 是转义不是串
/// 尾），跨行字符串也认（vod_content 里有换行时一条 INSERT 占
/// 多行）。`--` 行注释只在字符串外面才算（标题里就有 `--`，整
/// 行 indexOf 截断会把字符串拦腰截掉）：逐字扫描判定。sqlite3
/// .dump 的输出就是这个格式。
class SqlStatementSplitter {
  final _buffer = StringBuffer();
  var _inString = false;

  /// 喂一行（不带换行符），返回这一行里切完的语句（0 条或多条）。
  List<String> addLine(String line) {
    final out = <String>[];
    var i = 0;
    while (i < line.length) {
      final c = line[i];
      if (_inString) {
        if (c == "'") {
          if (i + 1 < line.length && line[i + 1] == "'") {
            _buffer.write("''");
            i += 2;
            continue;
          }
          _inString = false;
        }
        _buffer.write(c);
        i++;
        continue;
      }
      // 行注释：不在字符串里时 `--` 后面整行不要。
      if (c == '-' && i + 1 < line.length && line[i + 1] == '-') {
        break;
      }
      if (c == "'") {
        _inString = true;
        _buffer.write(c);
        i++;
        continue;
      }
      if (c == ';') {
        _buffer.write(c);
        final statement = _buffer.toString().trim();
        _buffer.clear();
        if (statement.isNotEmpty) out.add(statement);
        i++;
        continue;
      }
      _buffer.write(c);
      i++;
    }
    // 行尾：字符串没闭合就是跨行字符串，补个换行留着。
    if (_inString) _buffer.write('\n');
    return out;
  }

  /// 流结束时收尾：残留的未闭合内容（正常 .dump 不应有）原样吐出。
  String? flush() {
    final rest = _buffer.toString().trim();
    _buffer.clear();
    _inString = false;
    return rest.isEmpty ? null : rest;
  }
}

/// 女优库 .sql 导入器。
class ActressSqlImporter {
  ActressSqlImporter({
    this.batchSize = 2000,
    this.batchByteLimit = 512 * 1024,
    Future<SqlImportExecutor> Function(String tempPath)? executorFactory,
  }) : _executorFactory =
           executorFactory ??
           ((tempPath) async {
             final db = await openDatabase(
               tempPath,
               singleInstance: false,
             );
             return SqfliteImportExecutor(db);
           });

  /// 每批 INSERT 条数上限：2000 条一个事务，失败只丢一批、进度可续报。
  final int batchSize;

  /// 每批 INSERT 的 SQL 文本字节上限（默认 512KB）：累计字节数
  /// 达到上限就提前 flush，避免少数超大语句把单次通道调用撑爆。
  final int batchByteLimit;

  final Future<SqlImportExecutor> Function(String tempPath) _executorFactory;

  static const _requiredTables = actressRequiredTables;

  /// 导入一个 .sql / .sql.gz 文件，成功就顶替 [dbPath] 的主库。
  /// [closeDatabase] 只在校验通过、准备换库时才调。
  Future<ActressImportResult> importFile({
    required String sqlPath,
    required String dbPath,
    required Future<void> Function() closeDatabase,
    required void Function(ActressImportProgress) onProgress,
    bool Function()? isCancelled,
  }) async {
    final sqlFile = File(sqlPath);
    if (dbPath.isEmpty) {
      return const ActressImportResult(ok: false, error: '没有可替换的数据库路径');
    }
    if (!await sqlFile.exists() || await sqlFile.length() == 0) {
      return const ActressImportResult(
        ok: false,
        error: '选中的文件不存在或为空',
      );
    }
    final totalBytes = await sqlFile.length();
    // gzip 按内容魔数认（不信后缀）。
    final raf = await sqlFile.open();
    final head2 = await raf.read(2);
    await raf.close();
    final isGz = head2.length >= 2 && head2[0] == 0x1f && head2[1] == 0x8b;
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

    SqlImportExecutor? executor;
    try {
      executor = await _executorFactory(tempPath);
      // .dump 开头自带 PRAGMA foreign_keys=OFF；这里再关一次，
      // 导入中途外键不拦批量写。导入期关掉落盘同步（连接级设
      // 置、不写进库文件、只作用于临时库的导入连接）。
      await executor.execute('PRAGMA foreign_keys=OFF');
      await executor.execute('PRAGMA synchronous=OFF');
      var statements = 0;
      var bytesRead = 0;
      var lastReportedBytes = 0;
      final splitter = SqlStatementSplitter();
      final pendingInserts = <String>[];
      var pendingBytes = 0;

      Future<void> flushInserts() async {
        if (pendingInserts.isEmpty) return;
        final batch = List<String>.of(pendingInserts);
        pendingInserts.clear();
        pendingBytes = 0;
        try {
          await executor!.executeBatch(batch);
        } catch (_) {
          // 批是单事务、失败整批回滚，重执行同一批是安全的：
          // 等 300ms 用同一批重试一次，瞬时 I/O 抖动不该让整
          // 单导入作废；再失败才按原路报错收尾。
          await Future<void>.delayed(const Duration(milliseconds: 300));
          await executor!.executeBatch(batch);
        }
        statements += batch.length;
        onProgress(
          ActressImportProgress(
            phase: '正在导入',
            statements: statements,
            bytesRead: bytesRead,
            totalBytes: totalBytes,
          ),
        );
      }

      void checkCancelled() {
        if (isCancelled != null && isCancelled()) {
          throw ActressImportCancelled();
        }
      }

      // 字节计数挂在源文件原始流上（解压之前）：bytesRead 与
      // totalBytes 同为源文件字节口径，进度比例才真实——挂在
      // 解压之后数的是解压字节、对着压缩总量算比例，.sql.gz
      // 时会虚报冲顶（XP 导入弹窗的进度条按此比例走，必须同
      // 口径；二进制直导路本来就是解压前计数，两路对齐）。
      Stream<List<int>> byteStream = sqlFile.openRead().map((chunk) {
        bytesRead += chunk.length;
        return chunk;
      });
      if (isGz) byteStream = byteStream.transform(gzip.decoder);
      final lines = _sqlTextLines(byteStream);
      await for (final line in lines) {
        checkCancelled();
        for (final statement in splitter.addLine(line)) {
          final head = _statementHead(statement);
          if (head == 'BEGIN' || head == 'COMMIT') {
            // .dump 自带的事务起止：事务由这里按批管，跳过它自己的。
            continue;
          }
          if (_isStatisticsStatement(statement, head)) {
            // 查询优化器统计语句整类过滤：ANALYZE 在老版本
            // SQLite 上不认 sqlite_schema 必炸、sqlite_stat1
            // 表又只能由它建，连环失败曾把整份导入拖死；统计
            // 数据不是用户数据，不执行、不计数。
            continue;
          }
          if (head == 'INSERT') {
            pendingInserts.add(statement);
            pendingBytes += utf8.encode(statement).length;
            if (pendingInserts.length >= batchSize ||
                pendingBytes >= batchByteLimit) {
              await flushInserts();
              checkCancelled();
            }
          } else {
            await flushInserts();
            await executor.execute(statement);
            statements++;
          }
        }
        // 每读 1MB 报一次进度（读得比写快时进度条也走）。
        if (bytesRead - lastReportedBytes >= 1024 * 1024) {
          lastReportedBytes = bytesRead;
          onProgress(
            ActressImportProgress(
              phase: '正在导入',
              statements: statements,
              bytesRead: bytesRead,
              totalBytes: totalBytes,
            ),
          );
        }
      }
      final tail = splitter.flush();
      if (tail != null) {
        final head = _statementHead(tail);
        if (head != 'BEGIN' &&
            head != 'COMMIT' &&
            !_isStatisticsStatement(tail, head)) {
          if (head == 'INSERT') {
            pendingInserts.add(tail);
          } else {
            await executor.execute(tail);
            statements++;
          }
        }
      }
      await flushInserts();
      checkCancelled();

      // 字段归一化：标准库直接过；瘦身库认标记不重建；字段不
      // 一样的库按字段名宽容映射建成标准表（缺播放地址的行
      // 跳过并计数）。
      var normalizedRows = 0;
      final skipped = await _normalizeImport(
        executor,
        onNormalized: (rows) {
          normalizedRows = rows;
          onProgress(
            ActressImportProgress(
              phase: '正在归一化',
              statements: statements + rows,
              bytesRead: bytesRead,
              totalBytes: totalBytes,
            ),
          );
        },
      );
      checkCancelled();

      // 校验（还在临时库上，不合格不换库）。
      onProgress(
        ActressImportProgress(
          phase: '正在校验',
          statements: statements + normalizedRows,
          bytesRead: bytesRead,
          totalBytes: totalBytes,
        ),
      );
      final validated = await validateActressLibrary(executor);
      final warnings = actressImportWarnings(
        covers: validated.covers,
        avatars: validated.avatars,
        actresses: validated.counts.actresses,
        skipped: skipped,
      );
      final metaInfo = await readActressLibraryVersion(executor.query);
      // 索引补建（DB 优化批）：SQL 回放出的库只有主键、二级
      // 索引一条没有，换库前在临时库（可写）上补齐地板；失败
      // 不挡导入（降级无索引、查询口径不变）。
      await ensureActressPerfIndexes(
        query: (sql, [args]) => executor!.query(sql),
        execute: (sql) => executor!.execute(sql),
      );
      await executor.close();
      executor = null;
      // 派生表补建（分类点击性能批）：回放出的若是瘦身形
      // （行内 category/tags），标签/分类派生表在此建好；
      // 完整形自动跳过。失败不挡导入（查询层降级原口径）。
      await ensureActressDerivedTablesOnFile(tempPath);

      onProgress(
        ActressImportProgress(
          phase: '正在换库',
          statements: statements + normalizedRows,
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
        skipped: skipped,
        warnings: warnings,
        slimLibrary: isSlimActressFormat(metaInfo.format),
      );
    } on ActressImportCancelled {
      return const ActressImportResult(ok: false, error: '已取消，数据库未改动');
    } on StateError catch (e) {
      return ActressImportResult(ok: false, error: e.message);
    } on FormatException {
      return const ActressImportResult(
        ok: false,
        error: actressDbFileDamagedMessage,
      );
    } catch (e) {
      final firstLine = '$e'.split('\n').first;
      return ActressImportResult(ok: false, error: '导入失败：$firstLine');
    } finally {
      try {
        await executor?.close();
      } catch (_) {}
      // 失败/取消后临时文件必须清掉，不留半成品库。
      try {
        if (await tempFile.exists()) await tempFile.delete();
      } catch (_) {}
    }
  }

  /// 查询优化器统计语句判定（整类过滤、不执行、不计数）：
  /// `ANALYZE` 全部形态与往 `sqlite_stat1` 的 INSERT。
  static bool _isStatisticsStatement(String statement, String head) {
    if (head == 'ANALYZE') return true;
    if (head != 'INSERT') return false;
    return RegExp(
      r'''^\s*INSERT\s+INTO\s+["'\[\`]?\s*sqlite_stat1\b''',
      caseSensitive: false,
    ).hasMatch(statement);
  }

  /// 语句头一个词（INSERT / CREATE / PRAGMA / BEGIN / COMMIT …）。
  /// 语句自带尾部分号，先去掉尾部分号再取头词——'COMMIT;' 按
  /// 空白切会得到 'COMMIT;' 与 'COMMIT' 对不上、被当普通语句
  /// 执行，真 sqlite 里没有活动事务时 COMMIT 直接抛错、整个
  /// 导入在最后一步失败（v3 .sql 末行就是裸 COMMIT;）。
  static String _statementHead(String statement) {
    final text = statement.trimLeft().replaceFirst(RegExp(r';\s*$'), '');
    final end = text.indexOf(RegExp(r'\s|\('));
    final head = (end < 0 ? text : text.substring(0, end)).toUpperCase();
    return head;
  }

  /// 标准库关键列：四表齐且这些列都在，才算标准库、走快捷通道。
  static const _standardKeyColumns = <String, List<String>>{
    'videos': [
      'vod_id',
      'title',
      'pic_url',
      'm3u8_url',
      'vod_play_url',
      'type_name',
    ],
    'actresses': ['cate_id', 'name', 'avatar'],
    'video_actress': ['vod_id', 'cate_id'],
    'video_play_urls': ['vod_id', 'play_url'],
  };

  /// 标准表 DDL（与真库一致）：归一化建表用。
  static const _standardTableDdl = <String, String>{
    'videos':
        'CREATE TABLE videos (vod_id TEXT PRIMARY KEY, title TEXT, pic_url TEXT, m3u8_url TEXT, vod_remarks TEXT, vod_pubdate TEXT, vod_area TEXT, vod_year TEXT, vod_content TEXT, vod_play_from TEXT, vod_play_url TEXT, type_name TEXT, created_at TEXT)',
    'actresses':
        'CREATE TABLE actresses (cate_id TEXT PRIMARY KEY, name TEXT, avatar TEXT, created_at TEXT, sex TEXT, roster_id TEXT, claimed INTEGER)',
    'video_actress':
        'CREATE TABLE video_actress (vod_id TEXT, cate_id TEXT, PRIMARY KEY (vod_id, cate_id))',
    'video_play_urls':
        'CREATE TABLE video_play_urls (vod_id TEXT, play_url TEXT, play_from TEXT, PRIMARY KEY (vod_id, play_url))',
    'video_category':
        'CREATE TABLE video_category (vod_id TEXT PRIMARY KEY, main_category TEXT)',
    'video_tag':
        'CREATE TABLE video_tag (vod_id TEXT, tag_name TEXT, PRIMARY KEY (vod_id, tag_name))',
  };

  /// 归一化后保留的表白名单（三段整份文件的站点段清理用）：
  /// 工作库的契约只有这些表，名单外的表读层永远不读。
  static const _actressWhitelistTables = {
    'videos',
    'actresses',
    'video_actress',
    'video_play_urls',
    'video_category',
    'video_tag',
    'schema_meta',
  };

  /// 头像列名（归一化识别用）：人物表与作品表独立头像列都认这些。
  static const _avatarColumnNames = {
    'avatar',
    'avatarurl',
    'head',
    'headimg',
    'headpic',
    'photo',
    'portrait',
    'face',
    '头像',
    'pic',
    'image',
  };

  static bool _isAvatarColumnName(String column) =>
      _avatarColumnNames.contains(normalizeDbFieldName(column));

  /// 瘦身 staged 库结构校验：四张必备表在、关键列在（分类与
  /// 标签已并进 videos 行内列）。缺什么报什么。
  Future<void> _validateSlimStaged(SqlImportExecutor executor) async {
    const required = <String, List<String>>{
      'videos': ['vod_id', 'title', 'pic_url', 'category', 'tags'],
      'actresses': ['cate_id', 'name', 'avatar'],
      'video_actress': ['vod_id', 'cate_id'],
      'video_play_urls': ['vod_id', 'play_url'],
    };
    for (final entry in required.entries) {
      final cols = await executor.query(
        'PRAGMA table_info(${_ident(entry.key)})',
      );
      if (cols.isEmpty) {
        throw StateError('瘦身库缺表：${entry.key}，不是瘦身库');
      }
      final names = {for (final col in cols) '${col['name'] ?? ''}'};
      final missing = [
        for (final col in entry.value)
          if (!names.contains(col)) col,
      ];
      if (missing.isNotEmpty) {
        throw StateError('瘦身库 ${entry.key} 缺列：${missing.join('、')}，不是瘦身库');
      }
    }
  }

  /// 字段归一化总入口：瘦身库认标记直接过（绝不重建成完整库
  /// 结构）；标准库快捷通道；其余按字段名宽容映射重建。
  /// 三段整份文件（带 schema_meta 标记或 station_meta）在归一
  /// 化前先清站点段：白名单外的表整段丢弃（站点段不进工作库）。
  /// 返回归一化跳过的行数（没有播放地址的行）。
  Future<int> _normalizeImport(
    SqlImportExecutor executor, {
    required void Function(int rows) onNormalized,
  }) async {
    final metaInfo = await readActressLibraryVersion(executor.query);
    final tableRows = await executor.query(
      "SELECT name FROM sqlite_master WHERE type='table'",
    );
    final tables = <String>{
      for (final row in tableRows) '${row['name']}',
    }..removeWhere((t) => t.startsWith('sqlite_'));
    // 三段整份文件：带任一格式标记（合并/瘦身）或站点段标记时，
    // 白名单外的表整段清掉——站点段走插件包路，不进演员库。
    if (metaInfo.format.isNotEmpty || tables.contains('station_meta')) {
      for (final table in tables.toList()) {
        if (_actressWhitelistTables.contains(table)) continue;
        await executor.execute('DROP TABLE IF EXISTS ${_ident(table)}');
        tables.remove(table);
      }
    }
    if (isSlimActressFormat(metaInfo.format)) {
      await _validateSlimStaged(executor);
      return 0;
    }
    // 探每张表的列：答不出列信息（测试假执行器）时按老口径——
    // 四表齐当标准库，不齐报缺表。
    final tableColumns = <String, List<String>>{};
    final pkColumns = <String, String>{};
    var canInspect = true;
    for (final table in tables) {
      final cols = await executor.query(
        'PRAGMA table_info(${_ident(table)})',
      );
      final names = <String>[];
      for (final col in cols) {
        final name = col['name'];
        if (name == null) continue;
        names.add('$name');
        if (col['pk'] == 1) pkColumns[table] = '$name';
      }
      if (names.isEmpty) {
        canInspect = false;
        break;
      }
      tableColumns[table] = names;
    }
    if (!canInspect) {
      final missing = _requiredTables.difference(tables);
      if (missing.isNotEmpty) {
        throw StateError('缺表：${missing.join('、')}，不是女优库');
      }
      return 0;
    }
    if (_isStandardLibrary(tableColumns)) {
      // 标准库：可选表缺了就补建空表（首页分类/标签读它们）。
      for (final optional in ['video_category', 'video_tag']) {
        if (!tables.contains(optional)) {
          await executor.execute(_standardTableDdl[optional]!);
        }
      }
      return 0;
    }
    return _normalizeToStandard(
      executor,
      tables,
      tableColumns,
      pkColumns,
      onNormalized: onNormalized,
    );
  }

  bool _isStandardLibrary(Map<String, List<String>> tableColumns) {
    for (final entry in _standardKeyColumns.entries) {
      final columns = tableColumns[entry.key];
      if (columns == null) return false;
      final lower = columns.map((c) => c.toLowerCase()).toSet();
      for (final required in entry.value) {
        if (!lower.contains(required)) return false;
      }
    }
    return true;
  }

  /// 归一化本体：作品表读行 → 建标准表。已存在但结构不对的标
  /// 准表先改名成 <名>_source（数据不动），再建标准表。
  /// 女优库四表齐时作品表以 videos 为准（杂表/站点段残表不许
  /// 抢判定）；播放地址不在作品表而在副表时按外键标量子查询
  /// 取址（多源合映补强，凡人同形库在此会失败）。
  Future<int> _normalizeToStandard(
    SqlImportExecutor executor,
    Set<String> tables,
    Map<String, List<String>> tableColumns,
    Map<String, String> pkColumns, {
    required void Function(int rows) onNormalized,
  }) async {
    final schema = classifyGenericTables(tableColumns, pkColumns: pkColumns);
    var works = schema.worksTable;
    if (tables.containsAll(_requiredTables)) {
      for (final mapping in schema.tables) {
        if (mapping.table == 'videos' &&
            mapping.columnFor(GenericDbRole.title) != null) {
          works = mapping;
          break;
        }
      }
    }
    if (works != null) {
      final playCol = works.columnFor(GenericDbRole.playUrl);
      if (playCol != null && _isAvatarColumnName(playCol)) {
        // 唯一的「地址列」其实是头像列：这张表没有真播放地址。
        works = null;
      }
    }
    // 播放地址来源先定：作品表自带列优先；没有时用副表关联
    // （表达式在改名之后按最终表名拼，见下）。
    GenericDbRelation? playRelation;
    String? ownPlayCol;
    if (works != null) {
      ownPlayCol = works.columnFor(GenericDbRole.playUrl);
      if (ownPlayCol == null) {
        for (final relation in schema.relations) {
          if (relation.columnFor(GenericDbRole.playUrl) != null) {
            playRelation = relation;
            break;
          }
        }
      }
    }
    if (works == null ||
        (ownPlayCol == null &&
            (playRelation == null || works.idColumn == null))) {
      throw StateError('认不出作品表：没有同时带标题与播放地址的表');
    }
    final titleCol = works.columnFor(GenericDbRole.title)!;
    final persons =
        schema.personsTable ?? _personsTableFallback(schema, works);

    // 标准表名已存在但结构不对：先改名（数据不动），再建标准表。
    final renamed = <String, String>{};
    for (final name in _standardTableDdl.keys) {
      if (!tables.contains(name)) continue;
      var source = '${name}_source';
      if (tables.contains(source)) source = '${name}_source2';
      if (tables.contains(source)) {
        throw StateError('表名冲突：$name 与 $source 都已存在');
      }
      await executor.execute(
        'ALTER TABLE ${_ident(name)} RENAME TO ${_ident(source)}',
      );
      renamed[name] = source;
    }
    String sourceName(String original) => renamed[original] ?? original;
    for (final ddl in _standardTableDdl.values) {
      await executor.execute(ddl);
    }
    // 播放地址表达式（改名后拼：关联子查询要按作品表的现名
    // 引用外层行，按外键 CAST 文本对齐取第一条）。
    final worksTableName = sourceName(works.table);
    final String playExpr;
    if (ownPlayCol != null) {
      playExpr = _ident(ownPlayCol);
    } else {
      final relPlay = playRelation!.columnFor(GenericDbRole.playUrl)!;
      playExpr =
          '(SELECT ${_ident(relPlay)} FROM ${_ident(playRelation.table)} '
          'WHERE CAST(${_ident(playRelation.foreignKey)} AS TEXT) = '
          'CAST(${_ident(worksTableName)}.${_ident(works.idColumn!)} AS TEXT) '
          'ORDER BY ${_ident(relPlay)} LIMIT 1)';
    }

    // 人物表：名 → cate_id 映射（作品行挂人用），头像一起进库。
    final nameToCateId = <String, String>{};
    if (persons != null) {
      final personsTable = sourceName(persons.table);
      final personsNameCol =
          persons.columnFor(GenericDbRole.title) ??
          persons.columnFor(GenericDbRole.actress);
      final personsAvatarCol =
          persons.columnFor(GenericDbRole.cover) ??
          _avatarColumn(persons.allColumns);
      final personsIdCol =
          persons.columnFor(GenericDbRole.code) ?? persons.idColumn;
      if (personsNameCol != null) {
        await _forEachRow(
          executor,
          personsTable,
          selectExprs: [
            if (personsIdCol != null) _ident(personsIdCol),
            _ident(personsNameCol),
            if (personsAvatarCol != null) _ident(personsAvatarCol),
          ],
          onBatch: (rows) async {
            final inserts = <String>[];
            for (final row in rows) {
              final name = _cellText(row[personsNameCol]);
              if (name.isEmpty) continue;
              final id = personsIdCol == null
                  ? name
                  : _cellText(row[personsIdCol]);
              final cateId = id.isEmpty ? name : id;
              nameToCateId[name] = cateId;
              final avatar = personsAvatarCol == null
                  ? ''
                  : resolveCoverUrl(row[personsAvatarCol]);
              inserts.add(
                'INSERT OR IGNORE INTO actresses (cate_id, name, avatar, sex, roster_id, claimed) '
                "VALUES (${_q(cateId)}, ${_q(name)}, ${_q(avatar)}, '', '', 0)",
              );
            }
            if (inserts.isNotEmpty) await executor.executeBatch(inserts);
          },
        );
      }
    }

    // 作品表各角色列。
    final coverCol = works.columnFor(GenericDbRole.cover);
    final codeCol = works.columnFor(GenericDbRole.code);
    final categoryCol = works.columnFor(GenericDbRole.category);
    final actressCol = works.columnFor(GenericDbRole.actress);
    final dateCol = works.columnFor(GenericDbRole.date);
    // 作品表独立头像列：只认 avatar 类列名，且不是封面列那一列。
    final worksAvatarCol = _avatarColumn(works.allColumns, exclude: coverCol);
    final worksTable = worksTableName;
    final playFrom = works.table;
    var skipped = 0;
    var normalized = 0;
    await _forEachRow(
      executor,
      worksTable,
      selectExprs: [
        _ident(titleCol),
        '$playExpr AS __play',
        if (codeCol != null) _ident(codeCol),
        if (coverCol != null) _ident(coverCol),
        if (categoryCol != null) _ident(categoryCol),
        if (actressCol != null) _ident(actressCol),
        if (dateCol != null) _ident(dateCol),
        if (worksAvatarCol != null) _ident(worksAvatarCol),
      ],
      onBatch: (rows) async {
        final videoInserts = <String>[];
        final urlInserts = <String>[];
        final categoryInserts = <String>[];
        final actressInserts = <String>[];
        final linkInserts = <String>[];
        for (final row in rows) {
          final playUrl = extractPlayUrl(row['__play']);
          if (playUrl.isEmpty) {
            skipped++;
            continue;
          }
          final rowId = row['rowid'];
          final code = codeCol == null ? '' : _cellText(row[codeCol]);
          final vodId = code.isEmpty ? 'row-${rowId ?? ''}' : code;
          var title = _cellText(row[titleCol]);
          if (title.isEmpty) title = vodId;
          final cover = coverCol == null
              ? ''
              : resolveCoverUrl(row[coverCol]);
          final category = categoryCol == null
              ? ''
              : _cellText(row[categoryCol]);
          final date = dateCol == null ? '' : _cellText(row[dateCol]);
          videoInserts.add(
            'INSERT OR IGNORE INTO videos (vod_id, title, pic_url, m3u8_url, vod_remarks, vod_pubdate, vod_area, vod_year, vod_content, vod_play_from, vod_play_url, type_name) '
            "VALUES (${_q(vodId)}, ${_q(title)}, ${_q(cover)}, ${_q(playUrl)}, '', ${_q(date)}, '', '', '', ${_q(playFrom)}, ${_q(playUrl)}, ${_q(category)})",
          );
          urlInserts.add(
            'INSERT OR IGNORE INTO video_play_urls (vod_id, play_url, play_from) '
            "VALUES (${_q(vodId)}, ${_q(playUrl)}, ${_q(playFrom)})",
          );
          if (category.isNotEmpty) {
            categoryInserts.add(
              'INSERT OR IGNORE INTO video_category (vod_id, main_category) '
              "VALUES (${_q(vodId)}, ${_q(category)})",
            );
          }
          // 女优：作品行里的名字先挂进 actresses（头像只认作品
          // 表的独立头像列），再挂 video_actress 关联。
          final names = actressCol == null
              ? const <String>[]
              : _splitActressNames(_cellText(row[actressCol]));
          for (final name in names) {
            final cateId = nameToCateId[name] ?? name;
            final avatar = worksAvatarCol == null
                ? ''
                : resolveCoverUrl(row[worksAvatarCol]);
            actressInserts.add(
              'INSERT OR IGNORE INTO actresses (cate_id, name, avatar, sex, roster_id, claimed) '
              "VALUES (${_q(cateId)}, ${_q(name)}, ${_q(avatar)}, '', '', 0)",
            );
            linkInserts.add(
              'INSERT OR IGNORE INTO video_actress (vod_id, cate_id) '
              "VALUES (${_q(vodId)}, ${_q(cateId)})",
            );
          }
        }
        for (final batch in [
          videoInserts,
          urlInserts,
          categoryInserts,
          actressInserts,
          linkInserts,
        ]) {
          if (batch.isNotEmpty) await executor.executeBatch(batch);
        }
        normalized += rows.length;
        onNormalized(normalized);
      },
    );
    return skipped;
  }

  /// 人物表兜底：classify 没认出来时再按「有名列、且播放地址
  /// 列全是头像列」扫一遍。分类字典表排除。
  GenericDbTableMapping? _personsTableFallback(
    GenericDbSchema schema,
    GenericDbTableMapping works,
  ) {
    for (final mapping in schema.tables) {
      if (mapping.table == works.table) continue;
      final normalizedTable = normalizeDbFieldName(mapping.table);
      if (normalizedTable == 'categories' || normalizedTable == 'category') {
        continue;
      }
      final nameCol =
          mapping.columnFor(GenericDbRole.actress) ??
          mapping.columnFor(GenericDbRole.title);
      if (nameCol == null) continue;
      final playCol = mapping.columnFor(GenericDbRole.playUrl);
      if (playCol != null && !_isAvatarColumnName(playCol)) continue;
      return mapping;
    }
    return null;
  }

  /// 作品表/人物表里找头像列：第一个头像名、且不是封面列那一列。
  static String? _avatarColumn(List<String> columns, {String? exclude}) {
    for (final column in columns) {
      if (column == exclude) continue;
      if (_isAvatarColumnName(column)) return column;
    }
    return null;
  }

  /// 分页读一张表（ORDER BY rowid，每页 [batchSize] 行），读完
  /// 一批调一次 [onBatch]。行里带 rowid 键。[selectExprs] 是
  /// SELECT 列表达式（已引用的列名或带 AS 别名的子查询）。
  Future<void> _forEachRow(
    SqlImportExecutor executor,
    String table, {
    required List<String> selectExprs,
    required Future<void> Function(List<Map<String, Object?>> rows) onBatch,
  }) async {
    final selectList = ['rowid', ...selectExprs].join(', ');
    var offset = 0;
    while (true) {
      final rows = await executor.query(
        'SELECT $selectList FROM ${_ident(table)} '
        'ORDER BY rowid LIMIT $batchSize OFFSET $offset',
      );
      if (rows.isEmpty) return;
      await onBatch(rows);
      offset += rows.length;
      if (rows.length < batchSize) return;
    }
  }

  /// SQL 字符串字面量：单引号加倍转义。
  static String _q(String value) => "'${value.replaceAll("'", "''")}'";

  /// SQL 标识符（表名/列名）：双引号包起来，双引号加倍转义。
  static String _ident(String name) => '"${name.replaceAll('"', '""')}"';

  /// 单元格取值：null → ''，其余转字符串去首尾空白。
  static String _cellText(Object? value) =>
      value == null ? '' : value.toString().trim();

  /// 女优名拆分：`A、B、C` / `A, B` / `A/B` / `A|B` 都拆，去重保序。
  static List<String> _splitActressNames(String text) {
    if (text.isEmpty) return const [];
    final names = <String>[];
    for (final part in text.split(RegExp(r'[、，,;；/｜|]+'))) {
      final name = part.trim();
      if (name.isNotEmpty && !names.contains(name)) names.add(name);
    }
    return names;
  }
}
