/// 红果上游同步契约（用户 2026-12-05 定版「用他的线路」＋主聊双通道
/// 补正）：
/// ①线路通道——routes.json 解析三形＋文本兜底、条目校验（fqnovel 域
/// ＋video_model 路径）、内置 A/B 永远合并去重上限 8、四级阶梯首胜；
/// ②协议通道——从上游源码抠常量逐项白名单（field21 黑名单 312、
/// flags 黑名单 4480…、版本代际下限 74000/7.4+）、落盘 restore 复验
/// （严格字段坏整份丢、仅过期丢单项）；
/// ③触发纪律——失败才补拉、10 分钟节流、部分刷新不擦已知好字段；
/// ④接线锚点——启动装缓存、会话失败回调、详情页注入、ApiClient 两口、
/// 同步服务只经模型与 ApiClient 说话。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/fanqie/hongguo_upstream.dart';

const _routesJson = '''
{"routes":[
 {"id":"a","host":"api5-normal-sinfonlinea.fqnovel.com","path":"/reading/bookapi/video_tab/video_model/v1/"},
 {"id":"b","host":"api5-normal-sinfonlineb.fqnovel.com","path":"/reading/bookapi/video_tab/video_model/v1/"}
]}''';

void main() {
  group('线路通道', () {
    test('routes.json 三形解析一致', () {
      final direct = parseRoutesFromBody(_routesJson);
      expect(direct.map((r) => r.id), ['a', 'b']);
      final wrapped = parseRoutesFromBody(
          '{"data":{"routes":[{"host":"api5-normal-sinfonlinea.fqnovel.com","path":"/reading/bookapi/video_tab/video_model/v1/"}]}}');
      expect(wrapped.single.host, 'api5-normal-sinfonlinea.fqnovel.com');
      expect(wrapped.single.id, 'a'); // 缺省 id 按 host 归 a
      final bare = parseRoutesFromBody(
          '[{"host":"api5-normal-sinfonlineb.fqnovel.com","path":"/reading/bookapi/video_tab/video_model/v1/"}]');
      expect(bare.single.id, 'upstream');
    });

    test('文本兜底从源码抠端点', () {
      final routes = parseRoutesFromBody(
          'const val U = "https://api5-normal-sinfonlinea.fqnovel.com/reading/bookapi/video_tab/video_model/v1/?x=1"');
      expect(routes.single.host, 'api5-normal-sinfonlinea.fqnovel.com');
      expect(routes.single.path, '/reading/bookapi/video_tab/video_model/v1/');
    });

    test('坏 host / 坏 path 拒收', () {
      expect(validateRoute('', 'evil.example.com', '/reading/bookapi/video_tab/video_model/v1/'),
          isNull);
      expect(validateRoute('', 'api5-normal-sinfonlinea.fqnovel.com', '/novel/player/v1/'),
          isNull);
      expect(validateRoute('', '', '/reading/bookapi/video_tab/video_model/v1/'), isNull);
    });

    test('合并内置必在、去重、上限 8', () {
      final merged = mergeRoutes(const [
        HgRoute('a', 'api9-normal-sinfonlinea.fqnovel.com',
            '/reading/bookapi/video_tab/video_model/v1/'),
        HgRoute('a', 'api9-normal-sinfonlinea.fqnovel.com',
            '/reading/bookapi/video_tab/video_model/v1/'),
      ]);
      expect(merged.length, 3); // 同步 a + 内置 a + 内置 b（重复条已去）
      expect(merged.first.host, 'api9-normal-sinfonlinea.fqnovel.com');
      expect(merged.any((r) => r.id == 'b'), isTrue);
      final many = mergeRoutes([
        for (var i = 0; i < 20; i++)
          HgRoute('u$i', 'api$i-normal-sinfonlinea.fqnovel.com',
              '/reading/bookapi/video_tab/video_model/v1/'),
      ]);
      expect(many.length, 8);
    });

    test('四级阶梯：首胜止步、全灭返 null、顺序固定', () async {
      final log = <String>[];
      Future<String?> fetch(String url) async {
        log.add(url);
        if (url == kHongguoRoutesUrl) return _routesJson;
        return null;
      }

      final hit = await resolveRoutes(fetch);
      expect(hit, isNotNull);
      expect(log, [kHongguoRoutesUrl]);

      log.clear();
      Future<String?> dead(String url) async {
        log.add(url);
        return null;
      }

      expect(await resolveRoutes(dead), isNull);
      expect(log.length, 1 + 9);
      expect(log[1], startsWith('https://gh-proxy.com/'));
      expect(log[4], startsWith('https://gh-proxy.org/'));
      expect(log[7], startsWith('https://raw.githubusercontent.com/'));
    });
  });

  group('协议通道', () {
    test('抠常量＋白名单（实拉形态夹具）', () {
      final proto = extractProtocolConstants('''
    const val field21 = 369
    "channel" to "update_64",
    "version_code" to "71332",
    "version_name" to "7.1.3.32",
    "device_type" to "25053RT47C",
    "device_brand" to "Redmi",
    "os_version" to "16",
    "os_api" to "36",
    val flags = ByteArray(8)
''');
      expect(proto.field21, 369);
      expect(proto.flagsHex, '0000000000000000');
      expect(proto.versionCode, isNull); // 71332 低于代际下限
      expect(proto.versionName, isNull); // 7.1.3.32 是旧系列
      expect(proto.channel, 'update_64');
      expect(proto.deviceType, '25053RT47C');
      expect(proto.osApi, '36');
    });

    test('黑名单值永不生效', () {
      final proto = extractProtocolConstants(
          'const val field21 = 312\nval flags = hex("4480000000000000")');
      expect(proto.field21, isNull);
      expect(proto.flagsHex, isNull);
      expect(validField21(312), isFalse);
      expect(validFlagsHex('4480000000000000'), isFalse);
    });

    test('restore 复验：严格字段坏整份丢、仅过期丢单项', () {
      expect(restoreConfig('{"protocol":{"field21":999}}'), isNull);
      expect(restoreConfig('{"protocol":{"flagsHex":"zz"}}'), isNull);
      expect(restoreConfig('{"protocol":{"versionName":"7.1.3.32"}}'), isNull);
      final stale = restoreConfig('{"protocol":{"field21":312,"flagsHex":"4480000000000000","channel":"update_64"}}');
      expect(stale, isNotNull);
      expect(stale!.protocol.field21, isNull);
      expect(stale.protocol.flagsHex, isNull);
      expect(stale.protocol.channel, 'update_64');
      expect(restoreConfig('garbage'), isNull);
    });

    test('部分刷新 overlay 不擦已知好字段', () {
      final merged = mergeConfigs(
        HgConfig(protocol: HgProtocol(field21: 369)),
        HgConfig(protocol: HgProtocol(channel: 'update_64')),
      );
      expect(merged.protocol.field21, 369);
      expect(merged.protocol.channel, 'update_64');
    });
  });

  group('触发纪律', () {
    test('10 分钟节流窗', () {
      expect(shouldRefreshOnFailure(null, 5000), isTrue);
      expect(shouldRefreshOnFailure(5000, 5000 + kHongguoRefreshThrottleMs - 1),
          isFalse);
      expect(shouldRefreshOnFailure(5000, 5000 + kHongguoRefreshThrottleMs),
          isTrue);
    });
  });

  group('接线锚点', () {
    String read(String path) => File(path).readAsStringSync();

    test('启动装缓存、会话失败回调、详情页注入', () {
      final main = read('lib/main.dart');
      expect(main, contains('HongguoUpstreamSync.instance.installCached()'));
      final session = read('lib/pages/fanqie/fanqie_drama_session.dart');
      expect(session, contains('void Function()? onPlaybackFailure'));
      expect(session, contains('_onPlaybackFailure?.call();'));
      final page = read('lib/pages/fanqie/fanqie_drama_detail_page.dart');
      expect(
          page,
          contains(
              'onPlaybackFailure: HongguoUpstreamSync.instance.onPlaybackFailure'));
    });

    test('ApiClient 两口与核心路径对齐', () {
      final rich = read('lib/services/fanqie/api_client_rich.dart');
      expect(rich, contains('hongguoUpstreamSet'));
      expect(rich, contains('hongguoUpstreamGet'));
      expect(rich, contains("'/api/v1/hongguo/upstream'"));
    });

    test('同步服务只经模型与 ApiClient 说话、全程吞错', () {
      final service = read('lib/services/fanqie/hongguo_upstream_sync.dart');
      expect(service, contains('resolveRoutes(_fetch)'));
      expect(service, contains('resolveProtocol(_fetch)'));
      expect(service, contains('ApiClient.instance.hongguoUpstreamSet'));
      expect(service, contains('restoreConfig(raw)'));
      expect(service, isNot(contains('hongguo_primary')));
    });

    test('自有线路保留锚点：候选表与回落接线（用户 2026-12-05 令）', () {
      // 核心存储出候选表：他的线路在前、自有编译线路保底在后。
      final store = read('rust/src/hongguo_upstream.rs');
      expect(store, contains('pub fn route_hosts'));
      expect(store, contains('pub fn synced_host'));
      // 播放阶梯按门组候选：自有线路逐条成独立 route 可选。
      final routes = read('rust/src/upstream/playback_routes.rs');
      expect(routes, contains('fn door_hosts_with'));
      expect(routes, contains('routes_in(&door_hosts())'));
      // 短剧详情与听书五端点都走候选顺序取数，不再单线单发。
      final base = read('rust/src/endpoints/base.rs');
      expect(base, contains('pub fn video_detail_urls'));
      final video = read('rust/src/endpoints/video.rs');
      expect(video, contains('for url in video_detail_urls()'));
      expect(video, contains('v5_player_url_on(&route.host())'));
      final hg = read('rust/src/endpoints/reading/hongguo.rs');
      expect(hg, contains('fn hg_urls'));
      expect(hg, contains('signed_get_any'));
      expect(hg, contains('signed_post_any'));
    });
  });
}
