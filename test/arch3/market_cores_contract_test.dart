/// 市场核心段契约（2026-12-04 三端共用一个市场定版 + 红点清零令）：
/// ①cores 段解析对账——在架两颗真芯（凡人芯/鸿蒙影视芯，索引登记
/// 原文）逐字段对平；核心名称必填显名，id/name/url 缺一判无效；
/// frbHash 旧字段名同义兜底；MarketIndex 分段解析 cores[]、与
/// plugins 互不干扰；
/// ②判定表钉死——唯一出口 marketCoreCompatOf：指纹门（未声明 =
/// 红、与本壳桥指纹不一致 = 红且原因带两边数值）→ 平台门 →
/// 架构门；shellCompat 是登记方自己的版本线、不作门；
/// ③换核账状态机——激活门三条（记录存在/状态 ready/指纹一致）、
/// 标坏回滚清指针、failed 不可再激活、重新登记复活、恢复内置
/// 只清指针、序列化往返与悬空指针清零；
/// ④接线钉死——模型/换核账/加载层/启动链/市场管理/市场页/设置
/// 页/storage 键的锚点全在位，防整批被盖回（2026-12-04 本批曾
/// 整批丢失、靠门禁清点才发现，锚点测试是第一道警报）。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/fanqie/core_swap_service.dart';
import 'package:ds_player/services/plugin_market/market_model.dart';

/// 本壳桥指纹（FRB rustContentHash，frb_generated.dart 钉死值）
const int kBridge = 107169241;

/// 在架真芯一：凡人核心（共享仓 index.json cores[] 登记原文）
const String kFanrenCoreJson =
    '{ "id": "fqapi-core-android-arm64", "name": "凡人核心 · 安卓 arm64", '
    '"version": "20261202+5", "coreVersion": "0.1.0", '
    '"fingerprint": 107169241, "frbHash": 107169241, '
    '"abi": "arm64-v8a", "platform": "android-arm64", '
    '"shell": "fanren", "shellCompat": ">=2026.12.2", '
    '"sha256": "000445854987e02f91a379baab1f126b4c7556bc9c7c588a42f1b678122b8042", '
    '"size": 8647488, '
    '"url": "cores/libfqapi_core-20261202_5-android-arm64.so", '
    '"updatedAt": "2026-12-03T23:04:12+08:00" }';

/// 在架真芯二：鸿蒙影视自研核心（同上）
const String kYingshiCoreJson =
    '{ "id": "com.hongmeng.yingshi.core.fqapi", "name": "鸿蒙影视", '
    '"version": "2026.12.19", "coreVersion": "0.1.0", '
    '"fingerprint": 107169241, "frbHash": 107169241, '
    '"abi": "arm64-v8a", "platform": "android-arm64", '
    '"shell": "hongmeng-yingshi", "shellCompat": ">=2026.12.19", '
    '"sha256": "736ae84e04b6af047b9d03a6c31d87fd4587438ad7db6faa40144f3ed81f6012", '
    '"size": 8670752, '
    '"url": "cores/fqapi_core-2026.12.19-android-arm64-v8a.so", '
    '"updatedAt": "2026-12-03T22:52:15+08:00" }';

Map<String, dynamic> _core(String raw) =>
    (jsonDecode(raw) as Map).cast<String, dynamic>();

MarketCoreEntry _entry(Map<String, dynamic> v) {
  final e = MarketCoreEntry.parse(v);
  expect(e, isNotNull, reason: '核心条目应可解析：${v['id']}');
  return e!;
}

MarketCompatVerdict _of(
  MarketCoreEntry e, {
  int bridgeHash = kBridge,
  String? platformKey = 'android',
  String? processAbi = 'arm64-v8a',
}) =>
    marketCoreCompatOf(
      e,
      bridgeHash: bridgeHash,
      platformKey: platformKey,
      processAbi: processAbi,
    );

String _read(String rel) {
  final f = File(rel);
  expect(f.existsSync(), isTrue, reason: '缺少文件：$rel');
  return f.readAsStringSync();
}

void main() {
  group('cores 段解析对账', () {
    test('凡人芯逐字段对平', () {
      final a = _entry(_core(kFanrenCoreJson));
      expect(a.id, 'fqapi-core-android-arm64');
      expect(a.name, '凡人核心 · 安卓 arm64');
      expect(a.version, '20261202+5');
      expect(a.coreVersion, '0.1.0');
      expect(a.fingerprint, kBridge);
      expect(a.abi, 'arm64-v8a');
      expect(a.platform, 'android-arm64');
      expect(a.shell, 'fanren');
      expect(a.shellCompat, '>=2026.12.2');
      expect(
        a.sha256,
        '000445854987e02f91a379baab1f126b4c7556bc9c7c588a42f1b678122b8042',
      );
      expect(a.size, 8647488);
      expect(a.url, 'cores/libfqapi_core-20261202_5-android-arm64.so');
    });

    test('鸿蒙影视芯逐字段对平', () {
      final b = _entry(_core(kYingshiCoreJson));
      expect(b.id, 'com.hongmeng.yingshi.core.fqapi');
      expect(b.name, '鸿蒙影视');
      expect(b.shell, 'hongmeng-yingshi');
      expect(b.fingerprint, kBridge);
      expect(b.size, 8670752);
    });

    test('核心名称必填：缺名/缺 id/缺 url 判无效', () {
      final base = _core(kFanrenCoreJson);
      expect(MarketCoreEntry.parse({...base, 'name': ''}), isNull);
      expect(MarketCoreEntry.parse({...base}..remove('name')), isNull);
      expect(MarketCoreEntry.parse({...base, 'id': ''}), isNull);
      expect(MarketCoreEntry.parse({...base, 'url': ''}), isNull);
    });

    test('frbHash 旧字段名同义兜底', () {
      final v = _entry({..._core(kFanrenCoreJson)}..remove('fingerprint'));
      expect(v.fingerprint, kBridge);
    });

    test('MarketIndex 分段解析：cores 与 plugins 互不干扰', () {
      final idx = MarketIndex.parse(
        '{"name":"测试市场","plugins":[],"cores":'
        '[$kFanrenCoreJson,$kYingshiCoreJson,{"id":"x","url":"u"}]}',
      );
      expect(idx, isNotNull);
      expect(idx!.plugins, isEmpty);
      // 缺名条目被弃、两颗真芯在列
      expect(idx.cores.length, 2);
      expect(idx.cores.first.name, '凡人核心 · 安卓 arm64');
    });

    test('归并：同 id 取版本最高者为 best', () {
      final older = _entry({..._core(kFanrenCoreJson), 'version': '1.0.0'});
      final newer = _entry({..._core(kFanrenCoreJson), 'version': '2.0.0'});
      final merged = MergedMarketCore.merge([
        MarketCoreOffer(
          entry: older,
          sourceId: 's1',
          sourceName: '市场一',
          resolvedUrl: 'https://x/old.so',
        ),
        MarketCoreOffer(
          entry: newer,
          sourceId: 's2',
          sourceName: '市场二',
          resolvedUrl: 'https://x/new.so',
        ),
      ]);
      expect(merged.length, 1);
      expect(merged.single.version, '2.0.0');
      expect(merged.single.best.sourceId, 's2');
      expect(merged.single.hasUpdate('1.0.0'), isTrue);
      expect(merged.single.hasUpdate(''), isFalse);
    });
  });

  group('判定表（marketCoreCompatOf）', () {
    test('在架两芯判绿', () {
      for (final raw in [kFanrenCoreJson, kYingshiCoreJson]) {
        final v = _of(_entry(_core(raw)));
        expect(v.usable, isTrue, reason: raw);
        expect(v.family, kMarketFamilyCommon);
        expect(v.familyBlock, isFalse);
        expect(v.reason, isNull);
      }
    });

    test('指纹不一致 = 红（familyBlock，原因带两边数值）', () {
      final v = _of(_entry({..._core(kFanrenCoreJson), 'fingerprint': 999}));
      expect(v.usable, isFalse);
      expect(v.familyBlock, isTrue);
      expect(v.reason, contains('999'));
      expect(v.reason, contains('107169241'));
    });

    test('未声明指纹 = 红（familyBlock，无凭据不放行）', () {
      final v = _of(
        _entry({..._core(kFanrenCoreJson)}
          ..remove('fingerprint')
          ..remove('frbHash')),
      );
      expect(v.usable, isFalse);
      expect(v.familyBlock, isTrue);
      expect(v.reason, contains('没有声明桥指纹'));
    });

    test('平台门：windows 核心在 android 宿主 = 红（设备门）', () {
      final v = _of(
        _entry({..._core(kFanrenCoreJson), 'platform': 'windows-x64'}),
      );
      expect(v.usable, isFalse);
      expect(v.familyBlock, isFalse);
      expect(v.reason, contains('仅 Windows'));
    });

    test('架构门：32 位核心在 arm64 进程 = 红带架构原因', () {
      final v = _of(
        _entry({..._core(kFanrenCoreJson), 'abi': 'armeabi-v7a'}),
      );
      expect(v.usable, isFalse);
      expect(v.familyBlock, isFalse);
      expect(v.reason, contains('架构'));
    });

    test('shellCompat 不作门：登记方版本要求再高也只看指纹', () {
      final v = _of(
        _entry({..._core(kFanrenCoreJson), 'shellCompat': '>=9999.99.99'}),
      );
      expect(v.usable, isTrue);
    });

    test('平台/架构未声明 = 不限、判绿', () {
      final v = _of(
        _entry({..._core(kFanrenCoreJson), 'platform': '', 'abi': ''}),
      );
      expect(v.usable, isTrue);
    });
  });

  group('换核账状态机（CoreSwapLedger）', () {
    CoreRecord rec({
      String id = 'core-a',
      int? fp = kBridge,
      String state = kCoreStateReady,
    }) =>
        CoreRecord(
          id: id,
          name: '芯$id',
          version: '1.0.0',
          fingerprint: fp,
          sha256: 'abc',
          size: 3,
          source: kCoreSourceMarket,
          sourceLabel: '仓',
          fileName: '$id.so',
          state: state,
        );

    test('激活门一：未登记记录不可激活', () {
      final l = CoreSwapLedger();
      expect(l.activate('ghost', bridgeHash: kBridge), isNotNull);
      expect(l.activeId, isNull);
      expect(l.launchCandidate(), isNull);
    });

    test('激活门二：指纹不一致不可激活', () {
      final l = CoreSwapLedger();
      l.upsert(rec(fp: 42));
      expect(l.activate('core-a', bridgeHash: kBridge), isNotNull);
      expect(l.activeId, isNull);
    });

    test('激活成功：指针落位、启动候选即该芯', () {
      final l = CoreSwapLedger();
      l.upsert(rec());
      expect(l.activate('core-a', bridgeHash: kBridge), isNull);
      expect(l.activeId, 'core-a');
      expect(l.launchCandidate()?.id, 'core-a');
    });

    test('回滚：标坏清指针、failed 不可再激活、重新登记复活', () {
      final l = CoreSwapLedger();
      l.upsert(rec());
      l.activate('core-a', bridgeHash: kBridge);
      l.markFailed('core-a', '启动失败');
      expect(l.activeId, isNull);
      expect(l.launchCandidate(), isNull);
      expect(l.activate('core-a', bridgeHash: kBridge), isNotNull);
      l.upsert(rec());
      expect(l.activate('core-a', bridgeHash: kBridge), isNull);
    });

    test('恢复内置只清指针 + 序列化往返 + 悬空指针清零', () {
      final l = CoreSwapLedger();
      l.upsert(rec());
      l.activate('core-a', bridgeHash: kBridge);
      l.restoreBuiltin();
      expect(l.activeId, isNull);
      expect(l.records.containsKey('core-a'), isTrue);
      final back = CoreSwapLedger.fromJson(l.toJson());
      expect(back.records.length, 1);
      expect(back.records['core-a']!.fingerprint, kBridge);
      final dangle = CoreSwapLedger.fromJson({
        'activeId': 'ghost',
        'records': <dynamic>[],
      });
      expect(dangle.activeId, isNull);
    });
  });

  group('接线（源码级）', () {
    final model = _read('lib/services/plugin_market/market_model.dart');
    final swap = _read('lib/services/fanqie/core_swap_service.dart');
    final transport = _read('lib/services/fanqie/backend_transport.dart');
    final service = _read('lib/services/fanqie/backend_service.dart');
    final manager = _read('lib/services/plugin_market/market_manager.dart');
    final tab = _read('lib/pages/plugins/widgets/market_tab.dart');
    final dataTab = _read('lib/pages/settings/tabs/data_tab.dart');
    final keys = _read('lib/utils/storage_key.dart');

    test('模型层：cores 解析 + 判定唯一出口', () {
      expect(model, contains('class MarketCoreEntry'));
      expect(model, contains('MarketCompatVerdict marketCoreCompatOf('));
      expect(model, contains("v['cores']"));
      expect(model, contains('核心名称必填显名'));
    });

    test('换核账：登记唯一入口 + 探读 + 定芯 + 记账', () {
      expect(swap, contains('class CoreSwapService'));
      expect(swap, contains('class CoreSwapLedger'));
      expect(swap, contains('registerCore'));
      expect(swap, contains('probeCoreFingerprint'));
      expect(swap, contains('frb_get_rust_content_hash'));
      expect(swap, contains('prepareLaunch'));
      expect(swap, contains('noteLaunchFailure'));
      expect(swap, contains('SettingBoxKey.fanqieCoreLedger'));
      expect(swap, contains('SettingBoxKey.fanqieCoreJournal'));
    });

    test('加载层：外置优先、内置兜底', () {
      expect(transport, contains('externalCoreLibraryPath'));
      expect(transport, contains('ExternalLibrary.open(external)'));
    });

    test('启动链：定芯 + 成功记账 + 桥阶段失败同回重试', () {
      expect(service, contains('CoreSwapService.instance.prepareLaunch()'));
      expect(service, contains('noteLaunchSuccess()'));
      expect(service, contains('noteLaunchFailure(e)'));
      expect(service, contains('retrying with builtin core'));
    });

    test('市场管理：归并 + 装入 + 同源判定', () {
      expect(manager, contains('mergedCores()'));
      expect(manager, contains('installCore'));
      expect(manager, contains('未声明 sha256'));
    });

    test('市场页：核心类别 + 卡 + 详情 + UiActions', () {
      expect(tab, contains("catChip('core', '核心')"));
      expect(tab, contains("'market.filter.catCore'"));
      expect(tab, contains("'market.core.detail.'"));
      expect(tab, contains("'market.core.install.'"));
      expect(tab, contains('_coreCard'));
      expect(tab, contains('_coreDetailSheet'));
      expect(tab, contains('使用中'));
      expect(tab, contains('已回滚'));
    });

    test('设置页：番茄核心卡 + 三个 UiActions + storage 键', () {
      expect(dataTab, contains('_fanqieCoreCard()'));
      expect(dataTab, contains("'settings.data.core_import'"));
      expect(dataTab, contains("'settings.data.core_restore'"));
      expect(dataTab, contains("'settings.data.core_journal'"));
      expect(keys, contains("fanqieCoreLedger = 'fanqieCoreLedger'"));
      expect(keys, contains("fanqieCoreJournal = 'fanqieCoreJournal'"));
    });
  });
}
