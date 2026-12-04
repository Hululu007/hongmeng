import 'package:ds_player/utils/json_utils.dart';
import 'dart:convert' show JsonEncoder;

import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/t4/parse_manager.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ds_player/common/widgets/clearable_text_field.dart';
import 'package:ds_player/pages/common/focus/ds_focusable.dart';
import 'package:ds_player/pages/common/focus/tv_menu_anchor.dart';
import 'package:ds_player/utils/platform_utils.dart';
import 'package:ds_player/utils/wide_layout.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';

/// 解析管理（docs/t4/PARSE-MANAGE-DESIGN.md §四）：
/// 上半区「我的解析器」可编辑（增删改查/启停/拖拽排序/导入导出，剪贴板双向，
/// 格式与 TVBox/DrPlayer 互通）；下半区「源配置解析器」只读（active profile
/// 的 parses，随 profile 刷新/切换自动更新）。
class ParseManagePage extends StatelessWidget {
  const ParseManagePage({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final mgr = ParseManager.to;
    // TV 形态分支信号：系统 TV 判定（遥控输入，无拖拽概念），与
    // debugTvKb 键盘语义开关无关
    final isTv = PlatformUtils.isTv;
    return PopScope(
      // TV 菜单返回分层（settings_page 同款，本页无侧栏分层需求）：
      // 菜单开着 BACK 只关菜单不退页；菜单键刚关过菜单时吞掉 popRoute
      // 补刀，防止快速连按 BACK 误退页面
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (TvMenuRegistry.closeAny()) return;
        if (TvMenuRegistry.backConsumedRecently()) return;
        Navigator.of(context).pop();
      },
      child: Scaffold(
      appBar: AppBar(
        title: const Text('解析管理'),
        actions: [
          IconButton(
            tooltip: '添加解析器',
            icon: const Icon(Icons.add),
            onPressed: () => _editDialog(context, null),
          ),
          PopupMenuButton<String>(
            tooltip: '更多操作',
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'probe', child: Text('一键探活（停用失败项）')),
              PopupMenuItem(value: 'enable_all', child: Text('全部启用')),
              PopupMenuItem(value: 'disable_all', child: Text('全部停用')),
              PopupMenuItem(value: 'import', child: Text('导入（粘贴 JSON）')),
              PopupMenuItem(value: 'export', child: Text('导出（复制 JSON）')),
            ],
            onSelected: (action) => _onMenu(context, action),
          ),
        ],
      ),
      // 局部 Obx：启停/增删只重建所在分区，外层 ListView 不整体重建——
      // 否则长列表切开关会跳回顶部（Obx 整页 rebuild 重置滚动位置）
      // body SafeArea：底部系统栏 inset 由它吃掉（settings_page 同款），
      // 否则滚动到尾条时 URL 被导航栏遮挡显示不全
      body: SafeArea(
        top: false,
        child: ListView(
        children: [
          // 上半区：我的解析器（可编辑）
          Obx(() {
            final parses = mgr.parsers;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text(
                    '我的解析器（${parses.length}）——顺序即播放轮询顺序'
                    '${isTv ? "，按菜单键排序" : "，拖左侧把手或长按条目排序"}',
                    style: TextStyle(fontSize: 12, color: cs.outline),
                  ),
                ),
                if (parses.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Center(
                      child: Text(
                        '暂无解析器，点右上角 + 添加或从菜单导入',
                        style: TextStyle(fontSize: 13, color: cs.outline),
                      ),
                    ),
                  )
                else if (isTv)
                  // TV 遥控：ReorderableListView 是独立 Scrollable，方向遍历
                  // same-scrollable 过滤会把整个列表滤掉（源管理页 2026-09-27
                  // 同款实锤）——列表改 Column 融入外层遍历域，排序/启停收进
                  // 条目三点菜单（菜单键或三点钮开）
                  Column(
                    children: [
                      for (var i = 0; i < parses.length; i++)
                        _ParserTvTile(
                          key: ValueKey(parses[i].id),
                          index: i,
                          total: parses.length,
                          parser: parses[i],
                          onEdit: () => _editDialog(context, parses[i]),
                          onToggle: () => mgr.toggle(parses[i].id),
                          onDelete: () => _confirmDelete(context, parses[i]),
                          onProbe: () => _probeOne(context, parses[i]),
                          onCopy: () => _copyUrl(parses[i]),
                        ),
                    ],
                  )
                else
                  // 把手自绘（buildDefaultDragHandles 移动端不显示把手图标，
                  // 用户无从发现可拖）：左侧 ⠿ 按住即拖，整行长按拖拽保留
                  ReorderableListView(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    buildDefaultDragHandles: false,
                    // onReorderItem 的 newIndex 已按移除位预校正，直接插入
                    onReorderItem: mgr.reorder,
                    children: [
                      for (var i = 0; i < parses.length; i++)
                        _ParserTile(
                          key: ValueKey(parses[i].id),
                          index: i,
                          parser: parses[i],
                          onEdit: () => _editDialog(context, parses[i]),
                          onToggle: () => mgr.toggle(parses[i].id),
                          onDelete: () => _confirmDelete(context, parses[i]),
                          onProbe: () => _probeOne(context, parses[i]),
                          onCopy: () => _copyUrl(parses[i]),
                        ),
                    ],
                  ),
              ],
            );
          }),
          // 下半区：源配置解析器（内容只读，启停可屏蔽坏解析）；无配置接口整组隐藏
          Obx(() {
            final profile = SiteController.to.activeProfile;
            final profileParses = mgr.profileParses;
            if (profile == null || profile.url.isEmpty) {
              return const SizedBox.shrink();
            }
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Divider(height: 16),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  child: Text(
                    '源配置解析器（${profile.name}，只读）',
                    style: TextStyle(fontSize: 12, color: cs.outline),
                  ),
                ),
                if (profileParses.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Center(
                      child: Text('源配置未提供解析接口',
                          style: TextStyle(fontSize: 13, color: cs.outline)),
                    ),
                  )
                else
                  for (final p in profileParses)
                    _ProfileParserTile(
                      key: ValueKey(p.id),
                      isTv: isTv,
                      parser: p,
                      onToggle: () => mgr.toggleProfileParser(profile.id, p.id),
                      onProbe: () => _probeOne(context, p),
                      onCopy: () => _copyUrl(p),
                    ),
              ],
            );
          }),
          const SizedBox(height: 24),
        ],
        ),
      ),
      ),
    );
  }

  void _onMenu(BuildContext context, String action) {
    final mgr = ParseManager.to;
    switch (action) {
      case 'probe':
        _probeAllDialog(context);
      case 'enable_all':
        mgr.setAllEnabled(true);
      case 'disable_all':
        mgr.setAllEnabled(false);
      case 'export':
        Clipboard.setData(ClipboardData(text: mgr.exportJson()));
        SmartDialog.showToast(
            '已导出 ${mgr.parsers.length} 个解析器到剪贴板');
      case 'import':
        _importDialog(context);
    }
  }

  /// 单条探活：失败直接停用（与一键探活同语义），toast 反馈
  Future<void> _probeOne(BuildContext context, T4Parser p) async {
    SmartDialog.showLoading(msg: '探活中…');
    final ok = await ParseManager.to
        .probeOne(p, timeout: const Duration(seconds: 10));
    SmartDialog.dismiss(status: SmartStatus.loading);
    SmartDialog.showToast(
        ok ? '「${p.name}」存活' : '「${p.name}」访问失败，已停用');
  }

  void _copyUrl(T4Parser p) {
    Clipboard.setData(ClipboardData(text: p.url));
    SmartDialog.showToast('已复制链接');
  }

  /// 一键探活：输入超时秒数（默认 10s），并发探测全部解析器，
  /// 访问不通/非 2xx 的直接停用并落库
  Future<void> _probeAllDialog(BuildContext context) async {
    final ctrl = TextEditingController(text: '10');
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => XpDialog(
        title: '一键探活',
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '并发访问全部解析器（含源配置），访问不通或返回非 200 的直接停用。',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            ClearableTextField(
              controller: ctrl,
              keyboardType: TextInputType.number,
              autofocus: true,
              style: const TextStyle(fontSize: 13),
              decoration: const InputDecoration(
                labelText: '单个超时时间（秒）',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Get.back<bool>(result: false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Get.back<bool>(result: true),
            child: const Text('开始探活'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final seconds = (int.tryParse(ctrl.text.trim()) ?? 10).clamp(1, 300);
    final mgr = ParseManager.to;
    SmartDialog.showLoading(msg: '探活中…');
    final (total, disabled) = await mgr.probeAll(
      timeout: Duration(seconds: seconds),
      onProgress: (done, n) =>
          SmartDialog.showLoading(msg: '探活中 $done/$n…'),
    );
    SmartDialog.dismiss(status: SmartStatus.loading);
    SmartDialog.showToast(
      total == 0
          ? '没有可探活的解析器'
          : '探活完成：共 $total 个，停用 $disabled 个',
    );
  }

  Future<void> _confirmDelete(BuildContext context, T4Parser p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => XpDialog(
        title: '删除解析器',
        content: Text('确定删除「${p.name}」？'),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Get.back<bool>(result: false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Get.back<bool>(result: true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok == true) {
      ParseManager.to.remove(p.id);
      SmartDialog.showToast('已删除');
    }
  }

  Future<void> _importDialog(BuildContext context) async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => XpDialog(
        title: '导入解析器',
        content: SizedBox(
          width: 420,
          child: ClearableTextField(
            controller: ctrl,
            maxLines: 10,
            // TV 语义下才 autofocus：readOnly 接管后不弹 IME；触摸设备
            // autofocus 会自动弹键盘遮内容（保持现状零回归）
            autofocus: isTvKeyboardSemantics,
            style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
            decoration: const InputDecoration(
              hintText: '粘贴 TVBox parses 或本工具导出的 JSON：\n'
                  '{"parses":[{"name":"…","url":"…","type":1}]}',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Get.back<bool>(result: false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Get.back<bool>(result: true),
            child: const Text('导入'),
          ),
        ],
      ),
    );
    if (ok != true || ctrl.text.trim().isEmpty) return;
    final result = ParseManager.to.importFromJson(ctrl.text);
    SmartDialog.showToast(
      result.imported == 0 && result.skipped == 0
          ? '导入失败：JSON 格式非法'
          : '导入 ${result.imported} 个，跳过 ${result.skipped} 个（格式非法）',
    );
  }

  Future<void> _editDialog(BuildContext context, T4Parser? existing) async {
    final saved = await showDialog<T4Parser>(
      context: context,
      builder: (context) => _ParserEditDialog(existing: existing),
    );
    if (saved == null) return;
    if (existing == null) {
      ParseManager.to.add(saved);
    } else {
      ParseManager.to.update(saved);
    }
    SmartDialog.showToast(existing == null ? '已添加' : '已保存');
  }
}

/// 解析器条目：拖拽把手 + 名称 + 类型/平台徽章 + URL 摘要 + 探活/复制 + 启停 Switch
class _ParserTile extends StatelessWidget {
  const _ParserTile({
    super.key,
    required this.index,
    required this.parser,
    required this.onEdit,
    required this.onToggle,
    required this.onDelete,
    required this.onProbe,
    required this.onCopy,
  });

  final int index;
  final T4Parser parser;
  final VoidCallback onEdit;
  final VoidCallback onToggle;
  final VoidCallback onDelete;
  final VoidCallback onProbe;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // 长按语义必须留给拖拽排序：ListTile 挂 onLongPress 会在手势竞技场确定性
    // 抢赢长按（hit-test 深者先注册，deadline 先触发）→ 长按变删除、拖拽全废。
    // 删除走右侧专属按钮。
    return ReorderableDelayedDragStartListener(
      index: index,
      child: ListTile(
        dense: true,
        // 把手：按住立即拖（Immediate），触摸目标 40×40
        leading: ReorderableDragStartListener(
          index: index,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Icon(Icons.drag_handle, size: 20, color: cs.outline),
          ),
        ),
        onTap: onEdit,
      title: Row(
        children: [
          Flexible(
            child: Text(parser.name,
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: parser.enabled
                        ? FontWeight.w500
                        : FontWeight.normal,
                    color:
                        parser.enabled ? cs.onSurface : cs.outline),
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(width: 6),
          _badge(context, parser.isJson ? 'JSON' : '嗅探',
              cs.primaryContainer, cs.onPrimaryContainer),
          for (final f in parser.flags) ...[
            const SizedBox(width: 4),
            _badge(context, OfficialPlatforms.labelOf(f) ?? f,
                cs.secondaryContainer, cs.onSecondaryContainer),
          ],
        ],
      ),
      // URL 两行自动换行（长链接不截断）
      subtitle: Text(
        parser.url,
        style: TextStyle(
            fontSize: 11,
            fontFamily: 'monospace',
            color: cs.onSurfaceVariant),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: '探活',
            icon: Icon(Icons.network_check, size: 18, color: cs.outline),
            onPressed: onProbe,
          ),
          IconButton(
            tooltip: '复制链接',
            icon: Icon(Icons.copy_outlined, size: 18, color: cs.outline),
            onPressed: onCopy,
          ),
          IconButton(
            tooltip: '删除',
            icon: Icon(Icons.delete_outline,
                size: 18, color: cs.outline),
            onPressed: onDelete,
          ),
          Switch(
            value: parser.enabled,
            onChanged: (_) => onToggle(),
          ),
        ],
      ),
      ),
    );
  }

  static Widget _badge(
      BuildContext context, String label, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(label, style: TextStyle(fontSize: 10, color: fg)),
    );
  }
}

/// TV 遥控条目（PlatformUtils.isTv 分支）：整行聚焦（DsFocusable），操作收进
/// 三点菜单——OK=编辑、菜单键/三点钮=菜单，排序走「上移/下移」（遥控无拖拽）
class _ParserTvTile extends StatelessWidget {
  const _ParserTvTile({
    super.key,
    required this.index,
    required this.total,
    required this.parser,
    required this.onEdit,
    required this.onToggle,
    required this.onDelete,
    required this.onProbe,
    required this.onCopy,
  });

  final int index;
  final int total;
  final T4Parser parser;
  final VoidCallback onEdit;
  final VoidCallback onToggle;
  final VoidCallback onDelete;
  final VoidCallback onProbe;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // menuActionId 用条目 id（非下标）：排序/增删后下标漂移，id 稳定
    return TvMenuAnchor(
      menuActionId: 'parse.item.${parser.id}.menu',
      menuChildren: [
        (label: '编辑', onPressed: onEdit),
        (label: parser.enabled ? '停用' : '启用', onPressed: onToggle),
        (label: '探活', onPressed: onProbe),
        (label: '复制链接', onPressed: onCopy),
        if (index > 0)
          (
            label: '上移',
            onPressed: () => ParseManager.to.move(parser.id, -1),
          ),
        if (index < total - 1)
          (
            label: '下移',
            onPressed: () => ParseManager.to.move(parser.id, 1),
          ),
        (label: '删除', onPressed: onDelete),
      ],
      anchor: (menuContext, toggle) => Card(
        margin: const EdgeInsets.only(bottom: 6),
        child: DsFocusable(
          showBadge: false,
          borderRadius: 12,
          onActivate: onEdit,
          onMenu: toggle,
          child: ListTile(
            dense: true,
            leading: Icon(
              parser.enabled
                  ? Icons.check_circle
                  : Icons.check_circle_outline,
              size: 18,
              color: parser.enabled ? cs.primary : cs.outline),
            onTap: onEdit,
            title: Row(
              children: [
                Flexible(
                  child: Text(parser.name,
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: parser.enabled
                              ? FontWeight.w500
                              : FontWeight.normal,
                          color:
                              parser.enabled ? cs.onSurface : cs.outline),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ),
                const SizedBox(width: 6),
                _ParserTile._badge(context, parser.isJson ? 'JSON' : '嗅探',
                    cs.primaryContainer, cs.onPrimaryContainer),
                for (final f in parser.flags) ...[
                  const SizedBox(width: 4),
                  _ParserTile._badge(
                      context,
                      OfficialPlatforms.labelOf(f) ?? f,
                      cs.secondaryContainer,
                      cs.onSecondaryContainer),
                ],
              ],
            ),
            // URL 两行自动换行（长链接不截断）
            subtitle: Text(
              parser.url,
              style: TextStyle(
                  fontSize: 11,
                  fontFamily: 'monospace',
                  color: cs.onSurfaceVariant),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            // 三点钮触摸入口（TV 菜单键走行级 onMenu）
            trailing: IconButton(
              tooltip: '更多操作',
              icon: const Icon(Icons.more_vert, size: 18),
              onPressed: toggle,
            ),
          ),
        ),
      ),
    );
  }
}

/// 源配置解析器条目（内容只读，启停可屏蔽坏解析；2026-09-08 用户裁决，
/// 记忆随 profile 生命周期）：触摸=裸 ListTile（探活/复制/启停直操）；
/// TV=行卡聚焦（OK=启停切换）+ 三点菜单（探活/复制/启停）。TV 下行内
/// 控件不裸露参与焦点遍历——裸控件无滚动跟随，焦点会落在视口外/贴底行
/// 且画面不动（2026-10-09 当贝实锤：尾行 URL 被裁半行）
class _ProfileParserTile extends StatelessWidget {
  const _ProfileParserTile({
    super.key,
    required this.isTv,
    required this.parser,
    required this.onToggle,
    required this.onProbe,
    required this.onCopy,
  });

  final bool isTv;
  final T4Parser parser;
  final VoidCallback onToggle;
  final VoidCallback onProbe;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final nameStyle = TextStyle(
        fontSize: 13,
        fontWeight:
            parser.enabled ? FontWeight.w500 : FontWeight.normal,
        color: parser.enabled ? cs.onSurface : cs.outline);
    // 类型/平台一行 + URL 两行自动换行（长链接不截断）
    final subtitle = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          [
            parser.isJson ? 'JSON' : '嗅探',
            ...parser.flags
                .map((f) => OfficialPlatforms.labelOf(f) ?? f),
          ].join(' · '),
          style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 2),
        Text(
          parser.url,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
              fontSize: 11,
              fontFamily: 'monospace',
              color: cs.onSurfaceVariant),
        ),
      ],
    );
    if (!isTv) {
      return ListTile(
        dense: true,
        title: Text(parser.name,
            style: nameStyle, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: subtitle,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: '探活',
              icon: Icon(Icons.network_check, size: 18, color: cs.outline),
              onPressed: onProbe,
            ),
            IconButton(
              tooltip: '复制链接',
              icon: Icon(Icons.copy_outlined, size: 18, color: cs.outline),
              onPressed: onCopy,
            ),
            Switch(
              value: parser.enabled,
              onChanged: (_) => onToggle(),
            ),
          ],
        ),
      );
    }
    // menuActionId 用条目 id：profile 停用集按 id 记忆，列表重排不漂移。
    // 结构与上半区 _ParserTvTile 同构（leading 状态图标提供左缩进——
    // 聚焦放大 1.06 时无缩进的贴边文字会溢出视口左缘；subtitle 用单行
    // URL，ListTile 内嵌 Column 两行文本在聚焦放大下布局异常实锤）
    return TvMenuAnchor(
      menuActionId: 'parse.profile.${parser.id}.menu',
      menuChildren: [
        (label: '探活', onPressed: onProbe),
        (label: '复制链接', onPressed: onCopy),
        (label: parser.enabled ? '停用' : '启用', onPressed: onToggle),
      ],
      anchor: (menuContext, toggle) => Card(
        margin: const EdgeInsets.only(bottom: 6),
        child: DsFocusable(
          showBadge: false,
          borderRadius: 12,
          onActivate: onToggle,
          onMenu: toggle,
          child: ListTile(
            dense: true,
            leading: Icon(
              parser.enabled
                  ? Icons.check_circle
                  : Icons.check_circle_outline,
              size: 18,
              color: parser.enabled ? cs.primary : cs.outline),
            onTap: onToggle,
            title: Row(
              children: [
                Flexible(
                  child: Text(parser.name,
                      style: nameStyle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ),
                const SizedBox(width: 6),
                _ParserTile._badge(context, parser.isJson ? 'JSON' : '嗅探',
                    cs.primaryContainer, cs.onPrimaryContainer),
              ],
            ),
            subtitle: Text(
              parser.url,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 11,
                  fontFamily: 'monospace',
                  color: cs.onSurfaceVariant),
            ),
            // 三点钮触摸入口（TV 菜单键走行级 onMenu）
            trailing: IconButton(
              tooltip: '更多操作',
              icon: const Icon(Icons.more_vert, size: 18),
              onPressed: toggle,
            ),
          ),
        ),
      ),
    );
  }
}

/// 编辑/新增对话框：名称、URL（http 校验）、类型、平台多选（预置五项+自建）、
/// 请求头（JSON 即时校验，非法禁保存；嗅探型提示本期不生效）
class _ParserEditDialog extends StatefulWidget {
  const _ParserEditDialog({this.existing});

  final T4Parser? existing;

  @override
  State<_ParserEditDialog> createState() => _ParserEditDialogState();
}

class _ParserEditDialogState extends State<_ParserEditDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.existing?.name ?? '',
  );
  late final TextEditingController _url = TextEditingController(
    text: widget.existing?.url ?? '',
  );
  late final TextEditingController _header = TextEditingController(
    text: widget.existing == null || widget.existing!.header.isEmpty
        ? ''
        : const JsonEncoder.withIndent('  ')
            .convert(widget.existing!.header),
  );
  late int _type = widget.existing?.type ?? 1;
  late final List<String> _flags = widget.existing?.flags.toList() ?? [];
  final TextEditingController _flagInput = TextEditingController();

  bool get _headerValid {
    final text = _header.text.trim();
    if (text.isEmpty) return true;
    try {
      final v = JsonUtils.parse(text);
      return v is Map;
    } catch (_) {
      return false;
    }
  }

  bool get _canSave =>
      _name.text.trim().isNotEmpty &&
      _url.text.trim().startsWith('http') &&
      Uri.tryParse(_url.text.trim()) != null &&
      _headerValid;

  Map<String, String> get _headers {
    final text = _header.text.trim();
    if (text.isEmpty) return const {};
    final v = JsonUtils.parse(text);
    if (v is! Map) return const {};
    return v.map((k, k2) => MapEntry(k.toString(), k2?.toString() ?? ''));
  }

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _header.dispose();
    _flagInput.dispose();
    super.dispose();
  }

  void _save() {
    Get.back<T4Parser>(
      result: T4Parser(
        id: widget.existing?.id ?? T4Parser.genId(),
        name: _name.text.trim(),
        url: _url.text.trim(),
        type: _type,
        flags: _flags,
        header: _headers,
        enabled: widget.existing?.enabled ?? true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return XpDialog(
      title: widget.existing == null ? '添加解析器' : '编辑解析器',
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClearableTextField(
                controller: _name,
                style: const TextStyle(fontSize: 13),
                decoration: const InputDecoration(
                  labelText: '名称（必填）',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 10),
              ClearableTextField(
                controller: _url,
                style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                decoration: const InputDecoration(
                  labelText: '解析接口地址（必填，http/https）',
                  hintText: 'https://jx.example.com/?url= 或含 {url} 占位',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 10),
              SegmentedButton<int>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 1, label: Text('JSON 直解')),
                  ButtonSegment(value: 0, label: Text('网页嗅探')),
                ],
                selected: {_type},
                onSelectionChanged: (s) => setState(() => _type = s.first),
              ),
              const SizedBox(height: 10),
              Text('支持平台（官源播放按此匹配）',
                  style: TextStyle(fontSize: 11, color: cs.outline)),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: -6,
                children: [
                  for (final flag in OfficialPlatforms.presetFlags)
                    FilterChip(
                      label: Text(OfficialPlatforms.labelOf(flag)!,
                          style: const TextStyle(fontSize: 11)),
                      selected: _flags.contains(flag),
                      onSelected: (v) => setState(() =>
                          v ? _flags.add(flag) : _flags.remove(flag)),
                    ),
                  for (final f in _flags
                      .where((x) => !OfficialPlatforms.presetFlags.contains(x)))
                    FilterChip(
                      label: Text(f,
                          style: const TextStyle(fontSize: 11)),
                      selected: true,
                      onSelected: (v) =>
                          setState(() => _flags.remove(f)),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: ClearableTextField(
                      controller: _flagInput,
                      style: const TextStyle(fontSize: 12),
                      decoration: const InputDecoration(
                        labelText: '自定义平台标识',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      onSubmitted: _addFlag,
                    ),
                  ),
                  IconButton(
                    tooltip: '添加平台标识',
                    icon: const Icon(Icons.add, size: 18),
                    onPressed: () => _addFlag(_flagInput.text),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ClearableTextField(
                controller: _header,
                maxLines: 4,
                style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                decoration: InputDecoration(
                  labelText: '请求头（JSON 对象，可选）',
                  hintText: '{"Referer": "https://example.com"}',
                  errorText: _headerValid ? null : 'JSON 格式非法',
                  border: const OutlineInputBorder(),
                  isDense: true,
                  helperText: _type == 0 ? '嗅探型解析器本期不注入请求头' : null,
                ),
                onChanged: (_) => setState(() {}),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: Get.back<void>,
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _canSave ? _save : null,
          child: const Text('保存'),
        ),
      ],
    );
  }

  void _addFlag(String raw) {
    final f = raw.trim();
    if (f.isEmpty || _flags.contains(f)) return;
    setState(() {
      _flags.add(f);
      _flagInput.clear();
    });
  }
}
