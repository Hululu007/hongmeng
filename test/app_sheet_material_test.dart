import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    as fll;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart'
    show GlobalMaterialLocalizations;

/// 回归闸：showAppSheet 弹层可正常打开渲染、无红屏异常。
/// **已知限制（fork showModalBottomSheet 实锤，K60U）**：弹层内容子树里
/// 放裸 InkWell/Slider 曾红屏「No Material widget found」——AppSheetScaffold
/// 已包 Material.transparency 基底兜底；弹层内交互控件仍建议
/// GestureDetector 或局部包 Material（范式见 runtime_sheet / _fontDialog）。
void main() {
  testWidgets('showAppSheet 弹层可正常打开渲染（无 No Material 异常）',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        // fork 弹层内查 fork 的 Material/MaterialLocalizations 类型——
        // 必须双注册（真机 main.dart 同款；缺 fork 侧则 showModalBottomSheet
        // 内 _getRouteLabel 直接 No MaterialLocalizations 红屏）
        localizationsDelegates: const [
          ...GlobalMaterialLocalizations.delegates,
          fll.GlobalMaterialLocalizations.delegate,
          fll.GlobalWidgetsLocalizations.delegate,
          fll.GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('zh'), Locale('en')],
        locale: const Locale('zh', 'CN'),
        home: Builder(
          builder: (ctx) => TextButton(
            onPressed: () => showAppSheet(
              ctx,
              title: 't',
              child: GestureDetector(onTap: () {}, child: const Text('x')),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle(); // 等 Localizations delegates 异步加载完成
    await tester.tap(find.text('open'));
    await tester.pump(); // 路由进栈
    await tester.pump(const Duration(milliseconds: 400)); // 转场动画过半
    expect(find.text('t'), findsOneWidget);
    expect(find.text('x'), findsOneWidget);
  });

  testWidgets('showAppSheet 键盘避让：键盘弹起高度收缩+上抬，收起恢复',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          ...GlobalMaterialLocalizations.delegates,
          fll.GlobalMaterialLocalizations.delegate,
          fll.GlobalWidgetsLocalizations.delegate,
          fll.GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('zh'), Locale('en')],
        locale: const Locale('zh', 'CN'),
        home: Builder(
          builder: (ctx) => TextButton(
            onPressed: () => showAppSheet(
              ctx,
              title: 't',
              child: const Text('x'),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // 测试视口 800x600：heightFactor 0.6 → 弹层内容高 360
    double heightOf() => tester
        .renderObject<RenderBox>(find.byType(AppSheetScaffold))
        .size
        .height;
    final noKbd = heightOf();

    // 键盘 400 逻辑像素弹起：高度收缩（fork showModalBottomSheet 的
    // viewInsets/removeViewInsets 处理与我们的高度收缩叠加，具体值
    // 随骨架细节变——锁行为不锁实现值：收缩且仍保有可用高度）
    tester.view.viewInsets = const FakeViewPadding(bottom: 400);
    await tester.pumpAndSettle();
    final withKbd = heightOf();
    expect(withKbd, lessThan(noKbd));
    expect(withKbd, greaterThan(100));

    // 键盘收起：恢复原高
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(heightOf(), closeTo(noKbd, 1));
    tester.view.resetViewInsets();
  });
}
