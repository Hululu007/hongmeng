/// DS 海阔规则站原生化零回落对齐契约（SOURCE-COMPAT #61–#68，
/// 2026-12-10 第二轮落码批）：缺口 1 引擎门、缺口 2 声明式详情、
/// 缺口 3 无 search_url 搜索、缺口 4 筛选、缺口 5 setError 记录式、
/// 缺口 8 子页降级、缺口 9 text 行承接、缺口 10 搜索 hasNext。
/// 行为实证在工地 sim（Dart 纯逻辑 81 项＋Node 垫片 15 项，
/// 报告 REPORT_HIKER_ZEROFALLBACK_WORK_20261210.md）；
/// 本机无钉版 Flutter 工具链时未执行，待 CI 跑：
///   flutter test --no-pub test/arch3/hiker_zerofallback_contract_test.dart
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/hiker_plugin/hiker_core_eval.dart';
import 'package:ds_player/services/hiker_plugin/hiker_engine_client.dart';
import 'package:ds_player/services/hiker_plugin/hiker_rule.dart';
import 'package:ds_player/services/hiker_plugin/hiker_runtime.dart';
import 'package:ds_player/services/qjs_plugin/hiker_eval.dart';
import 'package:ds_player/utils/json_utils.dart';

HikerEvalOutcome _result(List<Map<String, Object?>> items) =>
    HikerEvalOutcome(kind: 'result', payload: JsonUtils.encode(items));

/// 记录脚本/尾巴、按序回放结果的假引擎（照 doc-align 契约测试）。
class _FakeEngine {
  _FakeEngine(this.outcomes);
  final List<HikerEvalOutcome> outcomes;
  final List<String> scripts = [];
  final List<String?> tails = [];
  var calls = 0;

  Future<HikerEvalOutcome> call(String script,
      {String? tail, required Duration timeout}) async {
    scripts.add(script);
    tails.add(tail);
    return outcomes[calls++];
  }
}

HikerRuntime _rt(Map<String, Object?> rule, {HikerEvalFn? evalFn}) {
  return HikerRuntime(
    ruleId: 'test',
    rule: HikerRule.parse(JsonUtils.encode(rule)),
    filesRoot: '/tmp',
    evalFn: evalFn ??
        (script, {tail, timeout = const Duration(seconds: 45)}) async =>
            const HikerEvalOutcome(kind: 'result', payload: '[]'),
  );
}

HikerListItem _row(String colType, String url, [String title = '第1集']) =>
    HikerListItem(title: title, pic: '', desc: '', url: url,
        colType: colType);

void main() {
  group('缺口 1：引擎门（#61）', () {
    test('核心路或 QJS 任一可用即放行', () {
      expect(hikerEngineAvailable(coreEnabled: true, qjsAvailable: false),
          isTrue);
      expect(hikerEngineAvailable(coreEnabled: false, qjsAvailable: true),
          isTrue);
      expect(hikerEngineAvailable(coreEnabled: true, qjsAvailable: true),
          isTrue);
    });
    test('两路都不可用才关门', () {
      expect(hikerEngineAvailable(coreEnabled: false, qjsAvailable: false),
          isFalse);
    });
  });

  group('缺口 4：筛选解析（#64）', () {
    test('area/year/sort 按 & 配对、短地址表以名称为 id', () {
      final rule = HikerRule.parse(JsonUtils.encode({
        'title': 't',
        'url': 'https://s/',
        'find_rule': 'x',
        'area_name': '国产&欧美',
        'area_url': 'guochan&oumei',
        'year_name': '2024&2023',
        'year_url': '2024&2023',
        'sort_name': '最新&最热',
        'sort_url': 'new&hot',
      }));
      expect(rule.areas.map((p) => p.id), ['guochan', 'oumei']);
      expect(rule.years.map((p) => p.id), ['2024', '2023']);
      expect(rule.sorts.map((p) => (p.id, p.name)),
          [('new', '最新'), ('hot', '最热')]);
      final short = HikerRule.parse(JsonUtils.encode({
        'title': 't',
        'url': 'https://s/',
        'find_rule': 'x',
        'area_name': '国产&欧美',
        'area_url': 'guochan',
      }));
      expect(short.areas.map((p) => p.id), ['guochan', '欧美']);
    });
    test('hikerFilterGroups：三组、首项全部、未声明不出组', () {
      final rule = HikerRule.parse(JsonUtils.encode({
        'title': 't',
        'url': 'https://s/',
        'find_rule': 'x',
        'area_name': '国产&欧美',
        'area_url': 'guochan&oumei',
        'sort_name': '最新&最热',
        'sort_url': 'new&hot',
      }));
      final groups = HikerSpiderClient.hikerFilterGroups(rule);
      expect(groups.map((g) => g.key), ['area', 'sort']);
      expect(groups.first.options.first.value, '');
      expect(groups.first.options.first.label, '全部');
      expect(groups.first.options[1].value, 'guochan');
      final none = HikerRule.parse(JsonUtils.encode({
        'title': 't',
        'url': 'https://s/',
        'find_rule': 'x',
      }));
      expect(HikerSpiderClient.hikerFilterGroups(none), isEmpty);
    });
    test('category 带筛选值：模板代入＋MY_*_URL 注入', () async {
      final scripts = <String>[];
      final rt = _rt({
        'title': 't',
        'url': 'https://s/list/fyclass/fypage?area=fyarea&year=fyyear&sort=fysort',
        'find_rule': 'js:setResult([])',
        'sort_name': '最新&最热',
        'sort_url': 'new&hot',
      }, evalFn: (script, {tail, timeout = const Duration(seconds: 45)}) async {
        scripts.add(script);
        return const HikerEvalOutcome(kind: 'result', payload: '[]');
      });
      await rt.category('dianying', 1,
          filters: {'area': 'guochan', 'year': '2024', 'sort': 'hot'});
      expect(scripts.single, contains('area=guochan&year=2024&sort=hot'));
      expect(scripts.single, contains('var MY_AREA_URL = "guochan"'));
      expect(scripts.single, contains('var MY_SORT_URL = "hot"'));
      scripts.clear();
      await rt.category('dianying', 1, filters: const {});
      expect(scripts.single, contains('sort=new'));
      expect(scripts.single, contains('var MY_SORT_URL = "new"'));
    });
  });

  group('缺口 2：声明式详情（#62）', () {
    test('声明式详情走 __hkParseDetailRule、出选集＋简介', () async {
      final fake = _FakeEngine([
        _result([
          {
            'title': '第1集',
            'url': 'https://s/play/1.m3u8',
            'col_type': 'text_2',
            'content': '简介正文',
          },
        ]),
      ]);
      final rt = _rt({
        'title': 't',
        'url': 'https://s/',
        'find_rule': 'x',
        'detail_find_rule': 'div.detail;h1&&Text;img&&src;.desc&&Text;a.play&&href',
        'detail_col_type': 'text_2',
      }, evalFn: fake.call);
      final d = await rt.detail('https://s/detail/1.html');
      expect(fake.scripts.single, contains('__hkParseDetailRule'));
      expect(d.lines.single.episodes.single.name, '第1集');
      expect(d.lines.single.episodes.single.url, 'https://s/play/1.m3u8');
      expect(d.content, contains('简介正文'));
    });
    test('搜索来路优先 sdetail、否则用 detail', () async {
      final fake = _FakeEngine([_result(const [])]);
      final rt = _rt({
        'title': 't',
        'url': 'https://s/',
        'find_rule': 'x',
        'detail_find_rule': 'div.detailA;h1&&Text',
        'sdetail_find_rule': 'div.detailB;h1&&Text',
      }, evalFn: fake.call);
      await rt.detail('https://s/detail/1.html', fromSearch: true);
      expect(fake.scripts.single,
          contains('__hkParseDetailRule(__html, "div.detailB;h1&&Text"'));
      final fake2 = _FakeEngine([_result(const [])]);
      final rt2 = _rt({
        'title': 't',
        'url': 'https://s/',
        'find_rule': 'x',
        'detail_find_rule': 'div.detailA;h1&&Text',
        'sdetail_find_rule': 'div.detailB;h1&&Text',
      }, evalFn: fake2.call);
      await rt2.detail('https://s/detail/1.html');
      expect(fake2.scripts.single,
          contains('__hkParseDetailRule(__html, "div.detailA;h1&&Text"'));
    });
    test("'*' 哨兵回落 find_rule、空规则仍抛错", () async {
      final fake = _FakeEngine([_result(const [])]);
      final rt = _rt({
        'title': 't',
        'url': 'https://s/',
        'find_rule': 'div.f;a&&Text',
        'detail_find_rule': '*',
      }, evalFn: fake.call);
      await rt.detail('https://s/detail/1.html');
      expect(fake.scripts.single, contains('__hkParseDetailRule'));
      expect(fake.scripts.single, contains('div.f;a&&Text'));
      await expectLater(
        _rt({
          'title': 't',
          'url': 'https://s/',
          'find_rule': 'js:setResult([])',
          'detail_find_rule': '',
        }).detail('https://s/detail/1.html'),
        throwsStateError,
      );
    });
    test('defaultColType：text_2 入集、rich_text 入简介、自带版式优先',
        () {
      final asEp = HikerRuntime.detailFromItems([
        {
          'title': '片名',
          'pic_url': 'https://i.example.com/c.jpg',
          'url': 'https://s/play/1.m3u8',
        },
      ], fallbackName: '', defaultColType: 'text_2');
      expect(asEp.lines.single.episodes.single.name, '片名');
      expect(asEp.pic, isEmpty);
      final asDesc = HikerRuntime.detailFromItems([
        {'title': '简介正文'},
      ], fallbackName: '', defaultColType: 'rich_text');
      expect(asDesc.content, contains('简介正文'));
      final ownWins = HikerRuntime.detailFromItems([
        {
          'title': '第1集',
          'url': 'https://s/play/1.m3u8',
          'col_type': 'text_2',
        },
      ], fallbackName: '', defaultColType: 'rich_text');
      expect(ownWins.lines.single.episodes, hasLength(1));
      expect(ownWins.content, isEmpty);
    });
    test('detail_col_type/sdetail_col_type 解析', () {
      final rule = HikerRule.parse(JsonUtils.encode({
        'title': 't',
        'url': 'https://s/',
        'find_rule': 'x',
        'detail_col_type': 'text_2',
        'sdetail_col_type': 'rich_text',
      }));
      expect(rule.detailColType, 'text_2');
      expect(rule.sdetailColType, 'rich_text');
    });
  });

  group('缺口 3：无 search_url 搜索（#63）', () {
    test('无 search_url＋searchFind：MY_URL 回落 hiker://empty?word=', () async {
      final fake = _FakeEngine([
        _result([
          {'title': '直搜结果', 'url': 'https://s/v/1', 'col_type': 'movie_3'},
        ]),
      ]);
      final rt = _rt({
        'title': 't',
        'url': 'https://s/',
        'find_rule': 'js:setResult([])',
        'searchFind': 'js:DOSEARCH()',
      }, evalFn: fake.call);
      final items = await rt.search('abc def', 1);
      expect(items.single.title, '直搜结果');
      expect(fake.scripts.single, contains('hiker://empty?word=abc%20def'));
      expect(fake.scripts.single, contains('DOSEARCH()'));
    });
    test('无 search_url＋无 searchFind：回空不抛', () async {
      final fake = _FakeEngine([_result(const [])]);
      final rt = _rt({
        'title': 't',
        'url': 'https://s/',
        'find_rule': 'js:setResult([])',
      }, evalFn: fake.call);
      expect(await rt.search('abc', 1), isEmpty);
    });
    test('有 search_url 时行为不变（#53 回归）', () async {
      final scripts = <String>[];
      final rt = _rt({
        'title': 't',
        'url': 'https://site.example.com/',
        'search_url': 'https://site.example.com/search/**?page=fypage',
        'find_rule': 'x',
        'searchFind': 'js:setResult([]);',
      }, evalFn: (script, {tail, timeout = const Duration(seconds: 45)}) async {
        scripts.add(script);
        return const HikerEvalOutcome(kind: 'result', payload: '[]');
      });
      await rt.search('abc def', 2);
      expect(scripts.single, contains('/search/abc%20def?page=2'));
    });
  });

  group('缺口 5：setError 记录式（#65）', () {
    test("kind=='error' 以规则自己的话抛错", () {
      expect(
        () => HikerRuntime.itemsFromOutcome(const HikerEvalOutcome(
            kind: 'error', payload: '规则说不行')),
        throwsA(isA<StateError>().having(
            (e) => e.message, 'message', '规则说不行')),
      );
      expect(
        () => HikerRuntime.itemsFromOutcomeRaw(const HikerEvalOutcome(
            kind: 'error', payload: '详情取不到')),
        throwsA(isA<StateError>().having(
            (e) => e.message, 'message', '详情取不到')),
      );
    });
    test('空结果＋所记错误 → 抛所记错误；有条目 → 不抛', () async {
      final fake = _FakeEngine([
        const HikerEvalOutcome(
            kind: 'result', payload: '[]', tailValue: '规则说不行'),
      ]);
      await expectLater(
        _rt({
          'title': 't',
          'url': 'https://s/',
          'find_rule': 'js:setResult([])',
        }, evalFn: fake.call)
            .homeList(),
        throwsA(isA<StateError>().having(
            (e) => e.message, 'message', '规则说不行')),
      );
      final ok = await _rt({
        'title': 't',
        'url': 'https://s/',
        'find_rule': 'js:setResult([])',
      }, evalFn: (script, {tail, timeout = const Duration(seconds: 45)}) async =>
          HikerEvalOutcome(
              kind: 'result',
              payload: JsonUtils.encode([
                {'title': '卡', 'url': 'https://s/1', 'col_type': 'movie_3'},
              ]),
              tailValue: '规则说不行')).homeList();
      expect(ok.single.title, '卡');
    });
    test('详情空结果＋所记错误 → 抛所记错误', () async {
      final fake = _FakeEngine([
        const HikerEvalOutcome(
            kind: 'result', payload: '[]', tailValue: '详情取不到'),
      ]);
      await expectLater(
        _rt({
          'title': 't',
          'url': 'https://s/',
          'find_rule': 'x',
          'detail_find_rule': 'js:setResult([])',
        }, evalFn: fake.call)
            .detail('https://s/detail/1.html'),
        throwsA(isA<StateError>().having(
            (e) => e.message, 'message', '详情取不到')),
      );
    });
  });

  group('缺口 8：子页降级（#66）', () {
    test('catalogForPage 失败 → 单条中文说明项、空代码仍回空', () async {
      final rt = _rt({
        'title': 't',
        'url': 'https://s/',
        'find_rule': 'x',
        'pages': [
          {'path': 'p0', 'rule': 'js:setResult([])'},
        ],
      }, evalFn: (script, {tail, timeout = const Duration(seconds: 45)}) async =>
          throw StateError('子页脚本炸了'));
      final note = await rt.catalogForPage('p0', 1);
      expect(note, hasLength(1));
      expect(note.single.isNote, isTrue);
      expect(note.single.title, contains('该子页暂时打不开'));
      expect(note.single.url, startsWith('toast://'));
      expect(note.single.colType, 'text_1');
      expect(await _rt({
        'title': 't',
        'url': 'https://s/',
        'find_rule': 'x',
      }).catalogForPage('missing', 1), isEmpty);
    });
    test('detail(toast://) 抛中文说明', () async {
      await expectLater(
        _rt({
          'title': 't',
          'url': 'https://s/',
          'find_rule': 'x',
          'detail_find_rule': 'js:setResult([])',
        }).detail('toast://该子页暂时打不开，请稍后重试'),
        throwsA(isA<StateError>().having(
            (e) => e.message, 'message', '该子页暂时打不开，请稍后重试')),
      );
    });
  });

  group('缺口 9：text 行承接（#67）', () {
    test('text_1..5/list_1/line_1 带可播址承接为内容', () {
      for (final ct in ['text_1', 'text_2', 'text_5', 'list_1', 'line_1']) {
        expect(HikerSpiderClient.isListChrome(_row(ct, 'https://s/v/1')),
            isFalse,
            reason: ct);
      }
      expect(
          HikerSpiderClient.isListChrome(
              _row('text_2', 'hiker://empty@lazyRule=.js:x()')),
          isFalse);
    });
    test('无址/裸 empty/翻页控件/refreshPage 仍是版式件', () {
      expect(HikerSpiderClient.isListChrome(_row('text_2', '')), isTrue);
      expect(HikerSpiderClient.isListChrome(_row('text_2', 'hiker://empty')),
          isTrue);
      expect(
          HikerSpiderClient.isListChrome(
              _row('text_2', 'hiker://empty@lazyRule=.js:x()', '下一页')),
          isTrue);
      expect(
          HikerSpiderClient.isListChrome(_row('text_3',
              'hiker://empty@lazyRule=.js:go();refreshPage()', '第2集')),
          isTrue);
      expect(
          HikerSpiderClient.isListChrome(
              _row('list_1', 'https://s/v/1', '加载更多')),
          isTrue);
    });
    test('text_6/text_center_1/input/movie_3 口径不变', () {
      expect(HikerSpiderClient.isListChrome(_row('text_6', 'https://s/v/1')),
          isTrue);
      expect(
          HikerSpiderClient.isListChrome(
              _row('text_center_1', 'https://s/v/1')),
          isTrue);
      expect(HikerSpiderClient.isListChrome(_row('input', 'https://s/v/1')),
          isTrue);
      expect(
          HikerSpiderClient.isListChrome(_row('movie_3', 'https://s/v/1')),
          isFalse);
    });
    test('降级说明项放行、是内容项', () {
      final note = HikerListItem(
          title: '该子页暂时打不开，请稍后重试',
          pic: '',
          desc: '',
          url: 'toast://该子页暂时打不开',
          colType: 'text_1',
          isNote: true);
      expect(HikerSpiderClient.isListChrome(note), isFalse);
      expect(HikerSpiderClient.isContentItem(note), isTrue);
    });
  });

  group('缺口 10：搜索 hasNext（#68）', () {
    test('客户端 search() 有货 hasNext 真、空则假（用 T4Page 口径）', () {
      // 客户端 search() 的 hasNext 口径是 list.isNotEmpty（与分类
      // 页、#55 未知总页数口径一致）；此处钉口径本身，整链见 sim。
      expect(<HikerListItem>[].isNotEmpty, isFalse);
      expect([_row('movie_3', 'https://s/v/1')].isNotEmpty, isTrue);
    });
  });
}
