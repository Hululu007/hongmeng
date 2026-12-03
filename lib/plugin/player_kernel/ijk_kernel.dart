import 'dart:async' show StreamSubscription, unawaited;
import 'dart:ui' as ui show Image;

import 'package:ds_player/models/video/play/url.dart' show Volume;
import 'package:ds_player/plugin/player_kernel/player_kernel.dart';
import 'package:ds_player/services/media/shot_service.dart';
import 'package:ds_player/plugin/mpv_kernel/models/data_source.dart';
import 'package:ds_player/plugin/mpv_kernel/models/data_status.dart';
import 'package:ds_player/plugin/mpv_kernel/models/play_status.dart';
import 'package:ds_player/services/diag/play_diag.dart';
import 'package:ds_player/services/player/kernel_bridge.dart';
import 'package:ds_player/services/log/log_bus.dart';
import 'package:ds_player/services/log/log_level.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:flutter/foundation.dart'
    show VoidCallback, debugPrint, kDebugMode;
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// seek 读数守卫判定：seek 发出后到完成前，position tick 读数不可信
///（IJK demuxer 迁移/HTTP reopen 窗口 getCurrentPosition 会回落旧位甚至 0，
/// 覆盖 seekTo 乐观值 → 进度条先跳回再回目标，真机实锤；Exo 的
/// getCurrentPosition 在 seek pending 期间返回目标位置故天然免疫）。
/// 只接受接近目标（±2s）的读数；[guardAgeMs] 超 5s 兜底解封，
/// 防 seek 失败（流不支持 seek 回原位）时进度永久冻结。
bool seekTickAcceptable(int rawMs, int targetMs, int guardAgeMs) =>
    (rawMs - targetMs).abs() <= 2000 || guardAgeMs >= 5000;

/// IJK 内核（CarGuo 修正版 ijkplayer，桥接式插件——docs/player/BRIDGE-KERNEL-DESIGN.md）。
/// 播放器实例跑本体进程（DexClassLoader 加载插件桥类），FFmpeg 全协议自动
/// 嗅探（无 Exo 的容器推断↔对立格式重试链）；播完事件走原生 completion
/// 回调（非 video_player 的 tick 补丁）。能力位缺省全关（无超分/截图/网速），
/// 控制栏按能力位自动收敛。
class IjkKernel extends PlayerKernel with WidgetsBindingObserver {
  IjkKernel() {
    // 锁屏/退后台中断语义自管（didChangeAppLifecycleState）：构造仅在
    // getInstance 的 _instance ??= 处发生一次，注册/注销与 dispose 对称
    WidgetsBinding.instance.addObserver(this);
  }

  static IjkKernel? _instance;
  int _playerCount = 0;

  static IjkKernel getInstance() {
    _instance ??= IjkKernel();
    _instance!._playerCount += 1;
    PlayerKernel.currentKernel = _instance;
    return _instance!;
  }

  static void updatePlayCount() {
    final inst = _instance;
    if (inst == null) return;
    if (inst._playerCount <= 1) {
      inst.dispose();
    } else {
      inst._playerCount -= 1;
    }
  }

  @override
  void releasePlayCount() => updatePlayCount();

  StreamSubscription<KernelBridgeEvent>? _eventSub;

  /// 画面纹理（桥 createTexture 产物，内核会话间复用；dispose 释放）
  int? textureId;

  /// 初始 seek 目标（setDataSource 传入，prepared 后执行——IJK prepared 前
  /// seek 不保证生效）
  Duration? _pendingSeek;

  /// 本源已通知宿主演完（连播幂等依据，同 Exo 的 _completedNotified 语义：
  /// 不用 playerStatus 做判据——它会被外部写坏）
  bool _completedNotified = false;

  /// seek 读数守卫目标（毫秒，null=无 seek 进行中；判定见
  /// [seekTickAcceptable]）。解封只靠读数接近目标或超时——不挂 seekComplete
  ///（它与内核内部位置更新存在一拍竞态，解封后首 tick 仍可能读到旧值）
  int? _seekGuardMs;
  int _seekGuardAt = 0;

  void _guardSeekTo(int ms) {
    _seekGuardMs = ms;
    _seekGuardAt = DateTime.now().millisecondsSinceEpoch;
  }

  /// 锁屏时被本 observer 暂停的标记：回前台只恢复自己暂停的
  bool _pausedByLifecycle = false;

  final Rx<DataStatus> _dataStatus = Rx(.none);

  @override
  Rx<DataStatus> get dataStatus => _dataStatus;

  @override
  final playerStatus = MpvPlayerStatus(.playing);

  @override
  final RxInt position = RxInt(0);

  @override
  final RxInt buffered = RxInt(0);

  @override
  final RxInt duration = RxInt(0);

  @override
  int durationInMilliseconds = 0;

  @override
  final RxBool isBuffering = true.obs;

  /// 纯音频流（无视频轨）：播放 2 秒后仍无视频尺寸即判定（保护窗同 Exo）
  @override
  final RxBool isAudioTrack = false.obs;

  @override
  final RxBool onlyPlayAudio = false.obs;

  @override
  DataSource get dataSource => _dataSource;
  late DataSource _dataSource;

  int? width;
  int? height;

  final RxDouble _playbackSpeed = Pref.playSpeedDefault.obs;

  @override
  double get playbackSpeed => _playbackSpeed.value;

  @override
  bool get isCompleted =>
      playerStatus.value == PlayerStatus.completed ||
      (durationInMilliseconds > 0 &&
          position.value * 1000 >= durationInMilliseconds);

  @override
  int get positionInMilliseconds => position.value * 1000;

  @override
  KernelCapabilities get capabilities =>
      // videoFit（画面比例）视图层经共享 scaled_video_box 消费；
      // 原始档无分辨率通道回退自动（helper 内注释）。
      // playerVolume：与 MPV/Exo 同口径——移动端音量统一系统媒体音量
      //（基类 setVolume，kernelSetVolume 为 no-op），三点面板条目三内核一致
      // screenshot：MediaMetadataRetriever 抽帧（shot_service）
      const KernelCapabilities(
          videoFit: true, playerVolume: true, screenshot: true);

  /// 最近一次播放的 headers（截图抽帧防盗链用）
  Map<String, String> _lastHttpHeaders = const {};

  /// 已向桥下发预备（prepareNext）的下一集 URL（内核级预加载记账）。
  /// setDataSource 时与新源逐字比对：命中 → commit 升主（免冷起播）；
  /// 未命中 → 先 release 预备项再冷起播。桥侧预备失败会回
  /// preparedFailed 事件清掉本记账（防对已不存在的预备项发 commit）
  String? _preparedUrl;

  @override
  bool get supportsKernelPreload => true;

  /// 桥 options（setDataSource 与 prepareNext 共用一份，防两路参数分叉）
  Map<String, Object?> _bridgeOptions({required bool live}) => {
        'hwDecode': true,
        'isLive': live,
        // ffmpeg 编译协议白名单默认不含 rtmp 系（ijkplayer 安全机制，
        // 真机实锤 `Protocol 'rtmp' not on whitelist`→ Invalid argument
        // 黑屏）——电视常用协议全量放行，默认项照抄内核白名单
        'protocol_whitelist': 'async,cache,crypto,file,http,https,'
            'ijkhttphook,ijkinject,ijklivehook,ijklongurl,ijksegment,'
            'ijktcphook,pipe,rtp,rtmp,rtmps,rtsp,srt,tcp,tls,udp,'
            'ijkurlhook,data',
      };

  @override
  Future<void> prepareNextSource({
    required String url,
    Map<String, String> headers = const {},
    bool isLive = false,
  }) async {
    if (_playerCount == 0) return;
    // 桥未就绪（未装/停用）静默放弃：预加载是优化不是功能
    final loadErr = await KernelBridgeManager.ensureBridgeLoaded();
    if (loadErr != null) return;
    _preparedUrl = url;
    await KernelBridgeManager.prepareNext(
      url: url,
      headers: headers,
      options: _bridgeOptions(live: isLive),
    );
  }

  @override
  Future<void> releasePreparedSource() async {
    if (_preparedUrl == null) return;
    _preparedUrl = null;
    await KernelBridgeManager.releasePrepared();
  }

  @override
  Future<ui.Image?> captureVideoFrame() => ShotService.captureAt(
      dataSource.videoSource, positionInMilliseconds, _lastHttpHeaders);

  /// 画面比例（Rx）：videoSize 事件驱动更新，视图层 Obx 必须订阅它——
  /// 裸 Texture 无内建比例监听（video_player/media_kit 的渲染 widget 自带），
  /// 不订阅则详情页预览停在 videoSize 到达前的 16:9 兜底，竖屏源被拉伸
  ///（真机实锤：全屏路由重建视图后正常、详情页预览持续拉伸）
  final Rxn<double> videoAspectRx = Rxn<double>();

  @override
  double? get videoAspect => videoAspectRx.value;

  // ---- 事件入口（KernelBridgeManager.events 分发）----

  void _ensureEventSub() {
    _eventSub ??= KernelBridgeManager.events.listen(_onBridgeEvent);
  }

  void _onBridgeEvent(KernelBridgeEvent e) {
    if (_instance == null) return;
    switch (e.type) {
      case 'prepared':
        updateDurationMs(e.durationMs);
        dataStatus.value = DataStatus.loaded;
        isBuffering.value = false;
        final seek = _pendingSeek;
        _pendingSeek = null;
        if (seek != null && seek > Duration.zero) {
          _guardSeekTo(seek.inMilliseconds);
          unawaited(KernelBridgeManager.seekTo(seek.inMilliseconds));
          position.value = seek.inSeconds;
        }
        if (kDebugMode) {
          debugPrint('[DSDEBUG] ijk prepared dur=${e.durationMs}ms');
        }
      case 'position':
        // seek 进行中的 tick 读数不可信（见 _seekGuardMs），保持 seekTo
        // 的乐观值不覆盖；listeners（弹幕逐秒/进度记忆/跳片尾）一并跳过
        // ——旧值/0 不该驱动它们
        final guardMs = _seekGuardMs;
        if (guardMs != null) {
          final age = DateTime.now().millisecondsSinceEpoch - _seekGuardAt;
          if (seekTickAcceptable(e.positionMs, guardMs, age)) {
            _seekGuardMs = null;
          } else {
            break;
          }
        }
        position.value = e.positionMs ~/ 1000;
        // 位置事件必须广播：宿主 positionListeners 驱动弹幕逐秒 emit /
        // 每 5s 进度记忆 / 跳片尾到点续播（契约同 Exo/MPV）
        final d = Duration(milliseconds: e.positionMs);
        for (final element in positionListeners) {
          element(d);
        }
        if (e.durationMs > 0) updateDurationMs(e.durationMs);
        // 屏幕常亮跟随播放态（position tick 是 IJK 的状态事实源）
        final playing = playerStatus.value == PlayerStatus.playing &&
            !_completedNotified;
        WakelockPlus.toggle(enable: playing);
      case 'state':
        switch (e.state) {
          case 'started':
            playerStatus.value = PlayerStatus.playing;
          case 'paused':
            playerStatus.value = PlayerStatus.paused;
          case 'bufferingStart':
            isBuffering.value = true;
          case 'bufferingEnd':
            isBuffering.value = false;
        }
      case 'buffering':
        buffered.value =
            (e.percent.clamp(0, 100) / 100 * duration.value).round();
      case 'completed':
        // 原生 completion（FFmpeg eof），无 Exo 的截断兜底需求；
        // 保守留位置兜底：已通知就不再重复（见 _fireCompleted 幂等）
        _fireCompleted(
            e.positionMs ~/ 1000, e.durationMs ~/ 1000);
      case 'error':
        LogBus.instance.log(LogLevel.error, 'ijk', 'IJK 播放错误: ${e.message}');
        PlayDiag.event('init.error', 'ijk ${e.message}');
        _dataStatus.value = DataStatus.error;
        isBuffering.value = false;
        PlayDiag.sessionEnd('error');
      case 'videoSize':
        width = e.width;
        height = e.height;
        isAudioTrack.value = false;
        // 比例 Rx 化（视图 Obx 订阅消费，见 videoAspectRx 注释）
        videoAspectRx.value =
            (e.width > 0 && e.height > 0) ? e.width / e.height : null;
        notifyFirstFrame(); // 有尺寸即渲染管线已通（幂等，首帧信号）
        final vertical = e.height > e.width;
        isVertical.value = vertical;
        if (isFullScreen.value) {
          changeOrientation(isVertical: vertical);
        }
        resolutionLabel.value = resolutionTextOf(e.width, e.height);
      case 'firstFrame':
        notifyFirstFrame();
      case 'seekComplete':
        isSeeking.value = false;
        onSeekEnd();
      case 'preparedFailed':
        // 桥侧预备项已自弃：清记账，后续 setDataSource 走冷起播
        _preparedUrl = null;
    }
  }

  /// 播完收口（幂等依据 = [_completedNotified]，同 Exo 断链实锤语义）
  void _fireCompleted(int posSec, int durSec) {
    if (_completedNotified) {
      debugPrint('[DSDEBUG] ijk 播完收口幂等跳过(pos=$posSec/dur=$durSec)');
      return;
    }
    _completedNotified = true;
    debugPrint('[DSDEBUG] ijk 播完收口(pos=$posSec/dur=$durSec)');
    playerStatus.value = .completed;
    WakelockPlus.toggle(enable: false);
    PlayDiag.sessionEnd('ended');
    for (final element in statusListeners) {
      element(.completed);
    }
  }

  void updateDurationMs(int ms) {
    duration.value = ms ~/ 1000;
    durationInMilliseconds = ms;
  }

  @override
  Future<void> setDataSource(
    DataSource dataSource, {
    bool isLive = false,
    bool autoplay = true,
    Duration? seekTo,
    double speed = 1.0,
    int? width,
    int? height,
    Duration? duration,
    bool? isVertical,
    VoidCallback? onInit,
    Volume? volume,
    bool autoFullScreenFlag = false,
    Map<String, String> httpHeaders = const {},
  }) async {
    // 截图帧服务消费（captureVideoFrame override → MediaMetadataRetriever）
    _lastHttpHeaders = httpHeaders;
    // 新会话不继承长按加压态（换集/切内核时手势事件已断）
    resetLongPressBoostState();
    this.isLive = isLive;
    this.width = width;
    this.height = height;
    _dataSource = dataSource;
    // 必须重置：上一轮播完的状态卡 completed 会挡住后续流转（Exo 实锤同款）
    playerStatus.value = PlayerStatus.paused;
    this.isVertical.value = isVertical ?? false;
    // 注意：videoAspectRx 此处**不能重置**——切集瞬间 Texture 上还是上一集
    // 的最后一帧，比例打回 16:9 兜底会让竖屏旧帧拉伸（真机实锤：切集首帧
    // 拉伸、起播后正常）。保留旧比例显示旧帧，新源 videoSize 到达后自然
    // 切换；仅首次播放（无旧值）走 16:9 兜底且 videoSize 在 prepare 阶段
    // 早已到达，窗口极小
    dataStatus.value = DataStatus.loading;
    isBuffering.value = true;
    isAudioTrack.value = false;
    _pausedByLifecycle = false;
    _completedNotified = false;
    _pendingSeek = seekTo;
    danmakuController?.clear();
    // 播放诊断会话：一次 setDataSource 一会话
    firstFrameAt = null;
    PlayDiag.sessionStart(
      dataSource.videoSource,
      kernel: 'ijk',
      isLive: isLive,
      headers: httpHeaders,
    );

    if (_playerCount == 0) {
      PlayDiag.event('race.abort', 'setDataSource 入口：宿主已销毁(count=0)');
      return;
    }

    // 加载桥（幂等）——失败即终态 error（工厂层已兜「创建即回退」，
    // 这里只收口会话）
    final loadErr = await KernelBridgeManager.ensureBridgeLoaded();
    if (loadErr != null) {
      LogBus.instance.log(LogLevel.error, 'ijk', '桥加载失败: $loadErr');
      dataStatus.value = DataStatus.error;
      PlayDiag.sessionEnd('error');
      return;
    }
    _ensureEventSub();

    // 画面纹理：首次创建，之后复用（换集不重建——textureId 恒定，
    // vcEpoch 只在 texture 就绪/释放时推进）
    if (textureId == null) {
      textureId = await KernelBridgeManager.createTexture();
      if (textureId == null) {
        dataStatus.value = DataStatus.error;
        PlayDiag.sessionEnd('error');
        return;
      }
      vcEpoch.value++; // 视图层（含全屏页）换绑 Texture
    }
    await KernelBridgeManager.attachSurface();

    // 内核级预加载提交点（全仓唯一 commit 消费点）：预备记账与新源
    // 逐字命中 → commitPrepared 整槽升主（桥补发 prepared 事件，本
    // 方法后续的 play/倍速流程照常走）；记账在但未命中 → 先释放预备
    // 项再冷起播；无记账 → 冷起播（桥侧 setDataSource 也会兜底作废
    // 残留预备项）
    final preparedUrl = _preparedUrl;
    _preparedUrl = null;
    try {
      if (preparedUrl != null && preparedUrl == dataSource.videoSource) {
        await KernelBridgeManager.commitPrepared();
      } else {
        if (preparedUrl != null) {
          await KernelBridgeManager.releasePrepared();
        }
        await KernelBridgeManager.setDataSource(
          url: dataSource.videoSource,
          headers: httpHeaders,
          options: _bridgeOptions(live: isLive),
        );
      }
    } catch (e) {
      LogBus.instance.log(LogLevel.error, 'ijk', 'IJK 起播失败: $e');
      dataStatus.value = DataStatus.error;
      PlayDiag.sessionEnd('error');
      return;
    }

    // 竖屏初始判定（videoSize 事件会持续校正）。2026-10-17 根修：旧式
    // `(height ?? 1) <= (width ?? 0)` 与语义相反（对照下方 videoSize 事件
    // 校正点 `e.height > e.width`）——一旦调用方传宽高，横屏会被误判竖屏；
    // 当前调用方不传（缺省 0>0=false，待事件校正）行为不变。
    this.isVertical.value = isVertical ?? (height ?? 0) > (width ?? 0);
    if (autoplay) {
      await play();
    } else {
      playerStatus.value = PlayerStatus.paused;
    }
    // 应用倍速：走 setPlaybackSpeed 同步 _playbackSpeed（目标 1x 时也要
    // 纠正长按加压残留的 UI 值）
    await setPlaybackSpeed(speed);
    onInit?.call();
  }

  @override
  Future<void> play({bool repeat = false, bool hideControls = true}) async {
    controls = !hideControls;
    // 重新播放（含 seekend 重播/焦点恢复）：允许下次 EOF 重新通知宿主
    _completedNotified = false;
    if (repeat) {
      await seekTo(Duration.zero, isSeek: false);
    }
    await KernelBridgeManager.play();
    playerStatus.value = PlayerStatus.playing;
    WakelockPlus.toggle(enable: true);
  }

  @override
  Future<void> pause({bool notify = true, bool isInterrupt = false}) async {
    await KernelBridgeManager.pause();
    playerStatus.value = PlayerStatus.paused;
    WakelockPlus.toggle(enable: false);
  }

  /// 锁屏/退后台中断语义（「后台播放」开关，与 ExoKernel 同构）：
  /// 开关开 → 不干预；关 → 退后台暂停、回前台恢复
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (Pref.backgroundPlay) return;
    if (textureId == null) return;
    if (const <AppLifecycleState>[.paused, .detached].contains(state)) {
      if (playerStatus.value == PlayerStatus.playing) {
        _pausedByLifecycle = true;
        debugPrint('[DSDEBUG] ijk lifecycle: 退后台($state)→暂停');
        unawaited(KernelBridgeManager.pause());
        playerStatus.value = PlayerStatus.paused;
      }
    } else if (_pausedByLifecycle) {
      _pausedByLifecycle = false;
      debugPrint('[DSDEBUG] ijk lifecycle: 回前台→恢复播放');
      unawaited(KernelBridgeManager.play());
      playerStatus.value = PlayerStatus.playing;
    }
  }

  @override
  Future<void> replayOrToggle() async {
    if (textureId == null) return;
    if (!isLive && isCompleted) {
      _completedNotified = false; // 手动重播：允许下次 EOF 重新通知宿主
      await seekTo(Duration.zero, isSeek: false);
      await KernelBridgeManager.play();
      playerStatus.value = PlayerStatus.playing;
    } else if (playerStatus.value == PlayerStatus.playing) {
      await pause();
    } else {
      await play();
    }
  }

  @override
  Future<void> seekTo(Duration position, {bool isSeek = true}) async {
    if (_playerCount == 0) return;
    if (position < Duration.zero) position = Duration.zero;
    if (isSeek) isSeeking.value = true;
    _guardSeekTo(position.inMilliseconds);
    this.position.value = position.inSeconds;
    await KernelBridgeManager.seekTo(position.inMilliseconds);
    if (isSeek) {
      // seekComplete 事件复位 isSeeking 并回调 onSeekEnd；此处只做超时
      // 保险（事件丢失时 1.5s 后复位，避免进度条永久卡 seeking 态）
      Future<void>.delayed(const Duration(milliseconds: 1500), () {
        if (isSeeking.value) {
          isSeeking.value = false;
          onSeekEnd();
        }
      });
    }
  }

  @override
  Future<void> setPlaybackSpeed(double speed) async {
    lastPlaybackSpeed = playbackSpeed;
    await KernelBridgeManager.setSpeed(speed);
    _playbackSpeed.value = speed;
  }

  @override
  Future<void> kernelSetVolume(double volume) async {
    // Android 侧走系统音量（FlutterVolumeController），桌面恒 MPV 不经此内核
  }

  @override
  void cancelLongPressTimer() {}

  @override
  void dispose() {
    if (kDebugMode) {
      debugPrint('[DSDEBUG] IjkKernel.dispose: count=$_playerCount');
    }
    if (!isFullScreen.value) resetScreenRotation();
    if (!isCloseAll && _playerCount > 1) {
      _playerCount -= 1;
      return;
    }
    _playerCount = 0;
    kernelCommonDispose();
    statusListeners.clear();
    positionListeners.clear();
    _eventSub?.cancel();
    _eventSub = null;
    _preparedUrl = null; // 桥 release 连预备槽一并清（原生双槽释放）
    unawaited(KernelBridgeManager.release());
    unawaited(KernelBridgeManager.releaseTexture());
    textureId = null;
    WidgetsBinding.instance.removeObserver(this);
    _instance = null;
    super.dispose();
  }
}
