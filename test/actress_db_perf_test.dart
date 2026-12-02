import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/actress/actress_db_indexes.dart';
import 'package:ds_player/services/actress/actress_library_db.dart';
import 'package:ds_player/services/actress/actress_models.dart';
import 'package:ds_player/services/actress/actress_online_service.dart';

/// 演员库 DB 读写优化批契约测试（REPORT_ACTRESS_DB_PERF）：
/// 组一＝索引补建目标判定（纯函数）——全表无覆盖全建、母库
/// 自带覆盖跳过、瘦身库缺表不建、无 pubdate 列不建排序索引、
/// 建后幂等为空；组二＝补建执行（假连接）——建成清单＋
/// ANALYZE、单条失败不挡其余、整体不抛；组三＝名单改写 SQL
/// 形态——预聚合替换相关子查询、头像子查询保留、分类名单
/// 参数收成一份、行映射口径不变；组四＝计数并行后的映射；
/// 组五＝本地线网页形态打标与全灭诚实文案。真 SQLite 上的
/// 旧/新对拍与耗时数字在报告里（母库实测），本文件只锁代码
/// 形态与纯函数口径。
void main() {
  group('actressPerfIndexesToBuild 索引目标判定', () {
    const allTables = {
      'videos',
      'actresses',
      'video_actress',
      'video_category',
      'video_tag',
      'video_play_urls',
    };

    test('无任何覆盖 → 六条全建、名字带统一前缀', () {
      final targets = actressPerfIndexesToBuild(
        tables: allTables,
        coveredFirstColumns: const {},
        hasPubdateColumn: true,
      );
      expect(targets, hasLength(6));
      for (final t in targets) {
        expect(t.name, startsWith(actressPerfIndexPrefix));
        expect(t.statement, contains('IF NOT EXISTS'));
      }
      final videos = targets.singleWhere((t) => t.table == 'videos');
      expect(videos.statement, contains('vod_pubdate DESC'));
    });

    test('无 vod_pubdate 列的库形 → 不建 videos 排序索引', () {
      final targets = actressPerfIndexesToBuild(
        tables: allTables,
        coveredFirstColumns: const {},
      );
      expect(targets.map((t) => t.table), isNot(contains('videos')));
      expect(targets, hasLength(5));
    });

    test('母库自带覆盖（cate/main/tag/vod 首列）→ 只补 actresses 与 videos', () {
      final targets = actressPerfIndexesToBuild(
        tables: allTables,
        coveredFirstColumns: const {
          'video_actress': {'cate_id'},
          'video_category': {'main_category'},
          'video_tag': {'tag_name'},
          'video_play_urls': {'vod_id'},
        },
        hasPubdateColumn: true,
      );
      expect(targets.map((t) => t.table), ['actresses', 'videos']);
    });

    test('瘦身库缺副表 → 不给不存在的表建索引', () {
      final targets = actressPerfIndexesToBuild(
        tables: const {
          'videos',
          'actresses',
          'video_actress',
          'video_play_urls',
        },
        coveredFirstColumns: const {},
        hasPubdateColumn: true,
      );
      expect(targets.map((t) => t.table), [
        'actresses',
        'video_actress',
        'video_play_urls',
        'videos',
      ]);
    });

    test('建后覆盖齐 → 待补为空（幂等）', () {
      final targets = actressPerfIndexesToBuild(
        tables: allTables,
        coveredFirstColumns: const {
          'actresses': {'name'},
          'video_actress': {'cate_id'},
          'video_category': {'main_category'},
          'video_tag': {'tag_name'},
          'video_play_urls': {'vod_id'},
          'videos': {'vod_pubdate'},
        },
        hasPubdateColumn: true,
      );
      expect(targets, isEmpty);
    });
  });

  group('ensureActressPerfIndexes 补建执行（假连接）', () {
    ActressIndexQueryFn fakeQuery({
      required Set<String> tables,
      required Map<String, Set<String>> covered,
    }) {
      final firstByIndex = <String, String>{};
      return (sql, [args]) async {
        if (sql.contains('sqlite_master')) {
          return [
            for (final t in tables) {'name': t},
          ];
        }
        if (sql.startsWith('PRAGMA table_info')) {
          return [
            {'name': 'vod_id'},
            {'name': 'vod_pubdate'},
          ];
        }
        if (sql.startsWith('PRAGMA index_list')) {
          final table = sql.substring(
            'PRAGMA index_list('.length,
            sql.length - 1,
          );
          final firsts = covered[table] ?? const <String>{};
          final rows = <Map<String, Object?>>[];
          for (final f in firsts) {
            final indexName = 'fake_idx_${table}_$f';
            firstByIndex[indexName] = f;
            rows.add({'name': indexName});
          }
          return rows;
        }
        if (sql.startsWith('PRAGMA index_info')) {
          final name = sql.substring(
            'PRAGMA index_info('.length,
            sql.length - 1,
          );
          return [
            {'name': firstByIndex[name] ?? ''},
          ];
        }
        return const [];
      };
    }

    test('建成清单与 ANALYZE；覆盖齐后第二次零建成', () async {
      final executed = <String>[];
      final covered = <String, Set<String>>{};
      Future<void> exec(String sql) async {
        executed.add(sql);
        // 模拟建后覆盖出现：解析出表与首列记进 covered。
        final m = RegExp(r'ON (\w+)\((\w+)').firstMatch(sql);
        if (m != null) {
          covered.putIfAbsent(m.group(1)!, () => {}).add(m.group(2)!);
        }
      }

      final query = fakeQuery(
        tables: const {
          'videos',
          'actresses',
          'video_actress',
          'video_category',
          'video_tag',
          'video_play_urls',
        },
        covered: covered,
      );
      final first = await ensureActressPerfIndexes(
        query: query,
        execute: exec,
      );
      expect(first.ok, isTrue);
      expect(first.built, hasLength(6));
      expect(first.analyzed, isTrue);
      expect(executed.where((s) => s == 'ANALYZE'), hasLength(1));

      final second = await ensureActressPerfIndexes(
        query: query,
        execute: exec,
      );
      expect(second.ok, isTrue);
      expect(second.built, isEmpty);
    });

    test('单条建失败 → 记 error、其余照建、不抛', () async {
      var calls = 0;
      final result = await ensureActressPerfIndexes(
        query: fakeQuery(
          tables: const {'actresses', 'video_actress'},
          covered: const {},
        ),
        execute: (sql) async {
          calls++;
          if (calls == 1) throw StateError('disk full');
        },
      );
      expect(result.ok, isFalse);
      expect(result.error, contains('disk full'));
      expect(result.built, hasLength(1));
    });
  });

  group('名单改写 SQL 形态（假查询函数捕获）', () {
    Future<String> captureSql(
      Future<void> Function(ActressQueryFn q) run,
    ) async {
      String? sql;
      Future<List<Map<String, Object?>>> q(
        String s, [
        List<Object?>? args,
      ]) async {
        sql = s;
        return const [];
      }

      await run(q);
      return sql!;
    }

    test('actressRoster：预聚合替换相关子查询、头像子查询保留', () async {
      final sql = await captureSql((q) => actressRoster(q));
      expect(sql, contains('SUM(c.cnt)'));
      expect(sql, contains('SELECT DISTINCT name FROM actresses'));
      expect(sql, isNot(contains('IN (SELECT cate_id FROM actresses')));
      expect(sql, contains("av.avatar LIKE 'http%'"));
      expect(sql, contains('COALESCE(w.works, 0)'));
    });

    test('actressRosterInCategory：分类参数只剩一份', () async {
      List<Object?>? seenArgs;
      Future<List<Map<String, Object?>>> q(
        String s, [
        List<Object?>? args,
      ]) async {
        seenArgs = args;
        return const [];
      }

      const shape = ActressDbShape(
        slim: false,
        tables: {'videos', 'actresses', 'video_actress', 'video_category'},
        videoColumns: {'vod_id', 'vod_pubdate'},
        actressColumns: {'cate_id', 'name', 'avatar'},
      );
      await actressRosterInCategory(q, shape, category: '有码');
      expect(seenArgs, ['有码', 60, 0]);
    });

    test('actressRoster 行映射：裸根头像滤空、works 直取', () async {
      Future<List<Map<String, Object?>>> q(
        String s, [
        List<Object?>? args,
      ]) async {
        return [
          {'name': '甲', 'avatar': 'https://v.example.com/', 'works': 7},
          {'name': '乙', 'avatar': 'https://img.example.com/a/b.jpg', 'works': 3},
        ];
      }

      final people = await actressRoster(q);
      expect(people[0].avatar, isEmpty);
      expect(people[0].works, 7);
      expect(people[1].avatar, 'https://img.example.com/a/b.jpg');
    });
  });

  group('actressCounts 并行映射', () {
    test('三项各归其位', () async {
      Future<List<Map<String, Object?>>> q(
        String sql, [
        List<Object?>? args,
      ]) async {
        if (sql.contains('FROM videos')) return [{'c': 11}];
        if (sql.contains('FROM actresses')) return [{'c': 22}];
        return [{'c': 33}];
      }

      final counts = await actressCounts(q);
      expect(counts.videos, 11);
      expect(counts.actresses, 22);
      expect(counts.playUrls, 33);
    });
  });

  group('actressWorks 副表过滤形态分治（件四）', () {
    const shape = ActressDbShape(
      slim: false,
      tables: {
        'videos',
        'actresses',
        'video_actress',
        'video_category',
        'video_tag',
      },
      videoColumns: {'vod_id', 'title', 'pic_url', 'vod_pubdate'},
      actressColumns: {'cate_id', 'name', 'avatar'},
    );

    Future<({String sql, List<Object?>? args})> runWorks({
      int members = 0,
      String category = '',
      String tag = '',
      String search = '',
      ActressDbShape? useShape,
    }) async {
      String? sql;
      List<Object?>? args;
      Future<List<Map<String, Object?>>> q(
        String s, [
        List<Object?>? a,
      ]) async {
        if (s.startsWith('SELECT COUNT(*) FROM video_category') ||
            s.startsWith('SELECT COUNT(*) FROM video_tag')) {
          return [
            {'c': members},
          ];
        }
        sql = s;
        args = a;
        return const [];
      }

      await actressWorks(
        q,
        useShape ?? shape,
        category: category,
        tag: tag,
        search: search,
      );
      return (sql: sql!, args: args);
    }

    test('大分类（成员过线）→ EXISTS 顺索引形', () async {
      final r = await runWorks(members: 250000, category: '有码');
      expect(r.sql, contains('EXISTS (SELECT 1 FROM video_category vc'));
      expect(r.args, ['有码', 60, 0]);
    });

    test('小分类 → IN 形', () async {
      final r = await runWorks(members: 153, category: '中文有码');
      expect(r.sql, contains('v.vod_id IN (SELECT vod_id FROM video_category'));
    });

    test('大标签 → EXISTS 形', () async {
      final r = await runWorks(members: 180000, tag: 'ハイビジョン');
      expect(r.sql, contains('EXISTS (SELECT 1 FROM video_tag vt'));
    });

    test('带关键词＋有日期列 → NOT INDEXED 钉死扫描计划', () async {
      final r = await runWorks(search: 'SSIS');
      expect(r.sql, contains('FROM videos v NOT INDEXED'));
    });

    test('带关键词但无日期列 → 不加 NOT INDEXED', () async {
      const noPub = ActressDbShape(
        slim: false,
        tables: {'videos', 'actresses', 'video_actress'},
        videoColumns: {'vod_id', 'title', 'pic_url'},
        actressColumns: {'cate_id', 'name', 'avatar'},
      );
      final r = await runWorks(search: 'SSIS', useShape: noPub);
      expect(r.sql, isNot(contains('NOT INDEXED')));
    });
  });

  group('本地线网页形态（件五）', () {
    const shape = ActressDbShape(
      slim: false,
      tables: {
        'videos',
        'actresses',
        'video_actress',
        'video_category',
        'video_play_urls',
      },
      videoColumns: {'vod_id', 'title', 'pic_url', 'vod_play_url'},
      actressColumns: {'cate_id', 'name', 'avatar'},
    );

    ActressQueryFn detailQuery() {
      return (sql, [args]) async {
        if (sql.startsWith('SELECT * FROM videos')) {
          return [
            {'vod_id': 'X-1', 'title': 'X-1 标题', 'pic_url': ''},
          ];
        }
        if (sql.contains('FROM video_play_urls')) {
          return [
            {
              'play_url': 'https://missav.example/v/x-1',
              'play_from': 'MissAV',
            },
            {
              'play_url': 'https://cdn.example.com/x-1/index.m3u8',
              'play_from': '直链源',
            },
          ];
        }
        return const [];
      };
    }

    test('actressWorkDetail：网页形态本地线打 webPage 标、媒体线不打', () async {
      final detail = await actressWorkDetail(detailQuery(), shape, 'X-1');
      expect(detail, isNotNull);
      final web = detail!.lines.firstWhere((l) => l.label == 'MissAV');
      final media = detail.lines.firstWhere((l) => l.label == '直链源');
      expect(web.webPage, isTrue);
      expect(web.isDirect, isFalse);
      expect(media.webPage, isFalse);
      expect(media.isDirect, isTrue);
    });

    test('actressWebFormLineNotice：库内网页线给区分文案、其余 null', () {
      const webLocal = ActressPlayLine(
        label: 'MissAV',
        url: 'https://missav.example/v/x-1',
        source: '本地库',
        webPage: true,
      );
      const mediaLocal = ActressPlayLine(
        label: '直链源',
        url: 'https://cdn.example.com/x.m3u8',
        source: '本地库',
      );
      const webStation = ActressPlayLine(
        label: '正片',
        url: 'https://missav.example/v/x-1',
        source: '某站',
        webPage: true,
      );
      expect(actressWebFormLineNotice([webLocal]), contains('网页'));
      expect(actressWebFormLineNotice([mediaLocal]), isNull);
      expect(actressWebFormLineNotice([webStation]), isNull);
      expect(actressWebFormLineNotice(const []), isNull);
      expect(actressLineIsLocalLibrary(webLocal), isTrue);
      expect(actressLineIsLocalLibrary(webStation), isFalse);
    });
  });
}
