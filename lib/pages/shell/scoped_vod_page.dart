import 'package:ds_player/models/common/custom_tab.dart';
import 'package:ds_player/pages/vod/vod_page.dart';
import 'package:material_ui/material_ui.dart';

/// 特化标签页薄壳：包 VodPage 注入 scope（docs/ui/CUSTOM-NAV-TAB-DESIGN.md
/// §三）。存在理由是 LazyIndexedStack 冻结缓存按 runtimeType(+key) 键控——
/// 两个特化 tab 同类型会互撞缓存键，壳自身用 ValueKey(config.id) 区分；
/// 壳内不写任何逻辑，防「新建点播页副本」跑偏。
class ScopedVodPage extends StatelessWidget {
  const ScopedVodPage({super.key, required this.config});

  final CustomTabConfig config;

  @override
  Widget build(BuildContext context) => VodPage(scope: config);
}
