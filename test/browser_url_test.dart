// 首页浏览器 L0：URL 显示态 / 安全标识 / 外部 scheme / UA 生效值。
import 'package:ds_player/services/browser/browser_url.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('地址栏显示态', () {
    test('窄屏只显示 host，宽屏加首段路径', () {
      const url = 'https://www.example.com/article/123?q=1';
      expect(browserAddressView(url).host, 'www.example.com');
      expect(browserAddressView(url).tail, isEmpty);
      expect(browserAddressView(url, wide: true).host, 'www.example.com');
      expect(browserAddressView(url, wide: true).tail, '/article…');
    });

    test('根路径宽屏也不加尾巴', () {
      expect(browserAddressView('https://a.com/', wide: true).tail, isEmpty);
      expect(browserAddressView('https://a.com', wide: true).tail, isEmpty);
    });

    test('非默认端口保留（局域网服务）', () {
      expect(browserAddressView('http://192.168.1.10:8080/x').host,
          '192.168.1.10:8080');
      expect(browserAddressView('http://[::1]:8080/').host, '[::1]:8080');
      // Uri 会把默认端口归一化掉（hasPort=false），与浏览器直觉一致
      expect(browserAddressView('https://a.com:443/').host, 'a.com');
    });

    test('安全标识：https 锁 / http 警示 / file 本地', () {
      expect(browserAddressView('https://a.com').security,
          BrowserSecurity.secure);
      expect(browserAddressView('http://a.com').security,
          BrowserSecurity.insecure);
      expect(browserAddressView('file:///sdcard/a.html').security,
          BrowserSecurity.local);
    });

    test('file 显示文件名、about 原样、blob/data 紧凑', () {
      expect(browserAddressView('file:///sdcard/Download/a.pdf').fallback,
          'a.pdf');
      expect(browserAddressView('about:blank').fallback, 'about:blank');
      expect(browserAddressView('blob:https://a.com/x').fallback, 'blob:…');
      expect(browserAddressView('data:text/html,hi').fallback, 'data:…');
    });

    test('空 URL 为空视图', () {
      expect(browserAddressView('').isEmpty, isTrue);
      expect(browserAddressView('').security, BrowserSecurity.none);
    });
  });

  group('标题回落', () {
    test('空标题 → host → 原文', () {
      expect(browserTitleFallback('  ', 'https://a.com/b'), 'a.com');
      expect(browserTitleFallback(null, 'file:///x/y.html'), 'y.html');
      expect(browserTitleFallback('标题', 'https://a.com'), '标题');
    });
  });

  group('URL 分类', () {
    test('内部 scheme 留在 WebView，外部交系统', () {
      for (final u in [
        'http://a.com',
        'https://a.com',
        'file:///x',
        'about:blank',
        'data:text/plain,x',
        'blob:https://a.com/x',
        'javascript:void(0)',
      ]) {
        expect(isInternalUrl(u), isTrue, reason: u);
        expect(isExternalUrl(u), isFalse, reason: u);
      }
      for (final u in [
        'tel:10086',
        'mailto:a@b.com',
        'intent://x#Intent;end',
        'weixin://dl/chat',
      ]) {
        expect(isExternalUrl(u), isTrue, reason: u);
      }
      expect(isInternalUrl('example.com/x'), isTrue); // 无 scheme 交 WebView
      expect(isWebUrl('https://a.com'), isTrue);
      expect(isWebUrl('file:///x'), isFalse);
    });
  });

  group('intent:// 回退地址', () {
    test('带 S.browser_fallback_url 解码返回网页地址', () {
      expect(
        browserFallbackUrlOf(
          'intent://detail/123#Intent;package=com.x.y;'
          'S.browser_fallback_url=https%3A%2F%2Fexample.com%2Fdetail%3Fid%3D123;end',
        ),
        'https://example.com/detail?id=123',
      );
    });

    test('无回退地址 / 非网页回退 / 非 intent 一律 null', () {
      expect(
        browserFallbackUrlOf('intent://x#Intent;package=com.x.y;end'),
        isNull,
      );
      expect(
        browserFallbackUrlOf(
          'intent://x#Intent;S.browser_fallback_url=market%3A%2F%2Fdetails;end',
        ),
        isNull,
      );
      expect(browserFallbackUrlOf('https://a.com'), isNull);
      expect(browserFallbackUrlOf(''), isNull);
    });
  });

  group('UA 生效值', () {
    const mobile = BrowserUaMode.mobile;
    const desktop = BrowserUaMode.desktop;

    test('站点级 > 全局 > 平台默认', () {
      expect(
        browserUaModeFor(
          url: 'https://a.com',
          globalDesktop: false,
          siteOverrides: const {},
        ),
        mobile,
      );
      expect(
        browserUaModeFor(
          url: 'https://a.com',
          globalDesktop: true,
          siteOverrides: const {},
        ),
        desktop,
      );
      expect(
        browserUaModeFor(
          url: 'https://a.com/x',
          globalDesktop: true,
          siteOverrides: const {'a.com': 'mobile'},
        ),
        mobile,
      );
      expect(
        browserUaModeFor(
          url: 'https://b.com',
          globalDesktop: false,
          siteOverrides: const {'a.com': 'desktop'},
        ),
        mobile,
      );
    });

    test('手机版用平台默认（null），桌面版给显式 UA', () {
      expect(browserUserAgentFor(mobile), isNull);
      expect(browserUserAgentFor(desktop), browserDesktopUserAgent);
      expect(browserDesktopUserAgent, contains('Windows NT'));
      expect(browserMobileUserAgent, contains('Mobile'));
    });

    test('非法站点值忽略', () {
      expect(
        browserUaModeFor(
          url: 'https://a.com',
          globalDesktop: false,
          siteOverrides: const {'a.com': 'bogus'},
        ),
        mobile,
      );
    });
  });
}
