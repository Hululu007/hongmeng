/// m3u8 智能去广告单测（docs/player/FIXAD-M3U8-DESIGN.md §六）：
/// - wrapFixAdUrl 纯函数（m3u8 包裹参数往返 / 非 m3u8 null）
/// - applyFixAd 收口守卫矩阵（rawUrl 存档与保留 / headers 保留 /
///   qualities 同包 / 与 applyProxy 双开关独立）
/// - /fixad 路由（400 参数校验；qjs 不可用 → 302 mediaProxy 降级——
///   CI 测试环境无 so，evalScript 必失败，正好覆盖降级分支）
/// - 资产完整性（文件存在 + 关键签名 + 无 eval 档不可用的残留调用）
library;

import 'dart:convert' show jsonDecode;
import 'dart:io';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/gateway/fixad_m3u8.dart';
import 'package:ds_player/services/t4/play_resolver.dart';
import 'package:ds_player/services/qjs_plugin/qjs_plugin_manager.dart'
    show LocalGatewayPort;
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_env.dart';

void main() {
  setUpAll(initTestEnv);
  setUp(() async {
    await resetAllBoxes();
    LocalGatewayPort.value = 9978;
  });
  tearDown(() {
    LocalGatewayPort.value = null;
  });

  group('wrapFixAdUrl 纯函数', () {
    test('m3u8 包裹：query 的 url/headers 可往返解析', () {
      final wrapped = FixAdService.wrapFixAdUrl(
        'https://a.com/v/x.m3u8?token=1',
        const {'Referer': 'https://a.com/'},
        9978,
      )!;
      expect(wrapped.startsWith('http://127.0.0.1:9978/fixad?'), isTrue);
      final uri = Uri.parse(wrapped);
      expect(uri.path, '/fixad');
      expect(uri.queryParameters['url'], 'https://a.com/v/x.m3u8?token=1');
      expect(jsonDecode(uri.queryParameters['headers']!),
          {'Referer': 'https://a.com/'});
    });

    test('非 m3u8（mp4 / php 中转）返回 null', () {
      expect(FixAdService.wrapFixAdUrl('https://a.com/v.mp4', const {}, 9978),
          isNull);
      expect(
          FixAdService.wrapFixAdUrl(
              'https://a.com/play.php?id=1', const {}, 9978),
          isNull);
    });
  });

  group('isLivePlaylist 直播清单判定（2026-10-17：点播界面播直播流规避）', () {
    test('VOD 清单（有 ENDLIST）→ false', () {
      const vod = '#EXTM3U\n#EXTINF:10,\na.ts\n'
          '#EXTINF:10,\nb.ts\n#EXT-X-ENDLIST';
      expect(FixAdService.isLivePlaylist(vod), isFalse);
    });
    test('滚动窗口直播清单（媒体清单无 ENDLIST）→ true', () {
      const live = '#EXTM3U\n#EXT-X-MEDIA-SEQUENCE:100\n'
          '#EXTINF:6,\na.ts\n#EXTINF:6,\nb.ts\n';
      expect(FixAdService.isLivePlaylist(live), isTrue);
    });
    test('master（无 EXTINF）不算直播——清洗层照常跟进子清单', () {
      const master =
          '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000000\nsub/index.m3u8\n';
      expect(FixAdService.isLivePlaylist(master), isFalse);
    });
  });

  group('applyFixAd 收口', () {
    test('开关关 / 非 direct / 非 http / 网关未起：均原样返回', () async {
      const directM3u8 = T4PlayResult(
        type: PlayType.direct,
        url: 'https://a.com/v/x.m3u8',
      );
      // 开关关（默认）
      expect(identical(PlayResolver.applyFixAd(directM3u8), directM3u8),
          isTrue);

      await GStorage.setting.put(SettingBoxKey.m3u8FixAd, true);
      // 非 direct
      final parse = PlayResolver.applyFixAd(const T4PlayResult(
        type: PlayType.parse,
        url: 'https://a.com/v/x.m3u8',
        parseUrl: 'https://jx.example.com/',
      ));
      expect(parse.url, 'https://a.com/v/x.m3u8');
      // 非 http
      final local = PlayResolver.applyFixAd(const T4PlayResult(
          type: PlayType.direct, url: 'file:///sdcard/a.m3u8'));
      expect(local.url, 'file:///sdcard/a.m3u8');
      // 非 m3u8 的 http 直链不动
      final mp4 = PlayResolver.applyFixAd(const T4PlayResult(
          type: PlayType.direct, url: 'https://a.com/v.mp4'));
      expect(mp4.url, 'https://a.com/v.mp4');
      // 本机回环地址（/file 转出的本地文件）主动豁免：再进 /fixad 只会多一跳
      for (final u in [
        'http://127.0.0.1:9978/file/storage/emulated/0/a.m3u8',
        'http://localhost:9978/file/sdcard/b.m3u8',
      ]) {
        final r = PlayResolver.applyFixAd(
            T4PlayResult(type: PlayType.direct, url: u));
        expect(r.url, u, reason: u);
      }
      // 网关未起
      LocalGatewayPort.value = null;
      final noPort = PlayResolver.applyFixAd(const T4PlayResult(
          type: PlayType.direct, url: 'https://a.com/v/x.m3u8'));
      expect(noPort.url, 'https://a.com/v/x.m3u8');
      LocalGatewayPort.value = 9978;
    });

    test('开 + m3u8：包裹 + rawUrl 存档 + headers 保留 + qualities 同包',
        () async {
      await GStorage.setting.put(SettingBoxKey.m3u8FixAd, true);
      final r = PlayResolver.applyFixAd(const T4PlayResult(
        type: PlayType.direct,
        url: 'https://a.com/v/x.m3u8',
        headers: {'Referer': 'https://a.com/'},
        qualities: [
          T4Quality(name: '标清', url: 'https://a.com/v/sd.m3u8'),
          // 上游已判 m3u8，qualities 一律包（混合画质 mp4 条目由 JS
          // 前置守卫原样透传，语义不坏）
          T4Quality(name: '高清mp4', url: 'https://a.com/v/hd.mp4'),
        ],
      ));
      expect(r.url.startsWith('http://127.0.0.1:9978/fixad?'), isTrue);
      expect(r.rawUrl, 'https://a.com/v/x.m3u8');
      expect(r.rawHeaders, {'Referer': 'https://a.com/'});
      // headers 保留（与 applyProxy 清空不同：ts 分片仍播放器直连）
      expect(r.headers, {'Referer': 'https://a.com/'});
      expect(r.qualities[0].url.startsWith('http://127.0.0.1:9978/fixad?'),
          isTrue);
      expect(r.qualities[1].url.startsWith('http://127.0.0.1:9978/fixad?'),
          isTrue);
    });

    test('已有 rawUrl 不覆盖且上游判定用 rawUrl（代理 URL 无明文 .m3u8）',
        () async {
      await GStorage.setting.put(SettingBoxKey.m3u8FixAd, true);
      final r = PlayResolver.applyFixAd(const T4PlayResult(
        type: PlayType.direct,
        // 改写后 URL 是 base64 参数形态，不含明文 .m3u8——判定必须走 rawUrl
        url: 'https://drpys.example.com/unified-proxy?form=base64&url=eyJh',
        rawUrl: 'https://orig.com/v/x.m3u8',
        rawHeaders: {'User-Agent': 'x'},
      ));
      expect(r.url.startsWith('http://127.0.0.1:9978/fixad?'), isTrue);
      // 包的是改写后 URL（fixad 拉代理地址取清单）
      expect(Uri.parse(r.url).queryParameters['url'],
          'https://drpys.example.com/unified-proxy?form=base64&url=eyJh');
      expect(r.rawUrl, 'https://orig.com/v/x.m3u8');
      expect(r.rawHeaders, {'User-Agent': 'x'});
    });

    test('applyPlayRewrites 双开关独立：代理模板关时 fixad 仍生效', () async {
      await GStorage.setting.put(SettingBoxKey.m3u8FixAd, true);
      // proxyPlayEnabled 默认关 → applyProxy 直通 → fixad 仍应包裹
      final r = PlayResolver.applyPlayRewrites(
        const T4PlayResult(
            type: PlayType.direct, url: 'https://a.com/v/x.m3u8'),
        'https://api.example.com',
      );
      expect(r.url.startsWith('http://127.0.0.1:9978/fixad?'), isTrue);
      expect(r.rawUrl, 'https://a.com/v/x.m3u8');
    });
  });

  group('/fixad 路由（裸 HttpServer 直挂 handler）', () {
    late HttpServer server;
    late String base;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0)
        ..listen((req) async {
          await FixAdService.instance.handle(req);
          await req.response.close();
        });
      base = 'http://127.0.0.1:${server.port}';
    });
    tearDown(() async {
      await server.close(force: true);
    });

    Future<HttpClientResponse> get(String path) async {
      final client = HttpClient();
      try {
        // path 已是编码态（url 参数经 encodeComponent），直接 parse——
        // 再过 encodeFull 会把 % 双重编码成 %25（server 端解码后非 http → 400）
        final req =
            await client.openUrl('GET', Uri.parse('$base$path'));
        req.followRedirects = false;
        return await req.close();
      } finally {
        client.close();
      }
    }

    test('缺 url → 400', () async {
      expect((await get('/fixad')).statusCode, 400);
    });

    test('非 http(s) url → 400（防 file:// 注入 JS req 读本地文件）',
        () async {
      final res = await get(
          '/fixad?url=${Uri.encodeComponent('file:///etc/passwd')}');
      expect(res.statusCode, 400);
      await res.drain<void>();
    });

    test('qjs 不可用（测试环境无 so）→ 302 mediaProxy 透传（播放不中断）',
        () async {
      final res = await get(
          '/fixad?url=${Uri.encodeComponent('https://a.com/v/x.m3u8')}');
      expect(res.statusCode, 302);
      final loc = res.headers.value(HttpHeaders.locationHeader) ?? '';
      expect(loc.startsWith('/mediaProxy?url='), isTrue,
          reason: '降级必须透传到 mediaProxy，Location=$loc');
      expect(loc.contains(Uri.encodeComponent('https://a.com/v/x.m3u8')),
          isTrue);
      await res.drain<void>();
    });
  });

  group('资产完整性', () {
    test('assets/qjs/fixad_m3u8.js 存在且 pubspec 已声明', () {
      final f = File('assets/qjs/fixad_m3u8.js');
      expect(f.existsSync(), isTrue, reason: 'JS 资产缺失');
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec.contains('assets/qjs/fixad_m3u8.js'), isTrue,
          reason: 'pubspec assets 未声明（目录声明不递归，单文件必须声明）');
    });

    test('eval 档适配完整：签名在，drpy 专属调用无残留', () {
      final src = File('assets/qjs/fixad_m3u8.js').readAsStringSync();
      expect(src.contains('function fixAdM3u8Ai'), isTrue);
      // 检测代码本体（剥 // 注释行——头部适配说明会提到被替换的写法）
      final code = src
          .split('\n')
          .where((l) => !l.trimLeft().startsWith('//'))
          .join('\n');
      // drpy request() 在 eval 档不可用（drpy2 模块作用域）——必须已换 req()
      expect(RegExp(r'[^.\w]request\(').hasMatch(code), isFalse,
          reason: '残留 drpy request() 调用——eval 档全局没有该函数');
      // ES2023 API 引擎不支持
      expect(code.contains('toReversed'), isFalse,
          reason: 'toReversed 是 ES2023 API，tvbox_native 引擎不支持');
      // 内联 urljoin 已就位（so 内置 URL 类实现）
      expect(src.contains('new URL(u, base)'), isTrue);
      // 前置守卫（非 m3u8 内容原样返回；master 不拦——走嵌套跟进+绝对化）
      expect(src.contains('#EXTM3U'), isTrue);
    });
  });
}
