import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;

/// Windows 系统运行时探测（PC-PLUGIN-DESIGN §4.5）：在 PATH 目录中找
/// node.exe / php.exe / python.exe。结果按 (name → 绝对路径) 缓存会话期；
/// 运行时槽位卡「系统运行时」态与服务表单「使用系统运行时」消费。
///
/// 实现即「遍历 PATH 环境变量目录 + File.existsSync」，不 spawn `where`
///（免子进程与编码坑）。**必须排除 WindowsApps 存根**：
/// `...\WindowsApps\python*.exe` 是 Microsoft Store 别名（0 字节存根，
/// 执行只会拉起商店页面）——命中该目录直接跳过，否则探测「成功」但服务
/// 永远起不来。
///
/// 探测本身不产生安装态（installed 仍以 binary 扫描为准），只影响可用性
/// 展示与配置引导。
abstract final class SystemRuntimeProbe {
  /// 会话期缓存（name → 绝对路径；null 值 = 探测过未命中，避免重复扫 PATH）
  static final Map<String, String?> _cache = {};

  /// WindowsApps 存根目录判定（纯函数可测）：Microsoft Store 应用执行
  /// 别名目录（python*.exe 0 字节存根，执行只拉商店页面）
  @visibleForTesting
  static bool isWindowsAppsDir(String dir) => dir
      .replaceAll('/', '\\')
      .toLowerCase()
      .split('\\')
      .contains('windowsapps');

  /// 探测的可执行名候选（按运行时 id）。node/php 单名；python 兼容
  /// python.exe 与 python3.exe（官方安装器两者都落，python3 常见于自定义装法）
  @visibleForTesting
  static List<String> exeNamesOf(String id) => switch (id) {
        'nodejs' => ['node.exe'],
        'php' => ['php.exe'],
        'python' => ['python.exe', 'python3.exe'],
        _ => ['$id.exe'],
      };

  /// 探测系统已安装运行时的绝对路径；未命中返回 null。
  /// [force] = true 忽略会话缓存重扫（服务表单手动刷新场景）。
  static String? probe(String id, {bool force = false}) {
    if (!Platform.isWindows) return null;
    if (!force && _cache.containsKey(id)) return _cache[id];
    String? hit;
    try {
      final pathEnv = Platform.environment['PATH'] ?? '';
      for (final dir in pathEnv.split(';')) {
        final d = dir.trim();
        if (d.isEmpty) continue;
        // WindowsApps 存根排除（不区分大小写与分隔符形态）
        if (isWindowsAppsDir(d)) continue;
        for (final exe in exeNamesOf(id)) {
          final p = '$d\\$exe';
          try {
            if (File(p).existsSync()) {
              hit = p;
              break;
            }
          } catch (_) {}
        }
        if (hit != null) break;
      }
    } catch (e) {
      debugPrint('[sysrt] probe $id failed: $e');
    }
    _cache[id] = hit;
    return hit;
  }

  /// 全部运行时 id 的一次性快照（槽位卡渲染用）。
  static Map<String, String?> probeAll(List<String> ids) =>
      {for (final id in ids) id: probe(id)};

  /// 清缓存（PATH 变化/手动刷新场景；会话期通常无需调用）
  static void invalidate() => _cache.clear();
}
