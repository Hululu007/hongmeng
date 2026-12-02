/// 网页一键存 Web 源契约（2026-12-02）：名称推导（标题优先/回退
/// host/host 空回退原串）、api 归一与现行「添加 WEB 源」口径一致、
/// 按归一 api 跨双账去重查找（manual_/local_web_ 命中、非 Web 源
/// 不误命中）、改名副本只换名其余字段逐字保留。
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/web/web_quick_add.dart';

T4Site _site(String key, String name, String api,
        {String sourceType = 'web'}) =>
    T4Site(key: key, name: name, api: api, sourceType: sourceType);

void main() {
  group('webQuickAddNameOf 名称推导', () {
    test('标题优先（去空白）', () {
      expect(
        webQuickAddNameOf(title: '  示例页面  ', url: 'http://a.com/x'),
        '示例页面',
      );
    });

    test('无标题回退 host', () {
      expect(webQuickAddNameOf(url: 'http://127.0.0.1:8080/x'), '127.0.0.1');
      expect(
        webQuickAddNameOf(title: '  ', url: 'https://www.a.com/'),
        'www.a.com',
      );
    });

    test('host 空回退 URL 原串', () {
      expect(
        webQuickAddNameOf(url: '/sdcard/dsplayer/spider/html/a.html'),
        '/sdcard/dsplayer/spider/html/a.html',
      );
    });
  });

  group('webQuickAddApiOf api 归一', () {
    test('裸网址补 web:// 前缀后与现行口径一致', () {
      expect(
        webQuickAddApiOf('http://a.com/x'),
        SiteController.normalizeWebApi('web://http://a.com/x'),
      );
      expect(webQuickAddApiOf('http://a.com/x'), 'web://http://a.com/x');
    });

    test('已带 web:// 不重复补', () {
      expect(webQuickAddApiOf('web://http://a.com'), 'web://http://a.com');
    });

    test('file:// 经 web://file:// 剥外层（normalizeWebApi 既有规则）', () {
      expect(
        webQuickAddApiOf('file:///sdcard/a.html'),
        'file:///sdcard/a.html',
      );
    });
  });

  group('findWebSourceByApi 去重查找', () {
    final sites = [
      _site('manual_1', '甲', 'web://http://a.com'),
      _site('local_web_b', '乙', 'file:///sdcard/b/index.html'),
      _site('k3', '丙', 'http://api.c.com', sourceType: 't4'),
    ];

    test('manual_ 账命中', () {
      expect(
        findWebSourceByApi(sites, webQuickAddApiOf('http://a.com'))?.key,
        'manual_1',
      );
    });

    test('local_web_ 账命中', () {
      expect(
        findWebSourceByApi(sites, 'file:///sdcard/b/index.html')?.key,
        'local_web_b',
      );
    });

    test('.html 形态（sourceType 非 web）也算 Web 源账', () {
      final s2 = [
        _site('local_web_c', '丙页', '/sdcard/c.html', sourceType: 't4'),
      ];
      expect(findWebSourceByApi(s2, '/sdcard/c.html')?.key, 'local_web_c');
    });

    test('非 Web 源不误命中', () {
      expect(findWebSourceByApi(sites, 'http://api.c.com'), isNull);
    });

    test('无命中返回 null', () {
      expect(
        findWebSourceByApi(sites, webQuickAddApiOf('http://z.com')),
        isNull,
      );
    });
  });

  group('webSiteRenamed 改名副本', () {
    test('只换名、其余字段逐字保留', () {
      final e = T4Site(
        key: 'manual_9',
        name: '旧名',
        api: 'web://http://a.com',
        ext: 'x',
        searchable: 0,
        sourceType: 'web',
      );
      final r = webSiteRenamed(e, '新名');
      expect(r.name, '新名');
      expect(r.key, e.key);
      expect(r.api, e.api);
      expect(r.ext, e.ext);
      expect(r.searchable, e.searchable);
      expect(r.sourceType, e.sourceType);
    });
  });
}
