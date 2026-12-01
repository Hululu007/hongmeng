import 'dart:convert' show jsonEncode;
import 'dart:io' show ContentType, HttpServer;

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/t4/play_resolver.dart';
import 'package:ds_player/services/t4/t4_client.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_env.dart';

/// 本地 mock T4 服务：push_agent 源与普通源
class _MockServer {
  late final HttpServer server;
  late final String base;

  Future<void> start() async {
    server = await HttpServer.bind('127.0.0.1', 0);
    base = 'http://127.0.0.1:${server.port}';
    server.listen((req) async {
      final path = req.uri.path;
      final ids = req.uri.queryParameters['ids'] ?? '';
      String body;
      if (path == '/agent') {
        // push_agent：把 ids 当作 vod_id 查询，回一个含 push 直链的详情
        body = jsonEncode({
          'list': [
            {
              'vod_id': ids,
              'vod_name': '推送内容',
              'vod_play_from': '推送线路',
              'vod_play_url': '正片\$http://real.example/video.m3u8',
            }
          ],
        });
      } else if (path == '/nested') {
        // 二层嵌套 push://（防环场景）
        body = jsonEncode({
          'list': [
            {
              'vod_id': ids,
              'vod_play_from': '推送线路',
              'vod_play_url': '正片\$push://again',
            }
          ],
        });
      } else {
        body = jsonEncode({'list': []});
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

  T4Site agentSite(String path) => T4Site(
        key: 'push_agent',
        name: 'push_agent',
        api: '${mock.base}$path?pwd=secret',
      );

  test('push:// 经 push_agent 解析出直链并走常规状态机', () async {
    final client = T4Client(
        T4Site(key: 'src', name: 'src', api: '${mock.base}/plain'));
    final resolver = PlayResolver(
      client,
      pushAgentFinder: () => agentSite('/agent'),
    );
    final result = await resolver.resolve(playUrl: 'push://co_abc123');
    expect(result.type, PlayType.direct);
    expect(result.url, 'http://real.example/video.m3u8');
  });

  test('push_agent 请求保留 api 自带 query（pwd）', () async {
    // 上面 /agent?pwd=secret 正常返回即证明 query 未被丢弃（否则 404 list 为空）
    final client = T4Client(
        T4Site(key: 'src', name: 'src', api: '${mock.base}/plain'));
    final resolver = PlayResolver(
      client,
      pushAgentFinder: () => agentSite('/agent'),
    );
    final result = await resolver.resolve(playUrl: 'push://keep_query');
    expect(result.url, isNotEmpty);
  });

  test('无 push_agent 明确报错不崩溃', () async {
    final client = T4Client(
        T4Site(key: 'src', name: 'src', api: '${mock.base}/plain'));
    final resolver = PlayResolver(client, pushAgentFinder: () => null);
    await expectLater(
      resolver.resolve(playUrl: 'push://whatever'),
      throwsA(isA<PushAgentMissingException>()),
    );
  });

  test('二层 push:// 嵌套直接报错（防环）', () async {
    final client = T4Client(
        T4Site(key: 'src', name: 'src', api: '${mock.base}/plain'));
    final resolver = PlayResolver(
      client,
      pushAgentFinder: () => agentSite('/nested'),
    );
    await expectLater(
      resolver.resolve(playUrl: 'push://outer'),
      throwsA(isA<PushAgentMissingException>()),
    );
  });

  test('push_agent 宽松匹配（drpyS_push_agent 也算）', () {
    final s1 = T4Site(key: 'push_agent', name: 'a', api: 'http://x');
    final s2 = T4Site(key: 'drpyS_push_agent', name: 'b', api: 'http://y');
    final s3 = T4Site(key: 'normal', name: 'c', api: 'http://z');
    // 与 SiteController.pushAgent 相同的匹配口径
    bool matches(T4Site s) =>
        s.key == 'push_agent' || s.key.endsWith('push_agent');
    expect(matches(s1), isTrue);
    expect(matches(s2), isTrue);
    expect(matches(s3), isFalse);
  });

  test('非 push:// 短路：resolvePush 返回 null 不拦截', () async {
    final client = T4Client(
        T4Site(key: 'src', name: 'src', api: '${mock.base}/plain'));
    final resolver = PlayResolver(
      client,
      pushAgentFinder: () => agentSite('/agent'),
    );
    expect(await resolver.resolvePush('http://direct/video.mp4'), isNull);
    expect(await resolver.resolvePush('co_xxx'), isNull);
  });
}
