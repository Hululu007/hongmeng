
// material_ui fork 的 Theme 是独立 InheritedWidget：flutter/material 的
// Theme.of 拿不到主题会回落 M3 默认紫（深色下面板仍白底），主题相关组件必须走 material_ui
import 'package:material_ui/material_ui.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';

import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/common/widgets/clearable_text_field.dart';
import 'package:ds_player/pages/detail/detail_controller.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/services/t4/danmaku_match_service.dart'
    show DanmakuCandidate;
import 'package:ds_player/utils/vod_name_text.dart'
    show cleanTitleForMatch;

export 'package:ds_player/plugin/player_kernel/player_sheet_callbacks.dart';

/// 弹幕手动搜索面板（原 player_settings_sheet 拆分，P3-1）。
Future<void> showDanmakuSearchSheet(
  BuildContext context,
  DetailController c,
) async {
  final keywordCtrl =
      TextEditingController(text: cleanTitleForMatch(c.vod.vodName));
  var searching = false;
  var searched = false;
  var results = <DanmakuCandidate>[];

  Future<void> doSearch(StateSetter setState) async {
    final kw = keywordCtrl.text.trim();
    if (kw.isEmpty) {
      SmartDialog.showToast('请输入搜索关键词');
      return;
    }
    setState(() => searching = true);
    final r = await c.searchDanmaku(kw);
    setState(() {
      searching = false;
      searched = true;
      results = r;
    });
  }

  await showAppSheetBox<void>(
    context,
    builder: (sheetContext) => Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheetContext).bottom),
      child: SafeArea(
        child: SizedBox(
          // 同弹幕列表面板：祖先查找用 sheet 自己的 context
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
                      const Text('搜索弹幕', style: TextStyle(fontSize: 14)),
                      const Spacer(),
                      if (c.danmakuPicked != null)
                        TextButton(
                          onPressed: () {
                            Navigator.of(sheetContext).pop();
                            c.resetDanmakuToAuto();
                          },
                          child: const Text('恢复自动匹配',
                              style: TextStyle(fontSize: 12.5)),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding:
                      const EdgeInsets.fromLTRB(12, 10, 12, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: ClearableTextField(
                          controller: keywordCtrl,
                          autofocus: true,
                          style: const TextStyle(fontSize: 13.5),
                          decoration: const InputDecoration(
                            hintText: '片名 / 剧集名 / 关键词',
                            isDense: true,
                          ),
                          onSubmitted: (_) => doSearch(setState),
                        ),
                      ),
                      const SizedBox(width: 8),
                      searching
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2.2))
                          : IconButton(
                              tooltip: '搜索',
                              icon: const Icon(Icons.search, size: 22),
                              onPressed: () => doSearch(setState),
                            ),
                    ],
                  ),
                ),
                Expanded(
                  child: searching
                      ? const Center(
                          child: CircularProgressIndicator(strokeWidth: 2.2))
                      : results.isEmpty
                          ? Center(
                              child: Text(
                                searched
                                    ? '没有搜到相关弹幕，换个关键词试试'
                                    : '输入关键词搜索弹幕库',
                                style: TextStyle(
                                    fontSize: 12.5, color: AppColors.text3),
                              ),
                            )
                          : ListView.builder(
                              padding:
                                  const EdgeInsets.only(bottom: 12),
                              itemCount: results.length,
                              itemBuilder: (sheetContext, i) {
                                final cand = results[i];
                                final picked =
                                    c.danmakuPicked == cand;
                                return ListTile(
                                  dense: true,
                                  selected: picked,
                                  contentPadding: const EdgeInsets
                                      .symmetric(horizontal: 14),
                                  title: Text(
                                    cand.animeTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: picked
                                          ? FontWeight.w600
                                          : FontWeight.w400,
                                      color: picked
                                          ? AppColors.primary
                                          : AppColors.text1,
                                    ),
                                  ),
                                  subtitle: cand.episodeTitle.isEmpty
                                      ? null
                                      : Text(
                                          cand.episodeTitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              fontSize: 11.5),
                                        ),
                                  trailing: cand.typeDesc.isEmpty
                                      ? null
                                      : Text(cand.typeDesc,
                                          style: TextStyle(
                                              fontSize: 10.5,
                                              color: AppColors.text3)),
                                  onTap: () async {
                                    final msg =
                                        await c.applyManualDanmaku(cand);
                                    SmartDialog.showToast(msg);
                                    if (sheetContext.mounted) {
                                      setState(() {});
                                    }
                                  },
                                );
                              },
                            ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// 播放器内弹幕快捷设置面板：
/// 滑条/开关组全部写设置页同键 Pref → applyOption 热更新
/// （DanmakuController.updateOption，弹幕屏不清空）。不透明度走
/// DanmakuLayer 的 Opacity tick。字号缩放按当前形态写对应键。
