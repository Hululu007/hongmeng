import 'dart:io';

import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'package:ds_player/services/binary_plugin/service_manager.dart';
import 'package:ds_player/services/site/detail_enrich_service.dart'
    show avCodeKeyOf;

import 'actress_auto_mount.dart';
import 'actress_db_import.dart';
import 'actress_db_indexes.dart';
import 'actress_derived_tables.dart';
import 'actress_generic_db.dart';
import 'actress_library_version.dart';
import 'actress_models.dart';
import 'actress_prefs.dart';

/// 演员库工作库（多源合映规格单第八节）：激活的库按解析序定——
/// 导入落槽的私有槽文件 `女优库.db`（应用文档目录）恒优先；
/// 槽空时走标准位置自动挂载（手机根 `MYTV/db/`，用户
/// 2026-12-04 令对齐鸿蒙番茄）：候选逐个只读校验、首个过关
/// 者原地只读直开，不复制不搬数据。库只读消费：内容变更只
/// 经换库文件（重新导入顶替）或换标准位置的文件，本层没有
/// 任何同步/写库功能（索引补建只写槽文件、永不写外部文件）。
///
/// 结构分流：完整库（videos + video_category/video_tag 副表）
/// 与瘦身库（videos 行内 category/tags 两列）同口径出数，查询
/// 层按 [ActressDbShape] 探明的结构拼 SQL，页面无感。
///
/// 查询函数全部走可注入的 [ActressQueryFn]（生产绑 sqflite
/// rawQuery，测试绑假实现），SQL 拼装与行映射可独立验证；
/// 真 SQLite 执行待工具链/真机验（见 REPORT_ACTRESS 未验清单）。

/// 查询函数形态（sqflite rawQuery 同形状）。
typedef ActressQueryFn = Future<List<Map<String, Object?>>> Function(
  String sql, [
  List<Object?>? arguments,
]);

/// sqflite 连接 → 查询函数。
ActressQueryFn actressQueryFnOf(Database db) =>
    (sql, [args]) => db.rawQuery(sql, args);

/// 库结构探明结果（开库时探一次、随连接缓存）。
class ActressDbShape {
  const ActressDbShape({
    required this.slim,
    required this.tables,
    required this.videoColumns,
    required this.actressColumns,
  });

  /// 瘦身结构（行内 category/tags、无副表）。
  final bool slim;

  /// 全部表名集。
  final Set<String> tables;

  /// videos 表列名集（小写）。
  final Set<String> videoColumns;

  /// actresses 表列名集（小写）。
  final Set<String> actressColumns;

  bool get hasVideoCategory => tables.contains('video_category');
  bool get hasVideoTag => tables.contains('video_tag');

  /// 派生表在位（性能批：瘦身库导入/开库时补建，见
  /// actress_derived_tables.dart；探不到就走降级口径）。
  bool get hasDerivedVideoTag => tables.contains(actressDerivedVideoTagTable);
  bool get hasDerivedTagCounts =>
      tables.contains(actressDerivedTagCountsTable);
  bool get hasDerivedCateCategory =>
      tables.contains(actressDerivedCateCategoryTable);
  bool get hasPubdate => videoColumns.contains('vod_pubdate');
  bool get hasContent => videoColumns.contains('vod_content');
  bool get hasScore => videoColumns.contains('score');

  /// 剧照列（瘦身库把剧照留在行内；列名各批不一，宽容探）。
  String? get stillsColumn {
    for (final c in const [
      'stills',
      'vod_stills',
      'preview_images',
      'previews',
      'images',
    ]) {
      if (videoColumns.contains(c)) return c;
    }
    return null;
  }
}

/// 头像地址有效性（纯函数）：http(s) 且不是裸域名根——母库里
/// 同名演员有多行，其中一行的头像是 `https://v.hersav.me/`
/// 这类裸根地址（实拉 404），名单/详情取到它就画占位。路径为
/// 空或仅「/」的一律判无效，页面宁可留空走在线补位。
bool actressAvatarLooksValid(String url) {
  final text = url.trim();
  if (!text.startsWith('http://') && !text.startsWith('https://')) {
    return false;
  }
  final uri = Uri.tryParse(text);
  if (uri == null || uri.host.isEmpty) return false;
  final path = uri.path.trim();
  return path.isNotEmpty && path != '/';
}

String _ident(String name) => '"${name.replaceAll('"', '""')}"';

String _text(Object? v) => v?.toString().trim() ?? '';

int _int(Object? v) => (v as num?)?.toInt() ?? 0;

/// 探结构：表清单 + videos/actresses 列 + 瘦身判定（schema_meta
/// 标记优先、结构特征兜底，与 isSlimLibraryDb 同口径）。
Future<ActressDbShape> probeActressDbShape(ActressQueryFn q) async {
  final tableRows = await q(
    "SELECT name FROM sqlite_master WHERE type='table'",
  );
  final tables = {for (final r in tableRows) _text(r['name']).toLowerCase()};
  Future<Set<String>> columnsOf(String table) async {
    if (!tables.contains(table)) return const {};
    final rows = await q('PRAGMA table_info(${_ident(table)})');
    return {for (final r in rows) _text(r['name']).toLowerCase()};
  }

  final videoColumns = await columnsOf('videos');
  final actressColumns = await columnsOf('actresses');
  var slim = false;
  final info = await readActressLibraryVersion((sql) => q(sql));
  if (info.format.isNotEmpty) {
    slim = isSlimActressFormat(info.format);
  } else {
    slim = videoColumns.contains('category') &&
        videoColumns.contains('tags') &&
        !tables.contains('video_category');
  }
  return ActressDbShape(
    slim: slim,
    tables: tables,
    videoColumns: videoColumns,
    actressColumns: actressColumns,
  );
}

/// 库计数：作品/演员/播放地址三项，全是真入库行数（页头口径：
/// 名单计数只数真入库的，不掺在线数）。三项并行发（优化批，
/// 口径不变）：旧形串行三趟，首页与管理页都白等两轮往返。
Future<ActressCounts> actressCounts(ActressQueryFn q) async {
  Future<int> count(String sql) async {
    final rows = await q(sql);
    return rows.isEmpty ? 0 : _int(rows.first.values.first);
  }

  final values = await Future.wait([
    count('SELECT COUNT(*) FROM videos'),
    count('SELECT COUNT(*) FROM actresses'),
    count('SELECT COUNT(*) FROM video_play_urls'),
  ]);
  return ActressCounts(
    videos: values[0],
    actresses: values[1],
    playUrls: values[2],
  );
}

/// 名单分页：同名演员显示层合并（2026-11-27 全线口径：数取该
/// 名字下全部关联之和——合并行 works = 各 cate_id 作品数合计，
/// 不相加重复计数以外的口径与凡人汇总表一致到「按名字归并」；
/// 头像在同名多行里优先取图片形态地址：子查询按路径深度排序
/// （斜杠越多越像图片文件，裸域名根排最后），映射时再过
/// [actressAvatarLooksValid] 滤掉裸根坏行）。排序：默认作品数
/// 多在前、同数按名；[sort] 可切按姓名（演员库设置项
/// ActressPrefs）。
///
/// 作品数口径 2026-12-02 优化批改预聚合形态（结果不变）：旧形
/// 每行跑一个相关子查询（按名反查 cate_id 集再数关联行），
/// 排序前要对全部名字逐个算、且 actresses 无 name 索引时每
/// 个子查询全表扫——新形先按 cate_id 一遍聚合再按名汇总
/// （cate_id 是 actresses 主键、一 cate 只属一个名字，逐
/// cate 计数按名求和与旧 IN 计数恒等，母库实测对拍一致）；
/// 行集改 DISTINCT name 派生表，头像子查询只对输出行（≤一
/// 页）执行、走 actresses(name) 索引。
Future<List<ActressPerson>> actressRoster(
  ActressQueryFn q, {
  int offset = 0,
  int limit = 60,
  String query = '',
  ActressRosterSort sort = ActressRosterSort.worksDesc,
}) async {
  final where = query.trim().isEmpty ? '' : 'WHERE n.name LIKE ?';
  final orderBy = switch (sort) {
    ActressRosterSort.worksDesc => 'works DESC, name ASC',
    ActressRosterSort.nameAsc => 'name ASC',
  };
  final rows = await q(
    'SELECT n.name AS name, '
    '(SELECT av.avatar FROM actresses av '
    "WHERE av.name = n.name AND av.avatar LIKE 'http%' "
    "ORDER BY (LENGTH(av.avatar) - LENGTH(REPLACE(av.avatar, '/', ''))) DESC, "
    'LENGTH(av.avatar) DESC LIMIT 1) AS avatar, '
    'COALESCE(w.works, 0) AS works '
    'FROM (SELECT DISTINCT name FROM actresses) n '
    'LEFT JOIN (SELECT ac.name AS name, SUM(c.cnt) AS works '
    'FROM (SELECT cate_id, COUNT(*) AS cnt FROM video_actress '
    'GROUP BY cate_id) c '
    'JOIN actresses ac ON ac.cate_id = c.cate_id '
    'GROUP BY ac.name) w ON w.name = n.name '
    '$where '
    'ORDER BY $orderBy LIMIT ? OFFSET ?',
    [
      if (query.trim().isNotEmpty) '%${query.trim()}%',
      limit,
      offset,
    ],
  );
  return [
    for (final r in rows)
      ActressPerson(
        name: _text(r['name']),
        avatar: actressAvatarLooksValid(_text(r['avatar']))
            ? _text(r['avatar'])
            : '',
        works: _int(r['works']),
      ),
  ];
}

/// 排行榜本地序比较（对齐鸿蒙番茄 compareActressRank 的退化
/// 形）：参考口径是名气分（MissAV/who's 名次∈[1,1000] 取
/// 1001−名次、潮流推荐 +50）＋作品分（min(作品数, 500)），
/// 同分再比作品数、名字。本壳 slim 库没有名次/推荐字段
/// （actresses 只有 name/avatar/cate_id），名气分恒缺位、
/// 作品分与作品数同序——比较退化为作品数降序、同数名字
/// 升序。不编名次数据，差异如实登记（对齐批报告）。
int compareActressRankLocal(ActressPerson a, ActressPerson b) {
  final byWorks = b.works.compareTo(a.works);
  return byWorks != 0 ? byWorks : a.name.compareTo(b.name);
}

/// 排行榜本地段全量名单（不分页读尽）：排行榜本地段要整段
/// 在前，分页截断会把榜尾的人吞掉（hmtomato 的
/// allPersonsForRanking 同为全量只读）。聚合口径与
/// [actressRoster] 恒等（按 cate 预聚合再按名汇总、头像取图
/// 形态优先），只去掉 LIMIT/WHERE；序由
/// [compareActressRankLocal] 在 Dart 侧钉（比较器单点）。
Future<List<ActressPerson>> actressAllPersonsForRanking(
  ActressQueryFn q,
) async {
  final rows = await q(
    'SELECT n.name AS name, '
    '(SELECT av.avatar FROM actresses av '
    "WHERE av.name = n.name AND av.avatar LIKE 'http%' "
    "ORDER BY (LENGTH(av.avatar) - LENGTH(REPLACE(av.avatar, '/', ''))) DESC, "
    'LENGTH(av.avatar) DESC LIMIT 1) AS avatar, '
    'COALESCE(w.works, 0) AS works '
    'FROM (SELECT DISTINCT name FROM actresses) n '
    'LEFT JOIN (SELECT ac.name AS name, SUM(c.cnt) AS works '
    'FROM (SELECT cate_id, COUNT(*) AS cnt FROM video_actress '
    'GROUP BY cate_id) c '
    'JOIN actresses ac ON ac.cate_id = c.cate_id '
    'GROUP BY ac.name) w ON w.name = n.name',
  );
  final out = [
    for (final r in rows)
      ActressPerson(
        name: _text(r['name']),
        avatar: actressAvatarLooksValid(_text(r['avatar']))
            ? _text(r['avatar'])
            : '',
        works: _int(r['works']),
      ),
  ]..sort(compareActressRankLocal);
  return out;
}

/// 分类内名单分页（名单页分类页签用）：只列在该分类下有作品
/// 的演员，works = 她在该分类内的真入库作品数（同名归并、
/// 头像取行口径与 [actressRoster] 一致）；分类谓词与
/// [actressWorks] 同口径按库形分流，无分类列的库形返回空。
Future<List<ActressPerson>> actressRosterInCategory(
  ActressQueryFn q,
  ActressDbShape shape, {
  required String category,
  int offset = 0,
  int limit = 60,
}) async {
  // 瘦身库派生「演员×分类计数」在位：内层按演员数关联行那
  // 一步换成派生小表直读（cnt 按构造与原 COUNT(*) 逐值相
  // 等），其余结构（同名归并、头像子查询、works 排序）与下
  // 面原口径一字不动（slim3 母库全量对拍 27,659 行差 0；
  // 耗时 479~503ms → 156~210ms，未补索引的存量库上原口径
  // 4.6~5.7 秒）。不在位退回原口径。
  if (shape.slim && shape.hasDerivedCateCategory) {
    final rows = await q(
      'SELECT n.name AS name, '
      '(SELECT av.avatar FROM actresses av '
      "WHERE av.name = n.name AND av.avatar LIKE 'http%' "
      "ORDER BY (LENGTH(av.avatar) - LENGTH(REPLACE(av.avatar, '/', ''))) DESC, "
      'LENGTH(av.avatar) DESC LIMIT 1) AS avatar, '
      'w.works AS works '
      'FROM (SELECT DISTINCT name FROM actresses) n '
      'JOIN (SELECT ac.name AS name, SUM(d.cnt) AS works '
      'FROM $actressDerivedCateCategoryTable d '
      'JOIN actresses ac ON ac.cate_id = d.cate_id '
      'WHERE d.category = ? '
      'GROUP BY ac.name) w ON w.name = n.name '
      'ORDER BY works DESC, name ASC LIMIT ? OFFSET ?',
      [category, limit, offset],
    );
    return [
      for (final r in rows)
        ActressPerson(
          name: _text(r['name']),
          avatar: actressAvatarLooksValid(_text(r['avatar']))
              ? _text(r['avatar'])
              : '',
          works: _int(r['works']),
        ),
    ];
  }
  final String categoryClause;
  if (shape.slim && shape.videoColumns.contains('category')) {
    categoryClause = 'v.category = ?';
  } else if (shape.hasVideoCategory) {
    categoryClause =
        'v.vod_id IN (SELECT vod_id FROM video_category '
        'WHERE main_category = ?)';
  } else if (shape.videoColumns.contains('type_name')) {
    categoryClause = 'v.type_name = ?';
  } else {
    return const [];
  }
  // 作品数与行集同源一遍预聚合（优化批，口径同 actressRoster
  // 注释）：先按 cate 数该分类内关联行、再按名汇总；行集 =
  // 汇总表里有的名字（= 旧 EXISTS 口径），参数只剩一份。
  final rows = await q(
    'SELECT n.name AS name, '
    '(SELECT av.avatar FROM actresses av '
    "WHERE av.name = n.name AND av.avatar LIKE 'http%' "
    "ORDER BY (LENGTH(av.avatar) - LENGTH(REPLACE(av.avatar, '/', ''))) DESC, "
    'LENGTH(av.avatar) DESC LIMIT 1) AS avatar, '
    'w.works AS works '
    'FROM (SELECT DISTINCT name FROM actresses) n '
    'JOIN (SELECT ac.name AS name, SUM(c.cnt) AS works '
    'FROM (SELECT va.cate_id AS cate_id, COUNT(*) AS cnt '
    'FROM video_actress va '
    'JOIN videos v ON v.vod_id = va.vod_id '
    'WHERE $categoryClause GROUP BY va.cate_id) c '
    'JOIN actresses ac ON ac.cate_id = c.cate_id '
    'GROUP BY ac.name) w ON w.name = n.name '
    'ORDER BY works DESC, name ASC LIMIT ? OFFSET ?',
    [category, limit, offset],
  );
  return [
    for (final r in rows)
      ActressPerson(
        name: _text(r['name']),
        avatar: actressAvatarLooksValid(_text(r['avatar']))
            ? _text(r['avatar'])
            : '',
        works: _int(r['works']),
      ),
  ];
}

/// 分类清单（名 + 作品数，数多在前）：完整库走 video_category
/// 副表（空时退 videos.type_name），瘦身库走行内 category 列。
Future<List<({String name, int count})>> actressCategories(
  ActressQueryFn q,
  ActressDbShape shape,
) async {
  Future<List<({String name, int count})>> byColumn(
    String table,
    String column,
  ) async {
    final rows = await q(
      'SELECT ${_ident(column)} AS name, COUNT(*) AS c FROM ${_ident(table)} '
      'GROUP BY 1 ORDER BY c DESC LIMIT 300',
    );
    return [
      for (final r in rows)
        if (_text(r['name']).isNotEmpty)
          (name: _text(r['name']), count: _int(r['c'])),
    ];
  }

  if (shape.slim) {
    if (shape.videoColumns.contains('category')) {
      return byColumn('videos', 'category');
    }
    return const [];
  }
  if (shape.hasVideoCategory) {
    final out = await byColumn('video_category', 'main_category');
    if (out.isNotEmpty) return out;
  }
  if (shape.videoColumns.contains('type_name')) {
    return byColumn('videos', 'type_name');
  }
  return const [];
}

/// 标签清单（名 + 作品数）：完整库走 video_tag 副表；瘦身库
/// 优先走派生计数小表（导入/开库补建的真计数——抽样口径曾
/// 把单体作品显示成 3,709 部、真数 180,503，性能批实测）；
/// 派生不在位才退回抽样 5000 行 Dart 侧拆分计数（降级口径，
/// 标签云是导航辅助）。
Future<List<({String name, int count})>> actressTags(
  ActressQueryFn q,
  ActressDbShape shape, {
  int limit = 200,
}) async {
  if (!shape.slim && shape.hasVideoTag) {
    final rows = await q(
      'SELECT tag_name AS name, COUNT(*) AS c FROM video_tag '
      'GROUP BY 1 ORDER BY c DESC LIMIT ?',
      [limit],
    );
    return [
      for (final r in rows)
        if (_text(r['name']).isNotEmpty)
          (name: _text(r['name']), count: _int(r['c'])),
    ];
  }
  if (shape.slim && shape.hasDerivedTagCounts) {
    final rows = await q(
      'SELECT tag_name AS name, cnt AS c FROM '
      '$actressDerivedTagCountsTable ORDER BY c DESC LIMIT ?',
      [limit],
    );
    return [
      for (final r in rows)
        if (_text(r['name']).isNotEmpty)
          (name: _text(r['name']), count: _int(r['c'])),
    ];
  }
  if (shape.slim && shape.videoColumns.contains('tags')) {
    final rows = await q(
      "SELECT tags FROM videos WHERE tags IS NOT NULL AND tags <> '' "
      'LIMIT 5000',
    );
    final counts = <String, int>{};
    for (final r in rows) {
      for (final tag in splitActressTags(_text(r['tags']))) {
        counts[tag] = (counts[tag] ?? 0) + 1;
      }
    }
    final out = [
      for (final e in counts.entries) (name: e.key, count: e.value),
    ]..sort((a, b) => b.count.compareTo(a.count));
    return out.take(limit).toList();
  }
  return const [];
}

/// 标签串拆分已下沉到 actress_derived_tables.dart（派生表
/// 构建与查询层共用同一实现），本文件经 import 消费。

/// 副表过滤（分类/标签）的 EXISTS/IN 形态分界（成员数）：
/// 见 actressWorks 内的实测注记。
const actressWorksExistsThreshold = 20000;

/// 作品分页（分类/标签/演员/搜索四种过滤可叠加其一，页面每次
/// 只给一种）：排序有发行日期列时按日期倒序，否则按 vod_id。
/// [afterVodId] 是键集分页游标（上页末行 vod_id）：只在
/// vod_id 单键出序的库形生效，见函数内注记。
Future<List<ActressWork>> actressWorks(
  ActressQueryFn q,
  ActressDbShape shape, {
  String category = '',
  String tag = '',
  String actressName = '',
  String search = '',
  int offset = 0,
  int limit = 60,
  String? afterVodId,
}) async {
  final clauses = <String>[];
  final args = <Object?>[];
  final keyword = search.trim();

  // 副表过滤按成员密度分形态（优化批母库实测定案）：成员多
  // 时 IN 形要物化整集再逐行回表＋临时排序（「有码」25 万
  // 成员实测 43 秒起、忙时 240 秒未完），EXISTS 形顺
  // vod_pubdate 索引出序、逐行主键探副表、攒满一页即停
  // （0.4 秒）；成员少时反过来——EXISTS 要顺索引走大半库
  // （153 成员实测 2.7 秒），IN 形探针＋小排序更快（0.14
  // 秒）。先走副表索引数一遍成员（毫秒级），过线走 EXISTS。
  Future<int> memberCount(String sql, String value) async {
    final rows = await q(sql, [value]);
    return rows.isEmpty ? 0 : _int(rows.first.values.first);
  }

  if (category.isNotEmpty) {
    if (shape.slim && shape.videoColumns.contains('category')) {
      clauses.add('v.category = ?');
      args.add(category);
    } else if (shape.hasVideoCategory) {
      final members = await memberCount(
        'SELECT COUNT(*) FROM video_category WHERE main_category = ?',
        category,
      );
      clauses.add(
        members >= actressWorksExistsThreshold
            ? 'EXISTS (SELECT 1 FROM video_category vc '
                  'WHERE vc.vod_id = v.vod_id AND vc.main_category = ?)'
            : 'v.vod_id IN (SELECT vod_id FROM video_category '
                  'WHERE main_category = ?)',
      );
      args.add(category);
    } else if (shape.videoColumns.contains('type_name')) {
      clauses.add('v.type_name = ?');
      args.add(category);
    }
  }
  if (tag.isNotEmpty) {
    if (!shape.slim && shape.hasVideoTag) {
      final members = await memberCount(
        'SELECT COUNT(*) FROM video_tag WHERE tag_name = ?',
        tag,
      );
      clauses.add(
        members >= actressWorksExistsThreshold
            ? 'EXISTS (SELECT 1 FROM video_tag vt '
                  'WHERE vt.vod_id = v.vod_id AND vt.tag_name = ?)'
            : 'v.vod_id IN (SELECT vod_id FROM video_tag '
                  'WHERE tag_name = ?)',
      );
      args.add(tag);
    } else if (shape.slim && shape.hasDerivedVideoTag) {
      // 瘦身库派生标签成员表在位：与完整库副表同规走密度
      // 分治（精确成员口径）；不在位才退回下面的 LIKE 扫。
      final members = await memberCount(
        'SELECT COUNT(*) FROM $actressDerivedVideoTagTable '
        'WHERE tag_name = ?',
        tag,
      );
      clauses.add(
        members >= actressWorksExistsThreshold
            ? 'EXISTS (SELECT 1 FROM $actressDerivedVideoTagTable dt '
                  'WHERE dt.vod_id = v.vod_id AND dt.tag_name = ?)'
            : 'v.vod_id IN (SELECT vod_id FROM $actressDerivedVideoTagTable '
                  'WHERE tag_name = ?)',
      );
      args.add(tag);
    } else if (shape.slim && shape.videoColumns.contains('tags')) {
      clauses.add('v.tags LIKE ?');
      args.add('%$tag%');
    }
  }
  if (actressName.isNotEmpty) {
    clauses.add(
      'v.vod_id IN (SELECT va.vod_id FROM video_actress va '
      'JOIN actresses a ON a.cate_id = va.cate_id WHERE a.name = ?)',
    );
    args.add(actressName);
  }
  if (keyword.isNotEmpty) {
    final like = '%$keyword%';
    final key = avCodeKeyOf(keyword);
    clauses.add('(v.title LIKE ? OR v.vod_id LIKE ? OR v.vod_id LIKE ?)');
    args.addAll([like, like, '%$key%']);
  }
  // 键集分页（分类点击性能批）：出序为 vod_id 单键（无发行
  // 日期列的库形）时，页游标＝上页末行 vod_id，谓词
  // v.vod_id > ? 与 OFFSET 分页逐行同序（vod_id 是主键、
  // 全序唯一），深页成本恒定（slim3 母库实测：分类深页
  // OFFSET 24 万行 0.44~1.0 秒、标签 LIKE 深页每页重扫；
  // 键集 10 毫秒级）。有 vod_pubdate 出序的库形排序两键含
  // 可空日期、游标非全序，游标忽略、仍走 OFFSET（口径不变）。
  final useKeyset = afterVodId != null && !shape.hasPubdate;
  if (useKeyset) {
    clauses.add('v.vod_id > ?');
    args.add(afterVodId);
  }
  final select = <String>[
    'v.vod_id AS vod_id',
    'v.title AS title',
    'v.pic_url AS pic_url',
    if (shape.videoColumns.contains('vod_remarks'))
      'v.vod_remarks AS vod_remarks',
    if (shape.hasPubdate) 'v.vod_pubdate AS vod_pubdate',
    if (shape.videoColumns.contains('vod_year')) 'v.vod_year AS vod_year',
    if (shape.videoColumns.contains('type_name'))
      'v.type_name AS type_name',
    if (shape.slim && shape.videoColumns.contains('category'))
      'v.category AS category',
  ];
  // 搜索分支钉死扫描计划（优化批实测）：有 vod_pubdate 索引
  // 时规划器爱顺索引出序逐行验 LIKE——命中稀疏在新片区时要
  // 走大半库逐行回表（SSIS 母库实测：2025 年后命中为 0、顺
  // 索引走 52 秒起），全表扫＋临时排序反而稳（1.1 秒）。带
  // 关键词且按日期出序时给 videos 记 NOT INDEXED（只禁
  // videos 自身索引，副表 EXISTS/IN 探针不受影响）。
  final fromTable = keyword.isNotEmpty && shape.hasPubdate
      ? 'videos v NOT INDEXED'
      : 'videos v';
  final rows = await q(
    'SELECT ${select.join(', ')} FROM $fromTable '
    '${clauses.isEmpty ? '' : 'WHERE ${clauses.join(' AND ')}'} '
    'ORDER BY ${shape.hasPubdate ? 'v.vod_pubdate DESC, ' : ''}v.vod_id ASC '
    'LIMIT ? OFFSET ?',
    [...args, limit, useKeyset ? 0 : offset],
  );
  return [
    for (final r in rows)
      ActressWork(
        vodId: _text(r['vod_id']),
        title: _text(r['title']),
        picUrl: resolveCoverUrl(r['pic_url']),
        remarks: _text(r['vod_remarks']),
        pubdate: _text(r['vod_pubdate']),
        year: _text(r['vod_year']),
        category: _text(r['category']).isNotEmpty
            ? _text(r['category'])
            : _text(r['type_name']),
      ),
  ];
}

/// 作品详情：库行全字段 + 播放线 + 磁力 + 演员 + 分类/标签/剧照。
/// 查无此作品返回 null。
Future<
  ({
    ActressWork work,
    List<ActressPlayLine> lines,
    List<ActressMagnet> magnets,
  })?
>
actressWorkDetail(
  ActressQueryFn q,
  ActressDbShape shape,
  String vodId,
) async {
  final rows = await q('SELECT * FROM videos WHERE vod_id = ?', [vodId]);
  if (rows.isEmpty) return null;
  final row = rows.first;
  String col(String name) =>
      shape.videoColumns.contains(name) ? _text(row[name]) : '';

  // 演员（关联表 → actresses）。
  var actresses = <ActressPerson>[];
  if (shape.tables.contains('video_actress')) {
    final people = await q(
      'SELECT a.cate_id AS cate_id, a.name AS name, a.avatar AS avatar '
      'FROM video_actress va JOIN actresses a ON a.cate_id = va.cate_id '
      'WHERE va.vod_id = ? ORDER BY a.name',
      [vodId],
    );
    actresses = [
      for (final r in people)
        ActressPerson(
          name: _text(r['name']),
          avatar: actressAvatarLooksValid(_text(r['avatar']))
              ? _text(r['avatar'])
              : '',
          cateId: _text(r['cate_id']),
        ),
    ];
  }
  // 分类：副表优先，其次瘦身行内列，再次 type_name。
  var category = '';
  if (shape.hasVideoCategory) {
    final cats = await q(
      'SELECT main_category FROM video_category WHERE vod_id = ?',
      [vodId],
    );
    if (cats.isNotEmpty) category = _text(cats.first['main_category']);
  }
  if (category.isEmpty && shape.slim) category = col('category');
  if (category.isEmpty) category = col('type_name');
  // 标签：副表或瘦身行内串。
  var tags = <String>[];
  if (!shape.slim && shape.hasVideoTag) {
    final tagRows = await q(
      'SELECT tag_name FROM video_tag WHERE vod_id = ? ORDER BY tag_name',
      [vodId],
    );
    tags = [for (final r in tagRows) _text(r['tag_name'])];
  } else if (shape.slim) {
    tags = splitActressTags(col('tags'));
  }
  // 剧照：行内剧照列（打包串拆分，只留 http 地址）。
  var stills = <String>[];
  final stillsCol = shape.stillsColumn;
  if (stillsCol != null) {
    stills = [
      for (final part in col(stillsCol).split(RegExp(r'[,\n#|]+')))
        if (part.trim().startsWith('http')) part.trim(),
    ];
  }
  // 播放线与磁力：副表逐行 + 行内 m3u8_url + vod_play_url 拆集。
  final lines = <ActressPlayLine>[];
  final magnets = <ActressMagnet>[];
  void addRaw(String label, String rawUrl) {
    final url = rawUrl.trim();
    if (url.isEmpty) return;
    if (url.toLowerCase().startsWith('magnet:')) {
      if (!magnets.any((m) => m.url == url)) {
        magnets.add(ActressMagnet(url: url, source: '本地库'));
      }
      return;
    }
    final extracted = extractPlayUrl(url);
    if (extracted.isEmpty) return;
    if (lines.any((l) => l.url == extracted)) return;
    lines.add(
      ActressPlayLine(
        label: label,
        url: extracted,
        source: '本地库',
        // 网页形态判与在线线同口径（DB 优化批补缺环）：库里
        // 存的若是详情页地址而非媒体直链，打 webPage 标——
        // 播放时按 label 来源名回源解析、解不出走诚实文案，
        // 不再把网页地址当直链塞内核/被探活误判已失效。
        webPage: actressEpisodeIsWebPage(label, extracted),
      ),
    );
  }

  if (shape.tables.contains('video_play_urls')) {
    final urlRows = await q(
      'SELECT play_url, play_from FROM video_play_urls '
      'WHERE vod_id = ? ORDER BY play_from, play_url',
      [vodId],
    );
    for (final r in urlRows) {
      final from = _text(r['play_from']);
      addRaw(from.isEmpty ? '本地库' : from, _text(r['play_url']));
    }
  }
  addRaw('本地库', col('m3u8_url'));
  if (shape.videoColumns.contains('vod_play_url')) {
    for (final ep in splitActressPlayField(col('vod_play_url'))) {
      addRaw(ep.displayName, ep.url);
    }
  }
  final work = ActressWork(
    vodId: vodId,
    title: _text(row['title']),
    picUrl: resolveCoverUrl(row['pic_url']),
    remarks: col('vod_remarks'),
    pubdate: col('vod_pubdate'),
    year: col('vod_year'),
    area: col('vod_area'),
    content: col('vod_content'),
    category: category,
    tags: tags,
    actresses: actresses,
    stills: stills,
  );
  return (work: work, lines: lines, magnets: magnets);
}

/// 工作库来源（解析序的结果）。
enum ActressLibrarySource {
  /// 导入落槽的私有库（恒优先）。
  slot,

  /// 标准位置 `MYTV/db/` 自动挂载直读。
  autoMount,

  /// 无可用库。
  none,
}

/// 标准位置里认不过的候选（留中文原因供本地库面如实显示，
/// 不静默吞——用户放错文件要能看见为什么没挂上）。
class ActressBadDbCandidate {
  const ActressBadDbCandidate({required this.path, required this.reason});

  final String path;
  final String reason;
}

/// 库解析结果（[ActressLibraryDb.resolveLibrary] 产出，实例内
/// 缓存、reload 后重解析）。
class ActressLibraryResolution {
  const ActressLibraryResolution({
    required this.source,
    this.path,
    this.badCandidates = const [],
  });

  final ActressLibrarySource source;

  /// 激活库的绝对路径（无库时为 null）。
  final String? path;

  /// 本趟解析里校验没过的候选（槽命中时不扫标准位置、恒空）。
  final List<ActressBadDbCandidate> badCandidates;

  bool get hasLibrary =>
      source != ActressLibrarySource.none && path != null;

  /// 状态行文案（本地库面口径）：来源一眼可辨。
  String get statusText => switch (source) {
    ActressLibrarySource.slot => '导入库（$slotFileLabel）',
    ActressLibrarySource.autoMount => '自动挂载：$path',
    ActressLibrarySource.none => '还没找到本地库',
  };

  static const slotFileLabel = '女优库.db';
}

/// 工作库持有者：解析（槽优先＋标准位置自动挂载）+ 只读连接
/// + 结构缓存 + 变更信号。全部页面经 [open] 单点取库，解析
/// 只在此一处扩展——没有第二本挂载账。
class ActressLibraryDb {
  ActressLibraryDb._();

  static final ActressLibraryDb instance = ActressLibraryDb._();

  /// 测试接缝：非 null 时用注入的文档目录代替 path_provider。
  static Future<Directory> Function()? debugDocumentsProvider;

  /// 测试接缝：非 null 时用注入目录代替标准位置 `MYTV/db`。
  static Future<Directory> Function()? debugAutoMountDirProvider;

  /// 槽文件名（与凡人工作库同名，双边通用口径）。
  static const String slotFileName = '女优库.db';

  Database? _db;
  ActressDbShape? _shape;
  ActressLibraryResolution? _resolution;

  /// 自动挂载校验通过的候选与其文件戳（戳不变免重验——
  /// validateActressLibrary 要全表计数，大库每开必验太贵；
  /// 戳变/换文件才重验，方向与 hmtomato 打开档案同理）。
  String? _validatedMountPath;
  String? _validatedMountStamp;

  /// 变更信号（导入换库/卸载后自增，页面 Obx 据此重拉）。
  final revision = 0.obs;

  Future<Directory> _documentsDir() {
    final provider = debugDocumentsProvider;
    if (provider != null) return provider();
    return getApplicationDocumentsDirectory();
  }

  /// 私有槽绝对路径。
  Future<String> slotPath() async {
    final dir = await _documentsDir();
    return '${dir.path}/$slotFileName';
  }

  /// 槽里有没有库文件（页面空态判定）。
  Future<bool> hasDbFile() async {
    try {
      final file = File(await slotPath());
      return await file.exists() && await file.length() > 0;
    } catch (_) {
      return false;
    }
  }

  /// 标准位置目录（手机根 `MYTV/db/`）：sdcard 根走
  /// [ServiceManager.resolveRoots] 既有口径，不另立一套。
  Future<Directory> _autoMountDir() async {
    final provider = debugAutoMountDirProvider;
    if (provider != null) return provider();
    final roots = await ServiceManager.resolveRoots();
    return Directory('${roots.sdcard}$actressAutoMountDirSuffix');
  }

  /// 最近一次解析结果（还没解析过为 null）。
  ActressLibraryResolution? get resolution => _resolution;

  /// 解析激活库（结果缓存，[reload] 后重解析）：槽文件优先
  /// （导入口径一字不动）；槽空才扫标准位置——候选逐个按
  /// [validateActressLibrary] 只读校验，首个过关者胜出；
  /// 校验结果按文件戳缓存（戳不变免重验）；没过的候选连
  /// 中文原因留在结果里供本地库面显示，不静默。
  Future<ActressLibraryResolution> resolveLibrary() async {
    final cached = _resolution;
    if (cached != null) return cached;
    final slot = await slotPath();
    final slotFile = File(slot);
    if (await slotFile.exists() && await slotFile.length() > 0) {
      return _resolution = ActressLibraryResolution(
        source: ActressLibrarySource.slot,
        path: slot,
      );
    }
    final bad = <ActressBadDbCandidate>[];
    try {
      final candidates = await scanActressAutoMountCandidates(
        await _autoMountDir(),
      );
      for (final path in candidates) {
        final stamp = await actressDbFileStampOf(path);
        if (_validatedMountPath == path && _validatedMountStamp == stamp) {
          return _resolution = ActressLibraryResolution(
            source: ActressLibrarySource.autoMount,
            path: path,
            badCandidates: bad,
          );
        }
        final reason = await _validateMountCandidate(path);
        if (reason == null) {
          _validatedMountPath = path;
          _validatedMountStamp = stamp;
          return _resolution = ActressLibraryResolution(
            source: ActressLibrarySource.autoMount,
            path: path,
            badCandidates: bad,
          );
        }
        bad.add(ActressBadDbCandidate(path: path, reason: reason));
      }
    } catch (_) {
      // 标准位置读不到（权限/平台异常）→ 按无库收口，坏候选
      // 已留痕的保留；页面走空态＋本地库面状态行，不崩。
    }
    return _resolution = ActressLibraryResolution(
      source: ActressLibrarySource.none,
      badCandidates: bad,
    );
  }

  /// 候选只读校验：过关返回 null，没过返回中文原因。校验全
  /// 程只读打开、验完即关，绝不写外部文件；认库口径与导入
  /// 同源（[validateActressLibrary]：必备四表＋作品/播放
  /// 地址 > 0）。
  Future<String?> _validateMountCandidate(String path) async {
    Database? db;
    try {
      db = await openDatabase(path, readOnly: true, singleInstance: false);
      await validateActressLibrary(SqfliteImportExecutor(db));
      return null;
    } on StateError catch (e) {
      return e.message;
    } catch (_) {
      return '文件打不开（可能已损坏，或还没给全部文件权限）';
    } finally {
      try {
        await db?.close();
      } catch (_) {}
    }
  }

  /// 打开只读连接（已开直接返回）；解析无库/打开失败返回
  /// null，页面按「还没导入数据库」空态处理，不抛错。
  Future<Database?> open() async {
    final existing = _db;
    if (existing != null) return existing;
    try {
      final resolved = await resolveLibrary();
      final path = resolved.path;
      if (path == null) return null;
      final file = File(path);
      if (!await file.exists() || await file.length() == 0) return null;
      var db = await openDatabase(path, readOnly: true, singleInstance: false);
      _shape = await probeActressDbShape(actressQueryFnOf(db));
      // 存量库（索引/派生补建批之前导入的）地板可能不齐：
      // 只读探一遍覆盖（索引＋派生表），不齐才走一次可写补
      // 建再重开——幂等、补完之后每次打开都是纯只读快路；
      // 补建通道出任何问题都不挡读库（关掉重开只读兜底，
      // 实在开不了才落外层无库）。补建是写操作：只许落在
      // 导入槽文件上，自动挂载的外部文件永不写（直读口径；
      // 派生不在位时查询层自有降级口径兜底）。
      if (resolved.source == ActressLibrarySource.slot) {
        try {
          final openedQuery = actressQueryFnOf(db);
          if (!await actressPerfIndexCoverageComplete(openedQuery) ||
              !await actressDerivedTablesComplete(openedQuery)) {
            await db.close();
            await ensureActressPerfIndexesOnFile(path);
            await ensureActressDerivedTablesOnFile(path);
            db = await openDatabase(
              path,
              readOnly: true,
              singleInstance: false,
            );
            _shape = await probeActressDbShape(actressQueryFnOf(db));
          }
        } catch (_) {
          try {
            await db.close();
          } catch (_) {}
          db = await openDatabase(
            path,
            readOnly: true,
            singleInstance: false,
          );
          _shape = await probeActressDbShape(actressQueryFnOf(db));
        }
      }
      _db = db;
      return db;
    } catch (_) {
      return null;
    }
  }

  /// 已探明的结构（open 成功后才有）。
  ActressDbShape? get shape => _shape;

  Future<void> close() async {
    try {
      await _db?.close();
    } catch (_) {}
    _db = null;
    _shape = null;
    // 解析一并失效（下次 open 重新解析；自动挂载的戳缓存
    // 留着，戳没变仍免重验）。
    _resolution = null;
  }

  /// 换库后重读：关旧连接、清结构缓存、发变更信号（下次 open
  /// 重新探新库结构）。
  Future<void> reload() async {
    await close();
    revision.value++;
  }
}
