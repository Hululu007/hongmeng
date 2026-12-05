/// 挂载库演员库不显修复契约（用户 2026-12-05 10:38 实报
/// 12.7：管理页挂载登记有 2 个、演员库本页「挂载库」却显
///（0））：根子是本地库面一次性快照——_load 只跑 initState
/// 一次、从管理页回来不重读。本批照番茄回面必刷口径钉：
/// ①登记账显式重读 reload()——计数恒＝盘上登记条数、与某库
/// 能不能打开无关（坏条目不连坐）；load/reload 同账对拍；
/// 外部改账后 load 仍是缓存、reload 见新账；首读坏账把空表
/// 缓存下来后 reload 能自愈；
/// ②刷新接线锚点——本地库面管理按钮 await 返回后重载、
/// 每次（重）载走 reload()、refreshToken 代次经
/// didUpdateWidget 触发重载；主页功能行再点递增代次、菜单
/// 进管理页回来停在本地库面时递增代次；
/// ③逐库失败隔离锚点——挂载浏览面把打开失败的中文原因显在
/// 自己区域（ActressEmptyState message: _error），不拖垮
/// 胶囊行与其他库。
/// 读取器真 SQLite 执行不在本机跑（无 sqflite_common_ffi，
/// 与 actress_module_test 同例），其数据面由本批 sim 在真
/// slim 库上另行实证（报告 REPORT_MOUNTED_AUTOSHOW）。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/actress/mounted_library.dart';
import 'package:ds_player/utils/json_utils.dart';

void main() {
  group('登记账重读（存储层真行为）', () {
    late Directory temp;
    late MountedLibraryStore store;

    File ledgerFile() => File('${temp.path}/mounted_libraries.json');

    void writeLedger(List<Map<String, dynamic>> rows) {
      ledgerFile().writeAsStringSync(JsonUtils.encode(rows));
    }

    Map<String, dynamic> row(String path, String name) => {
      'p': path,
      'n': name,
      's': 123,
      'at': 456,
    };

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('mounted_autoshow_');
      store = MountedLibraryStore(
        directoryResolver: () async => temp,
      );
    });

    tearDown(() async {
      try {
        await temp.delete(recursive: true);
      } catch (_) {}
    });

    test('计数恒＝登记条数：指向坏文件/不存在文件的条目照样计数', () async {
      final garbage = File('${temp.path}/桩库.db')
        ..writeAsStringSync('这不是数据库');
      writeLedger([
        row(garbage.path, '桩库.db'),
        row('${temp.path}/不存在.db', '不存在.db'),
      ]);
      final entries = await store.reload();
      expect(entries.length, 2);
      expect(entries.map((e) => e.name), ['桩库.db', '不存在.db']);
    });

    test('load 与 reload 同账对拍：逐条字段相等', () async {
      writeLedger([
        row('/a/甲.db', '甲.db'),
        row('/b/乙.db', '乙.db'),
      ]);
      final viaLoad = await store.load();
      final viaReload = await store.reload();
      expect(viaReload.length, viaLoad.length);
      for (var i = 0; i < viaLoad.length; i++) {
        expect(viaReload[i].path, viaLoad[i].path);
        expect(viaReload[i].name, viaLoad[i].name);
        expect(viaReload[i].sizeBytes, viaLoad[i].sizeBytes);
        expect(viaReload[i].mountedAtMs, viaLoad[i].mountedAtMs);
      }
    });

    test('外部改账后 load 仍是缓存、reload 见新账', () async {
      writeLedger([row('/a/甲.db', '甲.db')]);
      expect((await store.load()).length, 1);
      writeLedger([
        row('/a/甲.db', '甲.db'),
        row('/b/乙.db', '乙.db'),
      ]);
      expect((await store.load()).length, 1);
      expect((await store.reload()).length, 2);
    });

    test('首读坏账把空表缓存整程、reload 自愈', () async {
      ledgerFile().writeAsStringSync('{{{不是 JSON');
      expect(await store.load(), isEmpty);
      writeLedger([row('/a/甲.db', '甲.db')]);
      expect(await store.load(), isEmpty);
      final healed = await store.reload();
      expect(healed.length, 1);
      expect(healed.single.name, '甲.db');
    });

    test('mount/unmount 写账后 reload 与 load 一致', () async {
      final fake = File('${temp.path}/真库.db')
        ..writeAsStringSync('占位');
      final afterMount = await store.mount(fake.path);
      expect(afterMount.length, 1);
      expect((await store.reload()).single.path, fake.path);
      await store.unmount(fake.path);
      expect(await store.reload(), isEmpty);
      expect(await store.load(), isEmpty);
    });
  });

  group('刷新接线锚点', () {
    String read(String path) => File(path).readAsStringSync();

    test('登记账：reload 存在且只此一处清缓存重读', () {
      final src = read('lib/services/actress/mounted_library.dart');
      expect(
        src,
        contains('Future<List<MountedLibraryEntry>> reload()'),
      );
      expect(src, contains('_cache = null;'));
    });

    test('本地库面：重载走 reload、管理按钮 await 返回后重载、代次触发', () {
      final src = read('lib/pages/actress/actress_local_db_view.dart');
      expect(src, contains('MountedLibraryStore.instance.reload()'));
      expect(src, isNot(contains('MountedLibraryStore.instance.load()')));
      expect(src, contains('Future<void> _openManage()'));
      expect(
        src,
        contains('await Get.to(() => const ActressDbManagePage())'),
      );
      expect(src, contains('didUpdateWidget'));
      expect(src, contains('refreshToken'));
      // 浏览面按路径做 key：选中条目不变则不重开、换条才换面。
      expect(src, contains('ValueKey(selected.path)'));
    });

    test('主页：代次持有、再点递增、管理页回来停本地库面时递增', () {
      final src = read('lib/pages/actress/actress_home_page.dart');
      expect(src, contains('var _localDbRefreshToken = 0;'));
      expect(src, contains('refreshToken: _localDbRefreshToken'));
      expect(src, contains('_localDbRefreshToken++;'));
      expect(src, contains('Future<void> _openDbManage()'));
    });

    test('逐库失败隔离：浏览面把中文原因显在自己区域', () {
      final src = read('lib/pages/actress/actress_mounted_pages.dart');
      expect(src, contains('message: _error'));
      expect(src, contains('MountedLibraryReader.open(widget.entry.path)'));
    });
  });
}
