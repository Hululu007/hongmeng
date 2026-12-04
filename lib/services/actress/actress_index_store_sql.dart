import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'actress_index_store.dart';

/// 累积索引库的 sqflite 实现（生产）：独立文件「女优库索引.db」
/// （应用文档目录），与女优库.db 槽位分开——槽位库的换库口径
/// 一字不动，索引库在本文件内按累积口径增量合并。
///
/// 表：idx_meta（逐文件哈希/整表摘要基准）/ idx_videos（番号目
/// 录）/ idx_actress_map（番号-演员配对）/ idx_code_meta（番号
/// 元数据原始行）/ idx_categories（分类条目）。摘要在 Dart 层
/// 按 actress_index_store.dart 的统一口径现算（不信任 SQL 侧
/// 拼接），导入判定与读时复算同源。
class SqfliteActressIndexStore implements ActressIndexStore {
  SqfliteActressIndexStore({String? path}) : _pathOverride = path;

  /// 索引库文件名（文档目录内，与槽位库 女优库.db 并列）。
  static const String indexFileName = '女优库索引.db';

  /// 测试接缝：非 null 时用注入的文档目录代替 path_provider
  /// （与 ActressLibraryDb.debugDocumentsProvider 同范式）。
  static Future<Directory> Function()? debugDocumentsProvider;

  final String? _pathOverride;
  Database? _db;

  Future<String> indexPath() async {
    final override = _pathOverride;
    if (override != null) return override;
    final provider = debugDocumentsProvider;
    final dir =
        provider != null ? await provider() : await getApplicationDocumentsDirectory();
    return '${dir.path}/$indexFileName';
  }

  Database get _requireDb {
    final db = _db;
    if (db == null) throw StateError('索引库尚未打开');
    return db;
  }

  @override
  Future<void> open() async {
    if (_db != null) return;
    final db = await openDatabase(await indexPath());
    _db = db;
    await db.execute(
      'CREATE TABLE IF NOT EXISTS idx_meta('
      'key TEXT PRIMARY KEY, value TEXT NOT NULL)',
    );
    await db.execute(
      'CREATE TABLE IF NOT EXISTS idx_videos('
      'code TEXT PRIMARY KEY, title TEXT NOT NULL, '
      'cover TEXT NOT NULL, m3u8 TEXT NOT NULL)',
    );
    await db.execute(
      'CREATE TABLE IF NOT EXISTS idx_actress_map('
      'code TEXT NOT NULL, actress TEXT NOT NULL, '
      'PRIMARY KEY(code, actress))',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_actress_map_actress '
      'ON idx_actress_map(actress)',
    );
    await db.execute(
      'CREATE TABLE IF NOT EXISTS idx_code_meta('
      'code TEXT PRIMARY KEY, raw TEXT NOT NULL)',
    );
    await db.execute(
      'CREATE TABLE IF NOT EXISTS idx_categories('
      'name TEXT PRIMARY KEY, payload TEXT NOT NULL)',
    );
  }

  @override
  Future<void> close() async {
    await _db?.close();
    _db = null;
  }

  @override
  Future<String?> getMeta(String key) async {
    final rows = await _requireDb.query(
      'idx_meta',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value']?.toString();
  }

  @override
  Future<void> setMeta(String key, String value) async {
    await _requireDb.insert(
      'idx_meta',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<Map<String, String>> videoDigests() async {
    final rows = await _requireDb.query(
      'idx_videos',
      columns: ['code', 'title', 'cover', 'm3u8'],
    );
    return {
      for (final row in rows)
        '${row['code']}': actressIndexRowDigest([
          '${row['title']}',
          '${row['cover']}',
          '${row['m3u8']}',
        ]),
    };
  }

  @override
  Future<Map<String, String>> videoDigestsFor(List<String> codes) async {
    if (codes.isEmpty) return const {};
    final rows = await _requireDb.query(
      'idx_videos',
      columns: ['code', 'title', 'cover', 'm3u8'],
      where: 'code IN (${List.filled(codes.length, '?').join(',')})',
      whereArgs: codes,
    );
    return {
      for (final row in rows)
        '${row['code']}': actressIndexRowDigest([
          '${row['title']}',
          '${row['cover']}',
          '${row['m3u8']}',
        ]),
    };
  }

  @override
  Future<void> upsertVideos(
    List<({String code, String title, String cover, String m3u8})> rows,
  ) async {
    final db = _requireDb;
    // 分批事务：一批 500 行，防单事务过大卡死通道。
    for (var i = 0; i < rows.length; i += 500) {
      final chunk = rows.skip(i).take(500);
      await db.transaction((txn) async {
        final batch = txn.batch();
        for (final row in chunk) {
          batch.insert(
            'idx_videos',
            {
              'code': row.code,
              'title': row.title,
              'cover': row.cover,
              'm3u8': row.m3u8,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await batch.commit(noResult: true);
      });
    }
  }

  @override
  Future<Set<String>> actressPairKeys() async {
    final rows = await _requireDb.query(
      'idx_actress_map',
      columns: ['code', 'actress'],
    );
    return {for (final row in rows) '${row['code']}\x00${row['actress']}'};
  }

  @override
  Future<Set<String>> pairKeysForCodes(List<String> codes) async {
    if (codes.isEmpty) return const {};
    final rows = await _requireDb.query(
      'idx_actress_map',
      columns: ['code', 'actress'],
      where: 'code IN (${List.filled(codes.length, '?').join(',')})',
      whereArgs: codes,
    );
    return {for (final row in rows) '${row['code']}\x00${row['actress']}'};
  }

  @override
  Future<void> insertPairs(List<({String code, String actress})> rows) async {
    final db = _requireDb;
    for (var i = 0; i < rows.length; i += 500) {
      final chunk = rows.skip(i).take(500);
      await db.transaction((txn) async {
        final batch = txn.batch();
        for (final row in chunk) {
          batch.insert(
            'idx_actress_map',
            {'code': row.code, 'actress': row.actress},
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
        await batch.commit(noResult: true);
      });
    }
  }

  @override
  Future<Map<String, String>> codeMetaDigests() async {
    final rows = await _requireDb.query(
      'idx_code_meta',
      columns: ['code', 'raw'],
    );
    return {
      for (final row in rows)
        '${row['code']}': actressIndexRowDigest(['${row['raw']}']),
    };
  }

  @override
  Future<Map<String, String>> codeMetaDigestsFor(List<String> codes) async {
    if (codes.isEmpty) return const {};
    final rows = await _requireDb.query(
      'idx_code_meta',
      columns: ['code', 'raw'],
      where: 'code IN (${List.filled(codes.length, '?').join(',')})',
      whereArgs: codes,
    );
    return {
      for (final row in rows)
        '${row['code']}': actressIndexRowDigest(['${row['raw']}']),
    };
  }

  @override
  Future<void> upsertCodeMeta(List<({String code, String raw})> rows) async {
    final db = _requireDb;
    for (var i = 0; i < rows.length; i += 500) {
      final chunk = rows.skip(i).take(500);
      await db.transaction((txn) async {
        final batch = txn.batch();
        for (final row in chunk) {
          batch.insert(
            'idx_code_meta',
            {'code': row.code, 'raw': row.raw},
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await batch.commit(noResult: true);
      });
    }
  }

  @override
  Future<Map<String, String>> categoryDigests() async {
    final rows = await _requireDb.query(
      'idx_categories',
      columns: ['name', 'payload'],
    );
    return {
      for (final row in rows)
        '${row['name']}': actressIndexRowDigest(['${row['payload']}']),
    };
  }

  @override
  Future<Map<String, String>> categoryDigestsFor(List<String> keys) async {
    if (keys.isEmpty) return const {};
    final rows = await _requireDb.query(
      'idx_categories',
      columns: ['name', 'payload'],
      where: 'name IN (${List.filled(keys.length, '?').join(',')})',
      whereArgs: keys,
    );
    return {
      for (final row in rows)
        '${row['name']}': actressIndexRowDigest(['${row['payload']}']),
    };
  }

  /// 分页流式产出的页长：每页只物化一页行，摘要算完即弃行
  /// 内容、只留 (key, 摘要) 轻量对排序——整表摘要的内存上界
  /// 是「全表键+摘要」（数十 MB 级），不再叠整表行内容。
  static const int _digestPageSize = 2000;

  /// 分页拉一列键＋按行算摘要：[fetchPage] 按 offset 取一页
  /// (key, 摘要)，收齐后按 Dart 字符串序排序逐条喂出（与
  /// actressIndexTableDigest 的 sort 口径一致，旧基准可比）。
  /// 喂料是同步回调、不走逐条异步流（调度开销教训见 store 侧
  /// ActressDigestFeeder 注释）。
  ActressDigestFeeder _digestFeeder(
    Future<List<({String key, String digest})>> Function(int offset) fetchPage,
  ) {
    return (add) async {
      final all = <({String key, String digest})>[];
      var offset = 0;
      while (true) {
        final page = await fetchPage(offset);
        all.addAll(page);
        if (page.length < _digestPageSize) break;
        offset += page.length;
      }
      all.sort((a, b) => a.key.compareTo(b.key));
      for (final entry in all) {
        add(entry);
      }
    };
  }

  @override
  ActressDigestFeeder get forEachVideoDigestEntry {
    return _digestFeeder((offset) async {
      final rows = await _requireDb.query(
        'idx_videos',
        columns: ['code', 'title', 'cover', 'm3u8'],
        limit: _digestPageSize,
        offset: offset,
      );
      return [
        for (final row in rows)
          (
            key: '${row['code']}',
            digest: actressIndexRowDigest([
              '${row['title']}',
              '${row['cover']}',
              '${row['m3u8']}',
            ]),
          ),
      ];
    });
  }

  @override
  ActressDigestFeeder get forEachPairDigestEntry {
    return _digestFeeder((offset) async {
      final rows = await _requireDb.query(
        'idx_actress_map',
        columns: ['code', 'actress'],
        limit: _digestPageSize,
        offset: offset,
      );
      return [
        for (final row in rows)
          (
            key: '${row['code']}\x00${row['actress']}',
            digest: actressIndexRowDigest(['${row['code']}\x00${row['actress']}']),
          ),
      ];
    });
  }

  @override
  ActressDigestFeeder get forEachCodeMetaDigestEntry {
    return _digestFeeder((offset) async {
      final rows = await _requireDb.query(
        'idx_code_meta',
        columns: ['code', 'raw'],
        limit: _digestPageSize,
        offset: offset,
      );
      return [
        for (final row in rows)
          (
            key: '${row['code']}',
            digest: actressIndexRowDigest(['${row['raw']}']),
          ),
      ];
    });
  }

  @override
  ActressDigestFeeder get forEachCategoryDigestEntry {
    return _digestFeeder((offset) async {
      final rows = await _requireDb.query(
        'idx_categories',
        columns: ['name', 'payload'],
        limit: _digestPageSize,
        offset: offset,
      );
      return [
        for (final row in rows)
          (
            key: '${row['name']}',
            digest: actressIndexRowDigest(['${row['payload']}']),
          ),
      ];
    });
  }

  @override
  Future<void> upsertCategories(List<({String key, String payload})> rows) async {
    final db = _requireDb;
    for (var i = 0; i < rows.length; i += 500) {
      final chunk = rows.skip(i).take(500);
      await db.transaction((txn) async {
        final batch = txn.batch();
        for (final row in chunk) {
          batch.insert(
            'idx_categories',
            {'name': row.key, 'payload': row.payload},
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await batch.commit(noResult: true);
      });
    }
  }

  @override
  Future<ActressIndexCounts> counts() async {
    final db = _requireDb;
    Future<int> count(String sql) async {
      final rows = await db.rawQuery(sql);
      final value = rows.first.values.first;
      return value is num ? value.toInt() : 0;
    }

    return ActressIndexCounts(
      videos: await count('SELECT COUNT(*) FROM idx_videos'),
      actresses: await count(
        'SELECT COUNT(DISTINCT actress) FROM idx_actress_map',
      ),
      pairs: await count('SELECT COUNT(*) FROM idx_actress_map'),
      codeMeta: await count('SELECT COUNT(*) FROM idx_code_meta'),
      categories: await count('SELECT COUNT(*) FROM idx_categories'),
    );
  }
}

/// 打开索引库并做读时复算（消费侧入口）：整表摘要与导入时落的
/// 基准逐表比对，对不上（落盘后被改动/写坏）直接抛中文异常、
/// 不把坏库交给消费方静默使用。尚未导入过（无基准）也抛，话术
/// 区分「还没导入」与「已损坏」。
Future<SqfliteActressIndexStore> openActressIndexStoreForRead() async {
  final store = SqfliteActressIndexStore();
  await store.open();
  final report = await checkActressIndexIntegrity(store);
  if (!report.hasBaseline) {
    await store.close();
    throw Exception('女优库索引还没有导入过，先在插件市场安装「女优库索引数据包」');
  }
  if (!report.ok) {
    await store.close();
    throw Exception(
      '女优库索引数据校验对不上（${report.failedTables.join('、')}），'
      '多半是文件被改动或写坏；请重新安装索引数据包修复，原索引未被使用',
    );
  }
  return store;
}
