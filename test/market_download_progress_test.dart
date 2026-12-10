// 多源合映「插件市场下载进度改 XP 样式」批契约测试（2026-12-01
// 用户令）：进度计算纯逻辑——生效总量（dio 真值优先、条目声明
// size 兜底、都无为未知）、比例/百分比、字节格式化、已下载量
// 状态行、剩余时间估算（平均速度法、样本不足不编造）、时长
// 中文、总量未知时只显已下载量＋已用时间。弹窗渲染与真机
// 观感不在本机验（无工具链，见 REPORT_XP_DOWNLOAD.md）。
import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/plugin_market/download_progress.dart';

const _mb = 1024 * 1024;

void main() {
  group('effectiveTotal 生效总量', () {
    test('dio 总量优先于声明 size', () {
      expect(DownloadProgressMath.effectiveTotal(100, 50), 100);
    });

    test('dio 未知（-1/0）回落声明 size', () {
      expect(DownloadProgressMath.effectiveTotal(-1, 2048), 2048);
      expect(DownloadProgressMath.effectiveTotal(0, 2048), 2048);
    });

    test('两者都无为 null（未知）', () {
      expect(DownloadProgressMath.effectiveTotal(-1, null), isNull);
      expect(DownloadProgressMath.effectiveTotal(0, 0), isNull);
      expect(DownloadProgressMath.effectiveTotal(-1, -5), isNull);
    });
  });

  group('fraction / percent', () {
    test('总量未知比例与百分比均为 null', () {
      expect(DownloadProgressMath.fraction(100, null), isNull);
      expect(DownloadProgressMath.percent(100, null), isNull);
      expect(DownloadProgressMath.fraction(100, 0), isNull);
    });

    test('零下载为 0、半程为 0.5/50%', () {
      expect(DownloadProgressMath.fraction(0, 200), 0);
      expect(DownloadProgressMath.fraction(100, 200), 0.5);
      expect(DownloadProgressMath.percent(100, 200), 50);
    });

    test('超总量钳到 1/100%', () {
      expect(DownloadProgressMath.fraction(300, 200), 1);
      expect(DownloadProgressMath.percent(300, 200), 100);
    });
  });

  group('formatSize 字节格式化', () {
    test('B 档原样', () {
      expect(DownloadProgressMath.formatSize(0), '0 B');
      expect(DownloadProgressMath.formatSize(512), '512 B');
      expect(DownloadProgressMath.formatSize(-3), '0 B');
    });

    test('KB/MB 一位小数、整数去尾零', () {
      expect(DownloadProgressMath.formatSize(1024), '1 KB');
      expect(DownloadProgressMath.formatSize(1536), '1.5 KB');
      expect(DownloadProgressMath.formatSize(128 * _mb), '128 MB');
      expect(DownloadProgressMath.formatSize(13107200), '12.5 MB');
    });

    test('GB 档', () {
      expect(DownloadProgressMath.formatSize(2 * 1024 * _mb), '2 GB');
    });
  });

  group('downloadedLine 已下载量状态行', () {
    test('总量已知：已下载 X / Y', () {
      expect(
        DownloadProgressMath.downloadedLine(128 * _mb, 256 * _mb),
        '已下载 128 MB / 256 MB',
      );
    });

    test('总量未知：只显已下载量，不编造总量', () {
      expect(
        DownloadProgressMath.downloadedLine(13107200, null),
        '已下载 12.5 MB',
      );
    });
  });

  group('estimateRemainingSeconds 剩余估算', () {
    test('平均速度法：半程 10 秒已用 → 剩 10 秒', () {
      expect(
        DownloadProgressMath.estimateRemainingSeconds(
          received: 128 * _mb,
          total: 256 * _mb,
          elapsed: const Duration(seconds: 10),
        ),
        10,
      );
    });

    test('样本不足（<2 秒）不估算', () {
      expect(
        DownloadProgressMath.estimateRemainingSeconds(
          received: 128 * _mb,
          total: 256 * _mb,
          elapsed: const Duration(seconds: 1),
        ),
        isNull,
      );
    });

    test('无字节/总量未知不估算；下完为 0', () {
      expect(
        DownloadProgressMath.estimateRemainingSeconds(
          received: 0,
          total: 256 * _mb,
          elapsed: const Duration(seconds: 10),
        ),
        isNull,
      );
      expect(
        DownloadProgressMath.estimateRemainingSeconds(
          received: 100,
          total: null,
          elapsed: const Duration(seconds: 10),
        ),
        isNull,
      );
      expect(
        DownloadProgressMath.estimateRemainingSeconds(
          received: 256 * _mb,
          total: 256 * _mb,
          elapsed: const Duration(seconds: 10),
        ),
        0,
      );
    });
  });

  group('formatDurationZh 时长中文', () {
    test('秒/分/小时各档', () {
      expect(DownloadProgressMath.formatDurationZh(12), '12 秒');
      expect(DownloadProgressMath.formatDurationZh(60), '1 分');
      expect(DownloadProgressMath.formatDurationZh(65), '1 分 5 秒');
      expect(DownloadProgressMath.formatDurationZh(3600), '1 小时');
      expect(DownloadProgressMath.formatDurationZh(3660), '1 小时 1 分');
      expect(DownloadProgressMath.formatDurationZh(3725), '1 小时 2 分 5 秒');
    });
  });

  group('timeLine 第二行', () {
    test('总量已知且可估算：估计剩余时间', () {
      expect(
        DownloadProgressMath.timeLine(
          received: 128 * _mb,
          total: 256 * _mb,
          elapsed: const Duration(seconds: 10),
        ),
        '估计剩余时间 10 秒',
      );
    });

    test('总量已知但样本不足：计算中，不编造秒数', () {
      expect(
        DownloadProgressMath.timeLine(
          received: 1024,
          total: 256 * _mb,
          elapsed: Duration.zero,
        ),
        '估计剩余时间 计算中…',
      );
    });

    test('总量未知：只显已用时间', () {
      expect(
        DownloadProgressMath.timeLine(
          received: 1024,
          total: null,
          elapsed: const Duration(seconds: 5),
        ),
        '已用时间 5 秒',
      );
    });
  });

  group('DownloadProgressState.view', () {
    test('dio 总量在时：双行＋比例齐全', () {
      final start = DateTime(2026, 12, 1, 22, 0, 0);
      final state = DownloadProgressState(
        received: 128 * _mb,
        rawTotal: 256 * _mb,
        startedAt: start,
      );
      final view = state.view(start.add(const Duration(seconds: 10)));
      expect(view.downloadedLine, '已下载 128 MB / 256 MB');
      expect(view.timeLine, '估计剩余时间 10 秒');
      expect(view.fraction, 0.5);
    });

    test('dio 总量未知时用声明 size 兜底', () {
      final start = DateTime(2026, 12, 1, 22, 0, 0);
      final state = DownloadProgressState(
        received: 64 * _mb,
        rawTotal: -1,
        declaredSize: 256 * _mb,
        startedAt: start,
      );
      final view = state.view(start.add(const Duration(seconds: 10)));
      expect(view.downloadedLine, '已下载 64 MB / 256 MB');
      expect(view.fraction, 0.25);
    });

    test('全未知：只显已下载量＋已用时间、比例 null', () {
      final start = DateTime(2026, 12, 1, 22, 0, 0);
      final state = DownloadProgressState(
        received: 13107200,
        rawTotal: -1,
        startedAt: start,
      );
      final view = state.view(start.add(const Duration(seconds: 5)));
      expect(view.downloadedLine, '已下载 12.5 MB');
      expect(view.timeLine, '已用时间 5 秒');
      expect(view.fraction, isNull);
    });

    test('copyWith 只换字节字段、保留开始时刻与声明 size', () {
      final start = DateTime(2026, 12, 1, 22, 0, 0);
      final state = DownloadProgressState(
        declaredSize: 256 * _mb,
        startedAt: start,
      );
      final next = state.copyWith(received: 10, rawTotal: 20);
      expect(next.received, 10);
      expect(next.rawTotal, 20);
      expect(next.declaredSize, 256 * _mb);
      expect(next.startedAt, start);
    });
  });
}
