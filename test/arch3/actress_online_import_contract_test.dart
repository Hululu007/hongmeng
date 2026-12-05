/// 在线数据库（插件仓库）对齐契约（用户 2026-12-05 17:40
/// 令：数据库必须有在线导入、各壳按凡人口径对齐）：
/// ①查找纯判定——在市场归并条目里认领女优库数据库包，认领
/// 判据与市场改道同源（fxpIsActressDbDataEntry）：真条目
/// （com.fanren.plugin.data.actress_db / 20261129slim3）命
/// 中；索引数据包（actress_index）与普通站点包不误认；空集
/// 回 null；
/// ②失败分类纯判定——命中优先（缓存有货刷新失败也 found）；
/// 没来源报 noSource；索引全无且刷新失败报 fetchFailed；有
/// 索引没货报 notFound；三类原因文案互不相同、非空中文；
/// ③接线锚点——管理页有「在线数据库（插件仓库）」入口，走
/// ActressOnlineDb.lookup 查包、MarketManager.install 安装
/// （全页只此一处 install 调用）、XpDownloadDialog 下载窗、
/// ActressImportPresenter 接棒；服务层只查不导（不出现第二
/// 套导入实现的关键符号）。
/// 索引真拉取与真包下载/导入的端到端由本批 sim 在真索引＋
/// 真包上另行实证（报告 REPORT_ONLINE_IMPORT）。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/actress/actress_online_db.dart';
import 'package:ds_player/services/plugin_market/market_model.dart';

MarketEntry fxpEntry(String id, String version) => MarketEntry(
  id: id,
  name: id,
  version: version,
  type: kMarketTypeFxp,
  url: 'packages/x.exe',
);

MergedMarketEntry mergedOf(MarketEntry e) {
  final offer = MarketOffer(
    entry: e,
    sourceId: 'official',
    sourceName: '凡人APK站点插件仓库',
    sourceEnabled: true,
    resolvedUrl: 'https://example.invalid/${e.url}',
  );
  return MergedMarketEntry(id: e.id, name: e.name, best: offer, offers: [offer]);
}

void main() {
  group('认领纯判定（与市场改道同源）', () {
    test('真条目命中：actress_db / 20261129slim3', () {
      final db = fxpEntry('com.fanren.plugin.data.actress_db', '20261129slim3');
      final offer = pickActressDbOffer([
        mergedOf(fxpEntry('com.fanren.plugin.py.missav', '1.0')),
        mergedOf(db),
      ]);
      expect(offer, isNotNull);
      expect(offer!.entry.id, 'com.fanren.plugin.data.actress_db');
      expect(offer.entry.version, '20261129slim3');
    });

    test('索引数据包不误认（actress_index 走另一条改道）', () {
      final offer = pickActressDbOffer([
        mergedOf(fxpEntry('com.fanren.plugin.data.actress_index', '20261129')),
      ]);
      expect(offer, isNull);
    });

    test('空集与无数据包时回 null', () {
      expect(pickActressDbOffer(const []), isNull);
      expect(
        pickActressDbOffer([
          mergedOf(fxpEntry('com.fanren.plugin.module.actress', '1.0')),
        ]),
        isNull,
      );
    });
  });

  group('失败分类纯判定', () {
    test('命中永远优先：刷新失败但缓存有货仍 found', () {
      expect(
        classifyActressOnlineDbLookup(
          hasEnabledSource: true,
          anyIndexAvailable: true,
          anyRefreshFailed: true,
          found: true,
        ),
        ActressOnlineDbLookupKind.found,
      );
    });

    test('没来源先于网络失败报 noSource', () {
      expect(
        classifyActressOnlineDbLookup(
          hasEnabledSource: false,
          anyIndexAvailable: false,
          anyRefreshFailed: true,
          found: false,
        ),
        ActressOnlineDbLookupKind.noSource,
      );
    });

    test('索引全无且刷新失败报 fetchFailed；有索引没货报 notFound', () {
      expect(
        classifyActressOnlineDbLookup(
          hasEnabledSource: true,
          anyIndexAvailable: false,
          anyRefreshFailed: true,
          found: false,
        ),
        ActressOnlineDbLookupKind.fetchFailed,
      );
      expect(
        classifyActressOnlineDbLookup(
          hasEnabledSource: true,
          anyIndexAvailable: true,
          anyRefreshFailed: false,
          found: false,
        ),
        ActressOnlineDbLookupKind.notFound,
      );
      // 有缓存索引但刷新失败、索引里没货：仍是 notFound（不是网络错）。
      expect(
        classifyActressOnlineDbLookup(
          hasEnabledSource: true,
          anyIndexAvailable: true,
          anyRefreshFailed: true,
          found: false,
        ),
        ActressOnlineDbLookupKind.notFound,
      );
    });

    test('三类原因文案：非空、互不相同、found 为空串', () {
      final reasons = {
        for (final k in [
          ActressOnlineDbLookupKind.noSource,
          ActressOnlineDbLookupKind.fetchFailed,
          ActressOnlineDbLookupKind.notFound,
        ])
          k: actressOnlineDbLookupReason(k),
      };
      expect(reasons.values.every((r) => r.isNotEmpty), isTrue);
      expect(reasons.values.toSet().length, 3);
      expect(
        actressOnlineDbLookupReason(ActressOnlineDbLookupKind.found),
        isEmpty,
      );
    });
  });

  group('接线锚点', () {
    String read(String path) => File(path).readAsStringSync();

    test('管理页：在线入口与安装链接线齐全、install 只此一处', () {
      final src = read('lib/pages/actress/actress_db_manage_page.dart');
      expect(src, contains('在线数据库（插件仓库）'));
      expect(src, contains('ActressOnlineDb.lookup()'));
      expect(src, contains('XpDownloadDialog('));
      expect(src, contains('ActressImportPresenter.present()'));
      expect('MarketManager.install('.allMatches(src).length, 1);
      // 模块未装引导与本地导入同口径共用。
      expect(src, contains('ensureActressModuleForImport()'));
    });

    test('服务层：只查不导——数据源与市场同一本索引、无第二套导入', () {
      final src = read('lib/services/actress/actress_online_db.dart');
      expect(src, contains('MarketManager.refreshAll()'));
      expect(src, contains('MarketManager.merged()'));
      expect(src, contains('fxpIsActressDbDataEntry'));
      expect(src, isNot(contains('ActressDbImportService')));
      expect(src, isNot(contains('extractFxpDataPayloads')));
      expect(src, isNot(contains('ActressImportTask')));
      // 不新造仓库地址：文件里不出现任何 http 字面量。
      expect(src, isNot(contains('http')));
    });
  });
}
