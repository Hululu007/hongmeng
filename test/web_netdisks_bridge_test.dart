import 'dart:convert' show jsonEncode;

import 'package:ds_player/services/netdisk/netdisk_account.dart';
import 'package:ds_player/services/netdisk/netdisk_station_sync.dart';
import 'package:ds_player/services/netdisk/netdisk_store.dart';
import 'package:ds_player/services/netdisk/netdisk_tester.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/web/web_bridge.dart';
import 'package:ds_player/services/web/web_ds_js.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/test_env.dart';

class _FakeHook implements DsWindowHook {
  @override
  void winGoBack() {}
  @override
  void winToast(String msg) {}
  @override
  void winReload() {}
  @override
  String registerEp(Map<dynamic, dynamic> ep) => 'webresolve://fake';
}

/// 假连通性测试器：不触网，恒回成功（count/ms 固定值供断言）。
class _FakeTester extends NetdiskTester {
  @override
  Future<NetdiskTestResult> test(
    NetdiskAccount a, {
    required String pass,
    required String token,
  }) async =>
      const NetdiskTestResult(ok: true, message: '连接成功', count: 7, ms: 12);
}

/// ds.netdisks 桥契约（配置助手页消费，官方 1.2.7 协议双证）：
/// JS 面五方法齐、list 只出 passMasked、add ok 与 test 子对象分工、
/// toggle 位置参数、成站对账纯函数与实同步。全程离线。
void main() {
  late NetdiskStore store;

  setUpAll(() async {
    await initTestEnv();
    SharedPreferences.setMockInitialValues({});
    Get.put(SiteController());
    store = Get.put(NetdiskStore());
    store.tester = _FakeTester();
  });

  DsBridge bridge() => DsBridge.forWindow(
        siteKey: 'siteA',
        scope: 'test',
        hook: _FakeHook(),
      );

  Future<Map<String, dynamic>> call(
    DsBridge b,
    String method, [
    Map<String, dynamic> args = const {},
  ]) =>
      b.handleEnvelope(
        {'seq': '7', 'ns': 'netdisks', 'method': method, 'args': args},
        null,
      );

  NetdiskAccount emby() => NetdiskAccount(
        id: 'nd_emby',
        name: '家里 Emby',
        type: 'emby',
        url: 'http://192.168.1.10:8096',
        user: 'admin',
      );

  NetdiskAccount webdavOff() => NetdiskAccount(
        id: 'nd_dav',
        name: '公司 WebDAV',
        type: 'webdav',
        url: 'https://dav.example.com',
        enabled: false,
      );

  void seed() =>
      store.seedForTest([emby(), webdavOff()], passIds: {'nd_emby'});

  group('JS 面（dsJsSource）', () {
    final js = dsJsSource(const {'version': '9.9.9', 'gwPort': 9978});
    test('ds.netdisks 五方法齐且走 netdisks 命名空间', () {
      for (final m in ['list', 'add', 'test', 'toggle', 'remove']) {
        expect(js, contains("call('netdisks', '$m'"), reason: m);
      }
      expect(js, contains('netdisks: {'));
      // toggle 位置参数经 args 打包（call 信封只收单 args）
      expect(js, contains("{ args: [id, want] }"));
    });
  });

  group('纯函数字段映射', () {
    test('netdiskEntryOf 字段齐、passMasked 按有无密码出掩码', () {
      final withPass = netdiskEntryOf(emby(), hasPass: true);
      expect(withPass, {
        'id': 'nd_emby',
        'name': '家里 Emby',
        'url': 'http://192.168.1.10:8096',
        'enabled': true,
        'type': 'emby',
        'user': 'admin',
        'passMasked': '******',
      });
      final noPass = netdiskEntryOf(webdavOff(), hasPass: false);
      expect(noPass['passMasked'], '');
      expect(noPass['enabled'], false);
    });

    test('netdisksPayload 顶层只有 list', () {
      final p = netdisksPayload([emby()], {'nd_emby'});
      expect(p.keys, ['list']);
      expect((p['list'] as List).single['id'], 'nd_emby');
    });

    test('netdiskCfgOf 成站 ext 字段与官方蜘蛛 cfg 键一致', () {
      final cfg = netdiskCfgOf(emby(), pass: 'pw', token: 'tk');
      expect(cfg, {
        'ndType': 'emby',
        'url': 'http://192.168.1.10:8096',
        'user': 'admin',
        'pass': 'pw',
        'token': 'tk',
        'root': '/',
        'insecure': true,
        'timeout': 30,
        'showAll': false,
      });
    });
  });

  group('信封分发', () {
    setUp(seed);

    test('list 返回种子账号、密码只有掩码、明文不出现在回包', () async {
      final r = await call(bridge(), 'list');
      expect(r['ok'], true);
      final data = r['data'] as Map<String, dynamic>;
      final list = data['list'] as List;
      expect(list.length, 2);
      expect(list.first['passMasked'], '******');
      expect(list.last['passMasked'], '');
      expect(list.last['enabled'], false);
      // 回包整串不得含 pass 字段（passMasked 除外）
      final raw = jsonEncode(r);
      expect(raw.contains('"pass":'), false);
    });

    test('add 建号即测：ok=true、test 子对象带实测 count/ms、名称回落主机名',
        () async {
      final r = await call(bridge(), 'add', {
        'ndType': 'alist',
        'url': 'http://127.0.0.1:5244',
        'user': 'admin',
        'pass': 'secretpw',
        'name': '',
      });
      expect(r['ok'], true);
      final data = r['data'] as Map<String, dynamic>;
      expect(data['ok'], true);
      final t = data['test'] as Map<String, dynamic>;
      expect(t['ok'], true);
      expect(t['count'], 7);
      expect(t['ms'], 12);
      final added =
          store.accounts.firstWhere((a) => a.type == 'alist');
      expect(added.name, '127.0.0.1');
      expect(store.hasPass(added.id), true);
      // 密码明文不得出现在回包里
      expect(jsonEncode(r).contains('secretpw'), false);
    });

    test('add 空 url → ok=false 明错', () async {
      final r = await call(bridge(), 'add', {'ndType': 'emby', 'url': ''});
      expect(r['ok'], false);
      expect(r['error'].toString(), contains('网盘地址不能为空'));
    });

    test('add 不支持的类型 → ok=false 明错', () async {
      final r = await call(bridge(), 'add', {
        'ndType': 'smb',
        'url': 'http://127.0.0.1:445',
      });
      expect(r['ok'], false);
      expect(r['error'].toString(), contains('不支持的网盘类型'));
    });

    test('test 已有账号 → 回测试器结果；不存在 → 明错', () async {
      final r = await call(bridge(), 'test', {'id': 'nd_emby'});
      expect(r['ok'], true);
      final data = r['data'] as Map<String, dynamic>;
      expect(data['ok'], true);
      expect(data['count'], 7);
      final bad = await call(bridge(), 'test', {'id': 'nope'});
      expect(bad['ok'], false);
      expect(bad['error'].toString(), contains('网盘账号不存在'));
    });

    test('toggle 位置参数关/开账号', () async {
      final off = await call(bridge(), 'toggle', {
        'args': ['nd_emby', false],
      });
      expect(off['ok'], true);
      expect((off['data'] as Map)['enabled'], false);
      expect(store.byId('nd_emby')!.enabled, false);
      final on = await call(bridge(), 'toggle', {
        'args': ['nd_emby', true],
      });
      expect((on['data'] as Map)['enabled'], true);
      expect(store.byId('nd_emby')!.enabled, true);
    });

    test('remove 删账号后 list 计数回落', () async {
      final r = await call(bridge(), 'remove', {'id': 'nd_dav'});
      expect(r['ok'], true);
      expect((r['data'] as Map)['ok'], true);
      expect(store.byId('nd_dav'), isNull);
      final after = await call(bridge(), 'list');
      expect(((after['data'] as Map)['list'] as List).length, 1);
    });

    test('未知方法 → ok=false', () async {
      final r = await call(bridge(), 'bogus');
      expect(r['ok'], false);
      expect(r['error'].toString(), contains('unknown netdisks method'));
    });
  });

  group('成站对账', () {
    setUp(seed);

    test('desiredAccountIds = 启用 ∩ 总开关', () {
      expect(
        NetdiskStationSync.desiredAccountIds(store.accounts, gateOpen: true),
        {'nd_emby'},
      );
      expect(
        NetdiskStationSync.desiredAccountIds(store.accounts, gateOpen: false),
        isEmpty,
      );
      expect(NetdiskStationSync.siteKeyOf('nd_emby'), 'py-netdisk-nd_emby');
      expect(NetdiskStationSync.isNetdiskSiteKey('py-netdisk-x'), true);
      expect(NetdiskStationSync.isNetdiskSiteKey('py-other'), false);
    });

    test('sync 实同步：启用账号成站、停用后连带下线', () async {
      final sites = SiteController.to;
      sites.sites.removeWhere(
          (s) => NetdiskStationSync.isNetdiskSiteKey(s.key));
      await NetdiskStationSync.sync(store);
      final key = NetdiskStationSync.siteKeyOf('nd_emby');
      final site = sites.sites.firstWhere((s) => s.key == key);
      expect(site.sourceType, 'py-local');
      expect(site.name, '家里 Emby');
      final ext = JsonUtils.parse(site.ext) as Map<String, dynamic>;
      expect(ext['ndType'], 'emby');
      expect(ext['url'], 'http://192.168.1.10:8096');
      // 停用账号不在期望集（webdavOff 本就停用、不应成站）
      expect(
        sites.sites.any(
            (s) => s.key == NetdiskStationSync.siteKeyOf('nd_dav')),
        false,
      );
      // 停用 emby 后再对账 → 站点下线
      store.byId('nd_emby')!.enabled = false;
      await NetdiskStationSync.sync(store);
      expect(sites.sites.any((s) => s.key == key), false);
    });
  });
}
