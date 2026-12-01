// 首页浏览器 L0：起始页海报（必应接口解析 + 内置随机）。
import 'dart:math';

import 'package:ds_player/services/browser/browser_poster.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('必应接口响应解析：urlbase 拼直链 + copyright 透传', () {
    const body = '{"images":[{"startdate":"20261022","fullstartdate":"202610220000",'
        '"enddate":"20261023","url":"/th?id=OHR.HelloWorld_ZH-CN123&rf=NorthMale_1920x1080.jpg",'
        '"urlbase":"/th?id=OHR.HelloWorld_ZH-CN123",'
        '"copyright":"九重崖上的日出，中国四川省 (© fengshuiyuehan/Getty Images)",'
        '"copyrightlink":"https://www.bing.com/search?q=x"}]}';
    final p = parseBingPoster(body);
    expect(p, isNotNull);
    expect(p!.imageUrl,
        'https://cn.bing.com/th?id=OHR.HelloWorld_ZH-CN123_1366x768.jpg');
    expect(p.copyright, contains('©'));
  });

  test('必应解析坏数据容错（非 JSON / images 空 / 缺 urlbase）', () {
    expect(parseBingPoster('not json'), isNull);
    expect(parseBingPoster('{"images":[]}'), isNull);
    expect(parseBingPoster('{"images":[{}]}'), isNull);
    expect(parseBingPoster('{"foo":1}'), isNull);
  });

  test('接口地址 idx 夹取 0-7', () {
    expect(bingPosterApiUrl(0), contains('idx=0'));
    expect(bingPosterApiUrl(99), contains('idx=7'));
    expect(bingPosterApiUrl(-1), contains('idx=0'));
    expect(bingPosterApiUrl(3), contains('mkt=zh-CN'));
  });

  test('内置随机壁纸落在 01-21 且种子可复现', () {
    final r = Random(7);
    for (var i = 0; i < 50; i++) {
      final p = randomBuiltinPoster(r);
      expect(p, matches(r'^assets/bg/(0[1-9]|1[0-9]|2[01])\.webp$'));
    }
    expect(randomBuiltinPoster(Random(1)), randomBuiltinPoster(Random(1)));
  });
}
