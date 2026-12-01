// ignore_for_file: cascade_invocations
import 'package:ds_player/models/common/custom_tab.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/storage.dart' show GStorage;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_env.dart';

void main() {
  late SiteController c;

  setUp(() async {
    await initTestEnv();
    await resetBoxes(['site', 'setting']);
    c = SiteController()..onInit();
    c.addSite(T4Site(
        key: 'manual_n1', name: '笔趣阁', api: 'https://a/1', category: '小说'));
    c.addSite(T4Site(
        key: 'manual_n2', name: '某小说', api: 'https://a/2', category: '小说'));
    c.addSite(T4Site(
        key: 'manual_m1', name: '某音乐', api: 'https://a/3', category: '音乐'));
  });

  const novelCfg = CustomTabConfig(id: 'tab1', label: '小说', categories: ['小说']);

  T4Site byKey(String key) => c.sites.firstWhere((s) => s.key == key);

  test('懒初始化 = 过滤器首个命中源；setScopedSite 写+持久化', () {
    expect(c.scopedSite('tab1', cfg: novelCfg)?.key, 'manual_n1');
    // 懒初始化后写记忆
    c.setScopedSite('tab1', byKey('manual_n2'));
    expect(c.scopedSite('tab1')?.key, 'manual_n2');
    // 持久化可查
    expect(GStorage.site.get('lastSiteKey:tab:tab1')?.toString(), 'manual_n2');
  });

  test('重启恢复持久化记忆（新实例读回）', () {
    c.setScopedSite('tab1', byKey('manual_n2'));
    final c2 = SiteController()..onInit();
    expect(c2.scopedSite('tab1', cfg: novelCfg)?.key, 'manual_n2');
  });

  test('cfg 空时只读不初始化', () {
    expect(c.scopedSite('tab1'), isNull);
    // 不留持久化
    expect(GStorage.site.get('lastSiteKey:tab:tab1'), isNull);
  });

  test('revalidate：记忆源被删 → 回退首个命中源', () {
    c.setScopedSite('tab1', byKey('manual_n2'));
    c.removeSite('manual_n2');
    c.revalidateScopedSites([novelCfg]);
    expect(c.scopedSite('tab1')?.key, 'manual_n1');
  });

  test('revalidate：过滤器收窄后不再命中 → 回退', () {
    c.setScopedSite('tab1', byKey('manual_n1'));
    // 收窄为「音乐类 + 勾 manual_n2」（OR 语义下收窄=任一参与维度都不再
    // 命中旧记忆）：n1（小说）类别不命中且不在白名单 → 回退首个命中源 n2
    const narrowed = CustomTabConfig(
        id: 'tab1', label: '小说', categories: ['音乐'], siteKeys: ['manual_n2']);
    c.revalidateScopedSites([narrowed]);
    expect(c.scopedSite('tab1')?.key, 'manual_n2');
  });

  test('revalidate：命中为空 → 置空 + 清持久化', () {
    c.setScopedSite('tab1', byKey('manual_n1'));
    const emptyCfg =
        CustomTabConfig(id: 'tab1', label: '空', categories: ['不存在类']);
    c.revalidateScopedSites([emptyCfg]);
    expect(c.scopedSite('tab1', cfg: emptyCfg), isNull);
    expect(GStorage.site.get('lastSiteKey:tab:tab1'), isNull);
  });

  test('revalidate：配置已删的作用域整档清理', () {
    c.setScopedSite('tab1', byKey('manual_n1'));
    c.setScopedSite('tab2', byKey('manual_m1'));
    // 只保留 tab1 的配置 → tab2 作用域应被清理
    c.revalidateScopedSites([novelCfg]);
    expect(GStorage.site.get('lastSiteKey:tab:tab2'), isNull);
    // tab1 记忆保留
    expect(GStorage.site.get('lastSiteKey:tab:tab1')?.toString(), 'manual_n1');
  });

  test('作用域与全局 current 互不污染', () {
    c.setCurrent(byKey('manual_m1'));
    c.setScopedSite('tab1', byKey('manual_n1'));
    expect(c.current.value?.key, 'manual_m1');
    expect(c.scopedSite('tab1')?.key, 'manual_n1');
  });
}
