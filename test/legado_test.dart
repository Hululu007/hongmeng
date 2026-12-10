/// 多源合映 legado 批契约测试：真书源夹具解析、规则求值（CSS /
/// JSONPath / 正则 / URL 模板）、四链解析（假 HTTP）、novel://
/// 载荷与 DS PlayResolver 的跨层契约、导入落账（去重 / type 分发
/// / 拒收中文原因 / 卸载）、intake 嗅探路由。
///
/// 本机无 Flutter 工具链时未执行，待 CI 跑：
///   flutter test --no-pub test/legado_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;

import 'package:ds_player/services/fxp_plugin/plugin_intake_service.dart';
import 'package:ds_player/services/legado/legado_client.dart';
import 'package:ds_player/services/legado/legado_gbk.dart';
import 'package:ds_player/services/legado/legado_rules.dart';
import 'package:ds_player/services/legado/legado_source.dart';
import 'package:ds_player/services/legado/legado_store.dart';
import 'package:ds_player/services/t4/play_resolver.dart';
import 'package:ds_player/utils/json_utils.dart';

void main() {
  group('真书源夹具（哔哩轻小说）', () {
    test('数组形态解析出 LegadoSource 全字段', () {
      final text =
          File('test/fixtures/legado/bilinovel.json').readAsStringSync();
      final decoded = JsonUtils.parse(text);
      expect(decoded, isList);
      final source = LegadoSource(
        (decoded as List).first as Map<String, dynamic>,
      );
      expect(source.name, '哔哩轻小说');
      expect(source.url, 'https://www.bilinovel.com');
      expect(source.sourceType, 0);
      expect(source.searchUrl, isNotEmpty);
      expect(source.ruleSearch['bookList'], isNotNull);
      expect(source.ruleContent['content'], isNotNull);
    });
  });

  group('规则求值', () {
    test('CSS 链 + 提取词 + 正则替换', () {
      final doc = html_parser.parse(
        '<div class="book"><a href="/b/1"> 某某书 第3版 </a></div>',
      );
      final v = legadoEvalCssText(doc, r'class.book@a@text##第\d+版##');
      expect(v, '某某书');
      final href = legadoEvalCssText(doc, 'class.book@a@href');
      expect(href, '/b/1');
      final list = legadoEvalCssList(doc, 'class.book');
      expect(list, hasLength(1));
    });

    test('JSONPath 子集：点分段 / 下标 / 通配', () {
      final data = JsonUtils.parse(
        '{"data":{"list":[{"name":"甲"},{"name":"乙"}],"total":2}}',
      );
      expect(legadoEvalJson(data, r'$.data.total'), 2);
      final names = legadoEvalJson(data, r'$.data.list[*]');
      expect(names, isList);
      expect((names as List).length, 2);
      expect(legadoJsonSubValue(names.first, 'name'), '甲');
      expect(legadoEvalJson(data, r'$.data.missing'), isNull);
    });

    test('URL 模板填充', () {
      // {{key}} 是查询参数编码（legadoFillUrl 文档口径，与凡人
      // 原版一致）：空格编码为 + 而非 %20，原期望写错
      // （Run 3 CI 实败，2026-12-02 接手批按实现口径改）。
      expect(
        legadoFillUrl('https://x/s?wd={{key}}&p={{page}}', key: 'a b', page: 2),
        'https://x/s?wd=a+b&p=2',
      );
      expect(legadoFillUrl('/p/{{page-1}}', page: 1), '/p/0');
    });

    test('GBK 解码：中 = D6 D0，文 = CE C4', () {
      expect(gbkDecode([0xD6, 0xD0, 0xCE, 0xC4]), '中文');
      // Content-Type 声明 GBK 时 decodeHttpBody 走 GBK 分流
      expect(
        decodeHttpBody(
          [0xD6, 0xD0, 0xCE, 0xC4],
          contentType: 'text/html; charset=gbk',
        ),
        '中文',
      );
    });
  });

  group('四链解析（假 HTTP）', () {
    LegadoSource htmlSource() => LegadoSource({
          'bookSourceName': '假书站',
          'bookSourceUrl': 'https://fake.example',
          'bookSourceType': 0,
          'searchUrl': '/search?wd={{key}}',
          'ruleSearch': {
            'bookList': 'class.item',
            'name': 'class.t@text',
            'author': 'class.a@text',
            'coverUrl': 'img@src',
            'bookUrl': 'a@href',
          },
          'ruleBookInfo': {
            'name': 'h1@text',
            'coverUrl': 'img.cover@src',
            'tocUrl': 'a.toc@href',
          },
          'ruleToc': {
            'chapterList': 'class.ch',
            'chapterName': 'a@text',
            'chapterUrl': 'a@href',
          },
          'ruleContent': {'content': 'id.content@text'},
        });

    http.Client fakeClient() {
      // 中文响应体必须走字节构造：http.Response(String) 默认
      // latin1 编码，中文字符在构造期就抛（Run 3 CI 实败点，
      // 2026-12-02 接手批改字节形态并声明 utf-8）。
      http.Response html(String body) => http.Response.bytes(
            utf8.encode(body),
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
      return http_testing.MockClient((request) async {
        final path = request.url.path;
        if (path == '/search') {
          return html(
            '<div class="item"><a href="/book/1">链</a>'
            '<span class="t">测试之书</span><span class="a">作者甲</span>'
            '<img src="/c1.jpg"></div>',
          );
        }
        if (path == '/book/1') {
          return html(
            '<h1>测试之书</h1><img class="cover" src="/cover.jpg">'
            '<a class="toc" href="/book/1/toc">目录</a>',
          );
        }
        if (path == '/book/1/toc') {
          return html(
            '<div class="ch"><a href="/read/1">第一章 起始</a></div>'
            '<div class="ch"><a href="/read/2">第二章 推进</a></div>',
          );
        }
        if (path == '/read/1') {
          return html(
            '<div id="content">这是第一章的正文内容。</div>',
          );
        }
        return http.Response('not found', 404);
      });
    }

    test('搜索 → 详情目录 → 正文 novel:// 载荷过 PlayResolver 契约', () async {
      final client = LegadoContentClient('k', htmlSource(), client: fakeClient());
      final found = await client.search('测试');
      expect(found, hasLength(1));
      expect(found.first.title, '测试之书');
      expect(found.first.id, 'https://fake.example/book/1');
      expect(found.first.remark, '作者甲');
      expect(found.first.cover, 'https://fake.example/c1.jpg');

      final detail = await client.detail(found.first.id);
      expect(detail.title, '测试之书');
      expect(detail.cover, 'https://fake.example/cover.jpg');
      expect(detail.chapters, hasLength(2));
      expect(detail.chapters.first.title, '第一章 起始');

      final play = await client.playSource(detail.chapters.first);
      expect(play.url, startsWith('novel://'));
      // 跨层契约：DS 阅读器就是这样解析载荷的
      final payload = PlayResolver.parseNovelPayload(play.url);
      expect(payload.content, contains('第一章的正文内容'));
    });

    test('JSON 源搜索走 JSONPath 规则', () async {
      final source = LegadoSource({
        'bookSourceName': '假接口站',
        'bookSourceUrl': 'https://api.example',
        'bookSourceType': 0,
        'searchUrl': '/s?wd={{key}}',
        'ruleSearch': {
          'bookList': r'$.data.books[*]',
          'name': 'title',
          'bookUrl': 'link',
        },
      });
      final client = LegadoContentClient(
        'k',
        source,
        client: http_testing.MockClient((request) async {
          return http.Response(
            jsonEncode({
              'data': {
                'books': [
                  {'title': '接口之书', 'link': '/b/9'},
                ],
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final found = await client.search('接口');
      expect(found, hasLength(1));
      expect(found.first.title, '接口之书');
      expect(found.first.id, 'https://api.example/b/9');
    });

    test('听书型正文取首个 http 行作音频直链', () async {
      final source = LegadoSource({
        'bookSourceName': '假听书站',
        'bookSourceUrl': 'https://audio.example',
        'bookSourceType': 1,
        'ruleContent': {'content': 'id.content@text'},
      });
      final client = LegadoContentClient(
        'k',
        source,
        client: http_testing.MockClient((request) async {
          return http.Response(
            '<div id="content">https://cdn.example/ep1.mp3</div>',
            200,
          );
        }),
      );
      final play = await client.playSource(
        const LegadoChapter(id: 'https://audio.example/read/1', title: '第一集'),
      );
      expect(play.url, 'https://cdn.example/ep1.mp3');
    });
  });

  group('导入落账', () {
    late Directory support;

    setUp(() async {
      support = await Directory.systemTemp.createTemp('legado_test_');
      LegadoStore.debugSupportDirectoryProvider = () async => support;
    });

    tearDown(() async {
      LegadoStore.debugSupportDirectoryProvider = null;
      if (await support.exists()) await support.delete(recursive: true);
    });

    Map<String, dynamic> entry(String name, String url, int type) => {
          'bookSourceName': name,
          'bookSourceUrl': url,
          'bookSourceType': type,
          'searchUrl': '/s?wd={{key}}',
          'ruleSearch': {'bookList': 'class.item'},
        };

    test('批量导入：分发 category、去重、拒收给中文原因', () async {
      final text = jsonEncode([
        entry('小说甲', 'https://a.example', 0),
        entry('听书乙', 'https://b.example', 1),
        entry('漫画丙', 'https://c.example', 2),
        entry('视频丁', 'https://d.example', 4),
        entry('下载戊', 'https://e.example', 3),
        {'bookSourceUrl': 'https://noname.example'},
        'not-a-map',
      ]);
      final outcome = await LegadoStore.instance.importFromJsonText(text);
      expect(outcome.added, hasLength(3));
      expect(outcome.skipped, hasLength(4));
      final reasons = outcome.skipped.map((s) => s.reason).join('；');
      expect(reasons, contains('视频型书源'));
      expect(reasons, contains('下载型书源'));
      expect(reasons, contains('缺少书源名或书源地址'));
      expect(reasons, contains('不是书源对象'));

      final account = await LegadoStore.instance.readAccount();
      expect(account, hasLength(3));
      final byName = {for (final r in account) r.name: r};
      expect(byName['小说甲']!.category, '小说');
      expect(byName['听书乙']!.category, '听书');
      expect(byName['漫画丙']!.category, '漫画');
      expect(byName['小说甲']!.siteKey, startsWith('legado_'));
      // 站行形状：sourceType 路由与 ext 文件路径
      final site = byName['小说甲']!.toSite('/tmp/x.json');
      expect(site.sourceType, 'legado');
      expect(site.category, '小说');
      expect(site.isLegado, isTrue);
      // 源文件已落盘
      final stored = File(
        '${support.path}/imported_legado/${byName['小说甲']!.file}',
      );
      expect(await stored.exists(), isTrue);

      // 重复导入同名同址 → 更新而非新增
      final again = await LegadoStore.instance.importFromJsonText(text);
      expect(again.added, isEmpty);
      expect(again.updated, hasLength(3));
      expect(await LegadoStore.instance.readAccount(), hasLength(3));
    });

    test('全坏批量抛 StateError；卸载摘净', () async {
      await expectLater(
        LegadoStore.instance.importFromJsonText(
          jsonEncode([entry('视频丁', 'https://d.example', 4)]),
        ),
        throwsStateError,
      );
      final ok = await LegadoStore.instance.importFromJsonText(
        jsonEncode([entry('小说甲', 'https://a.example', 0)]),
      );
      final key = ok.added.first.siteKey;
      expect(await LegadoStore.instance.removeBySiteKey(key), isTrue);
      expect(await LegadoStore.instance.readAccount(), isEmpty);
      expect(await LegadoStore.instance.removeBySiteKey(key), isFalse);
    });

    test('真夹具整包导入', () async {
      final text =
          File('test/fixtures/legado/bilinovel.json').readAsStringSync();
      final outcome = await LegadoStore.instance.importFromJsonText(text);
      expect(outcome.usable, greaterThanOrEqualTo(1));
      final account = await LegadoStore.instance.readAccount();
      expect(account.any((r) => r.name == '哔哩轻小说'), isTrue);
    });
  });

  group('intake 嗅探', () {
    test('书源 JSON 命中 legado、普通配置不误吞', () {
      final bookBytes = File(
        'test/fixtures/legado/bilinovel.json',
      ).readAsBytesSync();
      expect(PluginIntakeService.sniff('sources.json', bookBytes), 'legado');
      final cfgBytes = utf8.encode('{"sites":[{"key":"x","name":"y"}]}');
      expect(PluginIntakeService.sniff('config.json', cfgBytes), isNull);
    });
  });
}
