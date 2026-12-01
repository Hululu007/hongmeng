import 'package:ds_player/pages/log/log_overlay_host.dart';
import 'package:ds_player/services/log/log_settings.dart';
import 'package:ds_player/services/player/pip_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/test_env.dart';

/// PiP 小窗遮蔽回归（2026-09-13 用户反馈）：悬浮日志层挂在 main._builder
/// （Navigator 之上），PiP 覆盖路由盖不住它——必须由 PipService 显式置
/// LogSettings.suppressed 遮蔽，否则悬浮球/日志窗画在小窗口里。
void main() {
  setUpAll(() async {
    await initTestEnv();
  });

  setUp(() {
    LogSettings.setEnabled(true);
    LogSettings.suppressed.value = false;
  });

  tearDown(() {
    LogSettings.suppressed.value = false;
    LogSettings.setEnabled(false);
  });

  testWidgets('进 PiP：悬浮球被遮蔽；退出 PiP：回归', (t) async {
    await t.binding.setSurfaceSize(const Size(393, 852));
    await t.pumpWidget(const MaterialApp(
      localizationsDelegates: [
        DefaultMaterialLocalizations.delegate,
        DefaultWidgetsLocalizations.delegate,
      ],
      home: LogOverlayHost(child: SizedBox.expand()),
    ));
    await t.pump();
    expect(find.byKey(const ValueKey('log.fab')), findsOneWidget);

    // 模拟系统进小窗（原生 pipModeChanged 回调的统一入口）
    PipService.debugSetPipMode(true);
    await t.pump();
    expect(LogSettings.suppressed.value, isTrue);
    expect(find.byKey(const ValueKey('log.fab')), findsNothing);
    expect(find.byType(Stack), findsNothing); // 遮蔽时直接返回 child

    // 退出小窗
    PipService.debugSetPipMode(false);
    await t.pump();
    expect(LogSettings.suppressed.value, isFalse);
    expect(find.byKey(const ValueKey('log.fab')), findsOneWidget);

    await t.pump(const Duration(seconds: 4));
  });
}
