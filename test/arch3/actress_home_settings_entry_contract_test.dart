import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 演员库主页设置入口契约（2026-12-04 21:01 用户令）：搜索栏
/// 右端齿轮与右上角入口重叠——摘齿轮、去处不摘：演员库设置
/// （齿轮原去处）与数据库管理（右上角原去处）并入右上角唯一
/// 菜单，两页都必须仍可达。
void main() {
  group('演员库主页设置入口', () {
    test('搜索栏无齿轮、右上角菜单双去处在位', () {
      final home = File(
        'lib/pages/actress/actress_home_page.dart',
      ).readAsStringSync();
      // 齿轮本体（size 22 的设置图标＋其专属 tooltip）已摘。
      expect(home, isNot(contains('Icons.settings_outlined, size: 22')));
      expect(home, isNot(contains("tooltip: '演员库设置'")));
      // 右上角菜单双项与双去处。
      expect(home, contains('PopupMenuButton<String>'));
      expect(home, contains("value: 'settings'"));
      expect(home, contains("value: 'db'"));
      expect(home, contains('ActressSettingsPage'));
      expect(home, contains('ActressDbManagePage'));
      // 搜索框本体不动（点开搜索页）。
      expect(home, contains('ActressSearchPage'));
    });

    test('演员库设置页本体保留', () {
      final settings = File(
        'lib/pages/actress/actress_settings_page.dart',
      ).readAsStringSync();
      expect(settings, contains('演员库设置'));
    });
  });
}
