import 'dart:convert';
import 'dart:typed_data';

import 'package:charset/charset.dart' as charset;
import 'package:ds_player/utils/local_path.dart';

/// 文本文件加载纯函数（TEXT-PREVIEW-ACTION-DESIGN §3.3/§3.4）：
/// 编码探测链 + 大文件截断 + 动作 url 的 file:// 路径解析。
/// 纯函数无 Flutter 依赖，单测直跑。

/// text 预览截断阈值（2MB）；markdown 全量渲染更重（1MB）
const int kTextPreviewMaxBytes = 2 * 1024 * 1024;
const int kMarkdownMaxBytes = 1 * 1024 * 1024;

/// 动作 url（`file://<绝对路径>`）→ 文件路径；非 file:// 返回 null。
/// file:///storage/... 三斜杠形态：剥 `file://` 后保留 `/storage/...`。
/// 解码容错（真机实锤）：真实文件名常含裸 `%`（如「50%off.pdf」），
/// Uri.decodeComponent 对非法 percent 编码抛 FormatException——解码失败
/// 回退原串原样使用；`%XX` 恰好可解码的罕见名（如 a%50b）会被误解码，
/// 极罕见且报错信息可见，不做存在性双向试探。
String? filePathFromActionUrl(String url) {
  final u = url.trim();
  // 裸本地路径自适应：非标准源直给的 sdcard 绝对路径原样即路径
  if (!u.startsWith('file://')) return isLocalBarePath(u) ? u : null;
  var path = u.substring('file://'.length);
  // file://localhost/path 极形态容错：剥 host 段（本机文件 host 恒空/localhost）
  if (path.startsWith('localhost/')) path = path.substring('localhost'.length);
  if (path.isEmpty) return null;
  try {
    return Uri.decodeComponent(path);
  } catch (_) {
    // ArgumentError（"Invalid URL encoding"/"Illegal percent encoding"），
    // 非 FormatException——真机 50%off.pdf 实锤
    return path;
  }
}

/// bytes → 文本（截断到 [maxBytes]）。探测链：UTF-8 strict →
/// GBK（charset 包 codec，覆盖 GB2312/GBK 常用字）→ latin1 永不失败兜底。
/// [total] = 原始文件字节数：调用侧常做区间读（只取前 maxBytes），此时
/// bytes.length 恒 ≤ maxBytes，截断判定必须按 total。
TextDecodeResult decodeTextBytes(
  Uint8List bytes, {
  int maxBytes = kTextPreviewMaxBytes,
  int? total,
}) {
  final full = total ?? bytes.length;
  final truncated = full > maxBytes;
  final data = truncated ? Uint8List.sublistView(bytes, 0, maxBytes) : bytes;
  String text;
  try {
    text = utf8.decode(data, allowMalformed: false);
  } catch (_) {
    try {
      text = charset.gbk.decode(data);
    } catch (_) {
      // GBK 解码极少失败（未映射字节序列），latin1 恒成功保底不白屏
      text = latin1.decode(data);
    }
  }
  return TextDecodeResult(
      text: text, truncated: truncated, total: full, maxBytes: maxBytes);
}

class TextDecodeResult {
  final String text;
  final bool truncated;
  final int total;
  final int maxBytes;

  const TextDecodeResult({
    required this.text,
    required this.truncated,
    required this.total,
    this.maxBytes = kTextPreviewMaxBytes,
  });

  /// 截断提示（未截断返回 null）
  String? get truncationHint {
    if (!truncated) return null;
    final mb = (total / (1024 * 1024)).toStringAsFixed(1);
    return '文件过大已截断（仅显示前 ${maxBytes ~/ (1024 * 1024)}MB / 共 $mb MB）';
  }
}
