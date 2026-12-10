// 多源合映演员库模块批契约测试：
// 认库（真夹具字节：slim/merged/station/magnet/二进制/gz/未知）→
// SQL 拆分器边界 → SQL 导入整链（假执行器：slim 门/标准快捷路/
// 缺表拒收/换库落盘）→ 导入门面分路（站点/磁力/未知中文拒收、
// 二进制取消不落盘）→ 查询层（假查询函数：计数/名单/作品/详情）→
// 通用分类器与播放字段拆分（纯函数）→ JavDB 网页解析（jar 式
// 卡片 HTML＋合成详情 HTML）→ 离线口未接通诚实性 → 模块包整链
// （fxp module 载荷：装→管理器激活＋py 登记＋moduleSites→卸净）
// → 模块显隐账。
// 本机无 sqflite_common_ffi：真 SQLite 执行不在本机跑，DB 层
// 按全线纪律用假执行器/假查询函数做代码级整链（见报告未验清单）。
import 'dart:convert' show utf8;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/actress/actress_db_import.dart';
import 'package:ds_player/services/actress/actress_db_kind.dart';
import 'package:ds_player/services/actress/actress_generic_db.dart';
import 'package:ds_player/services/actress/actress_library_db.dart';
import 'package:ds_player/services/actress/actress_module_manager.dart';
import 'package:ds_player/services/actress/actress_offline_port.dart';
import 'package:ds_player/services/actress/actress_online_service.dart';
import 'package:ds_player/services/actress/actress_sql_import.dart';
import 'package:ds_player/services/actress/javdb_web_client.dart';
import 'package:ds_player/services/actress/mounted_library.dart';
import 'package:ds_player/services/fxp_plugin/fxp_loader.dart';
import 'package:ds_player/services/fxp_plugin/fxp_package.dart';
import 'package:ds_player/services/py_plugin/py_source_store.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/path_utils.dart' show appSupportDirPath;
import 'package:ds_player/utils/storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

/// path_provider 打桩：模块装载链的 py_local 同步走
/// appSupportDirPath、web_local 与挂载副本走 path_provider，测试
/// 进程无平台实现，不打桩整链必挂 MissingPluginException
/// （Run 3 CI 实败，2026-12-02 接手批按 backup_service_test 的
/// 既有打法补齐）。
class _FakePathProviderPlatform extends PathProviderPlatform {
  _FakePathProviderPlatform(this.root);
  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}

const _fx = 'test/fixtures/actress';

/// 假 SQL 执行器：按语句形态记账（建表列/元信息/各表 INSERT
/// 数），query 按 SQL 形态回放——够走通归一化与校验的查询面。
class FakeSqlExecutor implements SqlImportExecutor {
  final tables = <String, List<String>>{};
  final meta = <String, String>{};
  final insertCounts = <String, int>{};
  final executed = <String>[];

  void _apply(String sql) {
    executed.add(sql);
    // 拆分器交付的语句带尾分号（真 SQLite 容忍），假执行器建表
    // 正则必须同样容忍——原正则以 \)\s*$ 收尾，分号一挡全表认不出
    // （Run 3 CI 两例 SQL 导入实败的根因，2026-12-02 接手批修）。
    final create = RegExp(
      r'CREATE TABLE(?: IF NOT EXISTS)?\s+"?(\w+)"?\s*\(([\s\S]*)\)\s*;?\s*$',
    ).firstMatch(sql.trim());
    if (create != null) {
      final cols = <String>[];
      for (final part in create.group(2)!.split(',')) {
        final name = part
            .trim()
            .split(RegExp(r'\s+'))
            .first
            .replaceAll('"', '');
        const skip = {'PRIMARY', 'FOREIGN', 'UNIQUE', 'CHECK', 'CONSTRAINT'};
        if (name.isEmpty || skip.contains(name.toUpperCase())) continue;
        cols.add(name);
      }
      tables[create.group(1)!] = cols;
      return;
    }
    final drop = RegExp(
      r'DROP TABLE(?: IF EXISTS)?\s+"?(\w+)"?',
    ).firstMatch(sql);
    if (drop != null) tables.remove(drop.group(1));
    final insert = RegExp(r'INSERT INTO\s+"?(\w+)"?').firstMatch(sql);
    if (insert != null) {
      final table = insert.group(1)!;
      insertCounts[table] = (insertCounts[table] ?? 0) + 1;
      if (table == 'schema_meta') {
        final kv = RegExp(
          r"VALUES\s*\(\s*'([^']*)'\s*,\s*'([^']*)'\s*\)",
        ).firstMatch(sql);
        if (kv != null) meta[kv.group(1)!] = kv.group(2)!;
      }
    }
  }

  @override
  Future<void> execute(String sql) async => _apply(sql);

  @override
  Future<void> executeBatch(List<String> statements) async {
    for (final s in statements) {
      _apply(s);
    }
  }

  @override
  Future<List<Map<String, Object?>>> query(String sql) async {
    if (sql.contains('sqlite_master')) {
      if (sql.contains("name='schema_meta'")) {
        return tables.containsKey('schema_meta')
            ? [
                {'name': 'schema_meta'},
              ]
            : const [];
      }
      return [
        for (final t in tables.keys) {'name': t},
      ];
    }
    if (sql.contains('FROM schema_meta')) {
      return [
        for (final e in meta.entries) {'key': e.key, 'value': e.value},
      ];
    }
    if (sql.contains('table_info')) {
      final t = RegExp(
        r'table_info\("?(\w+)"?\)',
      ).firstMatch(sql)?.group(1);
      final cols = tables[t] ?? const <String>[];
      return [
        for (var i = 0; i < cols.length; i++)
          {'name': cols[i], 'pk': i == 0 ? 1 : 0},
      ];
    }
    if (sql.contains('COUNT(*)')) {
      final t = RegExp(r'FROM\s+"?(\w+)"?').firstMatch(sql)?.group(1) ?? '';
      return [
        {'c': insertCounts[t] ?? 0},
      ];
    }
    return const [];
  }

  @override
  Future<void> close() async {}
}

void main() {
  late Directory temp;
  late Directory support;

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('dsplayer_actress_test');
    support = Directory('${temp.path}/support');
    await GStorage.init(dir: temp.path);
    appSupportDirPath = temp.path;
    PathProviderPlatform.instance = _FakePathProviderPlatform(temp.path);
    FxpLoader.debugSupportDirectoryProvider = () async => support;
    ActressLibraryDb.debugDocumentsProvider = () async => temp;
    MountedLibraryStore.debugDirectoryProvider = () async => temp;
  });

  tearDownAll(() async {
    FxpLoader.debugSupportDirectoryProvider = null;
    ActressLibraryDb.debugDocumentsProvider = null;
    MountedLibraryStore.debugDirectoryProvider = null;
    await Hive.close();
    await temp.delete(recursive: true).catchError((_) => temp);
  });

  group('认库（按内容不看后缀）', () {
    test('slim.sql → actress + slim 标记（slim 串含 actress_library '
        '子串，必须先判 slim）', () async {
      final d = await detectActressDbFileKindDetail('$_fx/slim.sql');
      expect(d.kind, ActressDbFileKind.actress);
      expect(d.slimLibrary, isTrue);
    });

    test('merged.sql → actress + 非 slim', () async {
      final d = await detectActressDbFileKindDetail('$_fx/merged.sql');
      expect(d.kind, ActressDbFileKind.actress);
      expect(d.slimLibrary, isFalse);
    });

    test('station.sql → station', () async {
      final d = await detectActressDbFileKindDetail('$_fx/station.sql');
      expect(d.kind, ActressDbFileKind.station);
    });

    test('magnet.sql（磁力 + 演员库结构）→ magnet', () async {
      final d = await detectActressDbFileKindDetail('$_fx/magnet.sql');
      expect(d.kind, ActressDbFileKind.magnet);
    });

    test('library.db（二进制 SQLite 魔数）→ actressDb', () async {
      final d = await detectActressDbFileKindDetail('$_fx/library.db');
      expect(d.kind, ActressDbFileKind.actressDb);
    });

    test('library.db.gz（gzip 魔数 + 解压头 SQLite）→ actressDb', () async {
      final d = await detectActressDbFileKindDetail('$_fx/library.db.gz');
      expect(d.kind, ActressDbFileKind.actressDb);
    });

    test('unknown.txt → unknown', () async {
      final d = await detectActressDbFileKindDetail('$_fx/unknown.txt');
      expect(d.kind, ActressDbFileKind.unknown);
    });

    test('改后缀不影响认库：slim 内容改名 .db 照样认 actress', () async {
      final copy = File('${temp.path}/renamed.db');
      await copy.writeAsBytes(await File('$_fx/slim.sql').readAsBytes());
      final d = await detectActressDbFileKindDetail(copy.path);
      expect(d.kind, ActressDbFileKind.actress);
      expect(d.slimLibrary, isTrue);
    });
  });

  group('SQL 拆分器', () {
    test('注释里的分号不切、\'\' 转义不脱串、跨行字符串拼接', () {
      final splitter = SqlStatementSplitter();
      final out = <String>[];
      out.addAll(splitter.addLine("-- 注释;带分号"));
      out.addAll(splitter.addLine("INSERT INTO t VALUES ('a;b''c');"));
      out.addAll(splitter.addLine("INSERT INTO t VALUES ('跨"));
      out.addAll(splitter.addLine("行');"));
      final tail = splitter.flush();
      if (tail != null) out.add(tail);
      expect(out.length, 2);
      expect(out[0], contains("'a;b''c'"));
      expect(out[1], contains('跨\n行'));
    });

    test('尾部无分号的语句 flush 出得来', () {
      final splitter = SqlStatementSplitter();
      final out = <String>[];
      out.addAll(splitter.addLine('INSERT INTO t VALUES (1)'));
      final tail = splitter.flush();
      if (tail != null) out.add(tail);
      expect(out.length, 1);
    });
  });

  group('SQL 导入整链（假执行器）', () {
    ActressSqlImporter importerFor(FakeSqlExecutor fake) {
      return ActressSqlImporter(
        executorFactory: (tempPath) async {
          await File(tempPath).create(recursive: true);
          return fake;
        },
      );
    }

    test('slim 库：slim 门直接过（不重建）、计数真数、换库落盘', () async {
      final fake = FakeSqlExecutor();
      final dbPath = '${temp.path}/slot1/女优库.db';
      final result = await importerFor(fake).importFile(
        sqlPath: '$_fx/slim.sql',
        dbPath: dbPath,
        closeDatabase: () async {},
        onProgress: (_) {},
      );
      expect(result.ok, isTrue, reason: result.error ?? '');
      expect(result.videos, 2);
      expect(result.actresses, 2);
      expect(result.playUrls, 2);
      expect(result.slimLibrary, isTrue);
      expect(await File(dbPath).exists(), isTrue);
      // slim 门：没有 DROP/重建标准表的动作。
      expect(
        fake.executed.where((s) => s.startsWith('DROP TABLE')),
        isEmpty,
      );
    });

    test('标准库：快捷通道过、非 slim', () async {
      final fake = FakeSqlExecutor();
      final dbPath = '${temp.path}/slot2/女优库.db';
      final result = await importerFor(fake).importFile(
        sqlPath: '$_fx/merged.sql',
        dbPath: dbPath,
        closeDatabase: () async {},
        onProgress: (_) {},
      );
      expect(result.ok, isTrue, reason: result.error ?? '');
      expect(result.videos, 1);
      expect(result.playUrls, 1);
      expect(result.slimLibrary, isFalse);
      expect(await File(dbPath).exists(), isTrue);
    });

    test('缺表库：拒收且不落盘（原库不动）', () async {
      final bad = File('${temp.path}/bad.sql');
      await bad.writeAsString(
        'CREATE TABLE videos (vod_id TEXT, title TEXT);\n'
        "INSERT INTO videos VALUES ('X-1', '只有标题');\n",
      );
      final fake = FakeSqlExecutor();
      final dbPath = '${temp.path}/slot3/女优库.db';
      final result = await importerFor(fake).importFile(
        sqlPath: bad.path,
        dbPath: dbPath,
        closeDatabase: () async {},
        onProgress: (_) {},
      );
      expect(result.ok, isFalse);
      expect(result.error, isNotEmpty);
      expect(await File(dbPath).exists(), isFalse);
    });

    test('取消：中途取消回中文说明、不落盘', () async {
      final fake = FakeSqlExecutor();
      final dbPath = '${temp.path}/slot4/女优库.db';
      final result = await importerFor(fake).importFile(
        sqlPath: '$_fx/slim.sql',
        dbPath: dbPath,
        closeDatabase: () async {},
        onProgress: (_) {},
        isCancelled: () => true,
      );
      expect(result.ok, isFalse);
      expect(result.error, contains('取消'));
      expect(await File(dbPath).exists(), isFalse);
    });
  });

  group('导入门面分路', () {
    const service = ActressDbImportService();

    test('站点库 → 中文拒收（走插件包）', () async {
      final r = await service.importFile(
        sourcePath: '$_fx/station.sql',
        onProgress: (_) {},
      );
      expect(r.ok, isFalse);
      expect(r.error, contains('站点库'));
      expect(r.error, contains('插件包'));
    });

    test('磁力库 → 中文拒收', () async {
      final r = await service.importFile(
        sourcePath: '$_fx/magnet.sql',
        onProgress: (_) {},
      );
      expect(r.ok, isFalse);
      expect(r.error, contains('磁力库'));
    });

    test('认不出的文件 → 中文拒收', () async {
      final r = await service.importFile(
        sourcePath: '$_fx/unknown.txt',
        onProgress: (_) {},
      );
      expect(r.ok, isFalse);
      expect(r.error, contains('认不出'));
    });

    test('二进制库取消导入：不落槽、回取消说明', () async {
      final slot = File('${temp.path}/${ActressLibraryDb.slotFileName}');
      if (await slot.exists()) await slot.delete();
      final r = await service.importFile(
        sourcePath: '$_fx/library.db',
        onProgress: (_) {},
        isCancelled: () => true,
      );
      expect(r.ok, isFalse);
      expect(r.error, contains('取消'));
      expect(await slot.exists(), isFalse);
    });
  });

  group('查询层（假查询函数）', () {
    const shape = ActressDbShape(
      slim: false,
      tables: {
        'videos',
        'actresses',
        'video_actress',
        'video_play_urls',
        'video_category',
        'video_tag',
      },
      videoColumns: {
        'vod_id',
        'title',
        'pic_url',
        'vod_remarks',
        'vod_pubdate',
        'vod_year',
        'type_name',
        'vod_content',
        'm3u8_url',
        'vod_play_url',
      },
      actressColumns: {'cate_id', 'name', 'avatar'},
    );

    ActressQueryFn fakeQ = (sql, [args]) async {
      // 名单聚合分支必须排在 COUNT 分支之前：名单 SQL 内嵌
      // COUNT(*) 聚合，先命中计数分支会把整张名单吞成一行
      // （Run 3 CI 实败，2026-12-02 接手批调整分支序；路由键
      // 2026-12-02 DB 优化批随名单改预聚合形态换 SUM(c.cnt)）。
      if (sql.contains('SUM(c.cnt)')) {
        return [
          {'name': '测试演员甲', 'avatar': 'https://img.example/a1.jpg', 'works': 3},
          {'name': '测试演员乙', 'avatar': '', 'works': 1},
        ];
      }
      if (sql.contains('FROM videos') && sql.contains('COUNT(*)')) {
        return [
          {'c': 2},
        ];
      }
      if (sql.contains('FROM actresses') && sql.contains('COUNT(*)')) {
        return [
          {'c': 2},
        ];
      }
      if (sql.contains('FROM video_play_urls') &&
          sql.contains('COUNT(*)')) {
        return [
          {'c': 2},
        ];
      }
      // 分类 SQL 的表名经 _ident 加了引号（FROM "video_category"），
      // 分支判定要容忍引号形态（Run 3 CI 实败点）。
      if (sql.contains('video_category')) {
        return [
          {'name': '测试分类', 'c': 2},
        ];
      }
      if (sql.contains('FROM video_tag')) {
        return [
          {'name': '标签一', 'c': 2},
        ];
      }
      if (sql.contains('SELECT * FROM videos')) {
        return [
          {
            'vod_id': 'SSIS-123',
            'title': 'SSIS-123 测试作品甲',
            'pic_url': 'https://img.example/v1.jpg',
            'vod_pubdate': '2024-01-02',
            'vod_year': '2024',
            'vod_content': '简介文本',
            'm3u8_url': 'https://cdn.example/ssis123.m3u8',
            'vod_play_url': '',
            'type_name': '测试分类',
          },
        ];
      }
      if (sql.contains('FROM video_actress')) {
        return [
          {'cate_id': 'a1', 'name': '测试演员甲', 'avatar': 'https://img.example/a1.jpg'},
        ];
      }
      if (sql.contains('FROM video_play_urls')) {
        return [
          {'play_url': 'https://cdn.example/ssis123.m3u8', 'play_from': '主线'},
        ];
      }
      if (sql.contains('FROM videos v')) {
        return [
          {
            'vod_id': 'SSIS-123',
            'title': 'SSIS-123 测试作品甲',
            'pic_url': 'https://img.example/v1.jpg',
            'vod_remarks': '',
            'vod_pubdate': '2024-01-02',
            'vod_year': '2024',
            'type_name': '测试分类',
          },
        ];
      }
      return const [];
    };

    test('计数只数真行数', () async {
      final counts = await actressCounts(fakeQ);
      expect(counts.videos, 2);
      expect(counts.actresses, 2);
      expect(counts.playUrls, 2);
      expect(counts.hasLibrary, isTrue);
    });

    test('名单按名聚合出数（同名多 cate 合并计数）', () async {
      final roster = await actressRoster(fakeQ);
      expect(roster.length, 2);
      expect(roster.first.name, '测试演员甲');
      expect(roster.first.works, 3);
    });

    test('分类/标签带计数', () async {
      final cats = await actressCategories(fakeQ, shape);
      expect(cats.single.name, '测试分类');
      expect(cats.single.count, 2);
      final tags = await actressTags(fakeQ, shape);
      expect(tags.single.name, '标签一');
    });

    test('作品列表行映射', () async {
      final works = await actressWorks(fakeQ, shape, search: 'SSIS-123');
      expect(works.single.vodId, 'SSIS-123');
      expect(works.single.category, '测试分类');
    });

    test('详情：库线出线、演员关联、磁力分流', () async {
      final detail = await actressWorkDetail(fakeQ, shape, 'SSIS-123');
      expect(detail, isNotNull);
      expect(detail!.work.title, contains('测试作品甲'));
      expect(detail.work.actresses.single.name, '测试演员甲');
      expect(detail.lines.single.url, contains('ssis123.m3u8'));
      expect(detail.magnets, isEmpty);
    });
  });

  group('通用分类器与播放拆分（纯函数）', () {
    test('列角色判定：封面/播放/标题/番号', () {
      expect(roleForColumn('pic_url')?.$1, GenericDbRole.cover);
      expect(roleForColumn('play_url')?.$1, GenericDbRole.playUrl);
      expect(roleForColumn('title')?.$1, GenericDbRole.title);
      expect(roleForColumn('vod_id')?.$1, GenericDbRole.code);
    });

    test('通用表分类：认出作品表与演员表', () {
      final schema = classifyGenericTables({
        'movies': ['id', 'name', 'cover', 'url'],
        'stars': ['id', 'name', 'avatar'],
      });
      expect(schema.worksTable?.table, 'movies');
      expect(schema.personsTable?.table, 'stars');
    });

    test('extractPlayUrl：JSON 与 name\$url 形态', () {
      expect(
        extractPlayUrl('[{"url":"https://a.example/1.m3u8"}]'),
        'https://a.example/1.m3u8',
      );
      expect(
        extractPlayUrl('正片\$https://a.example/2.m3u8'),
        'https://a.example/2.m3u8',
      );
    });

    test('splitActressPlayField：MacCMS 多线多集拆分 + 磁力标记', () {
      final eps = splitActressPlayField(
        '第1集\$https://a.example/1.m3u8#第2集\$https://a.example/2.m3u8'
        '\$\$\$magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567',
      );
      expect(eps.length, 3);
      expect(eps.first.name, '第1集');
      expect(eps.last.isMagnet, isTrue);
    });

    test('挂载标题/封面失效判定', () {
      expect(mountedTitleLooksBroken(''), isTrue);
      expect(
        mountedTitleLooksBroken(
          '0123456789abcdef0123456789abcdef01234567',
        ),
        isTrue,
      );
      expect(mountedTitleLooksBroken('正常标题 SSIS-123'), isFalse);
      expect(mountedCoverLooksBroken(''), isTrue);
      expect(mountedCoverLooksBroken('https://img.example/x.jpg'), isFalse);
    });
  });

  group('JavDB 网页解析', () {
    test('卡片解析（jar 式 HTML）：番号/标题/封面', () {
      const html = '''
<div class="movie-list"><div class="item">
<a href="/v/Ab12Cd" class="box" title="SSIS-123 テストタイトル">
<img src="https://img.example/thumb.jpg">
<div class="video-title"><strong>SSIS-123</strong> テスト</div>
</a></div></div>''';
      final movies = javdbParseCardsHtml(html);
      expect(movies.single.id, 'Ab12Cd');
      expect(movies.single.number, 'SSIS-123');
      expect(movies.single.coverUrl, 'https://img.example/thumb.jpg');
    });

    test('详情解析（合成 HTML）：封面/剧照/演员/磁力/日期', () {
      const html = '''
<html><head><meta property="og:image" content="https://img.example/cover.jpg"></head>
<body>
<h2 class="title is-4">SSIS-123 テストタイトル</h2>
<div>番號: <span>SSIS-123</span></div>
<div>發行日期: <span>2024-01-02</span></div>
<div class="tile-item" href="https://img.example/still1.jpg"></div>
<a href="/actors/Xy99">テスト女優</a>
<a href="magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&amp;dn=x">1.5GB 2024-01-03</a>
<span>4.4分, 由1414人評價</span>
</body></html>''';
      final d = javdbParseDetailHtml(html, 'Ab12Cd');
      expect(d.number, 'SSIS-123');
      expect(d.coverUrl, 'https://img.example/cover.jpg');
      expect(d.stills, contains('https://img.example/still1.jpg'));
      expect(d.actresses.single.name, 'テスト女優');
      expect(d.magnets.single.url, startsWith('magnet:?xt=urn:btih:'));
      expect(d.magnets.single.sizeText, contains('GB'));
      expect(d.dateText, '2024-01-02');
      expect(d.scoreText, contains('1414'));
    });

    test('演员页有效性判定', () {
      expect(javdbLooksLikeActorPage('x' * 100), isFalse);
      final page = '${'x' * 2100} movie-list /v/abc';
      expect(javdbLooksLikeActorPage(page), isTrue);
    });

    test('镜像轮换：第一个镜像抛错落第二个', () async {
      var calls = 0;
      final client = JavdbWebClient(
        fetch: (url) async {
          calls++;
          if (url.contains('javdb580')) throw StateError('连不上');
          return '<div class="movie-list">${'x' * 400}</div>';
        },
      );
      final html = await client.searchWorks('SSIS-123').then(
        (_) => 'ok',
        onError: (_) => 'err',
      );
      expect(html, 'ok');
      expect(calls, 2);
    });
  });

  group('在线链拆线与离线口', () {
    test('parseActressT4Play：多线拆分 + 正文磁力收拢', () {
      final vod = T4Vod(
        vodId: 'x1',
        vodName: 'SSIS-123 测试',
        playFrom: '线A\$\$\$线B',
        playUrl:
            '第1集\$https://a.example/1.m3u8#第2集\$https://a.example/2.m3u8'
            '\$\$\$正片\$https://b.example/1.m3u8',
        content:
            '简介 magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567 在此',
      );
      final play = parseActressT4Play(vod, '1wk');
      expect(play.lines.length, 3);
      expect(play.lines.first.flag, '线A');
      expect(play.magnets.single.source, '1wk');
    });

    test('离线口未接通：如实中文说明、绝不假装已提交', () async {
      final r = await const NotConnectedActressOfflinePort().submitMagnet(
        'magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567',
      );
      expect(r.ok, isFalse);
      expect(r.message, contains('115'));
      expect(r.message, contains('还没接通'));
    });
  });

  group('模块显隐账', () {
    test('默认显示、关掉只记账、再开恢复', () {
      expect(ModuleVisibility.isVisible('actress'), isTrue);
      ModuleVisibility.setVisible('actress', false);
      expect(ModuleVisibility.isVisible('actress'), isFalse);
      expect(ModuleVisibility.isVisible('other'), isTrue);
      ModuleVisibility.setVisible('actress', true);
      expect(ModuleVisibility.isVisible('actress'), isTrue);
    });

    test('模块描述解析：正常/坏骨架', () {
      final desc = parseActressModuleDescriptor(
        '{"id":"actress","name":"演员库","sources":['
        '{"file":"py/missav.py","name":"MissAV","homeUrl":"https://missav.ws"},'
        '{"file":"py/chaoliu.py","name":"潮流"}],"data":["data/x.json"]}',
      );
      expect(desc, isNotNull);
      expect(desc!.sources.length, 2);
      expect(desc.sources.first.homeUrl, 'https://missav.ws');
      expect(parseActressModuleDescriptor('{"name":"缺id"}'), isNull);
      expect(parseActressModuleDescriptor('不是json'), isNull);
      expect(
        parseActressModuleDescriptor('{"id":"actress","sources":{}}'),
        isNull,
      );
    });
  });

  group('模块包整链（fxp module 载荷）', () {
    late ActressModuleManager manager;

    setUp(() {
      Get.put(SiteController());
      manager = Get.put(ActressModuleManager());
    });

    tearDown(() async {
      Get.reset();
      await GStorage.site.clear();
      await GStorage.setting.clear();
      PySourceStore.unregisterExternalLocalPaths(
        PySourceStore.externalLocalPaths.keys.toList(),
      );
      final root = Directory('${support.path}/fxp_plugins');
      if (await root.exists()) await root.delete(recursive: true);
    });

    List<int> modulePackage({String moduleJson = ''}) {
      final json =
          moduleJson.isNotEmpty
              ? moduleJson
              : '{"id":"actress","name":"演员库","sources":['
                  '{"file":"py/missav.py","name":"MissAV","homeUrl":"https://missav.ws"},'
                  '{"file":"py/chaoliu.py","name":"潮流"}]}';
      return buildFxpPackageBytes(
        pluginId: 'actress-module-test',
        name: '演员库模块包',
        version: '1.0.0',
        module: {'id': 'actress'},
        payloads: [
          (type: 'module', name: 'module.json', bytes: utf8.encode(json)),
          (
            type: 'module',
            name: 'py/missav.py',
            bytes: utf8.encode('# missav spider'),
          ),
          (
            type: 'module',
            name: 'py/chaoliu.py',
            bytes: utf8.encode('# chaoliu spider'),
          ),
        ],
      );
    }

    test('装 → 账有 modules 段、管理器激活、py 登记、站点成形；'
        '卸 → 全摘净', () async {
      final result = await FxpLoader.instance.installFromBytes(
        Uint8List.fromList(modulePackage()),
      );
      expect(result.modules.single.moduleId, 'actress');
      expect(manager.installed.value, isTrue);
      expect(manager.navVisible.value, isTrue);
      expect(manager.descriptor.value?.sources.length, 2);
      expect(
        PySourceStore.externalLocalPaths.keys,
        containsAll(['actressmod_missav', 'actressmod_chaoliu']),
      );
      final sites = manager.moduleSites();
      expect(sites.length, 2);
      expect(sites.first.sourceType, 'py-local');
      // 模块源不进站点表（导航模块自有，不污染片库站点列表）。
      expect(
        SiteController.to.sites.where((s) => s.key.startsWith('actressmod_')),
        isEmpty,
      );

      final removed = await FxpLoader.instance.uninstall(
        'actress-module-test',
      );
      expect(removed, isTrue);
      expect(manager.installed.value, isFalse);
      expect(manager.navVisible.value, isFalse);
      expect(PySourceStore.externalLocalPaths.keys, isEmpty);
    });

    test('坏 module.json 整包拒装（落盘前验）', () async {
      final bytes = modulePackage(moduleJson: '{"name":"缺id与sources"}');
      await expectLater(
        FxpLoader.instance.installFromBytes(Uint8List.fromList(bytes)),
        throwsA(anything),
      );
      expect(manager.installed.value, isFalse);
    });

    test('未知模块 id 拒装', () async {
      final bytes = buildFxpPackageBytes(
        pluginId: 'unknown-module',
        name: '未知模块',
        version: '1.0.0',
        module: {'id': 'foobar'},
        payloads: [
          (type: 'module', name: 'module.json', bytes: utf8.encode('{}')),
        ],
      );
      expect(
        () => peekFxpManifest(Uint8List.fromList(bytes)),
        throwsFormatException,
      );
    });

    test('显隐：关掉开关 navVisible 落、模块仍在装', () async {
      await FxpLoader.instance.installFromBytes(
        Uint8List.fromList(modulePackage()),
      );
      expect(manager.navVisible.value, isTrue);
      manager.setVisiblePref(false);
      expect(manager.installed.value, isTrue);
      expect(manager.navVisible.value, isFalse);
      manager.setVisiblePref(true);
      expect(manager.navVisible.value, isTrue);
      await FxpLoader.instance.uninstall('actress-module-test');
    });
  });

  group('挂载库登记（JSON 账）', () {
    test('挂载登记 → 列表出账 → 取消挂载摘账且删私有副本', () async {
      final src = File('${temp.path}/外挂测试.db');
      await src.writeAsBytes(await File('$_fx/library.db').readAsBytes());
      final entry = await MountedLibraryStore.instance.mountFromPicked(
        src.path,
      );
      expect(entry.path, contains('mounted_dbs'));
      expect(await File(entry.path).exists(), isTrue);
      final listed = await MountedLibraryStore.instance.load();
      expect(listed.map((e) => e.path), contains(entry.path));
      await MountedLibraryStore.instance.unmount(entry.path);
      final after = await MountedLibraryStore.instance.load();
      expect(after.map((e) => e.path), isNot(contains(entry.path)));
      expect(await File(entry.path).exists(), isFalse);
    });
  });
}
