import 'package:ds_player/services/music/music_favorite_service.dart';
import 'package:ds_player/services/music/music_track.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import 'helpers/test_env.dart';

/// 「我的音乐」收藏服务（docs/music/MUSIC-PLAYER-DESIGN.md §五/§六）：
/// 增删查 / url md5 天然去重 / addedAt 倒序 / headers 完整保留 /
/// 失效标记不自动删除
MusicTrack _track(String url, {String? title}) => MusicTrack(
      id: musicTrackId(url),
      url: url,
      title: title ?? 't',
      headers: const {'Referer': 'http://a.com/', 'User-Agent': 'DsPlayer/1'},
      audioExt: 'mp3',
    );

void main() {
  setUpAll(initTestEnv);

  setUp(() async {
    await resetBoxes(['musicFav']);
    if (Get.isRegistered<MusicFavoriteService>()) {
      Get.delete<MusicFavoriteService>(force: true);
    }
    Get.put(MusicFavoriteService());
  });

  test('增查：收藏后 isFav/listable，headers 完整保留', () async {
    final svc = MusicFavoriteService.to;
    final t = _track('http://a.com/x.mp3?sign=1');
    expect(await svc.add(t), isTrue);
    expect(svc.isFav(t.url), isTrue);
    expect(svc.favorites.length, 1);
    // 防盗链 headers 随收藏保留（§六-4：收藏后离线重播不失效）
    expect(svc.favorites.first.headers['Referer'], 'http://a.com/');
    expect(svc.favorites.first.headers['User-Agent'], 'DsPlayer/1');
  });

  test('去重：同 url（同 md5）重复收藏不写入', () async {
    final svc = MusicFavoriteService.to;
    expect(await svc.add(_track('http://a.com/x.mp3')), isTrue);
    expect(await svc.add(_track('http://a.com/x.mp3')), isFalse);
    expect(svc.favorites.length, 1);
    // query 不同 = 不同直链 = 不同键
    expect(await svc.add(_track('http://a.com/x.mp3?sign=2')), isTrue);
    expect(svc.favorites.length, 2);
  });

  test('toggle 返回点亮态', () async {
    final svc = MusicFavoriteService.to;
    final t = _track('http://a.com/y.flac');
    expect(await svc.toggle(t), isTrue); // 收藏
    expect(await svc.toggle(t), isFalse); // 取消
    expect(svc.isFav(t.url), isFalse);
    expect(svc.favorites, isEmpty);
  });

  test('addedAt 倒序展示（新收藏在前）', () async {
    final svc = MusicFavoriteService.to;
    final t1 = _track('http://a.com/1.mp3');
    expect(await svc.add(t1), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final t2 = _track('http://a.com/2.mp3');
    expect(await svc.add(t2), isTrue);
    expect(svc.favorites.first.url, t2.url);
  });

  test('removeById / removeByUrl / clear', () async {
    final svc = MusicFavoriteService.to;
    final t = _track('http://a.com/z.mp3');
    svc.add(t);
    expect(await svc.removeByUrl('http://a.com/nono.mp3'), isFalse);
    expect(await svc.removeByUrl(t.url), isTrue);
    expect(svc.favorites, isEmpty);
    await svc.add(_track('http://a.com/a.mp3'));
    await svc.clear();
    expect(svc.favorites, isEmpty);
  });

  test('markBroken 置灰标记：保留条目不自动删除', () async {
    final svc = MusicFavoriteService.to;
    final t = _track('http://a.com/dead.mp3');
    await svc.add(t);
    await svc.markBroken(t.id);
    expect(svc.favorites.length, 1);
    expect(svc.favorites.first.broken, isTrue);
    // 二次标记幂等
    await svc.markBroken(t.id);
    expect(svc.favorites.length, 1);
  });

  test('搜索：标题/源名模糊匹配', () async {
    final svc = MusicFavoriteService.to;
    await svc.add(_track('http://a.com/1.mp3', title: '两只老虎'));
    await svc.add(_track('http://a.com/2.mp3', title: '小星星'));
    expect(svc.search('老虎').length, 1);
    expect(svc.search('').length, 2);
    expect(svc.search('不存在的歌'), isEmpty);
  });

  test('导出导入往返', () async {
    final svc = MusicFavoriteService.to;
    await svc.add(_track('http://a.com/e1.mp3'));
    await svc.add(_track('http://a.com/e2.flac'));
    final json = svc.exportJson();
    await svc.clear();
    final count = await svc.importJson(json);
    expect(count, 2);
    expect(svc.favorites.length, 2);
  });
}
