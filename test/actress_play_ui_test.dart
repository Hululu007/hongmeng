import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/actress/actress_library_db.dart';
import 'package:ds_player/services/actress/actress_online_service.dart';
import 'package:ds_player/services/actress/javdb_web_client.dart';
import 'package:ds_player/services/t4/t4_client.dart';

/// 演员库播放/UI 修复批契约测试（REPORT_ACTRESS_PLAY_UI）：
/// 验活三档判定、收线改判、取数链超时收口、头像有效性。
/// 全部离线：探针判定是纯函数，超时组用挂起假客户端＋可注入
/// 的短超时，不碰真网络。

class _HangingClient extends T4Client {
  _HangingClient(super.site);

  @override
  Future<T4Page> search(String keyword, {int pg = 1}) =>
      Completer<T4Page>().future;

  @override
  Future<T4Vod?> detail(String vodId) => Completer<T4Vod?>().future;
}

void main() {
  group('actressProbeVerdict 三档判定', () {
    const m3u8 = 'https://v.example.com/abc/abc.m3u8';
    const manifest = '#EXTM3U\n#EXT-X-VERSION:3\n';
    const html = '<!DOCTYPE html><html><body>拦截</body></html>';

    test('m3u8 200 且清单头 → 活', () {
      expect(
        actressProbeVerdict(statusCode: 200, url: m3u8, headText: manifest),
        isTrue,
      );
    });

    test('m3u8 206 且清单头 → 活', () {
      expect(
        actressProbeVerdict(statusCode: 206, url: m3u8, headText: manifest),
        isTrue,
      );
    });

    test('404/410 → 死（确证死亡）', () {
      expect(actressProbeVerdict(statusCode: 404, url: m3u8), isFalse);
      expect(actressProbeVerdict(statusCode: 410, url: m3u8), isFalse);
    });

    test('2xx 回 HTML 拦截页 → 死', () {
      expect(
        actressProbeVerdict(statusCode: 200, url: m3u8, headText: html),
        isFalse,
      );
      expect(
        actressProbeVerdict(
          statusCode: 200,
          url: 'https://cdn.example.com/v.mp4',
          contentType: 'text/html; charset=utf-8',
        ),
        isFalse,
      );
    });

    test('封锁类状态 401/403/451/5xx → 验不出（不许探针定死刑）', () {
      for (final code in [401, 403, 451, 500, 502, 503]) {
        expect(
          actressProbeVerdict(statusCode: code, url: m3u8),
          isNull,
          reason: 'statusCode=$code',
        );
      }
    });

    test('NACT-147 形态：m3u8 被 403 封锁时判验不出、可进播放实试', () {
      expect(
        actressProbeVerdict(
          statusCode: 403,
          url: 'https://v.hersav.me/60056215a41c327744337ac0d1edc7aa/'
              '60056215a41c327744337ac0d1edc7aa.m3u8',
        ),
        isNull,
      );
    });

    test('直链文件：206 活、200 非 HTML 活', () {
      const file = 'https://cdn.example.com/movie.mp4';
      expect(actressProbeVerdict(statusCode: 206, url: file), isTrue);
      expect(actressProbeVerdict(statusCode: 200, url: file), isTrue);
    });

    test('m3u8 首块既非清单也非 HTML → 验不出（不误杀）', () {
      expect(
        actressProbeVerdict(statusCode: 200, url: m3u8, headText: 'garbage'),
        isNull,
      );
    });
  });

  group('收线改判：网页播放集不当直链', () {
    test('actressEpisodeIsWebPage 判定', () {
      expect(
        actressEpisodeIsWebPage('网页播放', 'https://missav.example/v/abc-1'),
        isTrue,
      );
      expect(
        actressEpisodeIsWebPage('正片', 'https://missav.example/v/abc-1'),
        isTrue,
      );
      expect(
        actressEpisodeIsWebPage('正片', 'https://missav.example/watch.html'),
        isTrue,
      );
      expect(
        actressEpisodeIsWebPage(
          '正片',
          'https://cdn.example.com/v/abc/index.m3u8',
        ),
        isFalse,
      );
      expect(
        actressEpisodeIsWebPage('正片', 'https://cdn.example.com/a/b.mp4'),
        isFalse,
      );
      expect(actressEpisodeIsWebPage('正片', 'abc-123-internal'), isFalse);
    });

    test('parseActressT4Play：网页播放集打 webPage 标记、isDirect 为假', () {
      final vod = T4Vod(
        vodId: 'x1',
        vodName: 'ABC-123 测试',
        playFrom: 'MissAV',
        playUrl: '网页播放\$https://missav.example/v/abc-123'
            '#正片\$https://cdn.example.com/abc/index.m3u8',
      );
      final play = parseActressT4Play(vod, 'MissAV');
      expect(play.lines, hasLength(2));
      final web = play.lines.firstWhere((l) => l.label == '网页播放');
      expect(web.webPage, isTrue);
      expect(web.isDirect, isFalse, reason: '网页地址不许当直链进播放器');
      final direct = play.lines.firstWhere((l) => l.label == '正片');
      expect(direct.webPage, isFalse);
      expect(direct.isDirect, isTrue);
    });
  });

  group('取数链超时收口', () {
    final site = T4Site(key: 'hang', name: '挂起站', api: 'https://x.example');

    ActressOnlineService hangingService() => ActressOnlineService(
      clientFactory: (_) => _HangingClient(site),
      javdb: JavdbWebClient(fetch: (_) => Completer<String>().future),
      siteTimeout: const Duration(milliseconds: 120),
      chainBudget: const Duration(milliseconds: 400),
    );

    test('fetchByCode：一站挂死不拖住整链，预算内回空结果', () async {
      final sw = Stopwatch()..start();
      final bundle = await hangingService().fetchByCode(
        'ABC-123',
        sites: [site],
      );
      sw.stop();
      expect(bundle.found, isFalse);
      expect(sw.elapsed, lessThan(const Duration(seconds: 5)));
    });

    test('fetchSiteDetail：详情挂死在单站超时内回 null', () async {
      final sw = Stopwatch()..start();
      final bundle = await hangingService().fetchSiteDetail(site, 'v1');
      sw.stop();
      expect(bundle, isNull);
      expect(sw.elapsed, lessThan(const Duration(seconds: 5)));
    });
  });

  group('头像有效性与名单取行', () {
    test('actressAvatarLooksValid：裸域名根判无效、图片形态判有效', () {
      expect(actressAvatarLooksValid('https://v.hersav.me/'), isFalse);
      expect(actressAvatarLooksValid('https://v.hersav.me'), isFalse);
      expect(actressAvatarLooksValid(''), isFalse);
      expect(actressAvatarLooksValid('not-a-url'), isFalse);
      expect(
        actressAvatarLooksValid('https://img.example.com/actors/123.jpg'),
        isTrue,
      );
      expect(actressAvatarLooksValid('http://img.example.com/a'), isTrue);
    });

    test('actressRoster：映射层滤掉裸根头像、保留有效头像', () async {
      ActressQueryFn fakeQ = (sql, [args]) async {
        if (sql.contains('FROM actresses a')) {
          return [
            {'name': '甲', 'avatar': 'https://v.hersav.me/', 'works': 10},
            {
              'name': '乙',
              'avatar': 'https://img.example.com/b.jpg',
              'works': 5,
            },
          ];
        }
        return const [];
      };
      final roster = await actressRoster(fakeQ);
      expect(roster, hasLength(2));
      expect(roster[0].avatar, isEmpty, reason: '裸根坏行不许占位出画');
      expect(roster[1].avatar, 'https://img.example.com/b.jpg');
    });

    test('javdbParseActorAvatarHtml：avatar 图与 og:image 两式', () {
      expect(
        javdbParseActorAvatarHtml(
          '<img class="actor-avatar" src="https://img.example.com/a.jpg">',
        ),
        'https://img.example.com/a.jpg',
      );
      expect(
        javdbParseActorAvatarHtml(
          '<meta property="og:image" content="https://img.example.com/b.jpg">',
        ),
        'https://img.example.com/b.jpg',
      );
      expect(javdbParseActorAvatarHtml('<p>nothing</p>'), isEmpty);
    });
  });
}
