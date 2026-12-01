import 'package:ds_player/plugin/player_kernel/kernel_id.dart';
import 'package:ds_player/services/automation/automation_core.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_env.dart';

/// AutomationCore 串行链（评审 P2-2 根修）：`lastResult` 单槽在动作交叠时
/// 回执串扰——互斥排队后执行顺序=发起顺序（回执正确性由顺序性蕴含：
/// A 完整跑完含读回执，B 才开始）。用 kernel 动作验证（轻量、Pref 副作用
/// 可观察）。
///
/// 注：回执文案断言在纯单测环境不可行——_toast 的 SmartDialog 无 overlay
/// 抛 LateInitializationError 走错误路径（回执不含 arg），故这里断言顺序
/// 与安全性；文案级验证靠 tv34 真机（action dump/logpull 读 [DSDEBUG]）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(initTestEnv);
  setUp(resetAllBoxes);

  test('并发多动作：执行顺序=发起顺序（后完成者胜）', () async {
    final futures = [
      AutomationCore.handle('kernel', 'exo'),
      AutomationCore.handle('kernel', 'mpv'),
      AutomationCore.handle('kernel', 'exo'),
    ];
    await Future.wait(futures);
    // 串行链下最后的写者必然是最后发起的动作；无互斥时乱序（旧实现的
    // 串扰窗口同源）
    expect(Pref.playerKernel, KernelId.exo);
  });

  test('并发动作全部收敛为 ActionResult（异常不逃逸、不挂起）', () async {
    final results = await Future.wait([
      AutomationCore.handle('kernel', 'mpv'),
      AutomationCore.handle('kernel', 'exo'),
      AutomationCore.handle('kernel', 'mpv'),
    ]);
    // 单测环境 SmartDialog 缺 overlay → 动作走错误路径，但链必须收敛：
    // 每个调用都拿到 ActionResult（永不抛、永不挂起是 AutomationCore 契约）
    for (final r in results) {
      expect(r.ok, isA<bool>());
      expect(r.message, isNotEmpty);
    }
    expect(Pref.playerKernel, KernelId.mpv);
  });

  test('空 action 校验不受排队影响', () async {
    final r = await AutomationCore.handle('', null);
    expect(r.ok, isFalse);
    expect(r.message, contains('action'));
  });
}
