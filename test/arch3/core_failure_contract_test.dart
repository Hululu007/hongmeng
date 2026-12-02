import 'package:ds_player/plugin/player_kernel/kernel_id.dart';
import 'package:ds_player/services/diag/degrade_policy.dart';
import 'package:flutter_test/flutter_test.dart';

/// 内核失败分类契约（2026-12-02 火蚁口径对齐批3）：
/// - 判定顺序定死：格式不支持 → 解码 → 网络 → 其他
/// - 「格式不支持」与 codec 同现时先判格式；解码文案带 http 字样
///   （流地址）不误判网络
/// - 换核提示文案写明原核→新核（回退不许无声）
void main() {
  group('classifyCoreFailure', () {
    test('格式优先于解码', () {
      expect(
        classifyCoreFailure('unsupported format: codec mp4a'),
        CoreFailureKind.formatUnsupported,
      );
      expect(
        classifyCoreFailure('Invalid data found when processing input'),
        CoreFailureKind.formatUnsupported,
      );
      expect(
        classifyCoreFailure('moov atom not found'),
        CoreFailureKind.formatUnsupported,
      );
    });

    test('解码优先于网络', () {
      expect(
        classifyCoreFailure('decoder_init_failed for http stream'),
        CoreFailureKind.decode,
      );
      expect(classifyCoreFailure('MediaCodec 渲染失败'), CoreFailureKind.decode);
      expect(
        classifyCoreFailure('no decoder for hevc'),
        CoreFailureKind.decode,
      );
    });

    test('网络与其他', () {
      expect(
        classifyCoreFailure('connection reset by peer'),
        CoreFailureKind.network,
      );
      expect(classifyCoreFailure('请求超时 timeout'), CoreFailureKind.network);
      expect(
        classifyCoreFailure('something unclassified'),
        CoreFailureKind.other,
      );
    });

    test('结构化错误码参与匹配', () {
      expect(
        classifyCoreFailure(
          'playback error',
          code: 'ERROR_CODE_DECODER_INIT_FAILED',
        ),
        CoreFailureKind.decode,
      );
      expect(
        classifyCoreFailure('playback error', code: 'ERROR_CODE_IO_NETWORK'),
        CoreFailureKind.network,
      );
    });
  });

  test('换核提示文案', () {
    final text = coreFallbackNoticeText(KernelId.mpv, KernelId.exo);
    expect(text, contains('MPV'));
    expect(text, contains('已自动切换到'));
    expect(text, contains('继续播放'));
  });
}
