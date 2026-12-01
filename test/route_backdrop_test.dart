// RouteBackdrop 转场垫层单测：钉死「转场动画中垫层可见、动画完成即
// Offstage、背景关闭时零成本透传」三条行为，防透明 Scaffold 转场残影
// （2026-10-04 真机录屏取证根治）回归。
import 'dart:io';

import 'package:ds_player/pages/shared/route_backdrop.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory temp;

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('dsplayer_backdrop_test');
    await GStorage.init(dir: temp.path);
  });

  tearDownAll(() async {
    // 不调 Hive.close：testWidgets binding 下会卡死（对比 history_backup_test
    // 的纯 test() 可 close）；进程退出即释放，这里只清临时目录
    await temp.delete(recursive: true).catchError((_) => temp);
  });

  Future<void> pumpHost(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: const Scaffold(body: SizedBox()),
      onGenerateRoute: (settings) => MaterialPageRoute<void>(
        settings: settings,
        builder: (_) => const RouteBackdrop(
          child: Scaffold(key: Key('target'), body: SizedBox()),
        ),
      ),
    ));
  }

  testWidgets('背景启用：转场动画中垫层可见，动画完成 Offstage', (tester) async {
    Pref.setBgType('builtin');
    await pumpHost(tester);
    tester.state<NavigatorState>(find.byType(Navigator)).pushNamed('target');

    // 动画中段（300ms 转场的 150ms 处）：status=forward → 垫层在渲染
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    final during = tester.widget<Offstage>(
        find.byKey(const ValueKey('RouteBackdrop.offstage')));
    expect(during.offstage, false,
        reason: '转场动画进行中必须垫不透明底色遮挡下层旧路由');

    // 动画完成：垫层 Offstage，露出 builder 层全局背景
    await tester.pumpAndSettle();
    final after = tester.widget<Offstage>(
        find.byKey(const ValueKey('RouteBackdrop.offstage')));
    expect(after.offstage, true, reason: '动画完成后垫层必须让位给全局背景层');
  });

  testWidgets('背景关闭：页面本就不透明，直接透传无垫层', (tester) async {
    Pref.setBgType('none');
    await pumpHost(tester);
    tester.state<NavigatorState>(find.byType(Navigator)).pushNamed('target');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byKey(const ValueKey('RouteBackdrop.offstage')), findsNothing,
        reason: '背景未启用时 scaffold 不透明，RouteBackdrop 应零成本透传');
    await tester.pumpAndSettle();
  });
}
