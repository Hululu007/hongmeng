/// 市场兼容标记契约（2026-12-03 用户定版：插件市场区分鸿蒙与鸿蒙
/// 影视的插件，通用绿点、不能用红点 + 中文原因）：
/// ①判定表钉死——归属三分（DS 原生 = 鸿蒙本家 / FXP 通用形态 =
/// 通用 / FXP data 载荷与白名单外模块 = 凡人系红点 familyBlock），
/// 设备门（平台/架构/minApp）复用既有口径、familyBlock 恒假；
/// ②判定只吃索引可见信号（pluginId 命名空间段），平台判定可注入
/// 平台键、与宿主无关；
/// ③接线钉死——列表圆点/归属行/只看能装、详情兼容性行、install()
/// 归属守卫、_installOffer 兜底；旧默认隐藏口径（marketEntryVisible
/// 预过滤 + 全部架构开关）不得回潮；
/// ④模块认领集同源（2026-12-04 W1 对齐）：compat 判定的 module
/// 分支只认格式层白名单 fxpKnownModuleIds 一个事实源（含 dsh），
/// 判定集与格式层常量一致由契约钉死，防再漂移回字面集。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/fxp_plugin/fxp_package.dart';
import 'package:ds_player/services/plugin_market/market_model.dart';

MarketEntry _fxp(String pluginId, {String category = '影视'}) {
  final e = MarketEntry.parse({
    'pluginId': pluginId,
    'name': '条目$pluginId',
    'version': '1.0.0',
    'url': 'packages/x.exe',
    'format': 'fxp1',
    'category': category,
  });
  expect(e, isNotNull, reason: 'FXP 条目应可解析：$pluginId');
  return e!;
}

MarketEntry _native(Map<String, dynamic> v) {
  final e = MarketEntry.parse({
    'id': 'demo',
    'name': '演示条目',
    'version': '1.0.0',
    'url': 'packages/demo.zip',
    ...v,
  });
  expect(e, isNotNull, reason: '原生条目应可解析：$v');
  return e!;
}

MarketCompatVerdict _of(
  MarketEntry e, {
  bool abiBlocked = false,
  String appVersion = '2026.12.3',
  String? platformKey = 'android',
  String? processAbi = 'arm64-v8a',
}) =>
    marketCompatOf(
      e,
      abiBlocked: abiBlocked,
      appVersion: appVersion,
      platformKey: platformKey,
      processAbi: processAbi,
    );

String _read(String rel) {
  final f = File(rel);
  expect(f.existsSync(), isTrue, reason: '缺少文件：$rel');
  return f.readAsStringSync();
}

void main() {
  group('归属判定（FXP 命名空间段）', () {
    test('py/jar/live/idj/hiker 形态 = 通用绿点', () {
      for (final id in [
        'com.fanren.plugin.py.demo',
        'com.fanren.plugin.jar.demo',
        'com.fanren.plugin.live.demo',
        'com.fanren.plugin.idj.demo',
        'com.fanren.plugin.hiker.demo',
      ]) {
        final v = _of(_fxp(id));
        expect(v.usable, isTrue, reason: id);
        expect(v.family, kMarketFamilyCommon, reason: id);
        expect(v.familyBlock, isFalse, reason: id);
        expect(v.reason, isNull, reason: id);
      }
    });

    test('模块白名单内（actress/hiker/aisub/dsh）= 通用绿点', () {
      for (final id in [
        'com.fanren.plugin.module.actress',
        'com.fanren.plugin.module.hiker',
        'com.fanren.plugin.module.aisub',
        'com.fanren.plugin.module.dsh',
      ]) {
        final v = _of(_fxp(id, category: 'app'));
        expect(v.usable, isTrue, reason: id);
        expect(v.family, kMarketFamilyCommon, reason: id);
      }
    });

    test('模块判定集与格式层白名单同源（防漂移）', () {
      // 当前认领名单钉死：增减成员必须同时改格式层常量与本断言，
      // 不许判定层自写一份字面集（2026-12-04 W1 对齐的起因）。
      expect(fxpKnownModuleIds, {'actress', 'hiker', 'aisub', 'dsh'});
      // 名单内每一员都必须判绿——判定集若漂回旧三值，dsh 在此红。
      for (final moduleId in fxpKnownModuleIds) {
        final v = _of(_fxp('com.fanren.plugin.module.$moduleId',
            category: 'app'));
        expect(v.usable, isTrue, reason: moduleId);
        expect(v.family, kMarketFamilyCommon, reason: moduleId);
        expect(v.familyBlock, isFalse, reason: moduleId);
      }
      // 近名不在名单内仍红（防前缀/近似匹配回潮）。
      final near = _of(_fxp('com.fanren.plugin.module.actress2',
          category: 'app'));
      expect(near.usable, isFalse);
      expect(near.family, kMarketFamilyForeign);
      expect(near.familyBlock, isTrue);
    });

    test('data 数据包 = 凡人系红点（familyBlock + 中文原因）', () {
      final v = _of(_fxp('com.fanren.plugin.data.actress_index',
          category: '数据'));
      expect(v.usable, isFalse);
      expect(v.family, kMarketFamilyForeign);
      expect(v.familyBlock, isTrue);
      expect(v.reason, contains('data 载荷'));
      expect(v.reason, contains('无法安装'));
    });

    test('白名单外模块 = 凡人系红点（原因带模块名与认领名单）', () {
      final v = _of(_fxp('com.fanren.plugin.module.foo', category: 'app'));
      expect(v.usable, isFalse);
      expect(v.family, kMarketFamilyForeign);
      expect(v.familyBlock, isTrue);
      expect(v.reason, contains('foo'));
      expect(v.reason, contains('actress'));
    });

    test('fxpPluginNamespace：四段取段、段数不足为空', () {
      expect(fxpPluginNamespace('com.fanren.plugin.data.x'), 'data');
      expect(fxpPluginNamespace('com.fanren.plugin.module.actress'),
          'module');
      expect(fxpPluginNamespace('short'), '');
      expect(fxpPluginNamespace(''), '');
    });
  });

  group('归属判定（DS 原生条目 = 本家）与设备门', () {
    test('import 条目平台适配 = 本家绿点', () {
      final v = _of(_native({
        'type': 'import',
        'platforms': ['android'],
      }));
      expect(v.usable, isTrue);
      expect(v.family, kMarketFamilyHome);
    });

    test('win32 条目在 android 宿主 = 红点（设备门、非归属拦）', () {
      final v = _of(_native({
        'type': 'import',
        'platforms': ['win32'],
      }));
      expect(v.usable, isFalse);
      expect(v.family, kMarketFamilyHome);
      expect(v.familyBlock, isFalse);
      expect(v.reason, contains('仅 Windows'));
    });

    test('apk 条目在非 android 宿主 = 红点「仅移动端」', () {
      final v = _of(
        _native({'type': 'apk'}),
        platformKey: 'win32',
      );
      expect(v.usable, isFalse);
      expect(v.reason, contains('仅移动端'));
    });

    test('架构门：abiBlocked 注入 = 红点带架构原因', () {
      final v = _of(
        _native({
          'type': 'import',
          'abis': ['arm64-v8a'],
        }),
        abiBlocked: true,
        processAbi: 'armeabi-v7a',
      );
      expect(v.usable, isFalse);
      expect(v.familyBlock, isFalse);
      expect(v.reason, contains('架构'));
    });

    test('minApp 门：宿主版本不足 = 红点带升级原因', () {
      final v = _of(_native({
        'type': 'import',
        'minApp': '2027.1',
      }));
      expect(v.usable, isFalse);
      expect(v.reason, contains('需升级 App 至 v2027.1'));
    });

    test('归属词表：本家/通用/凡人系展示名', () {
      expect(marketFamilyLabel(kMarketFamilyHome), '鸿蒙（DS 系）');
      expect(marketFamilyLabel(kMarketFamilyCommon), '通用');
      expect(marketFamilyLabel(kMarketFamilyForeign), '凡人系');
    });
  });

  group('接线（源码级）', () {
    final tab = _read('lib/pages/plugins/widgets/market_tab.dart');
    final manager = _read('lib/services/plugin_market/market_manager.dart');
    final model = _read('lib/services/plugin_market/market_model.dart');

    test('model 层判定唯一出口在位', () {
      expect(model, contains('MarketCompatVerdict marketCompatOf('));
      expect(model, contains('fxpKnownModuleIds'));
      // module 分支必须经格式层常量判（单一事实源），且判定层
      // 不许再出现模块字面集（防漂移，2026-12-04 W1 对齐）。
      expect(model, contains('fxpKnownModuleIds.contains(moduleId)'));
      expect(model, isNot(contains("{'actress'")));
    });

    test('列表：圆点 + 归属行 + 判定接线', () {
      expect(tab, contains('_compatDot(compat)'));
      expect(tab, contains('marketFamilyLabel(compat.family)'));
      expect(tab, contains('MarketCompatVerdict _compatOf('));
      expect(tab, contains('AppColors.success'));
      expect(tab, contains('AppColors.danger'));
    });

    test('可见性：默认全显 + 只看能装，旧隐藏口径不回潮', () {
      expect(tab, contains('只看能装'));
      expect(tab, contains("'market.filter.usableOnly'"));
      expect(tab, isNot(contains('showAllPlatformPlugins')));
      expect(tab, isNot(contains('marketEntryVisible(')));
      expect(tab, isNot(contains('market.filter.allArch')));
    });

    test('详情：兼容性行 + footer 归属置灰', () {
      expect(tab, contains("'兼容性'"));
      expect(tab, contains('本机可用 · '));
      expect(tab, contains('本机不可用 · '));
      expect(tab, contains('selFamilyBlock'));
    });

    test('安装拦截：_localState 置灰 + _installOffer 兜底 + install() 守卫', () {
      expect(tab, contains('if (compat.familyBlock)'));
      expect(manager, contains('if (compat.familyBlock)'));
      expect(manager, contains('marketCompatOf('));
    });
  });
}
