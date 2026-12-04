import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/drive/cloud_drive_types.dart';
import 'package:ds_player/services/drive/drive_prefs.dart';
import 'package:ds_player/services/drive/pan_scrape_adapter.dart';
import 'package:ds_player/services/drive/pan_scrape_ad_disposal.dart';
import 'package:ds_player/services/drive/pan_scrape_auto_queue.dart';
import 'package:ds_player/services/drive/pan_scrape_cache.dart';
import 'package:ds_player/services/drive/pan_scrape_identify.dart';
import 'package:ds_player/services/drive/pan_scrape_models.dart';
import 'package:ds_player/services/drive/pan_scrape_service.dart';
import 'package:ds_player/services/drive/pan_scrape_settings.dart';

/// 网盘刮削「已刮记录没被认住、过段时间又重刮」修复契约
/// （2026-12-04 重刮修复批，与鸿蒙影视/鸿蒙番茄两线同修
/// 定案对齐）：
/// - 指纹 v2 只认内容同一性（id＋名＋大小），修改时间不进
///   指纹（139 三级回退/阿里元数据操作都会让 mtime 翻面）；
///   老格式指纹账静默迁移、不触发全库重刮。
/// - 正缓存记录不再按龄过期（30 天 TTL 是「过段时间又重
///   刮」的正主）：只有指纹变/手动强刮/记录缺失才重刮；
///   负记录保留 6 小时 TTL 重试。
/// - 缓存条数上限取消、设无限（用户 2026-12-04 21:47
///   –21:50 亲口定版）：容量淘汰整条摘除、永不淘汰、
///   已落账一条不丢（显式传上限也不再淘汰）。
/// - 损坏不静默（与凡人线同口径）：坏账原样留底、缓存
///   立 loadError 标记、媒体墙挂载后给一次中文提示。
/// - 缓存文件与队列状态文件：原子写＋同内容备份账，主账
///   截断/损坏走备份自愈，不再整表清零；首载单飞。
/// - 队列状态迁文件实现（脱离 Hive localCache 整箱清空
///   的连坐），Prefs 老账一次性迁移不丢账。

class _FakeAdapter extends PanScrapeAdapter {
  _FakeAdapter(this.hits, {this.nullFor = const {}});

  final Map<String, int> hits;
  final Set<String> nullFor;

  @override
  PanScrapeSiteSpec get spec => const PanScrapeSiteSpec(
    id: 'fake',
    name: '假站',
    kinds: {PanScrapeKind.film, PanScrapeKind.coded},
    fields: {'title', 'cover'},
    method: 'api',
  );

  @override
  Future<PanScrapedMeta?> fetch(PanScrapeContext ctx) async {
    final name = ctx.identity.rawName;
    hits[name] = (hits[name] ?? 0) + 1;
    if (nullFor.contains(name)) return null;
    return PanScrapedMeta(
      title: 'T-$name',
      cover: 'https://img.example/$name.jpg',
      sourceSite: 'fake',
    );
  }
}

int _totalHits(Map<String, int> hits) =>
    hits.values.fold(0, (a, b) => a + b);

CloudDriveFile _file(
  String id,
  String name,
  int size, {
  int modifiedMs = 0,
}) => CloudDriveFile(
  id: id,
  name: name,
  isFolder: false,
  kind: CloudFileKind.video,
  sizeBytes: size,
  modifiedMs: modifiedMs,
);

PanScrapeSettings _settings() => PanScrapeDefaults.settings.copyWith(
  chains: const {
    'film': ['fake'],
    'coded': ['fake'],
  },
  enabledSites: const {'fake'},
);

Future<void> _waitUntil(
  Future<bool> Function() cond,
  String label,
) async {
  final sw = Stopwatch()..start();
  while (sw.elapsed < const Duration(seconds: 20)) {
    if (await cond()) return;
    await Future<void>.delayed(const Duration(milliseconds: 40));
  }
  fail('waitUntil timeout: $label');
}

void main() {
  group('指纹 v2', () {
    test('修改时间变化指纹不变、名/大小变化才翻面', () {
      final a = _file('f1', 'Movie One 2024.mkv', 100, modifiedMs: 111);
      final b = _file('f1', 'Movie One 2024.mkv', 100, modifiedMs: 99999999);
      expect(panAutoFingerprint('p115', a), panAutoFingerprint('p115', b));
      final c = _file('f1', 'Movie One 2024.mkv', 101, modifiedMs: 111);
      expect(
        panAutoFingerprint('p115', a),
        isNot(panAutoFingerprint('p115', c)),
      );
      final d = _file('f1', 'Movie One Renamed 2024.mkv', 100);
      expect(
        panAutoFingerprint('p115', a),
        isNot(panAutoFingerprint('p115', d)),
      );
    });

    test('格式判定：v2 为当前格式、老格式不是', () {
      final a = _file('f1', 'Movie One 2024.mkv', 100);
      expect(panAutoFingerprintIsCurrent(panAutoFingerprint('p115', a)), isTrue);
      expect(
        panAutoFingerprintIsCurrent('p115|f1|Movie One 2024.mkv|100|111'),
        isFalse,
      );
    });

    test('出厂刮削缓存无上限（0=无限，用户定版）', () {
      expect(PanScrapeDefaults.settings.maxCacheEntries, 0);
    });
  });

  group('服务正记录认住', () {
    test('隔 40 天仍命中缓存零打站、force 才重刮、负记录 6 小时口径不变', () async {
      final dir = Directory.systemTemp.createTempSync('rescrape_contract_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final storeFile = File('${dir.path}/store.json');
      var now = 1700000000000;
      int nowFn() => now;
      final hits = <String, int>{};
      PanScrapeService build(Map<String, int> h, {Set<String> nullFor = const {}}) =>
          PanScrapeService(
            settings: _settings(),
            adapters: {'fake': _FakeAdapter(h, nullFor: nullFor)},
            cache: PanScrapeFileCache(
              fileProvider: () async => storeFile,
              nowMs: nowFn,
            ),
            sleeper: (_) async {},
            nowMs: nowFn,
          );

      final identity = panIdentify('Movie One 2024.mkv');
      const key = 'p115|p115:f1';
      final first = await build(hits).scrape(identity, itemKey: key);
      expect(first.fromCache, isFalse);
      expect(_totalHits(hits), 1);

      now += const Duration(days: 40).inMilliseconds;
      final second = await build(hits).scrape(identity, itemKey: key);
      expect(second.fromCache, isTrue, reason: '正记录不按龄过期');
      expect(_totalHits(hits), 1);

      final third = await build(hits).scrape(identity, itemKey: key, force: true);
      expect(third.fromCache, isFalse);
      expect(_totalHits(hits), 2);

      final negHits = <String, int>{};
      final negIdentity = panIdentify('Nothing Here 2024.mkv');
      const negKey = 'p115|p115:f9';
      PanScrapeService buildNeg() =>
          build(negHits, nullFor: {'Nothing Here 2024.mkv'});
      await buildNeg().scrape(negIdentity, itemKey: negKey);
      final neg2 = await buildNeg().scrape(negIdentity, itemKey: negKey);
      expect(neg2.fromCache, isTrue);
      expect(_totalHits(negHits), 1);
      now += const Duration(hours: 7).inMilliseconds;
      final neg3 = await buildNeg().scrape(negIdentity, itemKey: negKey);
      expect(neg3.fromCache, isFalse);
      expect(_totalHits(negHits), 2);
    });
  });

  group('缓存文件耐久', () {
    test('主账截断走备份全量恢复、count 对不上判坏、双坏空起', () async {
      final dir = Directory.systemTemp.createTempSync('rescrape_contract_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final storeFile = File('${dir.path}/store.json');
      PanScrapeFileCache newCache() =>
          PanScrapeFileCache(fileProvider: () async => storeFile);
      final cache = newCache();
      await cache.put('k1', 'id:1', const PanScrapedMeta(title: 'A'));
      await cache.put('k2', 'id:2', const PanScrapedMeta(title: 'B'));
      await cache.put('k3', 'id:3', const PanScrapedMeta(title: 'C'));
      expect((await cache.allRecords()).length, 3);

      final raw = await storeFile.readAsString();
      await storeFile.writeAsString(raw.substring(0, raw.length ~/ 2));
      final recovering = newCache();
      expect((await recovering.allRecords()).length, 3);
      expect(File('${storeFile.path}.corrupt').existsSync(), isTrue,
          reason: '坏主账改名留底');
      expect(recovering.loadError, isNotNull, reason: '损坏立标记');

      final storeFile2 = File('${dir.path}/store2.json');
      final cache2 = PanScrapeFileCache(fileProvider: () async => storeFile2);
      await cache2.put('k1', 'id:1', const PanScrapedMeta(title: 'A'));
      await cache2.put('k2', 'id:2', const PanScrapedMeta(title: 'B'));
      final decoded =
          jsonDecode(await storeFile2.readAsString())
              as Map<String, dynamic>;
      decoded['count'] = 999;
      await storeFile2.writeAsString(jsonEncode(decoded));
      expect(
        (await PanScrapeFileCache(
          fileProvider: () async => storeFile2,
        ).allRecords()).length,
        2,
      );

      await storeFile.writeAsString('{{{broken');
      await File('${storeFile.path}.bak').writeAsString('{{{broken');
      expect((await newCache().allRecords()).isEmpty, isTrue);
    });

    test('永不淘汰：显式上限与默认无限都一条不丢', () async {
      var t = 1000;
      final mem = PanScrapeMemoryCache(maxEntries: 3, nowMs: () => t += 10);
      await mem.put('a', 'id:a', const PanScrapedMeta(title: 'A'));
      await mem.put('b', 'id:b', const PanScrapedMeta(title: 'B'));
      await mem.markArchived('b', 'movie');
      await mem.put('c', 'id:c', const PanScrapedMeta(title: 'C'));
      await mem.put('d', 'id:d', const PanScrapedMeta(title: 'D'));
      await mem.put('e', 'id:e', const PanScrapedMeta(title: 'E'));
      expect((await mem.allRecords()).length, 5,
          reason: '淘汰已整条摘除，显式上限不再消费');

      final mem2 = PanScrapeMemoryCache(maxEntries: 2, nowMs: () => t += 10);
      await mem2.put('p1', 'id:p1', const PanScrapedMeta(title: 'P1'));
      await mem2.put('p2', 'id:p2', const PanScrapedMeta(title: 'P2'));
      for (var i = 0; i < 50; i++) {
        await mem2.put('n$i', 'id:n$i', null);
      }
      expect((await mem2.allRecords()).length, 52);

      final mem3 = PanScrapeMemoryCache(nowMs: () => t += 10);
      await mem3.put('p1', 'id:p1', const PanScrapedMeta(title: 'P1'));
      await mem3.put('p2', 'id:p2', const PanScrapedMeta(title: 'P2'));
      for (var i = 0; i < 50; i++) {
        await mem3.put('n$i', 'id:n$i', null);
      }
      expect((await mem3.allRecords()).length, 52);
      expect(mem3.loadError, isNull);
    });

    test('Prefs 整表坏串：坏串留底 + loadError、不静默空起', () async {
      SharedPreferences.debugMemoryOverride = <String, Object?>{
        PanScrapePrefsCache.storageKey: '{{{bad json',
      };
      addTearDown(() => SharedPreferences.debugMemoryOverride = null);
      final cache = PanScrapePrefsCache();
      await cache.byItem('anything');
      expect(cache.loadError, isNotNull);
      expect(
        SharedPreferences.debugMemoryOverride!
            .containsKey(PanScrapePrefsCache.corruptBackupKey),
        isTrue,
      );
    });
  });

  group('队列全链认账', () {
    test('刮一轮落账→重开零重刮→改大小只重刮该条', () async {
      final dir = Directory.systemTemp.createTempSync('rescrape_contract_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final queueFile = File('${dir.path}/queue.json');
      final storeFile = File('${dir.path}/store.json');
      final hits = <String, int>{};
      final adapter = _FakeAdapter(hits);

      PanScrapeAutoQueue buildQueue() => PanScrapeAutoQueue(
        service: PanScrapeService(
          settings: _settings(),
          adapters: {'fake': adapter},
          cache: PanScrapeFileCache(fileProvider: () async => storeFile),
          sleeper: (_) async {},
        ),
        lister: (p, f, page) async =>
            (files: <CloudDriveFile>[], hasMore: false),
        rootFolderIdOf: (_) => '0',
        disposalStore: PanAdDisposalMemoryStore(),
        stateStore: PanAutoQueueFileStore(
          fileProvider: () async => queueFile,
        ),
        adMover: ({required providerId, required fileId}) async => true,
        adRestorer: ({
          required providerId,
          required fileId,
          required targetFolderId,
        }) async => true,
        organizeEnabled: false,
        sleeper: (_) async {},
        pageDelay: Duration.zero,
      );

      Future<Map<String, String>> ledger() async =>
          (await PanAutoQueueFileStore(
            fileProvider: () async => queueFile,
          ).load()).done;

      final files = [
        _file('f1', 'Movie One 2024.mkv', 100, modifiedMs: 111),
        _file('f2', 'Movie Two 2024.mkv', 200, modifiedMs: 222),
        _file('f3', 'Movie Three 2024.mkv', 300, modifiedMs: 333),
      ];
      final q1 = buildQueue();
      await q1.restore();
      q1.onLoggedInProviders({'p115'});
      expect(
        q1.offerFiles('p115', folderId: 'root', folderName: '', files: files)
            .length,
        3,
      );
      await _waitUntil(() async => (await ledger()).length == 3, '首轮落账');
      expect(_totalHits(hits), 3);

      // 重开：新实例同批文件（mtime 全变）→ 零入队零打站。
      final q2 = buildQueue();
      await q2.restore();
      q2.onLoggedInProviders({'p115'});
      final shifted = [
        _file('f1', 'Movie One 2024.mkv', 100, modifiedMs: 888888),
        _file('f2', 'Movie Two 2024.mkv', 200, modifiedMs: 999999),
        _file('f3', 'Movie Three 2024.mkv', 300, modifiedMs: 777777),
      ];
      expect(
        q2.offerFiles('p115', folderId: 'root', folderName: '', files: shifted),
        isEmpty,
      );
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(_totalHits(hits), 3);
      expect(
        (await ledger()).values.every(panAutoFingerprintIsCurrent),
        isTrue,
      );

      // 改一个大小 → 只重刮该条。
      final resized = [
        shifted[0],
        _file('f2', 'Movie Two 2024.mkv', 201, modifiedMs: 999999),
        shifted[2],
      ];
      final enqueued = q2.offerFiles(
        'p115',
        folderId: 'root',
        folderName: '',
        files: resized,
      );
      expect(enqueued, {panAutoItemKey('p115', 'f2')});
      await _waitUntil(() async => _totalHits(hits) == 4, '改大小重刮');
      expect(hits['Movie Two 2024.mkv'], 2);
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('老格式指纹账：认住不重刮、账面改写 v2', () async {
      final dir = Directory.systemTemp.createTempSync('rescrape_contract_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final queueFile = File('${dir.path}/queue.json');
      final storeFile = File('${dir.path}/store.json');
      final oldKey = panAutoItemKey('p115', 'fOld');
      await queueFile.writeAsString(
        jsonEncode({
          'pending': [],
          'disposals': [],
          'organizes': [],
          'done': {oldKey: 'p115|fOld|Old Movie 2024.mkv|555|424242'},
          'doneCount': 1,
        }),
      );
      final hits = <String, int>{};
      final queue = PanScrapeAutoQueue(
        service: PanScrapeService(
          settings: _settings(),
          adapters: {'fake': _FakeAdapter(hits)},
          cache: PanScrapeFileCache(fileProvider: () async => storeFile),
          sleeper: (_) async {},
        ),
        lister: (p, f, page) async =>
            (files: <CloudDriveFile>[], hasMore: false),
        rootFolderIdOf: (_) => '0',
        disposalStore: PanAdDisposalMemoryStore(),
        stateStore: PanAutoQueueFileStore(
          fileProvider: () async => queueFile,
        ),
        adMover: ({required providerId, required fileId}) async => true,
        adRestorer: ({
          required providerId,
          required fileId,
          required targetFolderId,
        }) async => true,
        organizeEnabled: false,
        sleeper: (_) async {},
        pageDelay: Duration.zero,
      );
      await queue.restore();
      queue.onLoggedInProviders({'p115'});
      final enqueued = queue.offerFiles(
        'p115',
        folderId: 'root',
        folderName: '',
        files: [_file('fOld', 'Old Movie 2024.mkv', 555, modifiedMs: 1)],
      );
      expect(enqueued, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(_totalHits(hits), 0);
      final migrated =
          (await PanAutoQueueFileStore(
            fileProvider: () async => queueFile,
          ).load()).done;
      expect(migrated[oldKey], isNotNull);
      expect(panAutoFingerprintIsCurrent(migrated[oldKey]!), isTrue);
    }, timeout: const Timeout(Duration(seconds: 60)));
  });

  group('队列状态文件', () {
    test('主账截断走备份恢复', () async {
      final dir = Directory.systemTemp.createTempSync('rescrape_contract_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final queueFile = File('${dir.path}/queue.json');
      final store = PanAutoQueueFileStore(fileProvider: () async => queueFile);
      await store.save(
        pending: const [],
        disposals: const [],
        organizes: const [],
        done: const {'k1': 'v2|a', 'k2': 'v2|b'},
      );
      final raw = await queueFile.readAsString();
      await queueFile.writeAsString(raw.substring(0, raw.length ~/ 2));
      final loaded = await PanAutoQueueFileStore(
        fileProvider: () async => queueFile,
      ).load();
      expect(loaded.done.length, 2);
    });

    test('主备双坏：空起 + 坏主账留底', () async {
      final dir = Directory.systemTemp.createTempSync('rescrape_contract_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final queueFile = File('${dir.path}/queue.json');
      await queueFile.writeAsString('{{{broken');
      await File('${queueFile.path}.bak').writeAsString('{{{broken');
      final loaded = await PanAutoQueueFileStore(
        fileProvider: () async => queueFile,
      ).load();
      expect(loaded.done.isEmpty, isTrue);
      expect(File('${queueFile.path}.corrupt').existsSync(), isTrue);
    });

    test('Prefs 老账一次性迁移到文件', () async {
      final dir = Directory.systemTemp.createTempSync('rescrape_contract_');
      addTearDown(() => dir.deleteSync(recursive: true));
      SharedPreferences.debugMemoryOverride = <String, Object?>{
        PanAutoQueuePrefsStore.storageKey: jsonEncode({
          'pending': [],
          'disposals': [],
          'organizes': [],
          'done': {'legacyKey': 'p115|f9|Legacy.mkv|10|20'},
        }),
      };
      addTearDown(() => SharedPreferences.debugMemoryOverride = null);
      final queueFile = File('${dir.path}/queue.json');
      final migrated = await PanAutoQueueFileStore(
        fileProvider: () async => queueFile,
      ).load();
      expect(migrated.done['legacyKey'], 'p115|f9|Legacy.mkv|10|20');
      await _waitUntil(() async => queueFile.existsSync(), '迁移落文件');
    });
  });
}
