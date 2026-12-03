/// 首页短剧红果正路契约（2026-12-03 用户令「首页短剧换红果取流」）：
/// 钉死四组行为——①标题/集数/候选裁决纯函数（精确同名、子串不算、
/// 集数对齐、多份不乱配）；②网页链与签名详情回包解析（vid 形态、
/// 保序去重、video_list 完整性校验不过整表作废）；③裁决器编排
/// （ID 直用标题复核、认错转按名搜、第 6 集起签名表供 vid 且每剧
/// 只取一次、预告片-only 判未命中、全程吞错与超时回 null）；
/// ④会话接线（缺省取址先问裁决器、命中标「红果正路」且地址原样
/// 进内核、切集切档不丢标、未传裁决器时无标＝基线行为不变）。
/// 会话未命中走真阶梯的一段依赖本机 Rust 核心、测试环境不存在，
/// 只断言「标已记为番茄后备＋阶梯失败落会话 error」，不冒充阶梯
/// 本身验通（阶梯回归由 Rust 侧既有测试与真机复验承担）。
library;

import 'dart:convert' show base64Encode, jsonEncode, utf8;

import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/models/fanqie/episode_source.dart';
import 'package:ds_player/models/fanqie/media_item.dart';
import 'package:ds_player/models/video/play/url.dart' show Volume;
import 'package:ds_player/pages/fanqie/fanqie_drama_session.dart';
import 'package:ds_player/plugin/player_kernel/models/data_source.dart';
import 'package:ds_player/services/fanqie/hongguo_primary.dart';

import '../helpers/fake_player_kernel.dart';

class _RecordingKernel extends FakeKernel {
  _RecordingKernel() : super('recording');

  final List<({DataSource source, Duration? seekTo})> dataSourceCalls = [];

  @override
  Future<void> setDataSource(
    DataSource dataSource, {
    bool isLive = false,
    bool autoplay = true,
    Duration? seekTo,
    double speed = 1.0,
    int? width,
    int? height,
    Duration? duration,
    bool? isVertical,
    VoidCallback? onInit,
    Volume? volume,
    bool autoFullScreenFlag = false,
    Map<String, String> httpHeaders = const {},
  }) async {
    dataSourceCalls.add((source: dataSource, seekTo: seekTo));
  }
}

HongguoWebDetail _webDetail({
  String title = '测试短剧',
  int count = 100,
  List<String> vids = const ['v1_e1', 'v1_e2', 'v1_e3', 'v1_e4', 'v1_e5'],
}) => HongguoWebDetail(title: title, episodeCount: count, vids: vids);

EpisodeSource _hgSource(String vid) => EpisodeSource(
  url: 'https://cdn.example.com/hg/$vid.mp4',
  variants: [
    EpisodeVariant(
      name: '360P',
      url: 'https://cdn.example.com/hg/${vid}_360.mp4',
      height: 360,
    ),
  ],
);

void main() {
  group('标题与集数纯函数', () {
    test('标题归一折空白、逐字相等才算同名、子串不算', () {
      expect(normalizeDramaTitle('  狂龙  出山 '), '狂龙 出山');
      expect(dramaTitlesMatch('狂龙出山', ' 狂龙出山 '), isTrue);
      expect(dramaTitlesMatch('狂龙出山', '狂龙出山第二季'), isFalse);
      expect(dramaTitlesMatch('', ''), isFalse);
    });

    test('集数文案解析', () {
      expect(parseDramaEpisodeCountText('共100集'), 100);
      expect(parseDramaEpisodeCountText('全 80 集'), 80);
      expect(parseDramaEpisodeCountText('更新中'), isNull);
      expect(parseDramaEpisodeCountText(null), isNull);
    });

    test('预告片判定：360p 公开直链且无其它线路才算', () {
      const trailer = 'https://hongguoduanju.com/video/public/9001/360p.mp4';
      expect(
        isHongguoTrailerOnlySource(url: trailer, hasAlternates: false),
        isTrue,
      );
      expect(
        isHongguoTrailerOnlySource(url: trailer, hasAlternates: true),
        isFalse,
      );
      expect(
        isHongguoTrailerOnlySource(
          url: 'https://cdn.example.com/hg/v1_e1.mp4',
          hasAlternates: false,
        ),
        isFalse,
      );
    });
  });

  group('候选裁决', () {
    HongguoSearchCandidate cand(String id, String title, [int? count]) =>
        HongguoSearchCandidate(id: id, title: title, episodeCount: count);

    test('无精确同名回 null（子串不算）', () {
      expect(
        pickHongguoCandidate(
          title: '狂龙出山',
          totalEpisodes: 100,
          results: [cand('1', '狂龙出山外传', 100)],
        ),
        isNull,
      );
    });

    test('单份同名：集数对齐或未知都认、明确不等出局', () {
      expect(
        pickHongguoCandidate(
          title: '狂龙出山',
          totalEpisodes: 100,
          results: [cand('1', '狂龙出山', 100)],
        )?.id,
        '1',
      );
      expect(
        pickHongguoCandidate(
          title: '狂龙出山',
          totalEpisodes: 100,
          results: [cand('1', '狂龙出山')],
        )?.id,
        '1',
      );
      expect(
        pickHongguoCandidate(
          title: '狂龙出山',
          totalEpisodes: 100,
          results: [cand('1', '狂龙出山', 80)],
        ),
        isNull,
      );
    });

    test('多份同名：恰一份集数对齐才认，否则不乱配', () {
      expect(
        pickHongguoCandidate(
          title: '狂龙出山',
          totalEpisodes: 100,
          results: [cand('1', '狂龙出山', 80), cand('2', '狂龙出山', 100)],
        )?.id,
        '2',
      );
      expect(
        pickHongguoCandidate(
          title: '狂龙出山',
          totalEpisodes: 100,
          results: [cand('1', '狂龙出山', 100), cand('2', '狂龙出山', 100)],
        ),
        isNull,
      );
      expect(
        pickHongguoCandidate(
          title: '狂龙出山',
          totalEpisodes: 100,
          results: [cand('1', '狂龙出山'), cand('2', '狂龙出山')],
        ),
        isNull,
      );
    });
  });

  group('回包解析', () {
    test('网页详情：router 数据抠 seriesDetail、vid 保序去重去坏值', () {
      final body =
          '<script>window._ROUTER_DATA = ${jsonEncode({
            'loaderData': {
              'detail_page': {
                'seriesDetail': {
                  'series_title': '测试短剧',
                  'episode_cnt': 100,
                  'vid_list': ['v1_aaa', 'v1_bbb', 'v1_aaa', 'bad vid!', 'v1_ccc'],
                },
              },
            },
          })}</script>';
      final detail = parseHongguoWebDetail(body);
      expect(detail, isNotNull);
      expect(detail!.title, '测试短剧');
      expect(detail.episodeCount, 100);
      expect(detail.vids, ['v1_aaa', 'v1_bbb', 'v1_ccc']);
      expect(parseHongguoWebDetail('<html>没有数据</html>'), isNull);
    });

    test('网页详情：现行回包形状——标题只有 series_name、集数为字符串', () {
      // 2026-12-03 实拉《狂龙出山》详情页的真实字段形状：
      // seriesDetail 无 series_title、标题在 series_name，
      // episode_cnt/accessible_episode_cnt 均为字符串数字。
      final body =
          '<script>window._ROUTER_DATA = ${jsonEncode({
            'loaderData': {
              'detail_page': {
                'seriesDetail': {
                  'series_id': '7710579125362101272',
                  'series_name': '狂龙出山，我在城里打拼成为枭雄',
                  'episode_cnt': '100',
                  'accessible_episode_cnt': '5',
                  'vid_list': ['v1_aaa', 'v1_bbb'],
                },
              },
            },
          })}</script>';
      final detail = parseHongguoWebDetail(body);
      expect(detail, isNotNull);
      expect(detail!.title, '狂龙出山，我在城里打拼成为枭雄');
      expect(detail.episodeCount, 100);
      expect(detail.vids, ['v1_aaa', 'v1_bbb']);
    });

    test('搜索：嵌套 video_data 行、非数字 ID 与重复 ID 出局、集数文案解析', () {
      final body = jsonEncode({
        'searchList': [
          {'series_id_str': '111', 'series_title': '测试短剧', 'episode_cnt': 100},
          {
            'video_data': {
              'series_id': '222',
              'series_name': '测试短剧续集',
              'episode_right_text': '共80集',
            },
          },
          {'series_id_str': 'abc', 'series_title': '测试短剧'},
          {'series_id_str': '111', 'series_title': '测试短剧'},
        ],
      });
      final results = parseHongguoSearchResults(body);
      expect(results, hasLength(2));
      expect(results[0].id, '111');
      expect(results[0].episodeCount, 100);
      expect(results[1].id, '222');
      expect(results[1].title, '测试短剧续集');
      expect(results[1].episodeCount, 80);
      expect(parseHongguoSearchResults('不是JSON'), isEmpty);
    });

    test('播放页地址表：直链与 Base64 混排都收、空表回空', () {
      final backup = base64Encode(utf8.encode('https://cdn.example.com/bak.mp4'));
      final body =
          '<script>window._ROUTER_DATA = ${jsonEncode({
            'loaderData': {
              'player_page': {
                'video_player_info': {
                  'main_url': 'https://cdn.example.com/main.mp4',
                  'backup_url': backup,
                },
              },
            },
          })}</script>';
      expect(parseHongguoPlayerAddresses(body), [
        'https://cdn.example.com/main.mp4',
        'https://cdn.example.com/bak.mp4',
      ]);
      expect(parseHongguoPlayerAddresses('<html></html>'), isEmpty);
    });

    test('取流回包：main_url 顶层形（实拉真形）与 data 包裹形都认、空回 null', () {
      // 2026-12-03 实拉 fallback-play-info 真回包：main_url 在顶层。
      expect(
        parseHongguoFallbackMainUrl(
          jsonEncode({
            'main_url': 'https://cdn.example.com/real.mp4',
            'url_expire': 1796279154,
            'base_resp': {'StatusCode': 0},
          }),
        ),
        'https://cdn.example.com/real.mp4',
      );
      expect(
        parseHongguoFallbackMainUrl(
          jsonEncode({
            'data': {'main_url': 'https://cdn.example.com/wrapped.mp4'},
          }),
        ),
        'https://cdn.example.com/wrapped.mp4',
      );
      expect(parseHongguoFallbackMainUrl(jsonEncode({'data': {}})), isNull);
      expect(parseHongguoFallbackMainUrl('不是JSON'), isNull);
    });

    Map<String, dynamic> signedPayload({
      List<Map<String, Object>> rows = const [
        {'vid': '9003', 'vid_index': 3},
        {'vid': '9001', 'vid_index': 1},
        {'vid': '9002', 'vid_index': 2},
      ],
      int episodeCnt = 3,
      String owner = '1234567890123456789',
    }) => {
      'code': 0,
      'data': {
        'video_data': {
          'series_id_str': owner,
          'series_title': '测试短剧',
          'episode_cnt': episodeCnt,
          'video_list': rows,
        },
      },
    };

    test('签名详情：乱序行按 vid_index 排序出全集表', () {
      final parsed = parseSignedVideoEpisodes(
        signedPayload(),
        seriesId: '1234567890123456789',
      );
      expect(parsed, isNotNull);
      expect(parsed!.title, '测试短剧');
      expect(parsed.vids, ['9001', '9002', '9003']);
    });

    test('签名详情：缺号/重 vid/总数大于表长/非数字 vid/series 对不上整表作废', () {
      const id = '1234567890123456789';
      expect(
        parseSignedVideoEpisodes(
          signedPayload(
            rows: const [
              {'vid': '9001', 'vid_index': 1},
              {'vid': '9003', 'vid_index': 3},
            ],
            episodeCnt: 2,
          ),
          seriesId: id,
        ),
        isNull,
      );
      expect(
        parseSignedVideoEpisodes(
          signedPayload(
            rows: const [
              {'vid': '9001', 'vid_index': 1},
              {'vid': '9001', 'vid_index': 2},
            ],
            episodeCnt: 2,
          ),
          seriesId: id,
        ),
        isNull,
      );
      expect(
        parseSignedVideoEpisodes(signedPayload(episodeCnt: 100), seriesId: id),
        isNull,
      );
      expect(
        parseSignedVideoEpisodes(
          signedPayload(
            rows: const [
              {'vid': 'v1_x', 'vid_index': 1},
            ],
            episodeCnt: 1,
          ),
          seriesId: id,
        ),
        isNull,
      );
      expect(
        parseSignedVideoEpisodes(signedPayload(owner: '999'), seriesId: id),
        isNull,
      );
    });
  });

  group('裁决器编排', () {
    const seriesId = '1234567890123456789';

    test('ID 直用：标题复核过、第 1 集走网页 vid、不触发搜索', () async {
      var searchCalls = 0;
      final playedVids = <String>[];
      final resolver = HongguoPrimaryResolver(
        webDetailLoader: (_) async => _webDetail(),
        searchLoader: (_) async {
          searchCalls++;
          return const [];
        },
        playLoader: ({required vid, required seriesId}) async {
          playedVids.add(vid);
          return _hgSource(vid);
        },
      );
      final source = await resolver.fetch(
        seriesId: seriesId,
        title: '测试短剧',
        episodeIndex: 0,
        totalEpisodes: 100,
      );
      expect(source?.url, 'https://cdn.example.com/hg/v1_e1.mp4');
      expect(playedVids, ['v1_e1']);
      expect(searchCalls, 0);
      expect(resolver.wasAttempted(seriesId, 0), isTrue);
    });

    test('ID 直用标题不对：转按名搜、候选详情复核后命中', () async {
      final detailIds = <String>[];
      final resolver = HongguoPrimaryResolver(
        webDetailLoader: (id) async {
          detailIds.add(id);
          return id == '222' ? _webDetail() : _webDetail(title: '别的剧');
        },
        searchLoader: (_) async => const [
          HongguoSearchCandidate(id: '222', title: '测试短剧', episodeCount: 100),
        ],
        playLoader: ({required vid, required seriesId}) async =>
            _hgSource(vid),
      );
      final source = await resolver.fetch(
        seriesId: seriesId,
        title: '测试短剧',
        episodeIndex: 1,
        totalEpisodes: 100,
      );
      expect(source?.url, 'https://cdn.example.com/hg/v1_e2.mp4');
      expect(detailIds, [seriesId, '222']);
    });

    test('认不出：回 null 且不取流；按剧负缓存只搜一次', () async {
      var searchCalls = 0;
      var playCalls = 0;
      final resolver = HongguoPrimaryResolver(
        webDetailLoader: (_) async => null,
        searchLoader: (_) async {
          searchCalls++;
          return const [
            HongguoSearchCandidate(id: '222', title: '测试短剧外传'),
          ];
        },
        playLoader: ({required vid, required seriesId}) async {
          playCalls++;
          return _hgSource(vid);
        },
      );
      for (final index in [0, 1]) {
        expect(
          await resolver.fetch(
            seriesId: seriesId,
            title: '测试短剧',
            episodeIndex: index,
            totalEpisodes: 100,
          ),
          isNull,
        );
      }
      expect(searchCalls, 1);
      expect(playCalls, 0);
    });

    test('第 6 集起走签名表供 vid、每剧只取一次', () async {
      var signedCalls = 0;
      final playedVids = <String>[];
      final resolver = HongguoPrimaryResolver(
        webDetailLoader: (_) async => _webDetail(),
        signedEpisodesLoader: (_) async {
          signedCalls++;
          return HongguoSignedEpisodes(
            title: '测试短剧',
            vids: [for (var i = 1; i <= 100; i++) '9${1000 + i}'],
          );
        },
        playLoader: ({required vid, required seriesId}) async {
          playedVids.add(vid);
          return _hgSource(vid);
        },
      );
      final sixth = await resolver.fetch(
        seriesId: seriesId,
        title: '测试短剧',
        episodeIndex: 5,
        totalEpisodes: 100,
      );
      final seventh = await resolver.fetch(
        seriesId: seriesId,
        title: '测试短剧',
        episodeIndex: 6,
        totalEpisodes: 100,
      );
      expect(sixth, isNotNull);
      expect(seventh, isNotNull);
      expect(playedVids, ['91006', '91007']);
      expect(signedCalls, 1);
    });

    test('签名表标题不对整表弃用回 null；签名路故障负缓存不反复打', () async {
      var signedCalls = 0;
      final wrongTitle = HongguoPrimaryResolver(
        webDetailLoader: (_) async => _webDetail(),
        signedEpisodesLoader: (_) async {
          signedCalls++;
          return const HongguoSignedEpisodes(title: '别的剧', vids: ['9001']);
        },
        playLoader: ({required vid, required seriesId}) async =>
            _hgSource(vid),
      );
      expect(
        await wrongTitle.fetch(
          seriesId: seriesId,
          title: '测试短剧',
          episodeIndex: 5,
          totalEpisodes: 100,
        ),
        isNull,
      );

      final failing = HongguoPrimaryResolver(
        webDetailLoader: (_) async => _webDetail(),
        signedEpisodesLoader: (_) async {
          signedCalls++;
          throw StateError('签名路故障');
        },
        playLoader: ({required vid, required seriesId}) async =>
            _hgSource(vid),
      );
      for (final index in [5, 6]) {
        expect(
          await failing.fetch(
            seriesId: seriesId,
            title: '测试短剧',
            episodeIndex: index,
            totalEpisodes: 100,
          ),
          isNull,
        );
      }
      expect(signedCalls, 2); // wrongTitle 一次 + failing 一次（第二次走负缓存）
    });

    test('预告片-only 判未命中；带其它线路时放行', () async {
      HongguoPrimaryResolver build(EpisodeSource source) =>
          HongguoPrimaryResolver(
            webDetailLoader: (_) async => _webDetail(),
            playLoader: ({required vid, required seriesId}) async => source,
          );
      const trailer = 'https://hongguoduanju.com/video/public/9001/360p.mp4';
      expect(
        await build(
          const EpisodeSource(url: trailer, variants: []),
        ).fetch(
          seriesId: seriesId,
          title: '测试短剧',
          episodeIndex: 0,
          totalEpisodes: 100,
        ),
        isNull,
      );
      final withAlt = await build(
        const EpisodeSource(
          url: trailer,
          variants: [EpisodeVariant(name: '正片', url: 'https://cdn.example.com/full.mp4')],
        ),
      ).fetch(
        seriesId: seriesId,
        title: '测试短剧',
        episodeIndex: 0,
        totalEpisodes: 100,
      );
      expect(withAlt?.url, trailer);
    });

    test('取流抛错回 null；整体超时回 null；参数不全不记账', () async {
      final throwing = HongguoPrimaryResolver(
        webDetailLoader: (_) async => _webDetail(),
        playLoader: ({required vid, required seriesId}) async =>
            throw StateError('取流故障'),
      );
      expect(
        await throwing.fetch(
          seriesId: seriesId,
          title: '测试短剧',
          episodeIndex: 0,
          totalEpisodes: 100,
        ),
        isNull,
      );

      final slow = HongguoPrimaryResolver(
        webDetailLoader: (_) => Future.delayed(
          const Duration(milliseconds: 300),
          () => _webDetail(),
        ),
        // 超时后内层未来仍会跑完，loader 全给假体防它碰真网络。
        searchLoader: (_) async => const [],
        playLoader: ({required vid, required seriesId}) async => null,
        timeout: const Duration(milliseconds: 50),
      );
      expect(
        await slow.fetch(
          seriesId: seriesId,
          title: '测试短剧',
          episodeIndex: 0,
          totalEpisodes: 100,
        ),
        isNull,
      );

      expect(
        await slow.fetch(
          seriesId: seriesId,
          title: '  ',
          episodeIndex: 0,
          totalEpisodes: 100,
        ),
        isNull,
      );
      expect(slow.wasAttempted(seriesId, 0), isTrue); // 上一条超时已记账
      final fresh = HongguoPrimaryResolver();
      await fresh.fetch(
        seriesId: seriesId,
        title: '',
        episodeIndex: 0,
        totalEpisodes: 100,
      );
      expect(fresh.wasAttempted(seriesId, 0), isFalse);
    });
  });

  group('会话接线', () {
    FanqieDramaSession session({
      required _RecordingKernel kernel,
      HongguoPrimaryResolver? primary,
      FanqieSourceResolver? resolveSource,
    }) {
      return FanqieDramaSession(
        seriesId: '1234567890123456789',
        tab: '短剧',
        title: '测试短剧',
        cover: '',
        episodes: [
          Chapter(itemId: 'ep1', title: '第一集', volumeName: ''),
          Chapter(itemId: 'ep2', title: '第二集', volumeName: ''),
        ],
        resolveSource: resolveSource,
        hongguoPrimary: primary,
        createKernel: (_) async => kernel,
        byteVc2Readiness: () async => (ready: true, reason: null),
        recordHistory:
            ({
              required seriesId,
              required episodeIndex,
              required positionSeconds,
              required durationSeconds,
              required title,
              required cover,
            }) {},
        historyEntryOf: (_) => null,
        toast: (_) {},
        enableTick: false,
      );
    }

    HongguoPrimaryResolver hittingResolver() => HongguoPrimaryResolver(
      webDetailLoader: (_) async => _webDetail(
        count: 2,
        vids: const ['v1_e1', 'v1_e2'],
      ),
      playLoader: ({required vid, required seriesId}) async => _hgSource(vid),
    );

    test('命中：红果地址原样进内核、标红果正路、切集切档不丢标', () async {
      final kernel = _RecordingKernel();
      final s = session(kernel: kernel, primary: hittingResolver());
      addTearDown(s.dispose);
      await s.start(0);
      expect(kernel.dataSourceCalls, hasLength(1));
      expect(
        kernel.dataSourceCalls.single.source.videoSource,
        'https://cdn.example.com/hg/v1_e1.mp4',
      );
      expect(s.sourceRouteLabel, hongguoPrimaryRouteLabel);

      await s.playEpisode(1);
      expect(
        kernel.dataSourceCalls.last.source.videoSource,
        'https://cdn.example.com/hg/v1_e2.mp4',
      );
      expect(s.sourceRouteLabel, hongguoPrimaryRouteLabel);

      s.onQualityChanged(0);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(
        kernel.dataSourceCalls.last.source.videoSource,
        'https://cdn.example.com/hg/v1_e2_360.mp4',
      );
      expect(s.sourceRouteLabel, hongguoPrimaryRouteLabel);
    });

    test('未命中：标番茄后备、走阶梯（测试环境无核心时落会话 error）', () async {
      final kernel = _RecordingKernel();
      final missing = HongguoPrimaryResolver(
        webDetailLoader: (_) async => null,
        searchLoader: (_) async => const [],
        playLoader: ({required vid, required seriesId}) async => null,
      );
      final s = session(kernel: kernel, primary: missing);
      addTearDown(s.dispose);
      await s.playEpisode(0);
      expect(s.sourceRouteLabel, fanqieFallbackRouteLabel);
      expect(kernel.dataSourceCalls, isEmpty);
      expect(s.error, isNotEmpty);
    });

    test('未传裁决器：无来源标、注入取址行为与基线一致', () async {
      final kernel = _RecordingKernel();
      final s = session(
        kernel: kernel,
        resolveSource: (_) async =>
            EpisodeSource(url: 'https://cdn.example.com/fanqie/ep1.mp4'),
      );
      addTearDown(s.dispose);
      await s.start(0);
      expect(
        kernel.dataSourceCalls.single.source.videoSource,
        'https://cdn.example.com/fanqie/ep1.mp4',
      );
      expect(s.sourceRouteLabel, isEmpty);
    });
  });
}
