/// 全局动作（docs/GLOBAL-ACTION-DESIGN 原型 §四/§五）：
/// 壳子内置动作注册表 + 全局动作聚合/过滤纯逻辑。
/// 源声明动作经 [aggregateGlobalActions] 汇入，执行复用站源动作管线
/// （openActionEntry → ActionPage），本文件不持有任何网络/UI 渲染职责。
library;

import 'package:ds_player/models/t4/action_config.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/media/image_cache.dart';
import 'package:flutter/material.dart' show BuildContext, IconData, Icons;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';

/// 壳子内置动作：本地直接执行，不依赖任何源、不回传
abstract class BuiltInAction {
  String get id;
  String get name;
  String get description;
  IconData get icon;
  Future<void> run(BuildContext context);
}

/// 清理图片缓存（T4ImageCache 磁盘目录 + 内存表；文件缓存重建目录）
class ClearCacheAction implements BuiltInAction {
  const ClearCacheAction();

  @override
  String get id => 'clear_cache';
  @override
  String get name => '清理缓存';
  @override
  String get description => '图片磁盘缓存与内存表';
  @override
  IconData get icon => Icons.cleaning_services_outlined;

  @override
  Future<void> run(BuildContext context) async {
    try {
      final before = await T4ImageCache.totalSize();
      await T4ImageCache.clear();
      final mb = (before / 1024 / 1024).toStringAsFixed(1);
      SmartDialog.showToast(mb == '0.0' ? '缓存已清理' : '已清理 ${mb}MB 缓存');
    } catch (e) {
      SmartDialog.showToast('清理失败：$e');
    }
  }
}

/// 内置注册表：后续扩展（电视地址管理等）在此追加即可
const List<BuiltInAction> builtInActions = [ClearCacheAction()];

/// 全局动作聚合条目（弹窗渲染的最小单元，模型纯数据便于单测）
class GlobalActionEntry {
  final String name;

  /// null = 壳子内置；源动作回传时必须携带声明它的 site（t4.action 打对源）
  final T4Site? site;
  final BuiltInAction? builtIn;

  /// 原始 action 指令（透传，解析交给 ActionConfig 层）
  final String rawAction;

  const GlobalActionEntry({
    required this.name,
    required this.rawAction,
    this.site,
    this.builtIn,
  });

  bool get isBuiltIn => builtIn != null;

  /// 分组键：内置组固定 '内置'，源动作按 siteKey
  String get groupKey => isBuiltIn ? '内置' : site!.key;

  String get groupName => isBuiltIn ? '壳子内置' : site!.name;

  /// 类型提示（仅内联 JSON 配置可廉价嗅探；纯指令动作回源才知道，显示文本形态）
  String get kindHint {
    if (isBuiltIn) return 'local';
    final raw = rawAction.trimLeft();
    if (raw.startsWith('{')) {
      // 单引号 JS 字面量声明（设置中心 more.actions 形态）走容错解析
      final t = ActionConfig.tryParse(raw)?.type;
      if (t != null && t.isNotEmpty) return t;
    }
    return '指令';
  }

  String get description =>
      isBuiltIn ? builtIn!.description : '来自 ${site!.name} 的源动作';
}

/// 聚合：内置组置顶 → 各源按 sites 列表顺序 → 源内按声明顺序
List<GlobalActionEntry> aggregateGlobalActions(Iterable<T4Site> sites) {
  return [
    for (final a in builtInActions)
      GlobalActionEntry(name: a.name, rawAction: a.id, builtIn: a),
    for (final s in sites)
      for (final d in s.moreActions)
        GlobalActionEntry(name: d.name, rawAction: d.action, site: s),
  ];
}

/// 过滤：groupKey（null = 全部）+ 关键词（匹配动作名 / 源名，大小写不敏感）
List<GlobalActionEntry> filterGlobalActions(
  List<GlobalActionEntry> entries, {
  String? groupKey,
  String keyword = '',
}) {
  var result = entries;
  if (groupKey != null) {
    result = result.where((e) => e.groupKey == groupKey).toList();
  }
  final kw = keyword.trim().toLowerCase();
  if (kw.isNotEmpty) {
    result = result
        .where((e) =>
            e.name.toLowerCase().contains(kw) ||
            e.groupName.toLowerCase().contains(kw))
        .toList();
  }
  return result;
}
