// 多源合映 aisub 批契约测试（音频旁路组）：
// ffmpeg 参数表钉死关键项（只解音频/16kHz 单声道/s16le 裸流/
// 直播重连三件套/输入端 -ss/请求头块）→ 头块拼装（空键值跳过、
// CRLF 分行）。
// 本机 Flutter 版本与仓库钉版不合且离线拉不到依赖，analyze/test
// 未在本机真跑——按全线纪律写契约待 CI（见报告未验清单）。
import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/aisub/aisub_audio_tap.dart';

void main() {
  group('ffmpeg 旁路参数', () {
    test('点播基线：只解音频 → 16kHz 单声道 s16le 走 stdout', () {
      final args = buildFfmpegTapArgs(url: 'https://x/v.m3u8', headers: {});
      expect(args, containsAllInOrder(['-i', 'https://x/v.m3u8']));
      expect(args, containsAllInOrder(['-vn', '-ac', '1', '-ar', '16000']));
      expect(args.last, 'pipe:1');
      expect(args[args.length - 2], 's16le');
      expect(args, isNot(contains('-reconnect')));
      expect(args, isNot(contains('-ss')));
      expect(args, isNot(contains('-headers')));
    });

    test('直播：断流重连三件套在 -i 之前', () {
      final args = buildFfmpegTapArgs(
        url: 'https://x/live.m3u8',
        headers: {},
        live: true,
      );
      expect(args, containsAllInOrder(['-reconnect', '1']));
      expect(args, containsAllInOrder(['-reconnect_streamed', '1']));
      expect(args, containsAllInOrder(['-reconnect_delay_max', '5']));
      expect(args.indexOf('-reconnect'), lessThan(args.indexOf('-i')));
    });

    test('Seek 起点走输入端 -ss（在 -i 之前、秒三位小数）', () {
      final args = buildFfmpegTapArgs(
        url: 'https://x/v.mp4',
        headers: {},
        startAt: const Duration(seconds: 90, milliseconds: 500),
      );
      expect(args, containsAllInOrder(['-ss', '90.500', '-i']));
    });

    test('请求头块随 -headers 传入（UA/Referer 不丢）', () {
      final args = buildFfmpegTapArgs(
        url: 'https://x/v.mp4',
        headers: {'User-Agent': 'UA1', 'Referer': 'https://r/'},
      );
      final i = args.indexOf('-headers');
      expect(i, greaterThanOrEqualTo(0));
      expect(args[i + 1], 'User-Agent: UA1\r\nReferer: https://r/\r\n');
      expect(i, lessThan(args.indexOf('-i')));
    });
  });

  group('头块拼装', () {
    test('空键/空值跳过、首尾空白裁剪', () {
      expect(
        buildFfmpegHeaderBlock({' A ': ' 1 ', '': 'x', 'B': ' '}),
        'A: 1\r\n',
      );
      expect(buildFfmpegHeaderBlock({}), '');
    });
  });
}
