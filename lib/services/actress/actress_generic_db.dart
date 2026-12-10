import 'package:sqflite/sqflite.dart';

import 'package:ds_player/utils/json_utils.dart';

import 'actress_models.dart';

/// 字段名启发式映射层（多源合映规格单第八节，自凡人 actress_generic_db
/// 移植）：外来库的表名、字段名不一定是女优库结构——先动态探
/// 结构（sqlite_master 列出所有表，每张表 PRAGMA table_info 列
/// 出字段），再按字段名启发式映射，不认死字段名。
///
/// 两处消费：
/// - .sql 导入归一化（actress_sql_import.dart）：探临时库结构、
///   挑作品表，再按角色列读行建成标准表；
/// - 挂载库读取（mounted_library.dart）：只认分类/标题/封面/
///   播放链接四样＋番号列，其余字段一律不读。
///
/// 字段名匹配：先归一化（全小写、去下划线/中划线/空格），再按
/// 关键词打分——精确全名最高分，含关键词按权重加分。实在认不
/// 出的表不猜、不静默丢数据，导入/挂载时报中文原因。

/// 通用映射的字段角色。
enum GenericDbRole { title, cover, playUrl, actress, code, category, date }

/// 字段名归一化：全小写、去下划线/中划线/空格（中英文同义词都
/// 在归一化后的名字上比）。
String normalizeDbFieldName(String name) {
  return name.trim().toLowerCase().replaceAll(RegExp(r'[_\-\s]'), '');
}

/// 精确全名（归一化后）：命中直接最高分。
const _exactNames = <GenericDbRole, List<String>>{
  GenericDbRole.title: [
    'vodname',
    'title',
    'name',
    'moviename',
    'videoname',
    'dramaname',
    'videotitle',
    '片名',
    '标题',
    'subject',
  ],
  GenericDbRole.cover: [
    'vodpic',
    'pic',
    'cover',
    'img',
    'poster',
    '海报',
    '封面',
    'thumb',
    'thumbnail',
    'image',
    'photo',
    'coverurl',
    'picurl',
    'vodpicurl',
    'imgurl',
    'posterurl',
  ],
  GenericDbRole.playUrl: [
    'vodplayurl',
    'playurl',
    'url',
    'm3u8',
    'play',
    'video',
    'videourl',
    '地址',
    '播放地址',
    'playaddress',
    'videopath',
    'filepath',
    'fileurl',
    'streamurl',
    'src',
    'playpath',
  ],
  GenericDbRole.actress: [
    'vodactor',
    'actor',
    'actress',
    '演员',
    '女优',
    'cast',
    'performer',
    'star',
    'artist',
    'actorname',
  ],
  GenericDbRole.code: [
    'vodcode',
    'code',
    '番号',
    'avcode',
    // 外来库的主键常常就叫 plain id（或 videoid/vid/vodid/
    // movieid/workid）：番号角色靠它兜底。精确全名只认整列名，
    // vid 不会误伤 video（关键词里绝不加 vid）。
    'id',
    'videoid',
    'vid',
    'vodid',
    'movieid',
    'workid',
  ],
  GenericDbRole.category: [
    'typename',
    'category',
    'categoryid',
    'type',
    '类别',
    '分类',
    'genre',
    'tag',
    'classname',
  ],
  GenericDbRole.date: [
    'vodpubdate',
    'pubdate',
    'date',
    'year',
    '时间',
    '日期',
    'addtime',
    'createtime',
    'updatetime',
  ],
};

/// 关键词打分（归一化后含该词即加分）：精确全名没命中时用。
/// 同一个字段名里多个关键词可叠加；'coverurl' 这类「封面 + url」
/// 的名字，封面分（cover 3）高于播放地址分（url 2），归封面。
const _keywordScores = <GenericDbRole, List<(String, int)>>{
  GenericDbRole.playUrl: [
    ('m3u8', 5),
    ('play', 3),
    ('stream', 3),
    ('地址', 3),
    ('播放', 3),
    ('url', 2),
    ('video', 2),
    ('链接', 2),
    ('link', 2),
    ('path', 1),
  ],
  GenericDbRole.cover: [
    ('pic', 3),
    ('cover', 3),
    ('img', 3),
    ('thumb', 3),
    ('poster', 3),
    ('海报', 3),
    ('封面', 3),
    ('image', 2),
    ('photo', 2),
  ],
  GenericDbRole.title: [
    ('title', 3),
    ('片名', 3),
    ('标题', 3),
    ('name', 2),
    ('subject', 2),
  ],
  GenericDbRole.actress: [
    ('actor', 3),
    ('actress', 3),
    ('演员', 3),
    ('女优', 3),
    ('cast', 2),
    ('performer', 2),
    ('star', 1),
  ],
  GenericDbRole.code: [('code', 3), ('番号', 3)],
  GenericDbRole.category: [
    ('category', 3),
    ('类别', 3),
    ('分类', 3),
    ('type', 2),
    ('genre', 2),
  ],
  GenericDbRole.date: [
    ('date', 3),
    ('时间', 3),
    ('日期', 3),
    ('time', 2),
    ('year', 2),
  ],
};

/// 平局时的角色优先序：封面 > 播放地址 > 女优 > 标题 > 番号 >
/// 分类 > 日期（'coverurl' 归封面不归播放地址就靠这一序）。
const _roleTieBreakOrder = [
  GenericDbRole.cover,
  GenericDbRole.playUrl,
  GenericDbRole.actress,
  GenericDbRole.title,
  GenericDbRole.code,
  GenericDbRole.category,
  GenericDbRole.date,
];

/// 一个字段名最像哪个角色：精确全名 10 分，否则关键词分累加；
/// 0 分（什么关键词都不含）返回 null——不猜。
(GenericDbRole, int)? roleForColumn(String columnName) {
  final normalized = normalizeDbFieldName(columnName);
  if (normalized.isEmpty) return null;
  GenericDbRole? best;
  var bestScore = 0;
  for (final role in GenericDbRole.values) {
    var score = 0;
    if (_exactNames[role]!.contains(normalized)) {
      score = 10;
    } else {
      for (final (keyword, weight) in _keywordScores[role]!) {
        if (normalized.contains(keyword)) score += weight;
      }
    }
    if (score <= 0) continue;
    if (score > bestScore ||
        (score == bestScore &&
            best != null &&
            _roleTieBreakOrder.indexOf(role) <
                _roleTieBreakOrder.indexOf(best))) {
      best = role;
      bestScore = score;
    }
  }
  if (best == null) return null;
  return (best, bestScore);
}

/// 分类类列的候选词（归一化后含该词即算）：作品表里所有像分类/
/// 分类名/标签/系列/地区的列都可作筛选维度。
const _facetKeywords = <String>[
  'category',
  'class',
  'type',
  'genre',
  'tag',
  'series',
  'area',
  'kind',
  'group',
  'theme',
  '分类',
  '类别',
  '类型',
  '标签',
  '系列',
  '地区',
  '题材',
];

/// 归一化后含这些词的列不当分类维度（地址/图片/路径类）。
const _facetExcludeKeywords = <String>[
  'url',
  'link',
  'pic',
  'img',
  'cover',
  'path',
  'file',
  'address',
  'mime',
];

/// 一张表里哪些列能当分类维度（保持表内字段顺序，自动识别的
/// category 列排第一）。
List<String> categoryFacetColumns(GenericDbTableMapping mapping) {
  final out = <String>[];
  final category = mapping.columnFor(GenericDbRole.category);
  if (category != null) out.add(category);
  for (final column in mapping.allColumns) {
    if (out.contains(column)) continue;
    final normalized = normalizeDbFieldName(column);
    if (normalized.isEmpty) continue;
    if (_facetExcludeKeywords.any(normalized.contains)) continue;
    if (_facetKeywords.any(normalized.contains)) out.add(column);
  }
  return out;
}

/// 跨表关联：作品表本身没存播放地址/封面时，地址常常在另一张
/// 表（movie_id → url）。这里记下副表、指回作品表的外键、作品
/// 表的被指向列，以及副表里能提供哪些角色（播放地址/封面）。
class GenericDbRelation {
  const GenericDbRelation({
    required this.table,
    required this.foreignKey,
    required this.primaryKey,
    required this.columns,
  });

  final String table;
  final String foreignKey;
  final String primaryKey;
  final Map<GenericDbRole, String> columns;

  String? columnFor(GenericDbRole role) => columns[role];
}

/// 一张表的字段映射：角色 → 实际字段名（+ 行 id 列）。
class GenericDbTableMapping {
  const GenericDbTableMapping({
    required this.table,
    required this.columns,
    required this.allColumns,
    this.idColumn,
  });

  final String table;

  /// 角色 → 该表里实际的字段名（每角色只留得分最高的一列）。
  final Map<GenericDbRole, String> columns;

  /// 该表的全部字段名（含未识别的）。
  final List<String> allColumns;

  /// 行 id 列（主键优先，其次是名字像 id 的列，再其次用 rowid）。
  final String? idColumn;

  String? columnFor(GenericDbRole role) => columns[role];

  bool get hasTitleAndPlayUrl =>
      columns.containsKey(GenericDbRole.title) &&
      columns.containsKey(GenericDbRole.playUrl);
}

/// 探结构结果：所有表 + 认出的作品表/人物表 + 跨表关联。
class GenericDbSchema {
  const GenericDbSchema({
    required this.tables,
    required this.fingerprint,
    this.worksTable,
    this.personsTable,
    this.relations = const [],
    this.facetRelations = const [],
  });

  /// 全部表（每张表的字段角色映射）。
  final List<GenericDbTableMapping> tables;

  /// 结构指纹：表名 + 字段名拼起来。
  final String fingerprint;

  /// 作品表（同时有标题类字段与播放地址类字段的那张；或有标题
  /// 且播放地址在副表可关联的那张）。没有为 null。
  final GenericDbTableMapping? worksTable;

  /// 人物表（有人名类字段、没有播放地址的那张；没有为 null）。
  final GenericDbTableMapping? personsTable;

  /// 跨表关联：作品表本身没有播放地址/封面时，从副表按外键补。
  final List<GenericDbRelation> relations;

  /// 跨表分类维度：分类在副表里时（女优库 video_category /
  /// video_tag 就是这样），按外键把副表的分类列做成维度。
  /// 每项的 columns 里只放 category 一条角色映射。
  final List<GenericDbRelation> facetRelations;

  GenericDbRelation? relationFor(GenericDbRole role) {
    for (final relation in relations) {
      if (relation.columnFor(role) != null) return relation;
    }
    return null;
  }

  bool get hasWorks => worksTable != null;
}

/// 表名 → 字段名列表，按字段名启发式映射、再按表分类（纯函数，
/// 不碰数据库，测试直接验）。
GenericDbSchema classifyGenericTables(
  Map<String, List<String>> tableColumns, {
  Map<String, String> pkColumns = const {},
}) {
  final mappings = <GenericDbTableMapping>[];
  for (final entry in tableColumns.entries) {
    final table = entry.key;
    final columns = entry.value;
    final byRole = <GenericDbRole, (String, int)>{};
    for (final column in columns) {
      final scored = roleForColumn(column);
      if (scored == null) continue;
      final (role, score) = scored;
      final current = byRole[role];
      if (current == null || score > current.$2) {
        byRole[role] = (column, score);
      }
    }
    String? idColumn = pkColumns[table];
    if (idColumn == null || !columns.contains(idColumn)) {
      idColumn = null;
      for (final column in columns) {
        final normalized = normalizeDbFieldName(column);
        if (normalized == 'id' || normalized.endsWith('id')) {
          idColumn = column;
          break;
        }
      }
    }
    mappings.add(
      GenericDbTableMapping(
        table: table,
        columns: {for (final kv in byRole.entries) kv.key: kv.value.$1},
        allColumns: List.of(columns),
        idColumn: idColumn,
      ),
    );
  }
  // 作品表：优先挑同时有标题与播放地址的表；没有时退一步，挑
  // 有标题、且能找到「地址在副表」关联的表（元数据表 + 地址表
  // 分开的库不能因为主表没有 url 列就报认不出）。
  GenericDbTableMapping? worksTable;
  var relations = const <GenericDbRelation>[];
  final strictCandidates = mappings.where((m) => m.hasTitleAndPlayUrl).toList()
    ..sort((a, b) {
      final byRoles = b.columns.length.compareTo(a.columns.length);
      if (byRoles != 0) return byRoles;
      return a.table.compareTo(b.table);
    });
  if (strictCandidates.isNotEmpty) {
    worksTable = strictCandidates.first;
  } else {
    final loose =
        mappings
            .where((m) => m.columns.containsKey(GenericDbRole.title))
            .toList()
          ..sort((a, b) {
            final byRoles = b.columns.length.compareTo(a.columns.length);
            if (byRoles != 0) return byRoles;
            return a.table.compareTo(b.table);
          });
    for (final candidate in loose) {
      final found = _relationsFor(
        primary: candidate,
        mappings: mappings,
        roles: const [GenericDbRole.playUrl, GenericDbRole.cover],
      );
      if (found.any((r) => r.columnFor(GenericDbRole.playUrl) != null)) {
        worksTable = candidate;
        relations = found;
        break;
      }
    }
  }
  // 主表自己有地址时，封面仍可能在副表，补上关系。
  if (worksTable != null && relations.isEmpty) {
    relations = _relationsFor(
      primary: worksTable,
      mappings: mappings,
      roles: const [GenericDbRole.cover],
    );
  }
  // 人物表：有人名（标题角色）但没有播放地址；分类字典表
  // （categories / category：id + 名字）不是人物表，不排除会
  // 被当成人物表读、分类名全跑到人物列表里去。
  final personsCandidates =
      mappings
          .where(
            (m) =>
                m != worksTable &&
                !_isCategoryDictionaryTable(m.table) &&
                m.columns.containsKey(GenericDbRole.title) &&
                !m.columns.containsKey(GenericDbRole.playUrl),
          )
          .toList()
        ..sort((a, b) {
          final byRoles = b.columns.length.compareTo(a.columns.length);
          if (byRoles != 0) return byRoles;
          return a.table.compareTo(b.table);
        });
  final personsTable = personsCandidates.isEmpty
      ? null
      : personsCandidates.first;
  final fingerprint =
      tableColumns.entries.map((e) => '${e.key}(${e.value.join(',')})').toList()
        ..sort();
  // 分类副表：主表没有分类列时分类常常在副表里（video_category
  // / video_tag 这种两列表），不跨表就一个维度都读不到。
  final facetRelations = worksTable == null
      ? const <GenericDbRelation>[]
      : _facetRelationsFor(primary: worksTable, mappings: mappings);
  return GenericDbSchema(
    tables: mappings,
    fingerprint: fingerprint.join(';'),
    worksTable: worksTable,
    personsTable: personsTable,
    relations: relations,
    facetRelations: facetRelations,
  );
}

List<GenericDbRelation> _relationsFor({
  required GenericDbTableMapping primary,
  required List<GenericDbTableMapping> mappings,
  required List<GenericDbRole> roles,
}) {
  final out = <GenericDbRelation>[];
  final ordered = List.of(mappings)..sort((a, b) => a.table.compareTo(b.table));
  for (final role in roles) {
    GenericDbRelation? found;
    for (final sub in ordered) {
      if (sub.table == primary.table) continue;
      final column = sub.columnFor(role);
      if (column == null) continue;
      final foreignKey = _foreignKeyFor(primary: primary, sub: sub);
      if (foreignKey == null) continue;
      found = GenericDbRelation(
        table: sub.table,
        foreignKey: foreignKey,
        primaryKey: primary.idColumn!,
        columns: sub.columns,
      );
      break;
    }
    if (found != null) out.add(found);
  }
  return out;
}

/// 副表里哪一个列能指回作品表（外键）。判定不认死名字：
/// - `movie_id`/`videoid` 这类「主表名 + id」；
/// - 与主表主键同名的列；
/// - `vid/mid/pid/workid/itemid/filmid/vodid/subjectid/parentid`
///   这类通用短外键。
/// 单列 `id` 不算外键（那是副表自己的主键，会自连接拿错行）。
String? _foreignKeyFor({
  required GenericDbTableMapping primary,
  required GenericDbTableMapping sub,
}) {
  final pk = primary.idColumn;
  if (pk == null) return null;
  final pkNormalized = normalizeDbFieldName(pk);
  final tableNormalized = normalizeDbFieldName(primary.table);
  const genericForeignKeys = {
    'movieid',
    'videoid',
    'filmid',
    'vodid',
    'workid',
    'itemid',
    'subjectid',
    'parentid',
    'vid',
    'mid',
    'pid',
  };
  for (final candidate in sub.allColumns) {
    final normalized = normalizeDbFieldName(candidate);
    if (normalized.isEmpty || normalized == 'id') continue;
    if (normalized == '${tableNormalized}id' ||
        normalized == pkNormalized ||
        genericForeignKeys.contains(normalized)) {
      return candidate;
    }
  }
  return null;
}

/// 分类副表最多收几张（每张一个维度，太多挤满一屏）。
const _maxFacetTables = 3;

/// 表名是不是分类字典表（`categories` / `category`：主键 + 名字）。
bool _isCategoryDictionaryTable(String table) {
  final normalized = normalizeDbFieldName(table);
  return normalized == 'categories' || normalized == 'category';
}

/// 找「分类在副表」的维度：副表里有一列像分类，并且有一个能
/// 指回作品表的外键。另有一类反方向的字典表（`categories`：
/// id + name，作品表拿 `category_id` 指过去）：按 GenericDbRelation
/// 现成字段装——primaryKey 放作品表里那列外键、foreignKey 放
/// 字典表的主键列、category 放字典表的名字列，读库层拼出的
/// SQL 正好是反查子查询，不用改。
List<GenericDbRelation> _facetRelationsFor({
  required GenericDbTableMapping primary,
  required List<GenericDbTableMapping> mappings,
}) {
  final out = <GenericDbRelation>[];
  final ordered = List.of(mappings)..sort((a, b) => a.table.compareTo(b.table));
  if (primary.idColumn != null) {
    for (final sub in ordered) {
      if (out.length >= _maxFacetTables) break;
      if (sub.table == primary.table) continue;
      // 自带播放地址的表是另一套作品表，不是分类副表。
      if (sub.columns.containsKey(GenericDbRole.playUrl)) continue;
      final column = _facetColumnOf(sub);
      if (column == null) continue;
      final foreignKey = _foreignKeyFor(primary: primary, sub: sub);
      if (foreignKey == null) continue;
      out.add(
        GenericDbRelation(
          table: sub.table,
          foreignKey: foreignKey,
          primaryKey: primary.idColumn!,
          columns: {GenericDbRole.category: column},
        ),
      );
    }
  }
  // 分类字典表（反方向查表）。
  for (final sub in ordered) {
    if (out.length >= _maxFacetTables) break;
    if (sub.table == primary.table) continue;
    if (!_isCategoryDictionaryTable(sub.table)) continue;
    if (out.any((r) => r.table == sub.table)) continue;
    final nameColumn = sub.columnFor(GenericDbRole.title);
    final keyColumn = sub.idColumn;
    if (nameColumn == null || keyColumn == null) continue;
    const wantFk = 'categoryid';
    String? worksFk;
    for (final column in primary.allColumns) {
      if (normalizeDbFieldName(column) == wantFk) {
        worksFk = column;
        break;
      }
    }
    if (worksFk == null) continue;
    out.add(
      GenericDbRelation(
        table: sub.table,
        foreignKey: keyColumn,
        primaryKey: worksFk,
        columns: {GenericDbRole.category: nameColumn},
      ),
    );
  }
  return out;
}

/// 副表里当分类维度的那一列：先用自动映射出来的 category 列，
/// 没有再看列名像不像分类/标签/类型。
String? _facetColumnOf(GenericDbTableMapping mapping) {
  final category = mapping.columnFor(GenericDbRole.category);
  if (category != null) return category;
  final facets = categoryFacetColumns(mapping);
  return facets.isEmpty ? null : facets.first;
}

/// 给一个已打开的 [Database] 探结构：sqlite_master 列所有表，
/// 每张表 PRAGMA table_info 列字段（含主键信息）。
Future<GenericDbSchema> probeGenericDbSchema(Database db) async {
  final tableRows = await db.rawQuery(
    "SELECT name FROM sqlite_master "
    "WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
  );
  final tableColumns = <String, List<String>>{};
  final pkColumns = <String, String>{};
  for (final row in tableRows) {
    final table = row['name'].toString();
    final escaped = table.replaceAll('"', '""');
    final cols = await db.rawQuery('PRAGMA table_info("$escaped")');
    final names = <String>[];
    for (final col in cols) {
      final name = col['name'].toString();
      names.add(name);
      if (col['pk'] == 1) pkColumns[table] = name;
    }
    tableColumns[table] = names;
  }
  return classifyGenericTables(tableColumns, pkColumns: pkColumns);
}

/// 播放地址取值容差（纯函数）：
///
/// - `正片$地址`（TVBox 分段格式）：取第一个 `$` 后面的真地址；
/// - JSON 数组：取第一个能播的；JSON 对象：取 url/playUrl/
///   play_url/src 键；
/// - 多个地址用 `$$$`、`#`、换行、`|`、`;` 隔开：取第一个像地址
///   的（http(s) 开头、含 .m3u8、或 `/` 开头），都没有取第一个
///   非空段；
/// - 裸地址原样返回；空/不认的值返回 ''（调用方按不可播处理）。
String extractPlayUrl(dynamic value) {
  if (value == null) return '';
  if (value is List) {
    for (final item in value) {
      final url = extractPlayUrl(item);
      if (url.isNotEmpty) return url;
    }
    return '';
  }
  // 已解码的 Map 直入（JSON 数组里的对象元素经 List 分支递到
  // 这里）：按对象口径读 url 系键，不能 toString 后当文本拆
  // ——那会把 {url: …} 的字面串当地址返回（Run 3 CI 实败点，
  // 2026-12-02 接手批补，与下方 '{' 字符串分支同键序）。
  if (value is Map) {
    for (final key in ['url', 'playUrl', 'play_url', 'src', 'video']) {
      if (value[key] != null) {
        final url = extractPlayUrl(value[key]);
        if (url.isNotEmpty) return url;
      }
    }
    return '';
  }
  var text = value.toString().trim();
  if (text.isEmpty) return '';
  // 有的库把地址存成 JSON 转义态（`https:\/\/host\/a.m3u8`），
  // 不还原就是废地址。
  if (text.contains(r'\/')) {
    text = text.replaceAll(r'\/', '/').trim();
  }
  if (text.startsWith('[')) {
    final decoded = JsonUtils.parse(text);
    if (decoded is List) return extractPlayUrl(decoded);
    // 不是合法 JSON：往下按分隔符继续拆。
  }
  if (text.startsWith('{')) {
    final decoded = JsonUtils.parse(text);
    if (decoded is Map) {
      for (final key in ['url', 'playUrl', 'play_url', 'src', 'video']) {
        if (decoded[key] != null) {
          final url = extractPlayUrl(decoded[key]);
          if (url.isNotEmpty) return url;
        }
      }
    }
    // 不是合法 JSON：往下按分隔符继续拆。
  }
  // 分隔符拆：先拆再选——单 '$' 不能抢在 '$$$' 前面。
  final parts = text.split(RegExp(r'[\$#\n|;]+'));
  for (final part in parts) {
    final candidate = part.trim();
    if (_looksLikePlayAddress(candidate)) return candidate;
  }
  for (final part in parts) {
    if (part.trim().isNotEmpty) return part.trim();
  }
  return text;
}

bool _looksLikePlayAddress(String value) =>
    value.startsWith('http://') ||
    value.startsWith('https://') ||
    value.contains('.m3u8') ||
    value.startsWith('/');

/// 封面取值容差（纯函数）：完整地址原样返回；`//` 开头补
/// https:；`/` 开头的绝对路径有 baseUrl 时拼成完整地址。
String resolveCoverUrl(dynamic value, {String? baseUrl}) {
  if (value == null) return '';
  var text = value.toString().trim();
  if (text.isEmpty) return '';
  if (text.contains(r'\/')) {
    text = text.replaceAll(r'\/', '/').trim();
  }
  if (text.startsWith('http://') || text.startsWith('https://')) {
    return text;
  }
  if (text.startsWith('//')) return 'https:$text';
  if (text.startsWith('/')) {
    if (baseUrl != null && baseUrl.isNotEmpty) {
      final uri = Uri.tryParse(baseUrl);
      if (uri != null && uri.hasAuthority) {
        return '${uri.scheme}://${uri.authority}$text';
      }
    }
    return text;
  }
  return text;
}

List<ActressEpisode> _episodesFromUrls(List<String> urls) {
  final seen = <String>{};
  final unique = [for (final u in urls) if (seen.add(u)) u];
  return [
    for (var i = 0; i < unique.length; i++)
      ActressEpisode(
        name: unique.length == 1 ? '正片' : '第${i + 1}集',
        url: unique[i],
      ),
  ];
}

/// 播放链接字段拆集（纯函数，自凡人 splitMountedPlayField 移植）：
/// 认常见打包格式——
/// - MacCMS 打包：`名称$链接#名称$链接`，多线路以 `$$$` 分隔；
/// - 裸链接（一行一个或整字段就一个地址）；
/// - JSON 数组/对象（走 [extractPlayUrl] 取值，数组逐个成集）。
/// 拆不出的段跳过；同址去重保序；单集无名时叫「正片」，多集
/// 无名按序叫「第N集」。
List<ActressEpisode> splitActressPlayField(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return const [];
  if (text.startsWith('[')) {
    final decoded = JsonUtils.parse(text);
    if (decoded is List) {
      final urls = <String>[];
      for (final item in decoded) {
        var url = '';
        if (item is Map) {
          for (final key in const [
            'url',
            'playUrl',
            'play_url',
            'src',
            'video',
            'href',
            'link',
          ]) {
            final value = item[key];
            if (value is String && value.trim().isNotEmpty) {
              url = value.trim();
              break;
            }
          }
        }
        if (url.isEmpty) url = extractPlayUrl(item);
        if (url.isNotEmpty) urls.add(url);
      }
      return _episodesFromUrls(urls);
    }
    // 不是合法 JSON：往下按打包格式拆。
  }
  if (text.startsWith('{')) {
    final url = extractPlayUrl(text);
    return url.isEmpty ? const [] : _episodesFromUrls([url]);
  }
  final sources = text.split(r'$$$');
  final out = <ActressEpisode>[];
  final seen = <String>{};
  for (var s = 0; s < sources.length; s++) {
    final source = sources[s].trim();
    if (source.isEmpty) continue;
    var epIndex = 0;
    for (final segment in source.split('#')) {
      final seg = segment.trim();
      if (seg.isEmpty) continue;
      var name = '';
      var url = seg;
      final dollar = seg.indexOf(r'$');
      if (dollar >= 0) {
        name = seg.substring(0, dollar).trim();
        url = seg.substring(dollar + 1).trim();
      }
      if (!url.startsWith('http://') &&
          !url.startsWith('https://') &&
          !url.startsWith('magnet:')) {
        final extracted = extractPlayUrl(url);
        if (extracted.isNotEmpty) url = extracted;
      }
      if (url.isEmpty || !seen.add(url)) continue;
      epIndex++;
      out.add(
        ActressEpisode(
          name: name.isNotEmpty ? name : '第$epIndex集',
          url: url,
          sourceLabel: sources.length > 1 ? '线路${s + 1}' : '',
        ),
      );
    }
  }
  if (out.length == 1 && out.first.name.startsWith('第')) {
    return [
      ActressEpisode(
        name: '正片',
        url: out.first.url,
        sourceLabel: out.first.sourceLabel,
      ),
    ];
  }
  return out;
}
