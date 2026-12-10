import 'dart:async';

import 'package:ds_player/plugin/player_kernel/gesture/gesture_indicator.dart';
import 'package:ds_player/plugin/player_kernel/gesture/seek_indicator.dart';
import 'package:ds_player/plugin/player_kernel/gesture/touch_gesture_math.dart';
import 'package:ds_player/plugin/player_kernel/player_kernel.dart';
import 'package:ds_player/utils/duration_utils.dart';
import 'package:ds_player/utils/platform_utils.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter_volume_controller/flutter_volume_controller.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:screen_brightness_platform_interface/screen_brightness_platform_interface.dart';

/// Exo/IJK 共享触摸手势层（docs/player/TOUCH-GESTURE-DESIGN.md §3/§4）：
/// 三分区竖滑亮度/音量 + 横滑 seek + 竖屏全屏中 1/3 区切集 + 双击 1/4 分区
/// + 长按倍速 + 四边 24 禁区 + 模式一次性锁定；增量公式与 MPV 内核一致
/// （§3.3），中央提示胶囊由本层自带。MPV 内核自带同语义手势不经此层。
class TouchGestureLayer extends StatefulWidget {
  const TouchGestureLayer({
    super.key,
    required this.ctr,
    required this.child,
    this.onEpisodeSwipe,
    this.episodeSwipeEnabled,
  });

  final PlayerKernel ctr;
  final Widget child;

  /// 竖屏全屏上下滑切集（true=上滑下一集），null 不启用
  final ValueChanged<bool>? onEpisodeSwipe;

  /// 切集运行时守卫（全屏+竖屏+控制层隐藏），每次手势锁定分区时求值
  final bool Function()? episodeSwipeEnabled;

  @override
  State<TouchGestureLayer> createState() => _TouchGestureLayerState();
}

enum _SlideMode { none, seek, brightness, volume, episode }

class _TouchGestureLayerState extends State<TouchGestureLayer> {
  Size _size = Size.zero;
  bool _locked = false;
  _SlideMode _mode = _SlideMode.none;
  double _cumDx = 0;
  double _cumDy = 0;
  int _swipeDir = 0; // episode 提示方向：1=下一集（上滑） -1=上一集

  // 起步快照（§3.3：拖动中在快照上累加，避免监听器异步写回漂移）
  double _brightStart = 0;
  bool _brightSnapshotReady = false;
  double _volumeStart = 0;
  int _posStartMs = 0;
  int _lastVolumeApplyMs = 0;

  final Rx<GestureHintData?> _hint = Rx(null);
  Timer? _hintTimer;
  StreamSubscription<double>? _volSub;

  @override
  void initState() {
    super.initState();
    // 音量是系统态（移动端 setVolume 走 FlutterVolumeController 系统媒体
    // 音量），但基类 volume Rx 移动端初始硬编码 1.0 且无人同步——手势
    // 起步恒为 100%，与系统当前音量脱节（真机实锤：起步瞬间跳大声）。
    // 挂监听对齐 MPV 视图模式（emitOnStart 默认立即回调一次 = 初始同步，
    // 音量键改动实时追平）。仅移动端：桌面 volume 是 app 内音量语义。
    if (!PlatformUtils.isMobile) return;
    _volSub = FlutterVolumeController.addListener(_onSystemVolumeChanged);
  }

  void _onSystemVolumeChanged(double v) {
    if (!mounted) return;
    final ctr = widget.ctr;
    // 手势/滑条写回后 200ms 防抖窗口内不回灌（基类维护的门控，MPV 同款）
    if (ctr.volumeInterceptEventStream) return;
    ctr.volume.value = v.clamp(0.0, ctr.maxVolume);
  }

  @override
  void dispose() {
    _hintTimer?.cancel();
    // 按 subscription 取消而非全局 removeListener()：内嵌↔全屏短暂共存
    // 窗口内，全局单槽移除会误摘新实例的监听
    _volSub?.cancel();
    // 手势层销毁时若正处长按加压，End/Cancel 永远不会到（内嵌↔全屏切换、
    // 控制层重挂都会重建本层）——立即复位，否则播放器停在 3x
    //（2026-10-17 偶发「松手仍 3 倍速」根修）
    unawaited(widget.ctr.cancelLongPressBoost());
    super.dispose();
  }

  // ---------- 模式锁定（起步死区 20dp，锁定后本次手势不再切换） ----------

  void _onDragStart(Offset local) {
    if (!PlatformUtils.isMobile) return;
    if (widget.ctr.controlsLock.value) return;
    if (TouchGestureMath.isEdge(local, _size)) return;
    _locked = false;
    _mode = _SlideMode.none;
    _cumDx = 0;
    _cumDy = 0;
    _swipeDir = 0;
    _brightSnapshotReady = false;
  }

  void _onDragUpdate(DragUpdateDetails d, {required bool horizontal}) {
    if (!PlatformUtils.isMobile || widget.ctr.controlsLock.value) return;
    _cumDx += d.delta.dx;
    _cumDy += d.delta.dy;
    if (!_locked) {
      if (!TouchGestureMath.passedLock(_cumDx, _cumDy)) return;
      _locked = true;
      _mode = horizontal ? _lockHorizontal() : _lockVertical();
      return; // 锁定帧不应用增量（起步死区）
    }
    switch (_mode) {
      case _SlideMode.seek:
        _applySeek();
      case _SlideMode.brightness:
        _applyBrightness();
      case _SlideMode.volume:
        _applyVolume();
      case _SlideMode.episode:
        _applyEpisodeHint();
      case _SlideMode.none:
        break;
    }
  }

  _SlideMode _lockHorizontal() {
    // 电视无时长概念，横滑 seek 整条禁用（§3.6）；2026-12-10 直播控制批
    // （SOURCE-COMPAT #59）：有回看窗口的直播流（duration>0）放行横滑
    // seek，目标由 _applySeek 按窗口夹取；纯直播流 duration==0 时
    // _applySeek 仍会 early-return，本处只放行、不改那层守卫。
    if (widget.ctr.isLive && widget.ctr.durationInMilliseconds <= 0) {
      return _SlideMode.none;
    }
    _posStartMs = widget.ctr.positionInMilliseconds;
    return _SlideMode.seek;
  }

  _SlideMode _lockVertical() {
    // 开关仅关亮度/音量（§3.2），seek 与切集不受它控制；运行时读
    // （基类字段是启动时固化的 late final，直接用会失去即时生效）
    switch (TouchGestureMath.zoneOf(_startDx, _size.width)) {
      case SlideZone.left:
        if (!Pref.enableSlideVolumeBrightness) return _SlideMode.none;
        _snapshotBrightness();
        return _SlideMode.brightness;
      case SlideZone.right:
        if (!Pref.enableSlideVolumeBrightness) return _SlideMode.none;
        _volumeStart = widget.ctr.volume.value.clamp(0.0, widget.ctr.maxVolume);
        return _SlideMode.volume;
      case SlideZone.center:
        // 中 1/3 区：竖屏视频全屏切集；守卫不满足则本手势空转
        if (widget.onEpisodeSwipe != null &&
            (widget.episodeSwipeEnabled?.call() ?? false)) {
          return _SlideMode.episode;
        }
        return _SlideMode.none;
    }
  }

  // 起步落点（DragStart 记录，竖滑锁定分区用）
  double _startDx = 0;

  /// 亮度是系统态：快照异步取（窗口级未设置时 application 返回系统亮度），
  /// 就绪前不应用增量（两帧内完成，无感知）
  void _snapshotBrightness() {
    final cached = widget.ctr.brightness.value;
    if (cached >= 0) {
      _brightStart = cached;
      _brightSnapshotReady = true;
      return;
    }
    ScreenBrightnessPlatform.instance.application.then((v) {
      if (!mounted) return;
      _brightStart = v.clamp(0.0, 1.0);
      _brightSnapshotReady = true;
      if (_mode == _SlideMode.brightness) _applyBrightness();
    }).catchError((_) {
      _brightSnapshotReady = true;
    });
  }

  // ---------- 增量应用 ----------

  void _applySeek() {
    final ctr = widget.ctr;
    final durationMs = ctr.durationInMilliseconds;
    if (durationMs <= 0) return;
    final targetMs = TouchGestureMath.seekTargetMs(
      _posStartMs,
      _cumDx,
      _size.width,
      ctr.sliderScale,
      durationMs,
    );
    // 拖动中仅预览：写 seek 状态机与进度条位置，松手才真正 seekTo（§3.3）
    ctr
      ..isSeeking.value = true
      ..seekToPos = Duration(milliseconds: targetMs)
      ..position.value = targetMs ~/ 1000;
    _showHint(GestureHintData(
      targetMs >= _posStartMs
          ? Icons.fast_forward_rounded
          : Icons.fast_rewind_rounded,
      DurationUtils.formatClock(Duration(milliseconds: targetMs)),
    ));
  }

  void _applyBrightness() {
    if (!_brightSnapshotReady) return;
    final target = TouchGestureMath.brightnessTarget(
      _brightStart,
      _cumDy,
      _size.height,
    );
    widget.ctr
      ..brightness.value = target
      ..setBrightness(target);
    _showHint(GestureHintData(_brightnessIcon(target), '${(target * 100).round()}%'));
  }

  void _applyVolume() {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastVolumeApplyMs < 20) return; // 音量系统调用节流（MPV 同款）
    _lastVolumeApplyMs = now;
    final ctr = widget.ctr;
    final target = TouchGestureMath.volumeTarget(
      _volumeStart,
      _cumDy,
      _size.height,
      ctr.maxVolume,
    );
    ctr.setVolume(target, showIndicator: false);
    _showHint(GestureHintData(_volumeIcon(target), '${(target / ctr.maxVolume * 100).round()}%'));
  }

  void _applyEpisodeHint() {
    if (_cumDy.abs() > TouchGestureMath.lockThreshold) {
      final dir = TouchGestureMath.episodeSwipeIsNext(_cumDy) ? 1 : -1;
      if (dir != _swipeDir) {
        _swipeDir = dir;
        _showHint(GestureHintData(
          dir > 0 ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
          dir > 0 ? '下一集' : '上一集',
        ));
      }
    } else if (_swipeDir != 0) {
      _swipeDir = 0;
      _scheduleHintClear();
    }
  }

  IconData _brightnessIcon(double v) => v < 1 / 3
      ? Icons.brightness_low
      : v < 2 / 3
          ? Icons.brightness_medium
          : Icons.brightness_high;

  IconData _volumeIcon(double v) => v <= 0
      ? Icons.volume_off
      : v < 0.5
          ? Icons.volume_down
          : Icons.volume_up;

  // ---------- 提示胶囊显隐 ----------

  void _showHint(GestureHintData data) {
    _hintTimer?.cancel();
    _hint.value = data;
  }

  void _scheduleHintClear({bool delayed = false}) {
    _hintTimer?.cancel();
    _hintTimer = Timer(
      delayed ? const Duration(milliseconds: 500) : Duration.zero,
      () => _hint.value = null,
    );
  }

  // ---------- 收尾 ----------

  void _onDragEnd(DragEndDetails _) => _finishSlide();
  void _onDragCancel() => _finishSlide();

  void _finishSlide() {
    final ctr = widget.ctr;
    switch (_mode) {
      case _SlideMode.seek:
        ctr.onSeekEnd(); // 震动反馈 + isSeeking 复位 + 自动隐藏计时恢复
        final target = ctr.seekToPos;
        if (target != null) {
          // 松手才真正 seek（§3.3）；seekToPos 由 onSeekEnd 后手动清
          ctr
            ..seekTo(target, isSeek: false)
            ..seekToPos = null;
        }
        _scheduleHintClear();
      case _SlideMode.brightness || _SlideMode.volume:
        _scheduleHintClear(delayed: true); // 松手后短暂驻留
      case _SlideMode.episode:
        final passed = _swipeDir != 0 &&
            _cumDy.abs() >= TouchGestureMath.episodeSwipeTrigger;
        _scheduleHintClear();
        if (passed && widget.onEpisodeSwipe != null) {
          widget.onEpisodeSwipe!(_swipeDir > 0);
        }
      case _SlideMode.none:
        break;
    }
    _mode = _SlideMode.none;
    _locked = false;
    _cumDx = 0;
    _cumDy = 0;
    _swipeDir = 0;
  }

  // ---------- tap / 双击 / 长按 ----------

  void _handleTap() {
    // 锁定时 tap 也翻转 showControls：控制层主体被锁定分支挡住仅剩解锁钮，
    // 不放开的话锁定后无法解锁（原视图语义）。
    // 刷剧模式（pinControls）：控制栏常显，tap 只负责「唤出」不负责隐藏
    // ——隐藏的唯一出口是 chrome 上的收起按钮（红果式，2026-10-18 用户要求）
    widget.ctr.controls =
        widget.ctr.pinControls ? true : !widget.ctr.showControls.value;
  }

  void _onDoubleTapDown(Offset local) {
    final ctr = widget.ctr;
    // 锁定时双击忽略。
    if (ctr.controlsLock.value) return;
    // 电视：双击不做快进快退（窗口内才有 seek 语义，且与全屏手势
    // 冲突），2026-12-10 直播控制批（SOURCE-COMPAT #59）改双击切
    // 全屏（与全屏按钮同一动作；进全屏优先走宿主注册的
    // onEnterFullScreenRequest，退全屏走 triggerFullScreen）。
    if (ctr.isLive) {
      if (ctr.isFullScreen.value) {
        unawaited(ctr.triggerFullScreen(status: false));
      } else if (ctr.onEnterFullScreenRequest != null) {
        ctr.onEnterFullScreenRequest!.call();
      } else {
        unawaited(ctr.triggerFullScreen(status: true));
      }
      return;
    }
    final zone = TouchGestureMath.doubleTapZoneOf(local.dx, _size.width);
    ctr
      ..doubleTapFuc(zone)
      ..controls = true;
  }

  // ---------- build ----------

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, cons) {
        _size = cons.biggest;
        return Stack(
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _handleTap,
              onDoubleTapDown: (d) => _onDoubleTapDown(d.localPosition),
              onDoubleTap: () {},
              onLongPressStart: (_) => widget.ctr.setLongPressStatus(true),
              onLongPressEnd: (_) => widget.ctr.setLongPressStatus(false),
              onLongPressCancel: () => widget.ctr.setLongPressStatus(false),
              onHorizontalDragStart: (d) {
                _startDx = d.localPosition.dx;
                _onDragStart(d.localPosition);
              },
              onHorizontalDragUpdate: (d) => _onDragUpdate(d, horizontal: true),
              onHorizontalDragEnd: _onDragEnd,
              onHorizontalDragCancel: _onDragCancel,
              onVerticalDragStart: (d) {
                _startDx = d.localPosition.dx;
                _onDragStart(d.localPosition);
              },
              onVerticalDragUpdate: (d) => _onDragUpdate(d, horizontal: false),
              onVerticalDragEnd: _onDragEnd,
              onVerticalDragCancel: _onDragCancel,
              child: widget.child,
            ),
            // 双击快进/快退指示器（基类 mount 标志驱动，MPV 同款消费：
            // doubleTapFuc left/right 置标志，此处渲染并经 onBackward/onForward
            // 执行 seek；400ms 内连点累加秒数，电视不渲染）
            if (!widget.ctr.isLive)
              Obx(() {
                final backward =
                    widget.ctr.mountSeekBackwardButton.value;
                final forward = widget.ctr.mountSeekForwardButton.value;
                return backward || forward
                    ? Positioned.fill(
                        child: Row(
                          children: [
                            if (backward)
                              Expanded(
                                child: TweenAnimationBuilder<double>(
                                  tween: Tween<double>(begin: 0.0, end: 1.0),
                                  duration: const Duration(milliseconds: 500),
                                  builder: (context, value, child) => Opacity(
                                    opacity: value,
                                    child: child,
                                  ),
                                  child: BackwardSeekIndicator(
                                    duration: widget
                                        .ctr.fastForBackwardDuration,
                                    onSubmitted: (value) {
                                      widget.ctr
                                        ..mountSeekBackwardButton.value = false
                                        ..onBackward(value);
                                    },
                                  ),
                                ),
                              ),
                            const Spacer(flex: 2),
                            if (forward)
                              Expanded(
                                child: TweenAnimationBuilder<double>(
                                  tween: Tween<double>(begin: 0.0, end: 1.0),
                                  duration: const Duration(milliseconds: 500),
                                  builder: (context, value, child) => Opacity(
                                    opacity: value,
                                    child: child,
                                  ),
                                  child: ForwardSeekIndicator(
                                    duration:
                                        widget.ctr.fastForBackwardDuration,
                                    onSubmitted: (value) {
                                      widget.ctr
                                        ..mountSeekForwardButton.value = false
                                        ..onForward(value);
                                    },
                                  ),
                                ),
                              ),
                          ],
                        ),
                      )
                    : const SizedBox.shrink();
              }),
            // 中央提示胶囊：不拦手势（IgnorePointer），淡入淡出
            IgnorePointer(
              child: Center(
                child: Obx(() {
                  final hint = _hint.value;
                  return AnimatedOpacity(
                    opacity: hint != null ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 150),
                    child: hint != null
                        ? GestureIndicator(data: hint)
                        : const SizedBox.shrink(),
                  );
                }),
              ),
            ),
          ],
        );
      },
    );
  }
}
