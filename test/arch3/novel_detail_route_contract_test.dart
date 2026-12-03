/// 小说统一落点契约（2026-12-03 小说误入 DS 详情页修复批）：
/// 用户令「不论什么小说源，点开落番茄小说详情页、点读进番茄
/// 小说阅读器」。本组钉死：① 落点判据纯函数（小说区站点 ∨
/// 条目分类明示小说；听书/漫画/视频不误伤）；② 共享分发
/// openVod 在 DS 详情分发之前先走小说落点；③ 小说详情页站点
/// 形态构造与借道起读（readerConduit）；④ 详情借道自退；
/// ⑤ 历史/书架同落点接线。
library;

import 'dart:io';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/shared/vod_entry.dart';
import 'package:flutter_test/flutter_test.dart';

T4Site site(String key, String name, String category) =>
    T4Site(key: key, name: name, api: '', category: category, sourceType: 'py');

void main() {
  group('小说落点判据 isNovelDetailTarget', () {
    test('小说区站点命中：番茄虚拟站与第三方小说源', () {
      expect(
        isNovelDetailTarget(
          site('fanqie_novel', '番茄小说', '小说'),
          T4Vod(vodId: '1', vodName: '书'),
        ),
        isTrue,
      );
      expect(
        isNovelDetailTarget(
          site('py_novel', '某小说站', '小说'),
          T4Vod(vodId: '2', vodName: '书'),
        ),
        isTrue,
      );
    });

    test('影视站分流小说靠条目分类命中、无标记不命中', () {
      final film = site('py_film', '某影视站', '');
      expect(
        isNovelDetailTarget(
          film,
          T4Vod(vodId: '3', vodName: '书', vodClass: '小说'),
        ),
        isTrue,
      );
      expect(
        isNovelDetailTarget(
          film,
          T4Vod(vodId: '4', vodName: '剧', vodClass: '国产剧'),
        ),
        isFalse,
      );
    });

    test('听书/漫画/视频不误伤', () {
      expect(
        isNovelDetailTarget(
          site('a', '听书站', '听书'),
          T4Vod(vodId: '5', vodName: '书'),
        ),
        isFalse,
      );
      expect(
        isNovelDetailTarget(
          site('c', '漫画站', '漫画'),
          T4Vod(vodId: '6', vodName: '漫'),
        ),
        isFalse,
      );
      expect(
        isNovelDetailTarget(
          site('v', '影视站', '影视'),
          T4Vod(vodId: '7', vodName: '剧'),
        ),
        isFalse,
      );
    });
  });

  group('源码接线', () {
    String read(String path) => File(path).readAsStringSync();

    test('openVod 在 DS 详情分发之前先走小说落点', () {
      final src = read('lib/pages/shared/vod_entry.dart');
      final novelAt = src.indexOf('isNovelDetailTarget(site, vod)');
      final detailAt = src.lastIndexOf('Get.toNamed(\n    Routes.detail,');
      expect(novelAt, greaterThan(0));
      expect(detailAt, greaterThan(novelAt));
      expect(src, contains('FanqieNovelDetailPage.site'));
      expect(src, contains('FanqieSites.novelKey'));
    });

    test('小说详情页：站点形态构造＋借道起读＋站点换源', () {
      final src = read('lib/pages/fanqie/fanqie_novel_detail_page.dart');
      expect(src, contains('FanqieNovelDetailPage.site'));
      expect(src, contains('readerConduit: true'));
      expect(src, contains('_loadSite'));
      expect(src, contains('showZoneSourceSheet'));
    });

    test('详情借道：DetailArgs 加 readerConduit、借道页自退', () {
      final src = read('lib/pages/detail/detail_controller.dart');
      expect(src, contains('final bool readerConduit;'));
      expect(src, contains('_readerConduitExit'));
      expect(src, contains('_readerConduit = args.readerConduit'));
    });

    test('历史与书架同落点', () {
      expect(
        read('lib/pages/history/history_page.dart'),
        contains('openNovelDetailPage'),
      );
      expect(
        read('lib/pages/shelf/shelf_page.dart'),
        contains('openNovelDetailPage'),
      );
    });
  });
}
