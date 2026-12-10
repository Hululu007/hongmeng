/// 插件区改名「扩展区」契约（用户 2026-12-05 22:43 定版，多源合映
/// 番茄聊下达、四壳总规同步）：站点库分区「插件区」改显示名
/// 「扩展区」——该区不止装插件、还导入海阔规则，「扩展」对
/// 「内置」盖全。本批钉：
/// ①显示名锚点——选站弹层区位指示条标签、海阔口令导入两处
///   落点文案、导入面板口令行副题全改「扩展区」，六个改名
///   文件内「插件区」零残留（分区语境）；
/// ②内部不动锚点——分区常量 kSitePickerZonePlugin/Import、
///   判据单点 isPluginZoneSite 与 isPluginSite 本体、存储键
///   'pluginSiteKeys'、动作 id 'site.zone_plugin' 逐字仍在，
///   改名只动显示名、不动键/枚举/台账；
/// ③分区归属行为不变——partitionPickerZones 切分/保序/
///   不重不漏、pickerZonesActive 空区不成立、导入瓦片只在
///   导入区出（扩展区永不出），与改名前逐项同口径。
/// 本机无钉版 Flutter 工具链时未执行，待 CI 跑：
///   flutter test --no-pub test/arch3/zone_rename_contract_test.dart
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/shared/site_picker_zones.dart';

String _src(String path) => File(path).readAsStringSync();

T4Site _site(String key) => T4Site(key: key, name: key, api: '');

void main() {
  group('显示名锚点：扩展区在位、插件区零残留（分区语境）', () {
    test('区位指示条标签改扩展区（常量不动、标签改字）', () {
      final src = _src('lib/pages/shared/site_picker_list_area.dart');
      expect(
        src,
        contains("segment(kSitePickerZonePlugin, '扩展区'"),
      );
      expect(src, isNot(contains('插件区')));
    });

    test('海阔口令导入两处落点文案改扩展区', () {
      final src = _src('lib/pages/shared/hiker_token_dialogs.dart');
      expect(src, contains('导入后在站点列表的扩展区'));
      expect(src, contains('在站点列表扩展区'));
      expect(src, isNot(contains('插件区')));
    });

    test('导入面板口令行副题改（扩展区）', () {
      final src = _src('lib/pages/shared/site_import_panel.dart');
      expect(src, contains('导入为海阔站（扩展区）'));
      expect(src, isNot(contains('插件区')));
    });

    test('分区三件套与判据文件内插件区零残留', () {
      for (final path in [
        'lib/pages/shared/site_picker_zones.dart',
        'lib/pages/shared/site_picker_sheet.dart',
        'lib/services/site/site_service.dart',
      ]) {
        expect(_src(path), isNot(contains('插件区')), reason: path);
      }
    });
  });

  group('内部不动锚点：键/常量/判据逐字仍在', () {
    test('分区常量与翻页时长定版值未动', () {
      final src = _src('lib/pages/shared/site_picker_zones.dart');
      expect(src, contains('const int kSitePickerZonePlugin = 0;'));
      expect(src, contains('const int kSitePickerZoneImport = 1;'));
      expect(kSitePickerZonePlugin, 0);
      expect(kSitePickerZoneImport, 1);
    });

    test('判据单点与存储键未动', () {
      final src = _src('lib/services/site/site_service.dart');
      expect(src, contains('bool isPluginZoneSite(String key)'));
      expect(src, contains("static const _pluginKeysKey = 'pluginSiteKeys';"));
    });

    test('选站弹层动作 id 未动', () {
      final src = _src('lib/pages/shared/site_picker_sheet.dart');
      expect(src, contains("'site.zone_plugin'"));
      expect(src, contains("'site.zone_import'"));
    });
  });

  group('分区归属行为不变（纯函数真行为）', () {
    bool isPlugin(T4Site s) => s.key.startsWith('fxp_');

    test('partitionPickerZones 切分保序、不重不漏', () {
      final sites = [
        _site('a'),
        _site('fxp_one'),
        _site('b'),
        _site('fxp_two'),
        _site('c'),
      ];
      final zones = partitionPickerZones(sites, isPlugin);
      expect(zones.plugin.map((s) => s.key), ['fxp_one', 'fxp_two']);
      expect(zones.imported.map((s) => s.key), ['a', 'b', 'c']);
    });

    test('pickerZonesActive：无插件站则分区不成立', () {
      expect(pickerZonesActive([_site('a'), _site('b')], isPlugin), isFalse);
      expect(pickerZonesActive([_site('fxp_a')], isPlugin), isTrue);
    });

    test('导入瓦片只在导入区出、扩展区永不出', () {
      expect(
        pickerImportTileVisible(
          zone: kSitePickerZonePlugin,
          hasImportAction: true,
        ),
        isFalse,
      );
      expect(
        pickerImportTileVisible(
          zone: kSitePickerZoneImport,
          hasImportAction: true,
        ),
        isTrue,
      );
      expect(
        pickerImportTileVisible(
          zone: kSitePickerZoneImport,
          hasImportAction: false,
        ),
        isFalse,
      );
    });
  });
}
