// 定时关闭服务（2026-10-19 全量重写——行为契约与 UI 输出保持一致，状态机与面板代码为本仓原创表达）。
//
// 行为规格：
// - 预设时长 {0,15,30,45,60} 分钟（0=禁用），可自定义时/分；
// - 到点动作双模式：暂停视频 / 退出 APP（exit 走 AppShutdown 完整清算，
//   含进度 flush——防服务子进程孤儿占端口）；
// - 「额外等待视频播放完毕」：到点正在播放时置等待态，宿主播完事件
//   （handleWaiting）再执行动作；
// - 仅内存态不持久化；remainingLabel 每秒刷新供三点菜单副标题 Obx 消费。

import 'dart:async' show Timer, unawaited;
import 'dart:io' show exit;

import 'package:flutter/cupertino.dart'
    show CupertinoPicker, FixedExtentScrollController;
import 'package:ds_player/common/density.dart';
import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/services/infra/app_shutdown.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';
// material_ui fork 的 Theme 是独立 InheritedWidget：flutter/material 的
// Theme.of 拿不到主题会回落 M3 默认紫（深色下面板仍白底），主题相关组件必须走 material_ui
import 'package:material_ui/material_ui.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';

/// 滚轮视觉参数（与旧版输出逐像素一致）
const _wheelSqueeze = 1.25;
const _wheelItemExtent = 38.0;

/// 到点动作（面板 chips 选择，默认暂停）
enum ShutdownType {
  pause('暂停视频'),
  exitApp('退出APP'),
  ;

  final String label;
  const ShutdownType(this.label);
}

/// 面板预设档位（分钟）；0 = 禁用。m1 仅供自动化点验不进 UI。
const kPresetMinutes = {0, 15, 30, 45, 60};

final sleepTimerService = SleepTimerService._internal();

class SleepTimerService {
  SleepTimerService._internal();

  /// 测试专用（状态机单测需要实例；生产走全局 [sleepTimerService]）
  @visibleForTesting
  SleepTimerService.test() : this._internal();

  // ===== 宿主注入（DetailController 注册）=====

  /// 暂停内核
  VoidCallback? onPause;

  /// 当前是否播放中
  ValueGetter<bool>? isPlaying;

  /// 提示通道（默认 SmartDialog；测试可注入收集器）
  void Function(String msg) notify = SmartDialog.showToast;

  /// 退出前进度 flush（DetailController._record，既有周期机制兜底）
  VoidCallback? flushProgress;

  // ===== 状态机 =====

  Timer? _countdown;
  Timer? _labelTicker;
  DateTime? _deadline;
  int _minutes = 0;
  ShutdownType _action = ShutdownType.pause;
  bool _pendingOnComplete = false;
  bool _waitUntilCompleted = false;
  bool _sheetShowing = false;

  bool get isActive => _countdown?.isActive ?? false;
  ShutdownType get shutdownType => _action;
  bool get isWaiting => _pendingOnComplete;
  bool get waitUntilCompleted => _waitUntilCompleted;

  /// 到点后真正要执行的时长档（面板勾选态；自然到点未清理前保留显示）
  int get minutes => _minutes;

  /// 状态：关闭（从未设置或已取消/已执行）
  bool get enabled => isActive || _pendingOnComplete;

  /// 面板/三点菜单副标题状态（Obx 消费）：'剩余 44:59' / '等待播完' / ''
  final remainingLabel = ''.obs;

  void setShutdownType(ShutdownType type) => _action = type;

  void setWaitUntilCompleted(bool v) => _waitUntilCompleted = v;

  void _teardownTimers() {
    _countdown?.cancel();
    _countdown = null;
    _labelTicker?.cancel();
    _labelTicker = null;
  }

  /// 复位到「未设置」态；[minutes] 同时是新的档位值（0=禁用）
  void reset([int minutes = 0]) {
    _teardownTimers();
    _pendingOnComplete = false;
    _deadline = null;
    _minutes = minutes;
    remainingLabel.value = '';
  }

  /// 设定/取消定时（0=取消）。复位后重挂倒计时与每秒标签刷新。
  void _arm(int minutes) {
    reset(minutes);
    if (minutes == 0) {
      notify('取消定时关闭');
      return;
    }
    notify('设置 ${formatMinutes(minutes)} 后定时关闭');
    _deadline = DateTime.now().add(Duration(minutes: minutes));
    _labelTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      final d = _deadline;
      if (d == null) return;
      final left = d.difference(DateTime.now());
      remainingLabel.value = left.isNegative
          ? ''
          : '剩余 ${left.inMinutes.toString().padLeft(2, '0')}:'
              '${(left.inSeconds % 60).toString().padLeft(2, '0')}';
    });
    _countdown = Timer(Duration(minutes: minutes), _onDeadline);
  }

  /// 到点裁决：等待开关 × 是否在播 × 动作模式
  void _onDeadline() {
    _labelTicker?.cancel();
    _labelTicker = null;
    final playing = isPlaying?.call() ?? false;
    if (_waitUntilCompleted && playing) {
      _pendingOnComplete = true;
      remainingLabel.value = '等待播完';
      return;
    }
    // 暂停模式到点时本就没在播：静默结束（不清档位显示、不弹提示，
    // 语义 =「定时期间用户自己停了」）
    if (_action == ShutdownType.pause && !playing) {
      remainingLabel.value = '';
      return;
    }
    _execute();
  }

  /// 宿主播完事件（DetailController._onEpisodeEnd 顶部 isWaiting 拦截后）
  /// 驱动：等待态落地执行。无条件执行是既有契约（单测直调）——调用侧
  /// 已用 isWaiting 守卫。
  void handleWaiting() => _execute();

  void _execute() {
    _pendingOnComplete = false;
    switch (_action) {
      case ShutdownType.pause:
        _minutes = 0;
        _deadline = null;
        remainingLabel.value = '';
        onPause?.call();
        notify('定时时间已到，已暂停');
      case ShutdownType.exitApp:
        unawaited(_flushAndExit());
    }
  }

  /// 定时退出/播完退出的唯一出口：进度 flush + 完整清算（AppShutdown：
  /// 停网关/服务/插件/py worker + L1 快照拍与排空）后退进程。
  Future<void> _flushAndExit() async {
    flushProgress?.call();
    await AppShutdown.run();
    exit(0);
  }

  // ===== 展示辅助 =====

  static String formatMinutes(int minutes) {
    if (minutes == 60) return '60分钟';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    if (h > 0 && m > 0) return '$h小时$m分钟';
    if (h > 0) return '$h小时';
    return '$m分钟';
  }

  static (int, int) splitMinutes(int minutes) => (minutes ~/ 60, minutes % 60);

  // ===== UI =====

  /// 双滚轮（时 0-24 / 分 0-59），确认后按 h*60+m 起定时
  void _showWheelDialog(BuildContext context, StateSetter sheetSetState) {
    final (initH, initM) = splitMinutes(_minutes);
    var hour = initH;
    var minute = initM;
    final hourWheel = FixedExtentScrollController(initialItem: initH);
    final minuteWheel = FixedExtentScrollController(initialItem: initM);

    Widget wheel(
      int itemCount,
      FixedExtentScrollController controller,
      ValueChanged<int> onChanged,
    ) =>
        CupertinoPicker(
          squeeze: _wheelSqueeze,
          itemExtent: _wheelItemExtent,
          scrollController: controller,
          onSelectedItemChanged: onChanged,
          children: [
            for (var i = 0; i < itemCount; i++)
              Center(
                child: Text(
                  i.toString().padLeft(2, '0'),
                  style: const TextStyle(fontSize: 20, letterSpacing: .4),
                ),
              ),
          ],
        );

    showDialog(
      context: context,
      builder: (dialogContext) => XpDialog(
        title: '定时关闭',
        maxWidth: 320,
        height: 320,
        contentPadding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
        actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        content: Row(
          children: [
            Expanded(
              child: wheel(25, hourWheel, (v) => hour = v),
            ),
            const Text('时'),
            const SizedBox(width: 10),
            Expanded(
              child: wheel(60, minuteWheel, (v) => minute = v),
            ),
            const Text('分'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(
              '取消',
              style: TextStyle(color: ColorScheme.of(dialogContext).outline),
            ),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              _arm(hour * 60 + minute);
              sheetSetState(() {});
            },
            child: const Text('确认'),
          ),
        ],
      ),
    ).whenComplete(() {
      hourWheel.dispose();
      minuteWheel.dispose();
    });
  }

  /// 定时关闭面板：预设时长/自定义/等待播完开关/到点动作 chips；
  /// isLive 下「等待播完」无意义强制关。面板打开期间以 `sheet_sleep`
  /// owner 注册条目语义 id（DebugAutomation 点验），关闭即解绑。
  /// 函数体守卫覆盖 UI 手势 / UiActions / adb 三通道防重复弹出。
  void showScheduleExitDialog(
    BuildContext context, {
    bool isLive = false,
  }) {
    if (_sheetShowing) return;
    _sheetShowing = true;
    if (isLive) _waitUntilCompleted = false;

    UiActions.bindScope('sheet_sleep', {
      // 1 分钟档仅自动化点验用，不进 UI 预设
      'sheet.sleep.m1': () {
        Navigator.of(context).pop();
        _arm(1);
      },
      for (final m in kPresetMinutes)
        'sheet.sleep.$m': () {
          Navigator.of(context).pop();
          _arm(m);
        },
      // id 直改服务字段（面板内 StatefulBuilder 的 setState 外部不可达，
      // 选中态刷新缺失无碍点验——执行行为以字段为准）
      'sheet.sleep.wait': () => _waitUntilCompleted = !_waitUntilCompleted,
      'sheet.sleep.mode_pause': () => _action = ShutdownType.pause,
      'sheet.sleep.mode_exit': () => _action = ShutdownType.exitApp,
    });

    const rowTitle = TextStyle(fontSize: 14);

    showAppSheetBox<void>(
      context,
      builder: (sheetContext) => SafeArea(
        child: StatefulBuilder(
          builder: (panelContext, panelSetState) {
            final cs = Theme.of(panelContext).colorScheme;
            // 每次 rebuild 重算：滚轮确认新档位后 setState 需并入展示
            final presets = {...kPresetMinutes, _minutes}.toList()..sort();
            return Material(
              clipBehavior: Clip.hardEdge,
              color: cs.surface,
              borderRadius: const BorderRadius.all(Radius.circular(Ds.r4)),
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 14),
                children: [
                  const Center(child: Text('定时关闭', style: rowTitle)),
                  const SizedBox(height: 10),
                  // 预设档 + 当前档（并集排序，非整档位的自定义值也可见）
                  for (final m in presets)
                    ListTile(
                      dense: true,
                      onTap: () {
                        Navigator.pop(panelContext);
                        _arm(m);
                      },
                      title: Text(
                        m == 0 ? '禁用' : formatMinutes(m),
                        style: rowTitle,
                      ),
                      trailing: _minutes == m
                          ? Icon(size: 20, Icons.done, color: cs.primary)
                          : null,
                    ),
                  // 自定义时/分
                  ListTile(
                    dense: true,
                    onTap: () => _showWheelDialog(panelContext, panelSetState),
                    title: const Text('自定义', style: rowTitle),
                  ),
                  // 等待播完（电视无「播完」语义，不显示）
                  if (!isLive)
                    ListTile(
                      dense: true,
                      onTap: () {
                        _waitUntilCompleted = !_waitUntilCompleted;
                        panelSetState(() {});
                      },
                      title: const Text('额外等待视频播放完毕', style: rowTitle),
                      trailing: Transform.scale(
                        alignment: Alignment.centerRight,
                        scale: 0.8,
                        child: Switch(
                          value: _waitUntilCompleted,
                          onChanged: (v) {
                            _waitUntilCompleted = v;
                            panelSetState(() {});
                          },
                        ),
                      ),
                    ),
                  const SizedBox(height: 5),
                  // 到点动作
                  Padding(
                    padding: const EdgeInsets.only(left: 18),
                    child: Row(
                      spacing: 12,
                      children: [
                        const Text('倒计时结束:', style: rowTitle),
                        for (final t in ShutdownType.values)
                          FilterChip(
                            label: Text(t.label),
                            selected: _action == t,
                            onSelected: (_) {
                              _action = t;
                              panelSetState(() {});
                            },
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    ).whenComplete(() {
      _sheetShowing = false;
      UiActions.unbindOwner('sheet_sleep');
    });
  }
}
