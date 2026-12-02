/// 番茄小说详情页契约（2026-12-02 凡人阅读三区移植批）：
/// 凡人 DetailPage 形态（页头/简介/目录预览＋弹层/书评/书架丸/
/// 主钮开始·继续阅读）。本组钉死：① 字数与主钮文案纯函数；
/// ② 源码接线（fanqie_open 小说分发改新页、起读走 detail
/// 路由 autoReader、书架丸与 DetailController 同账联动书柜）。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/pages/fanqie/fanqie_novel_detail_page.dart';

void main() {
  group('文案纯函数', () {
    test('字数：万字折算与小字数原样', () {
      expect(novelWordCountLabel(0), '');
      expect(novelWordCountLabel(8500), '8500 字');
      expect(novelWordCountLabel(10000), '1 万字');
      expect(novelWordCountLabel(123456), '12.3 万字');
      expect(novelWordCountLabel(2000000), '200 万字');
    });

    test('主钮：无进度开始、有进度继续带章序', () {
      expect(novelReadButtonLabel(0), '开始阅读');
      expect(novelReadButtonLabel(4), '继续阅读 · 第 5 章');
    });
  });

  group('源码接线', () {
    test('fanqie_open 小说分发进新详情页', () {
      final open = File(
        'lib/pages/fanqie/fanqie_open.dart',
      ).readAsStringSync();
      expect(open, contains('FanqieNovelDetailPage'));
      expect(open, contains("item.kind == 'book'"));
    });

    test('详情页起读走 autoReader、书架丸联动书柜', () {
      final page = File(
        'lib/pages/fanqie/fanqie_novel_detail_page.dart',
      ).readAsStringSync();
      expect(page, contains('autoReader: true'));
      expect(page, contains('initialEpisode: chapterTitle'));
      expect(page, contains('FavoriteService.to.toggle'));
      expect(page, contains('NovelDownloadService.to.addOnlineEntry'));
      expect(page, contains('bookComments'));
      expect(page, contains('directoryChapters'));
    });

    test('听书钮直开听书详情页（任意 bookId 不按 kind 设门）', () {
      final page = File(
        'lib/pages/fanqie/fanqie_novel_detail_page.dart',
      ).readAsStringSync();
      expect(page, contains('FanqieAudioDetailPage'));
      expect(page, contains("'听书'"));
    });
  });
}
