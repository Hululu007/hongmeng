/// 红果运维三件契约（用户 2026-12-05 定版同步，鸿蒙影视线 efc02a3
/// 为规格参照、本线按自家结构落地）：
/// ①弹幕——评论→条目转换＋同文 5 秒合并计数、loader 按窗分页
/// （cursor 续页＋nextQuery 推进＋时长封顶＋失败吞掉＋代次作废）；
/// ②设备身份——id 打码、编码显示名只认映射表、主清单最佳档、
/// 重置编排（芯 reset＋清检测结论，不动其它存储）；
/// ③全部季——plan/v 回包容忍解析、词干聚合、季号三级互校、
/// 预约请求体对称形状（op_type 1/2）、本地账本编排；
/// ④接线锚点——ApiClient 三口、详情页弹幕层/开关/全部季横列、
/// 设置数据页身份卡、芯路由两条（identity 体路由＋hongguo_related）。
///
/// 纯逻辑部分与本机 sim（fix_hongguo_ops3/sim）同一断言口径；
/// 存储相关行为 sim 已以内存 GStorage 桩实测，本契约只验不依赖
/// 存储的路径与源码锚点。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/models/fanqie/playlet_comment.dart';
import 'package:ds_player/services/fanqie/hongguo_danmaku.dart';
import 'package:ds_player/services/fanqie/hongguo_device.dart';
import 'package:ds_player/services/fanqie/hongguo_seasons.dart';

PlayletComment _c(String id, String text, int offsetMs, {int mode = 0}) =>
    PlayletComment(id: id, text: text, offsetMs: offsetMs, danmakuMode: mode);

String _read(String path) => File(path).readAsStringSync();

void main() {
  group('弹幕转换与同文合并', () {
    test('同文 5 秒窗内合并计数、夹杂不断组、超窗另起', () {
      final items = hongguoDanmakuItems([
        _c('3', '好看', 8000),
        _c('1', '好看', 1000),
        _c('2', '好看', 3000),
        _c('4', '前排', 2000, mode: 5),
        _c('5', '底部', 2500, mode: 4),
      ]);
      expect(items.length, 4);
      expect(items[0].text, '好看 ×2');
      expect(items[0].time, 1.0);
      expect(items[1].mode, 5);
      expect(items[2].mode, 4);
      expect(items[3].text, '好看');
      expect(items[3].time, 8.0);
    });

    test('loader 分页：cursor 续页、nextQuery 推进、id 去重、时长封顶', () async {
      final calls = <String>[];
      Future<PlayletCommentPage> fetch({
        required String vid,
        required String seriesId,
        required int startOffsetMs,
        required Duration duration,
        required String cursor,
      }) async {
        calls.add('$startOffsetMs|$cursor');
        if (startOffsetMs == 0 && cursor == '') {
          return PlayletCommentPage(
            comments: [_c('1', '甲', 1000), _c('2', '乙', 5000)],
            hasMore: true,
            cursor: 'c1',
            nextQueryMs: 90000,
          );
        }
        if (startOffsetMs == 0 && cursor == 'c1') {
          return PlayletCommentPage(
            comments: [_c('2', '乙', 5000), _c('3', '丙', 30000)],
            nextQueryMs: 90000,
          );
        }
        if (startOffsetMs == 90000) {
          return PlayletCommentPage(comments: [_c('4', '丁', 95000)]);
        }
        return const PlayletCommentPage();
      }

      final pools = <int>[];
      await HongguoDanmakuLoader(fetch: fetch).loadEpisode(
        vid: 'v1',
        seriesId: 's1',
        duration: const Duration(seconds: 120),
        onPool: (items) => pools.add(items.length),
      );
      expect(calls, ['0|', '0|c1', '90000|']);
      expect(pools.last, 4);

      calls.clear();
      await HongguoDanmakuLoader(fetch: fetch).loadEpisode(
        vid: 'v1',
        seriesId: 's1',
        duration: const Duration(seconds: 60),
        onPool: (_) {},
      );
      expect(calls, ['0|', '0|c1'], reason: '下一窗超出时长不再请求');
    });

    test('loader 首窗失败回一次空池不抛', () async {
      final loader = HongguoDanmakuLoader(
        fetch:
            ({
              required vid,
              required seriesId,
              required startOffsetMs,
              required duration,
              required cursor,
            }) async => throw Exception('boom'),
      );
      final pools = <int>[];
      await loader.loadEpisode(
        vid: 'v',
        seriesId: 's',
        duration: Duration.zero,
        onPool: (items) => pools.add(items.length),
      );
      expect(pools, [0]);
    });
  });

  group('设备身份', () {
    test('id 打码', () {
      expect(maskHongguoId('12345678901234'), '1234****1234');
      expect(maskHongguoId('12345'), '****');
      expect(maskHongguoId(''), '');
    });

    test('身份快照解析', () {
      final info = HongguoIdentityInfo.fromPayload({
        'registered': true,
        'device_id': '12345678901',
        'install_id': '10987654321',
        'generation': 2,
        'ttl_remaining_secs': 3600,
      });
      expect(info.registered, isTrue);
      expect(info.generation, 2);
      expect(info.ttlRemainingSecs, 3600);
      expect(
        HongguoIdentityInfo.fromPayload({'registered': false})
            .ttlRemainingSecs,
        isNull,
      );
    });

    test('重置编排：芯 reset 后清检测结论，回新代次', () async {
      var cleared = 0;
      final ops = HongguoDeviceOps(
        resetCall: () async => 3,
        clearCheckStatus: () => cleared++,
      );
      expect(await ops.resetIdentity(), 3);
      expect(cleared, 1);
    });

    test('编码显示名只认映射表', () {
      expect(hongguoCodecDisplayName('bytevc2'), 'BYTEVC2');
      expect(hongguoCodecDisplayName('bytevc1'), 'BYTEVC1');
      expect(hongguoCodecDisplayName('avc1.640028'), 'AVC');
      expect(hongguoCodecDisplayName('hvc1.1.6'), 'HEVC');
      expect(hongguoCodecDisplayName('vp09.00.10'), 'VP9');
      expect(hongguoCodecDisplayName('av01.0.08'), 'AV1');
      expect(hongguoCodecDisplayName('mp4a.40.2'), '');
    });

    test('主清单最佳档、媒体清单不编造', () {
      const master = '#EXTM3U\n'
          '#EXT-X-STREAM-INF:BANDWIDTH=1,RESOLUTION=960x540,CODECS="avc1.64001f,mp4a.40.2"\n'
          'v540.m3u8\n'
          '#EXT-X-STREAM-INF:BANDWIDTH=2,RESOLUTION=1920x1080,CODECS="bytevc1,mp4a.40.2"\n'
          'v1080.m3u8\n';
      final (height, codec) = hongguoPlaylistBestQuality(master);
      expect(height, 1080);
      expect(codec, 'BYTEVC1');
      final media = hongguoPlaylistBestQuality('#EXTM3U\n#EXTINF:4.0,\nseg.ts\n');
      expect(media.$1, 0);
      expect(media.$2, '');
    });
  });

  group('全部季', () {
    test('中文数字一到九十九', () {
      expect(parseChineseSeasonNumber('一'), 1);
      expect(parseChineseSeasonNumber('两'), 2);
      expect(parseChineseSeasonNumber('十'), 10);
      expect(parseChineseSeasonNumber('十一'), 11);
      expect(parseChineseSeasonNumber('二十三'), 23);
      expect(parseChineseSeasonNumber('九十九'), 99);
    });

    test('词干剥标记/括号/尾缀', () {
      expect(hongguoSeasonStem('狂龙出山第二季'), '狂龙出山');
      expect(hongguoSeasonStem('狂龙出山 第2季（完结）'), '狂龙出山');
      expect(hongguoSeasonStem('某某（第3季）'), '某某');
      expect(hongguoSeasonStem('剧名大结局'), '剧名');
    });

    test('季号三级互校：标题 > 标签 > 提示', () {
      expect(
        hongguoSeasonNumberOf(const HongguoRelatedWork(
          id: '1',
          title: 'X第3季',
          tags: ['第5季'],
          seasonIndexHint: 7,
        )),
        3,
      );
      expect(
        hongguoSeasonNumberOf(const HongguoRelatedWork(
          id: '1',
          title: 'X',
          tags: ['第5季'],
          seasonIndexHint: 7,
        )),
        5,
      );
      expect(
        hongguoSeasonNumberOf(const HongguoRelatedWork(
          id: '1',
          title: 'X',
          seasonIndexHint: 7,
        )),
        7,
      );
    });

    test('回包容忍解析：递归收集、双字段族、坏行与重行剔除、1007 未上线', () {
      final works = parseHongguoRelatedWorks({
        'data': {
          'video_data': [
            {'series_id': '101', 'series_name': '狂龙出山第一季'},
            {
              'book_id': '102',
              'book_name': '狂龙出山第二季',
              'content_type': '1007',
              'subscribed': true,
            },
            {'series_id': 'abc', 'series_name': '坏行'},
            {'series_id': '101', 'series_name': '重复行'},
          ],
          'deeper': {
            'video_data': [
              {'series_id': '103', 'series_name': '狂龙出山第三季'},
            ],
          },
        },
      });
      expect(works.map((w) => w.id), ['101', '102', '103']);
      expect(works[1].online, isFalse);
      expect(works[1].reservedHint, isTrue);
    });

    test('聚合：同词干成列、当前必入、季号升序', () {
      final entries = hongguoSeasonAggregate(
        current: const HongguoRelatedWork(id: '104', title: '狂龙出山第四季'),
        works: const [
          HongguoRelatedWork(id: '101', title: '狂龙出山第一季'),
          HongguoRelatedWork(id: '102', title: '狂龙出山第二季'),
          HongguoRelatedWork(id: '109', title: '别的剧第二季'),
        ],
      );
      expect(entries.map((e) => e.work.id), ['101', '102', '104']);
      expect(entries.last.isCurrent, isTrue);
    });

    test('预约请求体对称形状', () {
      final reserve = hongguoSubscribeBody(seriesId: '102', reserve: true);
      expect(reserve['item_id'], 102);
      expect(reserve['item_type'], 3);
      expect(reserve['op_type'], 1);
      expect(reserve['subscribe_source'], 0);
      expect(
        hongguoSubscribeBody(seriesId: '102', reserve: false)['op_type'],
        2,
      );
    });

    test('无账号路时预约全程本地账本（存储未就绪按空账本）', () async {
      final reservations = HongguoReservations();
      expect(reservations.hasAccountPath, isFalse);
      const work = HongguoRelatedWork(
        id: '102',
        title: '狂龙出山第二季',
        contentType: hongguoUnreleasedContentType,
        reservedHint: true,
      );
      expect(reservations.isReserved(work), isTrue, reason: '回包标记命中即已预约');
    });
  });

  group('接线锚点', () {
    test('ApiClient 三口在位', () {
      final rich = _read('lib/services/fanqie/api_client_rich.dart');
      expect(rich.contains('/hongguo-related'), isTrue);
      expect(rich.contains('hongguoRelatedRaw'), isTrue);
      expect(rich.contains('/api/v1/hongguo/identity'), isTrue);
      expect(rich.contains('hongguoIdentityStatus'), isTrue);
      expect(rich.contains('hongguoIdentityReset'), isTrue);
    });

    test('详情页：弹幕层仅红果注入、开关共用 Pref、全部季横列', () {
      final page = _read('lib/pages/fanqie/fanqie_drama_detail_page.dart');
      expect(page.contains('DanmakuLayer'), isTrue);
      expect(page.contains('currentEpisodeIsHongguo'), isTrue);
      expect(page.contains('HongguoDanmakuLoader'), isTrue);
      expect(page.contains('vidForEpisode'), isTrue);
      expect(page.contains("'enableShowDanmaku'"), isTrue);
      expect(page.contains('全部季'), isTrue);
      expect(page.contains('hongguoSeasonAggregate'), isTrue);
    });

    test('会话暴露弹幕喂数口与红果判据', () {
      final session = _read('lib/pages/fanqie/fanqie_drama_session.dart');
      expect(session.contains('currentEpisodeIsHongguo'), isTrue);
      expect(session.contains('int get positionMs'), isTrue);
      expect(session.contains('int get durationMs'), isTrue);
    });

    test('裁决器暴露 vid/红果 id/认剧三口', () {
      final resolver = _read('lib/services/fanqie/hongguo_primary.dart');
      expect(resolver.contains('vidForEpisode'), isTrue);
      expect(resolver.contains('hongguoIdFor'), isTrue);
      expect(resolver.contains('isHongguoSeries'), isTrue);
    });

    test('设置数据页有红果设备身份卡与页', () {
      final tab = _read('lib/pages/settings/tabs/data_tab.dart');
      expect(tab.contains('HongguoDevicePage'), isTrue);
      expect(tab.contains('红果设备身份'), isTrue);
      final page = _read('lib/pages/settings/hongguo_device_page.dart');
      expect(page.contains('检测状态'), isTrue);
      expect(page.contains('重置设备身份'), isTrue);
      expect(page.contains('HongguoDeviceChecker'), isTrue);
    });

    test('芯路由：identity 体路由与 hongguo_related 在位', () {
      final dispatch = _read('rust/src/dispatch.rs');
      expect(dispatch.contains('/api/v1/hongguo/identity'), isTrue);
      final home = _read('rust/src/endpoints/home.rs');
      expect(home.contains('hongguo_related'), isTrue);
      expect(home.contains('detail_page_more_related'), isTrue);
      final router = _read('rust/src/endpoints/router.rs');
      expect(router.contains('hongguo-related'), isTrue);
      final identity = _read('rust/src/upstream/playback_identity.rs');
      expect(identity.contains('pub(crate) async fn reset'), isTrue);
      expect(identity.contains('pub(crate) async fn snapshot'), isTrue);
    });
  });
}
