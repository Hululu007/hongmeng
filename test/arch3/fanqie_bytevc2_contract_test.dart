/// 番茄短剧 bytevc2 分流契约（官方真解码路线，2026-12-02）：
///
/// 引擎回包的 codec 标记必须被 EpisodeSource 正确解析（顶层主档＋
/// 档位行），且分流判定（dramaSourceNeedsMpv / dramaVariantNeedsMpv）
/// 在「加密 × bytevc2」四象限上与 CENC 通道正交——加密走 lavf 密钥、
/// bytevc2 走 MPV 内嵌解码库、两者同集时 MPV 一肩挑且密钥照传。
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/models/fanqie/episode_source.dart';

void main() {
  group('EpisodeSource codec 标记解析', () {
    test('stream 形态：全 bytevc2 集顶层与档位行都带标', () {
      final source = EpisodeSource.fromResponse({
        'video_url': 'https://cdn.example.com/ep1.mp4',
        'codec': 'bytevc2',
        'key_hex': '',
        'variants': [
          {
            'name': '1080P',
            'url': 'https://cdn.example.com/ep1_1080.mp4',
            'key_hex': '',
            'quality_height': 1080,
            'codec': 'bytevc2',
          },
          {
            'name': '720P',
            'url': 'https://cdn.example.com/ep1_720.mp4',
            'key_hex': '',
            'quality_height': 720,
            'codec': 'bytevc2',
          },
        ],
      });
      expect(source.isBytevc2, isTrue);
      expect(source.codec, 'bytevc2');
      expect(source.isEncrypted, isFalse);
      expect(source.variants, hasLength(2));
      expect(source.variants.every((v) => v.isBytevc2), isTrue);
    });

    test('download 形态：本地缓存地址同样认顶层 codec 标', () {
      final source = EpisodeSource.fromResponse({
        'video_url': '/src/episode.mp4',
        'codec': 'bytevc2',
        'video_info': {
          'data': {
            'video_list': {
              'video_1': {'main_url': '/src/episode.mp4'},
            },
          },
        },
      });
      expect(source.isBytevc2, isTrue);
    });

    test('无 codec 字段的老回包：不是 bytevc2（向后兼容）', () {
      final source = EpisodeSource.fromResponse({
        'video_url': 'https://cdn.example.com/ep2.mp4',
        'key_hex': 'aabbcc',
        'variants': [
          {'name': '720P', 'url': 'https://cdn.example.com/ep2_720.mp4'},
        ],
      });
      expect(source.isBytevc2, isFalse);
      expect(source.codec, '');
      expect(source.variants.single.isBytevc2, isFalse);
      expect(source.variants.single.codec, '');
    });

    test('混合集：主档常规、个别档位 bytevc2 时主档不带标、档位带标', () {
      final source = EpisodeSource.fromResponse({
        'video_url': 'https://cdn.example.com/ep3.mp4',
        'codec': '',
        'variants': [
          {
            'name': '1080P',
            'url': 'https://cdn.example.com/ep3_1080.mp4',
            'codec': 'bytevc2',
          },
          {'name': '720P', 'url': 'https://cdn.example.com/ep3_720.mp4'},
        ],
      });
      expect(source.isBytevc2, isFalse);
      expect(source.variants[0].isBytevc2, isTrue);
      expect(source.variants[1].isBytevc2, isFalse);
    });

    test('withVariant 换档后 codec 跟随目标档（切档分流不丢标）', () {
      final source = EpisodeSource.fromResponse({
        'video_url': 'https://cdn.example.com/ep4.mp4',
        'variants': [
          {
            'name': '1080P',
            'url': 'https://cdn.example.com/ep4_1080.mp4',
            'codec': 'bytevc2',
            'key_hex': 'ddeeff',
          },
        ],
      });
      final switched = source.withVariant(source.variants.first);
      expect(switched.isBytevc2, isTrue);
      expect(switched.isEncrypted, isTrue);
      expect(switched.keyHex, 'ddeeff');
    });
  });

  group('分流判定四象限（加密 × bytevc2 正交）', () {
    EpisodeSource source({String keyHex = '', String codec = ''}) =>
        EpisodeSource(
          url: 'https://cdn.example.com/x.mp4',
          keyHex: keyHex,
          codec: codec,
        );

    test('明文 + 常规编码 → 不强制 MPV', () {
      expect(dramaSourceNeedsMpv(source()), isFalse);
    });

    test('加密 + 常规编码 → MPV（lavf 解密）', () {
      expect(dramaSourceNeedsMpv(source(keyHex: 'aabb')), isTrue);
    });

    test('明文 + bytevc2 → MPV（内嵌解码库）', () {
      expect(dramaSourceNeedsMpv(source(codec: 'bytevc2')), isTrue);
    });

    test('加密 + bytevc2 → MPV 一肩挑，密钥与编码标互不吞', () {
      final s = source(keyHex: 'aabb', codec: 'bytevc2');
      expect(dramaSourceNeedsMpv(s), isTrue);
      expect(s.isEncrypted, isTrue);
      expect(s.isBytevc2, isTrue);
      expect(s.keyHex, 'aabb');
    });

    test('档位版判定同口径', () {
      const plain = EpisodeVariant(name: '720P', url: 'https://x/y.mp4');
      const enc = EpisodeVariant(
        name: '720P',
        url: 'https://x/y.mp4',
        keyHex: 'aabb',
      );
      const bvc2 = EpisodeVariant(
        name: '1080P',
        url: 'https://x/z.mp4',
        codec: 'bytevc2',
      );
      const both = EpisodeVariant(
        name: '1080P',
        url: 'https://x/z.mp4',
        keyHex: 'aabb',
        codec: 'bytevc2',
      );
      expect(dramaVariantNeedsMpv(plain), isFalse);
      expect(dramaVariantNeedsMpv(enc), isTrue);
      expect(dramaVariantNeedsMpv(bvc2), isTrue);
      expect(dramaVariantNeedsMpv(both), isTrue);
    });
  });
}
