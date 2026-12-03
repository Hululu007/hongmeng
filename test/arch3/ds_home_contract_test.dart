import 'dart:io';

import 'package:ds_player/models/common/theme/ds_skin.dart';
import 'package:ds_player/services/transform/transform_icon_switcher.dart';
import 'package:ds_player/services/transform/transform_pack.dart';
import 'package:ds_player/services/transform/transform_ui_runtime.dart';
import 'package:flutter_test/flutter_test.dart';

/// DS 形态首页脸契约（DS 内核对齐第四段，清单 I2）：
/// - DS 包清单的界面段/图标段取值与登记表一致
/// - 壳子首页槽位按界面段布局键换脸（源码锚）
/// - DS 首页数据走现行站点体系同一收敛点、不另起数据账（源码锚）
/// - 皮肤 home/cards 令牌真消费（源码锚）
/// - 无皮肤时首页缺省规格＝官方实物众数（行为断言）
void main() {
  test('DS 包清单：界面 ds/主题 builtin/图标别名三方一致', () {
    expect(dsPackManifest.id, 'ds');
    expect(dsPackManifest.ui.homeLayoutKey, TransformUiRuntime.homeLayoutDs);
    expect(dsPackManifest.ui.themeKey, TransformUiRuntime.themeBuiltin);
    expect(dsPackManifest.settings.namespace, 'ds');
    expect(dsPackManifest.icon.aliasSuffix, 'IconDsAlias');
    expect(knownIconAliases['IconDsAlias'], 'ds');
    expect(dsPackManifest.validate(), isEmpty);
    // DS 布局键已登记（网关不拒）
    expect(
      TransformUiRuntime.knownHomeLayoutKeys,
      containsAll(['builtin', 'ds']),
    );
  });

  test('装配层 knownPacks 含 DS 包（源码锚）', () {
    final service =
        File('lib/services/transform/transform_pack_service.dart')
            .readAsStringSync();
    expect(service, contains('dsPackManifest'));
    expect(service, contains('ShellTransformUiGateway'));
    expect(service, contains('uiGateway: uiGateway'));
  });

  test('编排含界面步：正序执行＋反序回滚＋账本恢复（源码锚）', () {
    final manager =
        File('lib/services/transform/transform_manager.dart')
            .readAsStringSync();
    // applyPack 与 restoreFromJournal 各一处、回滚一处
    expect('applyUi(pack)'.allMatches(manager).length, 2);
    expect(manager, contains('await _uiGateway?.applyUi(prev);'));
  });

  test('壳子首页槽位换脸（源码锚）', () {
    final shell = File('lib/pages/shell/shell_page.dart').readAsStringSync();
    expect(shell, contains('const TransformHomeSlot()'));
    final slot =
        File('lib/pages/shell/transform_home_slot.dart').readAsStringSync();
    expect(slot, contains('TransformUiRuntime.homeLayoutKey'));
    expect(slot, contains('const DsHomePage()'));
    expect(slot, contains('const FanqieHomePage()'));
  });

  test('DS 首页数据路径与皮肤消费（源码锚）', () {
    final page =
        File('lib/pages/ds_home/ds_home_page.dart').readAsStringSync();
    // 数据：首页源解析＋HomeSiteFeed 收敛点＋分类走 T4Client
    expect(page, contains('SiteController.to.homeSite'));
    expect(page, contains('HomeSiteFeed.instance.snapshot'));
    expect(page, contains('T4Client(site).category('));
    // 入口：换源/开详情/点播页分类跳转全走现行共享口
    expect(page, contains('showSitePicker('));
    expect(page, contains('openVod('));
    expect(page, contains("switchToId('nav.vod')"));
    expect(page, contains('VodController.to.switchTab'));
    // 皮肤令牌消费：home 规格/卡片规格/画布渐变
    expect(page, contains('homeSpec(dark:'));
    expect(page, contains('cardSpec(spec.gridCard)'));
    expect(page, contains("tokens?.gradients['canvas']"));
    // 界面文案纪律：错误态只给中文固定文案，不外露原始异常
    expect(page, contains('首页加载失败，请检查网络或换个源试试'));
    expect(page, isNot(contains('e.toString()')));
  });

  test('无皮肤首页缺省规格＝官方实物众数', () {
    const spec = DsSkinHomeSpec.defaults;
    expect(spec.heroVariant, 'carouselStack');
    expect(spec.heroHeight, 160);
    expect(spec.heroIntervalMs, 4300);
    expect(spec.headerVariant, 'sectionTitle');
    expect(spec.toolbar, ['homeMode', 'layout', 'source']);
    expect(spec.chipsVariant, 'outline');
    expect(spec.filtersVariant, 'follow');
    expect(spec.sectionVariant, 'bar');
    expect(spec.gridCard, 'grid');
    expect(spec.gridAspect, 0.72);
    expect(spec.gridSpacingX, 13);
    expect(spec.gridSpacingY, 11);
  });

  test('Manifest 含 DS 别名且初始禁用（源码锚）', () {
    final manifest =
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    final idx = manifest.indexOf('.IconDsAlias');
    expect(idx, greaterThan(0));
    final block = manifest.substring(idx, idx + 200);
    expect(block, contains('android:enabled="false"'));
    expect(block, contains('android:label="DS"'));
  });
}
