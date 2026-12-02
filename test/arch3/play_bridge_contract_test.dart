import 'dart:convert' show jsonEncode;
import 'dart:io' show ContentType, HttpServer;

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/t4/play_resolver.dart' show PlayResolver;
import 'package:ds_player/services/t4/t4_client.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_env.dart';

/// 播放桥修复契约（2026-12-02 播放诊断 G2/G3/G6/G7；
/// docs/SOURCE-COMPAT.md #32~#35）：
/// - G2：header 为非 JSON 的「Key: Value」逐行字符串时不得整段丢弃
/// - G3：detail 只给 vod_play_url、不给 vod_play_from 时必须有线路
/// - G6：playerContent 未给 url 时不得拿集 id 冒充直链
/// - G7：vod_play_from/vod_play_url 为 List 形态时按 $$$ 归一，
///   零集线路不展示
class _MockServer {
  late final HttpServer server;
  late final String base;

  Future<void> start() async {
    server = await HttpServer.bind('127.0.0.1', 0);
    base = 'http://127.0.0.1:${server.port}';
    server.listen((req) async {
      final play = req.uri.queryParameters['play'] ?? '';
      String body;
      if (play == 'hdr_lines') {
        // jar 蜘蛛辅助方法拼装的行式字符串头（G2 病型）
        body = jsonEncode({
          'parse': 0,
          'url': 'http://cdn.example/v.m3u8',
          'header': 'User-Agent: UA-Line\nReferer: http://ref.example/',
        });
      } else if (play == 'hdr_json_ws') {
        // JSON 字符串头带前导空白（旧逻辑 startsWith('{') 判死）
        body = jsonEncode({
          'parse': 0,
          'url': 'http://cdn.example/v.m3u8',
          'header': ' {"User-Agent": "UA-J"}',
        });
      } else if (play == 'hdr_garbage') {
        // 拆不出任何 K:V 的字符串头：忽略但不崩、直链照常
        body = jsonEncode({
          'parse': 0,
          'url': 'http://cdn.example/v.m3u8',
          'header': 'not-a-header',
        });
      } else if (play == 'no_url' || play.contains('x.m3u8')) {
        // playerContent 无 url、无 parse/jx/js（G6 病型）；
        // x.m3u8 支供「playUrl 本身是媒体直链」用例走同一条尾部兜底
        body = jsonEncode({'url': ''});
      } else {
        body = jsonEncode({'parse': 0, 'url': 'http://cdn.example/v.m3u8'});
      }
      req.response.headers.contentType =
          ContentType('application', 'json', charset: 'utf-8');
      req.response.write(body);
      await req.response.close();
    });
  }

  Future<void> stop() => server.close(force: true);
}

void main() {
  late _MockServer mock;

  setUpAll(() async {
    await initTestEnv();
    mock = _MockServer();
    await mock.start();
  });

  tearDownAll(() => mock.stop());

  PlayResolver resolver() =>
      PlayResolver(T4Client(T4Site(key: 'src', name: 'src', api: mock.base)));

  group('G2 字符串 header', () {
    test('行式「Key: Value」字符串头被拆解注入', () async {
      final result = await resolver().resolve(playUrl: 'hdr_lines');
      expect(result.headers['User-Agent'], 'UA-Line');
      expect(result.headers['Referer'], 'http://ref.example/');
    });

    test('带前导空白的 JSON 字符串头被解析', () async {
      final result = await resolver().resolve(playUrl: 'hdr_json_ws');
      expect(result.headers['User-Agent'], 'UA-J');
    });

    test('无头形态字符串被忽略且不影响直链', () async {
      final result = await resolver().resolve(playUrl: 'hdr_garbage');
      expect(result.headers, isEmpty);
      expect(result.url, 'http://cdn.example/v.m3u8');
    });
  });

  group('G6 无 url 不冒充直链', () {
    test('playUrl 为集 id 且源未给 url → 明确失败', () async {
      await expectLater(
        resolver().resolve(playUrl: 'no_url'),
        throwsA(isA<FormatException>()),
      );
    });

    test('playUrl 本身是媒体直链且源未给 url → 兜底直用', () async {
      final result =
          await resolver().resolve(playUrl: 'http://cdn.example/x.m3u8');
      expect(result.url, 'http://cdn.example/x.m3u8');
    });
  });

  group('G3/G7 线路解析（T4Vod）', () {
    test('只给 vod_play_url 时合成默认线路与选集', () {
      final vod = T4Vod.fromJson({
        'vod_id': '1',
        'vod_name': '示例',
        'vod_play_url': '第1集\$http://a/1.m3u8#第2集\$http://a/2.m3u8',
      });
      expect(vod.lines, hasLength(1));
      expect(vod.lines.single.name, '默认线路');
      expect(vod.lines.single.episodes, hasLength(2));
      expect(vod.lines.single.episodes.first.url, 'http://a/1.m3u8');
    });

    test('vod_play_from/url 为 List 时按 \$\$\$ 归一成多线路', () {
      final vod = T4Vod.fromJson({
        'vod_id': '1',
        'vod_name': '示例',
        'vod_play_from': ['线路A', '线路B'],
        'vod_play_url': ['第1集\$http://a/1.m3u8', '第1集\$http://b/1.m3u8'],
      });
      expect(vod.lines, hasLength(2));
      expect(vod.lines[0].name, '线路A');
      expect(vod.lines[1].name, '线路B');
      expect(vod.lines[1].episodes.single.url, 'http://b/1.m3u8');
    });

    test('空组线路不展示', () {
      final vod = T4Vod.fromJson({
        'vod_id': '1',
        'vod_name': '示例',
        'vod_play_from': 'A\$\$\$B',
        'vod_play_url': '第1集\$http://a/1.m3u8\$\$\$',
      });
      expect(vod.lines, hasLength(1));
      expect(vod.lines.single.name, 'A');
    });
  });
}
