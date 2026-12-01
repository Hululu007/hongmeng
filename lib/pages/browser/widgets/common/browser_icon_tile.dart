/// 首页浏览器共用小件（兄弟 widget 不得互引，共用件放 common/）。
library;

import 'package:ds_player/common/density.dart';
import 'package:material_ui/material_ui.dart';

/// 站点/书签/历史/标签卡共用的图标块：有 favicon 用图片，否则首字母块。
///
/// [allowNetworkImage] 默认 false——起始页必须**零网络请求**（设计稿
/// §十三红线），只有已经由 WebView 取过 favicon 的标签面板才传 true。
class BrowserIconTile extends StatelessWidget {
  const BrowserIconTile({
    super.key,
    required this.title,
    this.url = '',
    this.faviconUrl,
    this.size = 32,
    this.allowNetworkImage = false,
    this.highlighted = false,
  });

  final String title;
  final String url;
  final String? faviconUrl;
  final double size;
  final bool allowNetworkImage;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final letter = title.trim().isEmpty ? '?' : title.trim().substring(0, 1);
    final bg = highlighted
        ? cs.primary.withValues(alpha: 0.16)
        : cs.onSurface.withValues(alpha: 0.06);
    final fg = highlighted ? cs.primary : cs.onSurfaceVariant;

    Widget fallback() => Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(Ds.r3),
          ),
          child: Text(
            letter.toUpperCase(),
            style: TextStyle(
              fontSize: size * 0.42,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        );

    final favicon = (faviconUrl ?? '').trim();
    if (!allowNetworkImage || favicon.isEmpty) return fallback();
    return ClipRRect(
      borderRadius: BorderRadius.circular(Ds.r3),
      child: Image.network(
        favicon,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => fallback(),
      ),
    );
  }
}
