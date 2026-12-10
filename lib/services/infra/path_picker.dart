import 'dart:io' show Platform;

import 'package:collection/collection.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';

/// 系统文件/目录选择统一通道（2026-10-03 收敛：此前「调 SAF 通道 → URI 解码
/// 物理路径 → 失败引导」在四处调用方各写一遍，钉标准 DocumentsUI 的厂商
/// 兼容修复也只覆盖单入口）。调用方一行拿物理路径；取消/解析失败返回 null
/// （解析失败已统一 toast 引导，用户取消静默）。
///
/// 平台分流：Android 走 SAF——原生 [PathPickerBridge]（`com.duoyuan.heying/
/// path_picker`，独立于 py 插件通道）钉 `com.android.documentsui`（2026-10-03
/// vivo 实锤：隐式 ACTION_OPEN_DOCUMENT 被厂商文件管理接管，返回私有
/// provider URI）+ chooser 面板兜底 + 物理路径三级解析；桌面走 file_picker
/// 系统对话框。
///
/// 语义边界：只用于「要物理路径」的场景（路径回填/后续直读）。只要文件
/// 内容的导入场景继续用 file_picker 的 pickFiles（返回 cache 拷贝路径，
/// 内容导入语义正好正确，换 SAF 反而要自建内容读取通道）。
abstract final class PathPicker {
  PathPicker._();

  static const _channel = MethodChannel('com.duoyuan.heying/path_picker');

  /// 选目录，返回物理路径；null=用户取消或解析失败（已 toast）。
  /// Android 上走 OPEN_DOCUMENT_TREE，带持久化读写授权副作用
  /// （Android 11+ tree grant 放行 FUSE 直接路径，对调用方无害）。
  static Future<String?> pickDirectory() {
    if (!Platform.isAndroid) return FilePicker.getDirectoryPath();
    return _decode(_invoke('openTreePicker', 'openTreePicker'));
  }

  /// 选文件，返回物理路径；null=用户取消或解析失败（已 toast）。
  /// Android 上为一次性 SAF 选择，不占持久化授权槽位。
  static Future<String?> pickFile() async {
    if (!Platform.isAndroid) {
      final res = await FilePicker.pickFiles();
      return res.singleOrNull?.path;
    }
    return _decode(_invoke('openDocumentPicker', 'openDocumentPicker'));
  }

  /// 调原生通道（channel 异常不静默吞，打日志便于厂商问题定位）
  static Future<String?> _invoke(String method, String tag) async {
    try {
      return await _channel.invokeMethod<String>(method);
    } catch (e) {
      debugPrint('[PathPicker] $tag channel error: $e');
      return null;
    }
  }

  static Future<String?> _decode(Future<String?> uriFuture) async {
    final uri = await uriFuture;
    debugPrint('[PathPicker] uri=$uri');
    if (uri == null) return null; // 用户取消：静默
    // file:// 形态 = 原生端对厂商私有 provider URI 的物理路径兜底（resolvePhysicalPath）
    final phys = uri.startsWith('file://')
        ? Uri.parse(uri).toFilePath()
        : decodeSafPath(uri);
    debugPrint('[PathPicker] phys=$phys');
    if (phys == null) {
      SmartDialog.showToast('请在选择器中从「内部存储」进入再选（当前选择解析不出本地路径）');
    }
    return phys;
  }
}

/// SAF URI → 物理路径解码（原 binary_plugin/service_model.dart，随通道收敛
/// 一并搬入）：sdcard 文件/目录的 externalstorage URI 本身编码物理路径
/// （`primary:<相对路径>`，%2F = /），纯字符串解码零原生查询。仅支持
/// com.android.externalstorage.documents 的 tree/document 形态；「最近文件」
/// 等其他 provider 或非主存储（home: 等）返回 null——由 [_decode] 统一
/// toast 引导改从「内部存储」进入。
String? decodeSafPath(String uri) {
  const marker = 'com.android.externalstorage.documents/';
  final i = uri.indexOf(marker);
  if (i < 0) return null;
  final rest = uri.substring(i + marker.length);
  final seg = rest.startsWith('tree/')
      ? rest.substring(5)
      : rest.startsWith('document/')
          ? rest.substring(9)
          : null;
  if (seg == null) return null;
  final String decoded;
  try {
    decoded = Uri.decodeComponent(seg);
  } on FormatException {
    return null;
  }
  const prefix = 'primary:';
  if (!decoded.startsWith(prefix)) return null;
  return '/storage/emulated/0/${decoded.substring(prefix.length)}';
}
