import 'package:sqflite/sqflite.dart';

/// 演员库索引补建（DB 读写优化批）：导入的库文件自带什么索引
/// 不定——母库带 video_actress(cate_id) 等几条、缺最要命的
/// actresses(name)；SQL 回放导入的库只有主键、二级索引一条
/// 没有。查询层全靠这几列吃饭（名单按 name 归并、分类按
/// main_category、标签按 tag_name、详情按 vod_id 取线），缺
/// 索引就是 51 万量级全表扫。本文件在「库成为自有副本」时把
/// 索引地板补齐：导入定版（临时库换库前）与读层首次打开存量
/// 库各调一次，幂等、已覆盖的跳过、失败不挡导入/打开（降级
/// 为无索引可用，查询口径不变、只是慢）。
///
/// 覆盖判定看每张表的既有索引首列（含主键自动索引）：首列
/// 命中的视为已覆盖，不重复建同效索引（母库自带的
/// idx_va_c/idx_vc_main/idx_vt_t 都算数）。ANALYZE 跟在建索
/// 引后跑一次，让查询规划器用上新索引的统计。

/// 执行一条语句（建索引/ANALYZE 用）。
typedef ActressIndexExecuteFn = Future<void> Function(String sql);

/// 查若干行（读 sqlite_master / PRAGMA 用，参数可省）。
typedef ActressIndexQueryFn = Future<List<Map<String, Object?>>> Function(
  String sql, [
  List<Object?>? arguments,
]);

/// 本批补建索引的统一名前缀（与源文件自带索引区分）。
const actressPerfIndexPrefix = 'idx_actress_perf_';

/// 一条待补索引的目标（表 + 列序）。
class ActressPerfIndexTarget {
  const ActressPerfIndexTarget(
    this.table,
    this.columns, {
    this.firstColumnDesc = false,
  });

  final String table;
  final List<String> columns;

  /// 首列是否降序（videos 排序索引专用：作品墙一律
  /// vod_pubdate DESC, vod_id ASC 出序，索引方向对齐才能让
  /// 规划器顺索引出序、免临时排序）。
  final bool firstColumnDesc;

  /// 索引名（由表与首列拼，稳定可预期）。
  String get name => '${actressPerfIndexPrefix}${table}_${columns.first}';

  /// 建索引语句（IF NOT EXISTS 幂等）。
  String get statement {
    final cols = [
      for (var i = 0; i < columns.length; i++)
        if (i == 0 && firstColumnDesc) '${columns[i]} DESC' else columns[i],
    ];
    return 'CREATE INDEX IF NOT EXISTS $name ON $table(${cols.join(', ')})';
  }
}

/// 补建目标全集（顺序即建序）：名单归并与头像取行靠
/// actresses(name)；作品数聚合与按演员过滤靠
/// video_actress(cate_id)；分类清单/过滤靠
/// video_category(main_category)（vod_id 由行 id 附带、单列
/// 即覆盖）；标签同理；详情取线靠 video_play_urls(vod_id)
/// （已知库形主键首列即 vod_id、多半已覆盖，判定会跳过）；
/// 作品墙/首页最新按 vod_pubdate DESC 出序靠
/// videos(vod_pubdate DESC, vod_id)（母库实测：无此索引首
/// 页最新 946ms、建后 22ms，同窗对比；vod_pubdate 是可选
/// 列、无此列的库形不建，见 hasPubdateColumn）。
const actressPerfIndexTargets = [
  ActressPerfIndexTarget('actresses', ['name']),
  ActressPerfIndexTarget('video_actress', ['cate_id']),
  ActressPerfIndexTarget('video_category', ['main_category']),
  ActressPerfIndexTarget('video_tag', ['tag_name']),
  ActressPerfIndexTarget('video_play_urls', ['vod_id']),
  ActressPerfIndexTarget(
    'videos',
    ['vod_pubdate', 'vod_id'],
    firstColumnDesc: true,
  ),
];

/// 覆盖判定（纯函数）：[coveredFirstColumns] 是「表→既有索引
/// 首列集」（含主键自动索引的首列）。目标表不存在、或首列
/// 已被任一既有索引覆盖的，不再重复建。videos 排序索引只在
/// 库形真有 vod_pubdate 列时才列入（无此列的库作品墙走
/// vod_id 出序、建了反而报错）。
List<ActressPerfIndexTarget> actressPerfIndexesToBuild({
  required Set<String> tables,
  required Map<String, Set<String>> coveredFirstColumns,
  bool hasPubdateColumn = false,
}) {
  return [
    for (final target in actressPerfIndexTargets)
      if (tables.contains(target.table) &&
          (target.table != 'videos' || hasPubdateColumn) &&
          !(coveredFirstColumns[target.table]?.contains(target.columns.first) ??
              false))
        target,
  ];
}

/// videos 表有没有 vod_pubdate 列（排序索引的建序前提）。
Future<bool> actressVideosHasPubdateColumn(ActressIndexQueryFn query) async {
  final rows = await query('PRAGMA table_info(videos)');
  return rows.any((r) => '${r['name'] ?? ''}' == 'vod_pubdate');
}

/// 补建结果（建成哪些、跳过哪些、错在哪——调用方只记不用拦）。
class ActressIndexEnsureResult {
  const ActressIndexEnsureResult({
    this.built = const [],
    this.analyzed = false,
    this.error,
  });

  /// 本次实际执行的建索引语句（目标名）。
  final List<String> built;

  /// ANALYZE 是否跑过。
  final bool analyzed;

  /// 整体失败原因（单条失败只记首条、其余照常）。
  final String? error;

  bool get ok => error == null;
}

/// 读既有索引首列覆盖（表 → 首列集）：PRAGMA index_list 列出
/// 全部索引（含 sqlite_autoindex 主键索引），index_info 取
/// 首列。PRAGMA 的表名不接受绑定参数，表名来自固定目标集、
/// 非外部输入，拼接安全。
Future<Map<String, Set<String>>> actressIndexCoveredFirstColumns(
  ActressIndexQueryFn query,
) async {
  final covered = <String, Set<String>>{};
  for (final target in actressPerfIndexTargets) {
    final list = await query('PRAGMA index_list(${target.table})');
    final firsts = <String>{};
    for (final row in list) {
      final indexName = '${row['name'] ?? ''}';
      if (indexName.isEmpty) continue;
      final info = await query('PRAGMA index_info($indexName)');
      if (info.isNotEmpty) {
        final first = '${info.first['name'] ?? ''}';
        if (first.isNotEmpty) firsts.add(first);
      }
    }
    if (firsts.isNotEmpty) covered[target.table] = firsts;
  }
  return covered;
}

/// 索引地板是否已齐（读层懒补判据，纯读不写）：待补清单为空
/// 即齐。读不到（老库形异常）按不齐处理，让可写通道去试。
Future<bool> actressPerfIndexCoverageComplete(ActressIndexQueryFn query) async {
  final tableRows = await query(
    "SELECT name FROM sqlite_master WHERE type='table'",
  );
  final tables = {for (final r in tableRows) '${r['name'] ?? ''}'};
  final covered = await actressIndexCoveredFirstColumns(query);
  return actressPerfIndexesToBuild(
    tables: tables,
    coveredFirstColumns: covered,
    hasPubdateColumn: await actressVideosHasPubdateColumn(query),
  ).isEmpty;
}

/// 补建索引 + ANALYZE（可写连接上调）：逐条执行、单条失败
/// 记下继续；全程不抛——索引是优化不是正确性前提，失败降级
/// 为「无索引可用」由调用方记日志，不挡导入/打开。
Future<ActressIndexEnsureResult> ensureActressPerfIndexes({
  required ActressIndexQueryFn query,
  required ActressIndexExecuteFn execute,
}) async {
  final built = <String>[];
  String? firstError;
  var analyzed = false;
  try {
    final tableRows = await query(
      "SELECT name FROM sqlite_master WHERE type='table'",
    );
    final tables = {for (final r in tableRows) '${r['name'] ?? ''}'};
    final covered = await actressIndexCoveredFirstColumns(query);
    final targets = actressPerfIndexesToBuild(
      tables: tables,
      coveredFirstColumns: covered,
      hasPubdateColumn: await actressVideosHasPubdateColumn(query),
    );
    for (final target in targets) {
      try {
        await execute(target.statement);
        built.add(target.name);
      } catch (e) {
        firstError ??= '$e';
      }
    }
    if (targets.isNotEmpty || built.isNotEmpty) {
      try {
        await execute('ANALYZE');
        analyzed = true;
      } catch (e) {
        firstError ??= '$e';
      }
    }
  } catch (e) {
    firstError ??= '$e';
  }
  return ActressIndexEnsureResult(
    built: built,
    analyzed: analyzed,
    error: firstError,
  );
}

/// 对一个库文件补建索引（自开可写连接、完事关）：导入定版
/// （临时库换库前）与读层存量补建共用。全程不抛——失败只回
/// 结果里的 error，调用方记日志即可，不挡导入/打开。
Future<ActressIndexEnsureResult> ensureActressPerfIndexesOnFile(
  String path,
) async {
  Database? db;
  try {
    db = await openDatabase(path, singleInstance: false);
    final database = db;
    return await ensureActressPerfIndexes(
      query: (sql, [args]) => database.rawQuery(sql, args),
      execute: (sql) => database.execute(sql),
    );
  } catch (e) {
    return ActressIndexEnsureResult(error: '$e');
  } finally {
    try {
      await db?.close();
    } catch (_) {}
  }
}
