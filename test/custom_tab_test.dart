import 'package:ds_player/models/common/custom_tab.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/source_kind.dart';
import 'package:flutter_test/flutter_test.dart';

T4Site site(String key,
        {String name = '', String category = '', String api = ''}) =>
    T4Site(key: key, name: name.isEmpty ? key : name, api: api, category: category);

void main() {
  group('siteCategoryOf 归一化', () {
    test('category 字面优先', () {
      expect(siteCategoryOf(site('a', category: '音乐')), '音乐');
      expect(siteCategoryOf(site('a', name: 'XX[书]', category: '影视')),
          '影视');
    });

    test('字面空白走标签兜底（[书][画][漫][听]）', () {
      expect(siteCategoryOf(site('a', name: '阅读助手[书]')), '小说');
      expect(siteCategoryOf(site('a', name: '漫画大全[画]')), '漫画');
      expect(siteCategoryOf(site('a', name: '某某漫[漫]')), '漫画');
      expect(siteCategoryOf(site('a', name: '听风[听]')), '听书');
    });

    test('category 全空白（含纯空格）走兜底，全缺省影视', () {
      expect(siteCategoryOf(site('a', name: '某某源', category: '  ')), '影视');
      expect(siteCategoryOf(site('a')), '影视');
    });
  });

  group('matchCustomTab 维度语义', () {
    final novel = site('n1', name: '笔趣阁', category: '小说');
    final music = site('m1', name: '某音乐', category: '音乐');
    final listen = site('l1', name: '某听书', category: '听书');
    final video = site('v1', name: '某影视', category: '影视');
    final all = [novel, music, listen, video];

    test('两维全空 = 匹配全部源', () {
      const cfg = CustomTabConfig(id: 't', label: '全部');
      expect(matchSites(all, cfg).length, 4);
    });

    test('类别维内 OR', () {
      const cfg = CustomTabConfig(
          id: 't', label: '音乐听书', categories: ['音乐', '听书']);
      expect(matchSiteKeys(all, cfg), {'m1', 'l1'});
    });

    test('白名单维内 OR', () {
      const cfg = CustomTabConfig(id: 't', label: '勾选', siteKeys: ['n1', 'v1']);
      expect(matchSiteKeys(all, cfg), {'n1', 'v1'});
    });

    test('维度间并集（类别 ∪ 白名单，2026-10-03 用户拍板）', () {
      // n1：既在类别又在白名单；m1：只在白名单（音乐，被类别补充进来）；
      // n2：只在类别（小说，白名单外仍命中）——并集两侧都生效
      final unionAll = [
        site('n1', name: '笔趣', category: '小说'),
        site('m1', name: '某音乐', category: '音乐'),
        site('n2', name: '某小说', category: '小说'),
        site('v1', name: '某影视', category: '影视'),
      ];
      const cfg = CustomTabConfig(
          id: 't', label: '并', categories: ['小说'], siteKeys: ['n1', 'm1']);
      expect(matchSiteKeys(unionAll, cfg), {'n1', 'm1', 'n2'});
    });

    test('只设单维：另一维不参与（空维度非「不限」）', () {
      // 只设类别：白名单空维度不参与，听书源不因「不限」而命中
      const musicOnly =
          CustomTabConfig(id: 't', label: '音乐', categories: ['音乐']);
      expect(matchCustomTab(musicOnly, listen), isFalse);
      expect(matchCustomTab(musicOnly, music), isTrue);
      // 只设白名单：类别空维度不参与
      const keysOnly = CustomTabConfig(id: 't', label: '勾', siteKeys: ['n1']);
      expect(matchCustomTab(keysOnly, novel), isTrue);
      expect(matchCustomTab(keysOnly, video), isFalse);
    });

    test('源类型维（家族 tag，2026-10-13 加维）', () {
      final webSite = site('local_web_x', api: 'https://a.com');
      final t4Site = site('hipy_py_novel', api: 'https://b/c.php');
      // 只设类型：web 命中 web 源，t4/py 源不命中（类别/白名单空维不参与）
      const webOnly = CustomTabConfig(id: 't', label: 'Web', types: ['web']);
      expect(matchCustomTab(webOnly, webSite), isTrue);
      expect(matchCustomTab(webOnly, t4Site), isFalse);
      expect(matchCustomTab(webOnly, novel), isFalse);
      // 类型维内 OR：hipy 与 web 并存时任一命中即收录
      const two = CustomTabConfig(id: 't', label: '混', types: ['web', 'hipy']);
      expect(matchCustomTab(two, t4Site), isTrue);
      // 维度间并集：类别 ∪ 类型（音乐类 hipy 源 + web 源都进来）
      final m = site('hipy_py_m', api: 'https://b/c.php', category: '音乐');
      const catType = CustomTabConfig(
          id: 't', label: '并', categories: ['音乐'], types: ['web']);
      expect(matchCustomTab(catType, m), isTrue);
      expect(matchCustomTab(catType, webSite), isTrue);
      expect(matchCustomTab(catType, listen), isFalse);
    });

    test('标签兜底源按归一化类别命中', () {
      final tagNovel = site('t1', name: '阅读[书]');
      const cfg =
          CustomTabConfig(id: 't', label: '小说', categories: ['小说']);
      expect(matchCustomTab(cfg, tagNovel), isTrue);
      expect(matchCustomTab(cfg, video), isFalse);
    });

    test('类别按字面精确匹配，不语义合并（听书 ≠ 音乐）', () {
      const cfg = CustomTabConfig(id: 't', label: '音乐', categories: ['音乐']);
      expect(matchCustomTab(cfg, listen), isFalse);
    });
  });

  group('JSON round-trip', () {
    test('toJson/fromJson 保真（含图片路径）', () {
      const cfg = CustomTabConfig(
        id: 'abc',
        label: '小说',
        emoji: '📖',
        iconPath: 'file:///sdcard/icon.png',
        iconKey: 'book',
        categories: ['小说'],
        types: ['web', 'dr2'],
        siteKeys: ['n1', 'n2'],
        enabled: false,
      );
      final back = CustomTabConfig.fromJson(JsonUtils.parse(JsonUtils.encode(cfg.toJson())));
      expect(back.id, 'abc');
      expect(back.label, '小说');
      expect(back.emoji, '📖');
      expect(back.iconPath, 'file:///sdcard/icon.png');
      expect(back.iconKey, 'book');
      expect(back.categories, ['小说']);
      expect(back.types, ['web', 'dr2']);
      expect(back.siteKeys, ['n1', 'n2']);
      expect(back.enabled, isFalse);
      // assets:// 协议同样保真
      const asset = CustomTabConfig(
          id: 'x', label: 'y', iconPath: 'assets://images/i.png');
      final back2 =
          CustomTabConfig.fromJson(JsonUtils.parse(JsonUtils.encode(asset.toJson())));
      expect(back2.iconPath, 'assets://images/i.png');
    });

    test('默认值与坏数据容错', () {
      final d = CustomTabConfig.fromJson(null);
      expect(d.enabled, isTrue);
      expect(d.categories, isEmpty);
      final bad = CustomTabConfig.fromJson({'id': 'x'});
      expect(bad.label, '');
      // 非法 emoji 键缺省 → null；enabled 非 bool → true
      final raw = CustomTabConfig.fromJson(JsonUtils.parse('{"id":"y","label":"z"}'));
      expect(raw.emoji, isNull);
      expect(raw.enabled, isTrue);
    });

    test('listFromPref：坏项剔除、空表、非 JSON', () {
      expect(CustomTabConfig.listFromPref(null), isEmpty);
      expect(CustomTabConfig.listFromPref(''), isEmpty);
      expect(CustomTabConfig.listFromPref('not json'), isEmpty);
      final list = CustomTabConfig.listFromPref(JsonUtils.encode([
        {'id': 'a', 'label': '小说'},
        {'label': '无id'},
        {'id': 'b', 'label': '音乐', 'categories': ['音乐']},
      ]));
      expect(list.length, 2);
      expect(list[0].id, 'a');
      expect(list[1].categories, ['音乐']);
    });
  });

  test('matchSummary 条件摘要', () {
    final all = [
      site('n1', category: '小说'),
      site('n2', category: '小说'),
      site('m1', category: '音乐'),
    ];
    expect(
        matchSummary(
            all, const CustomTabConfig(id: 't', label: '小说', categories: ['小说'])),
        contains('类别：小说'));
    expect(
        matchSummary(
            all, const CustomTabConfig(id: 't', label: '小说', categories: ['小说'])),
        contains('2 个源'));
    expect(
        matchSummary(all,
            const CustomTabConfig(id: 't', label: '勾', siteKeys: ['n1', 'm1'])),
        contains('指定 2 个源'));
    expect(
        matchSummary(
            all,
            const CustomTabConfig(
                id: 't', label: 'Web', types: ['web', 'dr2'])),
        contains('类型：WEB · DR2'));
    expect(matchSummary(all, const CustomTabConfig(id: 't', label: '全')),
        contains('同点播'));
  });

  test('newId 唯一性', () {
    final ids = {for (var i = 0; i < 100; i++) CustomTabConfig.newId()};
    expect(ids.length, 100);
  });
}
