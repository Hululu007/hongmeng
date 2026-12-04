/// 演员库分类点击性能批契约（REPORT_ACTRESS_CATEGORY_PERF）：
/// ①派生表适用判定与在位检查（纯函数）——瘦身形三件全建、
/// 完整形有原生副表不建、缺列/缺关联表逐项关；
/// ②标签串拆分口径与派生构建同源（分隔符宽容集＋去重）；
/// ③查询改道形态（假查询录 SQL）——标签计数走派生小表、
/// 标签过滤走派生会员表密度分治（稠密 EXISTS/稀疏 IN、无
/// LIKE）、分类内名单内层计数换派生表且排序口径不变；
/// ④键集分页形态——vod_id 单键出序时谓词＋OFFSET 归零、
/// pubdate 出序时游标被忽略（口径不变）。
/// 真 SQLite 上的新旧对拍与耗时数字在报告里（slim3 母库实
/// 测），本文件只锁代码形态与纯函数口径（本机无
/// sqflite_common_ffi，与 actress_db_perf_test 同例）。
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/actress/actress_derived_tables.dart';
import 'package:ds_player/services/actress/actress_library_db.dart';

/// slim3 母库的真形（探形口径：表名/列名小写集）。
ActressDbShape slimShape({Set<String> extraTables = const {}}) {
  return ActressDbShape(
    slim: true,
    tables: {
      'videos',
      'actresses',
      'video_actress',
      'video_play_urls',
      'tags',
      ...extraTables,
    },
    videoColumns: const {
      'vod_id',
      'title',
      'pic_url',
      'category',
      'tags',
      'stills',
    },
    actressColumns: const {'cate_id', 'name', 'avatar', 'sex'},
  );
}

/// 录 SQL 的假查询：按 SQL 关键词分发罐装行。
class _Recorder {
  _Recorder({this.countValue = 0, this.mainRows = const []});

  final int countValue;
  final List<Map<String, Object?>> mainRows;
  final calls = <({String sql, List<Object?>? args})>[];

  Future<List<Map<String, Object?>>> call(
    String sql, [
    List<Object?>? args,
  ]) async {
    calls.add((sql: sql, args: args));
    if (sql.contains('COUNT(*)')) {
      return [
        {'c': countValue},
      ];
    }
    return mainRows;
  }

  String get lastSql => calls.last.sql;
  List<Object?>? get lastArgs => calls.last.args;
}

void main() {
  group('actressDerivedPlanFor 派生适用判定', () {
    test('瘦身形（行内 category/tags、无副表）→ 三件全建', () {
      final plan = actressDerivedPlanFor(
        tables: const {
          'videos',
          'actresses',
          'video_actress',
          'video_play_urls',
          'tags',
        },
        videoColumns: const {'vod_id', 'category', 'tags'},
      );
      expect(plan.tagTables, isTrue);
      expect(plan.cateCategory, isTrue);
      expect(plan.any, isTrue);
    });

    test('完整形有原生副表 → 不建派生（原生即成员表）', () {
      final plan = actressDerivedPlanFor(
        tables: const {
          'videos',
          'actresses',
          'video_actress',
          'video_category',
          'video_tag',
        },
        videoColumns: const {'vod_id', 'category', 'tags'},
      );
      expect(plan.tagTables, isFalse);
      expect(plan.cateCategory, isFalse);
    });

    test('无 tags 列 → 标签两表关；无 video_actress → 分类表关', () {
      final noTags = actressDerivedPlanFor(
        tables: const {'videos', 'actresses', 'video_actress'},
        videoColumns: const {'vod_id', 'category'},
      );
      expect(noTags.tagTables, isFalse);
      expect(noTags.cateCategory, isTrue);
      final noJoin = actressDerivedPlanFor(
        tables: const {'videos', 'actresses'},
        videoColumns: const {'vod_id', 'category', 'tags'},
      );
      expect(noJoin.tagTables, isTrue);
      expect(noJoin.cateCategory, isFalse);
    });
  });

  group('actressDerivedCompleteFor 在位检查', () {
    const plan = ActressDerivedPlan(tagTables: true, cateCategory: true);

    test('三件齐 → 齐', () {
      expect(
        actressDerivedCompleteFor(
          plan: plan,
          tables: const {
            actressDerivedVideoTagTable,
            actressDerivedTagCountsTable,
            actressDerivedCateCategoryTable,
          },
        ),
        isTrue,
      );
    });

    test('缺计数小表 → 不齐（成员表单独在位不算）', () {
      expect(
        actressDerivedCompleteFor(
          plan: plan,
          tables: const {
            actressDerivedVideoTagTable,
            actressDerivedCateCategoryTable,
          },
        ),
        isFalse,
      );
    });

    test('计划外（完整形）→ 恒齐，不要求派生表', () {
      expect(
        actressDerivedCompleteFor(
          plan: const ActressDerivedPlan(
            tagTables: false,
            cateCategory: false,
          ),
          tables: const {},
        ),
        isTrue,
      );
    });
  });

  group('splitActressTags 拆分口径（构建与抽样降级同源）', () {
    test('宽容分隔符集＋修剪＋行内去重', () {
      expect(
        splitActressTags('単体作品|ハイビジョン，独占配信、4K/高清;字幕；特典#x,,単体作品'),
        ['単体作品', 'ハイビジョン', '独占配信', '4K', '高清', '字幕', '特典', 'x'],
      );
    });

    test('空串/纯分隔符 → 空', () {
      expect(splitActressTags(''), isEmpty);
      expect(splitActressTags('||，、'), isEmpty);
    });
  });

  group('actressTags 改道', () {
    test('派生计数在位 → 读小表真计数、无抽样查询', () async {
      final rec = _Recorder(
        mainRows: const [
          {'name': '単体作品', 'c': 180503},
          {'name': 'ハイビジョン', 'c': 183579},
        ],
      );
      final tags = await actressTags(
        rec.call,
        slimShape(
          extraTables: const {
            actressDerivedVideoTagTable,
            actressDerivedTagCountsTable,
          },
        ),
        limit: 24,
      );
      expect(rec.calls, hasLength(1));
      expect(rec.lastSql, contains(actressDerivedTagCountsTable));
      expect(tags.first, (name: '単体作品', count: 180503));
    });

    test('派生不在位 → 退回抽样口径（行为与改前一致）', () async {
      final rec = _Recorder(
        mainRows: const [
          {'tags': 'a|b'},
          {'tags': 'a'},
        ],
      );
      final tags = await actressTags(rec.call, slimShape());
      expect(rec.lastSql, contains('SELECT tags FROM videos'));
      expect(tags, [(name: 'a', count: 2), (name: 'b', count: 1)]);
    });
  });

  group('actressWorks 标签改道与键集', () {
    test('稠密标签（≥2 万）→ 派生成员表 EXISTS、无 LIKE', () async {
      final rec = _Recorder(countValue: actressWorksExistsThreshold);
      await actressWorks(
        rec.call,
        slimShape(extraTables: const {actressDerivedVideoTagTable}),
        tag: '単体作品',
      );
      expect(rec.calls.first.sql, contains(actressDerivedVideoTagTable));
      expect(rec.lastSql, contains('EXISTS (SELECT 1 FROM'));
      expect(rec.lastSql, contains(actressDerivedVideoTagTable));
      expect(rec.lastSql, isNot(contains('LIKE')));
    });

    test('稀疏标签 → 派生成员表 IN 形态', () async {
      final rec = _Recorder(countValue: 12);
      await actressWorks(
        rec.call,
        slimShape(extraTables: const {actressDerivedVideoTagTable}),
        tag: '小众标签',
      );
      expect(rec.lastSql, contains('IN (SELECT vod_id FROM'));
      expect(rec.lastSql, contains(actressDerivedVideoTagTable));
    });

    test('派生不在位 → 标签仍走 LIKE（降级口径不变）', () async {
      final rec = _Recorder();
      await actressWorks(rec.call, slimShape(), tag: '単体作品');
      expect(rec.lastSql, contains('v.tags LIKE ?'));
    });

    test('键集：vod_id 单键出序 → 谓词 v.vod_id > ? 且 OFFSET 归零', () async {
      final rec = _Recorder();
      await actressWorks(
        rec.call,
        slimShape(),
        category: '有码',
        offset: 240000,
        limit: 60,
        afterVodId: 'ZZZ-999',
      );
      expect(rec.lastSql, contains('v.vod_id > ?'));
      expect(rec.lastArgs, ['有码', 'ZZZ-999', 60, 0]);
    });

    test('键集：pubdate 出序库形忽略游标、OFFSET 原样', () async {
      final rec = _Recorder();
      const shape = ActressDbShape(
        slim: false,
        tables: {'videos', 'actresses', 'video_actress', 'video_play_urls'},
        videoColumns: {'vod_id', 'title', 'pic_url', 'vod_pubdate'},
        actressColumns: {'cate_id', 'name', 'avatar', 'sex'},
      );
      await actressWorks(
        rec.call,
        shape,
        offset: 120,
        limit: 60,
        afterVodId: 'ZZZ-999',
      );
      expect(rec.lastSql, isNot(contains('v.vod_id > ?')));
      expect(rec.lastArgs, [60, 120]);
    });
  });

  group('actressRosterInCategory 派生改道', () {
    test('派生在位 → 内层计数走派生表、排序口径不变、行映射不变', () async {
      final rec = _Recorder(
        mainRows: const [
          {'name': '演员甲', 'avatar': 'https://x/1.jpg', 'works': 42},
        ],
      );
      final people = await actressRosterInCategory(
        rec.call,
        slimShape(extraTables: const {actressDerivedCateCategoryTable}),
        category: '有码',
      );
      expect(rec.lastSql, contains(actressDerivedCateCategoryTable));
      expect(rec.lastSql, contains('ORDER BY works DESC, name ASC'));
      expect(rec.lastSql, isNot(contains('video_actress va')));
      expect(people.single.name, '演员甲');
      expect(people.single.works, 42);
      expect(people.single.avatar, 'https://x/1.jpg');
    });

    test('派生不在位 → 原口径（video_actress 关联聚合）', () async {
      final rec = _Recorder();
      await actressRosterInCategory(
        rec.call,
        slimShape(),
        category: '有码',
      );
      expect(rec.lastSql, contains('video_actress va'));
    });
  });
}
