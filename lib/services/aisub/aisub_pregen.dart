import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'aisub_asr_engine.dart';
import 'aisub_audio_tap.dart';
import 'aisub_cue.dart';
import 'aisub_model_catalog.dart';
import 'aisub_model_store.dart';
import 'aisub_module_manager.dart';
import 'aisub_segmenter.dart';
import 'aisub_translator.dart';

/// 预生成结果（[complete] = 旁路跑满整片；中途断流但已有成果
/// 时 complete=false、文件照样落盘，页面如实告知）。
class AiSubPregenResult {
  const AiSubPregenResult({
    required this.file,
    required this.cueCount,
    required this.complete,
    required this.translatedAll,
  });

  /// 落盘的 SRT 文件。
  final File file;

  /// 生成 cue 条数。
  final int cueCount;

  /// 是否跑满整片。
  final bool complete;

  /// 是否全部译完（未配翻译接口时恒 false，文件是原文版）。
  final bool translatedAll;
}

/// 点播整片预生成（多源合映 aisub 批 P5）：旁路以最快速度解完整片
/// 音频（ffmpeg 不限速、ASR 逐片吃），定版 cue 攒批译完后按
/// SRT 落缓存——重播时它就是一条普通外挂字幕，走现行外挂管线
/// 直接加载，不再重复识别。缓存键 = 播流地址 sha256（换源/换
/// 线路地址变即失效，天然不串片）。
///
/// 诚实口径：整片时长决定耗时（识别是主要成本，长片要等），
/// 页面以进度弹窗明示已识别条数与可取消；中途取消不落盘。
class AiSubPregen {
  AiSubPregen({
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

  /// 缓存键（播流地址 sha256 全串）。
  static String cacheKeyOf(String mediaUrl) =>
      sha256.convert(mediaUrl.codeUnits).toString();

  /// 已预生成的 SRT（不存在/空文件返回 null）。
  File? cachedSrt(String mediaUrl) {
    final file = File(
      '${manager.srtCacheRoot.path}/${cacheKeyOf(mediaUrl)}.srt',
    );
    try {
      if (file.existsSync() && file.lengthSync() > 0) return file;
    } catch (_) {}
    return null;
  }

  /// 跑一次整片预生成。[onProgress] 回已定版条数；[cancelled]
  /// 查询回调返回 true 即中止（抛 [AiSubPregenException] 取消
  /// 文案、不落盘）。门未过/引擎旁路失败抛中文原因异常。
  Future<AiSubPregenResult> generate({
    required String mediaUrl,
    required Map<String, String> headers,
    void Function(int cueCount)? onProgress,
    bool Function()? cancelled,
  }) async {
    if (!manager.active.value) {
      throw AiSubPregenException('AI 实时字幕模块未启用');
    }
    final model = aiSubModelByCode(manager.langPref);
    if (model == null) {
      throw AiSubPregenException('识别语种设置不对，请到模块页重选');
    }
    if (!AiSubModelStore(manager).isInstalled(model)) {
      throw AiSubPregenException('「${model.title}」识别模型未下载，请先到模块页下载');
    }
    final ffmpegPath = manager.ffmpegPath;
    if (ffmpegPath == null) {
      throw AiSubPregenException('模块包缺音频旁路件（ffmpeg），请重装模块包');
    }
    final cApiPath = manager.nativeLibPath(AisubModuleManager.cApiLibName);
    if (cApiPath == null) {
      throw AiSubPregenException('模块包缺识别引擎原生库，请重装模块包');
    }

    final segmenter = AiSubSegmenter();
    final translator = AiSubTranslator(segmenter: segmenter);
    final engine = _engineFactory(
      cApiPath,
      manager.nativeLibPath(AisubModuleManager.ortLibName),
    );
    final tap = _tapFactory(ffmpegPath);
    final tapDone = Completer<String>();
    String? engineError;
    engine.onEvent = (e) {
      segmenter.accept(e);
      if (e.isFinal) onProgress?.call(segmenter.finalized.length);
    };
    engine.onError = (message) => engineError = message;
    tap.onPcm = (pcm, _) => engine.acceptPcm(pcm);
    tap.onError = (message) {
      if (!tapDone.isCompleted) tapDone.complete(message);
    };
    try {
      await engine.start(
        modelDir: manager.modelDir(model.code).path,
        model: model,
      );
      await tap.start(url: mediaUrl, headers: headers);
      // 等旁路到头（点播流解完 onDone/onError 都走 onError 通道，
      // 文案区分正常结束与异常中断）；取消轮询 300ms 一查。
      var endMessage = '';
      while (true) {
        if (cancelled?.call() == true) {
          throw AiSubPregenException('已取消预生成');
        }
        final done = await Future.any([
          tapDone.future,
          Future<String>.delayed(
            const Duration(milliseconds: 300),
            () => '',
          ),
        ]);
        if (done.isNotEmpty) {
          endMessage = done;
          break;
        }
      }
      engine.inputFinished();
      if (engineError != null) throw AiSubPregenException(engineError!);
      final cues = segmenter.finalized;
      if (cues.isEmpty) {
        throw AiSubPregenException(
          endMessage.contains('结束')
              ? '整片没有识别出语音（可能是纯音乐/无对白内容）'
              : '识别中断：$endMessage',
        );
      }
      var translatedAll = false;
      if (translator.configured) {
        translatedAll = await translator.flushAll();
      }
      final mode = aiSubDisplayModeOf(manager.displayModePref);
      final srt = aiCuesToSrt(normalizeAiCues(cues), mode);
      final out = File(
        '${manager.srtCacheRoot.path}/${cacheKeyOf(mediaUrl)}.srt',
      );
      await out.parent.create(recursive: true);
      await out.writeAsString(srt, flush: true);
      return AiSubPregenResult(
        file: out,
        cueCount: cues.length,
        complete: endMessage.contains('结束'),
        translatedAll: translatedAll,
      );
    } on AsrEngineException catch (e) {
      throw AiSubPregenException(e.message);
    } on AudioTapException catch (e) {
      throw AiSubPregenException(e.message);
    } finally {
      translator.dispose();
      await tap.stop();
      await engine.stop();
    }
  }
}

/// 预生成异常（中文原因，页面 toast 直显）。
class AiSubPregenException implements Exception {
  AiSubPregenException(this.message);
  final String message;
  @override
  String toString() => message;
}
