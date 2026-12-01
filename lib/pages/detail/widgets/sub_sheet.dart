// material_ui fork 的 Theme 是独立 InheritedWidget：flutter/material 的
// Theme.of 拿不到主题会回落 M3 默认紫，主题相关组件必须走 material_ui
import 'package:material_ui/material_ui.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart' show Obx;

import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/common/widgets/side_panel.dart';
import 'package:ds_player/pages/detail/detail_controller.dart';
import 'package:ds_player/pages/detail/widgets/sub_search_sheet.dart'
    show showSubSearchSheet;
import 'package:ds_player/pages/detail/widgets/sub_style_sheet.dart'
    show showSubStyleSheet;
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_key.dart';
import 'package:ds_player/utils/storage_pref.dart';

/// 字幕轨道面板（docs/player/SUBTITLE-DESIGN.md §7.2，原型 §7.2 屏）：
/// 轨道单选（内嵌[内嵌] + 外挂[本地/网络]）+ 加载本地 + 在线搜索 +
/// 协议自动挂载开关。双形态：全屏右侧滑入（showSidePanel）/ 非全屏底部
/// 弹层（showAppSheetBox），与三点设置面板同构。亮色主题 surface +
/// 主题色选中，不照抄原型暗色。
bool _subSheetOpen = false;

/// 面板 context/setState 首帧捕获（文件级：_subList 的 UiActions 回调也要
/// 消费——全屏链上入口 context 是三点面板路由的，pop 后即 deactivated）
BuildContext? _panelCtx;
StateSetter? _panelSetState;

Future<void> showSubSheet(
  BuildContext context,
  DetailController c,
) async {
  if (_subSheetOpen) return;
  _subSheetOpen = true;
  // 内嵌轨实时拉取（mpv 轨道列表 open 后异步加载，开面板最准）
  c.refreshEmbeddedSubs();
  // 面板 context/setState 首帧捕获：UiActions（adb/遥控）与手动 onTap
  // 同源。禁用入口 context 做祖先查找——全屏链上它是三点面板的路由
  // context，该面板 pop 后即 deactivated，「在线搜索/字体样式」曾
  // Navigator.of 抛 ancestor lookup 异常表现为点击无反应（真机实锤）
  Widget content(BuildContext ctx) => StatefulBuilder(
        builder: (ctx, setState) {
          _panelCtx = ctx;
          _panelSetState = setState;
          return _subList(ctx, c, setState);
        },
      );
  try {
    // 横屏全屏 = 右侧滑入面板；竖屏全屏/非全屏 = 底部弹层（竖屏屏宽
    // 窄，半宽面板挤爆——2026-10-09 真机实锤，四面板同口径）
    if ((c.player?.isFullScreen.value ?? false) &&
        !(c.player?.isVertical.value ?? false)) {
      await showSidePanel(
        context,
        // builder context = 面板路由自己的（活），内容与回调一律消费它
        builder: content,
      );
    } else {
      await showAppSheetBox<void>(
        context,
        builder: (sheetContext) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              // 祖先查找用 sheet 自己的 context（控制栏 3s 隐藏后入口
              // context deactivated，rebuild 必炸——CLAUDE.md 实锤）
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.65,
            ),
            child: content(sheetContext),
          ),
        ),
      );
    }
  } finally {
    _subSheetOpen = false;
    UiActions.unbindOwner('sheet.sub');
  }
}

Widget _subList(
  BuildContext context,
  DetailController c,
  StateSetter setState,
) => Obx(
      () {
        final sub = c.subtitle;
        final active = sub.active.value;
        final embedded = sub.embedded.toList();
        final externals = sub.entries.toList();
        // UiActions 覆盖式重绑（同一 owner 整表替换，Obx 重建时随轨道表
        // 刷新——内嵌轨异步到达后 id 自动可用）：轨道行 id =
        // sheet.sub.embedded.<轨道id> / sheet.sub.ext.<序号>；自动化铁律
        // 「不好自动化的地方先注册 id」（CLAUDE.md 2026-09-24）
        UiActions.bindScope('sheet.sub', {
          'sheet.sub.off': () => c.selectSubtitle(null),
          for (final e in embedded)
            'sheet.sub.embedded.${e.id}': () => c.selectSubtitle(e),
          for (var i = 0; i < externals.length; i++)
            'sheet.sub.ext.$i': () => c.selectSubtitle(externals[i]),
          'sheet.sub.local': () {
            Navigator.of(_panelCtx ?? context).pop();
            c.loadLocalSubtitle();
          },
          'sheet.sub.search': () {
            final ctx = _panelCtx ?? context;
            Navigator.of(ctx).pop();
            showSubSearchSheet(ctx, c);
          },
          'sheet.sub.autoload': () {
            final on = !Pref.subtitleAutoLoadProtocol;
            GStorage.setting.put(SettingBoxKey.subtitleAutoLoadProtocol, on);
            _panelSetState?.call(() {});
            SmartDialog.showToast(on ? '已开启源侧字幕自动挂载' : '已关闭源侧字幕自动挂载');
          },
          'sheet.sub.style': () {
            final ctx = _panelCtx ?? context;
            Navigator.of(ctx).pop();
            showSubStyleSheet(ctx, c);
          },
        });
        return ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 8),
          children: [
            const SizedBox(
              height: 40,
              child: Center(
                child: Text('字幕', style: TextStyle(fontSize: 14)),
              ),
            ),
            // 关闭
            ListTile(
              dense: true,
              leading: const Icon(Icons.subtitles_off_outlined, size: 20),
              title: const Text('关闭', style: TextStyle(fontSize: 14)),
              trailing: active == null ? _checkIcon(context) : null,
              onTap: () => c.selectSubtitle(null),
            ),
            // 内嵌轨（MPV 原生轨 / Exo 通道透出，D5；IJK 空表自动不渲染）
            for (final e in embedded)
              ListTile(
                dense: true,
                leading: const Icon(Icons.subtitles, size: 20),
                title: Text(e.name, style: const TextStyle(fontSize: 14)),
                subtitle: e.lang?.isNotEmpty == true
                    ? Text(e.lang!, style: const TextStyle(fontSize: 12))
                    : null,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _badge(context, '内嵌'),
                    if (e.selected) _checkIcon(context),
                  ],
                ),
                onTap: () => c.selectSubtitle(e),
              ),
            // 已加载外挂轨（本会话保留）
            for (final e in externals)
              ListTile(
                dense: true,
                leading: const Icon(Icons.subtitles_outlined, size: 20),
                title: Text(e.name, style: const TextStyle(fontSize: 14)),
                subtitle: e.cueCount > 0
                    ? Text('${e.cueCount} 条',
                        style: const TextStyle(fontSize: 12))
                    : null,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _badge(context, e.isLocal ? '本地' : '网络'),
                    if (identical(active, e)) _checkIcon(context),
                  ],
                ),
                onTap: () => c.selectSubtitle(e),
              ),
            const Divider(height: 6),
            // 动作行（UiActions id 已注册：sheet.sub.local / search / style）
            ListTile(
              dense: true,
              leading: const Icon(Icons.folder_open, size: 20),
              title: const Text('加载本地字幕', style: TextStyle(fontSize: 14)),
              onTap: () => c.loadLocalSubtitle(),
            ),
            ListTile(
              dense: true,
              leading: const Icon(Icons.travel_explore, size: 20),
              title: const Text('在线搜索', style: TextStyle(fontSize: 14)),
              onTap: () {
                Navigator.of(context).pop();
                showSubSearchSheet(context, c);
              },
            ),
            ListTile(
              dense: true,
              leading: const Icon(Icons.palette_outlined, size: 20),
              title: const Text('字体样式', style: TextStyle(fontSize: 14)),
              onTap: () {
                Navigator.of(context).pop();
                showSubStyleSheet(context, c);
              },
            ),
            SwitchListTile(
              dense: true,
              secondary: const Icon(Icons.bolt, size: 20),
              title: const Text('源侧字幕自动挂载',
                  style: TextStyle(fontSize: 14)),
              subtitle: const Text(
                '源播放接口下发字幕时自动加载（默认开）',
                style: TextStyle(fontSize: 12),
              ),
              value: Pref.subtitleAutoLoadProtocol,
              onChanged: (v) {
                GStorage.setting
                    .put(SettingBoxKey.subtitleAutoLoadProtocol, v);
                // Pref 非响应式，落库后必须手动刷新（否则开关视觉不动、
                // 重进面板才变——真机实锤）
                setState(() {});
              },
            ),
          ],
        );
      },
    );

Widget _checkIcon(BuildContext context) => Icon(
      Icons.check,
      size: 18,
      color: Theme.of(context).colorScheme.primary,
    );

/// 轨道来源小徽标（内嵌/本地/网络）
Widget _badge(BuildContext context, String text) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
