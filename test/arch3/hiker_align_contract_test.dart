/// 海阔功能对齐契约（用户 2026-12-05 17:56 令：海阔分享给
/// 其他壳，番茄 12.26 一期口径；其后追加同名替换/批量导入/
/// 剪切板全局弹窗三条共享规格）。本批钉：
/// ①口令编解码真行为——真草榴规则 buildShareCode 回环解码
///   逐字等、官方三形态（￥/rule:// / base64://@标题@）解出、
///   裸 JSON 与数组多条、云 6 取回地址/带密码/未知云中文
///   报错/返回体解析；
/// ②扫描与护栏纯函数——成段多口令切段（批量口径）、裸链接
///   不认、整段 JSON 单候选不重复计、摘要去空白同值；
/// ③接线锚点——插件区判据单点（isPluginZoneSite，isPluginSite
///   本体不动）、导入面板口令行与模块页同 run、长按海阔专属
///   支（分享写前记账/三路卸载/摘通用假删）、剪切板服务装
///   配（main 注册＋呈现回调、选站弹层顺手查、seen 账键）。
/// store 层真行为（同名替换账面/状态迁移/真删不复活）在
/// test/hiker_plugin_test.dart 的对齐组里钉。
/// 本机无钉版 Flutter 工具链时未执行，待 CI 跑：
///   flutter test --no-pub test/arch3/hiker_align_contract_test.dart
library;

import 'dart:convert' show base64Encode, utf8;
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/hiker_plugin/hiker_rule.dart';
import 'package:ds_player/services/hiker_plugin/hiker_token.dart';

String _src(String path) => File(path).readAsStringSync();

void main() {
  final fixture =
      File('test/fixtures/hiker/caoliu_real.json').readAsStringSync();
  final fixtureRule = HikerRule.parse(fixture);

  const demoRuleJson = '''
{"title": "演示站甲", "type": "video", "url": "https://a.example/",
 "find_rule": "js: setResult([])"}''';

  group('口令编解码（真行为）', () {
    test('真草榴规则：分享口令回环解码逐字等、分类 31 类', () {
      final code = HikerToken.buildShareCode(fixtureRule.jsonText);
      expect(code, startsWith('海阔视界规则分享，当前分享的是：小程序￥home_rule￥'));
      final maps = HikerToken.decodeTokenToRuleMaps(code);
      expect(maps, hasLength(1));
      final rebuilt = HikerRule(maps.first);
      expect(rebuilt.jsonText, fixtureRule.jsonText);
      expect(rebuilt.title, '🔞草榴视频');
      expect(rebuilt.classes, hasLength(31));
      expect(
        hikerRuleIdFor(rebuilt.title, rebuilt.url),
        hikerRuleIdFor(fixtureRule.title, fixtureRule.url),
      );
    });

    test('rule:// 与 base64://@标题@ 两形态解出同一规则', () {
      final code = HikerToken.buildShareCode(fixtureRule.jsonText);
      final fromRuleLink = HikerToken.decodeTokenToRuleMaps(
        'rule://${base64Encode(utf8.encode(code))}',
      );
      expect(fromRuleLink, hasLength(1));
      expect(HikerRule(fromRuleLink.first).title, fixtureRule.title);
      final fromB64Link = HikerToken.decodeTokenToRuleMaps(
        'base64://@${fixtureRule.title}@'
        '${base64Encode(utf8.encode(fixtureRule.jsonText))}',
      );
      expect(fromB64Link, hasLength(1));
      expect(HikerRule(fromB64Link.first).jsonText, fixtureRule.jsonText);
    });

    test('裸 JSON 直认；数组一次多条', () {
      expect(HikerToken.decodeTokenToRuleMaps(fixture), hasLength(1));
      final maps = HikerToken.decodeTokenToRuleMaps('[$demoRuleJson, $fixture]');
      expect(maps, hasLength(2));
    });

    test('认不出时抛中文原因', () {
      expect(
        () => HikerToken.decodeTokenToRuleMaps('随便一段文字'),
        throwsA(isA<HikerTokenException>()),
      );
    });

    test('云短码：云 6 地址取最后段、密码原样带入、未知云中文报错', () {
      expect(
        HikerToken.cloudApiUrl('小程序：测试 云6oooole/xxxxxx/abc123'),
        'https://pasteme.tyrantg.com/api/getContent/abc123',
      );
      expect(
        HikerToken.cloudApiUrl('云6oooole/ibjcvgj9yq2mjhpp@vqSHNl'),
        'https://pasteme.tyrantg.com/api/getContent/ibjcvgj9yq2mjhpp@vqSHNl',
      );
      expect(
        () => HikerToken.cloudApiUrl('云9oooole/zzzz'),
        throwsA(
          isA<HikerTokenException>().having(
            (e) => e.message,
            'message',
            contains('未公开'),
          ),
        ),
      );
      expect(HikerToken.cloudApiUrl('没有短码的文本'), isNull);
    });

    test('云返回体解析：成功取 data、4001 密码提示、其余没找到', () {
      expect(
        HikerToken.parseCloudApiResponse('{"return_code":0,"data":"口令"}'),
        '口令',
      );
      expect(
        () => HikerToken.parseCloudApiResponse('{"return_code":4001}'),
        throwsA(
          isA<HikerTokenException>().having(
            (e) => e.message,
            'message',
            contains('密码不对'),
          ),
        ),
      );
      expect(
        () => HikerToken.parseCloudApiResponse('{"return_code":4004}'),
        throwsA(isA<HikerTokenException>()),
      );
    });
  });

  group('扫描与护栏（纯函数）', () {
    test('成段多口令切 3 段：两条￥口令 + 一条云短码，序与名对位', () {
      final codeA = HikerToken.buildShareCode(fixtureRule.jsonText);
      final codeB = HikerToken.buildShareCode(
        HikerRule.parse(demoRuleJson).jsonText,
      );
      final text = '小程序：甲\n$codeA\n小程序：乙 云6oooole/xxxxxx/seg999\n$codeB';
      final candidates = HikerTokenScan.extract(text);
      expect(candidates, hasLength(3));
      expect(candidates[0].label, contains('草榴'));
      expect(candidates[2].label, contains('演示站甲'));
    });

    test('裸 https 链接不认（防骚扰）', () {
      expect(
        HikerTokenScan.extract('看看这个 https://example.com/abc 很好'),
        isEmpty,
      );
    });

    test('整段 JSON 只一个候选；正文嵌 JSON 不重复计', () {
      expect(HikerTokenScan.extract(fixture), hasLength(1));
      final mixed = '前文 $demoRuleJson 后文';
      expect(HikerTokenScan.extract(mixed), hasLength(1));
    });

    test('摘要：去首尾空白同值、异内容异值', () {
      final code = HikerToken.buildShareCode(fixtureRule.jsonText);
      expect(HikerToken.digestOf('  $code '), HikerToken.digestOf(code));
      expect(
        HikerToken.digestOf(code),
        isNot(HikerToken.digestOf('$code 改')),
      );
    });

    test('同规则换包装（￥→rule://）解出同 id；同 id 改一字文本不同', () {
      final code = HikerToken.buildShareCode(fixtureRule.jsonText);
      final rewrapped = HikerToken.decodeTokenToRuleMaps(
        'rule://${base64Encode(utf8.encode(code))}',
      );
      expect(rewrapped, hasLength(1));
      expect(
        hikerRuleIdFor(
          rewrapped.first['title'].toString(),
          rewrapped.first['url'].toString(),
        ),
        hikerRuleIdFor(fixtureRule.title, fixtureRule.url),
      );
      // 护栏③的反面：同名同址但内容改一字 → canonical 文本不同，
      // 不算「已导入」，剪切板照常弹（判定在 HikerStore
      // .hasRuleIdentical，store 层测试钉账面行为）。
      final mutated = HikerToken.decodeTokenToRuleMaps(
        fixture.replaceFirst('草榴', '草榴改'),
      );
      expect(mutated, hasLength(1));
      expect(HikerRule(mutated.first).jsonText, isNot(fixtureRule.jsonText));
    });
  });

  group('接线锚点', () {
    test('插件区判据单点：isPluginZoneSite 新增、isPluginSite 本体不动', () {
      final svc = _src('lib/services/site/site_service.dart');
      expect(svc, contains('bool isPluginZoneSite(String key)'));
      expect(
        svc,
        contains(
          'pluginSiteKeys.contains(key) || hikerSiteKeys.contains(key)',
        ),
      );
      expect(
        svc,
        contains(
          'bool isPluginSite(String key) => pluginSiteKeys.contains(key);',
        ),
      );
      final picker = _src('lib/pages/shared/site_picker_sheet.dart');
      expect(picker, contains('SiteController.to.isPluginZoneSite(s.key)'));
    });

    test('口令入口两处同 run：导入面板注册表行 + 模块页按钮', () {
      final panel = _src('lib/pages/shared/site_import_panel.dart');
      expect(panel, contains("id: 'hikerToken'"));
      expect(panel, contains('runHikerTokenImport(context)'));
      final modulePage = _src('lib/pages/hiker/hiker_module_page.dart');
      expect(modulePage, contains('runHikerTokenImport(context)'));
      expect(modulePage, contains('口令导入'));
    });

    test('长按海阔专属支：分享写前记账、三路卸载、摘通用假删/隐藏', () {
      final sheet = _src('lib/pages/shared/site_actions_sheet.dart');
      expect(sheet, contains('分享口令'));
      expect(sheet, contains('HikerClipboardService.markSelfCopied(code)'));
      expect(sheet, contains('_confirmUninstallHikerRule'));
      expect(sheet, contains('HikerStore.instance.removeBySiteKey'));
      expect(sheet, contains('FxpLoader.instance.uninstall'));
      // 删除/隐藏两路都带海阔排除
      expect(sheet, contains('!SiteController.to.isHikerSite(s.key)'));
    });

    test('剪切板全局弹窗装配：main 注册 + 呈现回调 + 选站顺手查 + seen 键', () {
      final main = _src('lib/main.dart');
      expect(main, contains('HikerClipboardService.instance.register()'));
      expect(main, contains('presentCandidates'));
      expect(main, contains('showHikerClipboardImportDialog'));
      final picker = _src('lib/pages/shared/site_picker_sheet.dart');
      expect(picker, contains('HikerClipboardService.instance.checkNow()'));
      final keys = _src('lib/utils/storage_key.dart');
      expect(keys, contains("hikerClipboardSeenDigest = 'hikerClipboardSeenDigest'"));
      final service =
          _src('lib/services/hiker_plugin/hiker_clipboard.dart');
      expect(service, contains('_allAlreadyImported'));
      expect(service, contains('AppLifecycleState.resumed'));
    });
  });
}
