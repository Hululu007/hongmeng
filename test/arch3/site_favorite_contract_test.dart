/// 站点收藏契约（2026-12-02，用户令「站点收藏添加」）：
///
/// 一、收藏账（SiteController.favoriteSiteKeys）：有序表落 site box，
///    新收藏插表头（表序 = 收藏时间倒序）；增删幂等、空 key 忽略；
///    新实例从 box 读回（重启不丢）。
/// 二、展示纯函数 favoritePickerSites：按收藏表序出名单，收藏账里
///    的死条目（站点已不在名单）自动不显、同 key 回归按原位复现。
/// 三、生命周期（同 disabledKeys/webFullscreen 口径）：用户主动
///    删除（trashSites）清收藏；内部移除（removeSite，如插件卸载）
///    不清账——条目不显、重装同 key 收藏复现。
/// 四、接线源码契约：选站弹层 tag 行/过滤认收藏伪 tag，长按菜单
///    挂收藏开关。
library;

import 'dart:io';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/shared/site_picker_zones.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_env.dart';

T4Site _site(String key) => T4Site(key: key, name: '站$key', api: 'http://$key');

void main() {
  setUpAll(initTestEnv);

  group('SiteController 收藏账', () {
    late SiteController c;

    setUp(() async {
      await resetBoxes(const ['site']);
      c = SiteController()..onInit();
    });

    tearDown(() async {
      await resetBoxes(const ['site']);
    });

    test('收藏/取消收藏 + 落 site box', () {
      expect(c.setSiteFavorite('a', true), isTrue);
      expect(c.isSiteFavorite('a'), isTrue);
      expect(GStorage.site.get('favoriteSiteKeys'), ['a']);
      expect(c.setSiteFavorite('a', false), isTrue);
      expect(c.isSiteFavorite('a'), isFalse);
      expect(GStorage.site.get('favoriteSiteKeys'), isEmpty);
    });

    test('幂等：重复设置同值返回 false、表内不重复', () {
      expect(c.setSiteFavorite('a', true), isTrue);
      expect(c.setSiteFavorite('a', true), isFalse);
      expect(c.favoriteSiteKeys, ['a']);
      expect(c.setSiteFavorite('a', false), isTrue);
      expect(c.setSiteFavorite('a', false), isFalse);
    });

    test('空 key 忽略（防误写脏数据）', () {
      expect(c.setSiteFavorite('', true), isFalse);
      expect(c.toggleSiteFavorite(''), isFalse);
      expect(c.favoriteSiteKeys, isEmpty);
    });

    test('表序 = 收藏时间倒序（新收藏插表头）', () {
      c
        ..setSiteFavorite('a', true)
        ..setSiteFavorite('b', true)
        ..setSiteFavorite('c', true);
      expect(c.favoriteSiteKeys, ['c', 'b', 'a']);
      // 取消后重收藏 = 新的收藏时间，回到表头
      c
        ..setSiteFavorite('a', false)
        ..setSiteFavorite('a', true);
      expect(c.favoriteSiteKeys, ['a', 'c', 'b']);
    });

    test('toggle 返回切换后状态', () {
      expect(c.toggleSiteFavorite('a'), isTrue);
      expect(c.toggleSiteFavorite('a'), isFalse);
    });

    test('重启恢复：新实例从同一 box 读回收藏表', () {
      c
        ..setSiteFavorite('a', true)
        ..setSiteFavorite('b', true);
      final c2 = SiteController()..onInit();
      expect(c2.favoriteSiteKeys, ['b', 'a']);
      expect(c2.isSiteFavorite('a'), isTrue);
    });

    test('收藏与启停互不干涉（禁用站可收藏、收藏站可禁用）', () {
      c
        ..disableSites(['a'])
        ..setSiteFavorite('a', true);
      expect(c.isSiteDisabled('a'), isTrue);
      expect(c.isSiteFavorite('a'), isTrue);
      c.enableSites(['a']);
      expect(c.isSiteFavorite('a'), isTrue);
    });
  });

  group('favoritePickerSites 展示名单', () {
    test('按收藏表序出名单（非名单原序）', () {
      final sites = [_site('a'), _site('b'), _site('c')];
      final out = favoritePickerSites(sites, ['c', 'a']);
      expect(out.map((s) => s.key), ['c', 'a']);
    });

    test('死条目不显：收藏账有、名单里没有的 key 跳过', () {
      final sites = [_site('a'), _site('b')];
      final out = favoritePickerSites(sites, ['gone', 'b']);
      expect(out.map((s) => s.key), ['b']);
    });

    test('未收藏的站不进名单；空收藏表出空名单', () {
      final sites = [_site('a'), _site('b')];
      expect(favoritePickerSites(sites, const []), isEmpty);
      expect(favoritePickerSites(sites, ['a']).single.key, 'a');
    });
  });

  group('收藏生命周期', () {
    late SiteController c;

    setUp(() async {
      await resetBoxes(const ['site']);
      c = SiteController()..onInit();
    });

    tearDown(() async {
      await resetBoxes(const ['site']);
    });

    test('用户主动删除（trashSites）清收藏：恢复后为未收藏态', () async {
      c
        ..addSite(_site('x'))
        ..setSiteFavorite('x', true);
      expect(c.isSiteFavorite('x'), isTrue);

      await c.trashSites(['x'], from: 'manual');
      expect(c.byKey('x'), isNull);
      expect(c.isSiteFavorite('x'), isFalse,
          reason: '删源即清收藏，同 disabledKeys 生命周期口径');
      expect(GStorage.site.get('favoriteSiteKeys'), isEmpty);
    });

    test('内部移除（removeSite）不清账：不显但同 key 回归即复现', () {
      c
        ..addSite(_site('fxp_p1'))
        ..setSiteFavorite('fxp_p1', true);
      // 插件卸载路：removeSite 摘行（fxp_loader 实证路径）
      c.removeSite('fxp_p1');
      expect(
        favoritePickerSites(c.sites.toList(), c.favoriteSiteKeys),
        isEmpty,
        reason: '站不在名单 → 收藏筛选里不显死条目',
      );
      expect(c.isSiteFavorite('fxp_p1'), isTrue, reason: '账保留');
      // 同 key 重新装回：按原收藏位复现
      c.addSite(_site('fxp_p1'));
      expect(
        favoritePickerSites(c.sites.toList(), c.favoriteSiteKeys)
            .map((s) => s.key),
        ['fxp_p1'],
      );
    });
  });

  group('接线源码契约', () {
    test('选站弹层认收藏伪 tag（tag 行＋过滤＋自动化 id）', () {
      final src =
          File('lib/pages/shared/site_picker_sheet.dart').readAsStringSync();
      expect(src, contains('kSitePickerFavoriteTag'));
      expect(src, contains('favoritePickerSites'));
      expect(src, contains("'site.tag_favorite'"));
      expect(src, contains('favoriteSiteKeys'));
    });

    test('长按菜单挂收藏开关、分区透视卡带星标', () {
      final actions =
          File('lib/pages/shared/site_actions_sheet.dart').readAsStringSync();
      expect(actions, contains('toggleSiteFavorite'));
      final area =
          File('lib/pages/shared/site_picker_list_area.dart')
              .readAsStringSync();
      expect(area, contains('favoriteKeys'));
      expect(area, contains('Icons.star_rounded'));
    });
  });
}
