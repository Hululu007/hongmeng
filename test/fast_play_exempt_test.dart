import 'package:ds_player/services/player/fast_play_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// 极速播放的豁免判定（2026-10-17 用户需求）：
/// - 「极速播放开着，m3u8 类视频依旧走原直链地址」；
/// - 「极速播放与智能去广都要主动豁免本地文件（file://）」。
///
/// 判定必须覆盖真实链路里 URL 的多种形态——源直链、fixad 网关编码地址、
/// 源侧 unified-proxy 模板（`type=m3u8`）、本地文件（file:// / 裸绝对路径）、
/// 以及网关把本地文件转出来的 127.0.0.1 `/file` 地址。
void main() {
  group('本地文件豁免（file:// / 裸绝对路径）', () {
    test('file:// 一律豁免（视频/m3u8/音频/任意扩展）', () {
      for (final u in [
        'file:///storage/emulated/0/Movies/a.mp4',
        'file:///storage/emulated/0/a.m3u8',
        'file:///storage/emulated/0/Music/b.flac',
        'file:///storage/emulated/0/no_ext_file',
      ]) {
        expect(FastPlayService.skipReason(u), FastPlaySkip.localFile,
            reason: u);
        expect(FastPlayService.exempt(u), isTrue, reason: u);
      }
    });

    test('裸绝对路径同样豁免（非标准源不给 file:// 头）', () {
      expect(
        FastPlayService.skipReason('/storage/emulated/0/Movies/a.mp4'),
        FastPlaySkip.localFile,
      );
    });

    test('网关 /file 转出的本机 http 地址按回环豁免（不是 http 就照常包）', () {
      const viaGateway =
          'http://127.0.0.1:9978/file/storage/emulated/0/Movies/a.mp4';
      expect(FastPlayService.skipReason(viaGateway), FastPlaySkip.loopback);
    });

    test('本地 m3u8 优先报 localFile（文案更贴近原因）', () {
      expect(
        FastPlayService.skipReason('file:///sdcard/a.m3u8'),
        FastPlaySkip.localFile,
      );
    });
  });

  group('m3u8 / HLS 豁免', () {
    test('直链路径：.m3u8 任意位置都豁免（含 query 前后）', () {
      expect(FastPlayService.exempt('https://cdn.x/a/index.m3u8'), isTrue);
      expect(
        FastPlayService.exempt('https://cdn.x/a/index.m3u8?token=abc'),
        isTrue,
      );
      expect(
        FastPlayService.exempt('https://cdn.x/a/hls.m3u8/path/seg'),
        isTrue,
      );
      // 大小写不敏感
      expect(FastPlayService.exempt('https://cdn.x/A/INDEX.M3U8'), isTrue);
    });

    test('fixad 网关地址：原始清单 URL 编码在 query 里也要豁免', () {
      // applyFixAd 产出：/fixad?url=<encode(原始 m3u8)>&headers=...
      // `.` 与字母不被百分号编码，明文 m3u8 仍在串中
      const fixad =
          'http://127.0.0.1:9978/fixad'
          '?url=https%3A%2F%2Fcdn.x%2Fa.m3u8&headers=%7B%7D';
      expect(FastPlayService.exempt(fixad), isTrue);
    });

    test('源侧 unified-proxy 模板：type=m3u8 提示也豁免', () {
      // applyProxy 产出的代理地址把真实地址编进 base64，路径侧看不出来，
      // 只有模板里的 {type} 提示可判
      const proxy =
          'https://upstream.example/proxy?url=aHR0cHM6Ly9jZG4ueC9h&type=m3u8';
      expect(FastPlayService.exempt(proxy), isTrue);
    });

    test('本地回环地址一律豁免（本机端点再经本机代理零收益）', () {
      for (final u in [
        'http://127.0.0.1:9978/file?p=x.mp4',
        'http://localhost:8080/video.mp4',
        'http://[::1]:9978/x.mp4',
      ]) {
        expect(FastPlayService.exempt(u), isTrue, reason: u);
      }
    });
  });

  group('不该豁免的（普通直链仍走极速播放）', () {
    test('mp4 / flv / ts / 无后缀（非 m3u 关键字）', () {
      for (final u in [
        'https://cdn.x/movie.mp4',
        'https://cdn.x/live.flv?sign=1',
        'https://cdn.x/seg.ts',
        'https://cdn.x/api/play?id=42',
      ]) {
        expect(FastPlayService.exempt(u), isFalse, reason: u);
      }
    });

    test('畸形 URL 不抛：按不豁免处理（照常走代理判定）', () {
      expect(FastPlayService.exempt(''), isFalse);
      expect(FastPlayService.exempt('not a url'), isFalse);
      expect(FastPlayService.exempt('http://'), isFalse);
    });
  });

  group('upstream 补判（自定义代理模板未带 {type}）', () {
    test('改写后的地址看不出 m3u8 时，靠 upstream 豁免', () {
      // 用户自定义模板：只有 url_b64，没有 type 提示
      const rewritten =
          'https://upstream.example/p?u=aHR0cHM6Ly9jZG4ueC9hLm0zdTg';
      const upstream = 'https://cdn.x/a.m3u8';
      expect(FastPlayService.exempt(rewritten), isFalse,
          reason: '本身判不出（base64 里才是清单地址）');
      expect(FastPlayService.exempt(upstream), isTrue);
    });
  });
}
