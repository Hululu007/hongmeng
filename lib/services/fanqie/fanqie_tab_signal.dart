import 'package:flutter/foundation.dart';

/// 区域浏览面 → 番茄首页的 tab 交接信号（照 HomeForegroundSignal 的
/// 静态 ValueNotifier 范式）：在区域面/区域切换面里选了番茄虚拟站
/// 时，落点是番茄首页对应 tab——番茄内容不在区域面内重绘。写入方
/// 给内容种类 kind（book/manga/audio，与 HomeNotifier.tabKinds 的
/// 值同词表），番茄首页 initState 订阅、消费后清空。
abstract final class FanqieTabSignal {
  static final ValueNotifier<String?> pendingKind =
      ValueNotifier<String?>(null);

  static void request(String kind) => pendingKind.value = kind;

  /// 取走待消费的 kind（无 → null）；取走即清空，防重复消费。
  static String? take() {
    final v = pendingKind.value;
    if (v != null) pendingKind.value = null;
    return v;
  }
}
