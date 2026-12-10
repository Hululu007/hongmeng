/// 海阔消费层官方文档对齐契约（SOURCE-COMPAT #41，2026-12-06
/// 与番茄线对齐批交叉实测，四真规则标杆：草榴/Jable/鉴黄师/
/// 杏色吧）。本批钉：
/// ①驱动注入——MY_PARAMS 由 MY_URL 查询串填充（& 与全角＆、
///   URL 解码），MY_NAME = 规则名注入；此前 MY_PARAMS 恒 {}
///   致 getParam 断链、MY_NAME 未注入直调 ReferenceError；
/// ②搜索——searchFind 缺省/'*' 时走 input 条目驱动（跑
///   find_rule 扫 input 条目 → 绑 input 求值提交函数 → 返回
///   @rule 按列表口径跑规则自带 search()）；无 input 条目回落
///   find_rule 结果；searchFind 有值仍走其操作体；
/// ③图片收口——cleanPicUrl 三头重编码为 @K=V（Referer/User-Agent/Cookie），
///   @js 忽略、@headers 空表剥（cc23b57 后口径，见 SOURCE-COMPAT #41）；
/// ④垫片面锚点——EvpKDF/PBKDF2/Salted__/urljoin 与缺失别名
///   在垫片源码在位（行为实证在工地 sim：OpenSSL -P 对照、
///   RFC 6070 向量、四真规则全链，报告 REPORT_HIKER_DOC_ALIGN.md）。
/// 本机无钉版 Flutter 工具链时未执行，待 CI 跑：
///   flutter test --no-pub test/arch3/hiker_doc_align_contract_test.dart
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/hiker_plugin/hiker_engine_client.dart';
import 'package:ds_player/services/hiker_plugin/hiker_rule.dart';
import 'package:ds_player/services/hiker_plugin/hiker_runtime.dart';
import 'package:ds_player/services/qjs_plugin/hiker_eval.dart';
import 'package:ds_player/utils/json_utils.dart';

String _src(String path) => File(path).readAsStringSync();

HikerEvalOutcome _result(List<Map<String, Object?>> items) =>
    HikerEvalOutcome(kind: 'result', payload: JsonUtils.encode(items));

/// 记录每次求值的脚本/tail、按队列回放预置结果的假引擎。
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

HikerRuntime _rt(String ruleJson, _FakeEngine fake) => HikerRuntime(
      ruleId: 'test',
      rule: HikerRule.parse(ruleJson),
      filesRoot: '/tmp/hiker_contract',
      evalFn: fake.call,
    );

void main() {
  group('驱动注入（MY_PARAMS / MY_NAME）', () {
    test('MY_PARAMS 由 MY_URL 查询串填充、MY_NAME 注入', () async {
      final fake = _FakeEngine([_result(const [])]);
      final rt = _rt(
          '{"title":"测试规则","url":"hiker://empty?a=1&b=two%20words",'
          '"find_rule":"js:setResult([])"}',
          fake);
      await rt.homeList();
      final script = fake.scripts.single;
      expect(script, contains('var MY_NAME = "测试规则"'));
      expect(script, contains('"a":"1"'));
      expect(script, contains('"b":"two words"'));
    });

    test('全角＆分隔同样入参数', () async {
      final fake = _FakeEngine([_result(const [])]);
      final rt = _rt(
          '{"title":"规则乙","url":"hiker://empty?x=1＆y=2",'
          '"find_rule":"js:setResult([])"}',
          fake);
      await rt.homeList();
      expect(fake.scripts.single, contains('"x":"1"'));
      expect(fake.scripts.single, contains('"y":"2"'));
    });
  });

  group('搜索（input 条目驱动）', () {
    const inputFn = 'function () { return "hiker://empty?kw=" + input + '
        '"@rule=js:DOSEARCH()"; }';
    List<Map<String, Object?>> homeItems() => [
          {'title': '', 'url': inputFn, 'col_type': 'input'},
          {
            'title': '首页卡',
            'url': 'hiker://empty?vod_id=1@rule=js:D()',
            'col_type': 'movie_3'
          },
        ];

    test('searchFind 缺省：提交函数被求值、@rule 结果即搜索结果',
        () async {
      final fake = _FakeEngine([
        _result(homeItems()),
        const HikerEvalOutcome(
            tailValue: 'hiker://empty?kw=snos@rule=js:DOSEARCH()'),
        _result([
          {
            'title': '结果甲',
            'url': 'hiker://empty?vod_id=9@rule=js:D()',
            'col_type': 'movie_3'
          },
        ]),
      ]);
      final rt = _rt(
          '{"title":"模块规则","url":"hiker://empty",'
          '"find_rule":"js:HOME()","search_url":"hiker://empty?kw=**",'
          '"searchFind":""}',
          fake);
      final items = await rt.search('snos', 1);
      expect(fake.calls, 3);
      expect(fake.tails[1], contains('var input = "snos"'));
      expect(items, hasLength(1));
      expect(items.single.title, '结果甲');
    });

    test("searchFind '*' 同缺省处理（不再当声明式规则解析）", () async {
      final fake = _FakeEngine([
        _result(homeItems()),
        const HikerEvalOutcome(
            tailValue: 'hiker://empty?kw=snos@rule=js:DOSEARCH()'),
        _result([
          {
            'title': '结果乙',
            'url': 'hiker://empty?vod_id=10@rule=js:D()',
            'col_type': 'movie_3'
          },
        ]),
      ]);
      final rt = _rt(
          '{"title":"模块规则","url":"hiker://empty",'
          '"find_rule":"js:HOME()","search_url":"hiker://empty?kw=**",'
          '"searchFind":"*"}',
          fake);
      final items = await rt.search('snos', 1);
      expect(fake.calls, 3);
      expect(items.single.title, '结果乙');
    });

    test('无 input 条目：回落 find_rule 结果（旧行为不回退）', () async {
      final fake = _FakeEngine([
        _result([
          {
            'title': '首页卡',
            'url': 'hiker://empty?vod_id=1@rule=js:D()',
            'col_type': 'movie_3'
          },
        ]),
      ]);
      final rt = _rt(
          '{"title":"模块规则","url":"hiker://empty",'
          '"find_rule":"js:HOME()","search_url":"hiker://empty?kw=**",'
          '"searchFind":""}',
          fake);
      final items = await rt.search('snos', 1);
      expect(fake.calls, 1);
      expect(items.single.title, '首页卡');
    });

    test('searchFind 有值：走其操作体、单次求值', () async {
      final fake = _FakeEngine([
        _result([
          {
            'title': '直搜结果',
            'url': 'hiker://empty?vod_id=3@rule=js:D()',
            'col_type': 'movie_3'
          },
        ]),
      ]);
      final rt = _rt(
          '{"title":"模块规则","url":"hiker://empty",'
          '"find_rule":"js:HOME()","search_url":"hiker://empty?kw=**",'
          '"searchFind":"js:DOSEARCH()"}',
          fake);
      final items = await rt.search('snos', 1);
      expect(fake.calls, 1);
      expect(fake.scripts.single, contains('DOSEARCH()'));
      expect(items.single.title, '直搜结果');
    });
  });

  group('图片收口（cleanPicUrl）', () {
    test('三头重编码为 @K=V、@js/@headers 剥、裸址与旗标口径不变', () {
      expect(HikerRuntime.cleanPicUrl('http://i/x.jpg@Referer=http://r/'),
          'http://i/x.jpg@Referer=http://r/');
      expect(HikerRuntime.cleanPicUrl('http://i/x.jpg@User-Agent=Mozilla'),
          'http://i/x.jpg@User-Agent=Mozilla');
      expect(HikerRuntime.cleanPicUrl('http://i/x.jpg@Cookie=a=b'),
          'http://i/x.jpg@Cookie=a=b');
      expect(HikerRuntime.cleanPicUrl('http://i/x.jpg@js=code()'),
          'http://i/x.jpg');
      expect(HikerRuntime.cleanPicUrl('http://i/x.jpg@headers={}'),
          'http://i/x.jpg');
      expect(HikerRuntime.cleanPicUrl('http://i/x.jpg'), 'http://i/x.jpg');
      expect(HikerRuntime.cleanPicUrl('http://i/x.jpg#isVideo=true#'),
          'http://i/x.jpg');
    });
  });

  group('接线锚点', () {
    test('垫片补面与搜索/注入/复用在源码在位、文档已登记', () {
      final crypto = _src('lib/services/hiker_plugin/hiker_crypto.dart');
      expect(crypto, contains('__hkEvpKdfBytes'));
      expect(crypto, contains('__hkPbkdf2Bytes'));
      final prelude = _src('lib/services/hiker_plugin/hiker_prelude.dart');
      expect(prelude, contains('EvpKDF'));
      expect(prelude, contains('PBKDF2'));
      expect(prelude, contains('__hkIsSalted'));
      expect(prelude, contains('function urljoin'));
      expect(prelude, contains('function writeFile'));
      expect(prelude, contains('function fileExists'));
      expect(prelude, contains('function fixM3u8'));
      expect(prelude, contains('function hexToBytes'));
      expect(prelude, contains('function hexToBase64'));
      expect(prelude, contains("split('==>')"));
      expect(prelude, contains('isSearch'));
      final runtime = _src('lib/services/hiker_plugin/hiker_runtime.dart');
      expect(runtime, contains('_searchViaInputOrFindRule'));
      expect(runtime, contains('_paramsOf'));
      final client =
          _src('lib/services/hiker_plugin/hiker_engine_client.dart');
      expect(client, contains('_homeItems'));
      final compat = _src('docs/SOURCE-COMPAT.md');
      expect(compat, contains('| 41 |'));
    });
  });
}
