import 'package:ds_player/services/music/music_radar_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// 音乐雷达过滤纯函数用例（我的音乐升级 §9.3/§9.4/§9.8）：
/// 加密后缀判定、收录二次保险口径、预设分组命名。
void main() {
  group('isEncryptedAudioExt（§9.4 加密格式只计数不收录）', () {
    test('QQ音乐/酷狗/网易云加密后缀命中', () {
      expect(isEncryptedAudioExt('/a/song.mflac'), isTrue);
      expect(isEncryptedAudioExt('/a/song.MGG'), isTrue);
      expect(isEncryptedAudioExt('/a/song.kgma'), isTrue);
      expect(isEncryptedAudioExt('/a/song.ncm'), isTrue);
      expect(isEncryptedAudioExt('/a/song.mogg'), isTrue);
    });

    test('qmc 数字系列（.qmc0/.qmc3/.qmcflac）命中', () {
      expect(isEncryptedAudioExt('/a/song.qmc0'), isTrue);
      expect(isEncryptedAudioExt('/a/song.qmc3'), isTrue);
      expect(isEncryptedAudioExt('/a/song.qmcflac'), isTrue);
    });

    test('明文音频不命中', () {
      expect(isEncryptedAudioExt('/a/song.mp3'), isFalse);
      expect(isEncryptedAudioExt('/a/song.flac'), isFalse);
      expect(isEncryptedAudioExt('/a/song.m4a'), isFalse);
      expect(isEncryptedAudioExt('/a/song'), isFalse);
    });
  });

  group('radarAccepts（§9.4 收录二次保险：白名单 + 时长≥30s + 大小≥300KB）', () {
    test('MediaStore 路径口径（时长/大小双门槛）', () {
      expect(
        radarAccepts(path: '/a/s.mp3', durationMs: 30000, sizeBytes: 307200),
        isTrue,
      );
      expect(
        radarAccepts(path: '/a/s.mp3', durationMs: 29999, sizeBytes: 307200),
        isFalse,
      );
      expect(
        radarAccepts(path: '/a/s.mp3', durationMs: 60000, sizeBytes: 307199),
        isFalse,
      );
    });

    test('铃声/提示音/截断缓存被滤', () {
      expect(
        radarAccepts(path: '/a/ding.mp3', durationMs: 2000, sizeBytes: 40000),
        isFalse,
      );
    });

    test('白名单外后缀不收录（浅扫口径，path 缺省跳过白名单判定）', () {
      expect(
        radarAccepts(path: '/a/s.txt', durationMs: 60000, sizeBytes: 999999),
        isFalse,
      );
      expect(radarAccepts(durationMs: 60000, sizeBytes: 999999), isTrue);
    });

    test('浅扫口径：时长未知（缺省 null）跳过时长门槛，只按大小过滤', () {
      // MediaStore 漏登记文件无元数据（升级篇 §9.2B 浅扫兜底的存在意义）
      expect(radarAccepts(path: '/a/s.mp3', sizeBytes: 307200), isTrue);
      expect(radarAccepts(path: '/a/s.mp3', sizeBytes: 307199), isFalse);
    });
  });

  group('radarGroupLabel（§9.3 分组命名：命中预设用显示名，否则用目录名）', () {
    test('命中预设表（精确目录与子目录）', () {
      expect(radarGroupLabel('/storage/emulated/0/Music'), '系统音乐');
      expect(radarGroupLabel('/storage/emulated/0/netease/cloudmusic/Music'),
          '网易云音乐');
    });

    test('未命中 → 目录名兜底', () {
      expect(radarGroupLabel('/storage/emulated/0/myfav'), 'myfav');
      expect(radarGroupLabel('/sdcard/ringtones'), 'ringtones');
    });
  });

  group('radarCleanMeta（MediaStore 元数据清洗）', () {
    test('未知艺术家哨兵 → null 落文件名解析兜底', () {
      expect(radarCleanMeta('<unknown>'), isNull);
      expect(radarCleanMeta('未知艺术家'), isNull);
      expect(radarCleanMeta(''), isNull);
      expect(radarCleanMeta(null), isNull);
      expect(radarCleanMeta(' 陈奕迅 '), '陈奕迅');
    });
  });
}
