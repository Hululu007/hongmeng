/// 漫画阅读器接线契约（2026-12-02 凡人阅读三区移植批对账）：
/// 凡人官方链漫画阅读器＝条漫（默认）/翻页两模式＋页级进度＋
/// 单图缩放查看。多源合映漫画阅读器为已有同款（形态不同处：翻页以
/// 方向分页实现、无卷页动画——卷页归分流阅读器批的小说侧）：
/// 本组钉死既有接线不回退：方向三选、预加载 1–10 默认 3、
/// 页级进度经 HistoryService readerPage 落盘、单图全屏缩放。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/pages/reader/reader_controller.dart';

void main() {
  group('漫画阅读设置（ComicReaderSettings）', () {
    test('默认：条漫（纵向滚动）＋预加载 3 张', () {
      const s = ComicReaderSettings();
      expect(s.direction, ComicDirection.vertical);
      expect(s.preloadCount, 3);
    });

    test('方向三选齐备（条漫/左到右/右到左）', () {
      expect(ComicDirection.values, [
        ComicDirection.vertical,
        ComicDirection.ltr,
        ComicDirection.rtl,
      ]);
    });

    test('预加载序列化往返不丢、越界钳回 1–10', () {
      const s = ComicReaderSettings(
        direction: ComicDirection.rtl,
        preloadCount: 7,
      );
      final back = ComicReaderSettings.fromJson(s.toJson());
      expect(back.direction, ComicDirection.rtl);
      expect(back.preloadCount, 7);
      expect(
        ComicReaderSettings.fromJson({'preloadCount': 99}).preloadCount,
        10,
      );
    });
  });

  group('源码接线', () {
    test('页级进度经 readerPage 落 HistoryService', () {
      final c = File(
        'lib/pages/reader/reader_controller.dart',
      ).readAsStringSync();
      expect(c, contains('readerPage: k == PlayType.pics ? comicPage : null'));
    });

    test('单图全屏缩放查看器在位', () {
      final v = File(
        'lib/pages/reader/comic_reader_view.dart',
      ).readAsStringSync();
      expect(v, contains('InteractiveViewer'));
    });
  });
}
