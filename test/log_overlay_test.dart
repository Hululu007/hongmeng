import 'package:ds_player/pages/log/log_overlay_host.dart';
import 'package:ds_player/services/log/log_bus.dart';
import 'package:ds_player/services/log/log_level.dart';
import 'package:ds_player/services/log/log_settings.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/test_env.dart';

/// 悬浮层架构级 widget 测试（docs/infra/LOGGER-DESIGN.md §5.5 首条 + §7 通用）：
/// 不吞事件（最关键）/ 开关关闭零残留 / 开窗收起语义 / 每帧合批。
void main() {
  setUpAll(() async {
    await initTestEnv();
  });

  setUp(() {
    Pref.logFabPos = null;
    Pref.logWinRect = null;
    Pref.logWinPreset = 'large';
    LogSettings.setEnabled(true);
    LogBus.instance
      ..collectPaused = false
      ..clear();
  });

  tearDown(() {
    LogSettings.setEnabled(false);
  });

  Widget wrap(Widget child) => MaterialApp(
        localizationsDelegates: const [
          DefaultMaterialLocalizations.delegate,
          DefaultWidgetsLocalizations.delegate,
        ],
        home: Material(child: child),
      );

  /// 手机竖屏逻辑视口（默认 800×600 桌面比例会挤爆日志窗标题栏 Row）
  Future<void> phoneSurface(WidgetTester t) =>
      t.binding.setSurfaceSize(const Size(393, 852));

  /// 结束前清 pending：静置降透明 Timer(3s) + 残余动画
  Future<void> settle(WidgetTester t) async {
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 4));
    await t.pump();
  }

  testWidgets('不吞事件：悬浮按钮存在时，页面其它区域可正常点击',
      (t) async {
    await phoneSurface(t);
    var pageTaps = 0;
    await t.pumpWidget(wrap(LogOverlayHost(
      child: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: TextButton(
            onPressed: () => pageTaps++,
            child: const Text('pagebtn'),
          ),
        ),
      ),
    )));
    await t.pump();
    expect(find.byKey(const ValueKey('log.fab')), findsOneWidget);
    // 页面左上按钮远离悬浮按钮（右缘中部），必须可点（悬浮层不吞事件）
    await t.tap(find.text('pagebtn'));
    await t.pump();
    expect(pageTaps, 1);
    // 悬浮按钮展开窗口：走 UiActions id（同真机驱动路径）
    expect(UiActions.invoke('log.fab'), isNull);
    await t.pump();
    expect(find.byKey(const ValueKey('log.window')), findsOneWidget);
    await settle(t);
  });

  testWidgets('开关关闭：按钮与窗口完全消失，无 Stack 残留', (t) async {
    await phoneSurface(t);
    LogSettings.setEnabled(false);
    await t.pumpWidget(wrap(
      const LogOverlayHost(child: SizedBox.expand()),
    ));
    await t.pump();
    expect(find.byKey(const ValueKey('log.fab')), findsNothing);
    expect(find.byKey(const ValueKey('log.window')), findsNothing);
    // 直接返回 child：宿主层不引入任何额外布局节点（零成本）
    expect(find.byType(Stack), findsNothing);
  });

  testWidgets('✕ 收起窗口后按钮保留、采集继续；日志经 debugPrint 接管入窗',
      (t) async {
    await phoneSurface(t);
    await t.pumpWidget(wrap(const LogOverlayHost(
      child: SizedBox.expand(),
    )));
    await t.pump();
    expect(UiActions.invoke('log.fab'), isNull);
    await t.pump();
    // 窗口有 160ms 入场动画：动画中按钮位置在移动，等 settle 再交互
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('log.window')), findsOneWidget);

    // 显式 API 写入（debugPrint 接管在纯测试环境由 install() 负责，
    // 这里验证窗口消费链路：写入 → 合批 → 列表行渲染）
    LogBus.instance.log(LogLevel.error, 'T4Client', 'home failed');
    // 合批：第一帧 flush 广播 revision，第二帧列表重建
    await t.pump();
    await t.pump();
    expect(find.text('home failed'), findsOneWidget);

    // ✕ 收起：窗口消失、按钮回归、缓冲保留（采集继续）——
    // UiActions id 驱动（同真机路径，不依赖 hit test 几何）
    expect(UiActions.invoke('log.win.close'), isNull);
    await t.pump();
    expect(find.byKey(const ValueKey('log.window')), findsNothing);
    expect(find.byKey(const ValueKey('log.fab')), findsOneWidget);
    expect(LogBus.instance.totalCount, 1);
    await settle(t);
  });

  testWidgets('每帧合批：一帧内 1000 条写入只广播一次', (t) async {
    var revisions = 0;
    void listener() => revisions++;
    LogBus.instance.revision.addListener(listener);
    await phoneSurface(t);
    await t.pumpWidget(wrap(const LogOverlayHost(
      child: SizedBox.expand(),
    )));
    await t.pump();
    for (var i = 0; i < 1000; i++) {
      LogBus.instance.log(LogLevel.info, 'burst', 'b#$i');
    }
    expect(revisions, 0); // 写入帧内不广播
    await t.pump(); // post-frame flush
    LogBus.instance.revision.removeListener(listener);
    expect(revisions, 1); // 全帧合并为一次
    expect(LogBus.instance.totalCount, 1000);
    await settle(t);
  });

  testWidgets('返回键接管：窗开着消费并收窗；都关着不消费', (t) async {
    await phoneSurface(t);
    await t.pumpWidget(wrap(const LogOverlayHost(
      child: SizedBox.expand(),
    )));
    await t.pump();
    expect(LogSettings.backHandler, isNotNull);
    // 悬浮球态：返回键不消费（走页面正常返回/双击退出）
    expect(LogSettings.backHandler!(), isFalse);
    expect(find.byKey(const ValueKey('log.fab')), findsOneWidget);

    // 窗口开着：消费返回键并收窗回悬浮球
    expect(UiActions.invoke('log.fab'), isNull);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('log.window')), findsOneWidget);
    expect(LogSettings.backHandler!(), isTrue);
    await t.pump();
    expect(find.byKey(const ValueKey('log.window')), findsNothing);
    expect(find.byKey(const ValueKey('log.fab')), findsOneWidget);
    // 收窗后再按：不消费
    expect(LogSettings.backHandler!(), isFalse);
    await settle(t);
  });

  testWidgets('返回键接管：弹层开着先关弹层、窗口保留；开关切换后 handler 仍注册',
      (t) async {
    await phoneSurface(t);
    await t.pumpWidget(wrap(const LogOverlayHost(
      child: SizedBox.expand(),
    )));
    await t.pump();
    // enabled 切换（State 重建）：新实例的 handler 不能被旧实例 dispose 抹掉
    LogSettings.setEnabled(false);
    await t.pump();
    LogSettings.setEnabled(true);
    await t.pump();
    expect(LogSettings.backHandler, isNotNull);

    // 弹层（⋮ 菜单）开着：第一次返回只关弹层，窗口还在
    expect(UiActions.invoke('log.fab'), isNull);
    await t.pumpAndSettle();
    expect(UiActions.invoke('log.menu.more'), isNull);
    await t.pump();
    expect(LogSettings.backHandler!(), isTrue);
    await t.pump();
    expect(find.byKey(const ValueKey('log.window')), findsOneWidget);
    // 第二次返回才收窗
    expect(LogSettings.backHandler!(), isTrue);
    await t.pump();
    expect(find.byKey(const ValueKey('log.window')), findsNothing);
    await settle(t);
  });
}
