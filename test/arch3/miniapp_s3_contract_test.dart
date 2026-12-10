// 多源合映小程序宿主 S3 契约测试（J8）：
// 清单在线站型口径 → manifest-only 安装/升级门/拉取 → zip
// 在线站型跳 entry 门 → 启停开关＋运行时执法 → 升级保数据
// 全量对账（文件/存储/停用态） → 导航纯函数矩阵 → 桥导航组
// （接通形态＋未接如实拒＋权限门先行） → 权限审计全表
// （含 getLaunchOptions 免权限修正） → 接线源码契约
// （容器页生命周期发射/导航判定共用/在线直开、列表页启停
// 与在线导入）。
// 本机 Flutter 版本与仓库钉版不合且离线拉不到依赖，analyze/
// test 未在本机真跑——按全线纪律写契约待 CI；其中纯逻辑已
// 由工地 sim 以本机 Dart 真跑同题断言 95/95（见
// REPORT_MINIAPP_S3）。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:ds_player/services/miniapp/mini_app_bridge.dart';
import 'package:ds_player/services/miniapp/mini_app_manifest.dart';
import 'package:ds_player/services/miniapp/mini_app_navigation.dart';
import 'package:ds_player/services/miniapp/mini_app_runtime.dart';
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

MiniAppBridge makeBridge(
  MiniAppManifest manifest,
  MiniAppStoragePartition storage, {
  bool navCallbacks = false,
  List<String>? navLog,
  bool Function()? backResult,
  void Function()? onExit,
}) {
  return MiniAppBridge(
    manifest: manifest,
    storage: storage,
    launchOptions: const {'from': 'contract'},
    callbacks: MiniAppBridgeCallbacks(
      evaluateJavascript: (_) async {},
      showToast: (_) {},
      showLoading: (_) {},
      hideLoading: () {},
      confirm: ({required title, required content}) async => true,
      actionSheet: (_) async => -1,
      log: (_) {},
      navigateTo: navCallbacks
          ? (path, {bool replace = false}) async {
              navLog?.add('${replace ? 'redirect' : 'navigate'}:$path');
            }
          : null,
      navigateBack: navCallbacks
          ? () async => backResult?.call() ?? true
          : null,
      exitApp: navCallbacks ? () => onExit?.call() : null,
    ),
  );
}

void main() {
  late Directory tmp;
  late MiniAppStore store;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('miniapp_s3_contract_');
    store = MiniAppStore(rootOverride: Directory(p.join(tmp.path, 'apps')));
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  group('清单在线站型口径', () {
    test('http(s) entry 放行且带 host 校验', () {
      final ok = MiniAppManifest.fromJson({
        'appId': 'com.example.online',
        'name': 'Online',
        'entry': 'https://apps.example.com/mini/index.html',
      });
      expect(ok.validate(), isEmpty);
      expect(ok.entryIsRemote, isTrue);
      for (final bad in [
        'file:///etc/passwd',
        'data:text/html,x',
        'javascript:alert(1)',
        '//evil.example.com/x.html',
        'http://',
      ]) {
        final m = MiniAppManifest.fromJson({
          'appId': 'com.example.bad',
          'name': 'Bad',
          'entry': bad,
        });
        expect(m.validate(), isNotEmpty, reason: bad);
      }
    });
  });

  group('manifest-only 安装（在线站型）', () {
    test('落账只写 manifest、升级门同口径、storage 跨升级保留', () async {
      final v1 = manifestJson(
        appId: 'com.example.online',
        versionCode: 1,
        entry: 'https://apps.example.com/mini/',
        permissions: ['navigation'],
      );
      final installed = await store.installFromManifestJson(v1);
      expect(installed.appId, 'com.example.online');
      final dir = await store.installedDir('com.example.online');
      expect(await File(p.join(dir!.path, 'manifest.json')).exists(), isTrue);
      expect(await File(p.join(dir.path, 'index.html')).exists(), isFalse);
      expect(
        (await store.listInstalled()).map((m) => m.appId),
        contains('com.example.online'),
      );
      await expectLater(
        store.installFromManifestJson(v1),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('版本号没有变大'),
          ),
        ),
      );
      final storage = await store.storageOf('com.example.online');
      await storage.set('k1', 'v1');
      await store.installFromManifestJson(
        manifestJson(
          appId: 'com.example.online',
          versionCode: 2,
          entry: 'https://apps.example.com/mini/',
          permissions: ['navigation'],
        ),
      );
      expect(await storage.get('k1'), 'v1');
    });

    test('manifest-only 拒本地 entry；按网址拉取走同一路', () async {
      await expectLater(
        store.installFromManifestJson(manifestJson(appId: 'com.example.x')),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('只收在线站型'),
          ),
        ),
      );
      final fetched = await store.installFromManifestUrl(
        'https://apps.example.com/m/manifest.json',
        fetch: (_) async => manifestJson(
          appId: 'com.example.fetched',
          versionCode: 1,
          entry: 'https://apps.example.com/f/',
        ),
      );
      expect(fetched.appId, 'com.example.fetched');
    });

    test('zip 装在线站型跳 entry 文件门、本地型缺 entry 仍拒', () async {
      final remoteZip = buildZip({
        'manifest.json': manifestJson(
          appId: 'com.example.ziponline',
          entry: 'https://apps.example.com/zip/',
        ),
      });
      final m = await store.installFromZipBytes(remoteZip);
      expect(m.appId, 'com.example.ziponline');
      final localZip = buildZip({
        'manifest.json': manifestJson(appId: 'com.example.missing'),
      });
      await expectLater(
        store.installFromZipBytes(localZip),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('缺少入口文件'),
          ),
        ),
      );
    });
  });

  group('启停开关', () {
    test('停用集落盘跨实例可读、运行时拒启、卸载摘除', () async {
      await store.installFromManifestJson(
        manifestJson(
          appId: 'com.example.online',
          versionCode: 1,
          entry: 'https://apps.example.com/mini/',
        ),
      );
      expect(await store.isDisabled('com.example.online'), isFalse);
      await store.setDisabled('com.example.online', true);
      final store2 = MiniAppStore(
        rootOverride: Directory(p.join(tmp.path, 'apps')),
      );
      expect(await store2.isDisabled('com.example.online'), isTrue);
      final runtime = MiniAppRuntime(store: store);
      final manifest = await store.installedManifest('com.example.online');
      await expectLater(
        runtime.ensureRunning(manifest!),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('已停用'),
          ),
        ),
      );
      await store.setDisabled('com.example.online', false);
      final instance = await runtime.ensureRunning(manifest);
      expect(instance.baseUrl, startsWith('http://127.0.0.1:'));
      await runtime.stop('com.example.online');
      await store.setDisabled('com.example.online', true);
      await store.deleteApp('com.example.online');
      expect(await store.isDisabled('com.example.online'), isFalse);
    });
  });

  group('升级保数据全量对账', () {
    test('文件换新、storage 与停用态保留、卸载全清', () async {
      await store.installFromZipBytes(
        buildZip({
          'manifest.json': manifestJson(appId: 'com.example.audit'),
          'index.html': '<html><head></head><body>v1</body></html>',
          'data.txt': 'one',
        }),
      );
      final storage = await store.storageOf('com.example.audit');
      await storage.set('token', 'abc');
      await storage.set('level', '3');
      await store.setDisabled('com.example.audit', true);
      await store.installFromZipBytes(
        buildZip({
          'manifest.json': manifestJson(
            appId: 'com.example.audit',
            versionCode: 2,
          ),
          'index.html': '<html><head></head><body>v2</body></html>',
          'data.txt': 'two',
        }),
      );
      final dir = await store.installedDir('com.example.audit');
      expect(await File(p.join(dir!.path, 'data.txt')).readAsString(), 'two');
      expect(await storage.get('token'), 'abc');
      expect(await storage.get('level'), '3');
      expect(await store.isDisabled('com.example.audit'), isTrue);
      expect(
        (await store.installedManifest('com.example.audit'))?.versionCode,
        2,
      );
      await store.deleteApp('com.example.audit');
      expect(await store.installedDir('com.example.audit'), isNull);
      // 卸载后旧分区实例不许再报缓存里的旧值（S3 对账抓修）。
      expect(await storage.get('token'), isNull);
      expect(await store.isDisabled('com.example.audit'), isFalse);
    });
  });

  group('导航纯函数', () {
    const localBase = 'http://127.0.0.1:9000/abcdef0123456789abcdef01';

    test('目标解析：本地根拼接/在线文档相对/非法拒', () {
      expect(
        resolveMiniAppNavTarget(
          base: localBase,
          baseIsRoot: true,
          rawPath: 'page2.html',
        )?.toString(),
        '$localBase/page2.html',
      );
      expect(
        resolveMiniAppNavTarget(
          base: localBase,
          baseIsRoot: true,
          rawPath: '/page2.html?id=1',
        )?.toString(),
        '$localBase/page2.html?id=1',
      );
      expect(
        resolveMiniAppNavTarget(
          base: 'https://a.example.com/app/index.html',
          baseIsRoot: false,
          rawPath: 'page2.html',
        )?.toString(),
        'https://a.example.com/app/page2.html',
      );
      for (final bad in [
        '//evil.example.com/x',
        'javascript:alert(1)',
        'data:text/html,x',
        '',
      ]) {
        expect(
          resolveMiniAppNavTarget(
            base: localBase,
            baseIsRoot: true,
            rawPath: bad,
          ),
          isNull,
          reason: bad,
        );
      }
    });

    test('导航白名单：entry 恒放行、逐域匹配、* 不认', () {
      bool allow(String host, [List<String> list = const []]) =>
          miniAppNavHostAllowed(
            entryHost: 'a.example.com',
            allowlist: list,
            host: host,
          );
      expect(allow('a.example.com'), isTrue);
      expect(allow('cdn.example.com', ['*.cdn.example.com']), isTrue);
      expect(allow('x.cdn.example.com', ['cdn.example.com']), isTrue);
      expect(allow('anything.example.org', ['*']), isFalse);
      expect(allow('evil.example.org', ['cdn.example.com']), isFalse);
    });

    test('处置决策矩阵', () {
      MiniAppNavDecision decide(
        String url, {
        bool remote = false,
        List<String> allow = const [],
      }) => decideMiniAppNavigation(
        url: Uri.parse(url),
        remoteEntry: remote,
        localBase: localBase,
        entryHost: 'a.example.com',
        allowlist: allow,
      );
      expect(decide('$localBase/page2.html'), MiniAppNavDecision.loadInPlace);
      expect(
        decide('https://other.example.com/'),
        MiniAppNavDecision.confirmExternal,
      );
      expect(decide('miniapp://com.example.x/'), MiniAppNavDecision.block);
      expect(decide('tel:12345'), MiniAppNavDecision.block);
      expect(
        decide('https://a.example.com/app/p2', remote: true),
        MiniAppNavDecision.loadInPlace,
      );
      expect(
        decide(
          'https://evil.example.org/',
          remote: true,
          allow: ['cdn.example.com'],
        ),
        MiniAppNavDecision.confirmExternal,
      );
    });
  });

  group('桥导航组', () {
    test('接通形态：四面落回调、navigateBack 回 {moved}', () async {
      final manifest = MiniAppManifest.fromJson({
        'appId': 'com.example.nav',
        'name': 'Nav',
        'permissions': ['navigation'],
      });
      final storage = await store.storageOf('com.example.nav');
      final navLog = <String>[];
      var backMoved = true;
      var exited = false;
      final bridge = makeBridge(
        manifest,
        storage,
        navCallbacks: true,
        navLog: navLog,
        backResult: () => backMoved,
        onExit: () => exited = true,
      );
      await bridge.invoke('navigateTo', {'path': 'page2.html'});
      await bridge.invoke('redirectTo', {'path': 'page3.html'});
      expect(navLog, ['navigate:page2.html', 'redirect:page3.html']);
      expect((await bridge.invoke('navigateBack', {}))['moved'], isTrue);
      backMoved = false;
      expect((await bridge.invoke('navigateBack', {}))['moved'], isFalse);
      expect(await bridge.invoke('exitMiniApp', {}), isTrue);
      expect(exited, isTrue);
      expect(
        MiniAppBridge.kImplementedApis,
        containsAll({
          'navigateTo',
          'redirectTo',
          'navigateBack',
          'exitMiniApp',
        }),
      );
    });

    test('未接导航面如实拒、无声明权限门先行、空 path 拒', () async {
      final manifest = MiniAppManifest.fromJson({
        'appId': 'com.example.nav',
        'name': 'Nav',
        'permissions': ['navigation'],
      });
      final storage = await store.storageOf('com.example.nav');
      final bare = makeBridge(manifest, storage);
      await expectLater(
        bare.invoke('navigateTo', {'path': 'page2.html'}),
        throwsA(
          isA<MiniAppApiException>().having(
            (e) => e.code,
            'code',
            'NOT_IMPLEMENTED',
          ),
        ),
      );
      final noPerm = makeBridge(
        MiniAppManifest.fromJson({
          'appId': 'com.example.noperm',
          'name': 'NoPerm',
          'permissions': ['ui'],
        }),
        await store.storageOf('com.example.noperm'),
        navCallbacks: true,
      );
      await expectLater(
        noPerm.invoke('navigateTo', {'path': 'page2.html'}),
        throwsA(
          isA<MiniAppApiException>().having(
            (e) => e.code,
            'code',
            'PERMISSION_DENIED',
          ),
        ),
      );
      final bridge = makeBridge(
        manifest,
        storage,
        navCallbacks: true,
        navLog: <String>[],
      );
      await expectLater(
        bridge.invoke('navigateTo', {'path': '  '}),
        throwsA(
          isA<MiniAppApiException>().having(
            (e) => e.code,
            'code',
            'INVALID_PARAMS',
          ),
        ),
      );
    });
  });

  group('权限审计全表', () {
    test('逐 api 权限词与免权限面', () {
      final expected = <String, String?>{
        'env.getSystemInfo': null,
        'log': null,
        'miniApp.getLaunchOptions': null,
        'request': 'network',
        'requestStream': 'network',
        'requestBytes': 'network',
        'readLines': 'network',
        'resolveService': 'network',
        'storage.get': 'storage',
        'file.read': 'storage',
        'ui.toast': 'ui',
        'clipboard.get': 'ui',
        'navigateTo': 'navigation',
        'redirectTo': 'navigation',
        'navigateBack': 'navigation',
        'exitMiniApp': 'navigation',
        'miniApp.open': 'miniapp',
        'player.open': 'player',
        'source.list': 'source',
        'serve': 'service',
        'python.call': 'python',
      };
      expected.forEach((api, want) {
        expect(MiniAppBridge.requiredPermission(api), want, reason: api);
      });
    });

    test('getLaunchOptions 无 miniapp 声明可调、miniApp.open 仍先拒', () async {
      final bridge = makeBridge(
        MiniAppManifest.fromJson({
          'appId': 'com.example.noperm',
          'name': 'NoPerm',
          'permissions': ['ui'],
        }),
        await store.storageOf('com.example.noperm'),
      );
      final options = await bridge.invoke('miniApp.getLaunchOptions', {});
      expect(options['from'], 'contract');
      await expectLater(
        bridge.invoke('miniApp.open', {'appId': 'com.example.nav'}),
        throwsA(
          isA<MiniAppApiException>().having(
            (e) => e.code,
            'code',
            'PERMISSION_DENIED',
          ),
        ),
      );
    });
  });

  group('接线源码契约', () {
    String read(String path) => File(path).readAsStringSync();

    test('容器页：生命周期真发＋导航判定共用＋在线直开', () {
      final host = read('lib/pages/miniapp/mini_app_host_page.dart');
      expect(host, contains('WidgetsBindingObserver'));
      expect(host, contains("emit('app.hide')"));
      expect(host, contains('decideMiniAppNavigation'));
      expect(host, contains('navigateTo: _navigateTo'));
      expect(host, contains('navigateBack: _navigateBack'));
      expect(host, contains('exitApp: _exitApp'));
      expect(host, contains('entryIsRemote'));
    });

    test('列表页：启停与在线导入在位', () {
      final list = read('lib/pages/miniapp/mini_app_list_page.dart');
      expect(list, contains('installFromManifestUrl'));
      expect(list, contains('setDisabled'));
      expect(list, contains('miniapp.importOnline'));
    });

    test('格式文档 S3 口径在位', () {
      final doc = read('docs/miniapp/MINIAPP-FORMAT.md');
      expect(doc, contains('在线站型'));
      expect(doc, contains('onHide'));
      expect(doc, contains('{moved: bool}'));
    });
  });
}
