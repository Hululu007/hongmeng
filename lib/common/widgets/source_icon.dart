import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/common/t4_image.dart';
import 'package:material_ui/material_ui.dart';

/// 站源图标：有 logo 用 T4Image（防盗链约定同海报），否则首字母彩色圆。
/// 换源弹层与点播源信息头共用；色板按 key 哈希取色（站点区分用，非设计令牌）。
class SourceIcon extends StatelessWidget {
  const SourceIcon(this.site, {super.key, this.size = 32, this.radius = 8});

  final T4Site site;
  final double size;
  final double radius;

  static const _palette = [
    Color(0xFF3B82F6),
    Color(0xFF22C55E),
    Color(0xFFF59E0B),
    Color(0xFFEF4444),
    Color(0xFF8B5CF6),
    Color(0xFF06B6D4),
    Color(0xFFEC4899),
  ];

  static Color colorOf(String key) {
    var h = 0;
    for (final c in key.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    return _palette[h % _palette.length];
  }

  @override
  Widget build(BuildContext context) {
    if (site.icon.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: T4Image(
          site.icon,
          width: size,
          height: size,
          // 图标极小尺寸：限解码宽度防大 logo 全尺寸解码
          cacheWidth: (size * 3).round(),
        ),
      );
    }
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: colorOf(site.key).withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Text(
        site.name.isEmpty ? '源' : site.name[0],
        style: TextStyle(
          color: Colors.white,
          fontSize: size * 0.44,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}
