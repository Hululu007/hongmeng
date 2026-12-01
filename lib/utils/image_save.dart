import 'dart:io';
import 'dart:typed_data' show Uint8List;

import 'package:file_picker/file_picker.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';

/// 字节流保存为图片文件（De-GPL B3，2026-10-19 自研重写——行为与
/// 早期实现一致：系统「另存为」对话框选路径，
/// 取消静默、成功 toast）。
///
/// 消费点：播放器截图预览弹窗保存（PlayerKernel._saveScreenshot）。
Future<void> saveImageBytes({
  required Uint8List bytes,
  required String fileName,
  String ext = 'png',
}) async {
  // 只为取保存路径：file_picker 的 bytes 参数传空表，实际写入由本函数做
  final savePath = await FilePicker.saveFile(
    type: FileType.image,
    fileName: '$fileName.$ext',
    bytes: Uint8List(0),
  );
  if (savePath == null) {
    SmartDialog.showToast('取消保存');
    return;
  }
  await File(savePath.toFilePath()).writeAsBytes(bytes, flush: true);
  SmartDialog.showToast('已保存 $fileName.$ext');
}
