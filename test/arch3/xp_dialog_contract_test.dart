/// 全壳弹窗统一 XP 窗口契约（2026-12-04 用户令：多源合映这边所有
/// 弹窗都用 XP 一样的窗口）。
///
/// 钉：XP 弹窗壳单一出口在位（XpDialog 只拼 xp_window_kit 的
/// 窗框/标题栏，不另画一套）；lib/ 内 AlertDialog 裸用零残留
/// （唯一豁免＝utils/theme_utils 的 DialogThemeData 主题定义与
/// 其注释，那是主题配置不是弹窗本体）；旗舰 XP 窗（下载/导入）
/// 仍走 xp_window_kit 同一套皮；通用确认 confirmAction 已换壳
/// 且 UiActions 语义 id 口径不变。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String read(String p) => File(p).readAsStringSync();

/// 去注释/字符串后的源码（与迁移脚本同口径的粗粒度版：整行注释
/// 与行尾注释剔除，足够本契约的锚点判定）。
String codeOnly(String src) {
  final lines = src.split('\n');
  final out = <String>[];
  for (final line in lines) {
    final idx = line.indexOf('//');
    out.add(idx >= 0 ? line.substring(0, idx) : line);
  }
  return out.join('\n');
}

void main() {
  group('XP 弹窗壳单一出口', () {
    final shell = read('lib/common/widgets/xp_dialog.dart');

    test('壳只拼 xp_window_kit 窗框与标题栏', () {
      expect(shell, contains("import 'package:ds_player/common/widgets/xp_window_kit.dart'"));
      expect(shell, contains('XpWindowFrame('));
      expect(shell, contains('XpTitleBar('));
      expect(shell, contains('class XpDialog extends StatelessWidget'));
    });

    test('旗舰 XP 窗仍共用同一套皮', () {
      expect(read('lib/pages/plugins/widgets/xp_download_dialog.dart'),
          contains('xp_window_kit.dart'));
      expect(read('lib/pages/actress/xp_import_dialog.dart'),
          contains('xp_window_kit.dart'));
    });
  });

  group('AlertDialog 裸用零残留', () {
    test('lib/ 全树扫描（豁免仅 theme_utils 主题定义文件）', () {
      final offenders = <String>[];
      for (final entity
          in Directory('lib').listSync(recursive: true).whereType<File>()) {
        if (!entity.path.endsWith('.dart')) continue;
        if (entity.path.endsWith('lib/utils/theme_utils.dart')) continue;
        final code = codeOnly(entity.readAsStringSync());
        if (code.contains('AlertDialog(')) offenders.add(entity.path);
      }
      expect(offenders, isEmpty, reason: offenders.join(', '));
    });

    test('XpDialog 接线面在位（抽样锚点）', () {
      for (final p in [
        'lib/common/widgets/confirm.dart',
        'lib/pages/settings/skin_page.dart',
        'lib/pages/plugins/plugins_page.dart',
        'lib/pages/detail/detail_page.dart',
        'lib/services/infra/sleep_timer.dart',
        'lib/services/drive/cloud_drive_login.dart',
      ]) {
        expect(codeOnly(read(p)), contains('XpDialog('), reason: p);
        expect(read(p), contains('xp_dialog.dart'), reason: p);
      }
    });
  });

  group('通用确认换壳不换语义', () {
    final confirm = read('lib/common/widgets/confirm.dart');

    test('confirmAction 走 XpDialog 且语义 id 与返回口径不变', () {
      expect(confirm, contains('XpDialog('));
      expect(confirm, contains("UiActions.bindScope('dialog'"));
      expect(confirm, contains("'dialog.confirm'"));
      expect(confirm, contains("'dialog.cancel'"));
      expect(confirm, contains('Get.back<bool>(result: true)'));
      expect(confirm, contains('Get.back<bool>(result: false)'));
      expect(confirm, contains("UiActions.unbindOwner('dialog')"));
    });
  });
}
