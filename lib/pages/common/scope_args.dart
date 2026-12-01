import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/source_kind.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

/// 收藏/历史页的「特化 tab 源范围」过滤（docs/ui/CUSTOM-NAV-TAB-DESIGN.md
/// §五）：参数走 Get.arguments（勿改构造破坏 const 路由，红线 R7），两页
/// 解析/过滤/提示条逻辑在此单点，勿在各页复制。
mixin ScopeArgsMixin<T extends StatefulWidget> on State<T> {
  /// 范围源 key（null = 全量现状——既有全部入口不带参行为零变化）
  Set<String>? _scopeKeys;
  String _scopeLabel = '';

  /// 「查看全部」跳转的本页全量路由名（Get.offNamed 替换式——GetX 同名
  /// 路由 toNamed 不更新 arguments，实锤勿改回）
  String get scopeFullRoute;

  bool get scopeFiltered => _scopeKeys != null;
  String get scopeLabel => _scopeLabel;
  int get scopeCount => _scopeKeys?.length ?? 0;

  /// initState 里调用：解析 `{'siteKeys': Set<String>, 'label': String}`
  void parseScopeArgs() {
    final args = Get.arguments;
    if (args is! Map) return;
    final keys = args['siteKeys'];
    final Set<String> set;
    if (keys is Set) {
      set = keys.cast<String>();
    } else if (keys is List) {
      set = keys.map((e) => e.toString()).toSet();
    } else {
      return;
    }
    if (set.isEmpty) return;
    _scopeKeys = set;
    _scopeLabel = args['label']?.toString() ?? '';
  }

  /// 数据层过滤：条目 `site.key` 在范围内才保留（site 缺失/源已删的条目
  /// 过滤模式下不显示）
  List<MapEntry<K, dynamic>> filterByScope<K>(
      List<MapEntry<K, dynamic>> entries) {
    final keys = _scopeKeys;
    if (keys == null) return entries;
    return entries.where((e) {
      final site = e.value['site'];
      return site is Map && keys.contains(site['key']?.toString());
    }).toList();
  }

  /// 命中源的归一化类别是否含小说/漫画（空态引导文案判据——白名单模式
  /// 没有显式类别，按命中源 siteCategoryOf 得出）
  bool get scopeHasNovelOrComic {
    final keys = _scopeKeys;
    if (keys == null) return false;
    return SiteController.to.sites.any((s) =>
        keys.contains(s.key) && const {'小说', '漫画'}.contains(siteCategoryOf(s)));
  }

  /// 「查看全部」（过滤态 → 全量态）。preventDuplicates 必须 false——
  /// offNamed 默认吞同名路由（currentRoute == 本页），点了没反应
  ///（2026-10-03 用户实锤）
  void viewAll() => Get.offNamed(scopeFullRoute, preventDuplicates: false);

  /// 过滤提示条（AppBar.bottom，null = 全量态不占位）。preferredSize 必须
  /// 覆盖内容实际高度（TextButton 最小高 ~40），否则 debug 下溢出画红条
  ///（2026-10-03 用户实锤）
  PreferredSizeWidget? scopeBar(BuildContext context) {
    if (!scopeFiltered) return null;
    final cs = Theme.of(context).colorScheme;
    return PreferredSize(
      preferredSize: const Size.fromHeight(44),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 4, 6),
        child: SizedBox(
          height: 38,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '已按「$_scopeLabel」过滤 · $scopeCount 个源',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: cs.outline),
                ),
              ),
              TextButton(
                onPressed: viewAll,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  textStyle: const TextStyle(fontSize: 12),
                ),
                child: const Text('查看全部'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
