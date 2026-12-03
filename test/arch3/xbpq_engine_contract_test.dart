/// XBPQ 原生引擎接线契约（清单 J6）：引擎落位、T4 分发、
/// 站点落账、intake 嗅探、源种检测口径五处源码锚点在位，
/// 防后续批次无声摘除。引擎真逻辑在 test/xbpq_engine_test.dart。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String read(String path) => File(path).readAsStringSync();

void main() {
  group('XBPQ 原生引擎接线契约', () {
    test('引擎三件落位（规则模型/执行客户端/T4 适配/落账）', () {
      for (final path in [
        'lib/services/xbpq/xbpq_rule.dart',
        'lib/services/xbpq/xbpq_client.dart',
        'lib/services/xbpq/xbpq_engine_client.dart',
        'lib/services/xbpq/xbpq_store.dart',
      ]) {
        expect(File(path).existsSync(), isTrue, reason: path);
      }
      final client = read('lib/services/xbpq/xbpq_client.dart');
      // MacCMS 固定搜索式与 API 详情协议定式在位
      expect(client, contains('index.php/vod/search/page/'));
      expect(client, contains('ac=detail'));
      final store = read('lib/services/xbpq/xbpq_store.dart');
      expect(store, contains("sourceType: 'xbpq'"));
      expect(store, contains("category: '影视'"));
      expect(store, contains('缺少分类url'));
      expect(store, contains('页面解密'));
    });

    test('T4Site.isXbpq 与 T4Client 六方法分发在位', () {
      final t4 = read('lib/models/t4/t4.dart');
      expect(t4, contains("bool get isXbpq => sourceType == 'xbpq'"));
      final client = read('lib/services/t4/t4_client.dart');
      expect(client, contains("'[xbpq]'"));
      for (final call in [
        'xbpq.home()',
        'xbpq.category(',
        'xbpq.detail(',
        'xbpq.search(',
        'xbpq.playRaw(',
        'xbpq.action(',
      ]) {
        expect(client, contains(call), reason: call);
      }
    });

    test('SiteController xbpqSiteKeys 独立键集在位', () {
      final site = read('lib/services/site/site_service.dart');
      expect(site, contains("_xbpqKeysKey = 'xbpqSiteKeys'"));
      expect(site, contains('markXbpqSites'));
      expect(site, contains('unmarkXbpqSites'));
      expect(site, contains('xbpqSiteKeys.addAll(readXbpqKeysFromBox())'));
    });

    test('intake 嗅探 xbpq 锚键＋启动对账在位', () {
      final intake = read('lib/services/fxp_plugin/plugin_intake_service.dart');
      expect(intake, contains("return 'xbpq'"));
      expect(intake, contains('"分类url"'));
      expect(intake, contains('XbpqStore.instance.syncIntoSites()'));
      expect(intake, contains("kind == 'xbpq'"));
    });

    test('源种检测 XBPQ 排除注已更新（不再写无引擎）', () {
      final detector = read('lib/services/site/source_kind_detector.dart');
      expect(detector, isNot(contains('壳内无 XBPQ 引擎')));
      expect(detector, contains('XBPQ 原生引擎已就位'));
    });

    test('SOURCE-COMPAT #38 登记在位', () {
      final compat = read('docs/SOURCE-COMPAT.md');
      expect(compat, contains('| 38 |'));
      expect(compat, contains('XBPQ 声明式规则无原生引擎'));
    });
  });
}
