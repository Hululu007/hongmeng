import 'dart:async' show Completer;
import 'dart:typed_data' show Uint8List;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show MethodChannel, PlatformException;

/// Exo/IJK 截图帧服务（2026-10-09）：RepaintBoundary.toImage 对外部纹理
/// （video_player / IJK 桥的 Texture）不可靠——外部纹理不进 picture 光栅，
/// 实机表现为「截图中」后无下文（MIUI 实锤）。改走系统
/// MediaMetadataRetriever：对当前播放 URL 按当前位置抽帧，直链/HLS 由
/// 框架内建支持；防盗链 headers 随调用透传。与内核完全解耦（不触 IJK
/// 桥接口红线），原生端 = MainActivity 的 com.duoyuan.heying/shot 通道。
abstract final class ShotService {
  static const _channel = MethodChannel('com.duoyuan.heying/shot');

  /// 抽帧：[url] 当前播放直链，[positionMs] 当前播放位置，[headers] 播放
  /// 头（Referer/UA 等，防盗链源必需）。成功返回已解码 ui.Image（调用方
  /// 负责 dispose）；失败返回 null（原因已 toast）。
  static Future<ui.Image?> captureAt(
    String url,
    int positionMs,
    Map<String, String> headers,
  ) async {
    if (url.isEmpty) return null;
    final List<dynamic>? raw;
    try {
      raw = await _channel.invokeMethod<List<dynamic>>('captureFrame', {
        'url': url,
        'positionMs': positionMs.clamp(0, 1 << 30),
        'headers': headers,
      });
    } on PlatformException catch (e) {
      // 原生失败（网络/格式不支持/HLS 抽帧超时）：静默 null，上层统一
      // 「截图失败」toast；debugPrint 供真机取证（稳定后可删）
      debugPrint('[SHOT] captureFrame fail: ${e.code} ${e.message} url=$url');
      return null;
    }
    if (raw == null || raw.isEmpty) return null;
    final data = Uint8List.fromList(raw.cast<int>());
    final completer = Completer<ui.Image>();
    ui.decodeImageFromList(data, completer.complete);
    return completer.future;
  }
}
