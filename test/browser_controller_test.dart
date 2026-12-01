// 首页浏览器 L1：标签增删切/上限/windowId/session 恢复/地址提交。
import 'package:ds_player/pages/browser/browser_controller.dart';
import 'package:ds_player/services/browser_prefs.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_env.dart';

void main() {
  setUpAll(initTestEnv);
  setUp(() async {
    await resetBoxes(['setting']);
  });

  BrowserController newCtl({double width = 390}) {
    final c = BrowserController()
      ..viewportWidth = width
      ..onInit();
    addTearDown(c.onClose);
    return c;
  }

  test('冷启动无会话 → 一个空白标签，不建空 WebView', () {
    final c = newCtl();
    expect(c.tabs.length, 1);
    expect(c.tabs.single.isBlank, isTrue);
    expect(c.tabs.single.hasWebView.value, isFalse);
  });

  test('冷启动有起始页地址 → 直接打开（保持旧行为）', () {
    BrowserPrefs.setStartUrl('https://start.example/');
    final c = newCtl();
    expect(c.tabs.single.url.value, 'https://start.example/');
    expect(c.tabs.single.hasWebView.value, isTrue);
  });

  test('标签上限：手机 5 / 宽屏 8，超限返回 null', () {
    final phone = newCtl();
    for (var i = 0; i < 4; i++) {
      expect(phone.newTab(), isNotNull);
    }
    expect(phone.tabs.length, 5);
    expect(phone.newTab(), isNull);

    final wide = newCtl(width: 800);
    for (var i = 0; i < 7; i++) {
      expect(wide.newTab(), isNotNull);
    }
    expect(wide.tabs.length, 8);
    expect(wide.newTab(), isNull);
  });

  test('带 URL 的新标签立即建 WebView；空白 window.open 也建（windowId 句柄）', () {
    final c = newCtl();
    final a = c.newTab(url: 'https://a.com');
    expect(a!.hasWebView.value, isTrue);
    expect(a.url.value, 'https://a.com');

    final w = c.newTab(windowId: 42);
    expect(w!.hasWebView.value, isTrue, reason: '空白 window.open 不建则白屏');
    expect(w.windowId, 42);
    expect(w.isBlank, isTrue);
  });

  test('关到 0 个自动补空白起始页', () {
    final c = newCtl()
      ..newTab(url: 'https://a.com')
      ..closeTab(0)
      ..closeTab(0);
    expect(c.tabs.length, 1);
    expect(c.tabs.single.isBlank, isTrue);
    expect(c.tabs.single.hasWebView.value, isFalse);
  });

  test('关闭激活标签/前置标签后的激活下标', () {
    final c = newCtl(width: 800)
      ..newTab(url: 'https://a.com')
      ..newTab(url: 'https://b.com')
      ..newTab(url: 'https://c.com') // 共 4（含初始空白）
      ..switchTab(2)
      ..closeTab(2); // 关当前 → 接替原位 2
    expect(c.activeIndex.value, 2);
    c.closeTab(0); // 关当前之前的 → 前移
    expect(c.activeIndex.value, 1);
  });

  test('会话持久化只存 URL，重启恢复 URL 与激活位', () {
    final c = newCtl(width: 800)
      ..openInCurrentTab('https://a.com/x')
      ..newTab(url: 'https://b.com/y')
      ..switchTab(1);
    expect(c.tabs.map((t) => t.url.value).toList(),
        ['https://a.com/x', 'https://b.com/y']);
    c.onClose();

    final restored = newCtl(width: 800);
    expect(restored.tabs.map((t) => t.url.value).toList(),
        ['https://a.com/x', 'https://b.com/y']);
    expect(restored.activeIndex.value, 1);
    expect(restored.tabs.every((t) => t.hasWebView.value), isTrue);
  });

  test('地址提交：URL 补 http 并写起始地址；关键词走引擎', () {
    final c = newCtl();
    expect(c.submitAddress('192.168.1.10:8080'), isNull);
    expect(c.activeTab!.url.value, 'http://192.168.1.10:8080');
    expect(BrowserPrefs.startUrl, 'http://192.168.1.10:8080');

    expect(c.submitAddress('天气'), isNull);
    expect(c.activeTab!.url.value, startsWith('https://www.baidu.com/s?wd='));
  });

  test('goHome 无起始地址回到起始页但保留 WebView（不销毁历史/查找控制器）', () {
    final c = newCtl();
    // ignore: cascade_invocations
    c.openInCurrentTab('https://a.com');
    BrowserPrefs.setStartUrl('');
    expect(c.goHome(), isTrue);
    expect(c.activeTab!.isBlank, isTrue);
    expect(c.activeTab!.hasWebView.value, isTrue);
  });

  test('起始页态不接受旧页地址回写；window.open 空白窗口仍接受', () {
    final c = newCtl();
    BrowserPrefs.setStartUrl('');
    c
      ..openInCurrentTab('https://a.com')
      ..goHome()
      // 被盖住的旧页重定向回调：不得把起始页变回旧页面
      ..onUrlChanged(c.activeTab!, 'https://old-redirect.com');
    expect(c.activeTab!.isBlank, isTrue);
    c.onLoadStop(c.activeTab!,
        url: 'https://old-redirect.com', title: '旧页', success: true);
    expect(c.activeTab!.isBlank, isTrue);
    expect(c.history, isEmpty, reason: '起始页态不记历史');

    // window.open('') 的空白窗口：地址只能靠回调同步，必须接受
    final w = c.newTab(windowId: 9);
    c.onUrlChanged(w!, 'https://opened.example/');
    expect(w.url.value, 'https://opened.example/');
  });

  test('书签/历史去重与持久化（经 BrowserPrefs）', () {
    final c = newCtl()
      ..openInCurrentTab('https://a.com')
      ..toggleBookmarkCurrent()
      ..toggleBookmarkCurrent();
    expect(c.bookmarks, isEmpty);
    c.toggleBookmarkCurrent();
    expect(c.bookmarks.single.url, 'https://a.com');
    c
      ..recordVisit('https://a.com', 'A')
      ..recordVisit('https://a.com', 'A2');
    expect(c.history.length, 1);
    expect(c.history.single.title, 'A2');

    final restored = newCtl();
    expect(restored.bookmarks.single.url, 'https://a.com');
    expect(restored.history.single.title, 'A2');
  });
}
