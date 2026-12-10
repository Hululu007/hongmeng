import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter/services.dart' show MethodChannel;

import 'package:ds_player/utils/platform_utils.dart';

/// IDM+（1DM+）下载调起（docs/plugin/BATCH-20260917-DESIGN.md §一）：
/// ACTION_VIEW 直指 UrlHandlerDownloader 组件 + extra_filename/防盗链
/// 头注入（2026-10-10 反编译 v18.2 实锤协议，真机验证生效）；组件缺失
/// （免费版/旧版）回落 ACTION_SEND text/plain 定向分享（文件名不可控），
/// 未装任何候选包返回 false 由调用方回落系统分享面板。
abstract final class IdmDownloader {
  static const MethodChannel _channel =
      MethodChannel('com.duoyuan.heying/kernel_plugin');

  /// IDM+ 系下载器候选包名（按优先级：付费版在前）
  static const List<String> _candidates = [
    'idm.internet.download.manager.plus',
    'idm.internet.download.manager',
  ];

  /// 尝试调起 IDM+ 下载。filename 规范保存名（如「片名_第01集.mp4」，
  /// 1DM+ 自动拆扩展名）；headers 注入 Referer/UA/Cookie 治防盗链 403。
  /// 返回 true = 已拉起；false = 未装候选下载器。
  static Future<bool> download(String url, Map<String, String> headers,
      {String? filename}) async {
    if (!PlatformUtils.isAndroid) return false;
    for (final pkg in _candidates) {
      if (!await _installed(pkg)) continue;
      try {
        await _channel.invokeMethod('downloadViaIdm', {
          'package': pkg,
          'url': url,
          'filename': filename,
          'headers': headers,
        });
        return true;
      } catch (e) {
        if (kDebugMode) debugPrint('[idm] downloadViaIdm($pkg) failed: $e');
      }
    }
    return false;
  }

  /// 批量调起 IDM+ 下载（整剧逐集）：urls/filenames 一一对应，走
  /// url_list + url_list.filename（1DM+ 协议批量形态）；headers 对整批
  /// 生效。返回 true = 已拉起；false = 未装候选下载器/列表为空。
  static Future<bool> downloadBatch(
    List<String> urls,
    List<String> filenames,
    Map<String, String> headers,
  ) async {
    if (!PlatformUtils.isAndroid || urls.isEmpty) return false;
    for (final pkg in _candidates) {
      if (!await _installed(pkg)) continue;
      try {
        await _channel.invokeMethod('downloadViaIdmBatch', {
          'package': pkg,
          'urls': urls,
          'filenames': filenames,
          'headers': headers,
        });
        return true;
      } catch (e) {
        if (kDebugMode) debugPrint('[idm] downloadViaIdmBatch($pkg) failed: $e');
      }
    }
    return false;
  }

  /// IDM+ 保存文件名构造：`片名_集名.扩展名`——集名含片名（如「片名第01集」）
  /// 先剥片名段防叠加，剥空/集名空（单集源常见）只留片名；扩展名取直链
  /// 路径末段（query 前），无后缀兜底 .mp4；替换文件系统非法字符、空白
  /// 统一为下划线。vodName 空返回 null（走 IDM 默认名）
  static String? buildFilename({
    required String vodName,
    String epName = '',
    required String url,
  }) {
    final name = vodName.trim();
    if (name.isEmpty) return null;
    var ep = epName.trim();
    if (ep.contains(name)) {
      ep = ep
          .replaceAll(name, '')
          .replaceAll(RegExp(r'^[\s\-_.·]+|[\s\-_.·]+$'), '');
    }
    final base = ep.isEmpty ? name : '${name}_$ep';
    final cleaned = base
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), ' ')
        .replaceAll(RegExp(r'\s+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    if (cleaned.isEmpty) return null;
    final path = url.split('?').first;
    final m = RegExp(r'\.([a-zA-Z0-9]{1,5})$').firstMatch(path);
    var ext = m?.group(1)?.toLowerCase() ?? 'mp4';
    if (ext == 'm3u8') ext = 'mp4'; // 1DM+ 下载 m3u8 自动合成 mp4
    return '$cleaned.$ext';
  }

  static Future<bool> _installed(String pkg) async {
    try {
      final res = await _channel
          .invokeMethod<Object>('isPackageInstalled', {'package': pkg});
      return res is Map && res['installed'] == true;
    } catch (_) {
      return false;
    }
  }
}
