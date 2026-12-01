import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/drive/drive_search.dart';
import 'package:ds_player/services/drive/drive_wall_model.dart';
import 'package:ds_player/services/drive/pan_scrape_cache.dart';
import 'package:ds_player/services/drive/pan_scrape_models.dart';

PanScrapeCacheRecord _rec({
  required String fileName,
  PanScrapedMeta? meta,
  int atMs = 1000,
}) {
  return PanScrapeCacheRecord(
    atMs: atMs,
    identityKey: 'code:X',
    meta: meta,
    fileName: fileName,
  );
}

PanScrapedMeta _meta({
  String title = '作品',
  String cover = 'http://x/poster.jpg',
  String fanart = '',
  String rating = '',
  String releaseDate = '',
  String code = '',
  List<String> genres = const [],
}) {
  return PanScrapedMeta(
    title: title,
    cover: cover,
    poster: cover,
    fanartUrl: fanart,
    rating: rating,
    releaseDate: releaseDate,
    code: code,
    genres: genres,
  );
}

void main() {
  group('buildDriveWallEntries 上墙门槛', () {
    test('元数据不齐/负缓存不上墙，隐藏集剔除', () {
      final records = {
        'pan115|pan115:1': _rec(fileName: 'SSIS-123.mp4', meta: _meta()),
        'pan115|pan115:2': _rec(
          fileName: 'ABP-456.mp4',
          meta: const PanScrapedMeta(title: '无封面'),
        ),
        'pan115|pan115:3': _rec(fileName: 'XXX-000.mp4'),
        'pan115|pan115:4': _rec(fileName: 'MIDV-789.mp4', meta: _meta()),
      };
      final entries = buildDriveWallEntries(
        records,
        hiddenKeys: {'pan115|pan115:4'},
      );
      expect(entries.map((e) => e.fileId), ['1']);
    });

    test('按更新倒序', () {
      final records = {
        'pan115|pan115:1': _rec(fileName: 'A-1.mp4', meta: _meta(), atMs: 10),
        'pan115|pan115:2': _rec(fileName: 'B-2.mp4', meta: _meta(), atMs: 30),
        'pan115|pan115:3': _rec(fileName: 'C-3.mp4', meta: _meta(), atMs: 20),
      };
      final entries = buildDriveWallEntries(records);
      expect(entries.map((e) => e.fileId), ['2', '3', '1']);
    });
  });

  group('hero 选条', () {
    test('有横版图按评分降序、上限 8、无图不上', () {
      final entries = buildDriveWallEntries({
        for (var i = 0; i < 10; i++)
          'pan115|pan115:$i': _rec(
            fileName: 'W-$i.mp4',
            meta: _meta(fanart: 'http://x/f$i.jpg', rating: '${i + 1}.0'),
            atMs: i,
          ),
        'pan115|pan115:99': _rec(
          fileName: 'W-99.mp4',
          meta: _meta(rating: '9.9'),
        ),
      });
      final heroes = driveWallHeroEntries(entries);
      expect(heroes.length, 8);
      expect(heroes.first.ratingValue, 10.0);
      expect(heroes.every((e) => e.landscapeImage.isNotEmpty), isTrue);
    });

    test('横版图优先 fanart，其次剧照，再退封面', () {
      final withFanart = DriveWallEntry(
        'pan115|pan115:1',
        _rec(
          fileName: 'A-1.mp4',
          meta: _meta(fanart: 'http://x/fanart.jpg'),
        ),
      );
      expect(withFanart.landscapeImage, 'http://x/fanart.jpg');
      final withStill = DriveWallEntry(
        'pan115|pan115:2',
        _rec(
          fileName: 'A-2.mp4',
          meta: const PanScrapedMeta(
            title: 't',
            cover: 'http://x/cover.jpg',
            stills: ['http://x/still.jpg'],
          ),
        ),
      );
      expect(withStill.landscapeImage, 'http://x/still.jpg');
    });
  });

  group('国家推导', () {
    DriveWallEntry entryOf(String fileName, {List<String> genres = const []}) {
      return DriveWallEntry(
        'pan115|pan115:1',
        _rec(fileName: fileName, meta: _meta(genres: genres)),
      );
    }

    test('分型定国别：番号→日本、国产→国产、欧美→欧美', () {
      expect(driveWallCountryOf(entryOf('SSIS-123.mp4')), '日本');
      expect(driveWallCountryOf(entryOf('麻豆传媒 新作.mp4')), '国产');
      expect(driveWallCountryOf(entryOf('Brazzers.New.mp4')), '欧美');
      expect(driveWallCountryOf(entryOf('国产自拍泄密.mp4')), '国产');
    });

    test('影视按类型词判韩国，判不出归其他', () {
      expect(
        driveWallCountryOf(entryOf('某剧.mp4', genres: ['韩国', '剧情'])),
        '韩国',
      );
      expect(driveWallCountryOf(entryOf('某剧.mp4')), '其他');
    });
  });

  group('年代桶', () {
    test('近 5 年逐年、往前按年代合并、无年份不进段', () {
      expect(driveWallYearBucket('2026', 2026), '2026');
      expect(driveWallYearBucket('2022', 2026), '2022');
      expect(driveWallYearBucket('2021', 2026), '2010年代');
      expect(driveWallYearBucket('2015', 2026), '2010年代');
      expect(driveWallYearBucket('2005', 2026), '2000年代');
      expect(driveWallYearBucket('1995', 2026), '1990年代');
      expect(driveWallYearBucket('1985', 2026), '更早');
      expect(driveWallYearBucket('', 2026), '');
      expect(driveWallYearBucket('abcd', 2026), '');
    });

    test('年代段只显有内容的、计数真数', () {
      final entries = buildDriveWallEntries({
        'pan115|pan115:1': _rec(
          fileName: 'A-1.mp4',
          meta: _meta(releaseDate: '2026-01-01'),
        ),
        'pan115|pan115:2': _rec(
          fileName: 'A-2.mp4',
          meta: _meta(releaseDate: '2015-06-01'),
        ),
        'pan115|pan115:3': _rec(fileName: 'A-3.mp4', meta: _meta()),
      });
      final groups = driveWallGroupByYear(entries, 2026);
      expect(groups.map((g) => g.$1), ['2026', '2010年代']);
      expect(groups.first.$2.length, 1);
    });
  });

  group('searchDriveRecords 网盘段检索', () {
    final records = {
      'pan115|pan115:1': _rec(
        fileName: 'SSIS-123.mp4',
        meta: _meta(title: '某日本作品', code: 'SSIS-123'),
      ),
      'pan115|pan115:2': _rec(
        fileName: '庆余年第二季.mp4',
        meta: _meta(title: '庆余年'),
      ),
      'pan115|pan115:3': _rec(fileName: '未刮.mp4'),
    };

    test('标题包含命中', () {
      final hits = searchDriveRecords(records, '庆余年');
      expect(hits.map((e) => e.fileId), ['2']);
    });

    test('番号归一命中（小写/连写查全形）', () {
      expect(searchDriveRecords(records, 'ssis-123').length, 1);
      expect(searchDriveRecords(records, 'SSIS123').length, 1);
    });

    test('只搜已刮记录：未刮条目不命中、空词回空', () {
      expect(searchDriveRecords(records, '未刮'), isEmpty);
      expect(searchDriveRecords(records, ''), isEmpty);
      expect(searchDriveRecords(records, '不存在的片'), isEmpty);
    });
  });
}
