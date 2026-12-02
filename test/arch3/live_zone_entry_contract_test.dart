/// 直播进区回执契约（2026-12-02 直播进区缺口批）：
/// 安装路本身早已通（市场 fxp 直播包/本地 .exe 经 intake 均直写
/// liveProfiles），缺的是回执与可达性三处——本组钉死：
/// ①市场装后支判据含 isLiveCategory（fxp 直播包 type 非 live，
/// 只看 e.isLive 恒假、装完不失效不告知）；
/// ②intake 回执纯函数按 zone 分数站行/直播行（纯直播包不再被
/// 说成「包含 1 个站」/「共 0 个站」），无直播行时与改前逐字同；
/// ③intake 装后守卫调 LiveController.invalidateSource；
/// ④插件中心本地导入放行 .exe 并接 intake 同路。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/fxp_plugin/fxp_package.dart';
import 'package:ds_player/services/fxp_plugin/plugin_intake_service.dart';
import 'package:ds_player/services/plugin_market/market_model.dart';

FxpStationRow _row(String zone) => FxpStationRow(
      id: 'row_$zone',
      name: '行$zone',
      zone: zone,
      contentType: zone,
      adult: false,
      sort: 0,
      kind: zone == 'live' ? 'liveM3u' : 'pyImport',
    );

String _read(String rel) {
  final f = File(rel);
  expect(f.existsSync(), isTrue, reason: '缺少文件：$rel');
  return f.readAsStringSync();
}

void main() {
  group('fxp 直播条目 parse 归一（A1 判据前提）', () {
    test('category=直播 → isLiveCategory 真、isLive 假、type=fxp', () {
      final e = MarketEntry.parse({
        'pluginId': 'com.fanren.plugin.live.demo',
        'name': '演示直播',
        'version': '1.0.0',
        'url': 'packages/demo_live.exe',
        'format': 'fxp1',
        'category': '直播',
      });
      expect(e, isNotNull);
      expect(e!.isFxp, isTrue);
      expect(e.isLiveCategory, isTrue);
      // 不是 DS 原生 type=live 电视包——只看 isLive 的旧判据恒假，
      // 这正是缺口 A1 的成因，钉死防回潮。
      expect(e.isLive, isFalse);
    });
  });

  group('intake 行计数 fxpIntakeRowCounts', () {
    test('纯直播包：站 0、直播 N', () {
      final c = fxpIntakeRowCounts([_row('live'), _row('live')]);
      expect(c.stationCount, 0);
      expect(c.liveCount, 2);
    });

    test('混合包：站行与直播行分数', () {
      final c = fxpIntakeRowCounts(
        [_row('video'), _row('novel'), _row('live')],
      );
      expect(c.stationCount, 2);
      expect(c.liveCount, 1);
    });

    test('空清单：全 0', () {
      final c = fxpIntakeRowCounts(const []);
      expect(c.stationCount, 0);
      expect(c.liveCount, 0);
    });
  });

  group('确认框内容句 fxpIntakeContentSentence', () {
    String sentence({
      bool isModule = false,
      String moduleId = '',
      String packageName = '演示包',
      bool hasHikerRule = false,
      int stationCount = 0,
      int liveCount = 0,
    }) =>
        fxpIntakeContentSentence(
          isModule: isModule,
          moduleId: moduleId,
          packageName: packageName,
          hasHikerRule: hasHikerRule,
          stationCount: stationCount,
          liveCount: liveCount,
        );

    test('纯站包与改前逐字同', () {
      expect(sentence(stationCount: 3), '包含 3 个站');
    });

    test('纯直播包：报直播源与去向、不冒充站', () {
      expect(
        sentence(liveCount: 2),
        '包含 2 个直播源（装后进电视页选源）',
      );
    });

    test('混合包：站与直播源并报', () {
      expect(
        sentence(stationCount: 3, liveCount: 2),
        '包含 3 个站、2 个直播源（装后进电视页选源）',
      );
    });

    test('模块句无直播行时与改前逐字同（演员库/其它模块）', () {
      expect(
        sentence(isModule: true, moduleId: 'actress'),
        '包含演员库模块，装上后入口会出现在导航里',
      );
      expect(
        sentence(isModule: true, moduleId: 'hiker', stationCount: 3),
        '包含模块「演示包」与 3 个站，装上后入口会出现在插件中心',
      );
    });

    test('模块句含直播行：并报且去向不变', () {
      expect(
        sentence(
          isModule: true,
          moduleId: 'actress',
          stationCount: 3,
          liveCount: 1,
        ),
        '包含演员库模块与 3 个站、1 个直播源（装后进电视页选源），装上后入口会出现在导航里',
      );
    });

    test('海阔句无直播行时与改前逐字同、含直播行并报', () {
      expect(
        sentence(hasHikerRule: true, stationCount: 3),
        '包含 1 个海阔规则与 3 个站',
      );
      expect(
        sentence(hasHikerRule: true, liveCount: 1),
        '包含 1 个海阔规则与 1 个直播源（装后进电视页选源）',
      );
    });
  });

  group('装后 toast 句 fxpIntakeInstalledSentence', () {
    test('纯直播：报数并指电视页选源', () {
      expect(
        fxpIntakeInstalledSentence(
          packageName: '演示包',
          stationCount: 0,
          liveCount: 2,
        ),
        '已安装直播源 2 个，切到电视页选源即见',
      );
    });

    test('混合：站数与直播源数并报', () {
      expect(
        fxpIntakeInstalledSentence(
          packageName: '演示包',
          stationCount: 3,
          liveCount: 2,
        ),
        '已安装插件「演示包」，共 3 个站、2 个直播源（直播源切到电视页选源即见）',
      );
    });

    test('纯站与改前逐字同；全 0 返回 null', () {
      expect(
        fxpIntakeInstalledSentence(
          packageName: '演示包',
          stationCount: 3,
          liveCount: 0,
        ),
        '已安装插件「演示包」，共 3 个站',
      );
      expect(
        fxpIntakeInstalledSentence(
          packageName: '演示包',
          stationCount: 0,
          liveCount: 0,
        ),
        isNull,
      );
    });
  });

  group('源码契约（接线不回潮）', () {
    test('市场装后支判据含 isLiveCategory 并调 invalidateSource', () {
      final src = _read('lib/pages/plugins/widgets/market_tab.dart');
      expect(src, contains('e.isLive || e.isLiveCategory'),
          reason: '装后支只看 e.isLive 时 fxp 直播包恒落通用支（缺口 A1）');
      expect(src, contains('LiveController.to.invalidateSource()'));
      expect(src, contains('切到电视页即生效'),
          reason: '装后须告知用户源去了电视页');
    });

    test('intake 装后守卫调 invalidateSource（未注册跳过）', () {
      final src =
          _read('lib/services/fxp_plugin/plugin_intake_service.dart');
      expect(src, contains('Get.isRegistered<LiveController>()'));
      expect(src, contains('LiveController.to.invalidateSource()'));
      expect(src, contains('result.lives.isNotEmpty'),
          reason: '失效通知须以本次真写入直播行为门');
    });

    test('插件中心本地导入放行 .exe 并接 intake 同路', () {
      final src = _read('lib/pages/plugins/plugins_page.dart');
      expect(src, contains("'apk', 'zip', 'json', 'exe'"),
          reason: '选文件扩展名缺 exe 时插件中心内选不到 .exe（缺口 B2）');
      expect(src, contains('PluginIntakeService.handleIncoming'),
          reason: '.exe 须交 intake 同路（嗅探→确认→FxpLoader），不另造装法');
    });
  });
}
