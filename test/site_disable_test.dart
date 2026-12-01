// 源级启用/禁用（disabledSiteKeys，SOURCE-CHECK-DESIGN §3.2/§五）：
// 独立键集持久化（不进 T4Site）/ activeSites 过滤 / 首页源回落 /
// homeSite getter 禁用视作未配置。GStorage 临时目录隔离（backup_service_test 同范式）。
import 'dart:io';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  late Directory temp;

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('dsplayer_sitedis_test');
    await GStorage.init(dir: temp.path);
  });

  tearDownAll(() async {
    await Hive.close();
    await temp.delete(recursive: true).catchError((_) => temp);
  });

  T4Site siteOf(String key) => T4Site(
      key: key, name: '源-$key', api: 'https://x.example.com/api', fromProfile: null);

  group('disabledSiteKeys 源级启停（lib/services/site/site_service.dart）', () {
    late SiteController c;

    setUp(() {
      c = SiteController();
    });

    tearDown(() async {
      c.sites.clear();
      c.disabledKeys.clear();
      await GStorage.site.clear();
    });

    test('disableSites/enableSites：内存集增减 + isSiteDisabled 判定', () {
      c.disableSites(['a', 'b']);
      expect(c.isSiteDisabled('a'), isTrue);
      expect(c.isSiteDisabled('b'), isTrue);
      expect(c.isSiteDisabled('c'), isFalse);
      c.enableSites(['a']);
      expect(c.isSiteDisabled('a'), isFalse);
      expect(c.isSiteDisabled('b'), isTrue);
    });

    test('重复禁用/启用幂等：重复 key 不产生重复条目', () {
      c.disableSites(['a', 'a', 'b']);
      expect(c.disabledKeys.length, 2);
      c.enableSites(['c']); // 未禁用的 key enable 无效果
      expect(c.disabledKeys.length, 2);
    });

    test('持久化：disable 后落 site box disabledSiteKeys 键，可读回', () {
      c.disableSites(['manual_1', 'csp_x']);
      expect(c.readDisabledKeysFromBox(), {'manual_1', 'csp_x'});
      c.enableSites(['csp_x']);
      expect(c.readDisabledKeysFromBox(), {'manual_1'});
    });

    test('activeSites = sites − 禁用集（消费点矩阵统一口径）', () {
      c.sites.addAll([siteOf('a'), siteOf('b'), siteOf('c')]);
      c.disableSites(['b']);
      expect(c.activeSites.map((s) => s.key), ['a', 'c']);
      c.enableSites(['b']);
      expect(c.activeSites.length, 3);
    });

    test('禁用首页源 → homeSiteKey 回落 null（跟随点播）且持久化键清除', () {
      c.sites.add(siteOf('home1'));
      c.setHomeSiteKey('home1');
      expect(c.homeSiteKey.value, 'home1');
      c.disableSites(['home1']);
      expect(c.homeSiteKey.value, isNull);
      expect(GStorage.site.get('homeSiteKey'), isNull);
    });

    test('homeSite getter：键指向禁用源时视作未配置 → 跟随 current', () {
      c.sites.addAll([siteOf('home1'), siteOf('cur1')]);
      c.setCurrent(c.byKey('cur1'));
      c.setHomeSiteKey('home1');
      expect(c.homeSite?.key, 'home1');
      // 直接操作 Rx 集（模拟运行期禁用，不走 disableSites 的回落逻辑）
      c.disabledKeys.add('home1');
      expect(c.homeSite?.key, 'cur1');
      c.disabledKeys.remove('home1');
      expect(c.homeSite?.key, 'home1');
    });

    test('启用源恢复后 activeSites 重新包含（键集跨 profile 刷新稳定）', () {
      c.sites.addAll([siteOf('a')]);
      c.disableSites(['a']);
      expect(c.activeSites, isEmpty);
      // profile 刷新重建 sites（同 key 新实例）不影响禁用集
      c.sites.clear();
      c.sites.add(siteOf('a'));
      expect(c.isSiteDisabled('a'), isTrue);
      c.enableSites(['a']);
      expect(c.activeSites.map((s) => s.key), ['a']);
    });
  });
}
