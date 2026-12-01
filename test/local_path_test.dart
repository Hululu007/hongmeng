import 'package:ds_player/services/music/music_track.dart';
import 'package:ds_player/utils/local_path.dart';
import 'package:flutter_test/flutter_test.dart';

/// 本地文件裸路径自适应（非标准源兼容层）：判定与归一化工具 +
/// MusicTrack.isLocal 接入（视频 exo / 图片 gatewayUrlOf / 文本预览
/// 同一工具，纯函数语义以此为准）
void main() {
  group('isLocalBarePath（裸路径形态判定，零 IO）', () {
    test('sdcard 绝对路径命中', () {
      expect(isLocalBarePath('/storage/emulated/0/Music/x.mp3'), isTrue);
      expect(isLocalBarePath('/sdcard/x.mp4'), isTrue);
      expect(isLocalBarePath('/中文 目录/图 片.jpg'), isTrue);
    });

    test('协议相对与带 scheme 的一律不命中', () {
      expect(isLocalBarePath('//cdn.example/x.m3u8'), isFalse);
      expect(isLocalBarePath('http://a.com/x.mp4'), isFalse);
      expect(isLocalBarePath('https://a.com/x'), isFalse);
      expect(isLocalBarePath('file:///storage/x.mp3'), isFalse);
      expect(isLocalBarePath('music://file:///x.mp3'), isFalse);
    });

    test('相对路径与空串不命中', () {
      expect(isLocalBarePath('a/b.mp3'), isFalse);
      expect(isLocalBarePath(''), isFalse);
    });
  });

  group('isLocalFileRef / ensureFileScheme / localFilePathOf', () {
    test('isLocalFileRef：file:// 与裸路径同权，网络 URL 排除', () {
      expect(isLocalFileRef('file:///storage/x.mp3'), isTrue);
      expect(isLocalFileRef('/storage/x.mp3'), isTrue);
      expect(isLocalFileRef('http://a.com/x.mp3'), isFalse);
    });

    test('ensureFileScheme：裸路径补头且幂等', () {
      expect(ensureFileScheme('/storage/x.mp3'), 'file:///storage/x.mp3');
      expect(ensureFileScheme('file:///storage/x.mp3'),
          'file:///storage/x.mp3');
      expect(ensureFileScheme('http://a.com/x.mp4'), 'http://a.com/x.mp4');
    });

    test('localFilePathOf：file:// 剥头不解码、裸路径原样、其余 null', () {
      // 含裸 % 的文件名不被误解码（与源侧裸拼形态往返闭合）
      expect(localFilePathOf('file:///sd/a%50b.pdf'), '/sd/a%50b.pdf');
      expect(localFilePathOf('/sd/晴天.mp3'), '/sd/晴天.mp3');
      expect(localFilePathOf('http://a.com/x.jpg'), isNull);
    });
  });

  group('MusicTrack.isLocal 接入（裸路径即本地轨）', () {
    MusicTrack track(String url) =>
        MusicTrack(id: 't1', url: url, title: 't');

    test('file:// 与裸路径均判本地，在线 URL 判在线', () {
      expect(track('file:///storage/a.mp3').isLocal, isTrue);
      expect(track('/storage/a.mp3').isLocal, isTrue);
      expect(track('http://cdn.example/a.mp3').isLocal, isFalse);
    });

    test('canFavorite 随 isLocal 联动（裸路径本地轨不可收藏）', () {
      expect(track('/storage/a.mp3').canFavorite, isFalse);
      expect(track('http://cdn.example/a.mp3').canFavorite, isTrue);
    });
  });
}
