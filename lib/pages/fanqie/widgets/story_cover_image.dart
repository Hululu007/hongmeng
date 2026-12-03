import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../../../services/media/image_cache.dart';

/// 番茄簇封面专用字节源 Provider（2026-12-03 四区封面全缺定根修复）。
///
/// 首页四 tab（短剧/小说/漫画/听书）封面在真机全灭，逐层排除后定根
/// 在加载栈：旧栈 `cached_network_image_ce` 的文件服务在 Android 上
/// 走 dart:io，而字节 CDN（fqnovelpic/byteimg）按 TLS 指纹风控
/// dart:io——同机同网下走 [T4ImageCache] 原生下载通道的 DS 站点/
/// 演员库封面无恙，唯独番茄簇同挂。本 Provider 把字节源换成
/// [T4ImageCache.fetch]（内存 LRU→磁盘→Android 原生下载通道，桌面
/// dio），与全 App 其它封面同路；CE 缓存管理器与 dart:io 两个变量
/// 同时消除。
///
/// URL 由调用方经 `ApiClient.absoluteUrl` 后**原样直传**：不经
/// T4Image 组件的蜘蛛尾缀解析（parseT4PicUrl）——番茄封面是带签名
/// 的官方 CDN 直址，尾缀解析会改写/截断签名地址（2026-12-02 教训）。
/// 请求头传空表：官方直址无防盗链头约定（实拉裸连 200 已证）。
class StoryCoverImage extends ImageProvider<StoryCoverImage> {
  const StoryCoverImage(this.url, {this.scale = 1.0, this.targetWidth});

  /// 已 absoluteUrl 的完整封面地址（键的一部分：同址同解码宽共享缓存）。
  final String url;

  final double scale;

  /// 解码目标宽（物理像素）：封面原图普遍 ≥1080px，列表全尺寸解码
  /// 是滑动卡顿与内存峰值的来源，沿用旧栈 memCacheWidth 的限宽口径。
  final int? targetWidth;

  @override
  Future<StoryCoverImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<StoryCoverImage>(this);

  @override
  ImageStreamCompleter loadImage(
    StoryCoverImage key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(key, decode),
      scale: key.scale,
      debugLabel: key.url,
    );
  }

  Future<ui.Codec> _loadAsync(
    StoryCoverImage key,
    ImageDecoderCallback decode,
  ) async {
    // fetch 契约：失败一律 null 不抛。null/空字节转成解码错误上报，
    // 由 Image 侧 errorBuilder 落占位、StoryCover 的退避重试接管。
    final bytes = await T4ImageCache.fetch(key.url, const <String, String>{});
    if (bytes == null || bytes.isEmpty) {
      throw StateError('封面字节为空（T4ImageCache.fetch 返回空）');
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final targetWidth = key.targetWidth;
    return decode(
      buffer,
      getTargetSize: targetWidth == null
          ? null
          : (int intrinsicWidth, int intrinsicHeight) =>
                ui.TargetImageSize(width: targetWidth),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is StoryCoverImage &&
          other.url == url &&
          other.scale == scale &&
          other.targetWidth == targetWidth;

  @override
  int get hashCode => Object.hash(url, scale, targetWidth);

  @override
  String toString() =>
      '${objectRuntimeType(this, 'StoryCoverImage')}("$url", scale: $scale, '
      'targetWidth: $targetWidth)';
}
