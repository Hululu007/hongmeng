// ignore_for_file: cascade_invocations
// 2026-10-19 B3：被测函数迁至 lib/plugin/mpv_kernel/mpv_url.dart（自研
// 工具文件，早期移植目录删除后唯一实现）；契约断言不变
import 'package:ds_player/plugin/mpv_kernel/mpv_url.dart'
    show splitMediaHeaders, appendPathSuffix;
import 'package:ds_player/plugin/player_kernel/media_container.dart'
    show stripUrlFragment;
import 'package:flutter_test/flutter_test.dart';

/// mpv URL fragment 剥离（2026-09-20 真机哔哩影视[官] DASH 源实锤修复）。
///
/// 背景：mpv/ffmpeg 的 HTTP 层不剥离 fragment，把 `#` 之后整串发给服务器。
/// 源侧用 `#.mpd` 当容器提示后缀时，服务器收到 `cid=2#.mpd` →
/// `400 invalid ep/cid` → mpv `Failed to recognize file format`、播不了。
/// （对照：Exo 走 Android/OkHttp 会剥离，故同一 URL Exo 正常。）
void main() {
  group('stripUrlFragment', () {
    test('剥离真机实锤形态（DASH 容器提示后缀）', () {
      const url = 'http://drpys.nokia.press/proxy/%E5%93%94%E5%93%A9'
          '/?do=mpd&ep=323096&cid=184594331#.mpd';
      expect(
        stripUrlFragment(url),
        'http://drpys.nokia.press/proxy/%E5%93%94%E5%93%A9'
        '/?do=mpd&ep=323096&cid=184594331',
      );
      expect(stripUrlFragment(url), isNot(contains('#')));
    });

    test('无 fragment 原样返回', () {
      const url = 'https://a.com/x.m3u8?a=1';
      expect(stripUrlFragment(url), url);
    });

    test('普通直链带片段也剥', () {
      expect(stripUrlFragment('https://a/v.mp4#t=10'), 'https://a/v.mp4');
      expect(stripUrlFragment('https://a/live.m3u8#foo'),
          'https://a/live.m3u8');
    });

    test('多个 # 只剥第一个之后全部', () {
      expect(stripUrlFragment('https://a/v.mp4#a#b'), 'https://a/v.mp4');
    });

    test('# 在首位（畸形）不吞：原样返回交后续链路报错', () {
      expect(stripUrlFragment('#.mpd'), '#.mpd');
    });

    test('空串不抛', () {
      expect(stripUrlFragment(''), '');
    });

    test('query 里的 %23（编码的 #）不受影响', () {
      const url = 'https://a/p?x=%23tag&y=1';
      expect(stripUrlFragment(url), url,
          reason: '只有字面 # 才是 fragment 分隔符，编码形态要保留');
    });
  });

  group('appendPathSuffix：容器提示转路径后缀', () {
    test('普通 path 末尾追加 /x.mpd，query 保留', () {
      expect(
        appendPathSuffix('http://h/a/b?q=1', '.mpd'),
        'http://h/a/b/x.mpd?q=1',
      );
    });

    test('path 已以 / 结尾不产生双斜杠（真机哔哩影视[官] 形态）', () {
      const url = 'http://drpys.nokia.press/proxy/%E5%93%94%E5%93%A9/'
          '?do=mpd&ep=323088&cid=184593878';
      final out = appendPathSuffix(url, '.mpd');
      expect(out, isNot(contains('//x.mpd')),
          reason: '真机实测曾生成 …<site>//x.mpd（服务端容忍但非正确）');
      expect(out, contains('/proxy/%E5%93%94%E5%93%A9/x.mpd?do=mpd'));
    });

    test('已有同后缀则不重复追加', () {
      const url = 'http://h/a/b.mpd?q=1';
      expect(appendPathSuffix(url, '.mpd'), url);
    });

    test('坏 URL 原样返回（不抛）', () {
      expect(appendPathSuffix('not a url', '.mpd'), 'not a url');
    });
  });

  group('splitMediaHeaders：三通道分离（DASH Referer 实锤）', () {
    test('UA/Referer 抽到独立通道，其余留 rest', () {
      final h = splitMediaHeaders({
        'User-Agent': 'UA-x',
        'Referer': 'https://www.bilibili.com',
        'X-Custom': 'v',
      });
      expect(h.ua, 'UA-x');
      expect(h.referer, 'https://www.bilibili.com');
      expect(h.rest, {'X-Custom': 'v'});
    });

    test('大小写多种形态都识别', () {
      expect(splitMediaHeaders({'user-agent': 'a'}).ua, 'a');
      expect(splitMediaHeaders({'USER-AGENT': 'b'}).ua, 'b');
      expect(splitMediaHeaders({'referer': 'r'}).referer, 'r');
      expect(splitMediaHeaders({'REFERER': 'R'}).referer, 'R');
    });

    test('只含 Referer 时 rest 为空（不产生多余头）', () {
      final h = splitMediaHeaders({'Referer': 'https://b.com'});
      expect(h.referer, 'https://b.com');
      expect(h.ua, isNull);
      expect(h.rest, isEmpty);
    });

    test('空值不认（视为未下发）', () {
      final h = splitMediaHeaders({'User-Agent': '', 'Referer': ''});
      expect(h.ua, isNull);
      expect(h.referer, isNull);
      expect(h.rest, isEmpty);
    });

    test('真机哔哩影视[官] 下发的头形态', () {
      final h = splitMediaHeaders({
        'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
            'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
        'Referer': 'https://www.bilibili.com',
      });
      expect(h.ua, contains('Chrome/120'));
      expect(h.referer, 'https://www.bilibili.com');
      expect(h.rest, isEmpty, reason: '两个头都进独立通道，rest 不应有残留');
    });
  });
}
