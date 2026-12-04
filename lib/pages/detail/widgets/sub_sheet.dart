// material_ui fork 的 Theme 是独立 InheritedWidget：flutter/material 的
// Theme.of 拿不到主题会回落 M3 默认紫，主题相关组件必须走 material_ui
import 'dart:async' show unawaited;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart' show Get, Obx;

import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/common/widgets/side_panel.dart';
import 'package:ds_player/pages/aisub/aisub_module_page.dart';
import 'package:ds_player/pages/aisub/aisub_pregen_dialog.dart';
import 'package:ds_player/pages/detail/detail_controller.dart';
import 'package:ds_player/pages/detail/widgets/sub_search_sheet.dart'
    show showSubSearchSheet;
import 'package:ds_player/pages/detail/widgets/sub_style_sheet.dart'
    show showSubStyleSheet;
import 'package:ds_player/services/aisub/aisub_cue.dart';
import 'package:ds_player/services/aisub/aisub_model_catalog.dart';
import 'package:ds_player/services/aisub/aisub_pregen.dart';
import 'package:ds_player/services/aisub/aisub_model_store.dart';
import 'package:ds_player/services/aisub/aisub_module_manager.dart';
import 'package:ds_player/services/aisub/aisub_session.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_key.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';

/// 字幕轨道面板（docs/player/SUBTITLE-DESIGN.md §7.2，原型 §7.2 屏）：
/// 轨道单选（内嵌[内嵌] + 外挂[本地/网络]）+ 加载本地 + 在线搜索 +
/// 协议自动挂载开关。双形态：全屏右侧滑入（showSidePanel）/ 非全屏底部
/// 弹层（showAppSheetBox），与三点设置面板同构。亮色主题 surface +
/// 主题色选中，不照抄原型暗色。
bool _subSheetOpen = false;

/// AI 字幕会话按播放页（DetailController）挂靠（aisub 批）：面板
/// 只是会话的开关面，会话本体在服务层、生命周期由其看门狗自理
/// （换集清表/改选轨道都会让它自停，不依赖面板存活）。
final _aiSessions = Expando<AiSubSession>('aisubSession');

AiSubSession _aiSessionOf(DetailController c) {
  var s = _aiSessions[c];
  if (s == null) {
    s = AiSubSession(manager: AisubModuleManager.instance);
    _aiSessions[c] = s;
  }
  return s;
}

/// AI 字幕开关（面板与自动化共用）：关 → 会话停；开 → 先按共存
/// 口径关掉内核侧已挂外挂（selectSubtitle(null)），再以当前播流
/// 起会话；起不来把中文原因 toast 出来，不静默假活。
Future<void> _toggleAiSub(DetailController c) async {
  final session = _aiSessionOf(c);
  if (session.isRunning) {
    await session.stop();
    _panelSetState?.call(() {});
    return;
  }
  final url = c.lastPlayUrl;
  if (url == null || url.isEmpty) {
    SmartDialog.showToast('还没开始播放，起播后再开 AI 字幕');
    return;
  }
  await c.selectSubtitle(null);
  final ok = await session.start(
    subtitles: c.subtitle,
    mediaUrl: url,
    headers: c.lastPlayHeaders,
    positionOf: () =>
        Duration(milliseconds: c.player?.positionInMilliseconds ?? 0),
  );
  if (!ok) SmartDialog.showToast(session.statusText.value);
  _panelSetState?.call(() {});
}

/// 识别语种选择（对话框单选）：只可选已下载模型，未下的行禁选
/// 并标注；运行中改语种 = 关开一次会话（新语种即刻生效）。
Future<void> _pickAiLang(BuildContext context, DetailController c) async {
  final manager = AisubModuleManager.instance;
  final store = AiSubModelStore(manager);
  final session = _aiSessionOf(c);
  final picked = await showDialog<String>(
    context: context,
    builder: (ctx) => XpDialog(
      title: '识别语种',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final e in aiSubModelCatalog)
            RadioListTile<String>(
              dense: true,
              value: e.code,
              // ignore: deprecated_member_use
              groupValue: manager.langPref,
              title: Text(e.title, style: const TextStyle(fontSize: 14)),
              subtitle: Text(
                store.isInstalled(e) ? '已下载' : '未下载（到模块页下载）',
                style: const TextStyle(fontSize: 12),
              ),
              onChanged: store.isInstalled(e)
                  ? (v) => Navigator.of(ctx).pop(v)
                  : null,
            ),
        ],
      ),
    ),
  );
  if (picked == null) return;
  final wasRunning = session.isRunning;
  session.setLang(picked);
  if (wasRunning) {
    await session.stop();
    await _toggleAiSub(c);
  }
  _panelSetState?.call(() {});
}

/// 点播整片预生成（aisub 批 P5）：已有缓存 → 直接按普通外挂
/// 字幕加载；没有 → 停掉在跑的实时会话（不双开抢算力），跑预
/// 生成（进度弹窗可取消），落盘后自动加载。生成与缓存键都在
/// 服务层（AiSubPregen），本函数只编排 UI。
Future<void> _generateAiSub(DetailController c) async {
  final url = c.lastPlayUrl;
  if (url == null || url.isEmpty) {
    SmartDialog.showToast('还没开始播放，起播后再预生成');
    return;
  }
  final pregen = AiSubPregen(manager: AisubModuleManager.instance);
  final cached = pregen.cachedSrt(url);
  if (cached != null) {
    await c.loadSubtitleFromPath(cached.path);
    return;
  }
  final session = _aiSessionOf(c);
  if (session.isRunning) await session.stop();
  final count = ValueNotifier<int>(0);
  var cancelled = false;
  unawaited(
    SmartDialog.show(
      clickMaskDismiss: false,
      builder: (_) => AisubPregenDialog(
        cueCount: count,
        onCancel: () => cancelled = true,
      ),
    ),
  );
  try {
    final result = await pregen.generate(
      mediaUrl: url,
      headers: c.lastPlayHeaders,
      onProgress: (n) => count.value = n,
      cancelled: () => cancelled,
    );
    SmartDialog.dismiss();
    SmartDialog.showToast(
      '已生成 ${result.cueCount} 条 AI 字幕'
      '${result.complete ? '' : '（中途断流，部分生成）'}',
    );
    await c.loadSubtitleFromPath(result.file.path);
  } on AiSubPregenException catch (e) {
    SmartDialog.dismiss();
    SmartDialog.showToast(e.message);
  } catch (_) {
    SmartDialog.dismiss();
    SmartDialog.showToast('预生成失败，请稍后重试');
  }
}

/// 显示方式选择（原文/译文/双语）：会话即时重推并回写缺省。
Future<void> _pickAiMode(BuildContext context, DetailController c) async {
  final session = _aiSessionOf(c);
  final picked = await showDialog<AiSubDisplayMode>(
    context: context,
    builder: (ctx) => XpDialog(
      title: 'AI 字幕显示方式',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (mode, label) in [
            (AiSubDisplayMode.original, '原文'),
            (AiSubDisplayMode.translated, '译文（没译出时回退原文）'),
            (AiSubDisplayMode.bilingual, '双语（译文在上）'),
          ])
            RadioListTile<AiSubDisplayMode>(
              dense: true,
              value: mode,
              // ignore: deprecated_member_use
              groupValue: session.displayMode,
              title: Text(label, style: const TextStyle(fontSize: 14)),
              onChanged: (v) => Navigator.of(ctx).pop(v),
            ),
        ],
      ),
    ),
  );
  if (picked == null) return;
  session.setDisplayMode(picked);
  _panelSetState?.call(() {});
}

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
        // AI 实时字幕的 live 条目不在普通外挂行里列（归下方 AI 段
        // 展示与控制，aisub 批共存口径）。
        final externals = sub.entries
            .where((e) => e.id != AiSubSession.liveEntryId)
            .toList();
        final aiManager = AisubModuleManager.isRegistered
            ? AisubModuleManager.instance
            : null;
        final aiActive = aiManager?.active.value ?? false;
        final aiSession = aiActive ? _aiSessionOf(c) : null;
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
          // AI 字幕段（模块启用时才注册，aisub 批）
          if (aiActive) ...{
            'sheet.sub.ai.toggle': () => _toggleAiSub(c),
            'sheet.sub.ai.lang': () {
              final ctx = _panelCtx ?? context;
              _pickAiLang(ctx, c);
            },
            'sheet.sub.ai.mode': () {
              final ctx = _panelCtx ?? context;
              _pickAiMode(ctx, c);
            },
            'sheet.sub.ai.page': () {
              final ctx = _panelCtx ?? context;
              Navigator.of(ctx).pop();
              Navigator.of(ctx).push(MaterialPageRoute(
                  builder: (_) => const AisubModulePage()));
            },
            'sheet.sub.ai.generate': () => _generateAiSub(c),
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
            // AI 实时字幕段（aisub 模块启用时才出现）：开关/语种/
            // 显示方式/模块页入口；状态行读会话 Rx（识别中/未配
            // 翻译/停因），与普通轨道互斥共存（开 AI 即占激活位，
            // 改选其它轨会话自停）。
            if (aiActive && aiSession != null) ...[
              const Divider(height: 6),
              SwitchListTile(
                dense: true,
                secondary: const Icon(Icons.auto_awesome, size: 20),
                title: const Text('AI 实时字幕', style: TextStyle(fontSize: 14)),
                subtitle: Text(
                  aiSession.isRunning
                      ? aiSession.statusText.value
                      : (aiSession.statusText.value.isNotEmpty
                          ? aiSession.statusText.value
                          : '本机识别语音 · 在线译中文'),
                  style: const TextStyle(fontSize: 12),
                ),
                value: aiSession.isRunning,
                onChanged: (_) => _toggleAiSub(c),
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.language, size: 20),
                title:
                    const Text('识别语种', style: TextStyle(fontSize: 14)),
                trailing: Text(
                  aiSubModelByCode(aiManager?.langPref ?? '')?.title ?? '',
                  style: const TextStyle(fontSize: 13),
                ),
                onTap: () => _pickAiLang(context, c),
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.translate, size: 20),
                title:
                    const Text('显示方式', style: TextStyle(fontSize: 14)),
                trailing: Text(
                  switch (aiSession.displayMode) {
                    AiSubDisplayMode.original => '原文',
                    AiSubDisplayMode.translated => '译文',
                    AiSubDisplayMode.bilingual => '双语',
                  },
                  style: const TextStyle(fontSize: 13),
                ),
                onTap: () => _pickAiMode(context, c),
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.tune_outlined, size: 20),
                title: const Text('AI 字幕设置（模型/翻译接口）',
                    style: TextStyle(fontSize: 14)),
                onTap: () {
                  Navigator.of(context).pop();
                  Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => const AisubModulePage()));
                },
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.movie_creation_outlined, size: 20),
                title: const Text('预生成整片 AI 字幕',
                    style: TextStyle(fontSize: 14)),
                subtitle: Text(
                  c.lastPlayUrl != null &&
                          AiSubPregen(manager: aiManager!)
                                  .cachedSrt(c.lastPlayUrl!) !=
                              null
                      ? '已预生成 · 点按加载'
                      : '整片识别翻译存下来，重播直接用（长片耗时较久）',
                  style: const TextStyle(fontSize: 12),
                ),
                onTap: () => _generateAiSub(c),
              ),
            ],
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
