/// 网页一键存 Web 源·接线源码契约（2026-12-02）：四处落点钉死——
/// WebUrlChip 菜单行（result='addsrc'）、showWebMenu 菜单行、
/// AppWebviewPage 直存（不再弹填表）、插件「打开 Web」两面长按
/// （服务 tab 钮＋插件卡 PluginCardAction.onLongPress 通道）。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _src(String path) => File(path).readAsStringSync();

void main() {
  group('WebPane 双菜单落点', () {
    test('WebUrlChip 菜单有「添加为 Web 源」行并以 addsrc 分发', () {
      final s = _src('lib/pages/web/widgets/web_url_chip.dart');
      expect(s, contains('添加为 Web 源'));
      expect(s, contains("result: 'addsrc'"));
      expect(s, contains('onAddSource'));
    });

    test('WebPane 链接钮传入 onAddSource（当前址＋页面标题）', () {
      final s = _src('lib/pages/web/web_pane.dart');
      expect(s, contains('onAddSource: () => quickAddWebSourceWithToast('));
      expect(s, contains('rxTitle'));
    });

    test('showWebMenu 有可选 onAddSource 行', () {
      final s = _src('lib/pages/web/web_menu.dart');
      expect(s, contains('VoidCallback? onAddSource'));
      expect(s, contains('添加为 Web 源'));
    });

    test('全屏页菜单传入 onAddSource（当前址剥 #fs=1）', () {
      final s = _src('lib/pages/web/web_fullscreen_page.dart');
      expect(s, contains('onAddSource: () => quickAddWebSourceWithToast('));
      expect(s, contains('_stripFs'));
    });
  });

  group('共用 WebView 页真一键', () {
    test('_addWebSource 走 quickAdd 直存、不再弹填表', () {
      final s = _src('lib/pages/web/webview_page.dart');
      expect(s, contains('quickAddWebSourceWithToast'));
      expect(s, isNot(contains('showManualSourceDialog')));
      expect(s, contains('添加为 Web 源'));
    });
  });

  group('插件入口长按', () {
    test('PluginCardAction 只增可选 onLongPress 且渲染钮接长按', () {
      final s = _src('lib/pages/plugins/widgets/plugin_card.dart');
      expect(s, contains('final VoidCallback? onLongPress'));
      expect(s, contains('onLongPress: a.busy ? null : a.onLongPress'));
    });

    test('服务 tab「打开 Web」钮带长按直存', () {
      final s = _src('lib/pages/plugins/widgets/services_tab.dart');
      expect(s, contains('onLongPress: port == null'));
      expect(s, contains('quickAddWebSourceWithToast'));
    });

    test('插件卡「打开 Web」动作带长按直存', () {
      final s = _src('lib/pages/plugins/plugins_page.dart');
      expect(s, contains('onLongPress: isUp && port != null'));
      expect(s, contains('quickAddWebSourceWithToast'));
    });
  });
}
