/// 番茄首页继续阅读行契约（2026-12-02 凡人阅读三区移植批）：
/// 凡人继续阅读行＝仅推荐页签、有阅读史时一行文字、点进续读、
/// 可关持久化；多源合映一期未随迁（phase-2 seam）。本组钉死：
/// ① 挑行口径（番茄小说/漫画站键＋带阅读进度、按时间取最近）；
/// ② 听书/视频史不入行；③ 源码接线（首页推荐页签挂行、关闭位
/// 落 Pref）。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/pages/fanqie/widgets/home_reading_row.dart';
import 'package:ds_player/services/fanqie/fanqie_sites.dart';

MapEntry<String, Map<String, dynamic>> _entry(
  String siteKey,
  Map<String, dynamic> fields,
) {
  return MapEntry(
    'k',
    {
      'site': {'key': siteKey},
      'vodId': 'b1',
      'vodName': '书名',
      'vodPic': 'cover.jpg',
      'episodeIndex': 0,
      ...fields,
    },
  );
}

void main() {
  group('挑行口径（pickReadingResume）', () {
    test('小说史带滚动比 → 命中，kind=book', () {
      final r = pickReadingResume([
        _entry(FanqieSites.novelKey, {'readerScrollRatio': 0.4}),
      ]);
      expect(r, isNotNull);
      expect(r!.kind, 'book');
      expect(r.bookId, 'b1');
      expect(r.toMediaItem().kind, 'book');
    });

    test('漫画史带页码 → 命中，kind=manga；章序入行', () {
      final r = pickReadingResume([
        _entry(FanqieSites.comicKey, {'readerPage': 5, 'episodeIndex': 3}),
      ]);
      expect(r, isNotNull);
      expect(r!.kind, 'manga');
      expect(r.episodeIndex, 3);
    });

    test('无阅读进度（仅点开过）不入行', () {
      final r = pickReadingResume([
        _entry(FanqieSites.novelKey, {}),
      ]);
      expect(r, isNull);
    });

    test('听书史不入阅读行（听书走继续收听语义）', () {
      final r = pickReadingResume([
        _entry(FanqieSites.audioKey, {'episodeIndex': 9, 'position': 120}),
      ]);
      expect(r, isNull);
    });

    test('多条按给定顺序取第一条命中（入参已按时间倒序）', () {
      final r = pickReadingResume([
        _entry(FanqieSites.audioKey, {'episodeIndex': 9}),
        _entry(FanqieSites.novelKey, {'episodeIndex': 2}),
        _entry(FanqieSites.comicKey, {'readerPage': 1}),
      ]);
      expect(r, isNotNull);
      expect(r!.kind, 'book');
      expect(r.episodeIndex, 2);
    });
  });

  group('源码接线', () {
    test('首页推荐页签挂继续阅读行', () {
      final home = File(
        'lib/pages/fanqie/fanqie_home_page.dart',
      ).readAsStringSync();
      expect(home, contains('HomeReadingRowSection'));
    });

    test('关闭位落 Pref 持久键', () {
      final row = File(
        'lib/pages/fanqie/widgets/home_reading_row.dart',
      ).readAsStringSync();
      expect(row, contains('Pref.homeReadingRowClosed'));
      final pref = File('lib/utils/storage_pref.dart').readAsStringSync();
      expect(pref, contains('SettingBoxKey.homeReadingRowClosed'));
    });
  });
}
