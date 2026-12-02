/// 番茄听书 CENC 通道 + 听书面契约（2026-12-02，SOURCE-COMPAT
/// #37）：真人演播专辑章节音源是 CENC 加密流，原先 playRaw 回
/// null 被 resolver 兜底成「令牌冒充直链」、宿主最终弹
/// 「暂不支持该链接」。本组钉死四段通道：
/// ① play 产物的 key_hex 收口解析（PlayResolver.keyHexOf）；
/// ② T4PlayResult.keyHex 缺省空、copyWith 不丢；
/// ③ MusicTrack 密钥透传（resolved/asDead/asBroken）与选引擎
///    判据 musicTrackNeedsMpv、加密轨不可收藏；
/// ④ 音色选择账 FanqieToneSelection 按书隔离。
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/fanqie/fanqie_tone_selection.dart';
import 'package:ds_player/services/music/music_core.dart'
    show musicTrackNeedsMpv;
import 'package:ds_player/services/music/music_track.dart';
import 'package:ds_player/services/t4/play_resolver.dart' show PlayResolver;

MusicTrack _track({String url = 'https://cdn.example/ch1.m4a', String keyHex = ''}) {
  return MusicTrack(
    id: musicTrackId(url),
    url: url,
    title: '第1章',
    keyHex: keyHex,
  );
}

void main() {
  group('key_hex 收口解析（PlayResolver.keyHexOf）', () {
    test('下划线键名原样取', () {
      expect(PlayResolver.keyHexOf({'key_hex': 'aabbcc'}), 'aabbcc');
    });

    test('驼峰键名容忍 + 两端空白裁掉', () {
      expect(PlayResolver.keyHexOf({'keyHex': '  ddee  '}), 'ddee');
    });

    test('缺失/非字符串/纯空白一律空串（明文产物）', () {
      expect(PlayResolver.keyHexOf(const {}), '');
      expect(PlayResolver.keyHexOf({'key_hex': 42}), '');
      expect(PlayResolver.keyHexOf({'key_hex': '   '}), '');
    });

    test('下划线优先于驼峰', () {
      expect(
        PlayResolver.keyHexOf({'key_hex': 'aa', 'keyHex': 'bb'}),
        'aa',
      );
    });
  });

  group('T4PlayResult.keyHex', () {
    test('缺省空串；copyWith 透传不丢', () {
      const plain = T4PlayResult(type: PlayType.direct, url: 'https://x/a.m4a');
      expect(plain.keyHex, '');
      const encrypted = T4PlayResult(
        type: PlayType.direct,
        url: 'https://x/a.m4a',
        keyHex: '0123456789abcdef',
      );
      final copied = encrypted.copyWith(url: 'https://x/b.m4a');
      expect(copied.keyHex, '0123456789abcdef');
      expect(copied.url, 'https://x/b.m4a');
    });
  });

  group('MusicTrack 密钥透传与选引擎判据', () {
    test('musicTrackNeedsMpv：带密钥才走 MPV', () {
      expect(musicTrackNeedsMpv(_track()), isFalse);
      expect(musicTrackNeedsMpv(_track(keyHex: 'aa')), isTrue);
    });

    test('resolved() 回填密钥；asDead/asBroken 不丢', () {
      final pending = MusicTrack(
        id: 'p',
        url: 'book1:item1',
        title: '第1章',
        pending: const PendingResolve(url: 'book1:item1'),
      );
      final resolved = pending.resolved(
        url: 'https://cdn.example/ch1.m4a',
        keyHex: 'deadbeef',
      );
      expect(resolved.keyHex, 'deadbeef');
      expect(resolved.asDead.keyHex, 'deadbeef');
      expect(resolved.asBroken.keyHex, 'deadbeef');
    });

    test('加密轨不可收藏、明文轨可收藏（密钥不落盘口径）', () {
      expect(_track(keyHex: 'aa').canFavorite, isFalse);
      expect(_track().canFavorite, isTrue);
    });
  });

  group('FanqieToneSelection 按书隔离', () {
    setUp(FanqieToneSelection.clearAll);

    test('未选过为 null；选后可读；空 id 清除', () {
      expect(FanqieToneSelection.toneIdOf('b1'), isNull);
      FanqieToneSelection.select('b1', 'tone-9');
      expect(FanqieToneSelection.toneIdOf('b1'), 'tone-9');
      FanqieToneSelection.select('b1', '');
      expect(FanqieToneSelection.toneIdOf('b1'), isNull);
    });

    test('按 bookId 隔离，互不串扰', () {
      FanqieToneSelection.select('b1', 't1');
      FanqieToneSelection.select('b2', 't2');
      expect(FanqieToneSelection.toneIdOf('b1'), 't1');
      expect(FanqieToneSelection.toneIdOf('b2'), 't2');
      expect(FanqieToneSelection.toneIdOf('b3'), isNull);
    });
  });
}
