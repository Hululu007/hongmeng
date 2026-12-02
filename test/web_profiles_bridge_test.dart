import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/web/web_bridge.dart';
import 'package:ds_player/services/web/web_ds_js.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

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

/// ds.profiles 桥契约（配置助手页消费）：与 MCP profile 工具同一套实现——
/// JS 面五方法齐、信封分发字段与 profiles_list/profile_add/
/// profile_activate/profile_refresh/profile_remove 逐字对齐。
/// 全程离线：种子档为纯手动档（url 空），只走读/删/错误路径，不触网。
void main() {
  setUpAll(() async {
    await initTestEnv();
    Get.put(SiteController());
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
  ]) => b.handleEnvelope(
    {'seq': '7', 'ns': 'profiles', 'method': method, 'args': args},
    null,
  );

  void seed() {
    final c = SiteController.to;
    c.profiles.assignAll([
      SourceProfile(id: 'manual_1', name: '档一', enabled: true),
      SourceProfile(id: 'manual_2', name: '档二', url: 'https://x/cfg.json'),
    ]);
    c.activeProfileId.value = 'manual_1';
  }

  group('JS 面（dsJsSource）', () {
    final js = dsJsSource(const {'version': '9.9.9', 'gwPort': 9978});
    test('ds.profiles 五方法齐且走 profiles 命名空间', () {
      for (final m in ['list', 'add', 'apply', 'refresh', 'remove']) {
        expect(js, contains("call('profiles', '$m'"), reason: m);
      }
      expect(js, contains('profiles: {'));
    });
  });

  group('纯函数字段映射', () {
    test('profileEntryOf 字段齐（含 catpaw 基线恒 false）', () {
      final e = DsBridge.profileEntryOf(
        SourceProfile(
          id: 'p1',
          name: '名',
          url: 'https://a/b.json',
          enabled: true,
          lastRefresh: 42,
        ),
      );
      expect(e, {
        'id': 'p1',
        'name': '名',
        'url': 'https://a/b.json',
        'enabled': true,
        'lastRefresh': 42,
        'catpaw': false,
      });
    });

    test('profilesPayload 顶层字段与 MCP profiles_list 同名', () {
      final p = DsBridge.profilesPayload(
        profiles: [SourceProfile(id: 'p1', name: '名')],
        activeProfileId: 'p1',
        noProfileMode: false,
      );
      expect(p['activeProfileId'], 'p1');
      expect(p['noProfileMode'], false);
      expect(p['count'], 1);
      expect((p['list'] as List).single['id'], 'p1');
    });
  });

  group('信封分发', () {
    setUp(seed);

    test('list 返回种子档与启用态', () async {
      final r = await call(bridge(), 'list');
      expect(r['ok'], true);
      final data = r['data'] as Map<String, dynamic>;
      expect(data['activeProfileId'], 'manual_1');
      expect(data['count'], 2);
      final list = data['list'] as List;
      expect(list.first['id'], 'manual_1');
      expect(list.first['enabled'], true);
      expect(list.last['url'], 'https://x/cfg.json');
    });

    test('apply 不存在的档 → ok=false 明错', () async {
      final r = await call(bridge(), 'apply', {'id': 'nope'});
      expect(r['ok'], false);
      expect(r['error'].toString(), contains('配置档不存在'));
    });

    test('apply 纯手动档 → 切换成功、data.ok=true（不触网）', () async {
      final r = await call(bridge(), 'apply', {'id': 'manual_1'});
      expect(r['ok'], true);
      final data = r['data'] as Map<String, dynamic>;
      expect(data['ok'], true);
      expect(data['activeProfileId'], 'manual_1');
      expect(data['siteCount'], isA<int>());
    });

    test('apply 拉取必失败档 → 不抛错、data.ok=false（官方页契约）', () async {
      // 127.0.0.1:9 拒连：离线必失败且立即返回，refreshProfile 失败
      // 不覆盖源集，桥面回 ok:false 而非抛错（页面据此提示保留原源集）。
      final c = SiteController.to;
      c.profiles.assignAll([
        SourceProfile(id: 'manual_1', name: '档一', enabled: true),
        SourceProfile(
          id: 'dead_1',
          name: '死档',
          url: 'http://127.0.0.1:9/cfg.json',
        ),
      ]);
      c.activeProfileId.value = 'manual_1';
      final r = await call(bridge(), 'apply', {'id': 'dead_1'});
      expect(r['ok'], true);
      final data = r['data'] as Map<String, dynamic>;
      expect(data['ok'], false);
      expect(data['activeProfileId'], 'dead_1');
      expect(data['siteCount'], isA<int>());
    });

    test('remove 非启用档 → 计数回落', () async {
      final r = await call(bridge(), 'remove', {'id': 'manual_2'});
      expect(r['ok'], true);
      final data = r['data'] as Map<String, dynamic>;
      expect(data['removed'], 'manual_2');
      expect(data['profileCount'], 1);
      expect(SiteController.to.profiles.length, 1);
    });

    test('add 空 url → ok=false 明错（不触网）', () async {
      final r = await call(bridge(), 'add', {'url': ''});
      expect(r['ok'], false);
      expect(r['error'].toString(), contains('url 不能为空'));
    });

    test('未知方法 → ok=false', () async {
      final r = await call(bridge(), 'bogus');
      expect(r['ok'], false);
      expect(r['error'].toString(), contains('unknown profiles method'));
    });
  });
}
