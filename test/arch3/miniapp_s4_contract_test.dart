// 多源合映小程序宿主 S4 契约测试（J8 变身挂接）：
// 归属账（默认内置/盖印/摘账/跨实例读回） → store 钩子接线
// （装盖印、卸摘账、钩子失败不回滚安装） → 运行时分账执法
// （收起拒/归属不符拒/相符真跑） → 子生态网关可用性校验
// （未知 id 中文拒＋零消费） → 编排子生态步（切入对齐/
// 步失败整单回滚/启动恢复重对齐/不传网关旧行为不变） →
// 真消费件（miniapp 分账推进＋幂等、hiker 形态推进＋重
// 同步） → 跨域等值锚与接线源码契约。
// 本机 Flutter 版本与仓库钉版不合且离线拉不到依赖，analyze/
// test 未在本机真跑——按全线纪律写契约待 CI；其中纯逻辑已
// 由工地 sim 以本机 Dart 真跑同题断言 46/46（见
// REPORT_MINIAPP_S4）。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:ds_player/services/hiker_plugin/hiker_consumption.dart';
import 'package:ds_player/services/miniapp/mini_app_manifest.dart';
import 'package:ds_player/services/miniapp/mini_app_pack_account.dart';
import 'package:ds_player/services/miniapp/mini_app_runtime.dart';
import 'package:ds_player/services/miniapp/mini_app_store.dart';
import 'package:ds_player/services/transform/core_gateway.dart';
import 'package:ds_player/services/transform/transform_icon_switcher.dart';
import 'package:ds_player/services/transform/transform_kv.dart';
import 'package:ds_player/services/transform/transform_manager.dart';
import 'package:ds_player/services/transform/transform_market_binding.dart';
import 'package:ds_player/services/transform/transform_pack.dart';
import 'package:ds_player/services/transform/transform_settings_store.dart';
import 'package:ds_player/services/transform/transform_sub_ecosystem.dart';
import 'package:ds_player/services/transform/transform_sub_ecosystem_consumers.dart';

TransformPackManifest samplePack({
  required String id,
  List<String> subEcosystems = const [],
}) {
  return TransformPackManifest(
    id: id,
    name: '样包$id',
    version: '0.1.0',
    kernel: const TransformKernelSpec(
      protocol: TransformKernelProtocol.dsNative,
      bridgeApi: kDsBridgeApiLevel,
    ),
    ui: const TransformUiSpec(homeLayoutKey: 'builtin', themeKey: 'builtin'),
    market: const TransformMarketSpec(
      indexUrl: 'https://example.com/i.json',
      section: 'ds',
    ),
    settings: TransformSettingsSpec(namespace: id),
    icon: const TransformIconSpec(
      aliasSuffix: 'IconPackAlias',
      launcherLabel: '样包',
    ),
    subEcosystems: subEcosystems,
  );
}

class _FakeIconSwitcher implements TransformIconSwitcher {
  String? currentAlias;
  @override
  Future<void> switchTo(TransformPackManifest pack) async {
    currentAlias = pack.icon.aliasSuffix;
  }
}

class _RecordingConsumer implements TransformSubEcosystemConsumer {
  _RecordingConsumer(this.ecosystemId, {this.failOnPackId});

  @override
  final String ecosystemId;
  final String? failOnPackId;
  final List<String> applied = [];

  @override
  Future<void> applyForPack(TransformPackManifest pack) async {
    applied.add(pack.id);
    if (pack.id == failOnPackId) {
      throw TransformSubEcosystemException('消费件失败（注入）');
    }
  }

  @override
  String describeState() => '记录消费件$ecosystemId';
}

Future<Directory> makeAppDir(Directory base, String appId, String name) async {
  final dir = Directory(p.join(base.path, 'src-$appId'));
  await dir.create(recursive: true);
  await File(p.join(dir.path, 'manifest.json')).writeAsString(
    jsonEncode({
      'appId': appId,
      'name': name,
      'version': '1.0.0',
      'versionCode': 1,
      'entry': 'index.html',
    }),
  );
  await File(p.join(dir.path, 'index.html'))
      .writeAsString('<html><body>$name</body></html>');
  return dir;
}

void resetStatics() {
  MiniAppPackAccountRuntime.activePackId.value = kMiniAppBuiltinAccountId;
  MiniAppPackAccountRuntime.ecosystemCarried.value = true;
  HikerConsumption.form.value = HikerConsumption.shellDefault;
}

void main() {
  setUp(resetStatics);
  tearDown(resetStatics);

  group('归属账', () {
    late Directory tmp;
    late MiniAppStore store;
    late MiniAppPackAccounts accounts;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('miniapp_s4_contract_');
      store = MiniAppStore(rootOverride: Directory(p.join(tmp.path, 'apps')));
      accounts = MiniAppPackAccounts(store);
    });

    tearDown(() async {
      await tmp.delete(recursive: true);
    });

    test('没记账的应用归内置账（存量迁移口径）', () async {
      expect(await accounts.ownerOf('com.example.none'), 'builtin');
    });

    test('盖印/摘账/跨实例读回', () async {
      await accounts.stamp('com.example.a', 'minipack');
      expect(await accounts.ownerOf('com.example.a'), 'minipack');
      final other = MiniAppPackAccounts(store);
      expect(await other.ownerOf('com.example.a'), 'minipack');
      await accounts.forget('com.example.a');
      expect(await accounts.ownerOf('com.example.a'), 'builtin');
    });

    test('store 钩子：装按当前包盖印、卸摘账', () async {
      store.onAppInstalled = (appId) =>
          accounts.stamp(appId, MiniAppPackAccountRuntime.activePackId.value);
      store.onAppRemoved = (appId) => accounts.forget(appId);
      MiniAppPackAccountRuntime.activePackId.value = 'minipack';
      final src = await makeAppDir(tmp, 'com.example.hooked', '钩子应用');
      final manifest = await store.installFromDirectory(src);
      expect(await accounts.ownerOf(manifest.appId), 'minipack');
      await store.deleteApp(manifest.appId);
      expect((await accounts.snapshot()).containsKey(manifest.appId), isFalse);
    });

    test('钩子抛错不回滚安装（记账是隔离面非成败面）', () async {
      store.onAppInstalled = (_) async => throw StateError('记账失败（注入）');
      final src = await makeAppDir(tmp, 'com.example.safe', '安全应用');
      final manifest = await store.installFromDirectory(src);
      expect(await store.installedDir(manifest.appId), isNotNull);
      expect(await accounts.ownerOf(manifest.appId), 'builtin');
    });
  });

  group('运行时分账执法', () {
    late Directory tmp;
    late MiniAppStore store;
    late MiniAppRuntime runtime;
    late MiniAppManifest manifest;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('miniapp_s4_runtime_');
      store = MiniAppStore(rootOverride: Directory(p.join(tmp.path, 'apps')));
      runtime = MiniAppRuntime(store: store);
      final src = await makeAppDir(tmp, 'com.example.guard', '执法应用');
      manifest = await store.installFromDirectory(src);
    });

    tearDown(() async {
      await runtime.stopAll();
      await tmp.delete(recursive: true);
    });

    test('归属相符真跑', () async {
      final instance = await runtime.ensureRunning(manifest);
      expect(instance.baseUrl, startsWith('http://127.0.0.1'));
    });

    test('归属不符拒启（中文原因）', () async {
      await MiniAppPackAccounts(store).stamp(manifest.appId, 'minipack');
      await expectLater(
        runtime.ensureRunning(manifest),
        throwsA(
          predicate((e) => e is StateError && e.message.contains('归属变身包')),
        ),
      );
    });

    test('子生态收起一律拒启', () async {
      MiniAppPackAccountRuntime.ecosystemCarried.value = false;
      await expectLater(
        runtime.ensureRunning(manifest),
        throwsA(predicate((e) => e is StateError && e.message.contains('已收起'))),
      );
    });
  });

  group('子生态网关', () {
    test('未知 id 中文拒绝且零消费', () async {
      final consumer = _RecordingConsumer('miniapp');
      final gateway = RegistryTransformSubEcosystemGateway([consumer]);
      await expectLater(
        gateway.applySubEcosystems(
          samplePack(id: 'p1', subEcosystems: ['nope']),
        ),
        throwsA(
          predicate(
            (e) =>
                e is TransformSubEcosystemException &&
                e.message.contains('本壳没有'),
          ),
        ),
      );
      expect(consumer.applied, isEmpty);
    });

    test('已知 id 逐消费件对齐（含未声明的消费件也收到对齐）', () async {
      final mini = _RecordingConsumer('miniapp');
      final hiker = _RecordingConsumer('hiker');
      final gateway = RegistryTransformSubEcosystemGateway([mini, hiker]);
      final pack = samplePack(id: 'p2', subEcosystems: ['miniapp']);
      await gateway.applySubEcosystems(pack);
      expect(mini.applied, ['p2']);
      expect(hiker.applied, ['p2']);
      expect(gateway.knownEcosystemIds, {'miniapp', 'hiker'});
      expect(gateway.describeStates().length, 2);
    });
  });

  group('编排子生态步', () {
    late MemoryTransformKv kv;
    late TransformSettingsStore settings;
    late TransformMarketBinding binding;

    setUp(() async {
      kv = MemoryTransformKv();
      settings = TransformSettingsStore(kv: kv);
      await settings.switchTo(builtinPackManifest.settings);
      binding = TransformMarketBinding();
    });

    TransformManager buildManager(TransformSubEcosystemGateway? gateway) {
      return TransformManager(
        kv: kv,
        settings: settings,
        marketBinding: binding,
        iconSwitcher: _FakeIconSwitcher(),
        gateway: DsCoreGateway(),
        marketSwitcher: (pack) async {},
        knownPacks: [
          builtinPackManifest,
          samplePack(id: 'minipack', subEcosystems: ['miniapp']),
          samplePack(id: 'failpack', subEcosystems: ['miniapp']),
        ],
        subEcosystemGateway: gateway,
      );
    }

    test('切入带声明的包：消费件收到对齐、账本落字', () async {
      final consumer = _RecordingConsumer('miniapp');
      final manager = buildManager(
        RegistryTransformSubEcosystemGateway([consumer]),
      );
      final pack = samplePack(id: 'minipack', subEcosystems: ['miniapp']);
      await manager.applyPack(pack);
      expect(consumer.applied, ['minipack']);
      expect(manager.journal?.activePackId, 'minipack');
    });

    test('子生态步失败：整单回滚、账本不动', () async {
      final consumer = _RecordingConsumer('miniapp', failOnPackId: 'failpack');
      final manager = buildManager(
        RegistryTransformSubEcosystemGateway([consumer]),
      );
      await expectLater(
        manager.applyPack(
          samplePack(id: 'failpack', subEcosystems: ['miniapp']),
        ),
        throwsA(isA<TransformApplyException>()),
      );
      expect(manager.journal, isNull);
      expect(settings.activeNamespace, builtinPackId);
      // 回滚把原包（内置）重新对齐给消费件
      expect(consumer.applied, ['failpack', 'builtin']);
    });

    test('启动恢复按账本重对齐子生态', () async {
      final consumer = _RecordingConsumer('miniapp');
      final gateway = RegistryTransformSubEcosystemGateway([consumer]);
      final manager = buildManager(gateway);
      await manager.applyPack(
        samplePack(id: 'minipack', subEcosystems: ['miniapp']),
      );
      consumer.applied.clear();
      final manager2 = buildManager(gateway);
      await manager2.restoreFromJournal();
      expect(consumer.applied, ['minipack']);
    });

    test('不传网关：子生态步跳过、旧行为不变', () async {
      final manager = buildManager(null);
      await manager.applyPack(
        samplePack(id: 'minipack', subEcosystems: ['miniapp']),
      );
      expect(manager.activePackId, 'minipack');
    });
  });

  group('真消费件', () {
    test('miniapp 消费件：分账推进/收起/幂等/换账停旧实例', () async {
      var stopCalls = 0;
      final consumer = MiniAppSubEcosystemConsumer(
        stopAllOverride: () async => stopCalls++,
      );
      final mini = samplePack(id: 'minipack', subEcosystems: ['miniapp']);
      await consumer.applyForPack(mini);
      expect(MiniAppPackAccountRuntime.activePackId.value, 'minipack');
      expect(MiniAppPackAccountRuntime.ecosystemCarried.value, isTrue);
      expect(stopCalls, 1);
      // 幂等：同包重复对齐不再停实例
      await consumer.applyForPack(mini);
      expect(stopCalls, 1);
      // 无声明的包：收起
      await consumer.applyForPack(samplePack(id: 'plainpack'));
      expect(MiniAppPackAccountRuntime.ecosystemCarried.value, isFalse);
      // 恢复内置：回本家账＋启用
      await consumer.applyForPack(builtinPackManifest);
      expect(MiniAppPackAccountRuntime.activePackId.value, 'builtin');
      expect(MiniAppPackAccountRuntime.ecosystemCarried.value, isTrue);
      expect(consumer.describeState(), contains('分账'));
    });

    test('hiker 消费件：声明转 runner＋重同步、无声明回建站', () async {
      var resyncCalls = 0;
      final consumer = HikerSubEcosystemConsumer(
        resyncSitesOverride: () async => resyncCalls++,
      );
      await consumer.applyForPack(
        samplePack(id: 'hikerpack', subEcosystems: ['hiker']),
      );
      expect(HikerConsumption.form.value, HikerConsumptionForm.runner);
      expect(HikerConsumption.buildSitesEnabled, isFalse);
      expect(resyncCalls, 1);
      // 幂等：同形态不再重同步
      await consumer.applyForPack(
        samplePack(id: 'hikerpack', subEcosystems: ['hiker']),
      );
      expect(resyncCalls, 1);
      await consumer.applyForPack(builtinPackManifest);
      expect(HikerConsumption.form.value, HikerConsumptionForm.siteBuilding);
      expect(resyncCalls, 2);
      expect(consumer.describeState(), contains('建站'));
    });
  });

  group('跨域等值锚与接线源码契约', () {
    test('分账内置 id 与变身域 builtinPackId 同字面', () {
      expect(kMiniAppBuiltinAccountId, builtinPackId);
    });

    test('装配层接线：网关＋两消费件＋编排注入', () {
      final service = File('lib/services/transform/transform_pack_service.dart')
          .readAsStringSync();
      expect(service, contains('RegistryTransformSubEcosystemGateway'));
      expect(service, contains('MiniAppSubEcosystemConsumer()'));
      expect(service, contains('HikerSubEcosystemConsumer()'));
      expect(service, contains('subEcosystemGateway: subEcosystemGateway'));
      expect(service, contains('subEcosystemStatusLines'));
    });

    test('编排三处子生态调用点（切入/恢复/回滚）', () {
      final manager = File('lib/services/transform/transform_manager.dart')
          .readAsStringSync();
      expect('applySubEcosystems('.allMatches(manager).length, 3);
    });

    test('海阔建站门只在唯一收口点', () {
      final store = File('lib/services/hiker_plugin/hiker_store.dart')
          .readAsStringSync();
      expect('HikerConsumption.buildSitesEnabled'.allMatches(store).length, 1);
      expect(store, contains('可摘除'));
    });

    test('宿主门面分账接线与运行时执法锚', () {
      final host = File('lib/services/miniapp/mini_app_host.dart')
          .readAsStringSync();
      expect(host, contains('store.onAppInstalled'));
      expect(host, contains('store.onAppRemoved'));
      expect(host, contains('runtime.packAccounts = accounts'));
      final runtime = File('lib/services/miniapp/mini_app_runtime.dart')
          .readAsStringSync();
      expect(runtime, contains('MiniAppPackAccountRuntime.ecosystemCarried'));
      expect(runtime, contains('ownerOf'));
    });

    test('露出面锚：列表页分账/收起、变身页状态卡', () {
      final list = File('lib/pages/miniapp/mini_app_list_page.dart')
          .readAsStringSync();
      expect(list, contains('_foldedState'));
      expect(list, contains('_visibleApps'));
      expect(list, contains('MiniAppPackAccountRuntime'));
      final page = File('lib/pages/lab/transform_pack_page.dart')
          .readAsStringSync();
      expect(page, contains('subEcosystemStatusLines'));
      expect(page, contains('当前子生态状态'));
      expect(page, isNot(contains('子生态段仍留接口')));
    });
  });
}
