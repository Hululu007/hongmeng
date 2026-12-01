// 源内容查询工具端到端单测（docs/agent/MCP-CAPABILITY-DESIGN.md §三）。
//
// 真 socket 往返：mock T4 接口 → SiteController 注册源 → 工具 execute →
// 校验返回 JSON。覆盖用户点名的缺口：**筛选分类元数据**、分类页 ext 筛选
// 参数真正编码进请求、详情解析出线路选集 URL、完整 PlayResolver 结果。
import 'dart:convert';
import 'dart:io';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/gateway/mcp_tool_registry.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import 'helpers/test_env.dart';

void main() {
  setUpAll(initTestEnv);

  late String base;
  late SiteController sites;
  late HttpServer server;

  /// 调用工具并把 text content 解析成 JSON（String 原样返回）
  Future<dynamic> call(String name, Map<String, dynamic> args) async {
    final tool = McpToolRegistry.byName(name);
    expect(tool, isNotNull, reason: '工具未注册: $name');
    final out = await tool!.execute(args);
    final text = out.content
        .where((c) => c['type'] == 'text')
        .map((c) => c['text'])
        .join('\n');
    if (out.isError) fail('$name 返回 isError: $text');
    return JsonUtils.parse(text) ?? text;
  }

  // mock 接口只起一次（tearDown 不能在用例开始后注册，故手工管理生命周期）
  setUpAll(() async {
    server = await HttpServer.bind('127.0.0.1', 0);
    base = 'http://127.0.0.1:${server.port}';
    server.listen((req) async {
      try {
        final q = req.uri.queryParameters;
        String body;
        if (q['filter'] == '1') {
          // 首页：分类 + 筛选元数据 + 推荐列表
          body = jsonEncode({
            'class': [
              {'type_id': '1', 'type_name': '电影'},
              {'type_id': '2', 'type_name': '剧集'},
            ],
            'filters': {
              '1': [
                {
                  'key': 'year',
                  'name': '年份',
                  'value': [
                    {'v': '2024', 'n': '2024'},
                    {'v': '2023', 'n': '2023'},
                  ],
                },
                {
                  'key': 'area',
                  'name': '地区',
                  'value': [
                    {'v': 'cn', 'n': '大陆'},
                  ],
                },
              ],
            },
            'list': [
              {'vod_id': 'r1', 'vod_name': '推荐片', 'vod_remarks': '更新至2'},
            ],
          });
        } else if (q['ac'] == 'list') {
          // 分类页：把 ext 原样回显，便于断言编码正确
          body = jsonEncode({
            'pagecount': 3,
            'list': [
              {
                'vod_id': 'c${q['pg']}',
                'vod_name': '分类片-${q['t']}',
                'vod_remarks': 'ext=${q['ext'] ?? ''}',
              },
            ],
          });
        } else if (q['ac'] == 'detail') {
          body = jsonEncode({
            'list': [
              {
                'vod_id': 'v1',
                'vod_name': '测试片',
                'vod_year': '2024',
                'vod_area': '大陆',
                'vod_play_from': '线路A\$\$\$线路B',
                'vod_play_url':
                    '第1集\$http://cdn/1.m3u8#第2集\$http://cdn/2.m3u8\$\$\$第1集\$http://cdn/b1.m3u8',
              }
            ],
          });
        } else if (q.containsKey('play')) {
          body = jsonEncode({
            'parse': 0,
            'url': 'http://cdn/direct.m3u8',
            'header': {'Referer': 'http://x/'},
          });
        } else if (q['wd'] != null) {
          body = jsonEncode({
            'list': [
              {'vod_id': 's1', 'vod_name': '搜到-${q['wd']}'},
            ],
          });
        } else {
          body = jsonEncode({'list': []});
        }
        req.response.headers.contentType =
            ContentType('application', 'json', charset: 'utf-8');
        req.response.write(body);
      } catch (_) {
        req.response.statusCode = 500;
      }
      await req.response.close();
    });
  });

  tearDownAll(() async {
    await server.close(force: true);
  });

  setUp(() async {
    await resetBoxes(const ['site', 'setting']);
    Get.reset();
    sites = Get.put(SiteController());
    sites
      ..addSite(T4Site(
        key: 'mock',
        name: 'Mock源',
        api: '$base/api',
        searchable: 1,
        filterable: 1,
      ))
      ..setCurrent(sites.byKey('mock'));
  });

  tearDown(() async {
    Get.reset();
    await resetBoxes(const ['site', 'setting']);
  });

  group('筛选分类（用户点名缺口）', () {
    test('site_home 同时返回分类与筛选元数据', () async {
      final r = await call('site_home', {'siteKey': 'mock'});
      expect(r['classes'], hasLength(2));
      expect(r['filterClassCount'], 1);
      final filters = r['filters'] as Map;
      final groups = filters['1'] as List;
      expect(groups, hasLength(2));
      final year = groups.first as Map;
      expect(year['key'], 'year');
      expect(year['name'], '年份');
      final opts = year['options'] as List;
      expect(opts, hasLength(2));
      expect((opts.first as Map)['value'], '2024');
      expect((opts.first as Map)['label'], '2024');
      expect(r['list'], hasLength(1));
    });

    test('site_filters：省略 tid = 全部；给 tid = 只回该组（含 found）', () async {
      final all = await call('site_filters', {'siteKey': 'mock'});
      expect((all['filters'] as Map).containsKey('1'), isTrue);
      expect(all['classes'], hasLength(2));

      final one = await call('site_filters', {'siteKey': 'mock', 'tid': '1'});
      expect(one['found'], isTrue);
      expect(one['groups'], hasLength(2));

      final none = await call('site_filters', {'siteKey': 'mock', 'tid': '2'});
      expect(none['found'], isFalse);
      expect(none['groups'], isEmpty, reason: '未声明的分类恒回空组表');
    });

    test('site_category：ext 编码进请求（base64 JSON），分页与 hasNext 正确', () async {
      final r = await call('site_category', {
        'siteKey': 'mock',
        'tid': '1',
        'pg': '1',
        'ext': {'year': '2024', 'area': 'cn'},
      });
      expect(r['page'], 1);
      expect(r['hasNext'], isTrue, reason: 'pagecount=3 且 pg=1');
      expect(r['ext'], {'year': '2024', 'area': 'cn'});
      final item = (r['list'] as List).first as Map;
      expect(item['vod_id'], 'c1');
      // 服务端回显 ext：解码后应与传入一致
      final encoded = (item['vod_remarks'] as String).substring(4);
      final decoded = jsonDecode(utf8.decode(base64Decode(encoded))) as Map;
      expect(decoded['year'], '2024');
      expect(decoded['area'], 'cn');
    });

    test('site_category：不传 ext 时请求不带 ext 参数', () async {
      final r = await call('site_category', {'siteKey': 'mock', 'tid': '2'});
      final item = (r['list'] as List).first as Map;
      expect(item['vod_remarks'], 'ext=');
    });
  });

  group('详情与播放', () {
    test('site_detail：解析出线路与每集 URL（两线路集数不同）', () async {
      final r = await call('site_detail', {'siteKey': 'mock', 'vodId': 'v1'});
      expect(r['vod_name'], '测试片');
      expect(r['vod_year'], '2024');
      expect(r['lineCount'], 2);
      final lines = r['lines'] as List;
      final l0 = lines[0] as Map;
      expect(l0['name'], '线路A');
      final eps0 = l0['episodes'] as List;
      expect(eps0, hasLength(2));
      expect((eps0[0] as Map)['name'], '第1集');
      expect((eps0[0] as Map)['url'], 'http://cdn/1.m3u8');
      expect((eps0[1] as Map)['index'], 1);
      final l1 = lines[1] as Map;
      expect((l1['episodes'] as List), hasLength(1));
      // 默认不带原始串
      expect(r.containsKey('play_from'), isFalse);
    });

    test('site_detail：includeRaw 附带原始 play_from/play_url', () async {
      final r = await call('site_detail',
          {'siteKey': 'mock', 'vodId': 'v1', 'includeRaw': true});
      expect(r['play_from'], contains('线路A'));
      expect(r['play_url'], contains('http://cdn/1.m3u8'));
    });

    test('site_play：默认走完整解析（type/url/headers）', () async {
      final r = await call('site_play', {
        'siteKey': 'mock',
        'playUrl': 'http://cdn/1.m3u8',
      });
      expect(r['type'], 'direct');
      expect(r['url'], 'http://cdn/direct.m3u8');
      expect((r['headers'] as Map)['Referer'], 'http://x/');
      expect(r['hasLrc'], isFalse);
    });

    test('site_play：raw=true 回源原始响应', () async {
      final r = await call('site_play', {
        'siteKey': 'mock',
        'playUrl': 'http://cdn/1.m3u8',
        'raw': true,
      });
      expect(r['parse'], 0);
      expect(r['url'], 'http://cdn/direct.m3u8');
    });
  });

  group('搜索与测活', () {
    test('site_search：单源搜索带回关键词条目', () async {
      final r = await call('site_search', {'siteKey': 'mock', 'wd': '爱'});
      expect(r['count'], 1);
      final item = (r['list'] as List).first as Map;
      expect(item['vod_name'], '搜到-爱');
    });

    test('site_search_all：只搜可搜索源，按命中数排序并带回执', () async {
      sites.addSite(T4Site(
        key: 'nosearch',
        name: '不可搜源',
        api: '$base/api',
        searchable: 0,
      ));
      final r = await call('site_search_all', {'wd': '爱', 'limit': 5});
      expect(r['siteCount'], 1, reason: '不可搜索源应被排除');
      expect(r['okCount'], 1);
      final rows = r['results'] as List;
      expect((rows.first as Map)['siteKey'], 'mock');
      expect((rows.first as Map)['count'], 1);
    });

    test('site_ping：返回 ok 与耗时', () async {
      final r = await call('site_ping', {'siteKey': 'mock'});
      expect(r['ok'], isTrue);
      expect(r['costMs'], isA<int>());
    });

    test('未知源：所有站点类工具统一报错', () {
      final tool = McpToolRegistry.byName('site_home')!;
      expect(
        () => tool.execute({'siteKey': 'nope'}),
        throwsA(isA<StateError>()),
      );
    });
  });
}
