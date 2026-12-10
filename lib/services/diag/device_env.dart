import 'dart:io' show Platform;

import 'package:flutter/services.dart' show MethodChannel;

/// 设备环境桥（docs/player/HARMONY-DIAG-DESIGN.md §4.2）：Android 经
/// `com.duoyuan.heying/device_info` MethodChannel 读 `android.os.Build`；
/// 桌面端不注册通道，字段统一 `unknown`——诊断报告在桌面自测必须能
/// 正常生成，任何失败都不许抛错阻塞（逐字段兜底 + 整体 try-catch）。
abstract final class DeviceEnv {
  static const _channel = MethodChannel('com.duoyuan.heying/device_info');

  static Map<String, String>? _cache;

  /// Build 只读信息，进程内缓存一次
  static Future<Map<String, String>> fetch() async {
    final cached = _cache;
    if (cached != null) return cached;
    final m = <String, String>{
      'manufacturer': 'unknown',
      'model': 'unknown',
      'display': 'unknown',
      'release': 'unknown',
      'sdkInt': 'unknown',
      'abi': 'unknown',
    };
    if (Platform.isAndroid) {
      try {
        final r = await _channel.invokeMethod<Map>('getDeviceInfo');
        if (r != null) {
          r.forEach((k, v) {
            if (k is String && v != null) m[k] = '$v';
          });
        }
      } catch (_) {
        // 通道异常（深度定制 ROM/引擎未就绪）：保持 unknown，不阻塞主流程
      }
    }
    return _cache = m;
  }

  /// 鸿蒙启发式识别（§4.2）：只作报告判读参考，不作任何逻辑分支
  static String harmonyHint(Map<String, String> env) {
    final display = env['display'] ?? '';
    final maker = env['manufacturer'] ?? '';
    final hay = '$display $maker'.toLowerCase();
    if (hay.contains('harmonyos')) return 'HarmonyOS(字样命中)';
    if (hay.contains('magic')) return 'MagicOS(荣耀，或为鸿蒙兼容层)';
    if (maker.toUpperCase().contains('HUAWEI')) return 'HUAWEI(疑似鸿蒙)';
    if (maker.toUpperCase().contains('HONOR')) return 'HONOR(疑似 MagicOS)';
    return '未见鸿蒙特征';
  }
}
