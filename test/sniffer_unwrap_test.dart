import 'package:ds_player/pages/sniff/sniff_runner.dart' show CandidateCollector;
import 'package:ds_player/services/t4/sniffer.dart';
import 'package:flutter_test/flutter_test.dart';

/// 壳解析页剥壳（unwrapShellTargets）行为锁——采王2026 subojiexi 壳实锤：
/// 壳页把 HTML 播放页当 m3u8 喂 hls.js，真实流请求永不发出，嗅探 15s×2
/// 轮零候选；剥壳探测后直载内层播放页即中（2026-10-11 强化）。
void main() {
  test('速播壳实锤形态：?url=<播放页> 剥出目标', () {
    final r = SnifferService.unwrapShellTargets(
        'https://subojiexi.com/play/?url=https://play.xluuss.com/play/azpBpzYd');
    expect(r, ['https://play.xluuss.com/play/azpBpzYd']);
  });

  test('U酷 m3u8 转换器壳（/m3u8/ 路径像媒体但是壳页）剥出 share 页', () {
    // api.ukubf.com/m3u8/?url=<share> 实锤：路径含 /m3u8/ 命中媒体特征，
    // 但实际返回 text/html——入口短路必须让位于剥壳链
    final r = SnifferService.unwrapShellTargets(
        'https://api.ukubf.com/m3u8/?url=https://ukzyvod3.ukubf5.com/share/eKxK89gm2T');
    expect(r, ['https://ukzyvod3.ukubf5.com/share/eKxK89gm2T']);
  });

  test('常见参数名逐一命中（url/v/vid/jx…，大小写不敏感）', () {
    expect(
        SnifferService.unwrapShellTargets('https://jx.com/p?url=https://a.com/v.m3u8'),
        ['https://a.com/v.m3u8']);
    expect(
        SnifferService.unwrapShellTargets('https://jx.com/p?V=https://a.com/v.m3u8'),
        ['https://a.com/v.m3u8']);
    expect(
        SnifferService.unwrapShellTargets('https://jx.com/p?jx=https://a.com/play/1'),
        ['https://a.com/play/1']);
  });

  test('参数值非完整 URL（短 id）不剥', () {
    expect(
        SnifferService.unwrapShellTargets('https://jx.com/p?vid=azpBpzYd'),
        isEmpty);
  });

  test('非壳页参数（无匹配参数名）返回空，嗅探走原页', () {
    expect(
        SnifferService.unwrapShellTargets('https://www.example.com/play/abc'),
        isEmpty);
    expect(
        SnifferService.unwrapShellTargets('https://jx.com/p?token=xyz123'),
        isEmpty);
  });

  test('多目标去重保序', () {
    final r = SnifferService.unwrapShellTargets(
        'https://jx.com/p?url=https://a.com/1&source=https://a.com/1&v=https://b.com/2');
    expect(r, ['https://a.com/1', 'https://b.com/2']);
  });

  test('目标自身带 query 不被误拆（& 后非已知参数名则整体不收）', () {
    // url 的值含 & 时 Uri.queryParameters 按 & 切分——值被截断为
    // https://a.com/p，下一个键 q=1 不在参数名表内不收；截断目标
    // 由探测环节兜底（fail-open 不阻塞嗅探）
    final r = SnifferService.unwrapShellTargets(
        'https://jx.com/p?url=https://a.com/p?id=1&q=2');
    expect(r, ['https://a.com/p?id=1']);
  });

  test('非法 URL 不抛异常', () {
    expect(SnifferService.unwrapShellTargets('::::not-a-url'), isEmpty);
  });

  group('pup-sniffer 优势移植（2026-10-11 三轮强化）', () {
    test('抖音系 tos 流路径 → 最高优先级', () {
      expect(SnifferService.priorityOf('https://v.douyin.com/obj/tos/cntdy/abc123'), 3);
      expect(SnifferService.priorityOf('https://cdn.x.com/video/tos/xyz'), 3);
    });

    test('扩展后缀集（rm/wmv/mpg/m4a）升直链档；后缀后须非路径字符', () {
      expect(SnifferService.priorityOf('https://a.com/v.rm'), 2);
      expect(SnifferService.priorityOf('https://a.com/v.wmv?x=1'), 2);
      expect(SnifferService.priorityOf('https://a.com/v.mpg#t=1'), 2);
      expect(SnifferService.priorityOf('https://a.com/audio.m4a'), 2);
      // .mp4 出现在路径段中间（非文件后缀）不算
      expect(SnifferService.priorityOf('https://a.com/mp4dir/index'), 0);
    });

    test('壳页/网页误配守卫：url=http / v=http / .css / .html 判噪音', () {
      expect(SnifferService.isNoise('https://jx.com/?url=https://a.com/x.m3u8'), isTrue);
      expect(SnifferService.isNoise('https://jx.com/?v=https://a.com/x.mp4'), isTrue);
      expect(SnifferService.isNoise('https://a.com/style.css?v=3'), isTrue);
      expect(SnifferService.isNoise('https://a.com/page.html'), isTrue);
      // 真流不受影响
      expect(
          SnifferService.isNoise(
              'https://cdn.x.com/20261010/abc/2000kb/hls/index.m3u8'),
          isFalse);
    });

    test('CandidateCollector rawPool 收 0 优先级 http URL（去重限量）', () {
      final c = CandidateCollector()
        ..add('https://a.com/api/play/xyzstream001') // 无特征
        ..add('https://a.com/api/play/xyzstream001') // 去重
        ..add('https://b.com/live/stream/123456');
      expect(c.rawPool,
          ['https://a.com/api/play/xyzstream001', 'https://b.com/live/stream/123456']);
      expect(c.candidates, isEmpty);
    });
  });
}
