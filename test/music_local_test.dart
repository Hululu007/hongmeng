import 'package:ds_player/services/music/music_track.dart';
import 'package:flutter_test/flutter_test.dart';

/// 本地音乐纯函数用例（我的音乐升级 §4.1/§4.4）：
/// 文件名解析、本地轨 isLocal/canFavorite 判定。
void main() {
  group('parseLocalMusicName（升级篇 §4.4 文件名解析）', () {
    test('「歌手 - 歌名.ext」→ (歌名, 歌手)', () {
      expect(parseLocalMusicName('周杰伦 - 晴天.mp3'), ('晴天', '周杰伦'));
    });

    test('首个「 - 」分割，歌名内多余分隔保留', () {
      expect(parseLocalMusicName('A - B - C.mp3'), ('B - C', 'A'));
    });

    test('无分隔 → artist 兜底「本地音乐」', () {
      expect(parseLocalMusicName('晴天.mp3'), ('晴天', '本地音乐'));
    });

    test('下划线/点分隔不做猜测', () {
      expect(parseLocalMusicName('歌手_歌名.mp3'), ('歌手_歌名', '本地音乐'));
      expect(parseLocalMusicName('歌手.歌名.mp3'), ('歌手.歌名', '本地音乐'));
    });

    test('容忍全路径（剥目录与扩展名）', () {
      expect(
        parseLocalMusicName('/storage/emulated/0/dsplayer/music/A - B.flac'),
        ('B', 'A'),
      );
    });

    test('无扩展名与空白清理', () {
      expect(parseLocalMusicName('晴天'), ('晴天', '本地音乐'));
      expect(parseLocalMusicName('  晴天.mp3  '), const ('晴天', '本地音乐'));
      expect(parseLocalMusicName('A  -  B.mp3'), ('B', 'A'));
    });

    test('空名兜底（dot=0 隐藏文件形态不剥扩展名，原样作 title）', () {
      expect(parseLocalMusicName(''), ('未知曲目', '本地音乐'));
      expect(parseLocalMusicName('.mp3'), ('.mp3', '本地音乐'));
    });
  });

  group('本地轨判定（升级篇 §4.1）', () {
    test('file:// → isLocal 恒真、canFavorite 恒假', () {
      final t = MusicTrack(
        id: 'x',
        url: 'file:///storage/emulated/0/dsplayer/music/a.mp3',
        title: 'a',
        audioExt: 'mp3',
      );
      expect(t.isLocal, isTrue);
      expect(t.canFavorite, isFalse);
    });

    test('http 直链可收藏；占位/置灰不可收藏不受影响', () {
      final http = MusicTrack(id: 'x', url: 'http://a/b.mp3', title: 'a');
      expect(http.isLocal, isFalse);
      expect(http.canFavorite, isTrue);

      final pending = MusicTrack(
        id: 'y',
        url: 'http://a/b',
        title: 'b',
        pending: const PendingResolve(url: 'http://a/b'),
      );
      expect(pending.canFavorite, isFalse);
    });
  });
}
