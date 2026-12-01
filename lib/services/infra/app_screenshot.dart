import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart' show GlobalKey;

/// App 全局截图挂点（docs/agent/AICHAT-REMOTE-DESIGN.md §4.4）。
///
/// main._builder 在 SmartDialog/builder 层包 RepaintBoundary(key)，
/// [capture] 经 key 取 RenderRepaintBoundary.toImage——3.47 的 RenderView
/// 已无 paintBoundary（renderView 也 deprecated），builder 层 boundary
/// 是唯一稳定截图面（含全部路由页面，不含悬浮 SmartDialog 层之上的
/// toast——诊断用途可接受）。
abstract final class AppScreenshot {
  static final boundaryKey = GlobalKey(debugLabel: 'app_screenshot');

  /// 截当前帧，PNG 字节；视图未就绪返回 null。主 isolate 内调用。
  static Future<Uint8List?> capture(double scale) async {
    try {
      await SchedulerBinding.instance.endOfFrame;
      final ctx = boundaryKey.currentContext;
      final boundary = ctx?.findRenderObject();
      if (boundary is! RenderRepaintBoundary) return null;
      final image = await boundary.toImage(pixelRatio: scale);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data?.buffer.asUint8List();
    } catch (_) {
      return null;
    }
  }

  /// 截图 → base64 PNG（MCP image content 的 data 字段直接可用）
  static Future<String?> captureBase64(double scale) async {
    final png = await capture(scale);
    return png == null ? null : base64Encode(png);
  }
}
