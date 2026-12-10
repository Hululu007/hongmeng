// 多源合映海阔模块批契约测试：
// 清单解析（纯函数：骨架/缺 id/rules 非表/规则缺 file）→ 格式层
// 白名单（hiker 放行）→ 模块包整链（一包两规则：装→管理器激活＋
// HikerStore 落账 origin=module＋建站；停用摘规则不卸载；复启回
// 账）→ 两模块并存（海阔与演员库各装各卸互不串账）→ 坏清单/
// 缺规则文件/坏规则整包拒装。
// 本机 Flutter 版本与仓库钉版不合且离线拉不到依赖，analyze/test
// 未在本机真跑——按全线纪律写契约待 CI（见报告未验清单）。
import 'dart:convert' show utf8;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:ds_player/services/actress/actress_module_manager.dart';
import 'package:ds_player/services/fxp_plugin/fxp_loader.dart';
import 'package:ds_player/services/fxp_plugin/fxp_package.dart';
import 'package:ds_player/services/hiker_plugin/hiker_module_manager.dart';
import 'package:ds_player/services/hiker_plugin/hiker_store.dart';
import 'package:ds_player/services/py_plugin/py_source_store.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/path_utils.dart' show appSupportDirPath;
import 'package:ds_player/utils/storage.dart';

/// path_provider 打桩（同 actress_module_test 既有打法）：装载链
/// 有段走 appSupportDirPath/path_provider，测试进程无平台实现，
/// 不打桩整链必挂 MissingPluginException。
class _FakePathProviderPlatform extends PathProviderPlatform {
  _FakePathProviderPlatform(this.root);
  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}

const _ruleA =
    '{"title":"模块规则甲","url":"https://a.example.com/","type":"video",'
    r'"find_rule":"js:$.exports={}"}';
const _ruleB =
    '{"title":"模块规则乙","url":"https://b.example.com/","type":"video",'
    r'"find_rule":"js:$.exports={}"}';

void main() {
  late Directory temp;
  late Directory support;

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('dsplayer_hiker_mod_test');
    support = Directory('${temp.path}/support');
    await GStorage.init(dir: temp.path);
    appSupportDirPath = temp.path;
    PathProviderPlatform.instance = _FakePathProviderPlatform(temp.path);
    FxpLoader.debugSupportDirectoryProvider = () async => support;
    HikerStore.debugSupportDirectoryProvider = () async => support;
  });

  tearDownAll(() async {
    FxpLoader.debugSupportDirectoryProvider = null;
    HikerStore.debugSupportDirectoryProvider = null;
    await Hive.close();
    await temp.delete(recursive: true).catchError((_) => temp);
  });

  group('清单解析（parseHikerModuleDescriptor）', () {
    test('合法清单 → id/name/rules 逐项出', () {
      final d = parseHikerModuleDescriptor(
        '{"id":"hiker","name":"海阔小程序","rules":['
        '{"file":"rules/a.json","title":"甲"},'
        '{"file":"rules/b.json"}]}',
      );
      expect(d, isNotNull);
      expect(d!.id, 'hiker');
      expect(d.name, '海阔小程序');
      expect(d.rules.length, 2);
      expect(d.rules.first.file, 'rules/a.json');
      expect(d.rules.first.title, '甲');
      expect(d.rules.last.title, '');
    });

    test('缺 id / rules 非表 / 规则缺 file / 坏 JSON → null', () {
      expect(parseHikerModuleDescriptor('{"rules":[]}'), isNull);
      expect(
        parseHikerModuleDescriptor('{"id":"hiker","rules":{}}'),
        isNull,
      );
      expect(
        parseHikerModuleDescriptor(
          '{"id":"hiker","rules":[{"title":"无文件"}]}',
        ),
        isNull,
      );
      expect(parseHikerModuleDescriptor('不是 JSON'), isNull);
    });
  });

  group('格式层白名单', () {
    test('hiker 模块包只读头放行（moduleId=hiker）', () {
      final bytes = buildFxpPackageBytes(
        pluginId: 'com.fanren.plugin.module.hiker',
        name: '海阔小程序',
        version: '1.0.0',
        module: {'id': 'hiker'},
        payloads: [
          (
            type: 'module',
            name: 'module.json',
            bytes: utf8.encode('{"id":"hiker","name":"海阔小程序","rules":[]}'),
          ),
        ],
      );
      final m = peekFxpManifest(Uint8List.fromList(bytes));
      expect(m.moduleId, 'hiker');
      expect(fxpKnownModuleIds, containsAll(['actress', 'hiker']));
    });
  });

  group('海阔模块包整链（fxp module 载荷）', () {
    late HikerModuleManager hikerManager;
    late ActressModuleManager actressManager;

    setUp(() {
      Get.put(SiteController());
      actressManager = Get.put(ActressModuleManager());
      hikerManager = Get.put(HikerModuleManager());
    });

    tearDown(() async {
      Get.reset();
      await GStorage.site.clear();
      await GStorage.setting.clear();
      PySourceStore.unregisterExternalLocalPaths(
        PySourceStore.externalLocalPaths.keys.toList(),
      );
      final root = Directory('${support.path}/fxp_plugins');
      if (await root.exists()) await root.delete(recursive: true);
      final rules = Directory('${support.path}/hiker_rules');
      if (await rules.exists()) await rules.delete(recursive: true);
    });

    List<int> hikerModulePackage({String moduleJson = '', bool badRule = false}) {
      final json = moduleJson.isNotEmpty
          ? moduleJson
          : '{"id":"hiker","name":"海阔小程序","rules":['
              '{"file":"rules/a.json","title":"模块规则甲"},'
              '{"file":"rules/b.json","title":"模块规则乙"}]}';
      return buildFxpPackageBytes(
        pluginId: 'com.fanren.plugin.module.hiker',
        name: '海阔小程序模块包',
        version: '1.0.0',
        module: {'id': 'hiker'},
        payloads: [
          (type: 'module', name: 'module.json', bytes: utf8.encode(json)),
          (
            type: 'module',
            name: 'rules/a.json',
            bytes: utf8.encode(badRule ? '{"title":"缺规则段"}' : _ruleA),
          ),
          (type: 'module', name: 'rules/b.json', bytes: utf8.encode(_ruleB)),
        ],
      );
    }

    List<int> actressModulePackage() {
      return buildFxpPackageBytes(
        pluginId: 'actress-module-test',
        name: '演员库模块包',
        version: '1.0.0',
        module: {'id': 'actress'},
        payloads: [
          (
            type: 'module',
            name: 'module.json',
            bytes: utf8.encode(
              '{"id":"actress","name":"演员库","sources":['
              '{"file":"py/a.py","name":"A站","homeUrl":"https://a.example.com"}]}',
            ),
          ),
          (type: 'module', name: 'py/a.py', bytes: utf8.encode('# a spider')),
        ],
      );
    }

    Future<List<HikerImportedRule>> moduleRows() async {
      final rows = await HikerStore.instance.readAccount();
      return rows
          .where((r) => r.origin == HikerModuleManager.originModule)
          .toList();
    }

    test('一包两规则：装 → 管理器激活、两规则落账并建站', () async {
      final result = await FxpLoader.instance.installFromBytes(
        Uint8List.fromList(hikerModulePackage()),
      );
      expect(result.modules.single.moduleId, 'hiker');
      expect(hikerManager.installed.value, isTrue);
      expect(hikerManager.active.value, isTrue);
      expect(hikerManager.descriptor.value?.rules.length, 2);
      final rows = await moduleRows();
      expect(rows.length, 2);
      expect(
        rows.map((r) => r.pluginId),
        everyElement('com.fanren.plugin.module.hiker'),
      );
      // 两条规则各成一站进站点表（isHiker 分发凭据在站行上）。
      final keys = rows.map((r) => r.siteKey).toSet();
      final sites = SiteController.to.sites
          .where((s) => keys.contains(s.key))
          .toList();
      expect(sites.length, 2);
      expect(sites.every((s) => s.isHiker), isTrue);
      // 演员库管理器不受影响。
      expect(actressManager.installed.value, isFalse);
    });

    test('停用摘规则不卸载、复启回账', () async {
      await FxpLoader.instance.installFromBytes(
        Uint8List.fromList(hikerModulePackage()),
      );
      expect((await moduleRows()).length, 2);
      await hikerManager.setEnabledPref(false);
      expect(hikerManager.installed.value, isTrue);
      expect(hikerManager.active.value, isFalse);
      expect(await moduleRows(), isEmpty);
      await hikerManager.setEnabledPref(true);
      expect(hikerManager.active.value, isTrue);
      expect((await moduleRows()).length, 2);
      await FxpLoader.instance.uninstall('com.fanren.plugin.module.hiker');
    });

    test('两模块并存：各装各卸互不串账', () async {
      await FxpLoader.instance.installFromBytes(
        Uint8List.fromList(hikerModulePackage()),
      );
      await FxpLoader.instance.installFromBytes(
        Uint8List.fromList(actressModulePackage()),
      );
      expect(hikerManager.installed.value, isTrue);
      expect(actressManager.installed.value, isTrue);
      expect((await moduleRows()).length, 2);
      expect(
        PySourceStore.externalLocalPaths.keys,
        contains('actressmod_a'),
      );

      // 卸海阔：海阔规则全摘、管理器转未装；演员库原样在装。
      final removed = await FxpLoader.instance.uninstall(
        'com.fanren.plugin.module.hiker',
      );
      expect(removed, isTrue);
      expect(hikerManager.installed.value, isFalse);
      expect(await moduleRows(), isEmpty);
      expect(actressManager.installed.value, isTrue);
      expect(
        PySourceStore.externalLocalPaths.keys,
        contains('actressmod_a'),
      );

      // 卸演员库：两边净空。
      await FxpLoader.instance.uninstall('actress-module-test');
      expect(actressManager.installed.value, isFalse);
      expect(PySourceStore.externalLocalPaths.keys, isEmpty);
    });

    test('规则包路（fxp 载荷）不经模块门禁：模块未装也能装规则', () async {
      final bytes = buildFxpPackageBytes(
        pluginId: 'com.fanren.plugin.hiker.solo',
        name: '单规则包',
        version: '1.0.0',
        payloads: [
          (type: 'hiker', name: 'solo.json', bytes: utf8.encode(_ruleA)),
        ],
      );
      final result = await FxpLoader.instance.installFromBytes(
        Uint8List.fromList(bytes),
      );
      expect(result.modules, isEmpty);
      expect(hikerManager.installed.value, isFalse);
      final rows = await HikerStore.instance.readAccount();
      expect(rows.single.origin, 'fxp');
      // 卸规则包后账净。
      await FxpLoader.instance.uninstall('com.fanren.plugin.hiker.solo');
      expect(await HikerStore.instance.readAccount(), isEmpty);
    });

    test('坏清单 / 缺规则文件 / 坏规则 → 整包拒装不落账', () async {
      // 清单 id 与包头对不上
      await expectLater(
        FxpLoader.instance.installFromBytes(
          Uint8List.fromList(
            hikerModulePackage(
              moduleJson: '{"id":"actress","name":"串账","rules":[]}',
            ),
          ),
        ),
        throwsA(anything),
      );
      // 清单列了包里没有的规则文件
      await expectLater(
        FxpLoader.instance.installFromBytes(
          Uint8List.fromList(
            hikerModulePackage(
              moduleJson:
                  '{"id":"hiker","name":"海阔小程序","rules":['
                  '{"file":"rules/nope.json"}]}',
            ),
          ),
        ),
        throwsA(anything),
      );
      // 规则骨架坏（缺 find_rule 等规则段）
      await expectLater(
        FxpLoader.instance.installFromBytes(
          Uint8List.fromList(hikerModulePackage(badRule: true)),
        ),
        throwsA(anything),
      );
      expect(hikerManager.installed.value, isFalse);
      expect(await moduleRows(), isEmpty);
      expect(await FxpLoader.instance.listInstalled(), isEmpty);
    });
  });
}
