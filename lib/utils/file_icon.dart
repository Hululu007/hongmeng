/// 文件名 → 文件类型图标（docs/t4/FOLDER-DESIGN.md §3.4）。
/// 全表移植 DrPlayer `fileTypeUtils.js` 13 组扩展名映射，iconfont 类名
/// 换 Material 图标；纯函数 + 静态查表（先精确扩展名后按组回落，组序
/// 对齐 DrPlayer：文档→图片→视频→音频→压缩→可执行→代码→设计→CAD→
/// Flash→ISO→BT→云→兜底）
library;

import 'package:flutter/material.dart' show Color, Icons, IconData;

import 'package:ds_player/utils/app_colors.dart';

/// 扩展名（小写）→ 图标：组内逐文件类型的个性图标（word/table/pdf 等）
const Map<String, IconData> _byExt = {
  // 文档
  'doc': Icons.description,
  'docx': Icons.description,
  'xls': Icons.table_chart,
  'xlsx': Icons.table_chart,
  'ppt': Icons.slideshow,
  'pptx': Icons.slideshow,
  'pdf': Icons.picture_as_pdf,
  'txt': Icons.article,
  'rtf': Icons.article,
  'md': Icons.article,
  'csv': Icons.table_chart,
  'tsv': Icons.table_chart,
};

/// 组内扩展名集合（未命中 _byExt 时按组序回落到组图标）
const List<(Set<String>, IconData)> _groups = [
  ({'jpg', 'jpeg', 'png', 'gif', 'bmp', 'svg', 'webp', 'ico'}, Icons.image),
  ({
    'mp4', 'avi', 'mkv', 'mov', 'wmv', 'flv', 'webm', 'm4v', 'rmvb', 'rm'
  }, Icons.movie),
  ({'mp3', 'wav', 'flac', 'aac', 'ogg', 'wma', 'm4a'}, Icons.audiotrack),
  ({'zip', 'rar', '7z', 'tar', 'gz', 'bz2'}, Icons.folder_zip),
  ({
    'exe', 'msi', 'dmg', 'pkg', 'deb', 'rpm', 'apk', 'xapk', 'apks'
  }, Icons.terminal),
  ({
    'html', 'htm', 'css', 'js', 'mjs', 'cjs', 'ts', 'tsx', 'jsx', 'vue',
    'php', 'py', 'java', 'cpp', 'c', 'h', 'hpp', 'cc', 'cs', 'go', 'rs',
    'swift', 'kt', 'kts', 'lua', 'rb', 'pl', 'sh', 'bash', 'bat', 'cmd',
    'ps1', 'vbs', 'sql', 'json', 'xml', 'yaml', 'yml', 'toml', 'ini',
    'cfg', 'conf', 'properties', 'env', 'log'
  }, Icons.code),
  ({'ai', 'psd', 'sketch', 'fig', 'xd'}, Icons.brush),
  ({'dwg', 'dxf', 'step', 'iges'}, Icons.architecture),
  ({'swf', 'fla'}, Icons.flash_on),
  ({'iso', 'img', 'bin'}, Icons.album),
  ({'torrent'}, Icons.rss_feed),
  ({'cloud', 'gdoc', 'gsheet', 'gslides'}, Icons.cloud),
  ({'srt', 'ssa', 'ass', 'lrc', 'vtt'}, Icons.subtitles),
];

/// 无扩展名 / 未识别类型的兜底图标
const IconData kFallbackFileIcon = Icons.insert_drive_file;

/// 按文件名扩展名取文件类型图标（大小写归一，无扩展名走兜底）
IconData fileIcon(String name) {
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return kFallbackFileIcon;
  final ext = name.substring(dot + 1).toLowerCase();
  final hit = _byExt[ext];
  if (hit != null) return hit;
  for (final (exts, icon) in _groups) {
    if (exts.contains(ext)) return icon;
  }
  return kFallbackFileIcon;
}

/// ===== 文件类型色（docs/ui/FOLDER-UI-REDESIGN.md §4.5）=====
/// 功能性恒定色板：视频蓝/音频紫/文档石板/代码青为固定值（AppColors 无对应
/// 令牌）；图片/压缩/应用复用 AppColors 令牌（success/warning/danger，日/夜
/// 双轨由令牌自理）；文件夹色 = AppColors.primary（主题色），由调用方取。
const Color kFileTypeVideo = Color(0xFF4C8DFF);
const Color kFileTypeAudio = Color(0xFF9B6DF3);
const Color kFileTypeDoc = Color(0xFF64748B);
const Color kFileTypeCode = Color(0xFF14B8A6);

/// 与 _groups 同序的类型色（图片/压缩/可执行在函数内取 AppColors 令牌，
/// 令牌是日夜双轨 getter 不能进 const 表）
const List<Color?> _groupConstColors = [
  null, // 图片 → AppColors.success
  kFileTypeVideo,
  kFileTypeAudio,
  null, // 压缩 → AppColors.warning
  null, // 可执行 → AppColors.danger
  kFileTypeCode,
  kFileTypeCode, // 设计
  kFileTypeDoc, // CAD
  kFileTypeCode, // Flash
  kFileTypeDoc, // 镜像
  kFileTypeDoc, // BT
  kFileTypeVideo, // 云
  kFileTypeCode, // 字幕
];

/// _byExt（文档组）与兜底的类型色
const Color _docColor = kFileTypeDoc;
const Color _fallbackColor = kFileTypeDoc;

/// 按文件名扩展名取类型色（与 [fileIcon] 同表驱动；大小写归一）
Color fileIconColor(String name) {
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return _fallbackColor;
  final ext = name.substring(dot + 1).toLowerCase();
  if (_byExt.containsKey(ext)) return _docColor;
  for (var i = 0; i < _groups.length; i++) {
    if (_groups[i].$1.contains(ext)) {
      return _groupConstColors[i] ?? _tokenColorOf(i);
    }
  }
  return _fallbackColor;
}

Color _tokenColorOf(int groupIndex) => switch (groupIndex) {
      0 => AppColors.success, // 图片
      3 => AppColors.warning, // 压缩
      4 => AppColors.danger, // 可执行（apk/exe…）
      _ => _fallbackColor,
    };

/// 类型名（副行展示用；与 [fileIcon] 同表驱动，组名中文）
String fileTypeName(String name) {
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return '文件';
  final ext = name.substring(dot + 1).toLowerCase();
  if (_byExt.containsKey(ext)) return '文档';
  for (var i = 0; i < _groups.length; i++) {
    if (_groups[i].$1.contains(ext)) return _groupNames[i];
  }
  return '文件';
}

const List<String> _groupNames = [
  '图片', '视频', '音频', '压缩包', '应用', '代码', '设计', 'CAD',
  'Flash', '镜像', '种子', '云文档', '字幕',
];
