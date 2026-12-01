import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart' show CancelToken;
import 'package:ds_player/services/media/image_cache.dart';
import 'package:flutter_test/flutter_test.dart';

/// ImageFetchGroup（同 URL 共享下载 + 引用计数取消）：
/// 2026-10-17 漫画快速滚动根修——预取退窗口的取消不能误杀可视项的下载，
/// 反之亦然。这里用可手动完成的假下载验证退票语义（CancelToken 的
/// whenCancel 是异步回调，断言前需让出微任务）。
void main() {
  late Completer<Uint8List?> dl;
  late CancelToken dlToken;
  late int idle;
  late ImageFetchGroup group;

  setUp(() {
    dl = Completer<Uint8List?>();
    idle = 0;
    group = ImageFetchGroup((token) {
      dlToken = token;
      return dl.future;
    }, onIdle: () => idle++);
  });

  test('单个调用方取消 → 底层下载被取消', () async {
    final c = CancelToken();
    final f = group.join(c);
    expect(dlToken.isCancelled, isFalse);
    c.cancel();
    await pumpEventQueue();
    expect(dlToken.isCancelled, isTrue);
    dl.complete(null); // 真实链路里 cancel 会断开连接并返回 null
    expect(await f, isNull);
  });

  test('两方共享：一方取消不误杀另一方的下载', () async {
    final a = CancelToken();
    final b = CancelToken();
    final fa = group.join(a);
    final fb = group.join(b);
    a.cancel();
    await pumpEventQueue();
    expect(dlToken.isCancelled, isFalse, reason: '可视项还在等');
    final bytes = Uint8List.fromList([1, 2, 3]);
    dl.complete(bytes);
    expect(await fa, isNull, reason: '取消方拿 null 让位');
    expect(await fb, bytes, reason: '未取消方拿到数据');
    expect(dlToken.isCancelled, isFalse, reason: '正常完成不应再 cancel');
    expect(idle, 1);
  });

  test('双方都取消 → 全部退票后才取消下载', () async {
    final a = CancelToken();
    final b = CancelToken();
    unawaited(group.join(a));
    unawaited(group.join(b));
    a.cancel();
    await pumpEventQueue();
    expect(dlToken.isCancelled, isFalse);
    b.cancel();
    await pumpEventQueue();
    expect(dlToken.isCancelled, isTrue);
  });

  test('已完成组再取消 → 不再打取消通道', () async {
    final c = CancelToken();
    final f = group.join(c);
    dl.complete(null);
    await f;
    c.cancel();
    await pumpEventQueue();
    expect(dlToken.isCancelled, isFalse, reason: '完成后退票只是收尾');
  });

  test('加入时已取消的令牌立即让位（无其他等待者则回收下载）', () async {
    final c = CancelToken()..cancel();
    final f = group.join(c);
    expect(f, completion(isNull));
    await pumpEventQueue();
    expect(dlToken.isCancelled, isTrue, reason: '无消费者不白占槽位');
    dl.complete(null);
  });
}
