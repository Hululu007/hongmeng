import 'package:ds_player/plugin/player_kernel/player_scene.dart';
import 'package:ds_player/plugin/player_kernel/widgets/kernel_live_badge.dart';
import 'package:ds_player/plugin/player_kernel/widgets/kernel_progress_bar.dart';
import 'package:ds_player/common/widgets/progress_bar/audio_video_progress_bar.dart';
import 'package:flutter/material.dart'
    show Center, Scaffold, SizedBox, Widget;
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import 'helpers/fake_player_kernel.dart';
import 'helpers/test_env.dart';

/// LIVE 徽标与 seek 类控件分支（docs/player/CONTROL-BAR-UNIFY-DESIGN.md D10）：
/// 真直播（scene=live && duration==0）回落 LIVE 徽标；假直播（duration>0）
/// 与点播照常渲染时间/进度条。
void main() {
  late FakeKernel kernel;

  setUpAll(initTestEnv);

  setUp(() async {
    // PlayerKernel 基类构造读 Pref（volume/speedList 等默认值），需要 Hive
    await resetAllBoxes();
    kernel = FakeKernel('mpv');
  });

  Widget wrap(Widget child) => GetMaterialApp(home: Scaffold(body: Center(child: child)));

  testWidgets('live && duration==0：时间位渲染 LIVE 徽标', (tester) async {
    await tester.pumpWidget(wrap(
      KernelTimeLabel(kernel: kernel, scene: PlayerScene.live),
    ));
    await tester.pump();
    expect(find.byType(KernelLiveBadge), findsOneWidget);
    expect(find.text('LIVE'), findsOneWidget);
    expect(find.text(' / '), findsNothing);
  });

  testWidgets('live && duration>0（假直播）：时间胶囊照常', (tester) async {
    kernel.duration.value = 45;
    await tester.pumpWidget(wrap(
      KernelTimeLabel(kernel: kernel, scene: PlayerScene.live),
    ));
    await tester.pump();
    expect(find.byType(KernelLiveBadge), findsNothing);
    expect(find.text('00:00'), findsOneWidget);
    expect(find.text('00:45'), findsOneWidget);
  });

  testWidgets('vod && duration==0：时间胶囊照常（加载中非 LIVE）', (tester) async {
    await tester.pumpWidget(wrap(
      KernelTimeLabel(kernel: kernel, scene: PlayerScene.vod),
    ));
    await tester.pump();
    expect(find.byType(KernelLiveBadge), findsNothing);
    expect(find.text(' / '), findsOneWidget);
  });

  testWidgets('live && duration==0：进度条整行隐藏（LIVE 归底栏独占，防双红点）', (tester) async {
    await tester.pumpWidget(wrap(
      KernelProgressBar(kernel: kernel, scene: PlayerScene.live),
    ));
    await tester.pump();
    expect(find.byType(KernelLiveBadge), findsNothing);
    expect(find.byType(ProgressBar), findsNothing);
    expect(find.text('LIVE'), findsNothing);
  });

  testWidgets('live && duration>0（假直播）：进度条渲染', (tester) async {
    kernel.duration.value = 120;
    await tester.pumpWidget(wrap(
      SizedBox(width: 600, child: KernelProgressBar(kernel: kernel, scene: PlayerScene.live)),
    ));
    await tester.pump();
    expect(find.byType(KernelLiveBadge), findsNothing);
    expect(find.byType(ProgressBar), findsOneWidget);
  });
}
