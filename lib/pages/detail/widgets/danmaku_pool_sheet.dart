
// material_ui fork 的 Theme 是独立 InheritedWidget：flutter/material 的
// Theme.of 拿不到主题会回落 M3 默认紫（深色下面板仍白底），主题相关组件必须走 material_ui
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';

import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/pages/detail/detail_controller.dart';
import 'package:ds_player/pages/detail/widgets/danmaku_search_sheet.dart';
import 'package:ds_player/utils/app_colors.dart';

export 'package:ds_player/plugin/player_kernel/player_sheet_callbacks.dart';

/// 弹幕候选列表面板（原 player_settings_sheet 拆分，P3-1）。
bool _poolSheetOpen = false;

Future<void> showDanmakuPoolSheet(
  BuildContext context,
  DetailController c,
) async {
  final danmaku = c.danmaku;
  if (_poolSheetOpen) return;
  _poolSheetOpen = true;
  try {
    await showAppSheetBox<void>(
      context,
      builder: (sheetContext) => SafeArea(
        // 祖先查找（Theme/MediaQuery）一律用 sheetContext：入口传进来的
        // 外层 context 属控制栏/详情页子树，控制栏 3s 自动隐藏即被摘除
        // （deactivated），此后面板内任何 rebuild 用它 lookup 祖先必炸
        // 「Looking up a deactivated widget's ancestor」红屏实锤
        child: SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height * 0.65,
          child: StatefulBuilder(
            builder: (sheetContext, setState) => Column(
              children: [
                Container(
                  height: 45,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: Theme.of(sheetContext)
                            .colorScheme
                            .outline
                            .withValues(alpha: 0.1),
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Text('弹幕列表', style: TextStyle(fontSize: 14)),
                      const Spacer(),
                      IconButton(
                        tooltip: '搜索匹配',
                        icon: const Icon(Icons.search, size: 20),
                        // 不 pop 本面板：搜索弹层直接叠加（pop 会先于
                        // 开新层 deactivate 本 sheetContext）
                        onPressed: () =>
                            showDanmakuSearchSheet(sheetContext, c),
                      ),
                      IconButton(
                        tooltip: '刷新',
                        icon: const Icon(Icons.refresh, size: 20),
                        onPressed: () => setState(() {}),
                      ),
                    ],
                  ),
                ),
                if (danmaku.items.isEmpty)
                  Expanded(
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.search_off_rounded,
                              size: 40,
                              color: Theme.of(sheetContext)
                                  .colorScheme
                                  .outline
                                  .withValues(alpha: 0.6)),
                          const SizedBox(height: 10),
                          Text('当前没有弹幕',
                              style: TextStyle(
                                  fontSize: 13, color: AppColors.text2)),
                          const SizedBox(height: 4),
                          Text('自动匹配未命中？试试手动搜索弹幕库',
                              style: TextStyle(
                                  fontSize: 11, color: AppColors.text3)),
                          const SizedBox(height: 14),
                          FilledButton.icon(
                            onPressed: () =>
                                showDanmakuSearchSheet(sheetContext, c),
                            icon: const Icon(Icons.search, size: 18),
                            label: const Text('手动搜索匹配'),
                          ),
                        ],
                      ),
                    ),
                  )
                else ...[
                // 匹配候选切换（todo4#11）：接口匹配出同名不同类型候选时
                // 可手动换源（电影/剧/综艺混淆场景）
                if (c.danmakuCandidates.length > 1)
                  SizedBox(
                    height: 44,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding:
                          const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      children: [
                        for (final cand in c.danmakuCandidates)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(cand.label,
                                  style: const TextStyle(fontSize: 11.5)),
                              selected: c.danmakuPicked == cand,
                              showCheckmark: false,
                              visualDensity: VisualDensity.compact,
                              onSelected: (_) async {
                                await c.switchDanmakuCandidate(cand);
                                if (sheetContext.mounted) setState(() {});
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.only(bottom: 12),
                    itemCount: danmaku.items.length,
                    itemBuilder: (context, index) {
                      final item = danmaku.items[index];
                      final t = item.time.floor();
                      final stamp =
                          '${(t ~/ 60).toString().padLeft(2, '0')}:'
                          '${(t % 60).toString().padLeft(2, '0')}';
                      return ListTile(
                        dense: true,
                        contentPadding:
                            const EdgeInsets.symmetric(horizontal: 14),
                        // 长按复制文本
                        onLongPress: () {
                          Clipboard.setData(ClipboardData(text: item.text));
                          SmartDialog.showToast('已复制弹幕文本');
                        },
                        // 增强：点击 seek 到该弹幕时间点
                        onTap: () {
                          Navigator.of(sheetContext).pop();
                          c.player?.seekTo(Duration(seconds: t));
                        },
                        title: Text(
                          item.text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14),
                        ),
                        trailing: Text(
                          stamp,
                          style: TextStyle(
                            fontSize: 11,
                            color: Theme.of(context).colorScheme.outline,
                          ),
                        ),
                      );
                    },
                  ),
                ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  } finally {
    _poolSheetOpen = false;
  }
}

/// 弹幕手动搜索弹层（danmu-search）：关键词可改（预填清洗片名）→ 搜索
/// 弹幕服务（弹弹play 协议 / 一步式自适应）→ 候选列表点击选中即注入并
/// 记忆映射；已手动匹配过的集可「恢复自动匹配」。
