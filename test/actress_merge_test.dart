import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/actress/actress_favorites.dart';
import 'package:ds_player/services/actress/actress_merge_service.dart';
import 'package:ds_player/services/actress/actress_models.dart';

/// 演员库本地/在线合并批契约测试（REPORT_ACTRESS_MERGE）：
/// 组一＝合并层纯函数——同名合并去重、计数取大不相加、标记
/// 真值表全组合、分类合并去重、统计行分列不冒充。
/// 全部离线纯函数，不碰 DB 与网络。

ActressWork _work(
  String vodId,
  String title, {
  String pic = '',
  String score = '',
  String pubdate = '',
  List<ActressPerson> actresses = const [],
}) => ActressWork(
  vodId: vodId,
  title: title,
  picUrl: pic,
  score: score,
  pubdate: pubdate,
  actresses: actresses,
);

void main() {
  group('actressSourceMarksOf 标记真值表', () {
    test('只有本地 → 只标本地', () {
      expect(
        actressSourceMarksOf(hasLocal: true, hasOnline: false),
        {ActressSourceMark.local},
      );
    });

    test('只有在线 → 只标在线', () {
      expect(
        actressSourceMarksOf(hasLocal: false, hasOnline: true),
        {ActressSourceMark.online},
      );
    });

    test('双有 → 双标', () {
      expect(
        actressSourceMarksOf(hasLocal: true, hasOnline: true),
        {ActressSourceMark.local, ActressSourceMark.online},
      );
    });

    test('双无 → 空集（不许虚标）', () {
      expect(
        actressSourceMarksOf(hasLocal: false, hasOnline: false),
        isEmpty,
      );
    });
  });

  group('mergeActressWorks 作品合并', () {
    test('带前缀与裸番号同作：一卡、双标、本地位置', () {
      final merged = mergeActressWorks(
        local: [_work('SSIS-123', 'SSIS-123 本地标题')],
        online: [
          (work: _work('x1', 'SSIS-0123 在线标题', score: '8.0'), site: null),
        ],
      );
      expect(merged, hasLength(1));
      expect(merged.single.hasLocal, isTrue);
      expect(merged.single.hasOnline, isTrue);
      expect(merged.single.work.vodId, 'SSIS-123');
    });

    test('双源同作字段补缺：本地缺评分/封面由在线补，好字段不覆盖', () {
      final merged = mergeActressWorks(
        local: [_work('ABC-001', 'ABC-001', pubdate: '2024-01-01')],
        online: [
          (
            work: _work(
              'y1',
              'ABC-001',
              pic: 'https://img.example.com/a.jpg',
              score: '9.1',
              pubdate: '2020-05-05',
            ),
            site: null,
          ),
        ],
      );
      final work = merged.single.work;
      expect(work.picUrl, 'https://img.example.com/a.jpg');
      expect(work.score, '9.1');
      expect(work.pubdate, '2024-01-01');
    });

    test('在线独有作追加在后、只标在线；本地独有只标本地', () {
      final merged = mergeActressWorks(
        local: [_work('AAA-001', 'AAA-001')],
        online: [(work: _work('z9', 'BBB-002'), site: null)],
      );
      expect(merged, hasLength(2));
      expect(merged[0].marks, {ActressSourceMark.local});
      expect(merged[1].marks, {ActressSourceMark.online});
      expect(merged[1].work.vodId, 'z9');
    });

    test('无番号作品按归一标题去重（全角空格差异同作）', () {
      final merged = mergeActressWorks(
        local: [_work('id1', '国产 精选 合集')],
        online: [(work: _work('id2', '国产　精选　合集'), site: null)],
      );
      expect(merged, hasLength(1));
      expect(merged.single.hasOnline, isTrue);
    });
  });

  group('mergeActressPeople 演员合并', () {
    test('同名（含全半角差异）归一：一人一次', () {
      final merged = mergeActressPeople(
        local: const [ActressPerson(name: '波多野結衣', works: 100)],
        online: const [ActressPerson(name: '波多野結衣 ', works: 40)],
      );
      expect(merged, hasLength(1));
      expect(merged.single.marks, {
        ActressSourceMark.local,
        ActressSourceMark.online,
      });
    });

    test('作品数取大不相加', () {
      final merged = mergeActressPeople(
        local: const [ActressPerson(name: '甲', works: 2636)],
        online: const [ActressPerson(name: '甲', works: 12)],
      );
      expect(merged.single.person.works, 2636);
    });

    test('头像本地缺时用在线补，本地有则不覆盖', () {
      final filled = mergeActressPeople(
        local: const [ActressPerson(name: '乙', works: 3)],
        online: const [
          ActressPerson(name: '乙', avatar: 'https://a.example.com/x.jpg'),
        ],
      );
      expect(filled.single.person.avatar, 'https://a.example.com/x.jpg');
      final kept = mergeActressPeople(
        local: const [
          ActressPerson(name: '乙', avatar: 'https://b.example.com/y.jpg'),
        ],
        online: const [
          ActressPerson(name: '乙', avatar: 'https://a.example.com/x.jpg'),
        ],
      );
      expect(kept.single.person.avatar, 'https://b.example.com/y.jpg');
    });

    test('在线独有人只标在线，排序按作品数倒序', () {
      final merged = mergeActressPeople(
        local: const [ActressPerson(name: '丙', works: 5)],
        online: const [ActressPerson(name: '丁', works: 50)],
      );
      expect(merged.first.person.name, '丁');
      expect(merged.first.marks, {ActressSourceMark.online});
    });
  });

  group('mergeActressCategories 分类合并', () {
    test('同名归一：一条、本地计数原样、标双有', () {
      final merged = mergeActressCategories(
        local: [(name: '有码', count: 100), (name: '无码', count: 50)],
        onlineNames: ['有码', '国产'],
      );
      expect(merged, hasLength(3));
      final coded = merged.firstWhere((c) => c.name == '有码');
      expect(coded.localCount, 100);
      expect(coded.hasOnline, isTrue);
      expect(coded.marks, {
        ActressSourceMark.local,
        ActressSourceMark.online,
      });
    });

    test('在线独有分类计数为 0（不编数）、只标在线', () {
      final merged = mergeActressCategories(
        local: const [],
        onlineNames: ['国产'],
      );
      expect(merged.single.localCount, 0);
      expect(merged.single.marks, {ActressSourceMark.online});
    });

    test('分类计数不因合并相加（去重口径）', () {
      final merged = mergeActressCategories(
        local: [(name: '4K', count: 24456)],
        onlineNames: ['4K'],
      );
      expect(merged.single.localCount, 24456);
    });
  });

  group('actressMergedStatsLine 统计行', () {
    test('本地三项分列＋在线只报源数、不冒充作品数', () {
      final line = actressMergedStatsLine(
        local: const ActressCounts(
          videos: 510653,
          actresses: 32276,
          playUrls: 616330,
        ),
        onlineSiteCount: 3,
      );
      expect(line, contains('510653 部作品'));
      expect(line, contains('32276 位演员'));
      expect(line, contains('616330 条播放地址'));
      expect(line, contains('在线：3 个源参与合并'));
    });

    test('在线未参与时不出现在线段', () {
      final line = actressMergedStatsLine(
        local: const ActressCounts(videos: 10, actresses: 2, playUrls: 30),
        onlineSiteCount: 0,
      );
      expect(line, isNot(contains('在线')));
    });
  });

  group('组二 在线开关关＝合并层纯本地（页面传空在线输入）', () {
    test('作品：只有本地行、标记全是本地', () {
      final merged = mergeActressWorks(
        local: [_work('1', 'ABP-123 甲'), _work('2', 'XYZ-009 乙')],
        online: const [],
      );
      expect(merged.length, 2);
      expect(
        merged.every((m) => m.marks.length == 1 && m.hasLocal),
        isTrue,
      );
    });

    test('演员与分类：计数全本地、无在线痕迹', () {
      final people = mergeActressPeople(
        local: const [ActressPerson(name: '甲', works: 3)],
        online: const [],
      );
      expect(people.single.person.works, 3);
      expect(people.single.hasOnline, isFalse);
      final cats = mergeActressCategories(
        local: const [(name: '有码', count: 5)],
        onlineNames: const [],
      );
      expect(cats.single.hasOnline, isFalse);
      expect(cats.single.localCount, 5);
    });
  });

  group('组三 全组合并回归（作品/演员/分类/统计四面一致）', () {
    test('同一样本四面口径互不打架', () {
      final localWorks = [
        _work('1', 'ABP-123 甲作',
            pic: 'lp', actresses: const [ActressPerson(name: '甲')]),
        _work('2', 'SOLO-001 本地独有',
            actresses: const [ActressPerson(name: '乙')]),
      ];
      final onlineWorks = [
        (work: _work('9', 'abp-123 甲作（在线）',
            pic: 'op', actresses: const [ActressPerson(name: '甲')]), site: null),
        (work: _work('10', 'ONL-777 在线独有',
            actresses: const [ActressPerson(name: '丙')]), site: null),
      ];
      final works = mergeActressWorks(
        local: localWorks,
        online: onlineWorks,
      );
      expect(works.length, 3, reason: '同番号合一、独有各留');
      final dual = works.firstWhere((m) => m.hasLocal && m.hasOnline);
      expect(dual.work.picUrl, 'lp', reason: '主行本地优先');

      final people = mergeActressPeople(
        local: actressPeopleFromWorks(localWorks),
        online: actressPeopleFromWorks(
          [for (final e in onlineWorks) e.work],
        ),
      );
      expect(people, isNotEmpty);

      final cats = mergeActressCategories(
        local: const [(name: '有码', count: 2)],
        onlineNames: const ['有码', '无码'],
      );
      expect(cats.length, 2);
      expect(cats.first.hasOnline, isTrue);

      final line = actressMergedStatsLine(
        local: const ActressCounts(videos: 2, actresses: 1, playUrls: 4),
        onlineSiteCount: 3,
      );
      expect(line, contains('本地'));
      expect(line, contains('3'));
    });
  });

  group('组四 收藏账纯函数（切换/身份键/快照往返）', () {
    ActressFavoriteEntry entry({
      required String id,
      bool isLocal = true,
      String siteKey = '',
      String title = '片名',
    }) =>
        ActressFavoriteEntry(
          id: id,
          isLocal: isLocal,
          siteKey: siteKey,
          title: title,
        );

    test('新收藏插表头、再切同键移除、异键互不影响', () {
      var list = toggleActressFavorite(const [], entry(id: 'A'));
      expect(list.map((e) => e.id), ['A']);
      list = toggleActressFavorite(list, entry(id: 'B'));
      expect(list.map((e) => e.id), ['B', 'A'], reason: '新收藏在前');
      list = toggleActressFavorite(list, entry(id: 'A'));
      expect(list.map((e) => e.id), ['B'], reason: '再切移除');
    });

    test('本地与在线同 id 不撞账（身份键分开）', () {
      final local = entry(id: '100');
      final online = entry(id: '100', isLocal: false, siteKey: 's1');
      expect(local.key, isNot(online.key));
      var list = toggleActressFavorite(const [], local);
      list = toggleActressFavorite(list, online);
      expect(list.length, 2);
      list = toggleActressFavorite(list, local);
      expect(list.single.key, online.key, reason: '只移本地那条');
    });

    test('合并作品转条目：本地记本地账、在线带站 key、番号真提取', () {
      final localMerged = ActressMergedWork(
        work: _work('9', 'ABP-123 某片'),
        marks: const {ActressSourceMark.local},
      );
      final localEntry = actressFavoriteEntryOf(localMerged);
      expect(localEntry.isLocal, isTrue);
      expect(localEntry.code, 'ABP-123');
      final onlineMerged = ActressMergedWork(
        work: _work('77', '无番号的片'),
        marks: const {ActressSourceMark.online},
      );
      final onlineEntry = actressFavoriteEntryOf(onlineMerged);
      expect(onlineEntry.isLocal, isFalse);
      expect(onlineEntry.code, '', reason: '提不出番号留空不编');
    });

    test('条目 JSON 往返不丢字段', () {
      final src = ActressFavoriteEntry(
        id: '5',
        isLocal: false,
        siteKey: 'siteX',
        title: '标题',
        pic: 'http://p',
        code: 'XYZ-001',
        marks: const ['local', 'online'],
        time: 42,
      );
      final back = ActressFavoriteEntry.fromJson(src.toJson());
      expect(back.key, src.key);
      expect(back.title, '标题');
      expect(back.marks, ['local', 'online']);
      expect(back.time, 42);
    });
  });
}
