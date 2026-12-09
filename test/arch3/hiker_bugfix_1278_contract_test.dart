/// 番茄 12.58→12.78 海阔 bug 四件移植契约（2026-12-09）：
/// A1 分类模板整条代入＋fetch 剥 ## 尾巴＋网格代次守卫
/// （SOURCE-COMPAT #53，12.72）；A2 短云码超时按体积放宽＋
/// 网络层重试（#54，12.64）；A12 pagecount=0 分页语义
/// （#55，12.74）；A3 folder 下钻元信息＋@rule 子页目录
/// 求值（#56，12.68）。
/// 行为实证在工地 sim（Dart 纯逻辑＋Node 垫片 fetch 实跑，
/// 报告 REPORT_HIKER_BUGFIX_1278.md）；本文件待 CI 跑：
///   flutter test --no-pub test/arch3/hiker_bugfix_1278_contract_test.dart
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;

import 'package:ds_player/common/widgets/paged.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/hiker_plugin/hiker_cloud6.dart';
import 'package:ds_player/services/hiker_plugin/hiker_engine_client.dart';
import 'package:ds_player/services/hiker_plugin/hiker_prelude.dart';
import 'package:ds_player/services/hiker_plugin/hiker_rule.dart';
import 'package:ds_player/services/hiker_plugin/hiker_runtime.dart';
import 'package:ds_player/services/qjs_plugin/hiker_eval.dart';
import 'package:ds_player/utils/json_utils.dart';

HikerRuntime _runtime(
  Map<String, Object?> ruleMap, {
  HikerEvalFn? evalFn,
}) {
  return HikerRuntime(
    ruleId: 'test',
    rule: HikerRule.parse(JsonUtils.encode(ruleMap)),
    filesRoot: '/tmp',
    evalFn: evalFn ??
        (script, {tail, timeout = const Duration(seconds: 45)}) async =>
            const HikerEvalOutcome(kind: 'result', payload: '[]'),
  );
}

void main() {
  group('A1 分类模板整条代入（#53）', () {
    test('路径模板：两分类 MY_URL 不同且无 ## 尾巴', () {
      final rt = _runtime({
        'title': '模板站',
        'url': 'https://site.example.com/list/fyclass/fypage.html',
        'find_rule': '.list&&a&&Text;a&&href',
      });
      expect(rt.urlFor('dianying', 1),
          'https://site.example.com/list/dianying/1.html');
      expect(rt.urlFor('dianshiju', 2),
          'https://site.example.com/list/dianshiju/2.html');
      expect(rt.urlFor('dianying', 1).contains('##'), isFalse);
    });

    test('查询模板与 fypage 偏移/步长/firstPage 代入', () {
      final rt = _runtime({
        'title': '查询站',
        'url': 'https://site.example.com/vod/?type=fyclass&page=fypage',
        'find_rule': 'js:setResult([]);',
      });
      expect(rt.urlFor('2', 3), 'https://site.example.com/vod/?type=2&page=3');
      expect(
        HikerRuntime.substituteTemplate(
          'https://s/list/fyclass/fypage@0@*20@.html',
          cls: 'a',
          page: 3,
        ),
        'https://s/list/a/40.html',
      );
      expect(
        HikerRuntime.substituteTemplate(
          'https://s/list/fypage@-1.html',
          cls: '',
          page: 3,
        ),
        'https://s/list/2.html',
      );
      expect(
        HikerRuntime.substituteTemplate(
          '[firstPage=https://s/home.html]https://s/list/fypage.html',
          cls: '',
          page: 1,
        ),
        'https://s/home.html',
      );
      expect(
        HikerRuntime.substituteTemplate(
          '[firstPage=https://s/home.html]https://s/list/fypage.html',
          cls: '',
          page: 2,
        ),
        'https://s/list/2.html',
      );
    });

    test('hiker://empty 分段模板代入后仍是分段形态（鉴黄师口径）', () {
      final rt = _runtime({
        'title': '分段站',
        'url': 'hiker://empty##fyclass##fypage',
        'find_rule': 'js:setResult([]);',
      });
      expect(rt.urlFor('guzhuang', 2), 'hiker://empty##guzhuang##2');
      // 非模板 hiker:// 地址原样返回
      expect(
        HikerRuntime.substituteTemplate('hiker://page/detail',
            cls: 'a', page: 1),
        'hiker://page/detail',
      );
    });

    test('搜索址裸 fypage 代入、** 换编码关键词', () async {
      final scripts = <String>[];
      final rt = _runtime(
        {
          'title': '搜索站',
          'url': 'https://site.example.com/',
          'search_url': 'https://site.example.com/search/**?page=fypage',
          'find_rule': 'js:setResult([]);',
          'searchFind': 'js:setResult([]);',
        },
        evalFn: (script, {tail, timeout = const Duration(seconds: 45)}) async {
          scripts.add(script);
          return const HikerEvalOutcome(kind: 'result', payload: '[]');
        },
      );
      await rt.search('abc def', 2);
      expect(scripts.single, contains('/search/abc%20def?page=2'));
    });

    test('垫片 fetch 剥 ## 分段尾巴（字符串锚点，实跑见 sim）', () {
      expect(hikerPreludeJs, contains("url.indexOf('##')"));
      expect(hikerPreludeJs, contains('segAt'));
    });
  });

  group('A1 网格切分类代次守卫（#53）', () {
    test('loadMore 在途切分类：旧翻页响应不追加进新列表', () async {
      final gate = Completer<PagedResult<int>>();
      final c = _GenController(gate);
      await c.reload();
      expect(c.list, [1, 2]);
      final more = c.loadMore();
      // 切分类：新 reload 先完成
      c.page1 = const PagedResult([9], hasNext: false);
      await c.reload();
      expect(c.list, [9]);
      // 旧翻页晚回来：丢弃
      gate.complete(const PagedResult([3], hasNext: true));
      await more;
      expect(c.list, [9]);
      expect(c.loadMoreState.value, 0);
    });
  });

  group('A2 短云码超时与重试（#54）', () {
    test('超时按体积：下限 30、上限 150', () {
      expect(HikerCloud6Upload.uploadTimeoutFor(0),
          const Duration(seconds: 30));
      expect(HikerCloud6Upload.uploadTimeoutFor(100 * 1024),
          const Duration(seconds: 55));
      expect(HikerCloud6Upload.uploadTimeoutFor(10 * 1024 * 1024),
          const Duration(seconds: 150));
    });

    HikerRule rule() => HikerRule.parse(JsonUtils.encode({
          'title': '大规则',
          'url': 'https://site.example.com/',
          'find_rule': 'js:setResult([]);',
        }));

    test('5xx 后重试成功；data 包裹形态认', () async {
      var calls = 0;
      final client = http_testing.MockClient((request) async {
        calls++;
        if (calls == 1) return http.Response('err', 503);
        return http.Response(
          jsonEncode({
            'return_code': 0,
            'data': {'path': 'abc123', 'password': 'pw'},
          }),
          200,
        );
      });
      final code = await HikerCloud6Upload(client: client)
          .uploadCloud6ShareCode(rule(), retryDelay: Duration.zero);
      expect(code, '云6oooole/xxxxxx/abc123@pw');
      expect(calls, 2);
    });

    test('超时后重试成功；顶层 path/password 形态认', () async {
      var calls = 0;
      final client = http_testing.MockClient((request) async {
        calls++;
        if (calls == 1) throw TimeoutException('slow');
        return http.Response(
          jsonEncode({'path': 'xyz', 'password': 'pw2'}),
          200,
        );
      });
      final code = await HikerCloud6Upload(client: client)
          .uploadCloud6ShareCode(rule(), retryDelay: Duration.zero);
      expect(code, '云6oooole/xxxxxx/xyz@pw2');
      expect(calls, 2);
    });

    test('4xx 业务拒绝不重试', () async {
      var calls = 0;
      final client = http_testing.MockClient((request) async {
        calls++;
        return http.Response('bad', 400);
      });
      await expectLater(
        HikerCloud6Upload(client: client)
            .uploadCloud6ShareCode(rule(), retryDelay: Duration.zero),
        throwsStateError,
      );
      expect(calls, 1);
    });
  });

  group('A12 pagecount=0 分页语义（#55）', () {
    test('pagecount=0 有货可翻、空页停', () {
      expect(resolveT4HasNext({'pagecount': 0}, 24, 1), isTrue);
      expect(resolveT4HasNext({'pagecount': 0}, 0, 2), isFalse);
      expect(resolveT4HasNext({'totalPages': 0}, 24, 1), isTrue);
    });

    test('真实总页数按 pg<pagecount 收口（旧行为不回退）', () {
      expect(resolveT4HasNext({'pagecount': 3}, 24, 2), isTrue);
      expect(resolveT4HasNext({'pagecount': 3}, 24, 3), isFalse);
      expect(resolveT4HasNext({'pagecount': 1}, 24, 1), isFalse);
    });

    test('pagecount 未知时 total/limit 估算；全缺失有货假定有下一页', () {
      expect(
          resolveT4HasNext({'pagecount': 0, 'total': 50, 'limit': 24}, 24, 2),
          isTrue);
      expect(
          resolveT4HasNext({'pagecount': 0, 'total': 48, 'limit': 24}, 24, 2),
          isFalse);
      expect(resolveT4HasNext({}, 24, 1), isTrue);
      expect(resolveT4HasNext(null, 24, 1), isFalse);
    });
  });

  group('A3 folder 下钻（#56）', () {
    test('海阔 folder 卡元信息收割＋适配层映射', () {
      final items = HikerRuntime.itemsFromOutcome(
        HikerEvalOutcome(
          kind: 'result',
          payload: JsonUtils.encode([
            {
              'title': '仲間あずみ',
              'pic_url': 'https://cdn.example.com/nakama.jpg',
              'desc': '88部',
              'url':
                  'https://jable.tv/models/azumi/?from=fypage@rule=.js:listFn()',
              'col_type': 'movie_3',
              'kind': 'folder',
              'type_name': '女优',
              'category': '不应优先',
              'extra': {'kind': 'folder'},
            },
            {
              'title': '普通片',
              'url': 'https://jable.tv/videos/abc-001/',
              'col_type': 'movie_3',
              'vod_class': '最新更新',
            },
          ]),
        ),
      );
      final folder = items.first;
      expect(folder.isFolder, isTrue);
      expect(folder.drillId, contains('@rule='));
      expect(folder.category, '女优');
      final vod = HikerSpiderClient.itemToVod(folder);
      expect(vod.isFolder, isTrue);
      expect(vod.drillId, folder.drillId);
      expect(vod.vodClass, '女优');
      final normal = HikerSpiderClient.itemToVod(items.last);
      expect(normal.isFolder, isFalse);
      expect(normal.vodClass, '最新更新');
    });

    test('TVBox folder 卡：folder_id 下钻、分类优先级', () {
      final vod = T4Vod.fromJson({
        'vod_id': 'https://jable.tv/models/azumi/',
        'vod_name': '仲間あずみ',
        'vod_tag': 'folder',
        'folder_id': 'https://jable.tv/models/azumi/?page=1',
        'type_name': '女优',
        'category': '不应优先',
        'vod_class': '也不应优先',
      });
      expect(vod.isFolder, isTrue);
      expect(vod.drillId, 'https://jable.tv/models/azumi/?page=1');
      expect(vod.vodClass, '女优');
      expect(vod.copyWith(vodName: 'x').folderId, vod.folderId);
    });

    test('@rule 子页目录求值：基址 fypage 代入、结果成网格条目', () async {
      final scripts = <String>[];
      final rt = _runtime(
        {
          'title': '女优站',
          'url': 'https://jable.tv/',
          'find_rule': 'js:setResult([]);',
        },
        evalFn: (script, {tail, timeout = const Duration(seconds: 45)}) async {
          scripts.add(script);
          return HikerEvalOutcome(
            kind: 'result',
            payload: JsonUtils.encode([
              {
                'title': 'ABC-001',
                'url': 'https://jable.tv/videos/abc-001/',
                'col_type': 'movie_3',
              },
            ]),
          );
        },
      );
      final items = await rt.catalogSubpage(
        'https://jable.tv/models/azumi/?from=fypage@rule=.js:listFn()',
        2,
      );
      expect(items.single.title, 'ABC-001');
      expect(scripts.single, contains('from=2'));
      expect(scripts.single, contains('listFn()'));
    });
  });
}

class _GenController extends PagedController<int> {
  _GenController(this.gate);

  final Completer<PagedResult<int>> gate;
  PagedResult<int> page1 = const PagedResult([1, 2], hasNext: true);

  @override
  bool get autoFillOnFirstScreen => false;

  @override
  Future<PagedResult<int>> fetchPage(int page) {
    if (page == 1) return Future.value(page1);
    return gate.future;
  }

  @override
  Object keyOf(int item) => item;
}
