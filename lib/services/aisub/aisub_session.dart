import 'dart:async';

import 'package:get/get.dart';

import 'package:ds_player/services/subtitle/external_sub_controller.dart';
import 'package:ds_player/services/subtitle/sub_entry.dart';

import 'aisub_asr_engine.dart';
import 'aisub_audio_tap.dart';
import 'aisub_cue.dart';
import 'aisub_model_catalog.dart';
import 'aisub_model_store.dart';
import 'aisub_module_manager.dart';
import 'aisub_segmenter.dart';
import 'aisub_translator.dart';

/// AI 字幕会话状态（字幕面板 AI 段展示用）。
enum AiSubSessionState { idle, starting, running, stopped, unavailable }

/// AI 实时字幕会话（多源合映 aisub 批 P2/P4 编排层）：一个播放页一
/// 个会话——旁路取 PCM → 引擎识别 → 分句 → 攒批翻译 → 只走
/// [ExternalSubController] 的 live 条目上屏（不另起渲染层）。
///
/// 共存口径（与原有字幕的关系，定版）：AI 字幕就是一条外挂轨，
/// 占现行唯一激活位——开 AI 时先关内核侧已挂外挂（宿主
/// selectSubtitle(null) 口径），AI 条目激活；用户在面板里改选
/// 任何其它轨道/关闭，会话从激活位变化察觉并自停（不抢回）。
/// 换集时控制器 reset 清表，会话同样察觉自停，新集要手动重开
/// （不跨集偷跑流量与算力）。
///
/// 时轴锚定：旁路与引擎同起，引擎流时钟零点 = 旁路起点媒体位
/// 置；识别事件 + 锚点 = 媒体时间。点播 Seek 跳变 >2.5s 判定为
/// 跳转：清对齐点后 cue、旁路与引擎在新位置整段重启。直播断流
/// （旁路错误）2 秒后自动重连并整表清 cue 从当前时点续（用户
/// 口径）；点播旁路结束/出错只停会话并留中文状态，绝不扰播放。
class AiSubSession {
  AiSubSession({
    required this.manager,
    AsrEngine Function(String cApiPath, String? ortPath)? engineFactory,
    AudioTap Function(String ffmpegPath)? tapFactory,
  })  : _engineFactory = engineFactory ??
            ((cApi, ort) =>
                SherpaOnnxAsrEngine(cApiLibPath: cApi, ortLibPath: ort)),
        _tapFactory = tapFactory ??
            ((ffmpeg) => FfmpegAudioTap(ffmpegPath: ffmpeg));

  final AisubModuleManager manager;
  final AsrEngine Function(String cApiPath, String? ortPath) _engineFactory;
  final AudioTap Function(String ffmpegPath) _tapFactory;

  /// AI 字幕在字幕控制器里的条目 id（面板据此把该行从普通外挂
  /// 列表里摘出、归 AI 段展示）。
  static const String liveEntryId = 'aisub_live';

  /// 会话状态（面板 Obx 消费）。
  final state = AiSubSessionState.idle.obs;

  /// 中文状态行（面板展示：识别中/未配翻译/已停原因等）。
  final statusText = ''.obs;

  bool get isRunning => state.value == AiSubSessionState.running;

  /// 本会话显示态（起点 = 模块缺省；面板改即本会话生效并回写
  /// 缺省）。
  AiSubDisplayMode displayMode = AiSubDisplayMode.translated;

  ExternalSubController? _subs;
  SubEntry? _entry;
  AiSubSegmenter? _segmenter;
  AiSubTranslator? _translator;
  AsrEngine? _engine;
  AudioTap? _tap;
  Timer? _watch;
  Duration Function()? _positionOf;
  String _mediaUrl = '';
  Map<String, String> _headers = const {};
  bool _live = false;
  bool _registered = false;

  /// 时轴锚点：引擎流时钟零点对应的媒体位置。
  Duration _anchorMedia = Duration.zero;

  /// 上次轮询的播放位置与时刻（Seek 跳变判定用）。
  Duration _lastPos = Duration.zero;
  DateTime _lastPollAt = DateTime.now();

  /// 直播重连计时（断流后 2 秒重连，清 cue 续对齐）。
  Timer? _reconnectTimer;
  bool _stopping = false;

  /// 起会话。成功返回 true；门未过（模块停用/模型未下/原生件
  /// 缺失/引擎或旁路起不来）返回 false 且 [statusText] 给中文
  /// 原因——调用方（面板）据此 toast，不静默假活。
  Future<bool> start({
    required ExternalSubController subtitles,
    required String mediaUrl,
    required Map<String, String> headers,
    required Duration Function() positionOf,
    bool live = false,
  }) async {
    if (state.value == AiSubSessionState.starting || isRunning) {
      return isRunning;
    }
    _stopping = false;
    state.value = AiSubSessionState.starting;
    if (!manager.active.value) {
      return _failStart('AI 实时字幕模块未启用（到插件中心功能模块区开启）');
    }
    final model = aiSubModelByCode(manager.langPref);
    if (model == null) {
      return _failStart('识别语种设置不对，请到模块页重选');
    }
    if (!AiSubModelStore(manager).isInstalled(model)) {
      return _failStart('「${model.title}」识别模型未下载，请先到模块页下载');
    }
    final ffmpegPath = manager.ffmpegPath;
    if (ffmpegPath == null) {
      return _failStart('模块包缺音频旁路件（ffmpeg），请重装模块包');
    }
    final cApiPath = manager.nativeLibPath(AisubModuleManager.cApiLibName);
    if (cApiPath == null) {
      return _failStart('模块包缺识别引擎原生库，请重装模块包');
    }
    final ortPath = manager.nativeLibPath(AisubModuleManager.ortLibName);

    _subs = subtitles;
    _mediaUrl = mediaUrl;
    _headers = headers;
    _positionOf = positionOf;
    _live = live;
    displayMode = aiSubDisplayModeOf(manager.displayModePref);

    _segmenter = AiSubSegmenter();
    _translator = AiSubTranslator(
      segmenter: _segmenter!,
      onTranslationsLanded: _pushCues,
    );
    _entry = SubEntry(
      id: liveEntryId,
      name: 'AI 实时字幕（${model.title}）',
      origin: SubOrigin.external,
      lang: model.code,
      isLocal: true,
    );
    subtitles.upsertLiveCues(_entry!, const []);
    subtitles.activate(_entry);
    _registered = true;

    final started = await _startPipeline(
      model: model,
      ffmpegPath: ffmpegPath,
      cApiPath: cApiPath,
      ortPath: ortPath,
      from: live ? Duration.zero : positionOf(),
    );
    if (!started) return false;
    state.value = AiSubSessionState.running;
    statusText.value = _translator!.configured
        ? '识别中（${model.title}模型）'
        : '识别中 · 未配置翻译接口，只出原文（设置 → AI 填 Key 或用 DeepSeek 一键预设）';
    _lastPos = positionOf();
    _lastPollAt = DateTime.now();
    _watch = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => _onWatchTick(),
    );
    return true;
  }

  /// 起旁路＋引擎一段（初起与 Seek/重连重启共用）：锚点落在
  /// [from]，引擎流时钟从零计。
  Future<bool> _startPipeline({
    required AiSubModelEntry model,
    required String ffmpegPath,
    required String cApiPath,
    required String? ortPath,
    required Duration from,
  }) async {
    final engine = _engineFactory(cApiPath, ortPath);
    engine.onEvent = _onEngineEvent;
    engine.onError = (message) => unawaited(_onPipelineError(message));
    _engine = engine;
    try {
      await engine.start(
        modelDir: manager.modelDir(model.code).path,
        model: model,
      );
    } on AsrEngineException catch (e) {
      return _failStart(e.message);
    } catch (_) {
      return _failStart('识别引擎启动失败');
    }
    final tap = _tapFactory(ffmpegPath);
    tap.onPcm = (pcm, _) => engine.acceptPcm(pcm);
    tap.onError = (message) => unawaited(_onTapError(message));
    _tap = tap;
    _anchorMedia = from;
    try {
      await tap.start(
        url: _mediaUrl,
        headers: _headers,
        startAt: _live ? Duration.zero : from,
        live: _live,
      );
    } on AudioTapException catch (e) {
      return _failStart(e.message);
    } catch (_) {
      return _failStart('音频旁路启动失败');
    }
    return true;
  }

  bool _failStart(String reason) {
    statusText.value = reason;
    state.value = AiSubSessionState.unavailable;
    unawaited(_teardown(removeEntry: true));
    return false;
  }

  void _onEngineEvent(AsrEvent e) {
    final segmenter = _segmenter;
    if (segmenter == null || _stopping) return;
    segmenter.accept(AsrEvent(
      text: e.text,
      isFinal: e.isFinal,
      start: _anchorMedia + e.start,
      end: _anchorMedia + e.end,
    ));
    if (e.isFinal) _translator?.notifyCueFinalized();
    _pushCues();
  }

  /// 把分句器快照按当前显示态整表推给字幕控制器（唯一上屏路）。
  void _pushCues() {
    final subs = _subs;
    final entry = _entry;
    final segmenter = _segmenter;
    if (subs == null || entry == null || segmenter == null) return;
    if (!_registered) return;
    subs.upsertLiveCues(entry, [
      for (final cue in normalizeAiCues(segmenter.snapshot()))
        SubCue(
          start: cue.start,
          end: cue.end,
          text: cue.displayText(displayMode),
        ),
    ]);
  }

  /// 切显示态（面板调用）：本会话即时重推 + 回写模块缺省。
  void setDisplayMode(AiSubDisplayMode mode) {
    displayMode = mode;
    manager.displayModePref = mode.name;
    _pushCues();
  }

  /// 切识别语种（面板调用）：运行中需重启会话才生效——本层只落
  /// 缺省并回报「需重开」，由面板关开一次完成，不在此处偷重启。
  bool setLang(String code) {
    manager.langPref = code;
    return isRunning;
  }

  /// 引擎运行中出错：字幕静默收尾（用户口径：旁路/识别失败不
  /// 扰播放），状态留中文原因供面板展示。
  Future<void> _onPipelineError(String message) async {
    if (_stopping || !isRunning) return;
    statusText.value = message;
    state.value = AiSubSessionState.stopped;
    await _teardown(removeEntry: true);
  }

  /// 旁路出错/结束：直播走重连（清 cue 从当前时点续）；点播整
  /// 段收尾（流放完是正常终结，识别成果保留在表里直到用户关）。
  Future<void> _onTapError(String message) async {
    if (_stopping || !isRunning) return;
    if (_live) {
      statusText.value = '直播断流，正在重连字幕…';
      await _teardownPipelineOnly();
      _segmenter?.resetAll();
      _pushCues();
      _reconnectTimer?.cancel();
      _reconnectTimer = Timer(const Duration(seconds: 2), () async {
        if (_stopping || !isRunning) return;
        final model = aiSubModelByCode(manager.langPref);
        final ffmpegPath = manager.ffmpegPath;
        final cApiPath =
            manager.nativeLibPath(AisubModuleManager.cApiLibName);
        if (model == null || ffmpegPath == null || cApiPath == null) {
          await _onPipelineError('字幕重连失败：模块原生件缺失');
          return;
        }
        final ok = await _startPipeline(
          model: model,
          ffmpegPath: ffmpegPath,
          cApiPath: cApiPath,
          ortPath: manager.nativeLibPath(AisubModuleManager.ortLibName),
          from: _positionOf?.call() ?? Duration.zero,
        );
        if (ok) statusText.value = '识别中（已重连）';
      });
      return;
    }
    // 点播：旁路到头/中断——停新识别，已识别 cue 留表继续显示。
    statusText.value = '识别已停（$message），已识别部分保留显示';
    state.value = AiSubSessionState.stopped;
    await _teardownPipelineOnly();
    _watch?.cancel();
    _watch = null;
  }

  /// 测试钩子：手动驱动一次看门（契约测试用，免等 500ms 轮询）。
  void debugWatchTick() => _onWatchTick();

  /// 轮询看门（500ms）：共存自停（激活位被改选/换集清表）＋点播
  /// Seek 跳变重对齐。
  void _onWatchTick() {
    final subs = _subs;
    if (subs == null || _stopping) return;
    if (!isRunning) return;
    // 换集/退页：控制器清表 → 条目消失，会话自停。
    final stillThere = subs.entries.any((e) => e.id == liveEntryId);
    if (!stillThere) {
      unawaited(stop());
      return;
    }
    // 共存：激活位被用户改选到别的轨/关闭 → 自停不抢回。
    if (subs.active.value?.id != liveEntryId) {
      unawaited(stop());
      return;
    }
    if (_live) return;
    final positionOf = _positionOf;
    if (positionOf == null) return;
    final now = DateTime.now();
    final pos = positionOf();
    final elapsed = now.difference(_lastPollAt);
    final moved = pos - _lastPos;
    final drift = moved - elapsed;
    _lastPos = pos;
    _lastPollAt = now;
    if (drift.inMilliseconds.abs() > 2500) {
      unawaited(_realignTo(pos));
    }
  }

  /// Seek 重对齐：对齐点后的 cue 作废（分句器口径），旁路与引擎
  /// 在新位置整段重启（旧流时钟锚点失效，必须换锚）。
  Future<void> _realignTo(Duration pos) async {
    if (_stopping || !isRunning) return;
    _segmenter?.realign(pos);
    _pushCues();
    await _teardownPipelineOnly();
    final model = aiSubModelByCode(manager.langPref);
    final ffmpegPath = manager.ffmpegPath;
    final cApiPath = manager.nativeLibPath(AisubModuleManager.cApiLibName);
    if (model == null || ffmpegPath == null || cApiPath == null) {
      await _onPipelineError('重对齐失败：模块原生件缺失');
      return;
    }
    final ok = await _startPipeline(
      model: model,
      ffmpegPath: ffmpegPath,
      cApiPath: cApiPath,
      ortPath: manager.nativeLibPath(AisubModuleManager.ortLibName),
      from: pos,
    );
    if (!ok) return;
    _lastPos = pos;
    _lastPollAt = DateTime.now();
  }

  /// 停会话（面板关/共存自停/退页）：全拆 + 摘条目。
  Future<void> stop() async {
    if (_stopping) return;
    _stopping = true;
    _reconnectTimer?.cancel();
    _watch?.cancel();
    _watch = null;
    await _teardown(removeEntry: true);
    if (state.value != AiSubSessionState.unavailable) {
      state.value = AiSubSessionState.stopped;
    }
  }

  /// 只停旁路＋引擎（保留分句表与条目：点播旁路到头时成果留显、
  /// 重连/重对齐重启管道时用）。
  Future<void> _teardownPipelineOnly() async {
    final tap = _tap;
    final engine = _engine;
    _tap = null;
    _engine = null;
    await tap?.stop();
    await engine?.stop();
  }

  Future<void> _teardown({required bool removeEntry}) async {
    await _teardownPipelineOnly();
    _translator?.dispose();
    _translator = null;
    if (removeEntry && _registered) {
      _subs?.removeLiveEntry(liveEntryId);
    }
    _registered = false;
  }
}
