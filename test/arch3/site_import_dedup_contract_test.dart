/// 片源导入去重契约（2026-12-10，用户真机报障「选择片源」里同一站
/// 出现两条）：
/// 一、导入时同站查重只比 key（SOURCE-COMPAT #57）——同一 key 经
///    「+」导入两次仍一条、导入新版本原位替换位置不变；不同 key
///    即不同站，`local_py_missav` 与 `local_py_MissAV TVBox源 v4`
///    两条并存不受影响（用户 2026-12-10 11:17 亲口令：这对不动）。
/// 二、收拢三处单点：`addSite` 原位替换、`_saveProfileSites` 写时
///    收拢、`_rebuildSites` 合成视图守卫；留行规则：字段更全者胜
///    （api/ext/icon/name/category 非空计数），平手留先出现。
/// 三、启用/收藏态是 key 级账，收拢前后不变。
/// 行为实证在工地 sim（纯 Dart 镜像，报告 REPORT_SOURCE_DEDUP.md）；
/// 本文件待 CI 跑：
///   flutter test --no-pub test/arch3/site_import_dedup_contract_test.dart
library;

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_env.dart';

T4Site _site(String key, {String name = '', String api = ''}) => T4Site(
      key: key,
      name: name.isEmpty ? '站$key' : name,
      api: api.isEmpty ? 'http://$key' : api,
    );

void main() {
  setUpAll(initTestEnv);

  group('addSite 同 key 原位替换（#57）', () {
    late SiteController c;

    setUp(() async {
      await resetBoxes(const ['site']);
      c = SiteController()..onInit();
    });

    tearDown(() async {
      await resetBoxes(const ['site']);
    });

    test('同一 key 导入两次仍一条', () {
      c
        ..addSite(_site('a'))
        ..addSite(_site('b'))
        ..addSite(_site('a', api: 'http://a/v2'));
      expect(c.sites.map((s) => s.key).toList(), ['a', 'b']);
    });

    test('导入新版本原位替换、位置不变、内容为新版', () {
      c
        ..addSite(_site('a'))
        ..addSite(_site('b'))
        ..addSite(_site('a', api: 'http://a/v2'));
      expect(c.sites[0].key, 'a');
      expect(c.sites[0].api, 'http://a/v2');
      expect(c.sites[1].key, 'b');
    });

    test('新站追加末尾', () {
      c
        ..addSite(_site('a'))
        ..addSite(_site('b'));
      expect(c.sites.map((s) => s.key).toList(), ['a', 'b']);
    });

    test('missav 两条并存不受影响', () {
      c
        ..addSite(_site('local_py_missav', name: 'missav(PY)', api: ''))
        ..addSite(_site('local_py_MissAV TVBox源 v4',
            name: 'MissAV TVBox源 v4(PY)', api: ''));
      expect(c.sites.map((s) => s.key).toList(), [
        'local_py_missav',
        'local_py_MissAV TVBox源 v4',
      ]);
      // 再导其中一条的同 key 新版，只换内容不并条
      c.addSite(_site('local_py_missav', name: 'missav(PY)', api: ''));
      expect(c.sites.length, 2);
    });

    test('禁用态按 key 保留', () {
      c
        ..addSite(_site('a'))
        ..disableSites(['a'])
        ..addSite(_site('a', api: 'http://a/v2'));
      expect(c.isSiteDisabled('a'), isTrue);
      expect(c.sites.length, 1);
    });

    test('收藏态按 key 保留', () {
      c
        ..addSite(_site('a'))
        ..setSiteFavorite('a', true)
        ..addSite(_site('a', api: 'http://a/v2'));
      expect(c.isSiteFavorite('a'), isTrue);
      expect(c.sites.length, 1);
    });
  });

  group('dedupSiteRowsByKey 纯函数（#57）', () {
    test('配置同 key 两条收拢剩一条，留较全者，位置为首次出现位', () {
      final out = SiteController.dedupSiteRowsByKey([
        T4Site(key: 'x', name: '站X', api: 'http://x'),
        _site('y'),
        T4Site(
          key: 'x',
          name: '站X',
          api: 'http://x',
          ext: 'e',
          icon: 'i',
          category: '影视',
        ),
      ]);
      expect(out.map((s) => s.key).toList(), ['x', 'y']);
      expect(out[0].ext, 'e');
      expect(out[0].icon, 'i');
    });

    test('完整度平手留先出现', () {
      final out = SiteController.dedupSiteRowsByKey([
        T4Site(key: 'k', name: '旧名', api: 'http://old'),
        T4Site(key: 'k', name: '新名', api: 'http://new'),
      ]);
      expect(out.length, 1);
      expect(out[0].name, '旧名');
    });

    test('空 key 不收拢', () {
      final out = SiteController.dedupSiteRowsByKey([
        T4Site(key: '', name: '无名1', api: ''),
        T4Site(key: '', name: '无名2', api: ''),
      ]);
      expect(out.length, 2);
    });

    test('不同 key 全保留', () {
      final out = SiteController.dedupSiteRowsByKey([
        _site('local_py_missav', name: 'missav(PY)', api: ''),
        _site('local_py_MissAV TVBox源 v4',
            name: 'MissAV TVBox源 v4(PY)', api: ''),
      ]);
      expect(out.length, 2);
    });
  });

  group('importConfigJson 写时收拢（#57）', () {
    late SiteController c;

    setUp(() async {
      await resetBoxes(const ['site']);
      c = SiteController()..onInit();
    });

    tearDown(() async {
      await resetBoxes(const ['site']);
    });

    test('同一配置列同一站两遍，落库只剩一条', () {
      final content = JsonUtils.encode({
        'sites': [
          {'key': 'cfg1', 'name': '配置站', 'api': 'http://cfg1', 'type': '1'},
          {'key': 'cfg1', 'name': '配置站', 'api': 'http://cfg1', 'type': '1'},
          {'key': 'cfg2', 'name': '配置站二', 'api': 'http://cfg2', 'type': '1'},
        ],
      });
      final r = c.importConfigJson(content);
      // 环内去重先把第二条记为更新，写时收拢再保证落库只有一条
      expect(r.added, 2);
      expect(r.updated, 1);
      expect(c.sites.where((s) => s.key == 'cfg1').length, 1);
      expect(c.sites.map((s) => s.key).toList(), ['cfg1', 'cfg2']);
    });
  });

  group('启动重建收拢存量重复对（#57）', () {
    setUp(() async {
      await resetBoxes(const ['site']);
    });

    tearDown(() async {
      await resetBoxes(const ['site']);
    });

    test('持久化快照含同 key 两条，onInit 后只剩一条且留较全者', () {
      // 直接种子 site box（模拟旧版本写下的重复快照）
      final seeded = [
        T4Site(key: 'local_py_dup', name: '重复站(PY)', api: ''),
        T4Site(key: 'local_py_other', name: '别的站(PY)', api: ''),
        T4Site(
          key: 'local_py_dup',
          name: '重复站(PY)',
          api: '',
          ext: 'e',
          icon: 'i',
          category: '影视',
        ),
      ];
      GStorage.site.put(
        'sites',
        seeded.map((s) => s.toDbMap()).toList(),
      );
      final cc = SiteController()..onInit();
      expect(cc.sites.map((s) => s.key).toList(),
          ['local_py_dup', 'local_py_other']);
      expect(cc.sites[0].ext, 'e');
      expect(cc.sites[0].icon, 'i');
    });
  });
}
