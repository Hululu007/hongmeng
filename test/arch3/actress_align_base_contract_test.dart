/// 演员库对齐鸿蒙番茄契约（用户 2026-12-04 令）：
/// ①排行榜合成口径——本地段整段在前不重排、在线独有按池序
/// 接后、同名只留本地、本地比较器＝作品数降序＋同数名字升序；
/// ②自动挂载候选口径——只收非空 .db、标准名优先、索引内部
/// 库排除、文件戳格式；
/// ③接线锚点——首页五件（本地数据库入口/同页切面开关）、
/// 解析口径进 ActressLibraryDb、排行榜页口径行与无角标、
/// 本地库面文件在位。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/actress/actress_auto_mount.dart';
import 'package:ds_player/services/actress/actress_library_db.dart';
import 'package:ds_player/services/actress/actress_merge_service.dart';
import 'package:ds_player/services/actress/actress_models.dart';

ActressPerson _p(String name, int works) =>
    ActressPerson(name: name, works: works);

void main() {
  group('排行榜合成', () {
    test('本地段整段在前、顺序原样不重排', () {
      final rows = composeActressRanking(
        local: [_p('乙', 5), _p('甲', 900)],
        online: [_p('丙', 9999)],
      );
      expect(rows.map((r) => r.person.name), ['乙', '甲', '丙']);
    });

    test('同名只留本地行（归一键：空白与全角归一）', () {
      final rows = composeActressRanking(
        local: [_p('演员 甲', 3)],
        online: [_p('演员甲', 50), _p('演员甲', 80), _p('演员乙', 1)],
      );
      expect(rows.map((r) => r.person.name), ['演员 甲', '演员乙']);
      expect(rows.first.person.works, 3);
      expect(rows.first.marks, {ActressSourceMark.local});
    });

    test('在线内部同名取作品数大者、保首次出现位', () {
      final rows = composeActressRanking(
        local: const [],
        online: [_p('甲', 1), _p('乙', 2), _p('甲', 9)],
      );
      expect(rows.map((r) => r.person.name), ['甲', '乙']);
      expect(rows.first.person.works, 9);
    });

    test('本地比较器：作品数降序、同数名字升序', () {
      final rows = [_p('b', 10), _p('a', 10), _p('c', 20)]
        ..sort(compareActressRankLocal);
      expect(rows.map((r) => r.name), ['c', 'a', 'b']);
    });
  });

  group('自动挂载候选', () {
    test('只收非空 .db：标准名优先、其余名字升序、排除内部索引库', () {
      final ordered = orderActressAutoMountCandidates([
        (path: '/MYTV/db/zeta.db', size: 10),
        (path: '/MYTV/db/女优库索引.db', size: 10),
        (path: '/MYTV/db/actress_library_slim.db', size: 10),
        (path: '/MYTV/db/empty.db', size: 0),
        (path: '/MYTV/db/note.txt', size: 10),
        (path: '/MYTV/db/.hidden.db', size: 10),
        (path: '/MYTV/db/Alpha.DB', size: 10),
      ]);
      expect(ordered, [
        '/MYTV/db/actress_library_slim.db',
        '/MYTV/db/Alpha.DB',
        '/MYTV/db/zeta.db',
      ]);
    });

    test('女优库.db 排在 slim 名之前', () {
      final ordered = orderActressAutoMountCandidates([
        (path: '/d/actress_library_slim.db', size: 1),
        (path: '/d/女优库.db', size: 1),
      ]);
      expect(ordered.first, '/d/女优库.db');
    });

    test('文件戳＝大小:修改毫秒', () {
      expect(actressDbFileStamp(123, 456), '123:456');
    });

    test('标准位置后缀与认库表名口径在位', () {
      expect(actressAutoMountDirSuffix, 'MYTV/db');
      final dbSrc = File(
        'lib/services/actress/actress_library_db.dart',
      ).readAsStringSync();
      expect(dbSrc, contains('resolveLibrary'));
      expect(dbSrc, contains('ActressLibrarySource.autoMount'));
      expect(dbSrc, contains('actressAllPersonsForRanking'));
    });
  });

  group('接线锚点', () {
    test('首页五件：本地数据库入口＋同页切面开关', () {
      final home = File(
        'lib/pages/actress/actress_home_page.dart',
      ).readAsStringSync();
      expect(home, contains('本地数据库'));
      expect(home, contains('Icons.storage_rounded'));
      expect(home, contains('ActressLocalDbView'));
      expect(home, contains('_showLocalDb'));
      expect(home, contains('resolveLibrary'));
    });

    test('本地库面：状态行口径＋挂载内嵌＋管理入口', () {
      final view = File(
        'lib/pages/actress/actress_local_db_view.dart',
      ).readAsStringSync();
      expect(view, contains('statusText'));
      expect(view, contains('自动挂载'));
      expect(view, contains('ActressMountedBrowseView'));
      expect(view, contains('ActressDbManagePage'));
      expect(view, contains('ActressPagedGrid'));
    });

    test('挂载浏览组件已从独立页抽出共用', () {
      final mounted = File(
        'lib/pages/actress/actress_mounted_pages.dart',
      ).readAsStringSync();
      expect(mounted, contains('class ActressMountedBrowseView'));
      expect(mounted, contains('ActressMountedBrowseView(entry: entry)'));
    });

    test('排行榜页：口径行在位、无来源角标、金银铜色值照参考', () {
      final rank = File(
        'lib/pages/actress/actress_ranking_page.dart',
      ).readAsStringSync();
      expect(rank, contains('本地在前 · 在线接后'));
      expect(rank, contains('composeActressRanking'));
      expect(rank, isNot(contains('ActressSourceBadges')));
      expect(rank, contains('0xFFD4A017'));
      expect(rank, contains('0xFF9AA0A6'));
      expect(rank, contains('0xFFB07A4F'));
    });
  });
}
