import 'package:ds_player/services/t4/live_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LiveService.parseTxt', () {
    const txt = '''
// 注释行
央视,#genre#
CCTV1,http://a/1.m3u8
CCTV5,http://a/5.m3u8,http://b/5.m3u8

卫视,#genre#
湖南卫视,http://c/hn.flv
裸频道无分组,http://d/x.mp4
''';

    test('分组/频道/备线解析', () {
      final groups = LiveService.parse(txt);
      expect(groups.map((g) => g.name), ['央视', '卫视']);
      expect(groups[0].channels.length, 2);
      expect(groups[0].channels[0].name, 'CCTV1');
      expect(groups[0].channels[0].urls, ['http://a/1.m3u8']);
      // 多 url 逗号分隔 = 备线
      expect(groups[0].channels[1].urls.length, 2);
      // 无分组行频道归入当前组（宽松解析）
      expect(groups[1].channels.last.name, '裸频道无分组');
    });

    test('换台备线轮换', () {
      final groups = LiveService.parse(txt);
      final cctv5 = groups[0].channels[1];
      expect(cctv5.currentUrl, 'http://a/5.m3u8');
      expect(cctv5.rotateUrl(), isTrue);
      expect(cctv5.currentUrl, 'http://b/5.m3u8');
      expect(cctv5.rotateUrl(), isFalse);
    });

    test('空文本/纯空白', () {
      expect(LiveService.parse(''), isEmpty);
      expect(LiveService.parse('   \n  '), isEmpty);
    });

    test('同组/跨组同名多行合并为多备线（换源列表数据基础）', () {
      const txt = '''
通用频道1,#genre#
CCTV1,http://a/1.m3u8
CCTV4,http://a/4.m3u8
CCTV1,http://b/1.m3u8
CCTV1,http://a/1.m3u8
云南移动,#genre#
CCTV1,http://c/1.m3u8
CCTV4,http://d/4.m3u8
''';
      final groups = LiveService.parse(txt);
      // 频道全表唯一：并入首现组，重复行移除；url 去重保持首现顺序
      expect(groups.map((g) => g.name), ['通用频道1']);
      final cctv1 = groups[0].channels.singleWhere((c) => c.name == 'CCTV1');
      expect(cctv1.urls, ['http://a/1.m3u8', 'http://b/1.m3u8', 'http://c/1.m3u8']);
      expect(
          groups[0].channels.singleWhere((c) => c.name == 'CCTV4').urls,
          ['http://a/4.m3u8', 'http://d/4.m3u8']);
      expect(groups[0].channels.length, 2);
    });

    test('显式嗅探前缀行保留（video:// / webview://，源作者塞网页地址）', () {
      const txt = '''
山东卫视,video://https://v.iqilu.com/live/sdtv/
网页源,webview://http://p.example/live
多线混排,http://a/1.m3u8,video://https://v.iqilu.com/live/x/
杂行被丢,这一行不是URL
rtsp线,rtsp://live.example/s
''';
      final groups = LiveService.parse(txt);
      final chs = groups.single.channels;
      // 前缀原样保留（剥除归播放链，解析层不得吞行——曾致整频道消失）
      expect(chs[0].urls, ['video://https://v.iqilu.com/live/sdtv/']);
      expect(chs[1].urls, ['webview://http://p.example/live']);
      // 与 http 混排多备线
      expect(chs[2].urls, [
        'http://a/1.m3u8',
        'video://https://v.iqilu.com/live/x/',
      ]);
      // 非 URL 行仍被丢弃（白名单语义不变）
      expect(chs.map((c) => c.name), ['山东卫视', '网页源', '多线混排', 'rtsp线']);
    });
  });

  group('LiveService.parseJson', () {
    test('数组 + group 分组', () {
      const json = '''
[
  {"name": "CCTV1", "urls": ["http://a/1.m3u8"], "group": "央视"},
  {"name": "CCTV2", "urls": ["http://a/2.m3u8", "http://b/2.m3u8"], "group": "央视"},
  {"name": "湖南卫视", "urls": ["http://c/hn.flv"]}
]''';
      final groups = LiveService.parse(json);
      expect(groups.map((g) => g.name), ['央视', '默认分组']);
      expect(groups[0].channels.length, 2);
      expect(groups[0].channels[1].urls.length, 2);
      expect(groups[1].channels.single.name, '湖南卫视');
    });

    test('lives 包裹格式', () {
      const json =
          '{"lives": [{"name": "x", "urls": ["http://a/1"]], "group": "g"}]';
      // 上面故意坏 JSON → 空
      expect(LiveService.parse(json), isEmpty);
      final ok = LiveService.parse(
          '{"lives": [{"name": "x", "urls": ["http://a/1"], "group": "g"}]}');
      expect(ok.single.name, 'g');
      expect(ok.single.channels.single.name, 'x');
    });

    test('缺 urls 的条目跳过', () {
      final groups = LiveService.parse(
          '[{"name": "没地址的频道"}, {"name": "ok", "urls": ["http://a/1"]}]');
      expect(groups.single.channels.single.name, 'ok');
    });
  });

  group('LiveService.parse 格式嗅探', () {
    test('JSON 文本自动走 JSON 解析', () {
      final groups = LiveService.parse(
          '[{"name":"x","urls":["http://a/1"],"group":"g"}]');
      expect(groups.single.name, 'g');
    });

    test('txt 文本自动走 txt 解析', () {
      final groups = LiveService.parse('g1,#genre#\nc1,http://a/1');
      expect(groups.single.name, 'g1');
    });

    test('首行即裸频道（全文无分组头）走默认分组兜底且可合并线路', () {
      // 回归：兜底分组曾误用 const 构造（channels 不可变），
      // 同名频道合并 add 即抛 Unsupported operation
      final groups = LiveService.parse(
          'c1,http://a/1\nc1,http://a/2\nc2,http://b/1');
      expect(groups.single.name, '默认分组');
      expect(groups.single.channels.map((c) => c.name), ['c1', 'c2']);
      expect(groups.single.channels.first.urls,
          ['http://a/1', 'http://a/2']);
    });
  });

  group('LiveService.parseM3u（标准 M3U，drpyS lives tv.m3u 实测格式）', () {
    const m3u = '''
#EXTM3U x-tvg-url="https://epg.v1.mk/fy.xml"
#EXTINF:-1 tvg-name="4K测试" tvg-logo="https://a/b.jpg" group-title="4K频道",4K60PSDR-H264-AAC测试
https://cdn.example.com/sdr4k/index.m3u8
#EXTINF:-1,tvg-id="CCTV1" group-title="央视",CCTV-1
http://live.example.com/cctv1.m3u8?cdn=wasusyt
#EXTINF:-1,无分组频道
http://live.example.com/plain.flv
''';

    test('EXTINF 频道名 + group-title 分组', () {
      final groups = LiveService.parse(m3u);
      expect(groups.map((g) => g.name), ['4K频道', '央视', '默认分组']);
      expect(groups[0].channels.single.name, '4K60PSDR-H264-AAC测试');
      expect(groups[0].channels.single.urls,
          ['https://cdn.example.com/sdr4k/index.m3u8']);
      expect(groups[1].channels.single.name, 'CCTV-1');
      // 备线 url 带查询串也完整保留
      expect(groups[1].channels.single.urls.first.endsWith('cdn=wasusyt'), isTrue);
    });

    test('无分组的裸频道归默认分组', () {
      final groups = LiveService.parse(m3u);
      expect(groups[2].name, '默认分组');
      expect(groups[2].channels.single.name, '无分组频道');
    });

    test('显式嗅探前缀行保留（video:// / webview://）+ rtmp 放行', () {
      const m3u = '''
#EXTM3U
#EXTINF:-1,山东卫视
video://https://v.iqilu.com/live/sdtv/
#EXTINF:-1,网页源
webview://http://p.example/live
#EXTINF:-1,FM线
rtmp://live.example/stream
''';
      final groups = LiveService.parse(m3u);
      final chs = groups.single.channels;
      expect(chs[0].urls, ['video://https://v.iqilu.com/live/sdtv/']);
      expect(chs[1].urls, ['webview://http://p.example/live']);
      expect(chs[2].urls, ['rtmp://live.example/stream']);
    });
  });
}
