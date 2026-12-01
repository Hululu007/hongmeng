import 'dart:async' show unawaited;

// material_ui fork 的 Theme 是独立 InheritedWidget：flutter/material 的
// Theme.of 拿不到主题会回落 M3 默认紫（深色下面板仍白底），主题相关组件必须走 material_ui
import 'package:material_ui/material_ui.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart' show Obx;

import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/common/widgets/side_panel.dart';
import 'package:ds_player/pages/detail/binge_mode.dart' show BingeMode;
import 'package:ds_player/pages/detail/detail_controller.dart';
import 'package:ds_player/pages/detail/widgets/cover_viewer.dart'
    show saveCoverToGallery;
import 'package:ds_player/pages/detail/widgets/decoder_mode_sheet.dart';
import 'package:ds_player/plugin/player_kernel/exo_kernel.dart';
import 'package:ds_player/plugin/player_kernel/kernel_settings.dart';
import 'package:ds_player/plugin/player_kernel/panel_form.dart'
    show playerPanelUsesSideSheet;
import 'package:ds_player/plugin/player_kernel/kernel_view.dart' show kernelIdOf;
import 'package:ds_player/plugin/player_kernel/widgets/kernel_switch_sheet.dart'
    show showKernelSwitchSheet;
import 'package:ds_player/plugin/player_kernel/models/video_fit_type.dart';
import 'package:ds_player/plugin/player_kernel/player_kernel.dart';
import 'package:ds_player/services/player/background_play.dart';
import 'package:ds_player/services/gateway/fixad_m3u8.dart' show FixAdService;
import 'package:ds_player/services/infra/sleep_timer.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_key.dart';
import 'package:ds_player/utils/storage_pref.dart';

/// 播放器面板回调契约已下沉内核层（P0-2：内核 7 文件不再反向 import
/// 宿主 UI）；此处 import+export 透出，宿主侧消费方（detail_page）import 不变。
import 'package:ds_player/plugin/player_kernel/player_sheet_callbacks.dart';
export 'package:ds_player/plugin/player_kernel/player_sheet_callbacks.dart';

import 'package:ds_player/pages/detail/widgets/cast_sheet.dart'
    show showCastSheet;
import 'package:ds_player/pages/detail/widgets/danmaku_pool_sheet.dart'
    show showDanmakuPoolSheet;
import 'package:ds_player/pages/detail/widgets/danmaku_settings_sheet.dart'
    show showDanmakuSettingsSheet;
import 'package:ds_player/pages/detail/widgets/play_link_dialog.dart'
    show showPlayLinkDialog;
import 'package:ds_player/pages/detail/widgets/sub_sheet.dart'
    show showSubSheet;
import 'package:ds_player/pages/detail/widgets/sub_style_sheet.dart'
    show showSubStyleSheet;
/// 构造宿主侧面板回调组（detail_page buildKernelView 消费）
PlayerSheetCallbacks buildPlayerSheetCallbacks(
  BuildContext context,
  DetailController c,
) {
  return PlayerSheetCallbacks(
    showSettings: () => showPlayerSettingsSheet(context, c),
    showDanmakuList: () => showDanmakuPoolSheet(context, c),
    showDanmakuSettings: () => showDanmakuSettingsSheet(context, c),
    showCast: () => showCastSheet(context, c),
    // 横屏全屏顶栏字幕钮入口（2026-10-10）：与三点面板「字幕轨道」同源
    showSubtitle: () => showSubSheet(context, c),
  );
}

/// 刷剧条目可否显示（§3.1 入口 B）：标准全屏内不显示（不叠两级形态），
/// 其余形态复用 [BingeMode.blockReason] 的同一套守卫（开关/源类型/形态/
/// 线路/内核），避免面板与胶囊两处判定漂移
bool _canShowBingeEntry(DetailController c) =>
    !(c.player?.isFullScreen.value ?? false) && BingeMode.blockReason(c) == null;

/// 面板「播放内核」入口：先关设置面板，再用 **Navigator 自己的 context**
/// 弹内核面板。
/// 这里不能用入口 context 弹新面板：pop 之后该 element 正在 deactivate，
/// `showModalBottomSheet` 找 Navigator / 之后的 onPick 都会踩
/// 「Looking up a deactivated widget's ancestor」→ 表现为选了内核没反应
/// （2026-10-18 真机实锤）。`nav.context` 挂在整个 Navigator 上，恒有效。
void _openKernelSheet(BuildContext panelContext, DetailController c) {
  final nav = Navigator.of(panelContext);
  final k = c.player;
  // 与设置面板同一判据（共享纯函数，勿在此另写一套）
  final landscapeFs = playerPanelUsesSideSheet(
    fullScreen: k?.isFullScreen.value ?? false,
    viewport: MediaQuery.sizeOf(panelContext),
  );
  nav.pop();
  showKernelSwitchSheet(
    nav.context,
    current: kernelIdOf(k!),
    fullScreen: landscapeFs,
    // 面板内部先 pop 自己再回调，这里只做切换动作
    onPick: (target) => unawaited(c.switchKernel(target)),
  );
}

/// 面板「播放内核」条目可否显示（2026-10-18）：电视场景内核由电视页
/// 自己的切换链管理，面板只服务点播/阅读等详情场景；内核实例必须存在。
bool _canSwitchKernel(DetailController c) {
  final k = c.player;
  return k != null && !k.isLive;
}

/// 三点设置面板（2026-10-19 溯源核定：本仓自研——showAppSheetBox/side_panel
/// 自研基座 + 自有 service/特性条目）：
/// 「播放器」节（kernel_settings 构造，内核通用）+「片源」节（宿主回调）。
/// 亮色主题跟随详情页（不抄 B 站黑），条目变更 setState 实时反映。
/// 面板打开期间以 `sheet` owner 注册语义 id（DebugAutomation 可点验），
/// 关闭即解绑。
bool _settingsSheetOpen = false;

Future<void> showPlayerSettingsSheet(
  BuildContext context,
  DetailController c, {
  /// 刷剧形态（docs/ui/BINGE-WATCH-DESIGN.md §3.1）：true = 本面板由刷剧
  /// chrome 打开，底部显示「退出刷剧模式」；false（默认）= 内嵌态显示
  /// 「进入刷剧模式」，标准全屏内两者都不显示（不叠两级形态）
  bool binge = false,
  /// 刷剧退出回调（chrome 注入页面 onExit；null 回退内核注册的退全屏）
  VoidCallback? onExitBinge,
}) async {
  // 防重入：连点 more 会叠加面板（pop 一次关不完）
  if (_settingsSheetOpen) return;
  _settingsSheetOpen = true;
  final kernel = c.player;
  // 去广告开关置灰判定：打开前异步查一次（本地探测毫秒级，二次起
  // 命中 QjsPluginManager 内部缓存），面板渲染时状态已就绪
  final fixadAvail = await FixAdService.instance.availability();
  if (!context.mounted) {
    _settingsSheetOpen = false;
    return;
  }
  UiActions.bindScope('sheet', {
    'sheet.sleep': () {
      Navigator.of(context).pop();
      sleepTimerService.showScheduleExitDialog(
        context,
        isLive: c.player?.isLive ?? false,
      );
    },
    'sheet.play_url': () => showPlayLinkDialog(context, c),
    // 智能去广告（FIXAD-M3U8-DESIGN）：tap 即 toggle；不可用态不注册
    //（自动化 id 缺失 = 不可用语义一致）
    if (fixadAvail.usable)
      'sheet.fixad': () {
        Navigator.of(context).pop();
        c.setM3u8FixAd(!Pref.m3u8FixAd);
      },
    // 极速播放（2026-10-17）：tap 即 toggle（mediaProxy 探活失败也允许
    // 开启——播放侧静默回直连，装好插件下次起播自然生效）
    'sheet.fast_play': () {
      Navigator.of(context).pop();
      c.setFastPlay(!Pref.fastPlay);
    },
    'sheet.reload': () {
      Navigator.of(context).pop();
      SmartDialog.showToast('正在重载');
      c.playEpisode(
        c.lineIndex.value,
        c.episodeIndex.value,
        keepPosition: true,
      );
    },
    'sheet.save_cover': () {
      Navigator.of(context).pop();
      unawaited(saveCoverToGallery(c.vod.vodPic));
    },
    'sheet.danmaku_list': () {
      Navigator.of(context).pop();
      showDanmakuPoolSheet(context, c);
    },
    'sheet.danmaku_settings': () {
      Navigator.of(context).pop();
      showDanmakuSettingsSheet(context, c);
    },
    // 字幕入口（仅非电视且能力位真时注册——条目同口径显隐）
    if (kernel != null &&
        !kernel.isLive &&
        kernel.capabilities.subtitle) ...{
      'sheet.subtitle': () {
        Navigator.of(context).pop();
        showSubSheet(context, c);
      },
      'sheet.subtitle_style': () {
        Navigator.of(context).pop();
        showSubStyleSheet(context, c);
      },
    },
    'sheet.preload': () {
      final on = !Pref.preloadNextEpisode;
      GStorage.setting.put(SettingBoxKey.preloadNextEpisode, on);
      SmartDialog.showToast(on ? '已开启预加载下一集' : '已关闭预加载下一集');
    },
    if (kernel case final PlayerKernel k?) ...{
      // 翻转/听视频 id 挂载与否随内核能力位（面板条目同口径显隐）
      if (k.capabilities.flip) ...{
        'sheet.flip_x': () => k.flipX.value = !k.flipX.value,
        'sheet.flip_y': () => k.flipY.value = !k.flipY.value,
      },
      if (k.capabilities.listenVideo)
        'sheet.listen': () => k.setOnlyPlayAudio(!k.onlyPlayAudio.value),
      // 画面比例：自动化循环切换（面板条目本体是枚举对话框）
      if (k.capabilities.videoFit)
        'sheet.video_fit': () {
          const list = VideoFitType.values;
          final i = list.indexOf(k.videoFit.value);
          k.toggleVideoFit(list[(i + 1) % list.length]);
        },
    },
    'sheet.background': () {
      final on = !Pref.backgroundPlay;
      GStorage.setting.put(SettingBoxKey.backgroundPlay, on);
      if (kernel != null &&
          kernel.continuePlayInBackground.value != on) {
        kernel.setContinuePlayInBackground();
      }
      // FGS 跟随开关（播放中切开关须即时启停保活服务，同 kernel_settings）
      on ? BackgroundPlay.startIfEnabled() : BackgroundPlay.stop();
      SmartDialog.showToast(on ? '后台播放已开启' : '后台播放已关闭');
    },
    // 刷剧模式条目（§3.1 入口 B）：只有可显示时才注册 id
    if (binge || _canShowBingeEntry(c)) ...{
      'sheet.binge': () {
        Navigator.of(context).pop();
        if (binge) {
          (onExitBinge ?? c.player?.onExitFullScreenRequest)?.call();
        } else {
          unawaited(BingeMode.enter(c));
        }
      },
    },
    // E3 解码方式（docs/player/EXO-DECODER-MODE-DESIGN.md §5）：仅 Exo 内核显示
    if (kernel is ExoKernel)
      'sheet.decoder': () => showDecoderModeSheet(context, c),
    // 播放内核（与条目本体同口径；自动化按语义 id 驱动，禁坐标盲点）
    if (_canSwitchKernel(c)) 'sheet.kernel': () => _openKernelSheet(context, c),
  });
  try {
    // 面板形态：横屏全屏 = 右侧滑入面板，其余（含刷剧）一律底部弹层。
    // 判据收敛在 playerPanelUsesSideSheet（只看屏幕宽高比，绝不看视频
    // 方向——刷剧里横屏剧也是竖屏页面播放，用 isVertical 会误判，
    // 2026-10-18 用户实截实锤）
    final useSidePanel = playerPanelUsesSideSheet(
      fullScreen: kernel?.isFullScreen.value ?? false,
      viewport: MediaQuery.sizeOf(context),
      binge: binge,
    );
    if (useSidePanel) {
      await showSidePanel(
        context,
        builder: (_) => StatefulBuilder(
          builder: (panelContext, setState) =>
              _settingsList(panelContext, c, setState,
                  fixadAvail: fixadAvail,
                  binge: binge,
                  onExitBinge: onExitBinge),
        ),
      );
    } else {
      await showAppSheetBox<void>(
        context,
        builder: (sheetContext) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              // 祖先查找用 sheet 自己的 context（外层 context 属控制栏
              // 子树，控制栏自动隐藏后即 deactivated，rebuild 必炸）
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.65,
            ),
            child: StatefulBuilder(
              builder: (sheetContext, setState) =>
                  _settingsList(sheetContext, c, setState,
                      fixadAvail: fixadAvail,
                      binge: binge,
                      onExitBinge: onExitBinge),
            ),
          ),
        ),
      );
    }
  } finally {
    _settingsSheetOpen = false;
    UiActions.unbindOwner('sheet');
  }
}

/// 面板内容（底部弹层/右侧面板共用）
Widget _settingsList(
  BuildContext context,
  DetailController c,
  StateSetter setState, {
  required ({bool usable, String? reason}) fixadAvail,
  bool binge = false,
  VoidCallback? onExitBinge,
}) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 8),
        children: [
          if (c.player != null) ...[
            _sectionTitle('播放器'),
            // 内核通用条目构造（内核分叉集中在
            // player_kernel 层，Exo 时内核专属项自动隐藏）
            ...buildPlayerSection(
              context,
              kernel: c.player!,
              refresh: () => setState(() {}),
              repeatMode: c.repeatMode.value,
              onSelectRepeatMode: c.selectRepeatMode,
              onEditSkip: c.editSkipPrompt,
              skipLabel: '片头 ${c.headSkip}s / 片尾 ${c.tailSkip}s',
            ),
            // 刷剧模式条目（§3.1 入口 B）：内嵌=进入 / 刷剧=退出 /
            // 标准全屏=不显示（全屏里再叠一层刷剧 = 两级形态，拒绝）
            if (binge || _canShowBingeEntry(c))
              ListTile(
                dense: true,
                leading: const Icon(Icons.smart_display_outlined, size: 20),
                title: Text(
                  binge ? '退出刷剧模式' : '进入刷剧模式',
                  style: const TextStyle(fontSize: 14),
                ),
                subtitle: Text(
                  binge ? '返回详情页继续播放' : '竖屏沉浸连刷：滑动切集 · 轻量 chrome',
                  style: const TextStyle(fontSize: 12),
                ),
                onTap: () {
                  Navigator.of(context).pop();
                  if (binge) {
                    (onExitBinge ?? c.player?.onExitFullScreenRequest)?.call();
                  } else {
                    unawaited(BingeMode.enter(c));
                  }
                },
              ),
            // 播放内核（2026-10-18 用户实截：竖屏三点菜单里没有内核切换，
            // 只有全屏底栏那个纯图标的下拉有）：与底栏内核钮同源同语义——
            // 面板只弹选择器，选择经 c.switchKernel 收口（快照/续播/回退
            // 全在 KernelSwitcher）
            if (_canSwitchKernel(c))
              ListTile(
                dense: true,
                leading: const Icon(Icons.memory, size: 20),
                title: const Text('播放内核', style: TextStyle(fontSize: 14)),
                subtitle: Text(
                  '当前：${kernelIdOf(c.player!).label}',
                  style: const TextStyle(fontSize: 12),
                ),
                onTap: () => _openKernelSheet(context, c),
              ),
            // E3 解码方式（仅 Exo；docs/player/EXO-DECODER-MODE-DESIGN.md §5）
            if (c.player is ExoKernel)
              DecoderModeTile(context: context, controller: c),
          ],
          // 字幕分节（SUBTITLE-DESIGN.md §7.1，与弹幕分节对称；电视无字幕
          // 场景隐藏，三内核 capabilities.subtitle 恒 true）
          if (c.player != null &&
              !c.player!.isLive &&
              c.player!.capabilities.subtitle) ...[
            _sectionTitle('字幕'),
            ListTile(
              dense: true,
              leading: const Icon(Icons.subtitles, size: 20),
              title: const Text('字幕轨道', style: TextStyle(fontSize: 14)),
              subtitle: Obx(() => Text(
                    _subtitleActiveLabel(c),
                    style: const TextStyle(fontSize: 12),
                  )),
              onTap: () {
                Navigator.of(context).pop();
                showSubSheet(context, c);
              },
            ),
            ListTile(
              dense: true,
              leading: const Icon(Icons.font_download_outlined, size: 20),
              title: const Text('字幕样式', style: TextStyle(fontSize: 14)),
              onTap: () {
                Navigator.of(context).pop();
                showSubStyleSheet(context, c);
              },
            ),
          ],
          _sectionTitle('片源'),
          ..._sourceSection(context, c, setState, fixadAvail: fixadAvail),
        ],
      );

/// 三点面板「字幕轨道」行的状态副标题（选中轨名，关=未挂载）
String _subtitleActiveLabel(DetailController c) {
  final active = c.subtitle.active.value;
  final embedded = c.subtitle.embedded;
  if (active != null) return active.name;
  final selectedEmbedded =
      embedded.where((e) => e.selected).firstOrNull;
  if (selectedEmbedded != null) return selectedEmbedded.name;
  return '关闭';
}

Widget _sectionTitle(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            text,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
          ),
          const Divider(height: 6),
        ],
      ),
    );

List<Widget> _sourceSection(
  BuildContext context,
  DetailController c,
  StateSetter setState, {
  required ({bool usable, String? reason}) fixadAvail,
}) {
  final result = c.currentPlayResult.value;

  return [
    // 选择画质（无多画质源不显示）
    if (result != null && result.qualities.isNotEmpty)
      ListTile(
        dense: true,
        leading: const Icon(Icons.hd_outlined, size: 20),
        title: const Text('选择画质', style: TextStyle(fontSize: 14)),
        subtitle: Text(
          '当前：${result.qualities[c.qualityIndex.value.clamp(0, result.qualities.length - 1)].name}',
          style: const TextStyle(fontSize: 12),
        ),
        onTap: () async {
          final navigator = Navigator.of(context);
          final picked = await showDialog<int>(
            context: context,
            builder: (context) => SimpleDialog(
              title: const Text('选择画质', style: TextStyle(fontSize: 16)),
              children: [
                for (var i = 0; i < result.qualities.length; i++)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(context, i),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            result.qualities[i].name,
                            style: TextStyle(
                              fontSize: 14,
                              color: i == c.qualityIndex.value
                                  ? Theme.of(context).colorScheme.primary
                                  : null,
                              fontWeight: i == c.qualityIndex.value
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                        if (i == c.qualityIndex.value)
                          Icon(
                            Icons.check,
                            size: 18,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          );
          if (picked != null) {
            // 需要看到画面切换，先关面板
            navigator.pop();
            await c.switchQuality(picked);
          }
        },
      ),

    // 播放地址（url + headers 只读展示，复制链接/复制 JSON）
    if (result != null && result.url.isNotEmpty)
      ListTile(
        dense: true,
        leading: const Icon(Icons.link, size: 20),
        title: const Text('播放地址', style: TextStyle(fontSize: 14)),
        subtitle: const Text(
          '当前直链与请求头（只读）',
          style: TextStyle(fontSize: 12),
        ),
        onTap: () => showPlayLinkDialog(context, c),
      ),

    // 重载视频（保进度重解析）
    ListTile(
      dense: true,
      leading: const Icon(Icons.refresh_outlined, size: 20),
      title: const Text('重载视频', style: TextStyle(fontSize: 14)),
      onTap: () {
        Navigator.of(context).pop();
        SmartDialog.showToast('正在重载');
        c.playEpisode(
          c.lineIndex.value,
          c.episodeIndex.value,
          keepPosition: true,
        );
      },
    ),

    // 预加载下一集（提前解析下一集直链缓存，切集免解析等待；
    // 开关关闭后 _prefetchNext 入口直接短路）
    SwitchListTile(
      dense: true,
      secondary: const Icon(Icons.skip_next_outlined, size: 20),
      title: const Text('预加载下一集', style: TextStyle(fontSize: 14)),
      subtitle: const Text(
        '提前解析下一集地址，切集免等待（仅直链源生效）',
        style: TextStyle(fontSize: 12),
      ),
      value: Pref.preloadNextEpisode,
      onChanged: (v) {
        GStorage.setting.put(SettingBoxKey.preloadNextEpisode, v);
        setState(() {});
      },
    ),

    // 智能去广告（FIXAD-M3U8-DESIGN）：m3u8 点播清单经本机网关 /fixad 由
    // qjs 引擎清洗，开/关时在播 m3u8 保进度重载。qjs 不可用置灰（路由侧
    // 302 透传保播放，但置灰防用户误以为已生效）
    SwitchListTile(
      dense: true,
      secondary: const Icon(Icons.auto_fix_high_outlined, size: 20),
      title: const Text('智能去广告', style: TextStyle(fontSize: 14)),
      subtitle: Text(
        fixadAvail.usable
            ? 'm3u8 点播去除贴片广告；可能影响弹幕时间轴'
            : (fixadAvail.reason ?? '需安装 QJS 引擎插件'),
        style: const TextStyle(fontSize: 12),
      ),
      value: Pref.m3u8FixAd,
      onChanged: fixadAvail.usable
          ? (v) {
              // 面板先收起（在播 m3u8 会触发保进度重载，页面进 resolving 态）
              Navigator.of(context).pop();
              setState(() {});
              c.setM3u8FixAd(v);
            }
          : null,
    ),

    // 极速播放（2026-10-17 用户需求）：点播直链经 mediaProxy 插件（市场
    // 「媒体代理服务」）代理加速——起播前 health 探活通过才走（探活失败
    // 静默直连）；开/关时在播保进度重载。仅点播（电视页不走）。
    // **m3u8/HLS 清单豁免走源直链**（2026-10-17 用户拍板：清单本身只有
    // 几 KB 无加速收益，真流量在分片且分片按清单相对地址解析，套代理会
    // 改基准 → 404）
    SwitchListTile(
      dense: true,
      secondary: const Icon(Icons.speed_outlined, size: 20),
      title: const Text('极速播放', style: TextStyle(fontSize: 14)),
      subtitle: const Text(
        '经本地媒体代理加速播放（需 mediaProxy 插件，自动探活）· m3u8/HLS 走源直链',
        style: TextStyle(fontSize: 12),
      ),
      value: Pref.fastPlay,
      onChanged: (v) {
        // 面板先收起（在播触发保进度重载，页面进 resolving 态）
        Navigator.of(context).pop();
        setState(() {});
        c.setFastPlay(v);
      },
    ),

    // 保存封面（下载海报到相册，用户裁决：不偷换成截图）
    ListTile(
      dense: true,
      leading: const Icon(Icons.image_outlined, size: 20),
      title: const Text('保存封面', style: TextStyle(fontSize: 14)),
      subtitle: const Text('下载海报到相册', style: TextStyle(fontSize: 12)),
      onTap: () {
        Navigator.of(context).pop();
        unawaited(saveCoverToGallery(c.vod.vodPic));
      },
    ),

    // 定时关闭（sleepTimerService 面板：预设/自定义/等待播完/双动作模式）
    ListTile(
      dense: true,
      leading: const Icon(Icons.hourglass_top_outlined, size: 20),
      title: const Text('定时关闭', style: TextStyle(fontSize: 14)),
      subtitle: Obx(
        () => Text(
          sleepTimerService.remainingLabel.value.isEmpty
              ? '关闭'
              : sleepTimerService.remainingLabel.value,
          style: const TextStyle(fontSize: 12),
        ),
      ),
      onTap: () {
        Navigator.of(context).pop();
        sleepTimerService.showScheduleExitDialog(
          context,
          isLive: c.player?.isLive ?? false,
        );
      },
    ),

    // 弹幕列表 / 弹幕快捷设置：列表恒可点——零弹幕正是需要手动搜索的场景
    //（danmu-search），置灰会把用户锁死在「没弹幕」里
    ListTile(
      dense: true,
      leading: const Icon(Icons.format_list_bulleted, size: 20),
      title: const Text('弹幕列表', style: TextStyle(fontSize: 14)),
      onTap: () {
        Navigator.of(context).pop();
        showDanmakuPoolSheet(context, c);
      },
    ),
    ListTile(
      dense: true,
      leading: const Icon(Icons.subtitles_outlined, size: 20),
      title: const Text('弹幕设置', style: TextStyle(fontSize: 14)),
      onTap: () {
        Navigator.of(context).pop();
        showDanmakuSettingsSheet(context, c);
      },
    ),
  ];
}

/// 播放链接信息弹窗：详情页海报下「链接」钮与播放器「播放地址」共用入口
/// （todo9 追加：两处弹层统一，布局卡片式分块）。展示选集链接/解析链路/
/// 视频直链/请求头，每段独立复制；直链未就绪时显示状态文案。

/// 弹幕列表面板：顶栏「弹幕列表 + 搜索 + 刷新」，行 = 时间 + 文本，
/// 长按复制；点击行 seek 到该弹幕时间点并关面板。
/// 零弹幕时不再拒开（danmu-search）：空态给「手动搜索匹配」引导。
