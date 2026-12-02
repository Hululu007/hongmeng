// 演员库导入 XP 弹窗批契约测试（2026-12-02）：
// 进度展示映射（真数口径全组合）→ 导入任务状态机（假执行器：
// 完整一轮/防重入/取消传导/无监听不丢进度）→ 呈现决策纯函数
// （完成矩阵/小条点击/结果摘要逐字）→ 组件（XP 弹窗真数与回
// 调、小条百分比与完成态）。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_localizations/flutter_localizations.dart' as fll;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/pages/actress/actress_import_presenter.dart';
import 'package:ds_player/pages/actress/xp_import_dialog.dart';
import 'package:ds_player/services/actress/actress_db_import.dart';
import 'package:ds_player/services/actress/actress_import_progress_view.dart';
import 'package:ds_player/services/actress/actress_import_task.dart';

void main() {
  group('进度展示映射（真数口径）', () {
    final t0 = DateTime(2026, 12, 2, 16, 0, 0);
    const mb = 1024 * 1024;

    test('字节驱动：已处理 X / Y＋比例＋百分比＋剩余估算', () {
      final view = actressImportProgressViewOf(
        const ActressImportProgress(
          phase: '正在导入',
          bytesRead: 128 * mb,
          totalBytes: 256 * mb,
        ),
        startedAt: t0,
        now: t0.add(const Duration(seconds: 20)),
      );
      expect(view.processedLine, '已处理 128 MB / 256 MB');
      expect(view.fraction, 0.5);
      expect(view.percent, 50);
      // 128MB 用 20 秒 → 速率 6.4MB/s，剩 128MB → 20 秒
      expect(view.timeLine, '估计剩余时间 20 秒');
      expect(view.phaseLabel, '正在导入');
    });

    test('语句驱动：报语句数，字节满格不再估剩余', () {
      final view = actressImportProgressViewOf(
        const ActressImportProgress(
          phase: '正在导入',
          statements: 65477,
          bytesRead: 300 * mb,
          totalBytes: 300 * mb,
        ),
        startedAt: t0,
        now: t0.add(const Duration(seconds: 20)),
      );
      expect(view.processedLine, '已处理 65477 条语句');
      expect(view.fraction, 1);
      expect(view.percent, 100);
      expect(view.timeLine, '已用时间 20 秒');
    });

    test('总量未知：无比例无百分比，只报已用时间', () {
      final view = actressImportProgressViewOf(
        const ActressImportProgress(phase: '正在识别'),
        startedAt: t0,
        now: t0,
      );
      expect(view.processedLine, '正在准备…');
      expect(view.fraction, isNull);
      expect(view.percent, isNull);
      expect(view.timeLine, '已用时间 0 秒');
    });

    test('尾阶段（校验）：比例未满也不估剩余，只报已用时间', () {
      final view = actressImportProgressViewOf(
        const ActressImportProgress(
          phase: '正在校验',
          bytesRead: 50,
          totalBytes: 100,
        ),
        startedAt: t0,
        now: t0.add(const Duration(seconds: 30)),
      );
      expect(view.processedLine, '已处理 50 B / 100 B');
      expect(view.timeLine, '已用时间 30 秒');
    });

    test('剩余估算样本不足：计算中，不编秒数', () {
      final view = actressImportProgressViewOf(
        const ActressImportProgress(
          phase: '正在导入',
          bytesRead: 50,
          totalBytes: 100,
        ),
        startedAt: t0,
        now: t0.add(const Duration(seconds: 1)),
      );
      expect(view.timeLine, '估计剩余时间 计算中…');
    });

    test('只有字节无总量：已处理只报已读量', () {
      final view = actressImportProgressViewOf(
        const ActressImportProgress(phase: '正在导入', bytesRead: 5 * mb),
        startedAt: t0,
        now: t0.add(const Duration(seconds: 3)),
      );
      expect(view.processedLine, '已处理 5 MB');
      expect(view.fraction, isNull);
    });
  });

  group('导入任务状态机（服务层所有权）', () {
    test('完整一轮：进度流→成功收尾→确认回 idle', () async {
      var calls = 0;
      final task = ActressImportTask(
        runner: (path, {required onProgress, required isCancelled}) async {
          calls++;
          onProgress(
            const ActressImportProgress(
              phase: '正在导入',
              statements: 10,
              bytesRead: 50,
              totalBytes: 100,
            ),
          );
          await Future<void>.delayed(Duration.zero);
          onProgress(
            const ActressImportProgress(
              phase: '正在校验',
              statements: 10,
              bytesRead: 100,
              totalBytes: 100,
            ),
          );
          return const ActressImportResult(
            ok: true,
            videos: 3,
            actresses: 2,
            playUrls: 5,
          );
        },
      );
      final future = task.start('/tmp/女优库.sql');
      expect(task.snapshot.value.isRunning, isTrue);
      expect(task.snapshot.value.fileName, '女优库.sql');
      final result = await future;
      expect(result.ok, isTrue);
      expect(calls, 1);
      expect(task.snapshot.value.status, ActressImportTaskStatus.succeeded);
      expect(task.snapshot.value.progress?.phase, '正在校验');
      task.acknowledge();
      expect(task.snapshot.value.status, ActressImportTaskStatus.idle);
    });

    test('防重入：在跑时第二次 start 返回同一轮、不起新任务', () async {
      var calls = 0;
      final gate = Completer<void>();
      final task = ActressImportTask(
        runner: (path, {required onProgress, required isCancelled}) async {
          calls++;
          await gate.future;
          return const ActressImportResult(ok: true);
        },
      );
      final f1 = task.start('/a.sql');
      final f2 = task.start('/b.sql');
      expect(identical(f1, f2), isTrue);
      expect(calls, 1);
      expect(task.snapshot.value.sourcePath, '/a.sql');
      gate.complete();
      await f1;
      // 已完成待确认期间同样不起新任务
      final f3 = task.start('/b.sql');
      expect(identical(f1, f3), isTrue);
      expect(calls, 1);
      // 确认后才允许下一轮
      task.acknowledge();
      final f4 = task.start('/b.sql');
      expect(identical(f1, f4), isFalse);
      await f4;
      expect(calls, 2);
    });

    test('取消：置位传到执行器，按已取消收尾变 failed', () async {
      final task = ActressImportTask(
        runner: (path, {required onProgress, required isCancelled}) async {
          for (var i = 0; i < 200; i++) {
            if (isCancelled()) {
              return const ActressImportResult(
                ok: false,
                error: '已取消，数据库未改动',
              );
            }
            onProgress(ActressImportProgress(phase: '正在导入', statements: i));
            await Future<void>.delayed(const Duration(milliseconds: 1));
          }
          return const ActressImportResult(ok: true);
        },
      );
      final future = task.start('/a.sql');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      task.cancel();
      final result = await future;
      expect(result.ok, isFalse);
      expect(result.error, '已取消，数据库未改动');
      expect(task.snapshot.value.status, ActressImportTaskStatus.failed);
    });

    test('弹窗解耦：无任何监听（弹窗销毁/最小化）任务照跑、进度不丢', () async {
      final gate = Completer<void>();
      final task = ActressImportTask(
        runner: (path, {required onProgress, required isCancelled}) async {
          onProgress(
            const ActressImportProgress(
              phase: '正在导入',
              statements: 100,
              bytesRead: 40,
              totalBytes: 100,
            ),
          );
          await gate.future;
          onProgress(
            const ActressImportProgress(
              phase: '正在导入',
              statements: 200,
              bytesRead: 80,
              totalBytes: 100,
            ),
          );
          return const ActressImportResult(ok: true, videos: 1);
        },
      );
      // 全程不挂监听（等价于弹窗从未打开或已销毁/最小化）
      final future = task.start('/a.sql');
      expect(task.snapshot.value.progress?.statements, 100);
      gate.complete();
      final result = await future;
      expect(result.ok, isTrue);
      // 还原时从快照续接：最终进度与结果都在
      expect(task.snapshot.value.progress?.statements, 200);
      expect(task.snapshot.value.status, ActressImportTaskStatus.succeeded);
      expect(task.snapshot.value.result?.videos, 1);
    });
  });

  group('呈现决策纯函数', () {
    test('完成处置矩阵', () {
      expect(
        actressImportFinishAction(ActressImportSurface.full),
        ActressImportFinishAction.showResultNow,
      );
      expect(
        actressImportFinishAction(ActressImportSurface.mini),
        ActressImportFinishAction.toastKeepMini,
      );
      expect(
        actressImportFinishAction(ActressImportSurface.hidden),
        ActressImportFinishAction.showMiniDoneWithToast,
      );
    });

    test('小条点击：在跑还原全窗、完成看结果', () {
      expect(
        actressImportMiniTapAction(true),
        ActressImportMiniTapAction.restoreFull,
      );
      expect(
        actressImportMiniTapAction(false),
        ActressImportMiniTapAction.showResult,
      );
    });

    test('结果摘要逐字', () {
      const result = ActressImportResult(
        ok: true,
        videos: 10,
        actresses: 3,
        playUrls: 20,
        skipped: 2,
        warnings: ['导入的库里没有封面'],
        slimLibrary: true,
      );
      expect(
        actressImportResultSummary(result),
        '作品 10 部 · 演员 3 位 · 播放地址 20 条（瘦身库）'
        '\n跳过 2 条无播放地址的记录'
        '\n导入的库里没有封面',
      );
    });
  });

  group('组件', () {
    Widget harness(Widget child) {
      return MaterialApp(
        localizationsDelegates: const [
          ...GlobalMaterialLocalizations.delegates,
          fll.GlobalMaterialLocalizations.delegate,
          fll.GlobalWidgetsLocalizations.delegate,
          fll.GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('zh'), Locale('en')],
        locale: const Locale('zh', 'CN'),
        home: Scaffold(body: child),
      );
    }

    testWidgets('XP 导入弹窗：标题与语句真数、取消/最小化回调', (tester) async {
      final notifier = ValueNotifier<ActressImportTaskSnapshot>(
        ActressImportTaskSnapshot(
          status: ActressImportTaskStatus.running,
          sourcePath: '/x/女优库.sql',
          fileName: '女优库.sql',
          progress: const ActressImportProgress(
            phase: '正在导入',
            statements: 65477,
            bytesRead: 100,
            totalBytes: 100,
          ),
          startedAt: DateTime.now(),
        ),
      );
      var cancels = 0;
      var minimizes = 0;
      await tester.pumpWidget(
        harness(
          XpImportDialog(
            taskSnapshot: notifier,
            onCancel: () => cancels++,
            onMinimize: () => minimizes++,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('正在导入数据库'), findsOneWidget);
      expect(find.text('女优库.sql'), findsOneWidget);
      expect(find.text('已处理 65477 条语句'), findsOneWidget);
      await tester.tap(find.byKey(const Key('xpImportCancel')));
      expect(cancels, 1);
      await tester.tap(find.byKey(const Key('xpImportMinimize')));
      expect(minimizes, 1);
      // 拆掉组件：停飞文件动画与节拍定时器
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('小条：运行百分比、点条还原、关闭键、完成态文案', (tester) async {
      final notifier = ValueNotifier<ActressImportTaskSnapshot>(
        ActressImportTaskSnapshot(
          status: ActressImportTaskStatus.running,
          sourcePath: '/x/a.sql',
          fileName: 'a.sql',
          progress: const ActressImportProgress(
            phase: '正在导入',
            bytesRead: 50,
            totalBytes: 100,
          ),
          startedAt: DateTime.now(),
        ),
      );
      var taps = 0;
      var closes = 0;
      await tester.pumpWidget(
        harness(
          ActressImportMiniBar(
            taskSnapshot: notifier,
            onTap: () => taps++,
            onClose: () => closes++,
          ),
        ),
      );
      await tester.pump();
      expect(find.text('50%'), findsOneWidget);
      await tester.tap(find.text('a.sql'));
      expect(taps, 1);
      await tester.tap(find.byKey(const Key('xpImportMiniClose')));
      expect(closes, 1);
      notifier.value = const ActressImportTaskSnapshot(
        status: ActressImportTaskStatus.succeeded,
        sourcePath: '/x/a.sql',
        fileName: 'a.sql',
        result: ActressImportResult(ok: true),
      );
      await tester.pump();
      expect(find.text('导入完成 · a.sql'), findsOneWidget);
    });
  });
}
