import 'package:ds_player/models/common/filter_display.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/shared/filter_bar.dart';
import 'package:ds_player/common/widgets/pill_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart' as fll;
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;

/// 常驻筛选行（方案 2）单测（docs/ui/VOD-FILTER-MODE2-DESIGN.md §8.4）：
/// 每组一行渲染 / 空组零高度 / 点击回调 (key,value) / 轻量变体标记 /
/// 溢出判定（溢出才出 ⌄，内容少的行无 ⌄）/ 单组面板（组名 / 共 N 个 /
/// 点击即生效）。面板走 showAppSheetBox → fork showModalBottomSheet，
/// 本地化 delegates 必须双注册（真机 main.dart 同款，缺一则红屏）。
void main() {
  const groups = <T4FilterGroup>[
    T4FilterGroup(key: 'type', name: '类型', options: [
      T4FilterOption(value: '', label: '全部'),
      T4FilterOption(value: 'act', label: '动作片'),
      T4FilterOption(value: 'com', label: '喜剧片'),
    ]),
    T4FilterGroup(key: 'year', name: '年份', options: [
      T4FilterOption(value: '', label: '全部'),
      T4FilterOption(value: '2025', label: '2025'),
    ]),
  ];

  Widget host(Widget child) => MaterialApp(
        localizationsDelegates: const [
          ...GlobalMaterialLocalizations.delegates,
          fll.GlobalMaterialLocalizations.delegate,
          fll.GlobalWidgetsLocalizations.delegate,
          fll.GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('zh'), Locale('en')],
        locale: const Locale('zh', 'CN'),
        home: Scaffold(
          body: Align(alignment: Alignment.topLeft, child: child),
        ),
      );

  setUp(() {
    // 全局折叠镜像跨用例隔离（组件只写 notifier，落盘在 main 单点收口，
    // 测试免 Hive）
    filterCollapsedNotifier.value = false;
  });

  testWidgets('每组一行：组名与选项各自渲染', (tester) async {
    await tester.pumpWidget(host(FilterBar(
      groups: RxList<T4FilterGroup>(groups),
      selection: RxMap<String, String>(),
      onSelect: (_, _) {},
    )));
    // 组名标签（每行一枚）
    expect(find.text('类型'), findsOneWidget);
    expect(find.text('年份'), findsOneWidget);
    // 各组选项在各自行内
    expect(find.text('动作片'), findsOneWidget);
    expect(find.text('2025'), findsOneWidget);
    expect(find.text('全部'), findsNWidgets(2), reason: '两组各一枚「全部」');
  });

  testWidgets('空组：零高度（不渲染任何 chip，亦不触发 GetX improper use）',
      (tester) async {
    await tester.pumpWidget(host(FilterBar(
      groups: RxList<T4FilterGroup>(const []),
      selection: RxMap<String, String>(),
      onSelect: (_, _) {},
    )));
    expect(find.byType(PillButton), findsNothing);
    expect(find.byType(FilterBar), findsOneWidget);
  });

  testWidgets('点击选项回调携带 (key, value)；轻量变体标记为 subtle',
      (tester) async {
    String? gotKey;
    String? gotValue;
    await tester.pumpWidget(host(FilterBar(
      groups: RxList<T4FilterGroup>(groups),
      selection: RxMap<String, String>(),
      onSelect: (k, v) {
        gotKey = k;
        gotValue = v;
      },
    )));
    await tester.tap(find.text('动作片'));
    expect(gotKey, 'type');
    expect(gotValue, 'act');
    // 常驻筛选行 chips 一律轻量变体（非分类行实心重态）
    final btn =
        tester.widget<PillButton>(find.widgetWithText(PillButton, '动作片'));
    expect(btn.subtle, isTrue);
  });

  testWidgets('选中态：selection 命中的选项 selected=true', (tester) async {
    await tester.pumpWidget(host(FilterBar(
      groups: RxList<T4FilterGroup>(groups),
      selection: RxMap<String, String>.of({'type': 'act'}),
      onSelect: (_, _) {},
    )));
    final on =
        tester.widget<PillButton>(find.widgetWithText(PillButton, '动作片'));
    final off =
        tester.widget<PillButton>(find.widgetWithText(PillButton, '喜剧片'));
    expect(on.selected, isTrue);
    expect(off.selected, isFalse);
  });

  testWidgets('默认选中：未筛选态「全部」（空值项）显示选中，非空项不选中', (tester) async {
    await tester.pumpWidget(host(FilterBar(
      groups: RxList<T4FilterGroup>(groups),
      selection: RxMap<String, String>(),
      onSelect: (_, _) {},
    )));
    final all = tester
        .widget<PillButton>(find.widgetWithText(PillButton, '全部').first);
    final act =
        tester.widget<PillButton>(find.widgetWithText(PillButton, '动作片'));
    expect(all.selected, isTrue,
        reason: '未筛选态「全部」是默认选中项（§3.7，2026-10-16 用户实锤预期）');
    expect(act.selected, isFalse);
  });

  testWidgets('响应式自持：selection 变更驱动选中态重建（依赖注册在 Obx 同步段）',
      (tester) async {
    // 回归闸（2026-10-16 真机红屏实锤）：FilterBar 的快照必须在自己的
    // Obx 同步段读取——子组件 build 读 Rx 不注册依赖、外壳零依赖 Obx
    // 直接抛 GetX improper use。本用例经 selection 写入 → pump → 断言
    // 选中态翻转，任一坑回归都会挂。
    final sel = RxMap<String, String>();
    await tester.pumpWidget(host(FilterBar(
      groups: RxList<T4FilterGroup>(groups),
      selection: sel,
      onSelect: (_, _) {},
    )));
    expect(
      tester.widget<PillButton>(find.widgetWithText(PillButton, '动作片')).selected,
      isFalse,
    );
    sel['type'] = 'act'; // 模拟 setFilter 写入
    await tester.pump();
    expect(
      tester.widget<PillButton>(find.widgetWithText(PillButton, '动作片')).selected,
      isTrue,
      reason: 'Obx 依赖未注册则重建不发生，选中态停在旧值',
    );
  });

  testWidgets('溢出判定：溢出组行尾出 ⌄，内容少的组不溢出则无 ⌄', (tester) async {
    // 窄容器（180dp）：类型行 3 项必溢出（≈204dp）；年份行 2 短项不溢出
    // （≈158dp，Ahem 测试字体字宽=字号、数字也按字号宽）。溢出态由
    // ScrollMetricsNotification 判定 → 帧末 setState → 需再 pump 一帧渲染 ⌄。
    await tester.pumpWidget(host(SizedBox(
      width: 180,
      child: FilterBar(
        groups: RxList<T4FilterGroup>(groups),
        selection: RxMap<String, String>(),
        onSelect: (_, _) {},
      ),
    )));
    await tester.pump();
    await tester.pump();
    expect(find.byTooltip('展开类型'), findsOneWidget);
    expect(find.byTooltip('展开年份'), findsNothing,
        reason: '内容少的组整组平铺，无 ⌄');
  });

  testWidgets('整块隐藏：collapsed=true 整块不渲染（无细条），置回恢复'
      '（点击已选分类 chip 的切换落点）', (tester) async {
    await tester.pumpWidget(host(FilterBar(
      groups: RxList<T4FilterGroup>(groups),
      selection: RxMap<String, String>.of({'type': 'act'}),
      onSelect: (_, _) {},
    )));
    expect(find.text('类型'), findsOneWidget);
    // 隐藏态：整块不渲染（用户拍板：折叠 = 隐藏，入口沿用分类 chip 漏斗）
    filterCollapsedNotifier.value = true;
    await tester.pump();
    expect(find.text('类型'), findsNothing);
    expect(find.byType(PillButton), findsNothing);
    // 恢复显示（再点一下已选分类 chip 的等价路径）
    filterCollapsedNotifier.value = false;
    await tester.pump();
    expect(find.text('类型'), findsOneWidget);
  });

  testWidgets('单组面板：标题（组名 / 共 N 个）+ 点击项回调生效', (tester) async {
    String? gotKey;
    String? gotValue;
    await tester.pumpWidget(host(Builder(
      builder: (ctx) => TextButton(
        onPressed: () => showFilterGroupSheet(
          ctx,
          group: groups[0],
          selection: RxMap<String, String>(),
          onSelect: (k, v) {
            gotKey = k;
            gotValue = v;
          },
        ),
        child: const Text('open'),
      ),
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // 标题行：组名 + 计数
    expect(find.text('类型'), findsOneWidget);
    expect(find.text('共 3 个'), findsOneWidget);
    // 面板内点选项即生效（面板不关闭——回调直接触发，不 pop）
    await tester.tap(find.text('喜剧片').last);
    expect(gotKey, 'type');
    expect(gotValue, 'com');
    expect(find.text('共 3 个'), findsOneWidget, reason: '点击后面板保持打开');
  });
}
