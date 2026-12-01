import 'package:ds_player/pages/detail/widgets/decoder_mode_sheet.dart';
import 'package:ds_player/plugin/player_kernel/exo_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

/// E1 解码方式切换单测（docs/player/EXO-DECODER-MODE-DESIGN.md §4）：解码器名
/// 硬/软分类真值表 + 面板副标题拼装。
void main() {
  group('isSoftwareDecoderName（解码器名分类）', () {
    test('AOSP c2 软解 → true', () {
      expect(isSoftwareDecoderName('c2.android.avc.decoder'), true);
      expect(isSoftwareDecoderName('c2.android.hevc.decoder'), true);
      expect(isSoftwareDecoderName('C2.android.avc.decoder'), true); // 大小写不敏感
    });

    test('OMX.google 软解 → true', () {
      expect(isSoftwareDecoderName('OMX.google.hevc.decoder'), true);
      expect(isSoftwareDecoderName('omx.google.h264.decoder'), true);
    });

    test('vendor c2 软解变体（.sw 后缀）→ true', () {
      expect(isSoftwareDecoderName('c2.qti.avc.decoder.sw'), true);
      // .inplace 是软解的 in-place 变体，仍为软解
      expect(isSoftwareDecoderName('c2.qti.avc.decoder.sw.inplace'), true);
      expect(isSoftwareDecoderName('c2.mtk.hevc.decoder.sw'), true);
    });

    test('Ffmpeg 扩展渲染器（E2 首帧通道上报名）→ true', () {
      expect(isSoftwareDecoderName('FfmpegVideoRenderer'), true);
      expect(isSoftwareDecoderName('FfmpegAudioRenderer'), true);
    });

    test('厂商硬件解码器 → false', () {
      expect(isSoftwareDecoderName('OMX.hisi.video.decoder.avc'), false);
      expect(isSoftwareDecoderName('OMX.qcom.video.decoder.avc'), false);
      expect(isSoftwareDecoderName('OMX.MTK.VIDEO.DECODER.HEVC'), false);
      expect(isSoftwareDecoderName('c2.qti.avc.decoder'), false); // qti 硬解
    });
  });

  group('decoderSubtitleOf（面板副标题）', () {
    test('未上报 → 待检测', () {
      expect(decoderSubtitleOf('auto', null), contains('待检测'));
    });

    test('auto + 软解实况 → 软解播放中（不明示失败）', () {
      final s = decoderSubtitleOf(
          'auto', const DecoderInfo('c2.android.avc.decoder', true));
      expect(s, contains('自动'));
      expect(s, contains('软解播放中'));
      expect(s, isNot(contains('硬解失败')));
      expect(s, contains('c2.android.avc.decoder'));
    });

    test('hw + 软解实况 → 明示硬解失败回退', () {
      final s = decoderSubtitleOf(
          'hw', const DecoderInfo('c2.android.avc.decoder', true));
      expect(s, contains('硬解优先'));
      expect(s, contains('硬解失败，软解播放中'));
    });

    test('sw 偏好 + 硬解实况 → 硬解播放中', () {
      final s = decoderSubtitleOf(
          'sw', const DecoderInfo('OMX.hisi.video.decoder.avc', false));
      expect(s, contains('软解优先'));
      expect(s, contains('硬解播放中'));
    });
  });
}
