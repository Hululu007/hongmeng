import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'package:ds_player/utils/json_utils.dart';

import 'actress_generic_db.dart';
import 'actress_models.dart';
import 'all_files_access_gate.dart';

/// 挂载库（多源合映规格单第八节，自凡人 mounted_library 移植）：
/// 女优库只认导入版的数据库；其他 .db 走这里的「挂载」简易
/// 模式——只登记＋只读打开，无视它的字段结构，只取四样：分类、
/// 标题、封面、播放链接（外加番号列捎带），按分类浏览、点开
/// 进详情页、能播。挂载库与女优库严格分开：**不进演员库名单/
/// 分类/搜索**，只在数据库管理页与数据页的挂载入口里出现。
/// 取消挂载只取消登记、不删原文件（选文件挂载的先流式拷一份
/// 进私有目录再登记，登记的恒是私有副本路径，源文件删了也不
/// 影响已挂载的库）。
///
/// 详情补全（打开某一部时才按番号现取 1wk/JavDB，见
/// actress_online_service）写进本文件的覆盖层
/// （[MountedOverlayStore]，App 私有小存储）——绝不写挂载库
/// 本体。总原则：只替换失效字段、修过不再重取。

/// 一份已挂载的数据库登记。
class MountedLibraryEntry {
  const MountedLibraryEntry({
    required this.path,
    required this.name,
    required this.sizeBytes,
    required this.mountedAtMs,
  });

  factory MountedLibraryEntry.fromFile(File file, {int? mountedAtMs}) {
    var size = 0;
    try {
      size = file.lengthSync();
    } catch (_) {
      size = 0;
    }
    return MountedLibraryEntry(
      path: file.path,
      name: p.basename(file.path),
      sizeBytes: size,
      mountedAtMs: mountedAtMs ?? DateTime.now().millisecondsSinceEpoch,
    );
  }

  final String path;
  final String name;
  final int sizeBytes;
  final int mountedAtMs;

  /// 覆盖层与详情缓存的挂载库标识（路径本身即唯一键）。
  String get mountKey => path;

  Map<String, dynamic> toJson() => {
    'p': path,
    'n': name,
    's': sizeBytes,
    'at': mountedAtMs,
  };

  factory MountedLibraryEntry.fromJson(Map<String, dynamic> json) =>
      MountedLibraryEntry(
        path: (json['p'] as String?) ?? '',
        name: (json['n'] as String?) ?? '',
        sizeBytes: (json['s'] as num?)?.toInt() ?? 0,
        mountedAtMs: (json['at'] as num?)?.toInt() ?? 0,
      );
}

/// 挂载登记存储：一个 JSON 文件落应用文档目录，不写任何数据库
/// 本体。选文件挂载时先把文件流式拷进私有目录 mounted_dbs/
/// 再登记（登记路径恒为私有副本）。
class MountedLibraryStore {
  MountedLibraryStore({Future<Directory> Function()? directoryResolver})
    : _directoryResolver = directoryResolver ?? _defaultDirectory;

  static final MountedLibraryStore instance = MountedLibraryStore();

  /// 测试接缝：非 null 时用注入的文档目录代替 path_provider。
  static Future<Directory> Function()? debugDirectoryProvider;

  static Future<Directory> _defaultDirectory() =>
      getApplicationDocumentsDirectory();

  final Future<Directory> Function() _directoryResolver;

  List<MountedLibraryEntry>? _cache;

  Future<File> _file() async {
    final dir = await _directoryResolver();
    return File(p.join(dir.path, 'mounted_libraries.json'));
  }

  Future<List<MountedLibraryEntry>> load() async {
    final cached = _cache;
    if (cached != null) return cached;
    var entries = <MountedLibraryEntry>[];
    try {
      final file = await _file();
      if (await file.exists()) {
        final decoded = JsonUtils.parse(await file.readAsString());
        if (decoded is List) {
          entries = [
            for (final row in decoded)
              if (row is Map)
                MountedLibraryEntry.fromJson(
                  Map<String, dynamic>.from(row),
                ),
          ]..removeWhere((e) => e.path.isEmpty);
        }
      }
    } catch (_) {
      entries = <MountedLibraryEntry>[];
    }
    _cache = entries;
    return entries;
  }

  /// 显式重读盘上登记账：清掉进程内缓存后走 [load] 的盘读
  /// 路径。本地库面每次（重）载走这里——进面读到的恒是盘上
  /// 最新账（管理页刚挂上的库立刻算数，不被旧快照挡住）；
  /// 首读恰逢 IO 抖动把空表也缓存下来整程的隐患也由此堵住。
  /// 其余消费点（管理页/分发流）维持 [load] 的缓存口径不变。
  Future<List<MountedLibraryEntry>> reload() async {
    _cache = null;
    return load();
  }

  Future<void> _save(List<MountedLibraryEntry> entries) async {
    _cache = entries;
    try {
      final file = await _file();
      await file.writeAsString(
        JsonUtils.encode([for (final e in entries) e.toJson()]),
      );
    } catch (_) {
      // 落不下不挡功能：本次会话内缓存仍有效。
    }
  }

  /// 直接按路径登记（路径已是持久位置时用，如测试/内部副本）。
  Future<List<MountedLibraryEntry>> mount(String filePath) async {
    final entries = await load();
    if (entries.any((e) => e.path == filePath)) return entries;
    final entry = MountedLibraryEntry.fromFile(File(filePath));
    final next = [...entries, entry];
    await _save(next);
    return next;
  }

  /// 选文件挂载：先流式拷进私有目录 mounted_dbs/（不整本进
  /// 内存），再登记副本路径。同名不同源时副本名加时间戳后缀，
  /// 不覆盖已有副本。
  Future<MountedLibraryEntry> mountFromPicked(String pickedPath) async {
    final dir = await _directoryResolver();
    final mountDir = Directory(p.join(dir.path, 'mounted_dbs'));
    await mountDir.create(recursive: true);
    var target = File(p.join(mountDir.path, p.basename(pickedPath)));
    if (target.path != pickedPath && await target.exists()) {
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final name = p.basenameWithoutExtension(pickedPath);
      final ext = p.extension(pickedPath);
      target = File(p.join(mountDir.path, '${name}_$stamp$ext'));
    }
    if (target.path != pickedPath) {
      final sink = target.openWrite();
      try {
        await for (final chunk in File(pickedPath).openRead()) {
          sink.add(chunk);
        }
      } finally {
        await sink.close();
      }
    }
    await mount(target.path);
    final entries = await load();
    return entries.firstWhere((e) => e.path == target.path);
  }

  /// 取消挂载：只摘登记；私有副本文件一并删（副本是挂载时拷
  /// 的、不是用户原文件），外部路径登记则只摘登记不动文件。
  Future<List<MountedLibraryEntry>> unmount(String filePath) async {
    final entries = await load();
    final next = [
      for (final e in entries)
        if (e.path != filePath) e,
    ];
    if (next.length != entries.length) {
      await _save(next);
      try {
        final dir = await _directoryResolver();
        if (filePath.startsWith(p.join(dir.path, 'mounted_dbs'))) {
          final file = File(filePath);
          if (await file.exists()) await file.delete();
        }
      } catch (_) {}
    }
    return next;
  }

  Future<bool> isMounted(String filePath) async {
    final entries = await load();
    return entries.any((e) => e.path == filePath);
  }

  /// 登记路径是否在应用私有目录之外（外路登记）：外路条目每次
  /// 浏览都按原路径直开，无全部文件权限时 Android 11+ 打不开；
  /// 选文件挂载落的私有副本恒为 false（判定逻辑在
  /// all_files_access_gate.dart，纯函数可测）。
  Future<bool> isExternalEntry(String filePath) async {
    final dir = await _directoryResolver();
    return isExternalMountPath(filePath, [dir.path]);
  }
}

/// 一行挂载作品的覆盖层：站点取回的替换值与补全值（总原则的
/// 落盘形态）。某字段有值＝已修/已补，读取优先于 db 原值、且
/// 不再重取；[settled] 记「已查过、结论为空」的补全字段（如演
/// 员查了真没有），免得每次打开都重查。
class MountedRowOverlay {
  const MountedRowOverlay({
    this.title,
    this.cover,
    this.playEpisodes,
    this.code = '',
    this.synopsis = '',
    this.cast = const [],
    this.dateText = '',
    this.scoreText = '',
    this.tags = const [],
    this.stills = const [],
    this.settled = const {},
    this.atMs = 0,
  });

  /// 替换后的标题（db 标题失效时才写）。
  final String? title;

  /// 替换后的封面（db 封面失效/加载失败时才写）。
  final String? cover;

  /// 替换后的播放集（原链接判死、从站点取回现行链接时写）。
  final List<ActressEpisode>? playEpisodes;

  /// 认定的番号（提取/命中后记下，后续补全与死链替换共用）。
  final String code;

  // —— 详情补全（四样之外，开详情时从站点取） ——
  final String synopsis;
  final List<({String name, String avatar})> cast;
  final String dateText;
  final String scoreText;
  final List<String> tags;
  final List<String> stills;

  /// 已查结的补全字段名（cast/date/score/tags/stills/synopsis）：
  /// 在内＝查过（含查空），不再重查。
  final Set<String> settled;

  final int atMs;

  bool get hasRepairs => title != null || cover != null || playEpisodes != null;

  MountedRowOverlay copyWith({
    String? title,
    String? cover,
    List<ActressEpisode>? playEpisodes,
    String? code,
    String? synopsis,
    List<({String name, String avatar})>? cast,
    String? dateText,
    String? scoreText,
    List<String>? tags,
    List<String>? stills,
    Set<String>? settled,
  }) => MountedRowOverlay(
    title: title ?? this.title,
    cover: cover ?? this.cover,
    playEpisodes: playEpisodes ?? this.playEpisodes,
    code: code ?? this.code,
    synopsis: synopsis ?? this.synopsis,
    cast: cast ?? this.cast,
    dateText: dateText ?? this.dateText,
    scoreText: scoreText ?? this.scoreText,
    tags: tags ?? this.tags,
    stills: stills ?? this.stills,
    settled: settled ?? this.settled,
    atMs: DateTime.now().millisecondsSinceEpoch,
  );

  Map<String, dynamic> toJson() => {
    if (title != null) 't': title,
    if (cover != null) 'c': cover,
    if (playEpisodes != null)
      'p': [
        for (final e in playEpisodes!)
          {'n': e.name, 'u': e.url, 's': e.sourceLabel},
      ],
    if (code.isNotEmpty) 'code': code,
    if (synopsis.isNotEmpty) 'syn': synopsis,
    if (cast.isNotEmpty)
      'cast': [for (final c in cast) {'n': c.name, 'a': c.avatar}],
    if (dateText.isNotEmpty) 'date': dateText,
    if (scoreText.isNotEmpty) 'score': scoreText,
    if (tags.isNotEmpty) 'tags': tags,
    if (stills.isNotEmpty) 'stills': stills,
    if (settled.isNotEmpty) 'done': settled.toList(),
    'at': atMs,
  };

  factory MountedRowOverlay.fromJson(Map<String, dynamic> json) =>
      MountedRowOverlay(
        title: json['t'] as String?,
        cover: json['c'] as String?,
        playEpisodes: json['p'] == null
            ? null
            : [
                for (final row in (json['p'] as List?) ?? const [])
                  if (row is Map)
                    ActressEpisode(
                      name: (row['n'] as String?) ?? '',
                      url: (row['u'] as String?) ?? '',
                      sourceLabel: (row['s'] as String?) ?? '',
                    ),
              ],
        code: (json['code'] as String?) ?? '',
        synopsis: (json['syn'] as String?) ?? '',
        cast: [
          for (final row in (json['cast'] as List?) ?? const [])
            if (row is Map)
              (
                name: (row['n'] as String?) ?? '',
                avatar: (row['a'] as String?) ?? '',
              ),
        ],
        dateText: (json['date'] as String?) ?? '',
        scoreText: (json['score'] as String?) ?? '',
        tags: [
          for (final row in (json['tags'] as List?) ?? const [])
            row.toString(),
        ],
        stills: [
          for (final row in (json['stills'] as List?) ?? const [])
            row.toString(),
        ],
        settled: {
          for (final row in (json['done'] as List?) ?? const [])
            row.toString(),
        },
        atMs: (json['at'] as num?)?.toInt() ?? 0,
      );
}

/// 覆盖层存储：一份 JSON（键＝「挂载库路径|行键」）落应用文档
/// 目录。整表内存缓存、写时整表落盘（量小）。
class MountedOverlayStore {
  MountedOverlayStore({Future<Directory> Function()? directoryResolver})
    : _directoryResolver = directoryResolver ?? _defaultDirectory;

  static final MountedOverlayStore instance = MountedOverlayStore();

  static Future<Directory> _defaultDirectory() =>
      getApplicationDocumentsDirectory();

  final Future<Directory> Function() _directoryResolver;

  Map<String, MountedRowOverlay>? _cache;

  static String keyOf(String mountPath, String rowKey) => '$mountPath|$rowKey';

  Future<File> _file() async {
    final dir = await _directoryResolver();
    return File(p.join(dir.path, 'mounted_overlay.json'));
  }

  Future<Map<String, MountedRowOverlay>> _loadAll() async {
    final cached = _cache;
    if (cached != null) return cached;
    var all = <String, MountedRowOverlay>{};
    try {
      final file = await _file();
      if (await file.exists()) {
        final decoded = JsonUtils.parse(await file.readAsString());
        if (decoded is Map) {
          all = {
            for (final entry in decoded.entries)
              if (entry.value is Map)
                '${entry.key}': MountedRowOverlay.fromJson(
                  Map<String, dynamic>.from(entry.value as Map),
                ),
          };
        }
      }
    } catch (_) {
      all = <String, MountedRowOverlay>{};
    }
    _cache = all;
    return all;
  }

  /// 某挂载库的全部覆盖（浏览页一次性取回、在内存里给列表行
  /// 叠加，不逐行读盘）。
  Future<Map<String, MountedRowOverlay>> forMount(String mountPath) async {
    final all = await _loadAll();
    final prefix = '$mountPath|';
    return {
      for (final entry in all.entries)
        if (entry.key.startsWith(prefix))
          entry.key.substring(prefix.length): entry.value,
    };
  }

  Future<MountedRowOverlay?> read(String mountPath, String rowKey) async {
    final all = await _loadAll();
    return all[keyOf(mountPath, rowKey)];
  }

  Future<void> write(
    String mountPath,
    String rowKey,
    MountedRowOverlay overlay,
  ) async {
    final all = await _loadAll();
    all[keyOf(mountPath, rowKey)] = overlay;
    try {
      final file = await _file();
      await file.writeAsString(
        JsonUtils.encode({
          for (final entry in all.entries) entry.key: entry.value.toJson(),
        }),
      );
    } catch (_) {
      // 落不下不挡功能：本次会话内缓存仍有效。
    }
  }
}

/// 一行挂载作品（四样＋行键＋番号栏位原值）。[overlay] 非空时
/// 展示值优先走覆盖层（修过的字段不再回 db 原值）。
class MountedLibraryItem {
  const MountedLibraryItem({
    required this.rowKey,
    required this.title,
    required this.cover,
    required this.category,
    required this.rawPlay,
    this.code = '',
    this.overlay,
  });

  final String rowKey;

  /// db 原值（未叠加覆盖层）。
  final String title;
  final String cover;
  final String category;

  /// db 原始播放链接字段（未拆集）。
  final String rawPlay;

  /// db 里番号类栏位的值（没有映射到番号列时为空，详情页再
  /// 从标题提）。
  final String code;

  final MountedRowOverlay? overlay;

  String get displayTitle {
    final repaired = overlay?.title;
    if (repaired != null && repaired.trim().isNotEmpty) return repaired;
    return title;
  }

  String get displayCover {
    final repaired = overlay?.cover;
    if (repaired != null && repaired.trim().isNotEmpty) return repaired;
    return cover;
  }

  List<ActressEpisode> get episodes {
    final replaced = overlay?.playEpisodes;
    if (replaced != null) return replaced;
    return splitActressPlayField(rawPlay);
  }

  MountedLibraryItem withOverlay(MountedRowOverlay? value) =>
      MountedLibraryItem(
        rowKey: rowKey,
        title: title,
        cover: cover,
        category: category,
        rawPlay: rawPlay,
        code: code,
        overlay: value,
      );
}

/// 挂载作品 → 壳子标准作品形态（演员库作品页 ActressWorkPage
/// 吃的数据，2026-12-05 挂载详情换正批）：展示值一律走覆盖
/// 层优先的 display 口径，覆盖层里已补全的演员/剧照/简介/
/// 日期/评分/标签一并带上；库里没有的字段留空、不编造。
/// vodId 用「mounted:<挂载路径>|<行键>」与本地库作品分开
/// 命名空间——作品页的记忆播放键按 vodId 拼，混用会串断点。
ActressWork mountedItemToWork(MountedLibraryItem item, String mountPath) {
  final overlay = item.overlay;
  final cast = overlay?.cast ?? const <({String name, String avatar})>[];
  return ActressWork(
    vodId: 'mounted:$mountPath|${item.rowKey}',
    title: item.displayTitle,
    picUrl: item.displayCover,
    pubdate: overlay?.dateText ?? '',
    content: overlay?.synopsis ?? '',
    category: item.category,
    tags: overlay?.tags ?? const [],
    actresses: [
      for (final person in cast)
        ActressPerson(name: person.name, avatar: person.avatar),
    ],
    stills: overlay?.stills ?? const [],
    score: overlay?.scoreText ?? '',
  );
}

/// 挂载作品 → 播放线（作品页线路行/宿主竞速的单元）：拆集
/// 结果里非磁力的进线；网页形态判与本地/在线线同口径——
/// 网页地址不当直链塞内核、由宿主走解析。来源恒记「挂载库」。
List<ActressPlayLine> mountedItemPlayLines(MountedLibraryItem item) => [
  for (final ep in item.episodes)
    if (!ep.isMagnet)
      ActressPlayLine(
        label: ep.displayName,
        url: ep.url,
        source: '挂载库',
        webPage: actressEpisodeIsWebPage(ep.displayName, ep.url),
      ),
];

/// 挂载作品 → 磁力列表（作品页磁力区）：拆集结果里的磁力集，
/// 点「离线」提交、长按复制与本地作品同形态。
List<ActressMagnet> mountedItemMagnets(MountedLibraryItem item) => [
  for (final ep in item.episodes)
    if (ep.isMagnet)
      ActressMagnet(url: ep.url, name: ep.displayName, source: '挂载库'),
];

/// 挂载库打开结果：成功带 reader，失败带中文原因（不抛错到界面）。
class MountedOpenResult {
  const MountedOpenResult._({this.reader, this.error});

  factory MountedOpenResult.ok(MountedLibraryReader reader) =>
      MountedOpenResult._(reader: reader);

  factory MountedOpenResult.failed(String error) =>
      MountedOpenResult._(error: error);

  final MountedLibraryReader? reader;
  final String? error;

  bool get isOk => reader != null;
}

String _quoteIdent(String ident) => '"${ident.replaceAll('"', '""')}"';

/// 挂载库容错读取器：只读打开一份 .db，无视它的结构，只按
/// [probeGenericDbSchema] 的启发映射认出作品表与四样字段
/// （分类/标题/封面/播放链接，外加番号列捎带），其余字段一律
/// 不读。认不出作品表时回中文原因、不崩。
class MountedLibraryReader {
  MountedLibraryReader._(
    this._db,
    this._mapping,
    this._useRowId, {
    List<GenericDbRelation> relations = const [],
  }) : _relations = relations;

  final Database _db;
  final GenericDbTableMapping _mapping;
  final bool _useRowId;

  /// 跨表关联（分类器给出）：作品表自己没有播放地址列时（瘦身
  /// 库就是这样——地址在 video_play_urls 副表里），按它去副表
  /// 取址。只认同表列会让瘦身库挂载后列表恒空（凡人实报）。
  final List<GenericDbRelation> _relations;

  GenericDbRelation? get _playRelation {
    for (final relation in _relations) {
      if (relation.columnFor(GenericDbRole.playUrl) != null) {
        return relation;
      }
    }
    return null;
  }

  /// 播放地址表达式：同表列优先；没有列时用副表标量子查询
  /// （按外键 CAST 文本对齐——两边键类型可能一个 TEXT 一个
  /// INTEGER，不 CAST 一条都连不上；一作品多址时取第一条，
  /// 详情页再按需补全）。
  String? get _playExpr {
    final column = _playColumn;
    if (column != null) return _quoteIdent(column);
    final relation = _playRelation;
    if (relation == null) return null;
    final playCol = relation.columnFor(GenericDbRole.playUrl)!;
    return '(SELECT ${_quoteIdent(playCol)} FROM '
        '${_quoteIdent(relation.table)} WHERE '
        'CAST(${_quoteIdent(relation.foreignKey)} AS TEXT) = '
        'CAST(${_quoteIdent(_mapping.table)}.'
        '${_quoteIdent(relation.primaryKey)} AS TEXT) '
        'ORDER BY ${_quoteIdent(playCol)} LIMIT 1)';
  }

  String get tableName => _mapping.table;

  String? get _titleColumn => _mapping.columnFor(GenericDbRole.title);
  String? get _coverColumn => _mapping.columnFor(GenericDbRole.cover);
  String? get _playColumn => _mapping.columnFor(GenericDbRole.playUrl);
  String? get _codeColumn => _mapping.columnFor(GenericDbRole.code);

  /// 分类列：映射认出的 category 列优先，没有时退到该表其余
  /// 像分类的列（type/class/tags 等 facet 列）第一根。
  String? get _categoryColumn {
    final mapped = _mapping.columnFor(GenericDbRole.category);
    if (mapped != null) return mapped;
    final facets = categoryFacetColumns(_mapping);
    return facets.isEmpty ? null : facets.first;
  }

  static Future<MountedOpenResult> open(String filePath) async {
    final file = File(filePath);
    if (!file.existsSync()) {
      return MountedOpenResult.failed('挂载的数据库文件找不到了：${p.basename(filePath)}');
    }
    Database? db;
    try {
      db = await openDatabase(filePath, readOnly: true, singleInstance: false);
      // 先验是真 sqlite（随便查一口系统表）：不是库的文件在这里如实报。
      await db.rawQuery('SELECT COUNT(*) FROM sqlite_master');
    } catch (_) {
      await db?.close();
      return MountedOpenResult.failed('这个文件不是能读的数据库（.db）文件');
    }
    try {
      final schema = await probeGenericDbSchema(db);
      final works = schema.worksTable;
      if (works == null) {
        await db.close();
        return MountedOpenResult.failed(
          '这个数据库里没找到能认的视频列表：要有「标题」和「播放链接」'
          '两类字段的表才行',
        );
      }
      var useRowId = works.idColumn == null;
      if (useRowId) {
        try {
          await db.rawQuery(
            'SELECT rowid FROM ${_quoteIdent(works.table)} LIMIT 0',
          );
        } catch (_) {
          useRowId = false;
        }
      }
      return MountedOpenResult.ok(
        MountedLibraryReader._(db, works, useRowId, relations: schema.relations),
      );
    } catch (_) {
      await db.close();
      return MountedOpenResult.failed('这个数据库读不出来，可能已经损坏');
    }
  }

  String get _orderExpr {
    final id = _mapping.idColumn;
    if (id != null) return '${_quoteIdent(id)} ASC';
    if (_useRowId) return 'rowid ASC';
    return _titleColumn != null ? '${_quoteIdent(_titleColumn!)} ASC' : '1';
  }

  /// 分类清单（distinct 值＋计数，计数倒序）：没有分类列回空
  /// （页面只有「全部」）。
  Future<List<({String name, int count})>> categories() async {
    final column = _categoryColumn;
    if (column == null) return const [];
    try {
      final rows = await _db.rawQuery(
        'SELECT COALESCE(${_quoteIdent(column)}, \'\') AS name, '
        'COUNT(*) AS c FROM ${_quoteIdent(_mapping.table)} '
        'GROUP BY 1 ORDER BY c DESC LIMIT 300',
      );
      return [
        for (final row in rows)
          if ((row['name']?.toString() ?? '').trim().isNotEmpty)
            (
              name: row['name']!.toString().trim(),
              count: (row['c'] as num?)?.toInt() ?? 0,
            ),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<int> count({String? category}) async {
    try {
      final where = _categoryWhere(category);
      final rows = await _db.rawQuery(
        'SELECT COUNT(*) AS c FROM ${_quoteIdent(_mapping.table)}'
        '${where.$1}',
        where.$2,
      );
      return (rows.first['c'] as num?)?.toInt() ?? 0;
    } catch (_) {
      return 0;
    }
  }

  (String, List<Object?>) _categoryWhere(String? category) {
    final column = _categoryColumn;
    if (category == null || category.isEmpty || column == null) {
      return ('', const <Object?>[]);
    }
    return (' WHERE ${_quoteIdent(column)} = ?', <Object?>[category]);
  }

  /// 分页读作品（只读四样＋番号列）：覆盖层不在这里叠加，由
  /// 页面拿 [MountedOverlayStore.forMount] 的结果逐行叠。
  Future<List<MountedLibraryItem>> items({
    String? category,
    int offset = 0,
    int limit = 60,
    String query = '',
  }) async {
    final titleCol = _titleColumn;
    final playExpr = _playExpr;
    if (titleCol == null || playExpr == null) return const [];
    final coverCol = _coverColumn;
    final codeCol = _codeColumn;
    final categoryCol = _categoryColumn;
    final idCol = _mapping.idColumn;
    final select = <String>[
      if (idCol != null) '${_quoteIdent(idCol)} AS __mk',
      if (idCol == null && _useRowId) 'rowid AS __mk',
      '${_quoteIdent(titleCol)} AS __title',
      if (coverCol != null) '${_quoteIdent(coverCol)} AS __cover',
      if (categoryCol != null) '${_quoteIdent(categoryCol)} AS __cat',
      if (codeCol != null) '${_quoteIdent(codeCol)} AS __code',
      '$playExpr AS __play',
    ];
    final where = _categoryWhere(category);
    var whereSql = where.$1;
    final whereArgs = [...where.$2];
    final q = query.trim();
    if (q.isNotEmpty) {
      final likeCols = <String>[
        _quoteIdent(titleCol),
        if (codeCol != null) _quoteIdent(codeCol),
      ];
      final like = '%${q.replaceAll('%', '').replaceAll('_', '')}%';
      whereSql += whereSql.isEmpty ? ' WHERE ' : ' AND ';
      whereSql += '(${likeCols.map((c) => '$c LIKE ?').join(' OR ')})';
      whereArgs.addAll([for (final _ in likeCols) like]);
    }
    try {
      final rows = await _db.rawQuery(
        'SELECT ${select.join(', ')} FROM ${_quoteIdent(_mapping.table)}'
        '$whereSql ORDER BY $_orderExpr LIMIT ? OFFSET ?',
        [...whereArgs, limit, offset],
      );
      return [
        for (final row in rows)
          MountedLibraryItem(
            rowKey: _rowKeyOf(row),
            title: (row['__title']?.toString() ?? '').trim(),
            cover: resolveCoverUrl(row['__cover']),
            category: (row['__cat']?.toString() ?? '').trim(),
            rawPlay: row['__play']?.toString() ?? '',
            code: (row['__code']?.toString() ?? '').trim(),
          ),
      ];
    } catch (_) {
      return const [];
    }
  }

  String _rowKeyOf(Map<String, Object?> row) {
    final marked = row['__mk'];
    if (marked != null) return 'id:$marked';
    // 没有主键也没有 rowid（WITHOUT ROWID 且无 id 形列）：用
    // 标题＋播放字段的稳定哈希当行键（同库同行恒同键）。
    final seed =
        '${row['__title']?.toString() ?? ''}|${row['__play']?.toString() ?? ''}';
    var hash = 0x811c9dc5;
    for (final unit in seed.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return 'h:${hash.toRadixString(16)}';
  }

  Future<void> close() async {
    try {
      await _db.close();
    } catch (_) {
      // 关不掉不挡页面退出。
    }
  }
}

/// 标题失效判定（纯函数）：空、磁力哈希串、含替换符的乱码、
/// 整串就是磁力链接——都算失效，详情打开时去站点取真标题
/// 替换（总原则：只替换失效的）。
bool mountedTitleLooksBroken(String title) {
  final text = title.trim();
  if (text.isEmpty) return true;
  if (RegExp(r'^magnet-[0-9a-fA-F]{8,}$').hasMatch(text)) return true;
  if (RegExp(r'^[0-9a-fA-F]{32,}$').hasMatch(text)) return true;
  if (text.contains('\uFFFD')) return true;
  if (text.toLowerCase().startsWith('magnet:')) return true;
  return false;
}

/// 封面失效判定（字段层，纯函数）：空、或不是 http(s) 地址算失效。
bool mountedCoverLooksBroken(String cover) {
  final text = cover.trim();
  if (text.isEmpty) return true;
  return !text.startsWith('http://') && !text.startsWith('https://');
}
