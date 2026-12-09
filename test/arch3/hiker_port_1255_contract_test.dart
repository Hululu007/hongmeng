/// 海阔 12.48–12.58 移植批契约（SOURCE-COMPAT #44–#49，
/// 番茄上游 d22b71b..03488453，2026-12-08）。
/// 本批钉：
/// ①页面旗标（12.48，9ffd2ec）：splitPageFlags 剥官方 24 旗标
///   （autoReader/memoryPage/fastPlayMode/checkMetadata=false/
 ///   threads=N），未知段与未闭合尾旗保留/剥干净、无旗恒等；
/// ②图片头通道（12.52，419f0b4）：splitPicSuffix 认 @Referer/
///   @Cookie/@headers JSON/@js 忽略/#originalSize#/#ignoreVideo/
///   #ignoreImg=true# → 空、尾旗剥净，头重编码 @K=V；
/// ③简介乱码还原（12.53，2dc9571）＋::区块指令剥壳（12.54，
///   d9fbe3f）：cleanHikerText 七步管线（指令步 0 → 实体 →
///   百分号 → base64 → 剥签 → GBK 乱码 → 代码护栏），
///   decodeHikerEntities 命名＋数字实体，stripHikerDirectiveBlocks
///   只剥 ::区块{JS}、不伤普通花括号文本；
/// ④作品区 方案B（源自 12.52，419f0b4；2026-12-09 用户定 B）：
///   movie_*/card/film 非播放入口卡全量进 DramaSiteDetail.works
///   （去重、不限量、不走 extra），取流形态仍入集，dramaDetail 经
///   copyWith/fromJson/补全合并全程不丢；
/// ⑤多页 tab（12.50，76de4a0）：hikerUiPages 两页以上才出 tab，
///   详情/播放/搜索类页剔掉，入口页在前；catalogForPage 模块页走
///   $.require 的 home/index/onLoad，纯脚本页直跑；
/// ⑥规则导出（12.52）：文件名非法字符替换、单条写文件回读一致、
///   多条 zip 同名后者胜；
/// ⑦短云码（12.58，0348845）：上传成功回短码全文，非 200/缺
///   path-password 抛中文错。
/// 行为实证在工地 sim（node 垫片 + 纯 Dart 逻辑，报告
/// REPORT_HIKER_PORT_1255.md）。本机无钉版 Flutter 工具链时
/// 未执行，待 CI 跑：
///   flutter test --no-pub test/arch3/hiker_port_1255_contract_test.dart
library;

import 'dart:convert' show utf8;
import 'dart:io' show Directory, File;

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' show MockClient;

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/hiker_plugin/hiker_cloud6.dart';
import 'package:ds_player/services/hiker_plugin/hiker_directive.dart';
import 'package:ds_player/services/hiker_plugin/hiker_entities.dart';
import 'package:ds_player/services/hiker_plugin/hiker_export.dart';
import 'package:ds_player/services/hiker_plugin/hiker_rule.dart';
import 'package:ds_player/services/hiker_plugin/hiker_runtime.dart';
import 'package:ds_player/services/hiker_plugin/hiker_text_clean.dart';
import 'package:ds_player/services/qjs_plugin/hiker_eval.dart';
import 'package:ds_player/services/site/detail_enrich_service.dart';
import 'package:ds_player/utils/json_utils.dart';

HikerEvalOutcome _result(List<Map<String, Object?>> items) =>
    HikerEvalOutcome(kind: 'result', payload: JsonUtils.encode(items));

/// 按脚本内容分支回放的假引擎：模块页操作体含 `m.home()`，纯脚本页
/// 含 `__hkPlainPage` 标记（垫片本身也含 `$.require` 文本，不能
/// 拿它区分两支）。
class _PageEngine {
  Future<HikerEvalOutcome> call(String script,
      {String? tail, required Duration timeout}) async {
    if (script.contains('m.home')) {
      return _result(const [
        {
          'title': '模块页条目',
          'url': 'https://site.example/mod/1',
          'col_type': 'movie_3',
          'img': 'https://img.example.com/m1.jpg',
        },
      ]);
    }
    return _result(const [
      {
        'title': '纯脚本页条目',
        'url': 'https://site.example/plain/1',
        'col_type': 'movie_3',
        'img': 'https://img.example.com/p1.jpg',
      },
    ]);
  }
}

HikerRule _pagesRule(String pagesJson) => HikerRule.parse(
      '{"title":"多页规则","url":"https://site.example/",'
      '"find_rule":"js:setResult([])",'
      '"pages":${JsonUtils.encode(pagesJson)}}',
    );

void main() {
  group('页面旗标 splitPageFlags（#44-①）', () {
    test('官方旗标全剥、未知段保留', () {
      final r = HikerRuntime.splitPageFlags(
        'https://site.example/play/1.m3u8#autoReader#fastPlayMode#threads=4#foo=bar#',
      );
      expect(r.url, 'https://site.example/play/1.m3u8#foo=bar#');
      expect(r.flags, {'autoReader', 'fastPlayMode', 'threads=4'});
    });

    test('checkMetadata=false 是旗标、fastPlayMode 命中表', () {
      final r = HikerRuntime.splitPageFlags(
        'https://x.example/v.m3u8#checkMetadata=false#memoryPage#',
      );
      expect(r.url, 'https://x.example/v.m3u8');
      expect(r.flags, contains('checkMetadata=false'));
      expect(r.flags, contains('memoryPage'));
      expect(HikerRuntime.hikerPageFlags, contains('fastPlayMode'));
    });

    test('未闭合尾旗也剥、无旗恒等', () {
      final tail = HikerRuntime.splitPageFlags(
        'https://x.example/v.m3u8#autoReader',
      );
      expect(tail.url, 'https://x.example/v.m3u8');
      final plain = HikerRuntime.splitPageFlags('https://x.example/v.m3u8');
      expect(plain.url, 'https://x.example/v.m3u8');
      expect(plain.flags, isEmpty);
    });
  });

  group('图片头通道 splitPicSuffix（#47）', () {
    test('@Referer/@Cookie 提出、@headers JSON 展开、@js 忽略', () {
      final r = HikerRuntime.splitPicSuffix(
        'https://img.example.com/p.jpg@Referer=https://site.example/@Cookie=a=b@headers={"X-T":"1"}@js=foo',
      );
      expect(r.url, 'https://img.example.com/p.jpg');
      expect(r.headers['Referer'], 'https://site.example/');
      expect(r.headers['Cookie'], 'a=b');
      expect(r.headers['X-T'], '1');
      expect(r.headers.containsKey('js'), isFalse);
    });

    test('#originalSize#/#ignoreVideo=true# 剥净、#ignoreImg=true# → 空', () {
      final a = HikerRuntime.splitPicSuffix(
        'https://img.example.com/p.jpg#originalSize##ignoreVideo=true#',
      );
      expect(a.url, 'https://img.example.com/p.jpg');
      final b = HikerRuntime.splitPicSuffix(
        'https://img.example.com/p.jpg#ignoreImg=true#',
      );
      expect(b.url, isEmpty);
    });

    test('cleanPicUrl 把头重编码为 @K=V、尾旗照旧剥', () {
      final u = HikerRuntime.cleanPicUrl(
        'https://img.example.com/p.jpg@Referer=https://site.example/#ignoreVideo=true#',
      );
      expect(u, 'https://img.example.com/p.jpg@Referer=https://site.example/');
    });
  });

  group('实体解码 decodeHikerEntities（#45）', () {
    test('命名实体 + 十进制/十六进制数字实体', () {
      expect(
        decodeHikerEntities('&lt;div&gt; &amp; &quot;Hi&quot; &#65;&#x42;'),
        '<div> & "Hi" AB',
      );
      expect(decodeHikerEntities('&#x4E2D;&#20013;'), '中中');
    });

    test('无实体原文不动、畸形实体不抛', () {
      expect(decodeHikerEntities('plain text'), 'plain text');
      expect(decodeHikerEntities('&notanentity; &#xZZ;'), '&notanentity; &#xZZ;');
    });
  });

  group('::区块指令剥壳（#46）', () {
    test('::区块{JS} 整段剥、普通花括号文本不动、未闭合块整段丢', () {
      const src = '简介头::区块{var a = {x: 1}; foo();}简介尾';
      expect(stripHikerDirectiveBlocks(src), '简介头简介尾');
      expect(stripHikerDirectiveBlocks('普通 {x: 1} 文本'), '普通 {x: 1} 文本');
      expect(stripHikerDirectiveBlocks('简介头::区块{未闭合'), '简介头');
      expect(stripHikerDirectiveBlocks('::区块{未闭合'), '');
    });

    test('looksLikeHikerScript 双 JS 强特征才认、短串不认', () {
      expect(
        looksLikeHikerScript(
          'var a = storage0.getItem(m, "k"); var b = findItem(m).title; return b;',
        ),
        isTrue,
      );
      expect(looksLikeHikerScript('普通简介'), isFalse);
      expect(looksLikeHikerScript('{x:1}'), isFalse);
    });
  });

  group('简介乱码还原 cleanHikerText（#45/#46）', () {
    test('GBK 乱码双字节还原、实体与大段百分号同管线', () {
      // "中文" 的 GBK 字节被当 latin1 读成 Ã©… 形态再还原。
      final garbled = String.fromCharCodes(
        [0xD6, 0xD0, 0xCE, 0xC4].map((b) => b),
      );
      expect(cleanHikerText(garbled), '中文');
      expect(cleanHikerText('%E4%B8%AD%E6%96%87%E7%AE%80%E4%BB%8B'), '中文简介');
      expect(cleanHikerText('A &amp; B'), 'A & B');
    });

    test('正文里单个 %20 不动（百分号步的一半门槛）', () {
      expect(
        cleanHikerText('这是一段很长的普通简介文字其中有一个%20夹在中间位置'),
        '这是一段很长的普通简介文字其中有一个%20夹在中间位置',
      );
    });

    test('代码护栏：含 {、; 的 JS 串不碰', () {
      const code = 'function f() { return 1; }';
      expect(cleanHikerText(code), code);
      expect(cleanHikerRichText('简介::区块{foo();}尾'), '简介尾');
    });

    test('base64 段不解、纯文本不动', () {
      expect(cleanHikerText('aGVsbG8='), 'aGVsbG8=');
      expect(cleanHikerText('普通简介'), '普通简介');
      expect(cleanHikerText(''), '');
    });
  });

  group('作品区 方案B（#48）', () {
    test('movie_*/card/film 非播放入口卡全量进 DramaSiteDetail.works、不入选集', () {
      final d = HikerRuntime.detailFromItems([
        {
          'title': '第1集',
          'url': 'https://cdn.example.com/ep1.m3u8',
          'col_type': 'text_center_1',
        },
        {
          'title': '作品甲',
          'url': 'https://site.example/movie/A.html',
          'col_type': 'movie_3',
          'img': 'https://img.example.com/a.jpg',
          'desc': '甲简介',
        },
        {
          'title': '作品乙',
          'url': 'https://site.example/movie/B.html',
          'col_type': 'card',
          'img': 'https://img.example.com/b.jpg',
        },
        {
          'title': '作品丙',
          'url': 'https://site.example/movie/C.html',
          'col_type': 'film',
          'img': 'https://img.example.com/c.jpg',
        },
      ], fallbackName: '');
      expect(d.lines.single.episodes, hasLength(1));
      expect(d.works, hasLength(3));
      expect(d.works.map((w) => w.title), ['作品甲', '作品乙', '作品丙']);
      expect(d.works.first.desc, '甲简介');
      expect(d.works.first.pic, 'https://img.example.com/a.jpg');
      expect(d.works.first, isA<DramaSiteWork>());
      expect(d.dramaDetail.works, same(d.works));
    });

    test('movie_* 带取流形态仍入集、同址作品卡去重、40 张不限量', () {
      final items = <Map<String, dynamic>>[
        {
          'title': '第1集',
          'url': 'video://https://site.example/play/1.html',
          'col_type': 'movie_3',
          'img': 'https://img.example.com/p1.jpg',
        },
        for (var i = 0; i < 40; i++)
          {
            'title': '作品$i',
            'url': 'https://site.example/movie/${i % 20}.html',
            'col_type': 'movie_3',
            'img': 'https://img.example.com/w$i.jpg',
          },
      ];
      final d = HikerRuntime.detailFromItems(items, fallbackName: '');
      expect(d.lines.single.episodes, hasLength(1));
      // 40 张里同址 20 张去重后剩 20 张，不设上限。
      expect(d.works, hasLength(20));
    });

    test('DramaSiteDetail.works 经 copyWith/fromJson/补全合并全程不丢', () {
      const work = DramaSiteWork(id: 'https://site.example/movie/A.html', title: '作品甲', url: 'https://site.example/movie/A.html');
      final vod = T4Vod(vodId: 'v1', vodName: '本片', works: [work]);
      expect(vod.copyWith(vodPic: 'https://img.example.com/c.jpg').works, hasLength(1));
      expect(vod.dramaDetail.works.single, same(work));
      final back = T4Vod.fromJson({
        'vod_id': 'v1',
        'vod_name': '本片',
        'works': [
          {'vod_id': 'https://site.example/movie/A.html', 'vod_name': '作品甲'},
        ],
      });
      expect(back.works.single.title, '作品甲');
      expect(back.works.single.toT4Vod().vodName, '作品甲');
      final merged = mergeDetailEnrichment(
        vod,
        T4Vod(vodId: 'v1', vodName: '本片', content: '他站补的简介'),
      );
      expect(merged, isNotNull);
      expect(merged!.works, hasLength(1));
      expect(merged.dramaDetail.works.single, same(work));
      expect(merged.content, '他站补的简介');
    });
  });

  group('多页 tab（#49）', () {
    test('两页以上出 tab、详情/播放/搜索类页剔掉、入口页在前', () {
      final rule = _pagesRule('[{"name":"首页","path":"index","rule":"js:setResult([])"},'
          '{"name":"分类","path":"category","rule":"js:setResult([])"},'
          '{"name":"详情","path":"detail","rule":"js:setResult([])"},'
          '{"name":"搜索","path":"search","rule":"js:setResult([])"}]');
      final pages = hikerUiPages(rule);
      expect(pages.map((p) => p.path), ['index', 'category']);
      expect(pages.first.label, '首页');
      expect(pages.first.isEntry, isTrue);
      expect(pages.last.label, '分类');
    });

    test('一页不成 tab、无 pages 不出 tab', () {
      final one = _pagesRule('[{"name":"首页","path":"index","rule":"js:setResult([])"}]');
      expect(hikerUiPages(one), isEmpty);
      final none = HikerRule.parse(
        '{"title":"普通规则","url":"https://site.example/",'
        '"find_rule":"js:setResult([])"}',
      );
      expect(hikerUiPages(none), isEmpty);
    });

    test('catalogForPage 模块页走 \$.require、纯脚本页直跑', () async {
      final rule = _pagesRule('[{"name":"首页","path":"index","rule":"\$.exports = {home: function(){ setResult([]); }}"}'
          ',{"name":"分类","path":"category","rule":"js:__hkPlainPage();"}]');
      final rt = HikerRuntime(
        ruleId: 'test',
        rule: rule,
        filesRoot: '/tmp/hiker_contract',
        evalFn: _PageEngine().call,
      );
      final mod = await rt.catalogForPage('index', 1);
      expect(mod, hasLength(1));
      expect(mod.single.title, '模块页条目');
      final plain = await rt.catalogForPage('category', 1);
      expect(plain.single.title, '纯脚本页条目');
      expect(await rt.catalogForPage('missing', 1), isEmpty);
    });
  });

  group('规则导出（#50）', () {
    test('文件名非法字符替换、无标题用规则 id', () {
      const svc = HikerExportService();
      final rule = HikerRule.parse(
        '{"title":"站名/含:非法*字符","url":"https://site.example/",'
        '"find_rule":"js:setResult([])"}',
      );
      expect(svc.fileNameOf(rule), '站名_含_非法_字符.json');
    });

    test('单条写文件回读一致、多条 zip 同名后者胜', () async {
      final dir = await Directory.systemTemp.createTemp('hiker_export_test');
      try {
        final svc = HikerExportService(tempDir: () async => dir);
        final rule = HikerRule.parse(
          '{"title":"测试站","url":"https://site.example/",'
          '"find_rule":"js:setResult([])"}',
        );
        final file = await svc.writeRuleFile(rule);
        expect(await file.readAsString(), rule.jsonText);
        final zip = await svc.writeRulesZip([rule, rule]);
        expect(await zip.exists(), isTrue);
        expect(await zip.length(), greaterThan(0));
        // 同名后者胜：解包只剩一条，且内容与规则原文逐字一致（UTF-8）。
        final decodedZip =
            ZipDecoder().decodeBytes(await zip.readAsBytes());
        expect(decodedZip.files, hasLength(1));
        expect(
          utf8.decode(decodedZip.files.single.content as List<int>),
          rule.jsonText,
        );
      } finally {
        await dir.delete(recursive: true);
      }
    });
  });

  group('短云码（#51）', () {
    test('上传成功回短码全文', () async {
      final mock = MockClient((request) async {
        expect(request.url.toString(), contains('pasteme.tyrantg.com'));
        return http.Response(
          '{"path":"abc123","password":"pw9"}',
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final rule = HikerRule.parse(
        '{"title":"测试站","url":"https://site.example/",'
        '"find_rule":"js:setResult([])"}',
      );
      final code = await HikerCloud6Upload(client: mock)
          .uploadCloud6ShareCode(rule);
      expect(code, '云6oooole/xxxxxx/abc123@pw9');
    });

    test('非 200 / 缺 path-password 抛中文错', () async {
      final bad = MockClient(
        (request) async => http.Response('err', 500),
      );
      final empty = MockClient(
        (request) async => http.Response('{}', 200),
      );
      final rule = HikerRule.parse(
        '{"title":"测试站","url":"https://site.example/",'
        '"find_rule":"js:setResult([])"}',
      );
      await expectLater(
        HikerCloud6Upload(client: bad).uploadCloud6ShareCode(rule),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        HikerCloud6Upload(client: empty).uploadCloud6ShareCode(rule),
        throwsA(isA<StateError>()),
      );
    });
  });
}
