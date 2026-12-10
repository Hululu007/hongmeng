// 多源合映小程序宿主 S1 骨架契约测试（J8）：
// 清单解析/校验（口径定版：id 三名、allowlist 双读、权限归一、
// 限功能标记）→ 安装器（限额/升级门/保数据/卸载清数据）→
// 逐应用本地服务（令牌路径/SDK 服务端注入/pyproxy 未接 404）→
// 桥（权限门先于实现判定、S1 实接面、NOT_IMPLEMENTED/UNKNOWN_API
// 两种失败形态）→ 接线源码契约（实验室卡/路由/文档起始注入）。
// 本机 Flutter 版本与仓库钉版不合且离线拉不到依赖，analyze/test
// 未在本机真跑——按全线纪律写契约待 CI（见报告未验清单）；其中
// 清单/安装/服务/桥的纯逻辑已由工地 sim 以本机 Dart 真跑同题断言。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:ds_player/services/miniapp/mini_app_bridge.dart';
import 'package:ds_player/services/miniapp/mini_app_manifest.dart';
import 'package:ds_player/services/miniapp/mini_app_server.dart';
import 'package:ds_player/services/miniapp/mini_app_store.dart';

Uint8List buildZip(Map<String, String> files) {
  final archive = Archive();
  for (final entry in files.entries) {
    final bytes = utf8.encode(entry.value);
    archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

String manifestJson({
  String appId = 'com.example.hello',
  int versionCode = 1,
  List<String> permissions = const ['ui', 'storage'],
  String entry = 'index.html',
}) {
  return jsonEncode({
    'appId': appId,
    'name': 'Hello',
    'version': '1.0.0',
    'versionCode': versionCode,
    'entry': entry,
    'permissions': permissions,
  });
}

void main() {
  group('清单解析（MiniAppManifest.fromJson）', () {
    test('全字段：别名 id、allowlist 双读合并、权限归一与限功能标记', () {
      final m = MiniAppManifest.fromJson({
        'id': 'com.example.hello',
        'name': 'Hello',
        'versionCode': 3,
        'permissions': ['navigate', 'service', 'ui', 'unknownword'],
        'network': {
          'allowlist': ['a.example.com', 'b.example.com'],
        },
        'networkAllowlist': ['b.example.com', 'c.example.com'],
        'icon': 'pages/icon.png',
      });
      expect(m.appId, 'com.example.hello');
      expect(m.versionCode, 3);
      expect(m.permissions, ['navigation', 'service', 'ui', 'unknownword']);
      expect(m.limitedPermissions, ['service']);
      expect(m.unknownPermissions, ['unknownword']);
      expect(m.networkAllowlist, [
        'a.example.com',
        'b.example.com',
        'c.example.com',
      ]);
      // icon 非 http(s) → 回落首字（iconUrl 为 null）
      expect(m.iconUrl, isNull);
    });

    test('缺省：versionCode 按 1、entry 按 index.html、renderer 按 webview', () {
      final m = MiniAppManifest.fromJson({
        'appId': 'com.example.x',
        'name': 'X',
      });
      expect(m.versionCode, 1);
      expect(m.entry, 'index.html');
      expect(m.renderer, 'webview');
      expect(m.isValid, isTrue);
    });

    test('tryParse：坏 JSON / 非对象回 null 不抛', () {
      expect(MiniAppManifest.tryParse('not json'), isNull);
      expect(MiniAppManifest.tryParse('[1,2]'), isNull);
    });
  });

  group('清单校验（validate 拒因）', () {
    MiniAppManifest parse(Map<String, dynamic> json) =>
        MiniAppManifest.fromJson(json);

    test('坏 appId 形态被拒', () {
      final m = parse({'appId': 'Hello', 'name': 'X'});
      expect(m.isValid, isFalse);
      expect(m.validate().join(), contains('appId'));
    });

    test('renderer 非 webview 被拒', () {
      final m = parse({
        'appId': 'com.example.x',
        'name': 'X',
        'renderer': 'native',
      });
      expect(m.validate().join(), contains('webview'));
    });

    test('minHostVersion 高于宿主被拒', () {
      final m = parse({
        'appId': 'com.example.x',
        'name': 'X',
        'minHostVersion': 99,
      });
      expect(m.validate().join(), contains('宿主版本'));
    });

    test('在线站型 entry（http 地址）S1 被拒并明示', () {
      final m = parse({
        'appId': 'com.example.x',
        'name': 'X',
        'entry': 'https://example.com/app',
      });
      expect(m.validate().join(), contains('S3'));
    });

    test('entry 绝对路径/越级被拒；versionCode 非正被拒', () {
      final a = parse({
        'appId': 'com.example.x',
        'name': 'X',
        'entry': '/abs.html',
      });
      expect(a.isValid, isFalse);
      final b = parse({
        'appId': 'com.example.x',
        'name': 'X',
        'versionCode': 0,
      });
      expect(b.validate().join(), contains('versionCode'));
    });
  });

  group('安装器（MiniAppStore）', () {
    late Directory tempRoot;
    late MiniAppStore store;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('miniapp_store_');
      store = MiniAppStore(rootOverride: tempRoot);
    });

    tearDown(() async {
      if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
    });

    test('zip 装包：清单回读＋入口文件在位＋已装列表有它', () async {
      final zip = buildZip({
        'manifest.json': manifestJson(),
        'index.html': '<html><head></head><body>hi</body></html>',
      });
      final installed = await store.installFromZipBytes(zip);
      expect(installed.appId, 'com.example.hello');
      final list = await store.listInstalled();
      expect(list.map((e) => e.appId), ['com.example.hello']);
      final dir = await store.installedDir('com.example.hello');
      expect(await File(p.join(dir!.path, 'index.html')).exists(), isTrue);
    });

    test('单层包裹目录自动剥离', () async {
      final zip = buildZip({
        'hello/manifest.json': manifestJson(),
        'hello/index.html': '<html></html>',
      });
      final installed = await store.installFromZipBytes(zip);
      expect(installed.appId, 'com.example.hello');
      expect(await store.installedDir('com.example.hello'), isNotNull);
    });

    test('坏包四拒：非 zip / 无清单 / 缺入口 / md5 不符', () async {
      await expectLater(
        store.installFromZipBytes(utf8.encode('not a zip')),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        store.installFromZipBytes(buildZip({'index.html': '<html/>'})),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        store.installFromZipBytes(buildZip({'manifest.json': manifestJson()})),
        throwsA(isA<FormatException>()),
      );
      final zip = buildZip({
        'manifest.json': manifestJson(),
        'index.html': '<html/>',
      });
      await expectLater(
        store.installFromZipBytes(zip, expectedMd5: 'deadbeef'),
        throwsA(isA<FormatException>()),
      );
    });

    test('不安全条目（../ 越级）拒装', () async {
      final zip = buildZip({
        'manifest.json': manifestJson(),
        'index.html': '<html/>',
        '../evil.txt': 'x',
      });
      await expectLater(
        store.installFromZipBytes(zip),
        throwsA(isA<FormatException>()),
      );
    });

    test('升级：versionCode 必须变大；升级保存储数据', () async {
      await store.installFromZipBytes(
        buildZip({
          'manifest.json': manifestJson(versionCode: 1),
          'index.html': '<html>v1</html>',
        }),
      );
      final partition = await store.storageOf('com.example.hello');
      await partition.set('k', 'v1data');
      // 同版再装 → 拒
      await expectLater(
        store.installFromZipBytes(
          buildZip({
            'manifest.json': manifestJson(versionCode: 1),
            'index.html': '<html>v1b</html>',
          }),
        ),
        throwsA(isA<FormatException>()),
      );
      // 升版 → 过，且存储数据还在
      await store.installFromZipBytes(
        buildZip({
          'manifest.json': manifestJson(versionCode: 2),
          'index.html': '<html>v2</html>',
        }),
      );
      final partition2 = await store.storageOf('com.example.hello');
      expect(await partition2.get('k'), 'v1data');
      final dir = await store.installedDir('com.example.hello');
      expect(
        await File(p.join(dir!.path, 'index.html')).readAsString(),
        '<html>v2</html>',
      );
    });

    test('卸载：目录与存储分区一起清', () async {
      await store.installFromZipBytes(
        buildZip({'manifest.json': manifestJson(), 'index.html': '<html/>'}),
      );
      await (await store.storageOf('com.example.hello')).set('k', 'v');
      await store.deleteApp('com.example.hello');
      expect(await store.installedDir('com.example.hello'), isNull);
      expect(
        await (await store.storageOf('com.example.hello')).get('k'),
        isNull,
      );
      expect(await store.listInstalled(), isEmpty);
    });

    test('存储分区：set/get/remove/keys/clear 与跨实例持久', () async {
      final a = await store.storageOf('com.example.hello');
      await a.set('x', '1');
      await a.set('y', '2');
      await a.remove('y');
      final b = await store.storageOf('com.example.hello');
      expect(await b.get('x'), '1');
      expect(await b.keys(), ['x']);
      await b.clear();
      expect(await b.get('x'), isNull);
    });
  });

  group('本地服务（MiniAppServer）', () {
    late Directory appDir;
    late MiniAppServer server;

    setUp(() async {
      appDir = await Directory.systemTemp.createTemp('miniapp_server_');
      await File(p.join(appDir.path, 'index.html')).writeAsString(
        '<html><head><title>t</title></head><body>hello</body></html>',
      );
      await File(p.join(appDir.path, 'note.txt')).writeAsString('plain');
      server = await MiniAppServer.start(
        root: appDir,
        entry: 'index.html',
        sdkScript: 'window.__sdk_marker = 1;',
      );
    });

    tearDown(() async {
      await server.close();
      if (await appDir.exists()) await appDir.delete(recursive: true);
    });

    Future<HttpClientResponse> get(String url) async {
      final client = HttpClient();
      final request = await client.getUrl(Uri.parse(url));
      final response = await request.close();
      client.close();
      return response;
    }

    test('入口页：SDK 在 <head> 后第一位注入', () async {
      final response = await get(server.entryUrl());
      expect(response.statusCode, 200);
      final body = await response.transform(utf8.decoder).join();
      expect(body, contains('window.__sdk_marker = 1;'));
      expect(body.indexOf('__sdk_marker'), lessThan(body.indexOf('<title>')));
    });

    test('无令牌路径 → 404；静态文件带令牌可取且 MIME 对', () async {
      final noToken = await get('http://127.0.0.1:${server.port}/index.html');
      expect(noToken.statusCode, 404);
      final response = await get('${server.baseUrl}/note.txt');
      expect(response.statusCode, 200);
      expect(response.headers.contentType?.mimeType, 'text/plain');
      expect(await response.transform(utf8.decoder).join(), 'plain');
    });

    test('路径越级 → 404；/pyproxy 未接回调 → 404', () async {
      final traversal = await get('${server.baseUrl}/../secret.txt');
      expect(traversal.statusCode, 404);
      final proxy = await get('${server.baseUrl}/pyproxy?d=xyz');
      expect(proxy.statusCode, 404);
    });
  });

  group('桥（MiniAppBridge）', () {
    late Directory tempRoot;
    late MiniAppStore store;
    final toasts = <String>[];
    final logs = <String>[];

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('miniapp_bridge_');
      store = MiniAppStore(rootOverride: tempRoot);
      toasts.clear();
      logs.clear();
    });

    tearDown(() async {
      if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
    });

    Future<MiniAppBridge> bridgeFor(List<String> permissions) async {
      final manifest = MiniAppManifest.fromJson({
        'appId': 'com.example.hello',
        'name': 'Hello',
        'permissions': permissions,
      });
      return MiniAppBridge(
        manifest: manifest,
        storage: await store.storageOf('com.example.hello'),
        callbacks: MiniAppBridgeCallbacks(
          evaluateJavascript: (_) async {},
          showToast: toasts.add,
          showLoading: (_) {},
          hideLoading: () {},
          confirm: ({required title, required content}) async => true,
          actionSheet: (items) async => items.length - 1,
          log: logs.add,
        ),
      );
    }

    test('env.getSystemInfo 免权限：回 appId 与版本 4', () async {
      final bridge = await bridgeFor(const []);
      final info = await bridge.invoke('env.getSystemInfo', {});
      expect(info['appId'], 'com.example.hello');
      expect(info['sdkVersion'], kMiniAppHostSdkVersion);
    });

    test('log 免权限：回调用到带 appId 前缀的文本', () async {
      final bridge = await bridgeFor(const []);
      await bridge.invoke('log', {'message': 'hi'});
      expect(logs.single, contains('hi'));
    });

    test('storage 声明后真存真取；未声明回 PERMISSION_DENIED', () async {
      final bridge = await bridgeFor(['storage']);
      await bridge.invoke('storage.set', {'key': 'a', 'value': '1'});
      expect(await bridge.invoke('storage.get', {'key': 'a'}), '1');
      expect(await bridge.invoke('storage.keys', {}), ['a']);
      final denied = await bridgeFor(const []);
      await expectLater(
        denied.invoke('storage.get', {'key': 'a'}),
        throwsA(
          predicate(
            (e) => e is MiniAppApiException && e.code == 'PERMISSION_DENIED',
          ),
        ),
      );
    });

    test('ui.toast/actionSheet/confirm 实接', () async {
      final bridge = await bridgeFor(['ui']);
      await bridge.invoke('ui.toast', {'message': '你好'});
      expect(toasts, ['你好']);
      expect(
        await bridge.invoke('ui.actionSheet', {
          'items': ['甲', '乙'],
        }),
        1,
      );
      expect(
        await bridge.invoke('ui.confirm', {'title': 't', 'content': 'c'}),
        isTrue,
      );
    });

    test('失败形态二分：未接面 NOT_IMPLEMENTED、未知面 UNKNOWN_API、'
        '权限门先于实现判定', () async {
      final withSource = await bridgeFor(['source']);
      await expectLater(
        withSource.invoke('source.list', {}),
        throwsA(
          predicate(
            (e) => e is MiniAppApiException && e.code == 'NOT_IMPLEMENTED',
          ),
        ),
      );
      final noSource = await bridgeFor(const []);
      await expectLater(
        noSource.invoke('source.list', {}),
        throwsA(
          predicate(
            (e) => e is MiniAppApiException && e.code == 'PERMISSION_DENIED',
          ),
        ),
      );
      await expectLater(
        withSource.invoke('no.such.api', {}),
        throwsA(
          predicate((e) => e is MiniAppApiException && e.code == 'UNKNOWN_API'),
        ),
      );
    });

    test('信封：handleMessage 结算 ok/错误两形态；坏信封 BAD_ENVELOPE', () async {
      final bridge = await bridgeFor(['storage']);
      final ok = await bridge.handleMessage(
        '{"callId":7,"api":"storage.set","params":{"key":"a","value":"1"}}',
      );
      expect(ok['ok'], isTrue);
      expect(ok['callId'], 7);
      final bad = await bridge.handleMessage('not json');
      expect(bad['ok'], isFalse);
      expect(bad['code'], 'BAD_ENVELOPE');
    });

    test('权限映射钉死：request→network、miniApp.open→miniapp、'
        'navigateTo→navigation', () {
      expect(MiniAppBridge.requiredPermission('request'), 'network');
      expect(MiniAppBridge.requiredPermission('miniApp.open'), 'miniapp');
      expect(MiniAppBridge.requiredPermission('navigateTo'), 'navigation');
      expect(MiniAppBridge.requiredPermission('env.getSystemInfo'), isNull);
    });
  });

  group('接线源码契约', () {
    String read(String path) => File(path).readAsStringSync();

    test('实验室卡与路由在位', () {
      final lab = read('lib/pages/lab/lab_page.dart');
      expect(lab, contains("'lab.miniapp'"));
      expect(lab, contains('Routes.miniApps'));
      final routes = read('lib/router/app_pages.dart');
      expect(routes, contains("static const String miniApps = '/miniapp'"));
      expect(routes, contains('MiniAppHostPage'));
      expect(routes, contains('MiniAppListPage'));
    });

    test('容器页：文档起始注入＋handler 注册＋服务端注入三层都在', () {
      final host = read('lib/pages/miniapp/mini_app_host_page.dart');
      expect(host, contains('AT_DOCUMENT_START'));
      expect(host, contains('addJavaScriptHandler'));
      final server = read('lib/services/miniapp/mini_app_server.dart');
      expect(server, contains('_injectSdk'));
    });

    test('格式文档在位且如实登记未接面', () {
      final doc = read('docs/miniapp/MINIAPP-FORMAT.md');
      expect(doc, contains('NOT_IMPLEMENTED'));
      expect(doc, contains('PERMISSION_DENIED'));
    });
  });
}
