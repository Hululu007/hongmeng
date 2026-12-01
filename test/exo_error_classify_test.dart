import 'package:ds_player/plugin/player_kernel/exo_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

/// D5 Exo 错误分类器单测（docs/player/HARMONY-EXO-COMPAT-DESIGN.md §4.1）：
/// 四类签名取自鸿蒙 4.2 真机日志实锤（失败 A 能力谎报 / 失败 B 真超能力 /
/// Source error / 未知）。
void main() {
  group('classifyExoError', () {
    test('失败 A（能力谎报）：MediaCodecVideoRenderer + format_supported=YES → codec', () {
      const err = 'PlatformException(VideoError, Video player had error '
          'exo: MediaCodecVideoRenderer error, index=0, '
          'format=Format(H264, avc1.64001F, 1920x1080), format_supported=YES)';
      expect(classifyExoError(err), ExoErrorClass.codec);
    });

    test('失败 B（真超能力）：format_supported=NO_EXCEEDS_CAPABILITIES → codec', () {
      const err = 'exo: MediaCodecVideoRenderer error, '
          'format=Format(HEVC, hvc1.1.6.L186), format_supported=NO_EXCEEDS_CAPABILITIES';
      expect(classifyExoError(err), ExoErrorClass.codec);
    });

    test('容器/拉流问题：Source error → source（保留 formatRetry 语义）', () {
      expect(
        classifyExoError(
            'PlatformException(VideoError, Source error on thread "DefaultDispatcher")'),
        ExoErrorClass.source,
      );
      // 匹配大小写不敏感
      expect(classifyExoError('SOURCE ERROR: cannot open'), ExoErrorClass.source);
    });

    test('未知签名 → unknown（维持现状，不改变重试行为）', () {
      expect(classifyExoError('http 403 forbidden'), ExoErrorClass.unknown);
      expect(classifyExoError('tcp connect timeout'), ExoErrorClass.unknown);
      expect(classifyExoError(''), ExoErrorClass.unknown);
    });
  });
}
