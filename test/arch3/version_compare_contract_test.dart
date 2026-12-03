import 'dart:io';

import 'package:ds_player/services/idj_plugin/idj_manifest.dart';
import 'package:ds_player/services/plugin_center.dart';
import 'package:ds_player/utils/version_compare.dart';
import 'package:flutter_test/flutter_test.dart';

/// compareVersions 构建后缀误判回归（DS 内核对齐第一段，清单 D7/D8）：
/// 官方 1.2.6 修过的同病——`1.2.7-jlmod` 第三段旧解析落 0、整版误判
/// 1.2.0。钉死：两处 compareVersions（PluginCenter / IdjPluginManifest）
/// 统一委托 VersionCompare 单点，先剥 `-` 构建后缀再逐段比较；
/// minApp 判定走 PluginCenter.compareVersions 同函数、自动同愈。
void main() {
  group('VersionCompare 后缀形态（回归钉死）', () {
    test('带后缀与同号无后缀相等', () {
      expect(VersionCompare.compare('1.2.7-jlmod', '1.2.7'), 0);
      expect(VersionCompare.compare('1.2.7', '1.2.7-jlmod'), 0);
      expect(VersionCompare.stripBuildSuffix('1.2.7-jlmod'), '1.2.7');
    });

    test('旧误判形态：1.2.7-jlmod 必须大于 1.2.0 / 1.2.6、小于 1.2.8', () {
      // 旧逻辑把 1.2.7-jlmod 解析成 [1,2,0]：与 1.2.0 判等、与 1.2.6 判小
      expect(VersionCompare.compare('1.2.7-jlmod', '1.2.0'), 1);
      expect(VersionCompare.compare('1.2.7-jlmod', '1.2.6'), 1);
      expect(VersionCompare.compare('1.2.7-jlmod', '1.2.8'), -1);
      expect(VersionCompare.compare('1.2.6', '1.2.7-jlmod'), -1);
    });

    test('常规语义不变：逐段数字比较、缺段补 0', () {
      expect(VersionCompare.compare('1.2.10', '1.2.9'), 1);
      expect(VersionCompare.compare('1.2', '1.2.0'), 0);
      expect(VersionCompare.compare('2.0', '1.9.9'), 1);
      expect(VersionCompare.compare('', '0.0.1'), -1);
    });

    test('两处公开口与单点同结果', () {
      const cases = [
        ['1.2.7-jlmod', '1.2.7'],
        ['1.2.7-jlmod', '1.2.0'],
        ['1.2.10', '1.2.9'],
        ['1.0.0-beta', '1.0.0'],
      ];
      for (final c in cases) {
        final want = VersionCompare.compare(c[0], c[1]);
        expect(PluginCenter.compareVersions(c[0], c[1]), want,
            reason: 'PluginCenter ${c[0]} vs ${c[1]}');
        expect(IdjPluginManifest.compareVersions(c[0], c[1]), want,
            reason: 'IdjPluginManifest ${c[0]} vs ${c[1]}');
      }
    });
  });

  group('源码契约：单点委托与 minApp 同根', () {
    test('两处 compareVersions 均委托 VersionCompare、无自带分段解析', () {
      final pc =
          File('lib/services/plugin_center.dart').readAsStringSync();
      expect(pc, contains('VersionCompare.compare(a, b)'));
      expect(pc, isNot(contains("v.split('.').map((s) => int.tryParse")));
      final idj = File('lib/services/idj_plugin/idj_manifest.dart')
          .readAsStringSync();
      expect(idj, contains('VersionCompare.compare(a, b)'));
      expect(idj, isNot(contains('_versionParts')));
    });

    test('minApp 判定走 PluginCenter.compareVersions（同根同愈）', () {
      final mm = File('lib/services/plugin_market/market_model.dart')
          .readAsStringSync();
      expect(mm,
          contains('PluginCenter.compareVersions(min, appVersion) > 0'));
    });
  });
}
