/// 首页浏览器：下载记录模型与显示格式化（L0）。
///
/// v1 不做应用内下载管理页（设计稿 §8.3），记录只用于菜单计数与后续
/// 管理页扩展点；真正的下载进度在系统通知栏。
library;

import 'package:ds_player/services/browser/browser_limits.dart';

/// 一条已提交给系统的下载
class BrowserDownloadRecord {
  const BrowserDownloadRecord({
    required this.url,
    required this.fileName,
    required this.createdAt,
  });

  final String url;
  final String fileName;
  final DateTime createdAt;

  Map<String, dynamic> toMap() => {
        'url': url,
        'fileName': fileName,
        'createdAt': createdAt.millisecondsSinceEpoch,
      };

  static BrowserDownloadRecord? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final url = raw['url']?.toString().trim() ?? '';
    if (url.isEmpty) return null;
    final ms = raw['createdAt'];
    final at = ms is int
        ? DateTime.fromMillisecondsSinceEpoch(ms)
        : DateTime.tryParse(ms?.toString() ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0);
    return BrowserDownloadRecord(
      url: url,
      fileName: raw['fileName']?.toString() ?? '',
      createdAt: at,
    );
  }
}

/// 记录一次下载（新记录置顶，上限淘汰最旧）
List<BrowserDownloadRecord> recordBrowserDownload(
  List<BrowserDownloadRecord> records, {
  required String url,
  required String fileName,
  DateTime? now,
  int limit = BrowserLimits.downloads,
}) {
  final target = url.trim();
  if (target.isEmpty) return records;
  return BrowserLimits.trimTo([
    BrowserDownloadRecord(
      url: target,
      fileName: fileName,
      createdAt: now ?? DateTime.now(),
    ),
    ...records,
  ], limit);
}

/// 文件大小文案（contentLength <= 0 = 服务端未给）
String formatBrowserBytes(int bytes) {
  if (bytes <= 0) return '未知大小';
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
  final gb = mb / 1024;
  return '${gb.toStringAsFixed(2)} GB';
}

/// 从 Content-Disposition 取文件名（`filename*=UTF-8''x` / `filename="x"`）
String? fileNameFromContentDisposition(String? header) {
  final h = (header ?? '').trim();
  if (h.isEmpty) return null;
  // RFC 5987：filename*=UTF-8''%E4%B8%AD%E6%96%87.pdf
  final star = RegExp(r"filename\*\s*=\s*[^']*''([^;]+)", caseSensitive: false)
      .firstMatch(h);
  if (star != null) {
    final decoded = Uri.decodeComponent(star.group(1)!.trim());
    if (decoded.isNotEmpty) return decoded;
  }
  final plain =
      RegExp(r'filename\s*=\s*"?([^";]+)"?', caseSensitive: false).firstMatch(h);
  final name = plain?.group(1)?.trim();
  return (name == null || name.isEmpty) ? null : name;
}

/// 下载文件名回落：建议名 → Content-Disposition → URL 末段 → `download`
String browserDownloadFileName({
  String? suggested,
  String? contentDisposition,
  required String url,
}) {
  final s = (suggested ?? '').trim();
  if (s.isNotEmpty) return sanitizeBrowserFileName(s);
  final d = fileNameFromContentDisposition(contentDisposition);
  if (d != null && d.trim().isNotEmpty) return sanitizeBrowserFileName(d);
  final uri = Uri.tryParse(url);
  if (uri != null && uri.pathSegments.isNotEmpty) {
    final last = Uri.decodeComponent(uri.pathSegments.last).trim();
    if (last.isNotEmpty) return sanitizeBrowserFileName(last);
  }
  return 'download';
}

/// 去掉路径分隔符与控制字符（DownloadManager 的文件名限制）
String sanitizeBrowserFileName(String name) {
  final cleaned = name
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  // 全点文件名（'.'/'..'）会被 File(dir, name) 解析成当前/父目录——
  // 恶意 Content-Disposition 可借此逃出下载目录，一律兜底
  if (cleaned.isEmpty || RegExp(r'^\.+$').hasMatch(cleaned)) {
    return 'download';
  }
  return cleaned.length <= 120 ? cleaned : cleaned.substring(0, 120);
}
