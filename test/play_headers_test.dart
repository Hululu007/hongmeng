import 'package:ds_player/plugin/player_kernel/play_headers.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_env.dart';

/// 播放请求头决策（play_headers.dart）：
/// mgtv 域强制无害 UA（2026-09-26 CDN 反爬 400 实锤，详见函数注释）
void main() {
  setUpAll(() async {
    await initTestEnv();
  });

  group('mgtv 域强制无害 UA', () {
    test('源 Safari UA（小写键）被替换为 ExoPlayer 且不残留', () {
      final out = resolvePlayHeaders(
        {'user-agent': 'Mozilla/5.0 (Macintosh) Safari', 'Referer': 'x'},
        url: 'http://pcvideocmnetzte.titan.mgtv.com/a.m3u8?pm=1',
      );
      expect(out['User-Agent'], 'ExoPlayer');
      expect(out.keys.any((k) => k.toLowerCase() == 'user-agent' && k != 'User-Agent'),
          isFalse,
          reason: '源 UA 键必须移除，防双 UA 头');
      expect(out['Referer'], 'x');
    });

    test('大写 UA 键同样被替换（大小写不敏感移除）', () {
      final out = resolvePlayHeaders(
        {'User-Agent': 'Mozilla/5.0 (iPhone) Safari'},
        url: 'https://cdn.mgtv.com/x.m3u8?pm=1',
      );
      expect(out['User-Agent'], 'ExoPlayer');
    });

    test('无源 UA 也补 ExoPlayer', () {
      final out = resolvePlayHeaders(
        const {},
        url: 'http://titan.mgtv.com/x.m3u8',
      );
      expect(out['User-Agent'], 'ExoPlayer');
    });
  });

  group('非 mgtv 域维持既有优先级', () {
    test('源显式 UA 原样透传', () {
      final out = resolvePlayHeaders(
        {'user-agent': 'CustomUA/1.0'},
        url: 'http://cdn.example.com/a.m3u8',
      );
      expect(out['user-agent'], 'CustomUA/1.0');
    });

    test('url 缺省时不触发 mgtv 规则', () {
      final out = resolvePlayHeaders(
        {'user-agent': 'SomeUA'},
        url: null,
      );
      expect(out['user-agent'], 'SomeUA');
      expect(out.containsKey('User-Agent'), isFalse);
    });
  });

  group('header 大小写归一（双重 Referer 根修，4kcz 实锤）', () {
    test('Referer/referer 双 key 只留先出现的标准形态', () {
      final out = resolvePlayHeaders(
        {'Referer': 'https://play.example.com/', 'referer': 'https://play.example.com/'},
        url: 'http://cdn.example.com/a.m3u8',
      );
      expect(out.keys.where((k) => k.toLowerCase() == 'referer').length, 1,
          reason: '同义头只允许一个');
      expect(out['Referer'], 'https://play.example.com/');
    });

    test('dedupHeaders：单条/无重复原样直通', () {
      expect(dedupHeaders(const {}), isEmpty);
      expect(dedupHeaders(const {'a': '1'}), {'a': '1'});
      expect(
        dedupHeaders(const {'User-Agent': 'x', 'Accept': 'y'}),
        {'User-Agent': 'x', 'Accept': 'y'},
      );
    });

    test('dedupHeaders：UA 大小写变体归并留先现', () {
      final out = dedupHeaders(const {
        'User-Agent': 'First',
        'user-agent': 'Second',
      });
      expect(out.length, 1);
      expect(out['User-Agent'], 'First');
    });
  });
}
