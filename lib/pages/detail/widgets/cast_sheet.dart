/// DLNA 投屏两态 sheet（docs/player/DLNA-CAST-DESIGN.md §4，原型 26）：
/// 设备列表态 ⇄ 控制面板态（会话 active 直达面板）。app_sheet 基座 +
/// 设备数多时限高滚动（sheetScrollBody）；UiActions id：`cast.refresh` /
/// `cast.device.<n>` / `cast.toggle` / `cast.seek` / `cast.disconnect`。
/// sheet 内祖先查找一律用 builder 自己的 context（player_settings_sheet
/// 红屏铁律）；入口函数体并发守卫（showQueueSheet 范式）。
library;

import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/pages/common/focus/ds_focusable.dart';
import 'package:ds_player/pages/detail/detail_controller.dart';
import 'package:ds_player/services/cast/cast_service.dart';
import 'package:ds_player/services/cast/upnp_device.dart'
    show CastTransportState;
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

// 审计 A：函数体守卫覆盖三通道（UI 手势/UiActions/adb）防重复弹出
bool _showing = false;

Future<void> showCastSheet(BuildContext context, DetailController c) {
  if (_showing) return Future.value();
  _showing = true;
  // 守卫复位必须 whenComplete：函数在 await 完成前就返回了 Future
  return showAppSheetBox<void>(
    context,
    backgroundColor: AppColors.bgSurface,
    builder: (sheetContext) => _CastSheet(controller: c),
  ).whenComplete(() => _showing = false);
}

class _CastSheet extends StatefulWidget {
  const _CastSheet({required this.controller});

  final DetailController controller;

  @override
  State<_CastSheet> createState() => _CastSheetState();
}

class _CastSheetState extends State<_CastSheet> {
  final CastService cast = CastService.to;

  /// 自动化设备槽位上限（`cast.device.<n>`，n<devices.length 才生效）
  static const _deviceSlots = 10;

  /// 拖动中的本地进度（秒）；null = 跟随轮询回填
  double? _dragValue;

  @override
  void initState() {
    super.initState();
    // 首开自动扫一轮；active 会话直达面板态不重扫（§4）
    if (!cast.active && cast.devices.isEmpty) {
      cast.scan();
    }
    _bindActions();
  }

  @override
  void dispose() {
    UiActions.unbindOwner('cast');
    super.dispose();
  }

  void _bindActions() {
    UiActions.bindScope('cast', {
      'cast.refresh': cast.scan,
      // 动态设备列表：固定 0..9 槽运行时判界（闭包读 service 现值）
      for (var i = 0; i < _deviceSlots; i++)
        'cast.device.$i': () => _pickDeviceAt(i),
      'cast.toggle': cast.toggle,
      // 自动化验证 Seek 链路：前进 60s（触摸路径是拖动条，等价动作）
      'cast.seek': () {
        final total = cast.durationMs.value;
        if (total > 0) {
          cast.seekTo((cast.positionMs.value + 60000).clamp(0, total));
        }
      },
      'cast.disconnect': () {
        cast.disconnect();
        if (mounted) Navigator.of(context).pop();
      },
    });
  }

  void _pickDeviceAt(int i) {
    if (i >= cast.devices.length) return;
    _castTo(cast.devices[i]);
  }

  Future<void> _castTo(CastDevice target) async {
    final c = widget.controller;
    final url = c.lastPlayUrl;
    if (url == null) {
      SmartDialog.showToast('当前没有可投屏的视频');
      return;
    }
    final ok = await cast.castTo(
      target,
      url: url,
      headers: c.lastPlayHeaders,
      displayTitle: c.castDisplayTitle,
      // 会话归属页 + 片 id：联动层区分「本页切集换投」「重进同片接管」
      // 「新页起播断投」
      owner: c,
      castVodId: c.vod.vodId,
    );
    if (!mounted) return;
    if (ok) {
      // 投上即停本地（§6）：PiP 态先退由 stopLocalForCast 内部处置
      widget.controller.stopLocalForCast();
    } else {
      SmartDialog.showToast('投屏失败，请检查设备与网络后重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Obx(
      () {
        final casting =
            cast.linkState.value != CastLinkState.idle &&
            cast.device.value != null;
        return SafeArea(
          top: false,
          child: sheetScrollBody(
            context,
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
              child: casting ? _buildPanel() : _buildDeviceList(),
            ),
          ),
        );
      },
    );
  }

  // ================= 设备列表态（原型 B/D 屏） =================

  Widget _buildDeviceList() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sheetHeader(
          title: '投屏到设备',
          subtitle: 'DLNA / UPnP · MediaRenderer',
          trailing: _refreshBtn(),
        ),
        Obx(
          () {
            final scanning = cast.scanning.value;
            final devices = cast.devices;
            if (devices.isEmpty) {
              return scanning ? _scanHint() : _emptyGuide();
            }
            return Column(
              children: [
                if (scanning) _scanHint(),
                for (var i = 0; i < devices.length; i++)
                  _deviceCard(i, devices[i]),
              ],
            );
          },
        ),
        const SizedBox(height: 10),
        Text(
          '选择设备后，当前视频将投至设备播放，本机停止解码\n请确保手机与设备连接同一 Wi-Fi',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 11,
            height: 1.7,
            color: AppColors.text3,
          ),
        ),
      ],
    );
  }

  Widget _scanHint() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Row(
      children: [
        SizedBox(
          width: 13,
          height: 13,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: AppColors.primary,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '正在扫描局域网设备…',
          style: TextStyle(fontSize: 12, color: AppColors.text2),
        ),
      ],
    ),
  );

  Widget _deviceCard(int index, CastDevice d) => Padding(
    padding: const EdgeInsets.only(bottom: 9),
    // TV：设备卡（DsFocusable 焦点视觉 + OK 投屏，2026-10-07 二期）
    child: DsFocusable(
      onActivate: () => _castTo(d),
      borderRadius: 14,
      child: Material(
        color: AppColors.bgHover,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _castTo(d),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(Icons.tv, size: 21, color: AppColors.primary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        d.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${d.host} · MediaRenderer:1',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: AppColors.text3,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, size: 18, color: AppColors.text3),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _emptyGuide() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 26, horizontal: 10),
    child: Column(
      children: [
        Container(
          width: 74,
          height: 74,
          decoration: BoxDecoration(
            color: AppColors.bgHover,
            shape: BoxShape.circle,
          ),
          child: Icon(Icons.tv_off, size: 34, color: AppColors.text3),
        ),
        const SizedBox(height: 14),
        const Text(
          '未发现可投屏设备',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          '· 确认手机与电视 / 盒子连接同一个 Wi-Fi\n'
          '· 确认设备已开启投屏服务（如当贝「当贝投屏」）\n'
          '· 若路由器开启了 AP 隔离，请关闭后重试',
          style: TextStyle(fontSize: 12, height: 1.8, color: AppColors.text2),
        ),
        const SizedBox(height: 16),
        // TV：重新扫描（DsFocusable 焦点视觉 + OK）
        DsFocusable(
          onActivate: cast.scan,
          borderRadius: 22,
          child: Material(
            color: AppColors.primary,
            borderRadius: BorderRadius.circular(22),
            child: InkWell(
              borderRadius: BorderRadius.circular(22),
              onTap: cast.scan,
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 30, vertical: 10),
                child: Text(
                  '重新扫描',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );

  // ================= 控制面板态（原型 C 屏） =================

  Widget _buildPanel() {
    return Obx(
      () {
        final d = cast.device.value!;
        final error = cast.linkState.value == CastLinkState.error;
        return Container(
          padding: const EdgeInsets.fromLTRB(14, 16, 14, 18),
          decoration: BoxDecoration(
            border: Border.all(color: AppColors.border),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '连接设备：${d.name}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          error ? '设备连接已断开' : _stateText(),
                          style: TextStyle(
                            fontSize: 11,
                            color: error ? AppColors.danger : AppColors.success,
                          ),
                        ),
                      ],
                    ),
                  ),
                  _powerBtn(),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                cast.title.value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: AppColors.text2),
              ),
              const SizedBox(height: 14),
              _progressRow(),
              const SizedBox(height: 6),
              Center(child: _playButton()),
            ],
          ),
        );
      },
    );
  }

  String _stateText() => switch (cast.transportState.value) {
    CastTransportState.playing => '投屏中 · 电视正在播放',
    CastTransportState.pausedPlayback => '投屏中 · 已暂停',
    CastTransportState.transitioning => '投屏中 · 缓冲中…',
    _ => '投屏中',
  };

  Widget _powerBtn() => SizedBox(
    width: 38,
    height: 38,
    // TV：断开投屏（DsFocusable 焦点视觉 + OK）
    child: DsFocusable(
      showBadge: false,
      borderRadius: 19,
      onActivate: () {
        cast.disconnect();
        if (mounted) Navigator.of(context).pop();
      },
      child: Material(
        color: Colors.transparent,
        shape: CircleBorder(
          side: BorderSide(color: AppColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            cast.disconnect();
            if (mounted) Navigator.of(context).pop();
          },
          child: Icon(
            Icons.power_settings_new,
            size: 17,
            color: AppColors.danger,
          ),
        ),
      ),
    ),
  );

  /// 进度行：当前时间 + 拖动条 + 总时长。拖动中用本地值（轮询回填防抖），
  /// 释放发 Seek(REL_TIME)（§4）。
  Widget _progressRow() {
    final position =
        _dragValue ??
        (cast.durationMs.value > 0 ? cast.positionMs.value / 1000 : 0.0);
    final total = cast.durationMs.value / 1000;
    return Column(
      children: [
        Row(
          children: [
            Text(
              _fmtDur(position * 1000),
              style: TextStyle(
                fontSize: 11,
                color: AppColors.text2,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 4,
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 7,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 13,
                  ),
                ),
                child: Slider(
                  value: total > 0 ? position.clamp(0, total) : 0,
                  max: total > 0 ? total : 1,
                  onChanged: total > 0
                      ? (v) => setState(() => _dragValue = v)
                      : null,
                  onChangeEnd: total > 0
                      ? (v) {
                          _dragValue = null;
                          cast.seekTo((v * 1000).round());
                        }
                      : null,
                ),
              ),
            ),
            Text(
              _fmtDur(cast.durationMs.value),
              style: TextStyle(
                fontSize: 11,
                color: AppColors.text2,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _playButton() {
    final playing = cast.transportState.value == CastTransportState.playing;
    return SizedBox(
      width: 54,
      height: 54,
      // TV：投播/暂停主控（DsFocusable 焦点视觉 + OK）
      child: DsFocusable(
        showBadge: false,
        borderRadius: 27,
        onActivate: cast.toggle,
        child: Material(
          color: AppColors.bgHover,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: cast.toggle,
            child: Icon(
              playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
              size: 30,
              color: AppColors.text1,
            ),
          ),
        ),
      ),
    );
  }

  // ================= 公共 =================

  Widget _sheetHeader({
    required String title,
    String? subtitle,
    Widget? trailing,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (subtitle != null)
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 11, color: AppColors.text3),
                ),
            ],
          ),
        ),
        ?trailing,
      ],
    ),
  );

  Widget _refreshBtn() => Obx(
    () {
      final scanning = cast.scanning.value;
      return SizedBox(
        width: 34,
        height: 34,
        // TV：重新扫描（DsFocusable 焦点视觉 + OK）
        child: DsFocusable(
          showBadge: false,
          borderRadius: 17,
          onActivate: scanning ? null : cast.scan,
          child: Material(
            color: Colors.transparent,
            shape: CircleBorder(
              side: BorderSide(color: AppColors.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: scanning ? null : cast.scan,
              child: scanning
                  ? Padding(
                      padding: const EdgeInsets.all(9),
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.primary,
                      ),
                    )
                  : Icon(Icons.refresh, size: 17, color: AppColors.text2),
            ),
          ),
        ),
      );
    },
  );

  String _fmtDur(num ms) {
    final d = Duration(milliseconds: ms.round());
    final h = d.inHours;
    final m = d.inMinutes % 60;
    final s = d.inSeconds % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
  }
}
