// 多源合映第三批契约测试（规格单第四节）：选站弹层分区纯函数——
// 分区归属（pluginSiteKeys 判据切插件区/导入区、不重不漏、保序）、
// 空区隐藏判据（无插件站 → 分区不成立）、透视步长与 delegate 常量
// 对账、计数口径开关与翻页时长定版值。
import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/shared/site_picker_zones.dart';

T4Site _site(String key) => T4Site(key: key, name: key, api: '');

void main() {
  // 与 SiteController.isPluginSite 同形的判据替身：fxp_ 前缀记账
  bool isPlugin(T4Site s) => s.key.startsWith('fxp_');

  group('分区归属 partitionPickerZones', () {
    test('混合名单按判据切两区，相对顺序保持', () {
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

    test('两区不重不漏：并集恰为入参、交集为空', () {
      final sites = [_site('x'), _site('fxp_y'), _site('z')];
      final zones = partitionPickerZones(sites, isPlugin);
      final union = [...zones.plugin, ...zones.imported];
      expect(union.length, sites.length);
      expect(union.map((s) => s.key).toSet(), sites.map((s) => s.key).toSet());
      expect(
        zones.plugin.map((s) => s.key).toSet().intersection(
              zones.imported.map((s) => s.key).toSet(),
            ),
        isEmpty,
      );
    });

    test('全插件站 → 导入区为空（仍成立，导入页显示空态）', () {
      final zones = partitionPickerZones([_site('fxp_a')], isPlugin);
      expect(zones.plugin.length, 1);
      expect(zones.imported, isEmpty);
    });

    test('空名单 → 两区皆空', () {
      final zones = partitionPickerZones(const [], isPlugin);
      expect(zones.plugin, isEmpty);
      expect(zones.imported, isEmpty);
    });
  });

  group('空区隐藏判据 pickerZonesActive', () {
    test('无插件站 → 分区不成立（整组不显示，回原四布局）', () {
      expect(pickerZonesActive([_site('a'), _site('b')], isPlugin), isFalse);
      expect(pickerZonesActive(const [], isPlugin), isFalse);
    });

    test('有一个插件站即成立', () {
      expect(pickerZonesActive([_site('a'), _site('fxp_b')], isPlugin), isTrue);
    });
  });

  group('定版常量', () {
    test('翻页 280ms 横滑、每行三张、计数暂按当前区', () {
      expect(kSitePickerZoneFlipDuration,
          const Duration(milliseconds: 280));
      expect(kSitePickerPerspectivePerRow, 3);
      expect(kSitePickerCountByZone, isTrue);
      expect(kSitePickerZonePlugin, 0);
      expect(kSitePickerZoneImport, 1);
    });

    test('透视步长与卡高对账：步长 = 卡宽*9/16 + 站名区 + 纵间距', () {
      // 内容宽 360：卡宽 = (360-16)/3，卡高 = 卡宽*9/16 + 42
      const w = 360.0;
      final cardWidth = (w - kSitePickerPerspectiveSpacing * 2) / 3;
      expect(
        sitePickerPerspectiveCardExtent(w),
        cardWidth * 9 / 16 + kSitePickerPerspectiveNameZone,
      );
      expect(
        sitePickerPerspectiveStride(w),
        sitePickerPerspectiveCardExtent(w) +
            kSitePickerPerspectiveMainSpacing,
      );
    });
  });
}
