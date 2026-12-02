// 演员库数据库接通批契约测试（2026-12-02）：
// 统一分发判据——纯函数全组合 → 真夹具＋真内容识别＋假探表的
// classify 整链（演员库样本/通用库样本/站点/磁力/坏文件五类）
// → 分发话术逐字钉 → ActressPrefs 双写（Rx＋设置箱）→ 名单
// 排序 SQL 形态（假查询函数捕获 SQL）。
// 本机无 sqflite_common_ffi：二进制探表用注入假实现，不碰真
// SQLite（与 actress_module_test 同纪律，见报告未验清单）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

import 'package:ds_player/services/actress/actress_db_intake.dart';
import 'package:ds_player/services/actress/actress_db_kind.dart';
import 'package:ds_player/services/actress/actress_library_db.dart';
import 'package:ds_player/services/actress/actress_prefs.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_key.dart' show SettingBoxKey;

const _fx = 'test/fixtures/actress';

void main() {
  late Directory temp;

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('dsplayer_intake_test');
    await GStorage.init(dir: temp.path);
  });

  tearDownAll(() async {
    await Hive.close();
    await temp.delete(recursive: true).catchError((_) => temp);
  });

  group('分发判据纯函数', () {
    test('SQL 文本类只看 kind', () {
      expect(
        decideActressDbIntakeRoute(kind: ActressDbFileKind.actress),
        ActressDbIntakeRoute.actressImport,
      );
      expect(
        decideActressDbIntakeRoute(kind: ActressDbFileKind.station),
        ActressDbIntakeRoute.station,
      );
      expect(
        decideActressDbIntakeRoute(kind: ActressDbFileKind.magnet),
        ActressDbIntakeRoute.magnet,
      );
      expect(
        decideActressDbIntakeRoute(kind: ActressDbFileKind.unknown),
        ActressDbIntakeRoute.invalid,
      );
    });

    test('二进制类看演员库形标记：有 videos+actresses 才走导入', () {
      expect(
        decideActressDbIntakeRoute(
          kind: ActressDbFileKind.actressDb,
          binaryActressShaped: true,
        ),
        ActressDbIntakeRoute.actressImport,
      );
      expect(
        decideActressDbIntakeRoute(
          kind: ActressDbFileKind.actressDb,
          binaryActressShaped: false,
        ),
        ActressDbIntakeRoute.genericMount,
      );
      // 缺省（未探表）按通用库，不冒认演员库。
      expect(
        decideActressDbIntakeRoute(kind: ActressDbFileKind.actressDb),
        ActressDbIntakeRoute.genericMount,
      );
    });
  });

  group('classify 整链（真夹具＋真识别＋假探表）', () {
    ActressDbIntakeService svc(Set<String> tables) => ActressDbIntakeService(
      tableLister: (_) async => tables,
    );

    test('演员库样本：slim.sql / merged.sql → 整库导入', () async {
      const service = ActressDbIntakeService();
      expect(
        await service.classify('$_fx/slim.sql'),
        ActressDbIntakeRoute.actressImport,
      );
      expect(
        await service.classify('$_fx/merged.sql'),
        ActressDbIntakeRoute.actressImport,
      );
    });

    test('演员库样本：二进制库探到演员库四表 → 整库导入', () async {
      final service = svc({
        'videos',
        'actresses',
        'video_actress',
        'video_play_urls',
      });
      expect(
        await service.classify('$_fx/library.db'),
        ActressDbIntakeRoute.actressImport,
      );
      expect(
        await service.classify('$_fx/library.db.gz'),
        ActressDbIntakeRoute.actressImport,
      );
    });

    test('通用库样本：二进制库无演员库结构 → 挂载', () async {
      final service = svc({'movies', 'books'});
      expect(
        await service.classify('$_fx/library.db'),
        ActressDbIntakeRoute.genericMount,
      );
    });

    test('通用库样本：只探到 videos 缺 actresses → 挂载（形判据要两张表齐）', () async {
      final service = svc({'videos', 'video_play_urls'});
      expect(
        await service.classify('$_fx/library.db'),
        ActressDbIntakeRoute.genericMount,
      );
    });

    test('站点/磁力/坏文件：各归其位，不许落进任一条账', () async {
      const service = ActressDbIntakeService();
      expect(
        await service.classify('$_fx/station.sql'),
        ActressDbIntakeRoute.station,
      );
      expect(
        await service.classify('$_fx/magnet.sql'),
        ActressDbIntakeRoute.magnet,
      );
      expect(
        await service.classify('$_fx/unknown.txt'),
        ActressDbIntakeRoute.invalid,
      );
    });
  });

  group('分发话术（与导入门面逐字一致，钉住防漂移）', () {
    test('三句原因原文', () {
      expect(
        actressDbStationMessage,
        '这是站点库文件，站点请通过插件包（.exe）安装，不能当演员库导入',
      );
      expect(
        actressDbMagnetMessage,
        '这是磁力库，鸿蒙暂不支持磁力库导入；演员库请导入女优库的 .sql / .db 文件',
      );
      expect(
        actressDbUnknownMessage,
        '认不出这个文件：不是演员库数据库（只认女优库的 .sql / .sql.gz / .db / .db.gz）',
      );
    });
  });

  group('ActressPrefs 双写', () {
    test('在线开关：Rx 即时值＋设置箱落盘同值', () {
      ActressPrefs.setOnlineEnabled(false);
      expect(ActressPrefs.onlineEnabled.value, isFalse);
      expect(
        GStorage.setting.get(SettingBoxKey.actressOnlineEnabled),
        isFalse,
      );
      ActressPrefs.setOnlineEnabled(true);
      expect(ActressPrefs.onlineEnabled.value, isTrue);
      expect(GStorage.setting.get(SettingBoxKey.actressOnlineEnabled), isTrue);
    });

    test('名单排序：Rx 即时值＋设置箱落盘枚举名', () {
      ActressPrefs.setRosterSort(ActressRosterSort.nameAsc);
      expect(ActressPrefs.rosterSort.value, ActressRosterSort.nameAsc);
      expect(
        GStorage.setting.get(SettingBoxKey.actressRosterSort),
        ActressRosterSort.nameAsc.name,
      );
      ActressPrefs.setRosterSort(ActressRosterSort.worksDesc);
      expect(ActressPrefs.rosterSort.value, ActressRosterSort.worksDesc);
    });
  });

  group('名单排序 SQL 形态', () {
    Future<String> captureSql({ActressRosterSort? sort}) async {
      String? sql;
      Future<List<Map<String, Object?>>> q(
        String s, [
        List<Object?>? args,
      ]) async {
        sql = s;
        return const [];
      }

      if (sort == null) {
        await actressRoster(q);
      } else {
        await actressRoster(q, sort: sort);
      }
      return sql!;
    }

    test('默认（不传 sort）与 worksDesc 逐字同序：作品数降序、同数按名', () async {
      final byDefault = await captureSql();
      final byExplicit = await captureSql(sort: ActressRosterSort.worksDesc);
      expect(byDefault, byExplicit);
      expect(byDefault, contains('ORDER BY works DESC, a.name ASC'));
    });

    test('nameAsc：只按姓名序，不带作品数', () async {
      final sql = await captureSql(sort: ActressRosterSort.nameAsc);
      expect(sql, contains('ORDER BY a.name ASC LIMIT'));
      expect(sql, isNot(contains('works DESC')));
    });
  });
}
