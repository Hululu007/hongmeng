/// 多源合映 XBPQ 原生引擎批（清单 J6）引擎单测：锚提取原语、
/// 规则模型、执行客户端五链（假取页注入录制形态页面）、
/// 落账导入/卸载、intake 嗅探路由。
///
/// 本机实拉证据（光速 API 真站全链）见本批报告；本文件是
/// CI 可复跑的离线等价验证。
///
/// 本机无 Flutter 工具链时未执行，待 CI 跑：
///   flutter test --no-pub test/xbpq_engine_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/fxp_plugin/plugin_intake_service.dart';
import 'package:ds_player/services/xbpq/xbpq_client.dart';
import 'package:ds_player/services/xbpq/xbpq_rule.dart';
import 'package:ds_player/services/xbpq/xbpq_store.dart';

/// MacCMS API 形态规则（光速 API 实测规则的字段形状）。
const apiRuleJson = r'''
{
  "站名": "API站",
  "主页url": "https://api.example.com/",
  "分类": "电影$1#电视剧$2",
  "分类url": "https://api.example.com/api.php/provide/vod/?ac=videolist&t={cateId}&pg={catePg}&area={area}&year={year}",
  "筛选": {
    "2": [
      {"key": "area", "value": [{"n": "大陆", "v": "大陆"}, {"n": "香港", "v": "香港"}]},
      {"key": "year", "value": [{"n": "2026", "v": "2026"}]}
    ]
  },
  "分类url筛选": "",
  "数组": "\"vod_id\":&&,\"vod_content\"",
  "图片": "\"vod_pic\":\"&&\"[替换:\\/>>/]",
  "标题": "\"vod_name\":\"&&\"",
  "链接": "&&,",
  "副标题": "\"vod_remarks\":\"&&\"",
  "搜索模式": "1",
  "搜索url": "https://api.example.com/api.php/provide/vod/?ac=videolist&wd={wd}&pg={pg}",
  "搜索数组": "\"vod_id\":&&,\"vod_content\"",
  "搜索图片": "\"vod_pic\":\"&&\"[替换:\\/>>/]",
  "搜索标题": "\"vod_name\":\"&&\"",
  "搜索链接": "&&,",
  "搜索副标题": "\"vod_remarks\":\"&&\"",
  "影片名称": "\"vod_name\":\"&&\"",
  "影片图片": "\"vod_pic\":\"&&\"[替换:\\/>>/]",
  "影片年代": "\"vod_year\":\"&&\"",
  "影片地区": "\"vod_area\":\"&&\"",
  "影片类型": "\"type_name\":\"&&\"",
  "影片状态": "\"vod_remarks\":\"&&\"",
  "导演": "\"vod_director\":\"&&\"",
  "主演": "\"vod_actor\":\"&&\"",
  "简介": "\"vod_content\":\"&&\"",
  "线路数组": "",
  "线路标题": "\"vod_play_from\":\"&&\"",
  "播放数组": "\"vod_play_url\":\"*$$$&&\"",
  "播放标题": "&&$",
  "播放链接": "$&&[替换:\\/>>/]"
}
''';

const apiListPage = r'''
{"code":1,"list":[
{"vod_id":101,"vod_name":"甲片","vod_pic":"https:\/\/img.example.com\/a.jpg","vod_remarks":"正片","vod_content":"x"},
{"vod_id":102,"vod_name":"乙剧","vod_pic":"https:\/\/img.example.com\/b.jpg","vod_remarks":"第12集","vod_content":"y"}
]}
''';

const apiDetailPage = r'''
{"code":1,"list":[
{"vod_id":102,"vod_name":"乙剧","vod_pic":"https:\/\/img.example.com\/b.jpg",
"vod_year":"2026","vod_area":"大陆","type_name":"剧情","vod_remarks":"第12集",
"vod_director":"张三","vod_actor":"李四,王五","vod_content":"简介文字",
"vod_play_from":"甲线$$$乙线",
"vod_play_url":"甲线$$$第01集$https:\/\/cdn.example.com\/a1.m3u8#第02集$https:\/\/cdn.example.com\/a2.m3u8$$$第01集$https:\/\/cdn.example.com\/b1.m3u8"}
]}
''';

/// HTML 形态规则（MacCMS 网页站形状）。
const htmlRuleJson = r'''
{
  "站名": "网页站",
  "主页url": "https://www.example.com",
  "请求头": "手机",
  "分类": "电影$movie#剧集$tv",
  "分类url": "/list/{cateId}-{catePg}.html",
  "数组": "<div class=\"item\">&&</div>",
  "图片": "src=\"&&\"",
  "标题": "title=\"&&\"",
  "链接": "href=\"&&\"",
  "副标题": "<em>&&</em>",
  "搜索url": "/search/{wd}-{pg}.html",
  "影片名称": "<h1>&&</h1>",
  "影片图片": "id=\"poster\" src=\"&&\"",
  "影片年代": "年代：&&</",
  "简介": "<p class=\"intro\">&&</p>",
  "线路数组": "<ul class=\"eps\"&&</ul>",
  "线路标题": "data-line=\"&&\"",
  "播放列表": "<a &&</a>",
  "播放标题": "\">&&</a>",
  "播放链接": "href=\"&&\"",
  "过滤词": "jump.php"
}
''';

const htmlListPage = '''
<div class="item"><a href="/v/1.html" title="片甲"><img src="/p1.jpg"><em>正片</em></a></div>
<div class="item"><a href="/v/2.html" title="片乙"><img src="/p2.jpg"><em>更新至8集</em></a></div>
''';

const htmlDetailPage = '''
<h1>片乙</h1><img id="poster" src="/big2.jpg">
<span>年代：2025</span>
<p class="intro">这是简介</p>
<ul class="eps" data-line="甲线">
<li><a href="/play/2-1-1.html">第01集</a></li>
<li><a href="/play/jump.php?x=1">广告集</a></li>
<li><a href="/play/2-1-2.html">第02集</a></li>
</ul>
<ul class="eps" data-line="乙线">
<li><a href="/play/2-2-1.html">第01集</a></li>
</ul>
''';

const htmlPlayPage = '''
<div class="player"><a id="playBtn" href="https://cdn.example.com/movie.m3u8">立即播放</a></div>
''';

XbpqRule ruleOf(String json) =>
    XbpqRule.fromJson(jsonDecode(json) as Map<String, dynamic>);

XbpqContentClient clientOf(XbpqRule rule, Map<String, String> pages) {
  return XbpqContentClient(
    rule,
    fetcher: (url, headers) async {
      final page = pages[url];
      if (page == null) throw StateError('夹具未覆盖地址：$url');
      return page;
    },
  );
}

void main() {
  group('锚提取原语', () {
    test('前后锚截取与去标签', () {
      final r = XbpqAnchorRule.parse('<h1>&&</h1>')!;
      expect(r.extractFirst('<h1>片名<b>x</b></h1>'), '片名<b>x</b>');
      expect(xbpqField('<h1>片名<b>x</b></h1>', '<h1>&&</h1>'), '片名x');
    });

    test('通配 * 跳段', () {
      final r = XbpqAnchorRule.parse(r'"vod_play_url":"*$$$&&"')!;
      expect(
        r.extractFirst('"vod_play_url":"甲线\$\$\$第01集\$http://a/1.m3u8"'),
        '第01集\$http://a/1.m3u8',
      );
    });

    test('[替换:] 修饰在截取后执行', () {
      final r = XbpqAnchorRule.parse(r'"p":"&&"[替换:\/>>/]')!;
      expect(r.extractFirst(r'"p":"https:\/\/a\/b.jpg"'), 'https://a/b.jpg');
    });

    test('块切分：同锚多块（含尾锚）', () {
      final r = XbpqAnchorRule.parse('<dl>&&</dl>')!;
      final blocks = r.blocks('<dl>甲</dl><dl>乙</dl>');
      expect(blocks.length, 2);
      expect(blocks.first, '甲</dl>');
      expect(blocks.last, '乙</dl>');
    });

    test('块切分：起锚重复形态（集块）', () {
      final r = XbpqAnchorRule.parse('<a href=&&</a>')!;
      final blocks = r.blocks('<a href="/1">一</a><a href="/2">二</a>');
      expect(blocks.length, 2);
      expect(blocks.first, contains('/1'));
    });

    test('无 && 的规则不是锚规则（字面常量）', () {
      expect(XbpqAnchorRule.parse('播放'), isNull);
      expect(xbpqField('任意文本', '播放'), '播放');
    });
  });

  group('API 形态规则全链（假取页）', () {
    final rule = ruleOf(apiRuleJson);
    final pages = <String, String>{
      'https://api.example.com/api.php/provide/vod/?ac=videolist&t=1&pg=1&area=&year=':
          apiListPage,
      'https://api.example.com/api.php/provide/vod/?ac=detail&ids=102':
          apiDetailPage,
      'https://api.example.com/api.php/provide/vod/?ac=videolist&wd=%E4%B9%99&pg=1':
          apiListPage,
    };
    final client = clientOf(rule, pages);

    test('规则模型：分类/筛选解析', () {
      expect(rule.categories.map((c) => c.id), ['1', '2']);
      expect(rule.filters['2']!.map((g) => g.key), ['area', 'year']);
      expect(rule.filters['2']!.first.options.first.v, '大陆');
    });

    test('分类：条目解析＋裸 id 按 API 协议组详情地址', () async {
      final r = await client.category('1', 1, const {});
      expect(r.items.length, 2);
      expect(r.items.first.title, '甲片');
      expect(r.items.first.pic, 'https://img.example.com/a.jpg');
      expect(
        r.items.last.id,
        'https://api.example.com/api.php/provide/vod/?ac=detail&ids=102',
      );
    });

    test('分类地址：筛选未选填空、已选带值', () {
      expect(
        client.buildCategoryUrl('2', 3, const {}),
        contains('t=2&pg=3&area=&year='),
      );
      final withFilter = client.buildCategoryUrl('2', 1, {'year': '2026'});
      expect(withFilter, contains('area=&year=2026'));
    });

    test('详情：全字段＋双线集表（锚吃首组、线路名对位）', () async {
      final d = await client.detail(
        'https://api.example.com/api.php/provide/vod/?ac=detail&ids=102',
      );
      expect(d.title, '乙剧');
      expect(d.year, '2026');
      expect(d.director, '张三');
      expect(d.content, '简介文字');
      expect(d.lines.length, 2);
      expect(d.lines[0].name, '甲线');
      expect(d.lines[0].episodes.length, 2);
      expect(d.lines[0].episodes[1].name, '第02集');
      expect(d.lines[0].episodes[1].url, 'https://cdn.example.com/a2.m3u8');
      expect(d.lines[1].name, '乙线');
      expect(d.lines[1].episodes.single.url, 'https://cdn.example.com/b1.m3u8');
    });

    test('搜索：模板模式出条目', () async {
      final r = await client.search('乙', 1);
      expect(r.items.length, 2);
    });

    test('播放：m3u8 直链直出不取页', () async {
      final p = await client.play('https://cdn.example.com/a1.m3u8');
      expect(p.needsParse, isFalse);
      expect(p.url, 'https://cdn.example.com/a1.m3u8');
    });
  });

  group('HTML 形态规则全链（假取页）', () {
    final rule = ruleOf(htmlRuleJson);
    final pages = <String, String>{
      'https://www.example.com/list/movie-1.html': htmlListPage,
      'https://www.example.com/v/2.html': htmlDetailPage,
      'https://www.example.com/play/2-1-1.html': htmlPlayPage,
      'https://www.example.com/play/2-1-2.html': '<html>无流页面</html>',
    };
    final client = clientOf(rule, pages);

    test('分类：HTML 块切分出卡', () async {
      final r = await client.category('movie', 1, const {});
      expect(r.items.length, 2);
      expect(r.items.last.title, '片乙');
      expect(r.items.last.id, 'https://www.example.com/v/2.html');
      expect(r.items.last.remark, '更新至8集');
    });

    test('详情：线路数组分线＋过滤词弃集', () async {
      final d = await client.detail('https://www.example.com/v/2.html');
      expect(d.title, '片乙');
      expect(d.year, '2025');
      expect(d.content, '这是简介');
      expect(d.lines.length, 2);
      expect(d.lines.first.name, '甲线');
      // 广告集（jump.php）被过滤词弃掉，只剩 2 集
      expect(d.lines.first.episodes.length, 2);
      expect(
        d.lines.first.episodes.first.url,
        'https://www.example.com/play/2-1-1.html',
      );
      expect(d.lines.last.episodes.single.name, '第01集');
    });

    test('播放：播放页按播放链接规则截出 m3u8 直链', () async {
      final p = await client.play('https://www.example.com/play/2-1-1.html');
      expect(p.needsParse, isFalse);
      expect(p.url, 'https://cdn.example.com/movie.m3u8');
    });

    test('播放：页内无流回播放页交嗅探', () async {
      final p = await client.play('https://www.example.com/play/2-1-2.html');
      expect(p.needsParse, isTrue);
      expect(p.url, 'https://www.example.com/play/2-1-2.html');
    });

    test('搜索地址：无模式声明且有搜索url 走模板', () {
      expect(
        client.buildSearchUrl('片乙', 2),
        'https://www.example.com/search/%E7%89%87%E4%B9%99-2.html',
      );
    });

    test('搜索地址：三路皆空回落 MacCMS 固定式', () {
      final bare = ruleOf(
        '{"站名":"裸站","主页url":"https://bare.example.com",'
        '"分类url":"/list/{cateId}-{catePg}.html"}',
      );
      final c = clientOf(bare, const {});
      expect(
        c.buildSearchUrl('词', 1),
        'https://bare.example.com/index.php/vod/search/page/1/wd/%E8%AF%8D.html',
      );
    });
  });

  group('落账（XbpqStore）', () {
    late Directory tmp;
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('xbpq_store_test');
      XbpqStore.debugSupportDirectoryProvider = () async => tmp;
    });
    tearDown(() async {
      XbpqStore.debugSupportDirectoryProvider = null;
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    test('导入可用规则落账、重复导入算更新', () async {
      final first = await XbpqStore.instance.importFromJsonText(apiRuleJson);
      expect(first.added.length, 1);
      expect(first.usable, 1);
      final again = await XbpqStore.instance.importFromJsonText(apiRuleJson);
      expect(again.updated.length, 1);
      final rows = await XbpqStore.instance.readAccount();
      expect(rows.length, 1);
      expect(rows.single.siteKey, startsWith('xbpq_'));
      expect(rows.single.toSite('/x').sourceType, 'xbpq');
      expect(rows.single.toSite('/x').category, '影视');
    });

    test('缺分类url 的规则跳过并给中文原因', () async {
      final outcome = await XbpqStore.instance.importFromJsonText(
        '[{"站名":"坏规则","主页url":"https://b.example.com"},'
        '${jsonEncode(jsonDecode(apiRuleJson))}]',
      );
      expect(outcome.usable, 1);
      expect(outcome.skipped.single.reason, contains('分类url'));
    });

    test('全坏抛 StateError 中文汇总', () async {
      expect(
        () => XbpqStore.instance.importFromJsonText(
          '{"站名":"x","主页url":"https://b"}',
        ),
        throwsStateError,
      );
    });

    test('页面解密扩展：照常登记但回执带警告', () async {
      final withDecrypt = apiRuleJson.replaceFirst(
        '"站名": "API站",',
        '"站名": "API站",\n  "页面解密": "aesgcm-shell",',
      );
      final outcome = await XbpqStore.instance.importFromJsonText(withDecrypt);
      expect(outcome.usable, 1);
      expect(outcome.warnings.single.reason, contains('页面解密'));
    });

    test('卸载删文件摘账', () async {
      await XbpqStore.instance.importFromJsonText(apiRuleJson);
      final rows = await XbpqStore.instance.readAccount();
      final done = await XbpqStore.instance.removeBySiteKey(
        rows.single.siteKey,
      );
      expect(done, isTrue);
      expect(await XbpqStore.instance.readAccount(), isEmpty);
    });
  });

  group('intake 嗅探', () {
    Uint8List bytesOf(String s) => Uint8List.fromList(utf8.encode(s));

    test('XBPQ 对象命中 xbpq', () {
      expect(
        PluginIntakeService.sniff('rule.json', bytesOf(apiRuleJson)),
        'xbpq',
      );
    });

    test('legado 书源不被 xbpq 误吞', () {
      const legado = '[{"bookSourceName":"书源","bookSourceUrl":"https://b"}]';
      expect(PluginIntakeService.sniff('s.json', bytesOf(legado)), 'legado');
    });

    test('TVBox 配置不命中 xbpq', () {
      const config = '{"sites":[{"key":"a","name":"站","api":"https://x"}]}';
      expect(PluginIntakeService.sniff('c.json', bytesOf(config)), isNull);
    });
  });
}
