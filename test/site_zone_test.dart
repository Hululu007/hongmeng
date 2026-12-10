// 多源合映「源按区分显示」批契约测试（规格单第三之二节）：区域判据
// siteZoneOf 互斥归一、各区过滤 sitesInZone 正反例（混表数据下每区
// 只出本区）、legado 源归区、听书与 _isMusicSite 同口径、换源收口
// 叠加（区域∩作用域）、空区不弹判据（区内名单为空）。
// 本机无 flutter 未执行，待 CI：flutter test --no-pub test/site_zone_test.dart
import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/utils/site_zone.dart';

T4Site _site(
  String key, {
  String name = '',
  String category = '',
  String sourceType = 't4',
}) =>
    T4Site(
      key: key,
      name: name.isEmpty ? key : name,
      api: '',
      category: category,
      sourceType: sourceType,
    );

/// 混表名单：影视/短剧/小说/听书/音乐/漫画/图片＋标签兜底＋legado 源
List<T4Site> _mixed() => [
      _site('v1', category: '影视'),
      _site('v2', category: '短剧'),
      _site('v3'), // 无类别 → 缺省影视
      _site('n1', category: '小说'),
      _site('n2', name: '笔趣阁[书]'), // 标签兜底小说
      _site('a1', category: '听书'),
      _site('a2', category: '音乐'),
      _site('a3', name: '有声[听]'), // 标签兜底听书
      _site('c1', category: '漫画'),
      _site('c2', category: '图片'),
      // legado 源：建行 category 已按 bookSourceType 显式写，sourceType
      // 为 legado——与蜘蛛源同判据同表（legado 批口径）
      _site('legado_n', category: '小说', sourceType: 'legado'),
      _site('legado_a', category: '听书', sourceType: 'legado'),
      _site('legado_c', category: '漫画', sourceType: 'legado'),
    ];

List<String> _keys(List<T4Site> sites) => sites.map((s) => s.key).toList();

void main() {
  group('区域归一 siteZoneOf', () {
    test('四区互斥：混表每个源恰归一区、四区并集=全表', () {
      final all = _mixed();
      final byZone = {
        for (final z in SiteZone.values)
          z: all.where((s) => siteZoneOf(s) == z).toList(),
      };
      final union = byZone.values.expand((e) => e).toList();
      expect(union.length, all.length);
      expect(_keys(union).toSet(), _keys(all).toSet());
    });

    test('影视区收影视＋短剧＋缺省，短剧不单列', () {
      expect(siteZoneOf(_site('x', category: '影视')), SiteZone.video);
      expect(siteZoneOf(_site('x', category: '短剧')), SiteZone.video);
      expect(siteZoneOf(_site('x')), SiteZone.video);
    });

    test('图片随漫画类（与 resolveSourceKind 同口径）', () {
      expect(siteZoneOf(_site('x', category: '图片')), SiteZone.comic);
      expect(siteZoneOf(_site('x', name: '推图[画]')), SiteZone.comic);
    });

    test('听书与 _isMusicSite 同口径：音乐/听/category 与 [听] 标签', () {
      expect(siteZoneOf(_site('x', category: '音乐')), SiteZone.audio);
      expect(siteZoneOf(_site('x', category: '听')), SiteZone.audio);
      expect(siteZoneOf(_site('x', category: '听书')), SiteZone.audio);
      expect(siteZoneOf(_site('x', name: '电台[听]')), SiteZone.audio);
      // [听] 标签优先于 category 字面：影视类目挂 [听] 归听书、不在影视露
      final tagged = _site('x', name: '某站[听]', category: '影视');
      expect(isAudioSite(tagged), isTrue);
      expect(siteZoneOf(tagged), SiteZone.audio);
    });

    test('小说标签兜底：[书] 无类别归小说', () {
      expect(siteZoneOf(_site('x', name: '笔趣阁[书]')), SiteZone.novel);
    });
  });

  group('各区过滤 sitesInZone（混表只出本区）', () {
    test('影视区只出影视/短剧/缺省，不含小说听书漫画', () {
      expect(
        _keys(sitesInZone(_mixed(), SiteZone.video)),
        ['v1', 'v2', 'v3'],
      );
    });

    test('小说区只出小说（含标签兜底与 legado 小说源）', () {
      expect(
        _keys(sitesInZone(_mixed(), SiteZone.novel)),
        ['n1', 'n2', 'legado_n'],
      );
    });

    test('听书区只出听书/音乐（含 legado 听书源）', () {
      expect(
        _keys(sitesInZone(_mixed(), SiteZone.audio)),
        ['a1', 'a2', 'a3', 'legado_a'],
      );
    });

    test('漫画区只出漫画/图片（含 legado 漫画源）', () {
      expect(
        _keys(sitesInZone(_mixed(), SiteZone.comic)),
        ['c1', 'c2', 'legado_c'],
      );
    });

    test('legado 源与蜘蛛源同判据：sourceType 不影响归区', () {
      for (final z in SiteZone.values) {
        final legado = _mixed()
            .where((s) => s.sourceType == 'legado')
            .where((s) => siteInZone(s, z))
            .length;
        final spider = _mixed()
            .where((s) => s.sourceType != 'legado')
            .where((s) => siteInZone(s, z))
            .length;
        expect(legado + spider, sitesInZone(_mixed(), z).length);
      }
      expect(siteZoneOf(_site('l', category: '小说', sourceType: 'legado')),
          siteZoneOf(_site('s', category: '小说')));
    });
  });

  group('换源收口叠加（区域 ∩ 作用域 also）', () {
    test('小说详情在 tab 作用域内换源：跨区勾选源被区域让位', () {
      final all = _mixed();
      // 作用域（特化 tab 并集口径的替身）：命中小说两源＋一个影视源
      bool scope(T4Site s) => {'n1', 'n2', 'v1'}.contains(s.key);
      final got = sitesInZone(all, SiteZone.novel, also: scope);
      expect(_keys(got), ['n1', 'n2']); // v1 被区域过滤挡下
    });

    test('影视详情换源：作用域内小说源不出现', () {
      final all = _mixed();
      bool scope(T4Site s) => {'n1', 'v1', 'v2'}.contains(s.key);
      final got = sitesInZone(all, SiteZone.video, also: scope);
      expect(_keys(got), ['v1', 'v2']);
    });
  });

  group('空区不弹判据', () {
    test('区内无源 → 名单为空（入口据此不弹）', () {
      final onlyVideo = [_site('v1', category: '影视')];
      expect(sitesInZone(onlyVideo, SiteZone.novel), isEmpty);
      expect(sitesInZone(onlyVideo, SiteZone.audio), isEmpty);
      expect(sitesInZone(onlyVideo, SiteZone.comic), isEmpty);
      expect(sitesInZone(onlyVideo, SiteZone.video), isNotEmpty);
    });

    test('空表 → 四区皆空', () {
      for (final z in SiteZone.values) {
        expect(sitesInZone(const [], z), isEmpty);
      }
    });

    test('作用域叠加后为空 → 同样判空（tab 内无本区源不弹）', () {
      final all = _mixed();
      bool scopeNovelOnly(T4Site s) => s.key == 'n1';
      expect(
        sitesInZone(all, SiteZone.video, also: scopeNovelOnly),
        isEmpty,
      );
    });
  });

  group('区域展示名', () {
    test('四区徽标文案', () {
      expect(siteZoneLabel(SiteZone.video), '影视');
      expect(siteZoneLabel(SiteZone.novel), '小说');
      expect(siteZoneLabel(SiteZone.audio), '听书');
      expect(siteZoneLabel(SiteZone.comic), '漫画');
    });
  });
}
