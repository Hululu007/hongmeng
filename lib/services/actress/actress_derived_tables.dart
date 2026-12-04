import 'package:sqflite/sqflite.dart';

import 'actress_db_indexes.dart';

/// 演员库派生表（分类点击性能批，REPORT_ACTRESS_CATEGORY_PERF）：
/// 瘦身库把分类/标签打包进行内列（videos.category / videos.tags
/// 串），SQL 没法对打包串建索引——标签过滤只能 LIKE 全表扫、
/// 标签计数只能抽样估算（主页实测把抽样数当真数显示：单体
/// 作品抽样 3,709、真数 180,503）。完整库自带 video_category/
/// video_tag 副表没这问题。本文件在「库成为自有副本」时（导
/// 入定版＋读层首次打开存量库，与索引补建同通道）把副表以派
/// 生形态补出来：标签成员表＋标签计数小表＋演员×分类计数
/// 表。派生表只活在壳的私有槽副本里、随整库换文件一起消失，
/// 内容口径与完整库副表同规（标签按 [splitActressTags] 拆分
/// 的精确成员、非 LIKE 子串）。构建全程一个事务：中途被杀
/// 回滚干净、下次打开重来；失败不挡导入/打开（查询层探不到
/// 派生表就退回原 LIKE/抽样口径，口径降级不报错）。

/// 标签串拆分（瘦身库行内 tags 的打包分隔符宽容集）。原在
/// actress_library_db.dart，派生构建也要用，下沉到本文件，
/// 查询层经 import 同名同实现消费。
List<String> splitActressTags(String raw) {
  final out = <String>[];
  for (final part in raw.split(RegExp(r'[,，、/;；|#]+'))) {
    final tag = part.trim();
    if (tag.isNotEmpty && !out.contains(tag)) out.add(tag);
  }
  return out;
}

/// 派生表名（统一前缀，与源文件自带表区分）。
const actressDerivedVideoTagTable = 'actress_derived_video_tag';
const actressDerivedTagCountsTable = 'actress_derived_tag_counts';
const actressDerivedCateCategoryTable = 'actress_derived_cate_category';

/// 本库形要建哪些派生表（纯函数判定）：标签两表——videos 有
/// tags 列且没有原生 video_tag 副表（有原生副表它自己就是成
/// 员表，派生多余）；演员×分类表——videos 有 category 列、
/// 有 video_actress 且没有原生 video_category 副表。
class ActressDerivedPlan {
  const ActressDerivedPlan({
    required this.tagTables,
    required this.cateCategory,
  });

  final bool tagTables;
  final bool cateCategory;

  bool get any => tagTables || cateCategory;
}

ActressDerivedPlan actressDerivedPlanFor({
  required Set<String> tables,
  required Set<String> videoColumns,
}) {
  return ActressDerivedPlan(
    tagTables:
        videoColumns.contains('tags') && !tables.contains('video_tag'),
    cateCategory:
        videoColumns.contains('category') &&
        tables.contains('video_actress') &&
        !tables.contains('video_category'),
  );
}

/// 派生表是否齐（按计划逐项验在位；计划外不要求）。
bool actressDerivedCompleteFor({
  required ActressDerivedPlan plan,
  required Set<String> tables,
}) {
  if (plan.tagTables &&
      !(tables.contains(actressDerivedVideoTagTable) &&
          tables.contains(actressDerivedTagCountsTable))) {
    return false;
  }
  if (plan.cateCategory &&
      !tables.contains(actressDerivedCateCategoryTable)) {
    return false;
  }
  return true;
}

/// 读库形（表集＋videos 列集），与查询层探形同口径的最小集。
Future<({Set<String> tables, Set<String> videoColumns})>
actressDerivedProbeShape(ActressIndexQueryFn query) async {
  final tableRows = await query(
    "SELECT name FROM sqlite_master WHERE type='table'",
  );
  final tables = {
    for (final r in tableRows) '${r['name'] ?? ''}'.toLowerCase(),
  };
  var videoColumns = <String>{};
  if (tables.contains('videos')) {
    final rows = await query('PRAGMA table_info(videos)');
    videoColumns = {
      for (final r in rows) '${r['name'] ?? ''}'.toLowerCase(),
    };
  }
  return (tables: tables, videoColumns: videoColumns);
}

/// 派生地板是否已齐（读层懒补判据，纯读不写）：本库形不适用
/// 派生（完整库）按齐处理。
Future<bool> actressDerivedTablesComplete(ActressIndexQueryFn query) async {
  final shape = await actressDerivedProbeShape(query);
  final plan = actressDerivedPlanFor(
    tables: shape.tables,
    videoColumns: shape.videoColumns,
  );
  if (!plan.any) return true;
  return actressDerivedCompleteFor(plan: plan, tables: shape.tables);
}

/// 构建结果（建成哪些、成员行数、错在哪——调用方只记不用拦）。
class ActressDerivedBuildResult {
  const ActressDerivedBuildResult({
    this.builtTagTables = false,
    this.builtCateCategory = false,
    this.membershipRows = 0,
    this.error,
  });

  final bool builtTagTables;
  final bool builtCateCategory;
  final int membershipRows;
  final String? error;

  bool get ok => error == null;
}

/// 标签成员分块读的行数（拆分在 Dart 侧做，块太小往返多、
/// 太大内存涨，2 万行一档：约 10 万成员/块）。
const actressDerivedTagChunkRows = 20000;

/// 构建派生表（已打开的可写连接上调）：缺哪张建哪张，全程
/// 一个事务；全程不抛——派生是优化不是正确性前提，失败回
/// 结果里的 error，查询层自动走降级口径。
Future<ActressDerivedBuildResult> ensureActressDerivedTables(
  Database db,
) async {
  var builtTags = false;
  var builtCate = false;
  var membershipRows = 0;
  try {
    final shape = await actressDerivedProbeShape(
      (sql, [args]) => db.rawQuery(sql, args),
    );
    final plan = actressDerivedPlanFor(
      tables: shape.tables,
      videoColumns: shape.videoColumns,
    );
    if (!plan.any) return const ActressDerivedBuildResult();
    final needTags =
        plan.tagTables &&
        !(shape.tables.contains(actressDerivedVideoTagTable) &&
            shape.tables.contains(actressDerivedTagCountsTable));
    final needCate =
        plan.cateCategory &&
        !shape.tables.contains(actressDerivedCateCategoryTable);
    if (!needTags && !needCate) return const ActressDerivedBuildResult();
    await db.transaction((txn) async {
      if (needTags) {
        await txn.execute(
          'CREATE TABLE $actressDerivedVideoTagTable('
          'tag_name TEXT NOT NULL, vod_id TEXT NOT NULL, '
          'PRIMARY KEY(tag_name, vod_id)) WITHOUT ROWID',
        );
        var offset = 0;
        while (true) {
          final rows = await txn.rawQuery(
            "SELECT vod_id, tags FROM videos "
            "WHERE tags IS NOT NULL AND tags <> '' "
            'ORDER BY vod_id LIMIT ? OFFSET ?',
            [actressDerivedTagChunkRows, offset],
          );
          if (rows.isEmpty) break;
          final batch = txn.batch();
          var queued = 0;
          for (final row in rows) {
            final vodId = '${row['vod_id'] ?? ''}';
            if (vodId.isEmpty) continue;
            for (final tag in splitActressTags('${row['tags'] ?? ''}')) {
              batch.insert(
                actressDerivedVideoTagTable,
                {'tag_name': tag, 'vod_id': vodId},
                conflictAlgorithm: ConflictAlgorithm.ignore,
              );
              queued++;
            }
          }
          if (queued > 0) {
            await batch.commit(noResult: true);
            membershipRows += queued;
          }
          if (rows.length < actressDerivedTagChunkRows) break;
          offset += actressDerivedTagChunkRows;
        }
        await txn.execute(
          'CREATE TABLE $actressDerivedTagCountsTable('
          'tag_name TEXT PRIMARY KEY, cnt INTEGER NOT NULL) WITHOUT ROWID',
        );
        await txn.execute(
          'INSERT INTO $actressDerivedTagCountsTable(tag_name, cnt) '
          'SELECT tag_name, COUNT(*) FROM $actressDerivedVideoTagTable '
          'GROUP BY tag_name',
        );
        builtTags = true;
      }
      if (needCate) {
        await txn.execute(
          'CREATE TABLE $actressDerivedCateCategoryTable('
          'category TEXT NOT NULL, cate_id TEXT NOT NULL, '
          'cnt INTEGER NOT NULL, '
          'PRIMARY KEY(category, cate_id)) WITHOUT ROWID',
        );
        await txn.execute(
          'INSERT INTO $actressDerivedCateCategoryTable'
          '(category, cate_id, cnt) '
          'SELECT v.category, va.cate_id, COUNT(*) '
          'FROM video_actress va JOIN videos v ON v.vod_id = va.vod_id '
          "WHERE v.category IS NOT NULL AND v.category <> '' "
          'GROUP BY v.category, va.cate_id',
        );
        builtCate = true;
      }
    });
    return ActressDerivedBuildResult(
      builtTagTables: builtTags,
      builtCateCategory: builtCate,
      membershipRows: membershipRows,
    );
  } catch (e) {
    return ActressDerivedBuildResult(error: '$e');
  }
}

/// 对一个库文件补建派生表（自开可写连接、完事关）：导入定
/// 版（临时库换库前）与读层存量补建共用。全程不抛。
Future<ActressDerivedBuildResult> ensureActressDerivedTablesOnFile(
  String path,
) async {
  Database? db;
  try {
    db = await openDatabase(path, singleInstance: false);
    return await ensureActressDerivedTables(db);
  } catch (e) {
    return ActressDerivedBuildResult(error: '$e');
  } finally {
    try {
      await db?.close();
    } catch (_) {}
  }
}
