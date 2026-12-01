import 'dart:math' as math;

import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/pages/common/focus/ds_focusable.dart';
import 'package:ds_player/common/widgets/side_panel.dart';
import 'package:ds_player/pages/detail/detail_controller.dart';
import 'package:ds_player/pages/settings/parse_manage_page.dart';
import 'package:ds_player/plugin/player_kernel/panel_form.dart'
    show playerPanelUsesSideSheet;
import 'package:ds_player/services/t4/parse_manager.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/app_background.dart';
// material_ui fork 的 Theme 是独立 InheritedWidget：flutter/material 的
// Theme.of 拿不到主题会回落 M3 默认紫，主题相关组件必须走 material_ui
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

/// 解析器切换弹层（docs/t4/PARSE-MANAGE-DESIGN.md §3.3，exo/mpv 控制栏共用）：
/// 按解析池顺序列出，当前选中高亮，本地/源配置徽章区分（源配置只读），
/// 底部「管理解析器」跳管理页。选中即 switchParser（记忆 + 单跑重解析）。
///
/// **视觉口径（2026-10-20 重做）**：对齐选集/弹幕列表两套弹层的语言——
/// 固定高度 + 底部分隔线 + 卡片化条目（图标块 / 名称 / 元信息胶囊 / 选中勾），
/// 取代原先「裸标题 + dense ListTile + Divider」的设置页观感。
/// 全屏态 = 右侧滑入面板（[showSidePanel] compact：高度随内容收，不再整屏
/// 高只有三行）；非全屏 = 底部弹层，高度按条目数自适应（下限 260、上限
/// 视口 78%），条目多时内部滚动。
///
/// `parser.item.<i>` / `parser.manage` 已注册 UiActions（自动化禁坐标铁律，
/// adb `action tap` 与 MCP `ui_tap` 同源）。
Future<void> showParserSheet(BuildContext context, DetailController c) async {
  // 池快照：面板渲染与语义 id 共用同一份，避免两处各 resolve 一次后错位
  final pool = ParseManager.to.resolvePool();
  final currentId = ParseManager.to.lastSelected?.id;

  void pick(String id) {
    Get.back<void>();
    c.switchParser(id);
  }

  void openManage() {
    Get.back<void>();
    Get.to<void>(() => const ParseManagePage());
  }

  UiActions.bindScope('parser_sheet', {
    for (var i = 0; i < pool.length; i++)
      'parser.item.$i': () => pick(pool[i].id),
    'parser.manage': openManage,
  });
  try {
    // 形态判据与三点/内核/解码面板同源（共享纯函数）：横屏全屏才侧栏，
    // 竖屏全屏（短剧）走底部弹层——只看 isFullScreen 会在竖屏弹出窄条
    if (playerPanelUsesSideSheet(
      fullScreen: c.player?.isFullScreen.value ?? false,
      viewport: MediaQuery.sizeOf(context),
    )) {
      await showSidePanel(
        context,
        compact: true,
        widthFactor: 0.5,
        builder: (panelContext) => ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(panelContext).height * 0.8,
          ),
          child: _ParserPanel(
            pool: pool,
            currentId: currentId,
            onPick: pick,
            onManage: openManage,
          ),
        ),
      );
      return;
    }

    final brightness = Theme.of(context).colorScheme.brightness;
    await showAppSheetBox<void>(
      context,
      backgroundColor: AppBackground.sheetColor(brightness),
      builder: (sheetContext) {
        // 祖先查找用 sheet 自己的 context（入口 context 属控制栏子树，
        // 3s 自动隐藏后即 deactivated，rebuild 必炸）
        final screenH = MediaQuery.sizeOf(sheetContext).height;
        // 头 52 + 条目 62 + 底 52 + 上下留白：条目少时不留大片空白，
        // 条目多时封顶 78% 视口内部滚动
        final contentH = 52 + pool.length * 62.0 + 52 + 16;
        final height = math.max(240.0, math.min(contentH, screenH * 0.78));
        return AppBackground.glassSheet(
          sheetContext,
          SizedBox(
            height: height,
            child: _ParserPanel(
              pool: pool,
              currentId: currentId,
              onPick: pick,
              onManage: openManage,
            ),
          ),
        );
      },
    );
  } finally {
    UiActions.unbindOwner('parser_sheet');
  }
}

/// 面板主体（底部弹层 / 右侧面板共用）
class _ParserPanel extends StatelessWidget {
  const _ParserPanel({
    required this.pool,
    required this.currentId,
    required this.onPick,
    required this.onManage,
  });

  final List<T4Parser> pool;
  final String? currentId;
  final ValueChanged<String> onPick;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final divider = cs.outline.withValues(alpha: 0.12);
    final profileCount = pool.where((p) => p.fromProfile).length;
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 头部：标题 + 数量胶囊（对齐弹幕列表的分隔线头区，不再是裸文字）
          // 上内边距取小值：M3 拖柄本身已占位，再叠 12 会空一条
          Container(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: divider)),
            ),
            child: Row(
              children: [
                Text(
                  '选择解析接口',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: cs.primary.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Text(
                    '${pool.length} 个',
                    style: TextStyle(
                      fontSize: 10.5,
                      height: 1.3,
                      fontWeight: FontWeight.w600,
                      color: cs.primary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (pool.isEmpty)
            Flexible(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 30),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.link_off_rounded,
                      size: 40,
                      color: cs.outline.withValues(alpha: 0.7),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      '暂无可用解析接口',
                      style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '可在「管理解析器」中添加或启用接口',
                      style: TextStyle(fontSize: 11, color: cs.outline),
                    ),
                  ],
                ),
              ),
            )
          else
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                itemCount: pool.length,
                itemBuilder: (context, i) {
                  final p = pool[i];
                  return _ParserEntry(
                    parser: p,
                    selected: p.id == currentId,
                    onTap: () => onPick(p.id),
                  );
                },
              ),
            ),
          // 底部动作区：分隔线 + 左对齐文字按钮（原 Divider+ListTile 的
          // 「设置页尾项」观感换成明确的动作条）
          Container(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: divider)),
            ),
            padding: const EdgeInsets.fromLTRB(6, 2, 12, 2),
            child: Row(
              children: [
                TextButton.icon(
                  onPressed: onManage,
                  style: TextButton.styleFrom(
                    foregroundColor: cs.primary,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 10),
                  ),
                  icon: const Icon(Icons.tune_rounded, size: 18),
                  label: const Text(
                    '管理解析器',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
                const Spacer(),
                if (profileCount > 0)
                  Text(
                    '源配置项由接口下发',
                    style: TextStyle(fontSize: 10.5, color: cs.outline),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 单个解析器条目：图标块 + 名称 + 元信息胶囊 + 选中勾
class _ParserEntry extends StatelessWidget {
  const _ParserEntry({
    required this.parser,
    required this.selected,
    required this.onTap,
  });

  final T4Parser parser;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tags = <String>[
      parser.isJson ? 'JSON' : '嗅探',
      ...parser.flags.map((f) => OfficialPlatforms.labelOf(f) ?? f),
      if (parser.fromProfile) '源配置',
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      // TV 焦点接入与选集格同范式（触摸形态零影响）
      child: DsFocusable(
        onActivate: onTap,
        borderRadius: 12,
        child: Material(
          color: selected
              ? cs.primary.withValues(alpha: 0.10)
              : cs.onSurface.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(9, 8, 11, 8),
              child: Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: selected
                          ? cs.primary.withValues(alpha: 0.16)
                          : cs.onSurface.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(
                      parser.isJson
                          ? Icons.code_rounded
                          : Icons.travel_explore_rounded,
                      size: 17,
                      color: selected ? cs.primary : cs.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          parser.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            height: 1.25,
                            fontWeight:
                                selected ? FontWeight.w600 : FontWeight.w500,
                            color: selected ? cs.primary : cs.onSurface,
                          ),
                        ),
                        if (tags.isNotEmpty) ...[
                          const SizedBox(height: 5),
                          Wrap(
                            spacing: 5,
                            runSpacing: 4,
                            children: [
                              for (final t in tags)
                                _MetaTag(text: t, selected: selected),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked,
                    size: 20,
                    color: selected ? cs.primary : cs.outline,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 元信息小胶囊（JSON / 嗅探 / 官方站 / 源配置）
class _MetaTag extends StatelessWidget {
  const _MetaTag({required this.text, required this.selected});

  final String text;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: selected
            ? cs.primary.withValues(alpha: 0.14)
            : cs.onSurface.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.5,
          height: 1.25,
          color: selected ? cs.primary : cs.onSurfaceVariant,
        ),
      ),
    );
  }
}
