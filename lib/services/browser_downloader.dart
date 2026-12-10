/// 首页浏览器：下载入队（系统 DownloadManager）平台通道。
///
/// 设计稿 §8.3 / 交接单 T5 选型 ①：在 MainActivity 增加
/// `com.duoyuan.heying/download` MethodChannel，走系统 DownloadManager——
/// 通知栏进度/完成后点按打开都是系统原生能力，无需自绘管理页。
/// 非 Android（桌面）调用返回失败，由 UI 提示不支持（桌面冻结条款：
/// 只保证不崩）。
///
/// 位置说明：依赖 flutter/services 的平台通道，不属于纯逻辑，故放在
/// `lib/services/` 根；`lib/services/browser/` 只留纯函数。
library;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

class BrowserDownloadResult {
  const BrowserDownloadResult({required this.ok, required this.message});

  final bool ok;
  final String message;
}

abstract final class BrowserDownloader {
  static const MethodChannel _channel = MethodChannel('com.duoyuan.heying/download');

  /// 交给系统下载。返回失败原因（不抛）。
  static Future<BrowserDownloadResult> enqueue({
    required String url,
    required String fileName,
    String? userAgent,
    String? mimeType,
    String? contentDisposition,
    String? title,
  }) async {
    if (kIsWeb) {
      return const BrowserDownloadResult(ok: false, message: '当前平台不支持下载');
    }
    try {
      final result = await _channel.invokeMethod<String>('enqueue', {
        'url': url,
        'fileName': fileName,
        'userAgent': userAgent,
        'mimeType': mimeType,
        'contentDisposition': contentDisposition,
        'title': title,
      });
      return BrowserDownloadResult(ok: true, message: result ?? '已加入下载');
    } on MissingPluginException {
      // 桌面/未实现通道：明确回执，不静默失败
      return const BrowserDownloadResult(ok: false, message: '当前平台不支持系统下载');
    } on PlatformException catch (e) {
      return BrowserDownloadResult(ok: false, message: e.message ?? '下载失败');
    } catch (e) {
      return BrowserDownloadResult(ok: false, message: '下载失败：$e');
    }
  }
}
