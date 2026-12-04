/// 女优库索引数据包导入路契约（2026-12-04）：
/// ①统一市场规格 data 数据路三件——载荷文件白名单（四段定版、
/// 表外整包拒）、逐文件哈希落账、读时复算（落盘后篡改必被逮）；
/// ②累积合并三态——同键同内容跳过 / 异内容更新 / 新键追加，
/// 配对表只追加不删；缺核心文件整包拒、动库前判完；
/// ③导入前后番号/演员计数对账进回执；
/// ④接线锚点——市场安装改道（installDataIndexPackage /
/// startIndex / 安装记录）、页面接棒与长按说明、任务骑行入口。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/actress/actress_index_import.dart';
import 'package:ds_player/services/actress/actress_index_store.dart';

List<int> _gz(String text) => gzip.encode(utf8.encode(text));

List<({String name, List<int> bytes})> _payloads({
  String catalog = 'AAA-001||标题一||https://x/1.jpg||https://x/1.m3u8\n'
      'AAA-002||标题二||https://x/2.jpg||https://x/2.m3u8\n',
  String map = 'AAA-001||演员甲;演员乙\nAAA-002||演员甲\n',
  String meta = 'AAA-001||标题一||别名||2024||导演||厂商||演员甲||||||\n',
  String categories = '{"version":2,"categories":{"中文字幕":'
      '[{"siteId":"s1","path":"7"}]},"tags":{"巨乳":'
      '[{"siteId":"s2","url":"https://x","browsable":true}]}}',
  bool gzipText = true,
}) {
  List<int> enc(String s) => gzipText ? _gz(s) : utf8.encode(s);
  return [
    (name: 'whos_video_catalog.txtgz', bytes: enc(catalog)),
    (name: 'whos_actress_map.txtgz', bytes: enc(map)),
    (name: 'jav_code_meta.txtgz', bytes: enc(meta)),
    (name: 'unified_video_categories.json', bytes: utf8.encode(categories)),
  ];
}

void main() {
  group('白名单与认领', () {
    test('白名单恰四件、核心两件在内', () {
      expect(actressIndexPayloadWhitelist.keys, {
        'whos_video_catalog.txtgz',
        'whos_actress_map.txtgz',
        'jav_code_meta.txtgz',
        'unified_video_categories.json',
      });
      expect(
        actressIndexCorePayloads,
        {'whos_video_catalog.txtgz', 'whos_actress_map.txtgz'},
      );
    });

    test('解码魔数嗅探：gzip 解压、明文直解、JSON 带 gzip 魔数拒', () {
      final text = 'AAA-001||标题||封面||地址';
      expect(
        decodeActressIndexPayload('whos_video_catalog.txtgz', _gz(text)),
        text,
      );
      expect(
        decodeActressIndexPayload(
          'whos_video_catalog.txtgz',
          utf8.encode(text),
        ),
        text,
      );
      expect(
        () => decodeActressIndexPayload(
          'unified_video_categories.json',
          _gz('{}'),
        ),
        throwsA(isA<ActressIndexImportException>()),
      );
    });

    test('白名单外文件：整包拒绝、索引库一字未动', () async {
      final store = InMemoryActressIndexStore();
      final outcome = await const ActressIndexImportService().importPayloads(
        store,
        [..._payloads(), (name: 'evil.py', bytes: utf8.encode('x'))],
      );
      expect(outcome.ok, isFalse);
      expect(outcome.error, contains('白名单外'));
      expect((await store.counts()).videos, 0);
    });

    test('缺核心文件：整包拒绝', () async {
      final store = InMemoryActressIndexStore();
      final payloads = _payloads()
        ..removeWhere((p) => p.name == 'whos_actress_map.txtgz');
      final outcome = await const ActressIndexImportService().importPayloads(
        store,
        payloads,
      );
      expect(outcome.ok, isFalse);
      expect(outcome.error, contains('缺少核心文件'));
    });
  });

  group('累积合并三态与对账', () {
    test('首导全新增、计数对账进回执、逐文件哈希落账', () async {
      final store = InMemoryActressIndexStore();
      final outcome = await const ActressIndexImportService().importPayloads(
        store,
        _payloads(),
      );
      expect(outcome.ok, isTrue, reason: outcome.error ?? '');
      expect(outcome.before.videos, 0);
      expect(outcome.after.videos, 2);
      expect(outcome.after.actresses, 2);
      expect(outcome.after.pairs, 3);
      expect(outcome.after.codeMeta, 1);
      expect(outcome.after.categories, 2);
      expect(outcome.receipt, contains('番号 0 → 2 条'));
      expect(outcome.receipt, contains('演员 0 → 2 位'));
      for (final name in actressIndexPayloadWhitelist.keys) {
        expect(
          await store.getMeta(actressIndexFileHashMetaKey(name)),
          isNotNull,
          reason: name,
        );
      }
    });

    test('同包重导：全跳过、零新增零更新', () async {
      final store = InMemoryActressIndexStore();
      const service = ActressIndexImportService();
      await service.importPayloads(store, _payloads());
      final again = await service.importPayloads(store, _payloads());
      expect(again.ok, isTrue);
      for (final stat in again.files) {
        expect(stat.added, 0, reason: stat.name);
        expect(stat.updated, 0, reason: stat.name);
        expect(stat.skipped, greaterThan(0), reason: stat.name);
      }
      expect(again.after.videos, 2);
    });

    test('改一行：只该行更新、其余跳过；配对只追加不删旧', () async {
      final store = InMemoryActressIndexStore();
      const service = ActressIndexImportService();
      await service.importPayloads(store, _payloads());
      final changed = await service.importPayloads(
        store,
        _payloads(
          catalog: 'AAA-001||标题一改||https://x/1.jpg||https://x/1.m3u8\n'
              'AAA-002||标题二||https://x/2.jpg||https://x/2.m3u8\n',
          map: 'AAA-001||演员甲;演员丙\nAAA-002||演员甲\n',
        ),
      );
      expect(changed.ok, isTrue);
      final catalogStat = changed.files.firstWhere(
        (f) => f.name == 'whos_video_catalog.txtgz',
      );
      expect(catalogStat.updated, 1);
      expect(catalogStat.skipped, 1);
      // 演员乙的旧配对保留（累积口径），演员丙新增：3 → 4。
      expect(changed.after.pairs, 4);
      expect(changed.after.actresses, 3);
    });

    test('取消：按已取消收尾、不落摘要基准', () async {
      final store = InMemoryActressIndexStore();
      final outcome = await const ActressIndexImportService().importPayloads(
        store,
        _payloads(),
        isCancelled: () => true,
      );
      expect(outcome.ok, isFalse);
      expect(outcome.error, contains('已取消'));
      final integrity = await checkActressIndexIntegrity(store);
      expect(integrity.hasBaseline, isFalse);
    });
  });

  group('读时复算', () {
    test('导入后复算通过；落盘后篡改一行必被逮', () async {
      final store = InMemoryActressIndexStore();
      await const ActressIndexImportService().importPayloads(
        store,
        _payloads(),
      );
      var integrity = await checkActressIndexIntegrity(store);
      expect(integrity.ok, isTrue);
      store.debugTamperVideo('AAA-001', '被改过的标题');
      integrity = await checkActressIndexIntegrity(store);
      expect(integrity.ok, isFalse);
      expect(integrity.failedTables, ['idx_videos']);
    });

    test('从没导入过：无基准（区别于已损坏）', () async {
      final integrity = await checkActressIndexIntegrity(
        InMemoryActressIndexStore(),
      );
      expect(integrity.hasBaseline, isFalse);
      expect(integrity.ok, isFalse);
      expect(integrity.failedTables, isEmpty);
    });
  });

  group('接线锚点', () {
    String read(String path) => File(path).readAsStringSync();

    test('市场安装改道与任务骑行锚点齐', () {
      final manager = read(
        'lib/services/plugin_market/market_manager.dart',
      );
      expect(manager, contains('installDataIndexPackage'));
      expect(manager, contains('ActressImportTask.instance.startIndex'));
      expect(manager, contains('dataIndexInstalledVersion'));
      expect(manager, contains('market_dataidx_'));
      final model = read('lib/services/plugin_market/market_model.dart');
      expect(model, contains('bool fxpIsActressIndexDataEntry('));
      expect(model, contains('actressIndexRoute'));
      final tab = read('lib/pages/plugins/widgets/market_tab.dart');
      expect(tab, contains('_dataIndexInfo'));
      expect(tab, contains('fxpIsActressIndexDataEntry(e)'));
      final task = read('lib/services/actress/actress_import_task.dart');
      expect(task, contains('startIndex('));
      final presenter = read('lib/pages/actress/actress_import_presenter.dart');
      expect(presenter, contains('result.receipt'));
    });
  });

  group('流式加固（2026-12-04 闪退批）', () {
    test('流式整表摘要与旧整表口径逐字等值（四表）', () async {
      final store = InMemoryActressIndexStore();
      await const ActressIndexImportService().importPayloads(
        store,
        _payloads(),
      );
      expect(
        await actressIndexTableDigestFrom(store.forEachVideoDigestEntry),
        actressIndexTableDigest(await store.videoDigests()),
      );
      final pairDigests = <String, String>{
        for (final key in await store.actressPairKeys())
          key: actressIndexRowDigest([key]),
      };
      expect(
        await actressIndexTableDigestFrom(store.forEachPairDigestEntry),
        actressIndexTableDigest(pairDigests),
      );
      expect(
        await actressIndexTableDigestFrom(store.forEachCodeMetaDigestEntry),
        actressIndexTableDigest(await store.codeMetaDigests()),
      );
      expect(
        await actressIndexTableDigestFrom(store.forEachCategoryDigestEntry),
        actressIndexTableDigest(await store.categoryDigests()),
      );
    });

    test('跨块三态：2500 行分块合并，块内重复跳过、后块改行更新', () async {
      final buffer = StringBuffer();
      for (var i = 0; i < 2500; i++) {
        final code = 'C-${i.toString().padLeft(4, '0')}';
        buffer.writeln('$code||标题$i||https://x/$i.jpg||https://x/$i.m3u8');
      }
      // 块内重复（同内容）：第 10 行原样再现一次 → 跳过。
      buffer.writeln('C-0010||标题10||https://x/10.jpg||https://x/10.m3u8');
      // 跨块改行：第 2400 行改标题再现 → 更新。
      buffer.writeln('C-2400||标题改||https://x/2400.jpg||https://x/2400.m3u8');
      final store = InMemoryActressIndexStore();
      final outcome = await const ActressIndexImportService().importPayloads(
        store,
        _payloads(catalog: buffer.toString()),
      );
      expect(outcome.ok, isTrue, reason: outcome.error ?? '');
      final stat = outcome.files.firstWhere(
        (f) => f.name == 'whos_video_catalog.txtgz',
      );
      expect(stat.added, 2500);
      expect(stat.skipped, 1);
      expect(stat.updated, 1);
      expect(outcome.after.videos, 2500);
      final integrity = await checkActressIndexIntegrity(store);
      expect(integrity.ok, isTrue);
    });

    test('中途取消（已合并一个文件）：基准与内容一致、复算仍过', () async {
      final store = InMemoryActressIndexStore();
      var checks = 0;
      final outcome = await const ActressIndexImportService().importPayloads(
        store,
        _payloads(),
        // 文件前检查点：首查放行（目录先合并），次查起取消。
        isCancelled: () => ++checks > 1,
      );
      expect(outcome.ok, isFalse);
      expect(outcome.error, contains('已取消'));
      final integrity = await checkActressIndexIntegrity(store);
      expect(integrity.hasBaseline, isTrue);
      expect(integrity.ok, isTrue);
      final counts = await store.counts();
      expect(counts.videos, 2);
      expect(counts.pairs, 0);
    });

    test('存储层抛原始异常：收成中文收尾、不漏英文原文', () async {
      final store = _ThrowingUpsertStore();
      final outcome = await const ActressIndexImportService().importPayloads(
        store,
        _payloads(),
      );
      expect(outcome.ok, isFalse);
      expect(outcome.error, contains('导入时出了问题'));
      expect(outcome.error, isNot(contains('database is locked')));
    });

    test('坏 gzip 载荷：中文坏包提示、不冒泡', () async {
      final bad = <int>[
        0x1f, 0x8b, 0x08, 0x00, 0, 0, 0, 0, 0, 0xff,
        ...List<int>.filled(64, 0xff),
      ];
      final payloads = _payloads();
      payloads[0] = (name: 'whos_video_catalog.txtgz', bytes: bad);
      final outcome = await const ActressIndexImportService().importPayloads(
        InMemoryActressIndexStore(),
        payloads,
      );
      expect(outcome.ok, isFalse);
      expect(outcome.error, contains('读取失败'));
      expect(outcome.error, contains('重新下载'));
    });
  });
}

/// upsert 时抛存储层原始异常的替身（验未预期异常的中文兜底）。
class _ThrowingUpsertStore extends InMemoryActressIndexStore {
  @override
  Future<void> upsertVideos(
    List<({String code, String title, String cover, String m3u8})> rows,
  ) {
    throw StateError('database is locked');
  }
}
