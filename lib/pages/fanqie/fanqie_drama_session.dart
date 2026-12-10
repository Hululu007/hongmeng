/// 番茄短剧/漫剧播放会话（2026-12-02 详情页内联播放批抽取）。
///
/// 原 FanqieDramaPlayerPage（独立全屏页）的整条播放链——取址、
/// bytevc2 就绪门、备核、切集、切档、进度记忆、自动接集——原样
/// 抽到本会话类，由短剧详情页持有：详情页页首原地挂内核视图播，
/// 全屏走内核视图自带的全屏路由（同一内核实例展开，进度天然
/// 不丢），不再 push 独立播放页。会话与页面解耦：页面只负责
/// 宿主布局与选集面，会话负责起播编排；取址/备核/就绪判定/历史
/// 读写都可注入，契约测试以假体直测起播参数与切档保位。
///
/// 全屏往返保进度的机制：全屏只是内核视图把同一 kernel 挂到
/// 全屏路由页再挂回来，会话层不参与、不重起播、不重 setDataSource
/// ——本类刻意不提供任何「进/出全屏」方法。
///
/// 起播后挂 15 秒首帧看门狗（对齐凡人 F1，2026-12-02 短剧取流批
/// 自原播放页改挂本会话）：源已交内核却一直不出首帧时按「本集
/// 加载超时无画面」定性报错，不再无限黑屏/转圈；引擎的确证缺源
/// （「本集暂无可播放的源」）与整链取流失效分开报。
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show ChangeNotifier, VoidCallback;
import 'package:flutter/widgets.dart' show BuildContext, Widget;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';

import 'package:ds_player/models/t4/t4.dart' show T4Quality;
import 'package:ds_player/plugin/mpv_kernel/mpv_kernel.dart' show MpvKernel;
import 'package:ds_player/plugin/player_kernel/kernel_id.dart';
import 'package:ds_player/plugin/player_kernel/kernel_view.dart';
import 'package:ds_player/plugin/player_kernel/kernel_view_config.dart';
import 'package:ds_player/plugin/player_kernel/models/data_source.dart';
import 'package:ds_player/plugin/player_kernel/player_kernel.dart';
import 'package:ds_player/services/player/kernel_factory.dart';
import 'package:ds_player/services/player/kernel_plugin.dart';
import 'package:ds_player/services/player/kernel_switcher.dart';

import '../../models/fanqie/episode_source.dart';
import '../../models/fanqie/media_item.dart';
import '../../services/fanqie/api_client.dart';
import '../../services/fanqie/drama_first_frame.dart';
import '../../services/fanqie/drama_history.dart';
import '../../services/fanqie/hongguo_primary.dart';
import '../../utils/storage_pref.dart';
import '../../services/fanqie/user_facing_error.dart';

/// 取址注入点（缺省走引擎 `/api/v1/videos/{itemId}`）。
typedef FanqieSourceResolver = Future<EpisodeSource> Function(Chapter episode);

/// 备核注入点（缺省：needMpv 走 MPV 指定备核，其余走用户设置内核）。
typedef FanqieKernelFactoryFn = Future<PlayerKernel> Function(bool needMpv);

/// bytevc2 解码就绪判定注入点（缺省走 KernelPluginManager）。
typedef FanqieByteVc2ReadinessFn =
    Future<({bool ready, String? reason})> Function();

/// 历史进度写入注入点（缺省走 DramaHistory.record）。
typedef FanqieHistoryRecorder =
    void Function({
      required String seriesId,
      required int episodeIndex,
      required int positionSeconds,
      required int durationSeconds,
      required String title,
      required String cover,
    });

/// 竖滑切集目标判定（纯函数，契约测试直测）：返回目标集索引；
/// 已到边界时 target 为 null、boundaryTip 给出到界文案（与原播放页
/// 的 toast 文案逐字一致）。
({int? target, String? boundaryTip}) dramaSwipeTarget({
  required int index,
  required int episodeCount,
  required bool up,
}) {
  if (up) {
    if (index >= episodeCount - 1) {
      return (target: null, boundaryTip: '已经是最后一集了');
    }
    return (target: index + 1, boundaryTip: null);
  }
  if (index <= 0) {
    return (target: null, boundaryTip: '已经是第一集了');
  }
  return (target: index - 1, boundaryTip: null);
}

/// bytevc2 解码未就绪（携带可直接上屏的中文引导，由
/// KernelPluginManager.byteVc2DecodeReadiness 给出）。
class _ByteVc2NotReady implements Exception {
  final String reason;
  const _ByteVc2NotReady(this.reason);

  @override
  String toString() => reason;
}

class FanqieDramaSession extends ChangeNotifier {
  FanqieDramaSession({
    required this.seriesId,
    required this.tab,
    required this.title,
    required this.cover,
    required this.episodes,
    FanqieSourceResolver? resolveSource,
    HongguoPrimaryResolver? hongguoPrimary,
    FanqieKernelFactoryFn? createKernel,
    FanqieByteVc2ReadinessFn? byteVc2Readiness,
    FanqieHistoryRecorder? recordHistory,
    DramaHistoryEntry? Function(String seriesId)? historyEntryOf,
    void Function(String message)? toast,
    void Function()? onPlaybackFailure,
    bool enableTick = true,
  }) : _resolveSource = resolveSource,
       _hongguoPrimary = hongguoPrimary,
       _createKernel = createKernel,
       _byteVc2Readiness = byteVc2Readiness,
       _recordHistory = recordHistory ?? DramaHistory.record,
       _historyEntryOf = historyEntryOf ?? DramaHistory.entryOf,
       _toast = toast ?? ((message) => SmartDialog.showToast(message)),
       _onPlaybackFailure = onPlaybackFailure,
       _enableTick = enableTick;

  final String seriesId;

  /// 目录/取址用的 ApiClient tab 名（漫剧/短剧，与详情页同口径）。
  final String tab;
  final String title;
  final String cover;
  final List<Chapter> episodes;

  final FanqieSourceResolver? _resolveSource;

  /// 红果正路裁决器（缺省无——详情页显式传入启用；未启用时取址
  /// 与基线逐字相同）。只在缺省取址路（无 resolveSource 注入）上
  /// 咨询，见 [_resolveDefault]。
  final HongguoPrimaryResolver? _hongguoPrimary;
  final FanqieKernelFactoryFn? _createKernel;
  final FanqieByteVc2ReadinessFn? _byteVc2Readiness;
  final FanqieHistoryRecorder _recordHistory;
  final DramaHistoryEntry? Function(String seriesId) _historyEntryOf;
  final void Function(String message) _toast;

  /// 起播失败回调（红果上游同步的失败触发口；缺省无——未注入时
  /// 失败路径与基线逐字相同）。同步侧自带节流，回调只管报信。
  final void Function()? _onPlaybackFailure;
  final bool _enableTick;

  PlayerKernel? _kernel;
  bool _kernelIsMpv = false;
  int _index = 0;
  bool _loading = false;
  String _error = '';
  EpisodeSource? _source;
  int _qualityIndex = 0;
  bool _started = false;
  final Map<String, EpisodeSource> _sourceCache = {};

  /// 逐集来源标（itemId → 「红果正路」/「番茄后备」）：裁决器在场
  /// 时在取址当场记账，按集存——切集/切核/切档都不丢。
  final Map<String, String> _routeLabels = {};
  final FirstFrameDeadline _firstFrameDeadline = FirstFrameDeadline();
  Timer? _firstFrameTimer;
  int _watchdogBaselineMs = 0;
  Timer? _tick;
  int _tickCount = 0;
  int _seq = 0;
  bool _switching = false;
  bool _disposed = false;

  PlayerKernel? get kernel => _kernel;
  int get index => _index;
  bool get loading => _loading;
  String get error => _error;
  EpisodeSource? get source => _source;
  int get qualityIndex => _qualityIndex;

  /// 是否已起播过（宿主据此在页首挂/卸播放区）。
  bool get started => _started;

  Chapter get episode => episodes[_index];

  /// 当前集的取流来源标（hongguoPrimaryRouteLabel /
  /// fanqieFallbackRouteLabel）；未启用红果正路、或本集还没取过
  /// 址时为空串——详情页据此在播放区下标清来源。
  String get sourceRouteLabel =>
      episodes.isEmpty ? '' : (_routeLabels[episode.itemId] ?? '');

  /// 当前集是否走了红果正路（弹幕/全部季等红果专属面的注入判据：
  /// 只有正路集挂，番茄后备集不挂）。
  bool get currentEpisodeIsHongguo =>
      sourceRouteLabel == hongguoPrimaryRouteLabel;

  /// 红果正路裁决器（详情页的弹幕/全部季接线要问它要本集 vid 与
  /// 红果剧 ID；未启用正路时为 null）。
  HongguoPrimaryResolver? get hongguoPrimary => _hongguoPrimary;

  /// 当前播放位置（毫秒；无内核/未起播回 0）——弹幕心跳的喂数口。
  int get positionMs => _kernel?.positionInMilliseconds ?? 0;

  /// 当前集总时长（毫秒；内核未报回 0）——弹幕取数的时长参数。
  int get durationMs => _kernel?.durationInMilliseconds ?? 0;

  /// 是否正在出画播放（弹幕心跳据此推进/暂停）。
  bool get isPlaying => _kernel?.playerStatus.value.isPlaying ?? false;

  /// 首次激活：起播第 [initialIndex] 集（带历史续播判定），并启动
  /// 进度记忆/自动接集的节拍器。重复调用只切集不起新节拍器。
  Future<void> start(int initialIndex) async {
    if (episodes.isEmpty) return;
    _started = true;
    if (_enableTick && _tick == null) {
      _tick = Timer.periodic(
        const Duration(milliseconds: 600),
        (_) => _onTick(),
      );
    }
    await playEpisode(
      initialIndex.clamp(0, episodes.length - 1),
      seekToHistory: true,
    );
  }

  // ---------- 取址与起播 ----------

  Future<EpisodeSource> _resolve(Chapter episode) async {
    final cached = _sourceCache[episode.itemId];
    if (cached != null) return cached;
    final override = _resolveSource;
    final EpisodeSource source;
    if (override != null) {
      source = await override(episode);
    } else {
      source = await _resolveDefault(episode);
    }
    _sourceCache[episode.itemId] = source;
    return source;
  }

  /// 缺省取址：启用红果正路时先问裁决器——命中直接用红果源并记
  /// 「红果正路」标；未命中/故障回落引擎阶梯并记「番茄后备」标。
  /// 阶梯调用本身与基线逐字相同（F2/F3 在 Rust 侧、本路不碰），
  /// 未启用裁决器时整段等价于基线行为。
  Future<EpisodeSource> _resolveDefault(Chapter episode) async {
    final primary = _hongguoPrimary;
    if (primary != null) {
      final index = episodes.indexWhere((c) => c.itemId == episode.itemId);
      if (index >= 0) {
        final hit = await primary.fetch(
          seriesId: seriesId,
          title: title,
          episodeIndex: index,
          totalEpisodes: episodes.length,
        );
        if (hit != null) {
          _routeLabels[episode.itemId] = hongguoPrimaryRouteLabel;
          return hit;
        }
        _routeLabels[episode.itemId] = fanqieFallbackRouteLabel;
      }
    }
    final map = await ApiClient.instance.content(episode.itemId, tab: tab);
    return EpisodeSource.fromResponse(map);
  }

  /// 按需备好内核：needMpv 的集必须 MPV（lavf 解密通道与 bytevc2
  /// 解码库都只在 MPV 一侧，判定见 dramaSourceNeedsMpv）；其余用
  /// 用户设置选的内核。已备内核够用时不换（避免切集重建）。
  Future<PlayerKernel> _ensureKernel(bool needMpv) async {
    final current = _kernel;
    if (current != null && (_kernelIsMpv || !needMpv)) return current;
    final override = _createKernel;
    final PlayerKernel next;
    if (override != null) {
      next = await override(needMpv);
    } else if (needMpv) {
      // 抛错（MPV 插件未装/加载失败）由调用方翻成真原因文案。
      next = await KernelFactory.createByKernel(KernelId.mpv);
    } else {
      next = await KernelFactory.create();
    }
    if (current != null && !current.isClosed) current.releasePlayCount();
    _kernel = next;
    _kernelIsMpv = next is MpvKernel;
    return next;
  }

  Future<({bool ready, String? reason})> _readiness() {
    final override = _byteVc2Readiness;
    if (override != null) return override();
    return KernelPluginManager.byteVc2DecodeReadiness();
  }

  Future<void> playEpisode(int index, {bool seekToHistory = false}) async {
    if (_switching || _disposed) return;
    if (index < 0 || index >= episodes.length) return;
    _switching = true;
    _started = true;
    final seq = ++_seq;
    _disarmFirstFrameWatchdog();
    _snapshotHistory();
    _index = index;
    _loading = true;
    _error = '';
    _qualityIndex = 0;
    notifyListeners();
    EpisodeSource? attemptSource;
    try {
      final source = attemptSource = await _resolve(episode);
      if (_disposed || seq != _seq) return;
      if (source.isBytevc2) {
        // bytevc2 分流门：解码靠 MPV 内核插件内嵌的 libbyteVC2dec.so，
        // 未就绪直接给引导文案（不让内核拿 undecodable 流空转报错）。
        final readiness = await _readiness();
        if (_disposed || seq != _seq) return;
        if (!readiness.ready) throw _ByteVc2NotReady(readiness.reason!);
        // 顺手预热宿主装载（Exo 扩展的库来源）；MPV 路不依赖它，
        // 失败不阻塞起播。
        unawaited(KernelPluginManager.ensureByteVc2Loaded());
      }
      final kernel = await _ensureKernel(dramaSourceNeedsMpv(source));
      if (_disposed || seq != _seq) return;
      await kernel.setDataSource(
        NetworkSource(videoSource: source.url, decryptionKey: source.keyHex),
        isLive: false,
        autoplay: true,
      );
      if (_disposed || seq != _seq) return;
      if (seekToHistory) {
        final history = _historyEntryOf(seriesId);
        if (history != null &&
            history.episodeIndex == index &&
            history.hasResumePoint) {
          unawaited(kernel.seekTo(Duration(seconds: history.positionSeconds)));
        }
      }
      _source = source;
      _loading = false;
      notifyListeners();
      _armFirstFrameWatchdog(seq);
      _recordHistory(
        seriesId: seriesId,
        episodeIndex: index,
        positionSeconds: 0,
        durationSeconds: 0,
        title: title,
        cover: cover,
      );
      _preloadNext(index);
    } catch (e) {
      if (_disposed || seq != _seq) return;
      _disarmFirstFrameWatchdog();
      _loading = false;
      _error = _episodeErrorText(e, attemptSource);
      _onPlaybackFailure?.call();
      notifyListeners();
    } finally {
      _switching = false;
    }
  }

  /// 下一集取址预热（只拉地址不建第二个内核，切集时直接命中缓存）。
  /// 取址之上再进一步：当前内核支持内核级预加载时（IJK 桥三法）把
  /// 下一集媒体也备好，切集在内核 setDataSource 内按 URL 命中提交。
  /// bytevc2/加密集走 MPV 专用链（解码库/CENC 都只在那侧），不进桥
  /// 预备；预加载开关关时只做原取址预热
  void _preloadNext(int index) {
    final next = index + 1;
    if (next >= episodes.length) return;
    unawaited(() async {
      try {
        final source = await _resolve(episodes[next]);
        final kernel = _kernel;
        if (kernel != null &&
            kernel.supportsKernelPreload &&
            Pref.preloadNextEpisode &&
            !source.isBytevc2 &&
            !source.isEncrypted) {
          await kernel.prepareNextSource(url: source.url);
        }
      } catch (_) {
        // 预热失败不提示，真正切过去时再报错。
      }
    }());
  }

  // ---------- 首帧看门狗（F1，对齐凡人） ----------

  /// 内核是否已有播放进度：位置越过 arm 时的基线 500ms 以上，或已
  /// 播完。DS 内核抽象没有 firstFrameRendered 信号（凡人原生播放器
  /// 有），以位置推进作等价近似：续播 seek 落点只算基线、其后不再
  /// 推进仍判卡死。
  bool _kernelProgressed(PlayerKernel kernel) =>
      kernel.isCompleted ||
      kernel.positionInMilliseconds > _watchdogBaselineMs + 500;

  /// 挂上首帧看门狗：源已交内核后 arm，到期仍没出首帧（含一直
  /// buffering）就按「本集加载超时无画面」定性失败。此前这一段完全
  /// 无界：内核既不出画也不发错误时，页面只剩黑屏/转圈无出口。
  /// 进度判定走 _onTick 的位置推进（见 [_kernelProgressed]）。
  void _armFirstFrameWatchdog(int seq) {
    _firstFrameTimer?.cancel();
    _watchdogBaselineMs = _kernel?.positionInMilliseconds ?? 0;
    _firstFrameDeadline.arm(DateTime.now());
    _firstFrameTimer = Timer(_firstFrameDeadline.timeout, () {
      _firstFrameTimer = null;
      if (_disposed || seq != _seq) return;
      if (_error.isNotEmpty) return;
      final kernel = _kernel;
      if (kernel != null && _kernelProgressed(kernel)) {
        _satisfyFirstFrameWatchdog();
        return;
      }
      if (!_firstFrameDeadline.expired(DateTime.now())) return;
      _loading = false;
      _error = dramaStalledFirstFrameText;
      _onPlaybackFailure?.call();
      notifyListeners();
    });
  }

  void _satisfyFirstFrameWatchdog() {
    _firstFrameDeadline.satisfy();
    _firstFrameTimer?.cancel();
    _firstFrameTimer = null;
  }

  void _disarmFirstFrameWatchdog() {
    _firstFrameDeadline.disarm();
    _firstFrameTimer?.cancel();
    _firstFrameTimer = null;
  }

  /// 错误文案：bytevc2 未就绪直接用就绪判定给的引导；引擎的 bytevc2
  /// 业务错误（救援路径也拣不到可达地址时）翻成装解码内核的引导；
  /// MPV 备核失败（加密/bytevc2 集）点明缺插件；引擎确证缺源与整链
  /// 取流失效分开报（对齐凡人 PlaybackIssue.missing 分层）；其余走
  /// 统一中文口径。
  String _episodeErrorText(Object error, EpisodeSource? attemptSource) {
    if (error is _ByteVc2NotReady) return error.reason;
    final raw = error.toString();
    if (raw.contains('本集暂无可播放的源')) return dramaMissingSourceText;
    if (raw.contains('暂不支持播放')) {
      return '这一集只有 bytevc2 编码的档位，需要带解码库的 MPV 内核'
          '才能播：请到插件中心 → 市场 → 「环境」安装或更新「MPV '
          '播放内核」到 1.0.5（内含 bytevc2 解码库）后重试。';
    }
    if (error is StateError &&
        attemptSource != null &&
        dramaSourceNeedsMpv(attemptSource)) {
      return '这一集需要 MPV 播放插件（加密解密 / bytevc2 解码），但'
          '插件未安装或加载失败；请到插件中心 → 市场 → 「环境」安装'
          '「MPV 播放内核」1.0.5 后重试。';
    }
    return userFacingError(error);
  }

  // ---------- 切集 / 切档 ----------

  /// 中区竖滑切集（内核视图只在全屏实例放行此手势，判据见
  /// episodeSwipeAllowed；内联实例挂同一回调也不会被触发）。
  void swipe(bool up) {
    final target = dramaSwipeTarget(
      index: _index,
      episodeCount: episodes.length,
      up: up,
    );
    if (target.target == null) {
      _toast(target.boundaryTip!);
      return;
    }
    unawaited(playEpisode(target.target!));
  }

  /// 手动切内核（2026-12-02 切核修复，自原播放页改挂本会话）：此前
  /// 会话的 KernelViewConfig 没注入 onKernelPick，底栏内核菜单点了
  /// 走 `onKernelPick?.call` 静默无操作——菜单看着活、点了没反应。
  /// 现接共用切换层 KernelSwitcher（与点播/直播同路：同源同位置
  /// 续播、失败自动回滚原内核）；加密/bytevc2 集先过拦口（只能
  /// MPV，拦住并明示）。
  Future<void> _switchKernel(KernelId target) async {
    final kernel = _kernel;
    if (kernel == null || _switching) return;
    final source = _source;
    if (source != null &&
        dramaKernelSwitchBlocked(
          sourceNeedsMpv: dramaSourceNeedsMpv(source),
          targetIsMpv: target == KernelId.mpv,
        )) {
      _toast(dramaKernelSwitchBlockedText);
      return;
    }
    final actual = kernelIdOf(kernel);
    if (KernelSwitcher.settleIfCurrent(actual: actual, target: target)) {
      return;
    }
    _switching = true;
    final seq = ++_seq;
    _disarmFirstFrameWatchdog();
    final position = kernel.positionInMilliseconds;
    final wasPlaying = kernel.playerStatus.value.isPlaying;
    try {
      await KernelSwitcher.switchKernel(
        current: kernel,
        target: target,
        currentKey: actual,
        resume: (fresh) async {
          _kernel = fresh;
          _kernelIsMpv = fresh is MpvKernel;
          notifyListeners();
          final src = _source;
          if (src != null) {
            await fresh.setDataSource(
              NetworkSource(
                videoSource: src.url,
                decryptionKey: src.keyHex,
              ),
              isLive: false,
              autoplay: wasPlaying,
              seekTo:
                  position > 0 ? Duration(milliseconds: position) : null,
            );
          }
        },
      );
      if (_disposed || seq != _seq) return;
      _armFirstFrameWatchdog(seq);
    } catch (e) {
      if (_disposed || seq != _seq) return;
      _toast('切换内核失败：${userFacingError(e)}');
    } finally {
      _switching = false;
    }
  }

  void onQualityChanged(int qualityIndex) {
    final source = _source;
    if (source == null) return;
    if (qualityIndex < 0 || qualityIndex >= source.variants.length) return;
    unawaited(_switchVariant(source.variants[qualityIndex], qualityIndex));
  }

  Future<void> _switchVariant(EpisodeVariant variant, int qualityIndex) async {
    final kernel = _kernel;
    if (kernel == null) return;
    if (variant.isBytevc2) {
      // 切到 bytevc2 档同样过解码就绪门：未就绪不切档、给引导 toast。
      final readiness = await _readiness();
      if (_disposed) return;
      if (!readiness.ready) {
        _toast(readiness.reason!);
        return;
      }
      unawaited(KernelPluginManager.ensureByteVc2Loaded());
    }
    final seq = ++_seq;
    final position = kernel.positionInMilliseconds;
    try {
      final target = await _ensureKernel(dramaVariantNeedsMpv(variant));
      if (_disposed || seq != _seq) return;
      await target.setDataSource(
        NetworkSource(videoSource: variant.url, decryptionKey: variant.keyHex),
        isLive: false,
        autoplay: true,
        seekTo: position > 0 ? Duration(milliseconds: position) : null,
      );
      if (_disposed || seq != _seq) return;
      _qualityIndex = qualityIndex;
      notifyListeners();
    } catch (e) {
      if (_disposed || seq != _seq) return;
      _toast('切换清晰度失败：${userFacingError(e)}');
    }
  }

  // ---------- 播完自动接集 + 进度记忆 ----------

  void _onTick() {
    final kernel = _kernel;
    if (kernel == null || _loading || _error.isNotEmpty) return;
    if (_firstFrameDeadline.pending && _kernelProgressed(kernel)) {
      _satisfyFirstFrameWatchdog();
    }
    _tickCount++;
    if (_tickCount % 8 == 0) _snapshotHistory(); // 约每 5 秒记一次
    if (kernel.isCompleted && !_switching) {
      if (_index < episodes.length - 1) {
        unawaited(playEpisode(_index + 1));
      } else {
        _snapshotHistory(finished: true);
      }
    }
  }

  void _snapshotHistory({bool finished = false}) {
    final kernel = _kernel;
    if (kernel == null) return;
    _recordHistory(
      seriesId: seriesId,
      episodeIndex: _index,
      positionSeconds: finished
          ? (kernel.durationInMilliseconds ~/ 1000)
          : kernel.positionInMilliseconds ~/ 1000,
      durationSeconds: kernel.durationInMilliseconds ~/ 1000,
      title: title,
      cover: cover,
    );
  }

  // ---------- 宿主接线 ----------

  /// 内核视图配置（内联宿主与全屏展开共用同一份）：回调全部闭包
  /// 到会话实时状态（index/source 现读），全屏路由页复制走的也是
  /// 这批回调——切集/切档在全屏里照常打到同一会话、同一内核。
  /// 标题只给剧名不带集数：全屏实例的配置在进屏时被复制冻结，
  /// 带集数会在全屏切集后停在旧集数误导用户（DS 详情页同病已避）。
  /// 刷剧 chrome 注入点（2026-12-10 刷剧批）：宿主详情页把
  /// `BingeChromeLayer` 构造器经此参传进内核视图配置，全屏刷剧
  /// 时内核视图用它替代标准控制层；不传则走标准全屏 chrome。
  /// 只加可选参，不改既有调用（`FanqieDramaDetailPage` 传，
  /// 其余调用点不受影响）。
  KernelViewConfig buildViewConfig({
    required VoidCallback onClose,
    required VoidCallback onShowEpisodes,
    Widget Function(BuildContext, PlayerKernel)? customChromeBuilder,
  }) {
    final source = _source;
    return KernelViewConfig(
      title: title,
      coverUrl: cover,
      onSwipeEpisode: swipe,
      onPrevEpisode: _index > 0
          ? () => unawaited(playEpisode(_index - 1))
          : null,
      onNextEpisode: _index < episodes.length - 1
          ? () => unawaited(playEpisode(_index + 1))
          : null,
      onShowEpisodes: onShowEpisodes,
      qualities: source == null || source.variants.length <= 1
          ? null
          : [
              for (final variant in source.variants)
                T4Quality(name: variant.name, url: variant.url),
            ],
      qualityIndex: () => _qualityIndex,
      onQualityChanged: onQualityChanged,
      onKernelPick: _switchKernel,
      onHostBackRequest: onClose,
      customChromeBuilder: customChromeBuilder,
    );
  }

  /// 关闭播放（宿主返回键/关闭钮）：存档进度后停播并释放内核，
  /// 会话对象保留——宿主再次点播即重新备核起播。
  Future<void> close() async {
    _seq++;
    _disarmFirstFrameWatchdog();
    _snapshotHistory();
    final kernel = _kernel;
    _kernel = null;
    _kernelIsMpv = false;
    _source = null;
    _loading = false;
    _error = '';
    _started = false;
    notifyListeners();
    if (kernel != null) {
      try {
        await kernel.pause();
      } catch (_) {}
      if (!kernel.isClosed) kernel.releasePlayCount();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _seq++;
    _disarmFirstFrameWatchdog();
    _tick?.cancel();
    _snapshotHistory();
    final kernel = _kernel;
    _kernel = null;
    if (kernel != null) {
      unawaited(() async {
        try {
          await kernel.pause();
        } catch (_) {}
        if (!kernel.isClosed) kernel.releasePlayCount();
      }());
    }
    super.dispose();
  }
}
