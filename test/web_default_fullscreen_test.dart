// Web 源「默认全屏打开」单测（2026-10-19 用户需求）：
// ① 判定纯函数 —— 四条前置（Web 源 / 勾了标志 / 已在壳页 / 不是全屏页）
//    任一不满足都不得自动进全屏（防叠栈、防抢别的路由）；
// ② SiteController 按源键集 —— 读写一致、幂等、落 site box、
//    删源时随条目清理（恢复后为默认关）。
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/web/web_pane.dart';
import 'package:ds_player/router/app_pages.dart' show Routes;
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_env.dart';

void main() {
  setUpAll(initTestEnv);

  group('shouldAutoOpenFullscreen 判定', () {
    bool judge({
      bool isWeb = true,
      bool flagOn = true,
      bool hostVisible = true,
      String currentRoute = Routes.shell,
    }) =>
        shouldAutoOpenFullscreen(
          isWeb: isWeb,
          flagOn: flagOn,
          hostVisible: hostVisible,
          currentRoute: currentRoute,
          shellRoute: Routes.shell,
          fullscreenRoute: Routes.webFs,
        );

    test('五条都满足 → 自动进全屏', () {
      expect(judge(), isTrue);
    });

    test('非 Web 源 → 不进（即便标志误置）', () {
      expect(judge(isWeb: false), isFalse);
    });

    test('未勾默认全屏 → 不进', () {
      expect(judge(flagOn: false), isFalse);
    });

    test('本 pane 所在 tab 不可见 → 不进（首页/点播双 pane 常驻防抢）', () {
      expect(judge(hostVisible: false), isFalse,
          reason: '用户在别的 tab 时，后台 pane 不得推全屏');
    });

    test('已在全屏页 → 不再进（防叠栈）', () {
      expect(judge(currentRoute: Routes.webFs), isFalse);
    });

    test('当前不在壳页（弹层/详情/启动期别的路由）→ 不进', () {
      for (final r in [Routes.detail, Routes.settings, '/disclaimer']) {
        expect(judge(currentRoute: r), isFalse, reason: '路由 $r 不该自动全屏');
      }
    });
  });

  group('SiteController 按源默认全屏键集', () {
    late SiteController c;

    setUp(() async {
      await resetBoxes(const ['site']);
      c = SiteController()..onInit();
    });

    tearDown(() async {
      await resetBoxes(const ['site']);
    });

    test('写读一致 + 落 site box（跨实例稳定，profile 刷新不丢）', () {
      expect(c.setWebFullscreenDefault('web_a', true), isTrue);
      expect(c.isWebFullscreenDefault('web_a'), isTrue);
      expect(c.webFullscreenKeys, {'web_a'});
      expect(GStorage.site.get('webFullscreenDefaultKeys'), ['web_a']);

      // 新实例（模拟重启/重建）从同一 box 读回
      final c2 = SiteController()..onInit();
      expect(c2.isWebFullscreenDefault('web_a'), isTrue);
    });

    test('幂等：重复设置同值返回 false 且不重复落盘', () {
      expect(c.setWebFullscreenDefault('web_a', true), isTrue);
      expect(c.setWebFullscreenDefault('web_a', true), isFalse);
      expect(c.webFullscreenKeys.length, 1);
      expect(c.setWebFullscreenDefault('web_a', false), isTrue);
      expect(c.setWebFullscreenDefault('web_a', false), isFalse);
      expect(c.webFullscreenKeys, isEmpty);
    });

    test('空 key 忽略（防误写脏数据）', () {
      expect(c.setWebFullscreenDefault('', true), isFalse);
      expect(c.webFullscreenKeys, isEmpty);
    });

    test('多个源各自独立（A 全屏不影响 B）', () {
      c
        ..setWebFullscreenDefault('web_a', true)
        ..setWebFullscreenDefault('web_b', true)
        ..setWebFullscreenDefault('web_a', false);
      expect(c.isWebFullscreenDefault('web_a'), isFalse);
      expect(c.isWebFullscreenDefault('web_b'), isTrue);
    });

    test('删源（进回收站）时标志随条目清理：恢复后为默认关', () async {
      c
        ..addSite(T4Site(
          key: 'web_x',
          name: 'X',
          api: 'web://x.example',
          sourceType: 'web',
        ))
        ..setWebFullscreenDefault('web_x', true);
      expect(c.isWebFullscreenDefault('web_x'), isTrue);

      await c.trashSites(['web_x'], from: 'manual');
      expect(c.byKey('web_x'), isNull);
      expect(c.isWebFullscreenDefault('web_x'), isFalse,
          reason: '删除后标志必须清，防恢复回来莫名全屏');
      expect(GStorage.site.get('webFullscreenDefaultKeys'), isEmpty);
    });
  });
}
