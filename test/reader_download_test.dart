import 'package:ds_player/models/t4/t4.dart' show T4Site;
import 'package:ds_player/services/media/novel_download_service.dart';
import 'package:ds_player/services/site/site_service.dart' show SiteTuple;
import 'package:flutter_test/flutter_test.dart';

/// 小说下载服务纯函数单测（docs/reader/READER-DESIGN.md §八 P2 逐章状态模型）：
/// 旧前缀模型迁移 / 选章状态构建 / 任务收尾状态派生 / 速度估算。
void main() {
  group('migrateChapterStatus：旧前缀模型 → 逐章状态', () {
    test('前 120 章已下', () {
      final s = NovelDownloadService.migrateChapterStatus(
          total: 3702, downloadedUpTo: 120);
      expect(s.length, 3702);
      expect(s.take(120), everyElement(ChapterStatus.done));
      expect(s.skip(120), everyElement(ChapterStatus.pending));
    });

    test('downloadedUpTo 越界截断到 total', () {
      final s = NovelDownloadService.migrateChapterStatus(
          total: 10, downloadedUpTo: 99);
      expect(s, everyElement(ChapterStatus.done));
    });

    test('零进度全待下', () {
      final s = NovelDownloadService.migrateChapterStatus(
          total: 5, downloadedUpTo: 0);
      expect(s, everyElement(ChapterStatus.pending));
    });
  });

  group('initialStatusFor：选章 → 状态数组', () {
    test('null = 全部待下', () {
      final s = NovelDownloadService.initialStatusFor(total: 3);
      expect(s, everyElement(ChapterStatus.pending));
    });

    test('区间勾选：未勾选 excluded，勾选 pending', () {
      final s = NovelDownloadService.initialStatusFor(
          total: 5, selection: [1, 2, 3]);
      expect(s[0], ChapterStatus.excluded);
      expect(s[1], ChapterStatus.pending);
      expect(s[3], ChapterStatus.pending);
      expect(s[4], ChapterStatus.excluded);
    });

    test('保留既有 done/failed，重复下载不重下已成功章', () {
      final prev = [
        ChapterStatus.done,
        ChapterStatus.done,
        ChapterStatus.failed,
        ChapterStatus.pending,
        ChapterStatus.pending,
      ];
      final s = NovelDownloadService.initialStatusFor(
          total: 5, selection: [0, 1, 2, 3, 4], previous: prev);
      expect(s[0], ChapterStatus.done);
      expect(s[1], ChapterStatus.done);
      expect(s[2], ChapterStatus.failed); // 失败章保留失败态（重试走 retryFailed）
      expect(s[3], ChapterStatus.pending);
    });

    test('新增章节（追更）：previous 短于 total 的部分待下', () {
      final prev = [ChapterStatus.done, ChapterStatus.done];
      final s = NovelDownloadService.initialStatusFor(
          total: 4, previous: prev);
      expect(s[0], ChapterStatus.done);
      expect(s[1], ChapterStatus.done);
      expect(s[2], ChapterStatus.pending);
      expect(s[3], ChapterStatus.pending);
    });
  });

  group('deriveTaskStatus：任务收尾状态', () {
    test('有失败章 → partial', () {
      expect(
        NovelDownloadService.deriveTaskStatus([
          ChapterStatus.done,
          ChapterStatus.failed,
          ChapterStatus.done,
        ]),
        'partial',
      );
    });

    test('全完成 → done', () {
      expect(
        NovelDownloadService.deriveTaskStatus(
            [ChapterStatus.done, ChapterStatus.done]),
        'done',
      );
    });

    test('混合未选与完成 → done（excluded 不算待办）', () {
      expect(
        NovelDownloadService.deriveTaskStatus(
            [ChapterStatus.done, ChapterStatus.excluded]),
        'done',
      );
    });

    test('有未完成且无失败 → paused', () {
      expect(
        NovelDownloadService.deriveTaskStatus(
            [ChapterStatus.done, ChapterStatus.pending]),
        'paused',
      );
    });
  });

  group('chaptersPerMin：速度估算', () {
    test('样本不足 2 返回 null', () {
      expect(NovelDownloadService.chaptersPerMin([]), isNull);
      expect(
          NovelDownloadService.chaptersPerMin([DateTime(2026, 1, 1)]), isNull);
    });

    test('按首尾时间差折算章/分钟', () {
      final base = DateTime(2026, 1, 1, 12, 0, 0);
      // 6 个完成时间戳跨 120 秒 = 5 个间隔 → 2.5 章/分钟
      final stamps = [
        base,
        base.add(const Duration(seconds: 24)),
        base.add(const Duration(seconds: 48)),
        base.add(const Duration(seconds: 72)),
        base.add(const Duration(seconds: 96)),
        base.add(const Duration(seconds: 120)),
      ];
      expect(NovelDownloadService.chaptersPerMin(stamps), closeTo(2.5, 0.01));
    });

    test('时间跨度过短（<5s）返回 null，避免除零式爆炸值', () {
      final base = DateTime(2026, 1, 1, 12, 0, 0);
      final stamps = [
        base,
        base.add(const Duration(milliseconds: 100)),
        base.add(const Duration(milliseconds: 200)),
      ];
      expect(NovelDownloadService.chaptersPerMin(stamps), isNull);
    });
  });

  group('SiteTuple sourceType：书架下载通道不降级', () {
    // 根因回归锁定（2026-10-10 七猫实锤）：书架条目 site 存 SiteTuple.toMap()，
    // 缺 sourceType 时 T4Site.fromJson 回落 't4' → py 源 playRaw 走 HTTP
    // 通道必挂（下载全灭「非小说内容」）。round-trip 必须保类型不丢。
    test('round-trip 保 sourceType（py-online 不丢）', () {
      const t = SiteTuple(
          key: 'hipy_py_七猫小说[书]',
          api: 'http://x/七猫.py',
          ext: '{}',
          sourceType: 'py-online');
      final back = SiteTuple.fromMap(t.toMap());
      expect(back.sourceType, 'py-online');
      // 重建 T4Site 走对 py 通道
      final site = T4Site.fromJson(Map<String, dynamic>.from(back.toMap()));
      expect(site.isPy, isTrue);
    });

    test('存量数据（无 sourceType）回落 t4——live 站点兜底的根因行为', () {
      final site = T4Site.fromJson(const {
        'key': 'k',
        'api': 'http://x/七猫.py',
        'ext': '',
      });
      expect(site.sourceType, 't4');
      expect(site.isPy, isFalse);
    });
  });
}
