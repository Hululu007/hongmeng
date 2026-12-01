import 'package:flutter/services.dart';

/// PDF 渲染桥 Dart 封装（TEXT-PREVIEW-ACTION-DESIGN §五）：
/// Android PdfRenderer 按页渲 PNG；实例随预览页生命周期 open/close。
abstract final class PdfBridge {
  static const _ch = MethodChannel('dsplayer/pdf');

  /// 打开 PDF 文件 → 总页数；失败抛 PlatformException
  static Future<int> open(String path) async {
    return await _ch.invokeMethod<int>('open', {'path': path}) ?? 0;
  }

  /// 渲染第 [index] 页（0 起）→ PNG bytes；[scale] 为点阵→像素倍率
  /// （由视口宽 / 页宽算出，原生侧另有 4096 上限硬闸）
  static Future<Uint8List> render(int index, double scale) async {
    final data = await _ch
        .invokeMethod<Uint8List>('render', {'index': index, 'scale': scale});
    return data ?? Uint8List(0);
  }

  /// 关闭当前文档（释放 fd/渲染器）；未打开时调用安全（幂等）
  static Future<void> close() => _ch.invokeMethod('close');
}
