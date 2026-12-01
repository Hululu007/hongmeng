// ignore_for_file: cascade_invocations
import 'package:ds_player/services/infra/sleep_timer.dart';
import 'package:flutter_test/flutter_test.dart';

/// 定时关闭服务状态机（§4.1）：到点动作/等待播完/复位。
/// 仅测纯逻辑（回调注入），Timer 到点走真机 UI 验收。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('初始状态：未启用、默认暂停模式', () {
    final t = SleepTimerService.test();
    expect(t.enabled, isFalse);
    expect(t.shutdownType, ShutdownType.pause);
    expect(t.isWaiting, isFalse);
  });

  test('等待播完：handleWaiting 暂停模式执行暂停并复位', () {
    final t = SleepTimerService.test();
    var paused = 0;
    final messages = <String>[];
    t.notify = messages.add;
    t.onPause = () => paused++;
    t.isPlaying = () => true;
    t.setShutdownType(ShutdownType.pause);
    // 模拟「到点置 isWaiting → 播完事件到达」链路
    t.handleWaiting();
    expect(paused, 1);
    expect(t.isWaiting, isFalse);
    expect(messages.last, '定时时间已到，已暂停');
  });

  test('等待播完：exitApp 模式 handleWaiting 会退出进程（不在单测触发）', () {
    final t = SleepTimerService.test();
    t.setShutdownType(ShutdownType.exitApp);
    // exitApp 的 handleWaiting 会 exit(0)——仅在真机/集成环境验证
    expect(t.shutdownType, ShutdownType.exitApp);
  });

  test('reset 复位剩余时间标签与启用态', () {
    final t = SleepTimerService.test();
    t.remainingLabel.value = '剩余 00:30';
    t.reset(0);
    expect(t.remainingLabel.value, isEmpty);
    expect(t.enabled, isFalse);
  });

  test('切换到点动作与等待播完开关', () {
    final t = SleepTimerService.test();
    t.setShutdownType(ShutdownType.exitApp);
    t.setWaitUntilCompleted(true);
    expect(t.shutdownType, ShutdownType.exitApp);
    expect(t.waitUntilCompleted, isTrue);
  });
}
