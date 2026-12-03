/// 听书全来源统一契约（2026-12-03 用户令「听书不管什么来源一律进
/// 番茄听书播放面」）：
/// - openVod 分发位置：听书区分发必须排在普通详情 push 之前（下标断言）；
/// - 历史页/书架页听书分发串：番茄路保留、站点路改落站点听书详情页；
/// - 新页接线串：openFromDetail 入队/HistoryService 站点账/resumeStartFrom
///   清尾/听书区内换源；新页零 DS 详情引用（Routes.detail/DetailArgs）；
/// - 章节分段/倒序纯函数行为；
/// - 听书区判据正反例（siteZoneOf 单点）。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/detail/site_audio_detail_page.dart';
import 'package:ds_player/utils/site_zone.dart';

String _src(String path) => File(path).readAsStringSync();

T4Site _site({String category = '', String name = '测试源'}) =>
    T4Site(key: 'k_$name', name: name, api: '', category: category);

void main() {
  group('openVod 听书分发位置', () {
    final src = _src('lib/pages/shared/vod_entry.dart');

    test('听书分发在普通详情 push 之前', () {
      final audioAt = src.indexOf('siteZoneOf(site) == SiteZone.audio');
      final detailAt = src.indexOf('Routes.detail');
      expect(audioAt, greaterThanOrEqualTo(0), reason: '听书分发判据缺失');
      expect(detailAt, greaterThanOrEqualTo(0));
      expect(audioAt, lessThan(detailAt), reason: '听书分发必须先于 Routes.detail 拦截');
    });

    test('番茄虚拟站回番茄听书页、站点进站点听书详情页', () {
      expect(src, contains('FanqieSites.audioKey'));
      expect(src, contains('FanqieAudioDetailPage'));
      expect(src, contains('SiteAudioDetailPage'));
      // categoryTid 透传（mergeMode 与 DS 详情同口径）
      expect(src, contains('categoryTid: categoryTid'));
    });
  });

  group('历史页/书架页分发串', () {
    test('历史页：番茄先于删源判、站点听书进新页', () {
      final src = _src('lib/pages/history/history_page.dart');
      final fanqieAt = src.indexOf('FanqieSites.audioKey');
      final deletedAt = src.indexOf('原源已删除，无法打开');
      expect(fanqieAt, greaterThanOrEqualTo(0));
      expect(deletedAt, greaterThanOrEqualTo(0));
      expect(fanqieAt, lessThan(deletedAt), reason: '番茄虚拟站不在站点表，必须先于删源提示判');
      expect(src, contains('siteZoneOf(site) == SiteZone.audio'));
      expect(src, contains('SiteAudioDetailPage'));
    });

    test('书架页：番茄路契约串保留、站点路改落新页', () {
      final src = _src('lib/pages/shelf/shelf_page.dart');
      // 既有书架听书契约断言串（阅读移植批）全保留
      expect(src, contains('FanqieAudioDetailPage'));
      expect(src, contains('FanqieSites.audioKey'));
      expect(src, contains("sourceKind == 'audio'"));
      // 站点路改落站点听书详情页（byKey 解析、删源中文提示）
      expect(src, contains('SiteAudioDetailPage'));
      expect(src, contains('SiteController.to.byKey(siteKey)'));
    });
  });

  group('站点听书详情页接线串', () {
    final src = _src('lib/pages/detail/site_audio_detail_page.dart');

    test('播放/记账/续播/换源四件接线在位', () {
      expect(src, contains('openFromDetail'), reason: '点章入队起播');
      expect(src, contains('HistoryService.to.record'), reason: '站点账记章记秒');
      expect(src, contains('resumeStartFrom'), reason: '续听清尾折算');
      expect(src, contains('showZoneSitePicker'), reason: '换源只在听书区内选');
      expect(src, contains('SiteZone.audio'));
      expect(src, contains("sourceKind: 'audio'"), reason: '收藏联动统一书柜听书条目');
    });

    test('新页零 DS 通用详情引用', () {
      expect(src, isNot(contains('Routes.detail')));
      expect(src, isNot(contains('DetailArgs')));
    });

    test('新页不看音乐播放器总开关（落点本身即正落点）', () {
      expect(src, isNot(contains('musicPlayerEnabled')));
    });
  });

  group('章节分段/倒序纯函数', () {
    List<T4Episode> eps(int n) => [
      for (var i = 0; i < n; i++) T4Episode(name: '第${i + 1}章', url: 'u$i'),
    ];

    test('分段计数：50 一段、边界向上取整', () {
      expect(audioRangeCount(0), 0);
      expect(audioRangeCount(1), 1);
      expect(audioRangeCount(50), 1);
      expect(audioRangeCount(51), 2);
      expect(audioRangeCount(1131), 23);
    });

    test('分段区间：末段收尾到总数', () {
      expect(audioRangeBounds(total: 1131, rangeIndex: 0), (start: 0, end: 50));
      expect(audioRangeBounds(total: 1131, rangeIndex: 22), (
        start: 1100,
        end: 1131,
      ));
      expect(audioRangeBounds(total: 30, rangeIndex: 0), (start: 0, end: 30));
    });

    test('倒序：整表翻转、正序原样（不改原表）', () {
      final list = eps(3);
      expect(audioDisplayEpisodes(list, false).map((e) => e.name), [
        '第1章',
        '第2章',
        '第3章',
      ]);
      expect(audioDisplayEpisodes(list, true).map((e) => e.name), [
        '第3章',
        '第2章',
        '第1章',
      ]);
      expect(list.map((e) => e.name), ['第1章', '第2章', '第3章']);
    });

    test('显示序→原序下标：倒序镜像、正序恒等', () {
      expect(audioOriginIndex(desc: false, total: 100, displayIndex: 7), 7);
      expect(audioOriginIndex(desc: true, total: 100, displayIndex: 0), 99);
      expect(audioOriginIndex(desc: true, total: 100, displayIndex: 99), 0);
    });
  });

  group('听书区判据正反例', () {
    test('category 命中听书三词 → 听书区', () {
      expect(siteZoneOf(_site(category: '听书')), SiteZone.audio);
      expect(siteZoneOf(_site(category: '音乐')), SiteZone.audio);
      expect(siteZoneOf(_site(category: '听')), SiteZone.audio);
    });

    test('源名带 [听] 标签 → 听书区（即使 category 写影视）', () {
      expect(siteZoneOf(_site(category: '影视', name: '某源[听]')), SiteZone.audio);
    });

    test('小说/漫画/影视各归其区，不误判听书', () {
      expect(siteZoneOf(_site(category: '小说')), SiteZone.novel);
      expect(siteZoneOf(_site(category: '漫画')), SiteZone.comic);
      expect(siteZoneOf(_site(category: '影视')), SiteZone.video);
      expect(siteZoneOf(_site(category: '')), SiteZone.video);
    });
  });
}
