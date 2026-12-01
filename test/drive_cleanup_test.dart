import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/drive/pan_scrape_cache.dart';
import 'package:ds_player/services/drive/pan_scrape_cleanup.dart';
import 'package:ds_player/services/drive/pan_scrape_models.dart';

PanScrapeCacheRecord _record({
  required String identityKey,
  PanScrapedMeta? meta,
  String fileName = '某文件.mp4',
  int generation = 0,
}) {
  return PanScrapeCacheRecord(
    atMs: 1000,
    identityKey: identityKey,
    meta: meta,
    fileName: fileName,
    generation: generation,
  );
}

Future<PanScrapeMemoryCache> _cacheWith(
  Map<String, PanScrapeCacheRecord> records,
) async {
  final cache = PanScrapeMemoryCache();
  for (final entry in records.entries) {
    // 经 put 写会重组记录；直接用 updateMeta 无法建条，
    // 故逐条走 put 再以 withMeta/withGeneration 语义对齐：
    // put 的 identityKey/meta/fileName 与夹具一致即可（代次
    // 在内存实现恒 0，与夹具 generation=0 同口径）。
    await cache.put(
      entry.key,
      entry.value.identityKey,
      entry.value.meta,
      fileName: entry.value.fileName,
    );
  }
  return cache;
}

void main() {
  group('panScrapeCleanup 19:29 三类作废', () {
    test('无证据默认影视（film 钥匙＋零证据）旧代次 → 作废', () async {
      final cache = await _cacheWith({
        'pan115|pan115:1': _record(
          identityKey: 'film:abc|2020|',
          meta: const PanScrapedMeta(title: '瞎猜的剧', cover: 'http://x/c.jpg'),
        ),
      });
      final voided = <String>{};
      final report = await panScrapeCleanup(
        cache: cache,
        currentGeneration: 1,
        voidedItemKeys: voided.addAll,
      );
      expect(report.removedNoEvidence, 1);
      expect(voided, {'pan115|pan115:1'});
      expect(await cache.byItem('pan115|pan115:1'), isNull);
    });

    test('有站点证据的影视记录 → 保留（正路不动）', () async {
      final cache = await _cacheWith({
        'pan115|pan115:2': _record(
          identityKey: 'film:abc|2020|',
          meta: const PanScrapedMeta(
            title: '庆余年',
            cover: 'http://x/c.jpg',
            tmdbId: 12345,
            sourceSite: 'tmdb',
            fieldSources: {'title': 'tmdb', 'releaseDate': 'tmdb'},
            releaseDate: '2024-01-01',
          ),
        ),
      });
      final report = await panScrapeCleanup(
        cache: cache,
        currentGeneration: 1,
      );
      expect(report.removedTotal, 0);
      expect(report.clearedYearFields, 0);
      expect(await cache.byItem('pan115|pan115:2'), isNotNull);
    });

    test('正路成人记录（番号＋来源）→ 保留', () async {
      final cache = await _cacheWith({
        'pan115|pan115:3': _record(
          identityKey: 'code:SSIS-123',
          meta: const PanScrapedMeta(
            title: '某作品',
            cover: 'http://x/c.jpg',
            code: 'SSIS-123',
            sourceSite: 'javdb',
            fieldSources: {'title': 'javdb'},
          ),
        ),
      });
      final report = await panScrapeCleanup(
        cache: cache,
        currentGeneration: 1,
      );
      expect(report.removedTotal, 0);
      expect(report.kept, 1);
    });

    test('容器伪作品 → 作废（不限代次）', () async {
      final cache = await _cacheWith({
        'pan115|pan115:4': _record(
          identityKey: 'film:movie|',
          fileName: '国产电影',
          meta: const PanScrapedMeta(
            title: '国产电影',
            cover: 'http://x/c.jpg',
            sourceSite: 'tmdb',
            fieldSources: {'title': 'tmdb'},
          ),
        ),
      });
      final report = await panScrapeCleanup(
        cache: cache,
        currentGeneration: 0,
      );
      expect(report.removedContainer, 1);
      expect(await cache.byItem('pan115|pan115:4'), isNull);
    });

    test('瞎猜年份 → 只清字段，记录与其它字段保留', () async {
      final cache = await _cacheWith({
        'pan115|pan115:5': _record(
          identityKey: 'code:ABP-456',
          meta: const PanScrapedMeta(
            title: '某作品',
            cover: 'http://x/c.jpg',
            code: 'ABP-456',
            sourceSite: 'javdb',
            fieldSources: {'title': 'javdb'},
            releaseDate: '2019-05-05',
          ),
        ),
      });
      final report = await panScrapeCleanup(
        cache: cache,
        currentGeneration: 1,
      );
      expect(report.clearedYearFields, 1);
      expect(report.removedTotal, 0);
      final kept = await cache.byItem('pan115|pan115:5');
      expect(kept, isNotNull);
      expect(kept!.meta!.releaseDate, '');
      expect(kept.meta!.title, '某作品');
      expect(kept.meta!.code, 'ABP-456');
    });

    test('当前代次记录不被代次类规则动（generation 界）', () async {
      final cache = PanScrapeMemoryCache();
      await cache.put(
        'pan115|pan115:6',
        'film:abc|2020|',
        const PanScrapedMeta(title: '瞎猜的剧', cover: 'http://x/c.jpg'),
        fileName: '某文件.mp4',
      );
      // currentGeneration=0 时记录 generation=0 不算旧代次。
      final report = await panScrapeCleanup(
        cache: cache,
        currentGeneration: 0,
      );
      expect(report.removedNoEvidence, 0);
      expect(await cache.byItem('pan115|pan115:6'), isNotNull);
    });

    test('负缓存记录（meta 为空）保留', () async {
      final cache = await _cacheWith({
        'pan115|pan115:7': _record(identityKey: 'code:XXX-000'),
      });
      final report = await panScrapeCleanup(
        cache: cache,
        currentGeneration: 1,
      );
      expect(report.kept, 1);
      expect(await cache.byItem('pan115|pan115:7'), isNotNull);
    });
  });

  group('panMetaHasSiteEvidence', () {
    test('全空是无证据', () {
      expect(
        panMetaHasSiteEvidence(const PanScrapedMeta(title: 'x')),
        isFalse,
      );
    });

    test('任一证据成立即有证据', () {
      expect(
        panMetaHasSiteEvidence(const PanScrapedMeta(tmdbId: 1)),
        isTrue,
      );
      expect(
        panMetaHasSiteEvidence(const PanScrapedMeta(code: 'SSIS-1')),
        isTrue,
      );
      expect(
        panMetaHasSiteEvidence(
          const PanScrapedMeta(fieldSources: {'title': 'tmdb'}),
        ),
        isTrue,
      );
    });
  });
}
