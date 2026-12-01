import 'dart:io' show File;

import 'package:ds_player/common/t4_image.dart' show t4AssetKey;
import 'package:ds_player/models/common/custom_tab.dart';
import 'package:ds_player/models/common/custom_tab_icon_pool.dart';
import 'package:material_ui/material_ui.dart';

/// 自定义标签页预设图标 key → IconData 单点映射表（docs/ui/CUSTOM-NAV-TAB-
/// DESIGN.md §六）：编辑弹层横滑预设集、底栏/Rail 的 emoji 兜底共用，勿散写。
const Map<String, IconData> customTabIconPresets = {
  'book': Icons.menu_book_outlined, // 小说
  'music_note': Icons.music_note_outlined, // 音乐
  'headphones': Icons.headphones_outlined, // 听书
  'image': Icons.image_outlined, // 漫画
  'movie': Icons.movie_outlined, // 短剧
  'animation': Icons.animation_outlined, // 动漫
  'live_tv': Icons.live_tv_outlined, // 电视
  'star': Icons.star_outline, // 星
  'heart': Icons.favorite_outline, // 心
  'collection': Icons.video_library_outlined, // 收藏夹
  'play': Icons.play_circle_outline, // 播放
  'folder': Icons.folder_outlined, // 文件夹
};

/// 预设集的展示顺序（编辑弹层横滑行序）
const List<String> customTabIconKeys = [
  'book',
  'music_note',
  'headphones',
  'image',
  'movie',
  'animation',
  'live_tv',
  'star',
  'heart',
  'collection',
  'play',
  'folder',
];

/// emoji 快捷行（编辑弹层；自定义输入框另配）
const List<String> customTabEmojiPresets = [
  '📚', '🎵', '🎧', '🖼', '🎬', '📺', '⭐', '🚀',
];

/// 配置的兜底图标：预设表优先（编辑弹层横滑行），再查「更多」选择器池，
/// 未知 key 退化 play
IconData customTabIconOf(CustomTabConfig cfg) =>
    customTabIconPresets[cfg.iconKey] ??
    customTabIconPool[cfg.iconKey] ??
    Icons.play_circle_outline;

/// 配置是否声明了图片图标（file:// 或 assets:// 前缀）
bool customTabHasImagePath(CustomTabConfig cfg) {
  final p = cfg.iconPath;
  return p != null &&
      p.isNotEmpty &&
      (p.startsWith('file://') || p.startsWith('assets://'));
}

/// 配置图标统一 Widget（三态：图片路径 > emoji > 预设 IconData）——
/// 底栏/管理卡/编辑弹层共用；Rail record 装 IconData 仍走 [customTabIconOf]
/// 退化（图片/emoji tab 的 Rail 图标列显示预设近似图标）
Widget customTabIconWidget(CustomTabConfig cfg, {double size = 24}) {
  final path = cfg.iconPath;
  if (path != null && path.isNotEmpty) {
    final asset = t4AssetKey(path);
    if (asset != null) {
      return Image(
        image: AssetImage(asset),
        width: size,
        height: size,
        errorBuilder: (_, _, _) => Icon(customTabIconOf(cfg), size: size),
      );
    }
    if (path.startsWith('file://')) {
      return Image(
        image: FileImage(File(path.substring('file://'.length))),
        width: size,
        height: size,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => Icon(customTabIconOf(cfg), size: size),
      );
    }
  }
  final emoji = cfg.emoji;
  if (emoji != null && emoji.isNotEmpty) {
    return Text(emoji, style: TextStyle(fontSize: size * 0.92));
  }
  return Icon(customTabIconOf(cfg), size: size);
}

/// 首个选中类别 → 建议图标 key（编辑弹层自动预选；未命中 play。
/// 纯锦上添花，用户可覆盖——不穷举红线的允许域）
String defaultIconKeyForCategory(String category) => switch (category) {
      '小说' => 'book',
      '音乐' => 'music_note',
      '漫画' || '图片' => 'image',
      '短剧' => 'movie',
      '听书' => 'headphones',
      _ => 'play',
    };
