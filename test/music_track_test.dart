import 'package:ds_player/services/music/music_track.dart';
import 'package:flutter_test/flutter_test.dart';

/// 音频后缀白名单判定与 md5 去重键（docs/music/MUSIC-PLAYER-DESIGN.md §五/§六）
void main() {
  group('musicAudioExtOf（后缀白名单判定）', () {
    test('常用音频后缀命中并返回小写后缀', () {
      expect(musicAudioExtOf('http://a.com/x/01.MP3'), 'mp3');
      expect(musicAudioExtOf('http://a.com/x/ song.FLAC'), 'flac');
      expect(musicAudioExtOf('http://a.com/x.m4a'), 'm4a');
      expect(musicAudioExtOf('http://a.com/x.aac'), 'aac');
      expect(musicAudioExtOf('http://a.com/x.wav'), 'wav');
      expect(musicAudioExtOf('http://a.com/x.ogg'), 'ogg');
      expect(musicAudioExtOf('http://a.com/x.opus'), 'opus');
      expect(musicAudioExtOf('http://a.com/x.wma'), 'wma');
    });

    test('剥 query 与 hash（防盗链签名参数不影响判定）', () {
      expect(musicAudioExtOf('http://a.com/x.mp3?sign=abc&expires=1'), 'mp3');
      expect(musicAudioExtOf('http://a.com/x.flac#fragment'), 'flac');
      expect(musicAudioExtOf('http://a.com/x.m4a?from=list&t=3'), 'm4a');
    });

    test('大小写不敏感（剥 query 后小写比较）', () {
      expect(musicAudioExtOf('http://a.com/X.Mp3?A=1'), 'mp3');
    });

    test('裸 .mp4 不在白名单（视频源误分流防线）', () {
      // mp4(a) 按 m4a 容器语义理解：裸 mp4 交内核 isAudioTrack 兜底
      expect(musicAudioExtOf('http://a.com/video.mp4'), isNull);
      expect(musicAudioExtOf('http://a.com/video.mp4?sign=x'), isNull);
    });

    test('视频/嗅探类后缀不命中', () {
      expect(musicAudioExtOf('http://a.com/x.m3u8'), isNull);
      expect(musicAudioExtOf('http://a.com/x.ts'), isNull);
      expect(musicAudioExtOf('http://a.com/x.flv'), isNull);
      expect(musicAudioExtOf('http://a.com/x.html'), isNull);
      expect(musicAudioExtOf('http://a.com/x.php?id=1'), isNull);
    });

    test('边界：空/无后缀/纯后缀/尾点', () {
      expect(musicAudioExtOf(''), isNull);
      expect(musicAudioExtOf('   '), isNull);
      expect(musicAudioExtOf('http://a.com/noext'), isNull);
      expect(musicAudioExtOf('http://a.com/x.'), isNull);
      expect(musicAudioExtOf('push://xxxx'), isNull);
    });

    test('路径带中文/空格仍可判定', () {
      expect(musicAudioExtOf('http://a.com/儿歌/两只老虎.mp3'), 'mp3');
    });
  });

  group('musicTrackId（url md5 去重键）', () {
    test('同 url 恒等同键，不同 url 不同键', () {
      final a = musicTrackId('http://a.com/x.mp3');
      final b = musicTrackId('http://a.com/x.mp3');
      final c = musicTrackId('http://a.com/y.mp3');
      expect(a, b);
      expect(a, isNot(c));
      expect(a.length, 32); // md5 hex 长度
    });

    test('query 差异 = 不同直链 = 不同键（签名过期链接各自去重）', () {
      final a = musicTrackId('http://a.com/x.mp3?sign=1');
      final b = musicTrackId('http://a.com/x.mp3?sign=2');
      expect(a, isNot(b));
    });
  });

  group('MusicTrack 状态机', () {
    MusicTrack placeholder() => MusicTrack(
          id: 'k',
          url: 'http://a.com/ep1',
          title: '第一首',
          artist: '儿歌合集 · 儿歌源',
          cover: 'http://a.com/pic.jpg',
          siteKey: 's',
          siteName: '儿歌源',
          siteApi: 'http://api',
          resolveUrl: 'http://a.com/ep1',
          pending: const PendingResolve(url: 'http://a.com/ep1'),
        );

    test('占位轨道不可收藏，resolved 回填后可收藏', () {
      final p = placeholder();
      expect(p.isResolved, isFalse);
      expect(p.canFavorite, isFalse);
      final r = p.resolved(url: 'http://cdn.com/1.mp3', audioExt: 'mp3');
      expect(r.isResolved, isTrue);
      expect(r.canFavorite, isTrue);
      expect(r.url, 'http://cdn.com/1.mp3');
      expect(r.title, p.title); // 元数据回填保留
      expect(r.audioExt, 'mp3');
    });

    test('dead/broken 置灰后不可收藏', () {
      final r = placeholder().resolved(url: 'http://cdn.com/1.mp3');
      expect(r.asDead.canFavorite, isFalse);
      expect(r.asBroken.dead, isFalse);
      expect(r.asBroken.broken, isTrue);
    });

    test('JSON 序列化往返：headers/字段完整保留', () {
      final t = placeholder()
          .resolved(
            url: 'http://cdn.com/1.mp3',
            headers: {'Referer': 'http://a.com/', 'User-Agent': 'X/1.0'},
            audioExt: 'mp3',
            durationMs: 206000,
          )
          .asBroken;
      final back = MusicTrack.fromJson(t.toJson());
      expect(back.id, t.id);
      expect(back.url, t.url);
      expect(back.headers, t.headers); // 防盗链 headers 保留（§六-4）
      expect(back.title, t.title);
      expect(back.artist, t.artist);
      expect(back.durationMs, 206000);
      expect(back.audioExt, 'mp3');
      expect(back.broken, isTrue);
      expect(back.siteName, '儿歌源');
      expect(back.episodeIndex, isNull);
      expect(back.pending, isNull);
    });

    test('fromJson 容忍缺字段', () {
      final back = MusicTrack.fromJson({'url': 'http://a.com/x.mp3'});
      expect(back.url, 'http://a.com/x.mp3');
      expect(back.title, '');
      expect(back.headers, isEmpty);
      expect(back.broken, isFalse);
    });

    test('sourceType 随 resolved/asDead/asBroken 副本保留（引擎类源解析通道依据）', () {
      final p = MusicTrack(
        id: 'k',
        url: 'http://a.com/ep1',
        title: '第一首',
        siteKey: 's',
        siteApi: 'http://api',
        sourceType: 'py-online',
        resolveUrl: 'http://a.com/ep1',
        lineName: '默认线路',
        mergeVodId: 'vod9',
        pending: const PendingResolve(url: 'http://a.com/ep1'),
      );
      // resolved：懒解析重建 T4Site 必须带回 sourceType，丢了把 py 源解析
      // 打到 HTTP 直连必败 → 整队跳歌（2026-10-08）
      final r = p.resolved(url: 'http://cdn.com/1.mp3', audioExt: 'mp3');
      expect(r.sourceType, 'py-online');
      // 解析素材同样随副本保留（直链失效仍有再解析凭据）
      expect(r.resolveUrl, 'http://a.com/ep1');
      expect(r.lineName, '默认线路');
      expect(r.mergeVodId, 'vod9');
      expect(p.asDead.sourceType, 'py-online');
      expect(r.asBroken.sourceType, 'py-online');
    });

    test('sourceType 缺省为 null（t4 源不携带，重建时兜底 t4）', () {
      final t = track0();
      expect(t.sourceType, isNull);
      expect(t.resolved(url: 'http://cdn.com/x.mp3').sourceType, isNull);
    });
  });
}

MusicTrack track0() => MusicTrack(id: 'k0', url: 'http://a.com/0', title: '零');
