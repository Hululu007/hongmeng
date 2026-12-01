// 插件/服务「运行日志」弹层自动滚动（2026-10-19 用户需求）：
// 打开后应停在**最新**日志位置（此前停在顶部，最新日志在底部看不见），
// 并把「自动滚动」做成可关的开关（默认开）。
//
// ⚠️ 本文件的弹层自带 500ms 轮询定时器——**禁用 `pumpAndSettle`**：
// 每 500ms 的 setState 会不断调度新帧，settle 永不返回（实测挂死 3 分钟）。
// 统一用固定时长 `pump`，并在用例末尾清空 widget 树以取消定时器。
import 'package:ds_player/pages/plugins/widgets/binary_sheets.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/test_env.dart';

void main() {
  setUpAll(initTestEnv);

  /// 可控的日志源：**新→旧**（与服务管理器 addFirst 的存储顺序一致）
  late List<String> store;

  setUp(() {
    // 只重置本文件依赖的那一个 Pref 键：整箱 resetBoxes 会触发 Hive
    // flush，与弹层 500ms 定时器的 fake-async 交互后个别用例会挂死
    Pref.logSheetAutoScroll = true;
    store = [];
  });

  /// 起弹层。视口给足高度，弹层动画按固定时长推进（不能用 pumpAndSettle）
  Future<void> pumpSheet(WidgetTester tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => showProcessLogSheet(
                  context,
                  title: '运行日志 · 测试',
                  logsOf: () => store,
                  onClear: store.clear,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    // 弹层入场动画 ~250ms；多推一帧让内容完成布局（maxScrollExtent 才准）
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }

  /// 清空 widget 树：销毁弹层 → 取消 500ms 定时器（否则测试结束报 pending timer）
  Future<void> disposeSheet(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }

  /// 日志区的 Scrollable（弹层里有**两个** Scrollable：外层 modal 路由
  /// 那个 max=0 且排在后，取 `.last` 会拿错 —— 必须按 SingleChildScrollView
  /// 精确定位到日志区）
  /// 取最外层那个（SelectableText 内部还有个 EditableText 的自持
  /// Scrollable，深度优先序里排在后；`.first` = 外层的日志滚动区）
  Finder logScrollable() => find
      .descendant(
        of: find.byType(SingleChildScrollView),
        matching: find.byType(Scrollable),
      )
      .first;

  ScrollPosition logPos(WidgetTester tester) =>
      tester.state<ScrollableState>(logScrollable()).position;

  /// 是否贴着底部（±2px）
  bool atBottom(WidgetTester tester) {
    final p = logPos(tester);
    return (p.maxScrollExtent - p.pixels).abs() <= 2;
  }

  /// 造日志：store 是「新→旧」，insert(0) 即新增一条最新的
  void addLines(int from, int to) {
    for (var i = from; i < to; i++) {
      store.insert(0, '00:00:$i 日志行 $i 这里是足够长的内容用于产生滚动量');
    }
  }

  testWidgets('默认自动滚动开：打开即停最新位置（此前停在顶部）', (tester) async {
    addLines(0, 120);
    await pumpSheet(tester);
    expect(tester.takeException(), isNull);

    final p = logPos(tester);
    expect(p.maxScrollExtent, greaterThan(0),
        reason: '内容需超出一屏才有「滚动到最新」的意义');
    expect(atBottom(tester), isTrue, reason: '打开就该看到最新日志（底部）');

    await disposeSheet(tester);
  });

  testWidgets('自动滚动开：新日志到达后自动跟随到底部', (tester) async {
    addLines(0, 120);
    await pumpSheet(tester);
    expect(atBottom(tester), isTrue);

    // 新增一批日志（模拟服务输出），等 500ms 轮询触发
    addLines(120, 160);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(atBottom(tester), isTrue, reason: '贴底跟随：新日志应自动滚入视野');

    await disposeSheet(tester);
  });

  testWidgets('用户上滑看历史：不强行拉回，并提示新日志条数', (tester) async {
    addLines(0, 120);
    await pumpSheet(tester);

    // 上滑到中间（positive dy = 手指下拉 = 内容上移回到更早的日志）
    await tester.drag(logScrollable(), const Offset(0, 400));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    final before = logPos(tester).pixels;
    expect(before, lessThan(logPos(tester).maxScrollExtent),
        reason: '应已离开底部');

    // 新日志到达
    addLines(120, 150);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();

    expect(logPos(tester).pixels, closeTo(before, 1),
        reason: '用户在看历史时不得被强行拉到底部');
    expect(find.textContaining('条新日志'), findsOneWidget,
        reason: '应提示「↓ N 条新日志」');

    await disposeSheet(tester);
  });

  testWidgets('关掉开关：新日志不再自动滚动', (tester) async {
    addLines(0, 120);
    await pumpSheet(tester);
    expect(atBottom(tester), isTrue);

    await tester.tap(find.byType(Switch));
    await tester.pump(const Duration(milliseconds: 200));
    expect(Pref.logSheetAutoScroll, isFalse, reason: '开关应落 Pref');

    await tester.drag(logScrollable(), const Offset(0, 400));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    final before = logPos(tester).pixels;

    addLines(120, 180);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(logPos(tester).pixels, closeTo(before, 1), reason: '关闭后不跟随');

    await disposeSheet(tester);
  });

  testWidgets('开关是全局设置：关闭后重开弹层仍保持关闭', (tester) async {
    Pref.logSheetAutoScroll = true;
    addLines(0, 60);
    await pumpSheet(tester);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue,
        reason: '默认开');

    await tester.tap(find.byType(Switch));
    await tester.pump(const Duration(milliseconds: 200));
    expect(Pref.logSheetAutoScroll, isFalse);

    // 关弹层再重开（模拟切到另一个服务再点「查看日志」）
    await disposeSheet(tester);
    await pumpSheet(tester);

    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse,
        reason: '开关全局一份，重开应保持关闭');
    expect(find.textContaining('条新日志'), findsNothing);

    await disposeSheet(tester);
  });
}
