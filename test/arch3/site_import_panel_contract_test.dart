/// 导入区「+」瓦片＋共用导入面板契约（2026-12-02，用户令）：
/// ①瓦片出现条件——只在导入区、且宿主接了导入动作时出（纯
/// 函数）；网格项数/下标偏移与列表区渲染、弹层定位同口径
/// （空导入区瓦片独立成格，不被空态文案顶掉）；
/// ②面板注册表——行序与 id 钉死，py 两行文案逐字取
/// PyImportFlows 常量（与源管理「本地 py 源」区块同文案）；
/// ③接线源码契约——瓦片/标题钮/自动化 id 三处接线点与各行
/// 真实流程的落点不许被后续重构悄悄摘掉。
/// 注：site_import_panel.dart 引用 py 导入批的 py_import_flows
/// .dart，该文件随 py 批先行落地后本组才可编译（推送序 py 批
/// 在前、本批在后）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/pages/shared/py_import_flows.dart';
import 'package:ds_player/pages/shared/site_import_panel.dart';
import 'package:ds_player/pages/shared/site_picker_zones.dart';

String _src(String path) => File(path).readAsStringSync();

void main() {
  group('瓦片出现条件 pickerImportTileVisible', () {
    test('导入区＋有导入动作 → 出', () {
      expect(
        pickerImportTileVisible(
          zone: kSitePickerZoneImport,
          hasImportAction: true,
        ),
        isTrue,
      );
    });

    test('插件区永不出（有动作也不出）', () {
      expect(
        pickerImportTileVisible(
          zone: kSitePickerZonePlugin,
          hasImportAction: true,
        ),
        isFalse,
      );
    });

    test('导入区无导入动作 → 不出（回落原空态/网格）', () {
      expect(
        pickerImportTileVisible(
          zone: kSitePickerZoneImport,
          hasImportAction: false,
        ),
        isFalse,
      );
    });
  });

  group('网格项数与下标偏移', () {
    test('导入区空名单仍有 1 格（瓦片独立成格）', () {
      expect(
        pickerZoneGridItemCount(
          zone: kSitePickerZoneImport,
          siteCount: 0,
          hasImportAction: true,
        ),
        1,
      );
    });

    test('导入区项数 = 站数 + 1；插件区与无动作时 = 站数', () {
      expect(
        pickerZoneGridItemCount(
          zone: kSitePickerZoneImport,
          siteCount: 5,
          hasImportAction: true,
        ),
        6,
      );
      expect(
        pickerZoneGridItemCount(
          zone: kSitePickerZonePlugin,
          siteCount: 5,
          hasImportAction: true,
        ),
        5,
      );
      expect(
        pickerZoneGridItemCount(
          zone: kSitePickerZoneImport,
          siteCount: 5,
          hasImportAction: false,
        ),
        5,
      );
    });

    test('导入区站下标后移一格（定位口径）；插件区不变', () {
      expect(
        pickerZoneGridIndexOf(
          zone: kSitePickerZoneImport,
          siteIndex: 0,
          hasImportAction: true,
        ),
        1,
      );
      expect(
        pickerZoneGridIndexOf(
          zone: kSitePickerZoneImport,
          siteIndex: 7,
          hasImportAction: true,
        ),
        8,
      );
      expect(
        pickerZoneGridIndexOf(
          zone: kSitePickerZonePlugin,
          siteIndex: 7,
          hasImportAction: true,
        ),
        7,
      );
    });
  });

  group('面板注册表 siteImportEntries', () {
    test('行序与 id 钉死（接口/本地配置/插件包/py 文件/py 文件夹）', () {
      expect(
        siteImportEntries.map((e) => e.id).toList(),
        ['profileUrl', 'localConfig', 'pluginPackage', 'pyFiles', 'pyFolder'],
      );
    });

    test('前三行文案为中文定版', () {
      expect(siteImportEntries[0].title, '添加接口');
      expect(siteImportEntries[1].title, '从 sdcard 选本地配置');
      expect(siteImportEntries[2].title, '导入插件包');
    });

    test('py 两行文案逐字取 PyImportFlows 常量（与源管理区块同文案）', () {
      expect(siteImportEntries[3].title, PyImportFlows.filesRowLabel);
      expect(siteImportEntries[3].subtitle, PyImportFlows.filesRowSubtitle);
      expect(siteImportEntries[4].title, PyImportFlows.folderRowLabel);
      expect(siteImportEntries[4].subtitle, PyImportFlows.folderRowSubtitle);
    });

    test('每行标题/副题非空（不许空行占位）', () {
      for (final e in siteImportEntries) {
        expect(e.title, isNotEmpty, reason: e.id);
        expect(e.subtitle, isNotEmpty, reason: e.id);
      }
    });
  });

  group('接线源码契约', () {
    test('选站弹层：瓦片与标题钮共用 _openImportPanel、自动化 id 在册', () {
      final sheet = _src('lib/pages/shared/site_picker_sheet.dart');
      expect(sheet, contains('onImportTap: _openImportPanel'));
      expect(sheet, contains('showSiteImportPanel(context)'));
      expect(sheet, contains("'site.import_open': _openImportPanel"));
      expect(sheet, contains('pickerZoneGridIndexOf'));
    });

    test('列表区：导入区首格瓦片走 _importTile、项数走纯函数', () {
      final area = _src('lib/pages/shared/site_picker_list_area.dart');
      expect(area, contains('Widget _importTile('));
      expect(area, contains('pickerZoneGridItemCount('));
      expect(area, contains('pickerImportTileVisible('));
    });

    test('面板各行接现行真实流程（接口/本地配置/插件包/py）', () {
      final panel = _src('lib/pages/shared/site_import_panel.dart');
      expect(panel, contains('showProfileUrlDialog('));
      expect(panel, contains('addAndActivateProfile('));
      expect(panel, contains('PathPicker.pickFile()'));
      expect(panel, contains('PluginIntakeService.handleIncoming('));
      expect(panel, contains('PyImportFlows.importPyFiles()'));
      expect(panel, contains('PyImportFlows.importPyFolder()'));
    });
  });
}
