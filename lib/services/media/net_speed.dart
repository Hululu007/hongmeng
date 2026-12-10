import 'dart:async';

import 'package:ds_player/plugin/mpv_kernel/mpv_kernel.dart'
    show MpvKernel;
import 'package:ds_player/utils/platform_utils.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:get/get.dart';

/// 播放实时网速（信息浮层显示，docs/player/CONTROL-BAR-UNIFY-DESIGN.md §5）：
/// Android 经 TrafficStats 按 uid 统计接收字节每秒差分；桌面（MPV）1s 轮询
/// media_kit/mpv 的 `cache-speed` 属性并入同一出口，读取失败保持空串静默。
abstract final class NetSpeedMonitor {
  static const _channel = MethodChannel('com.duoyuan.heying/kernel_plugin');
  static Timer? _timer;
  static int _lastBytes = -1;
  static DateTime _lastAt = DateTime.now();

  /// 形如「2.5 MB/s」，空 = 不显示
  static final speed = ''.obs;

  static void start() {
    if (_timer != null) return;
    _tick(null);
    _timer = Timer.periodic(const Duration(seconds: 1), _tick);
  }

  static void stop() {
    _timer?.cancel();
    _timer = null;
    _lastBytes = -1;
    speed.value = '';
  }

  static Future<void> _tick(Timer? _) async {
    try {
      if (PlatformUtils.isDesktop) {
        speed.value = await _mpvCacheSpeed();
        return;
      }
      final now = await _channel.invokeMethod<int>('netRxBytes');
      if (now == null) return;
      final prev = _lastBytes;
      final prevAt = _lastAt;
      _lastBytes = now;
      _lastAt = DateTime.now();
      if (prev < 0) return;
      final seconds = _lastAt.difference(prevAt).inMilliseconds / 1000;
      if (seconds <= 0) return;
      final bytesPerSec = ((now - prev) / seconds).round();
      if (bytesPerSec < 0) return;
      speed.value = _format(bytesPerSec);
    } catch (_) {
      // 桌面端无实现/内核未就绪：保持空串，静默
    }
  }

  /// 桌面 MPV：读 cache-speed（当前播放器实例不在播放/不存在时为空）
  static Future<String> _mpvCacheSpeed() async {
    final kernel = MpvKernel.instance;
    final player = kernel?.mpvPlayer;
    if (player == null) return '';
    try {
      // fork 的 Player 即 NativePlayer（typedef Player = NativePlayer）
      final v = player.getProperty('cache-speed');
      final bytes = double.tryParse(v)?.round() ?? 0;
      if (bytes <= 0) return '';
      return _format(bytes);
    } catch (_) {
      return '';
    }
  }

  static String _format(int bytesPerSec) => bytesPerSec >= 1024 * 1024
      ? '${(bytesPerSec / 1024 / 1024).toStringAsFixed(1)} MB/s'
      : '${(bytesPerSec / 1024).toStringAsFixed(0)} KB/s';
}
