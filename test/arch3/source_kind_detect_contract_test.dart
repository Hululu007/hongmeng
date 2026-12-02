import 'dart:convert' show utf8;
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/fxp_plugin/fxp_package.dart';
import 'package:ds_player/services/site/source_kind_detector.dart';

/// 站点爬虫智能识别契约（REPORT_SOURCE_KIND_DETECT）：
/// - 双维样本全覆盖：py（影视/小说/听书/漫画）/ jar / drpy3 / dr2 /
///   qjs / XBPQ / 海阔（独立种，不许归 JS/py）/ legado（三区）；
/// - FXPK 清单×载荷互验：一致无冲突、声明与内容不符必报冲突；
/// - 站点系统实探：MacCMS JSON/XML 形态（假取回注入）；
/// - 未识别纪律：低置信 + 已排除清单，不许装确定；
/// - 接线源码契约：判区优先级、AI 工具、识别落账三处在位。
void main() {
  const pyVideo = '''
from base.spider import Spider as BaseSpider

class Spider(BaseSpider):
    def init(self, extend=""):
        pass
    def homeContent(self, filter):
        return {}
    def categoryContent(self, tid, pg, filter, extend):
        return {}
    def detailContent(self, ids):
        return {}
    def searchContent(self, key, quick, pg=1):
        return {}
    def playerContent(self, flag, id, vipFlags=None):
        return {}
''';

  const pyNovel = '''
"""
@header({
  searchable: 1,
  title: '七猫小说',
  类型: '小说',
  lang: 'hipy'
})
"""
from base.spider import Spider as BaseSpider

class Spider(BaseSpider):
    def init(self, extend=""):
        pass
    def homeContent(self, filter):
        return {}
    def detailContent(self, ids):
        return {}
''';

  const pyAudio = '''
"""
@header({
  title: '听书站',
  类型: '听书',
  lang: 'hipy'
})
"""
from base.spider import Spider as BaseSpider

class Spider(BaseSpider):
    def init(self, extend=""):
        pass
    def homeContent(self, filter):
        return {}
    def playerContent(self, flag, id, vipFlags=None):
        return {}
''';

  const pyComic = '''
from base.spider import Spider as BaseSpider

class Spider(BaseSpider):
    def init(self, extend=""):
        pass
    def homeContent(self, filter):
        return {}
    def detailContent(self, ids):
        return {'list': [{'vod_play_url': '第1话\$pics://demo/1'}]}
''';

  group('py 蜘蛛双维识别', () {
    test('影视 py：源种 py、无区信号不硬判区', () {
      final r = SourceKindDetector.detectFromText(pyVideo);
      expect(r.engine, SpiderEngineKind.py);
      expect(r.zone, isNull);
      expect(r.confidence, greaterThanOrEqualTo(0.9));
      expect(r.label, 'py 蜘蛛');
    });

    test('小说 py：@header 类型声明定区', () {
      final r = SourceKindDetector.detectFromText(pyNovel);
      expect(r.engine, SpiderEngineKind.py);
      expect(r.zone, 'novel');
      expect(r.label, '小说·py 蜘蛛');
    });

    test('听书 py：@header 类型声明定区', () {
      final r = SourceKindDetector.detectFromText(pyAudio);
      expect(r.engine, SpiderEngineKind.py);
      expect(r.zone, 'audio');
      expect(r.label, '听书·py 蜘蛛');
    });

    test('漫画 py：pics:// 协议头字面量定区', () {
      final r = SourceKindDetector.detectFromText(pyComic);
      expect(r.engine, SpiderEngineKind.py);
      expect(r.zone, 'comic');
    });
  });

  group('jar 识别', () {
    test('含 classes.dex 的 zip = jar 蜘蛛', () {
      final archive = Archive()
        ..addFile(ArchiveFile('classes.dex', 4, const [0x64, 0x65, 0x78, 0x0A]))
        ..addFile(ArchiveFile('META-INF/MANIFEST.MF', 2, const [1, 2]));
      final bytes = ZipEncoder().encode(archive);
      final r = SourceKindDetector.detectFromBytes(
        name: 'demo.jar',
        bytes: bytes,
      );
      expect(r.engine, SpiderEngineKind.jar);
      expect(r.confidence, greaterThanOrEqualTo(0.9));
    });

    test('无 dex/class 的 zip 不认 jar', () {
      final archive = Archive()
        ..addFile(ArchiveFile('readme.txt', 2, const [1, 2]));
      final bytes = ZipEncoder().encode(archive);
      final r = SourceKindDetector.detectFromBytes(name: 'x.zip', bytes: bytes);
      expect(r.engine, SpiderEngineKind.unknown);
      expect(r.excluded.join(), contains('jar'));
    });
  });

  group('JS 三族识别', () {
    test('defineSource( = drpy3', () {
      final r = SourceKindDetector.detectFromText(
        "defineSource({ host: 'https://demo.com', home() {} });",
      );
      expect(r.engine, SpiderEngineKind.drpy3);
      expect(r.zone, 'video');
      expect(r.label, '影视·drpy3(JS)');
    });

    test('var rule + lang dr2 = drpy2（压过 defineSource）', () {
      final r = SourceKindDetector.detectFromText('''
/*
@header({ title: '旧站', lang: 'dr2' })
*/
var rule = { title: '旧站', host: 'https://demo.com' };
defineSource({});
''');
      expect(r.engine, SpiderEngineKind.dr2);
    });

    test('__jsEvalReturn = qjs 蜘蛛', () {
      final r = SourceKindDetector.detectFromText(
        'export function __jsEvalReturn() { return {}; }',
      );
      expect(r.engine, SpiderEngineKind.qjs);
      expect(r.label, '影视·QuickJS 蜘蛛');
    });
  });

  group('JSON 规则形态（双维）', () {
    test('XBPQ 字段集 = XBPQ 规则（影视）', () {
      final r = SourceKindDetector.detectFromText(
        '{"站名":"示例站","分类url":"https://demo.com/vod/show/{cateId}.html",'
        '"分类":"电影&电视剧","分类值":"1&2","二级":"body&&.item",'
        '"搜索url":"https://demo.com/search/{wd}.html","筛选":"年份"}',
      );
      expect(r.engine, SpiderEngineKind.xbpq);
      expect(r.zone, 'video');
    });

    test('海阔规则 = 独立种（规则内 JS 片段不改判 JS/py）', () {
      final r = SourceKindDetector.detectFromText(
        '{"title":"黄果短剧","url":"https://demo.com","col_type":"movie_3",'
        '"find_rule":"js:var rule = {}; function home() { return 1; }",'
        '"searchFind":"js:let a = 1;"}',
      );
      expect(r.engine, SpiderEngineKind.hiker);
      expect(r.label, '海阔规则');
      expect(r.excluded.join(), contains('规则内 JS 片段'));
    });

    test('legado 数组形态 = 小说书源', () {
      final r = SourceKindDetector.detectFromText(
        '[{"bookSourceName":"书源甲","bookSourceUrl":"https://demo.com",'
        '"bookSourceType":0}]',
      );
      expect(r.engine, SpiderEngineKind.legado);
      expect(r.zone, 'novel');
      expect(r.label, '小说·legado 书源');
    });

    test('legado bookSourceType=1 = 听书、=2 = 漫画', () {
      final audio = SourceKindDetector.detectFromText(
        '{"bookSourceName":"听书源","bookSourceUrl":"https://demo.com",'
        '"bookSourceType":1}',
      );
      expect(audio.engine, SpiderEngineKind.legado);
      expect(audio.zone, 'audio');
      final comic = SourceKindDetector.detectFromText(
        '{"bookSourceName":"漫画源","bookSourceUrl":"https://demo.com",'
        '"bookSourceType":2}',
      );
      expect(comic.zone, 'comic');
    });

    test('idj 骨架与 TVBox 配置各归其种', () {
      final idj = SourceKindDetector.detectFromText(
        '{"manifest":{"id":"x"},"files":{}}',
      );
      expect(idj.engine, SpiderEngineKind.idj);
      final config = SourceKindDetector.detectFromText(
        '{"sites":[{"key":"a","name":"甲","api":"https://demo.com"}]}',
      );
      expect(config.engine, SpiderEngineKind.config);
    });
  });

  group('FXPK 清单×载荷互验', () {
    Map<String, dynamic> row({
      String zone = 'video',
      String file = 'demo.py',
    }) => {
      'id': 'apk_demo',
      'name': '演示站',
      'zone': zone,
      'contentType': zone,
      'adult': false,
      'sort': 1,
      'kind': 'pyImport',
      'file': file,
      'homeUrl': 'https://example.com',
      'ext': '',
    };

    test('声明与载荷一致：影视 py、无冲突', () {
      final pkg = buildFxpPackageBytes(
        pluginId: 'com.fanren.plugin.py.demo',
        name: '演示包',
        version: '1.0.0',
        stations: [row()],
        payloads: [(type: 'py', name: 'demo.py', bytes: utf8.encode(pyVideo))],
      );
      final r = SourceKindDetector.detectFromBytes(
        name: 'demo.exe',
        bytes: pkg,
      );
      expect(r.engine, SpiderEngineKind.py);
      expect(r.zone, 'video');
      expect(r.conflicts, isEmpty);
      expect(r.label, '影视·py 蜘蛛');
    });

    test('声明小说但载荷是漫画 py：必报分区冲突', () {
      final pkg = buildFxpPackageBytes(
        pluginId: 'com.fanren.plugin.py.demo2',
        name: '演示包2',
        version: '1.0.0',
        stations: [row(zone: 'novel')],
        payloads: [(type: 'py', name: 'demo.py', bytes: utf8.encode(pyComic))],
      );
      final stations = SourceKindDetector.detectFxpStations(pkg);
      expect(stations, hasLength(1));
      expect(stations.single.engine, SpiderEngineKind.py);
      expect(stations.single.conflicts.join(), contains('分区'));
    });
  });

  group('站点系统实探（假取回）', () {
    test('MacCMS JSON 形态命中', () async {
      Future<({int status, String body})?> fake(Uri u) async {
        if (u.path.endsWith('at/json')) {
          return (
            status: 200,
            body: '{"code":1,"total":5,"class":[{"type_id":1}],"list":[]}',
          );
        }
        return (status: 404, body: '');
      }

      final r = await SiteSystemProbe.probe('https://demo.com', fetcher: fake);
      expect(r.system, 'MacCMS');
      expect(r.format, 'json');
    });

    test('MacCMS XML 形态命中', () async {
      Future<({int status, String body})?> fake(Uri u) async {
        if (u.path.endsWith('at/json')) return (status: 404, body: '');
        return (
          status: 200,
          body:
              '<?xml version="1.0" encoding="utf-8"?>'
              '<rss version="5.1"><list page="1"></list></rss>',
        );
      }

      final r = await SiteSystemProbe.probe('https://demo.com', fetcher: fake);
      expect(r.system, 'MacCMS');
      expect(r.format, 'xml');
    });

    test('探不中如实回未认出（不装确定）', () async {
      Future<({int status, String body})?> fake(Uri u) async => null;
      final r = await SiteSystemProbe.probe('https://demo.com', fetcher: fake);
      expect(r.system, isNull);
      expect(r.confidence, lessThan(0.6));
    });
  });

  group('未识别纪律与条目互验', () {
    test('普通文本 = 未识别 + 已排除清单', () {
      final r = SourceKindDetector.detectFromText('hello world, just text');
      expect(r.engine, SpiderEngineKind.unknown);
      expect(r.isLowConfidence, isTrue);
      expect(r.excluded, isNotEmpty);
    });

    test('站行声明 qjs 但内容是 drpy3：报冲突、结论从内容', () {
      final site = T4Site(
        key: 'k1',
        name: '演示',
        api: '',
        sourceType: 'qjs-local',
      );
      final r = SourceKindDetector.detectForSite(
        site,
        fileContent: "defineSource({ host: 'https://demo.com' });",
      );
      expect(r.engine, SpiderEngineKind.drpy3);
      expect(r.conflicts.join(), contains('drpy3'));
    });

    test('CMS 站行直接给 MacCMS 系统名', () {
      final site = T4Site(
        key: 'k2',
        name: '采集站',
        api: 'https://demo.com/api.php/provide/vod/at/json',
        sourceType: 'cms1',
        category: '影视',
      );
      final r = SourceKindDetector.detectForSite(site);
      expect(r.engine, SpiderEngineKind.cms);
      expect(r.siteSystem, 'MacCMS');
      expect(r.zone, 'video');
    });
  });

  group('接线源码契约', () {
    test('裸 py 判区优先级：内容静态信号先于名签', () {
      final probe = File('lib/services/site/py_zone_probe.dart')
          .readAsStringSync();
      expect(probe.contains('SourceKindDetector'), isTrue);
      expect(probe.contains('zoneFromStaticContent'), isTrue);
    });

    test('AI 工具注册 detect_source_kind', () {
      final tools = File(
        'lib/services/gateway/mcp_tools/source_query_tools.dart',
      ).readAsStringSync();
      expect(tools.contains("'detect_source_kind'"), isTrue);
    });

    test('识别结果落账 API 在 SiteController（只增）', () {
      final svc = File('lib/services/site/site_service.dart')
          .readAsStringSync();
      expect(svc.contains('recordDetectedKind'), isTrue);
      expect(svc.contains('detectedKindOf'), isTrue);
    });
  });
}
