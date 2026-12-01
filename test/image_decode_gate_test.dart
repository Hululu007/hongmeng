// ignore_for_file: cascade_invocations
import 'package:ds_player/services/media/image_decode_gate.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_env.dart';

/// 解码闸门（M1b/T8）单测。评审 Q3 要求的三例必须随卡提交：
/// ①解码中 dispose 槽最终释放；②同 URL 双卡只占 1 槽；③槽占满后撤销排队无泄漏。
///
/// 说明：闸门开关默认关（等 E3 基线数据决定是否启用），测试里显式打开。
void main() {
  setUpAll(initTestEnv);

  setUp(() async {
    await resetAllBoxes();
    Pref.setImageDecodeGate(true);
    Pref.setImageWorkers(2); // 小槽位便于构造「占满」场景
    ImageDecodeGate.reset();
  });

  tearDown(() {
    ImageDecodeGate.reset();
    Pref.setImageDecodeGate(false);
  });

  test('开关关闭时立即放行且不占槽（行为与改造前一致）', () async {
    Pref.setImageDecodeGate(false);
    final r1 = await ImageDecodeGate.acquire('a');
    final r2 = await ImageDecodeGate.acquire('b');
    expect(ImageDecodeGate.inFlightCount, 0);
    expect(ImageDecodeGate.waitingCount, 0);
    r1();
    r2(); // noop 重复调用安全
  });

  test('①解码中 dispose → 槽最终释放（后续任务能 acquire）', () async {
    final release = await ImageDecodeGate.acquire('a');
    expect(ImageDecodeGate.inFlightCount, 1);

    // 模拟 dispose：调用方释放（T4Image.dispose 的 _releaseDecode?.call()）
    release();
    expect(ImageDecodeGate.inFlightCount, 0,
        reason: 'dispose 后槽必须释放，否则后续图永不显示（评审 Q3 死锁）');

    // 后续任务可正常 acquire
    final r2 = await ImageDecodeGate.acquire('b');
    expect(ImageDecodeGate.inFlightCount, 1);
    r2();
  });

  test('①b release 幂等：首帧 + dispose 双出口都到只释放一次', () async {
    final release = await ImageDecodeGate.acquire('a');
    release();
    release(); // 第二次（首帧回调）不应把别人的槽误释放
    final r2 = await ImageDecodeGate.acquire('b');
    expect(ImageDecodeGate.inFlightCount, 1, reason: 'b 的槽不应被 a 的二次 release 影响');
    r2();
  });

  test('②同 URL 双卡并发 → 只占 1 槽，各得放行', () async {
    final r1 = await ImageDecodeGate.acquire('same');
    final r2 = await ImageDecodeGate.acquire('same'); // 第二张卡同图：共享，不占新槽
    expect(ImageDecodeGate.inFlightCount, 1, reason: '同 URL 只解一次（多卡共享）');
    // r2 是 noop：调用它不应影响 r1 占的槽
    r2();
    expect(ImageDecodeGate.inFlightCount, 1);
    r1();
    expect(ImageDecodeGate.inFlightCount, 0);
  });

  test('③槽占满后排队 → 撤销排队不泄漏、后续 acquire 正常', () async {
    // 占满（imageWorkers=2）
    final r1 = await ImageDecodeGate.acquire('a');
    final r2 = await ImageDecodeGate.acquire('b');
    expect(ImageDecodeGate.inFlightCount, 2);

    // 第三个排队（未完成）
    var queued = false;
    final pending = ImageDecodeGate.acquire('c').then((r) {
      queued = true;
      return r;
    });
    await Future<void>.delayed(Duration.zero);
    expect(queued, isFalse, reason: '槽满时应排队而非立即放行');
    expect(ImageDecodeGate.waitingCount, 1);

    // 撤销排队（dispose 场景）
    ImageDecodeGate.cancelWaiting('c');
    await Future<void>.delayed(Duration.zero);
    expect(ImageDecodeGate.waitingCount, 0, reason: '撤销后队列清空');
    expect(ImageDecodeGate.inFlightCount, 2, reason: '撤销不误占槽');

    // 释放一个槽 → 撤销项不应被放行（它已 cancelled）
    r1();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(ImageDecodeGate.inFlightCount, 1, reason: '撤销项不占槽、不放行');

    // 后续 acquire 正常（池子没被占死）
    final r3 = await ImageDecodeGate.acquire('d');
    expect(ImageDecodeGate.inFlightCount, 2);
    final resolved = await pending; // cancelled waiter 返回 noop
    resolved();
    r2();
    r3();
  });
}
