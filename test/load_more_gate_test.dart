// ignore_for_file: cascade_invocations
// LoadMoreGate 触发语义回归（2026-09-25 真机实锤）：
// 翻页必须跟随用户手势——滚动中触底、停稳后才触发；布局/回弹/内容更新等
// 非滚动触底通知一律不触发（否则单源视图停在触底附近时每次翻页成功的
// 列表更新通知都会自续翻下一页，真机曾自动翻 50 页直至坏源报错）。
import 'package:ds_player/common/widgets/paged.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

FixedScrollMetrics _metrics(double pixels, double max) => FixedScrollMetrics(
      minScrollExtent: 0,
      maxScrollExtent: max,
      pixels: pixels,
      viewportDimension: 600,
      axisDirection: AxisDirection.down,
      devicePixelRatio: 1.0,
    );

/// gate 不消费 context，哨牌满足非空签名即可
class _FakeContext implements BuildContext {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  test('无手势授权（ScrollStart）的触底通知不触发翻页（布局通知不自续）', () async {
    var calls = 0;
    final gate = LoadMoreGate(() async => calls++);
    gate.onNotification(ScrollUpdateNotification(
      metrics: _metrics(0, 0),
      context: _FakeContext(),
    ));
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(calls, 0, reason: '脱离用户手势的触底通知不得触发翻页');
  });

  test('滚动中触底 + 停稳 300ms 后触发一次', () async {
    var calls = 0;
    final gate = LoadMoreGate(() async => calls++);
    // 真可滚列表（max=3000 > viewport=600），px=2800 在触底 600px 内
    gate.onNotification(ScrollStartNotification(
      metrics: _metrics(2800, 3000),
      context: _FakeContext(),
    ));
    gate.onNotification(ScrollUpdateNotification(
      metrics: _metrics(2800, 3000),
      context: _FakeContext(),
    ));
    // 滚动未结束前不发（错峰语义）
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(calls, 0);
    gate.onNotification(ScrollEndNotification(
      metrics: _metrics(2800, 3000),
      context: _FakeContext(),
    ));
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(calls, 1);
  });

  test('滚动未触底不触发', () async {
    var calls = 0;
    final gate = LoadMoreGate(() async => calls++);
    gate.onNotification(ScrollStartNotification(
      metrics: _metrics(500, 2000),
      context: _FakeContext(),
    ));
    gate.onNotification(ScrollUpdateNotification(
      metrics: _metrics(500, 2000),
      context: _FakeContext(),
    ));
    gate.onNotification(ScrollEndNotification(
      metrics: _metrics(500, 2000),
      context: _FakeContext(),
    ));
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(calls, 0, reason: '距底部超 600px 不触发');
  });

  test('短结果列表（不满一屏）手势触底同样翻页；无授权不自续', () async {
    var calls = 0;
    final gate = LoadMoreGate(() async => calls++);
    // max=199 < viewport=600：短列表用户滑动（Start 授权）→ 触底 → 翻页
    gate.onNotification(ScrollStartNotification(
      metrics: _metrics(0, 199),
      context: _FakeContext(),
    ));
    gate.onNotification(ScrollUpdateNotification(
      metrics: _metrics(199, 199),
      context: _FakeContext(),
    ));
    gate.onNotification(ScrollEndNotification(
      metrics: _metrics(199, 199),
      context: _FakeContext(),
    ));
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(calls, 1, reason: '短结果列表用户手势触底必须能翻页（七猫单源实锤场景）');

    // 翻页成功的列表更新通知（无新 ScrollStart）：不消耗、不自续
    gate.onNotification(ScrollUpdateNotification(
      metrics: _metrics(199, 300),
      context: _FakeContext(),
    ));
    gate.onNotification(ScrollEndNotification(
      metrics: _metrics(199, 300),
      context: _FakeContext(),
    ));
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(calls, 1, reason: '授权已消耗，布局更新通知不得再触发（防自续循环）');
  });

  test('连续两轮手势各触发一次翻页（点播第2页后第3页回归）', () async {
    var calls = 0;
    final gate = LoadMoreGate(() async => calls++);
    void gesture(double max) {
      gate.onNotification(ScrollStartNotification(
        metrics: _metrics(0, max),
        context: _FakeContext(),
      ));
      gate.onNotification(ScrollUpdateNotification(
        metrics: _metrics(max, max),
        context: _FakeContext(),
      ));
      gate.onNotification(ScrollEndNotification(
        metrics: _metrics(max, max),
        context: _FakeContext(),
      ));
    }

    gesture(3000);
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(calls, 1, reason: '第一轮手势翻第 2 页');

    // 翻页成功内容追加（max 3000→6000），用户抬手后再滑到底
    gesture(6000);
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(calls, 2, reason: '第二轮手势应能翻第 3 页');

    gesture(9000);
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(calls, 3, reason: '第三轮手势应能翻第 4 页');
  });
}