import 'package:ds_player/pages/common/focus/tv_slider.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/test_env.dart';

/// TvSlider（docs/ui/TV-FOCUS-FIX-DESIGN.md §三.2a，TV 六问题 #4 根修）：
/// 默认 NavigationMode.traditional（TV 盒子生产实况）下官方 Slider 把
/// 上下左右四键**全部**消费为调值（_traditionalNavShortcutMap）——焦点
/// 进入即困死。TvSlider 拦截上下键转焦点移动、左右键放行官方调值；
/// gate 关闭完全透传原生行为。
///
/// 测试要点（多轮实测教训）：
/// - Slider `onChanged: null` = disabled 不参与焦点 → 回调必须非 null；
/// - Slider tap **不会** requestFocus（聚焦只走 traversal/a11y）→ 用
///   autofocus 聚焦；
/// - 「放行」判据 = 官方调值真实生效（onChanged 被调）。
void main() {
  Future<void> pump(WidgetTester t, Widget child) async {
    // 不设 navigationMode：默认 traditional——官方 _traditionalNavShortcutMap
    // **四键全部调值**（directional 才放行上下），正是 TV 盒子上的生产实况
    await t.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          DefaultMaterialLocalizations.delegate,
          DefaultWidgetsLocalizations.delegate,
        ],
        home: Material(child: child),
      ),
    );
  }

  /// 外层哨兵：记录冒泡上来的按键（返回 ignored，让事件继续走原生链）
  Widget sentinel(List<LogicalKeyboardKey> log, Widget child) => Focus(
        onKeyEvent: (_, e) {
          if (e is KeyDownEvent) log.add(e.logicalKey);
          return KeyEventResult.ignored;
        },
        child: child,
      );

  setUpAll(initTestEnv);
  setUp(resetAllBoxes);

  testWidgets('gate 开：上下键拦截转焦点移动（不调值），左右键放行官方调值',
      (t) async {
    // runAsync：fake-async 环境里 Hive put 的写盘 timer 永不被 pump，
    // 必须 fenced 到真实 async zone 执行完（否则后续 await 全卡死）
    await t.runAsync(() async => Pref.debugTvKb = true);
    final btnNode = FocusNode(debugLabel: 'below');
    final propagated = <LogicalKeyboardKey>[];
    var changedCount = 0;
    await pump(
      t,
      sentinel(
        propagated,
        Column(
          children: [
            TvSlider(
              value: 0.5,
              autofocus: true,
              onChanged: (_) => changedCount++,
            ),
            const SizedBox(height: 60),
            SizedBox(
              width: 60,
              height: 32,
              child: Focus(focusNode: btnNode, child: const Placeholder()),
            ),
          ],
        ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));

    // 先测左右放行（slider 仍持焦）：官方调值生效（onChanged 被调），
    // 证明 left/right 走了 Slider 内部链
    expect(await t.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft), isTrue);
    expect(changedCount, 1, reason: '左右键应放行给官方调值');

    // 再测上下拦截：被 TvSlider 消费（不冒泡到哨兵），焦点移动到下方
    // 节点，值不被调
    expect(await t.sendKeyDownEvent(LogicalKeyboardKey.arrowDown), isTrue);
    expect(propagated, isNot(contains(LogicalKeyboardKey.arrowDown)),
        reason: '上下键应被 TvSlider 拦截，不冒泡');
    expect(btnNode.hasFocus, isTrue, reason: '上下键应转为焦点移动');
    expect(changedCount, 1, reason: '上下键不应触发官方调值（left 那次之外）');
  });

  testWidgets('gate 关：官方 traditional 行为原样透传（上下键被 Slider 调值消费）',
      (t) async {
    final propagated = <LogicalKeyboardKey>[];
    var changedCount = 0;
    await pump(
      t,
      sentinel(
        propagated,
        Column(
          children: [
            TvSlider(
              value: 0.5,
              autofocus: true,
              onChanged: (_) => changedCount++,
            ),
            const SizedBox(height: 60),
            const SizedBox(
              width: 60,
              height: 32,
              child: Focus(child: Placeholder()),
            ),
          ],
        ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));

    // 下：官方 _directionalNavShortcutMap 直接消费调值（TvSlider 未拦截）
    expect(await t.sendKeyDownEvent(LogicalKeyboardKey.arrowDown), isTrue);
    expect(changedCount, 1, reason: 'gate 关时上下键应走官方调值（原生行为）');
  });
}
