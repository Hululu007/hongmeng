import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'aisub_model_catalog.dart';
import 'aisub_segmenter.dart';

/// ASR 引擎端口（多源合映 aisub 批）：会话层只认本端口——喂 16kHz
/// 单声道 s16le PCM、收 [AsrEvent]（**流时钟**：自引擎 start 起
/// 的相对时间，会话层按锚点换算成媒体时间轴）。引擎实现可换
/// （本批 = sherpa-onnx FFI；测试用假引擎）。
///
/// 失败语义：start 失败抛 [AsrEngineException]（中文原因）；运行
/// 中出错走 onError 回调报一次中文原因后自停——会话层收到即静默
/// 收尾字幕，绝不打扰播放（用户口径）。
abstract class AsrEngine {
  /// 识别事件回调（会话层注入）。
  void Function(AsrEvent event)? onEvent;

  /// 运行中错误回调（中文原因；回调后引擎已自停）。
  void Function(String message)? onError;

  /// 启动识别（[modelDir] = 模型落盘目录，[model] = 目录条目）。
  Future<void> start({
    required String modelDir,
    required AiSubModelEntry model,
  });

  /// 喂一段 PCM（16kHz 单声道 s16le；任意长度，引擎内按 100ms
  /// 分片喂识别器）。
  void acceptPcm(Uint8List pcm);

  /// 流结束（点播整片预生成收尾）：冲刷剩余音频并把最后一句以
  /// 定版事件发出。
  void inputFinished();

  /// 停止并释放原生资源（幂等）。
  Future<void> stop();
}

/// ASR 引擎异常（中文原因，供会话层转状态文案）。
class AsrEngineException implements Exception {
  AsrEngineException(this.message);
  final String message;
  @override
  String toString() => message;
}

// ================= sherpa-onnx C API FFI 绑定（钉版 1.13.4） =================
//
// ⚠️ 打包门禁（REPORT_AISUB.md 未验清单第一位）：本绑定的结构体
// 布局按 sherpa-onnx 1.13.4 的 c-api.h 书写；模块包上架前必须
// 以官方 Dart 包（sherpa_onnx_android_arm64 1.13.4，pub 归档
// sha256 已钉）内的同版绑定源码逐字段复核本文件的结构体字段
// 顺序——布局错位在真机上是原生崩溃，Dart 层拦不住。复核脚本
// 随打包件走（fix_aisub/package/pack_aisub_module.py 的 check
// 步）。字符串字段一律给空串而非 nullptr（与官方 Dart 绑定同
// 口径：C++ 侧多处按 std::string 直读，nullptr 有崩溃风险）。

final class _FeatConfig extends Struct {
  @Int32()
  external int sampleRate;
  @Int32()
  external int featureDim;
}

final class _TransducerConfig extends Struct {
  external Pointer<Utf8> encoder;
  external Pointer<Utf8> decoder;
  external Pointer<Utf8> joiner;
}

final class _ParaformerConfig extends Struct {
  external Pointer<Utf8> encoder;
  external Pointer<Utf8> decoder;
}

final class _Zipformer2CtcConfig extends Struct {
  external Pointer<Utf8> model;
}

final class _NeMoCtcConfig extends Struct {
  external Pointer<Utf8> model;
}

final class _ToneCtcConfig extends Struct {
  external Pointer<Utf8> model;
}

final class _ModelConfig extends Struct {
  external _TransducerConfig transducer;
  external _ParaformerConfig paraformer;
  external _Zipformer2CtcConfig zipformer2Ctc;
  external _NeMoCtcConfig nemoCtc;
  external _ToneCtcConfig toneCtc;
  external Pointer<Utf8> tokens;
  @Int32()
  external int numThreads;
  external Pointer<Utf8> provider;
  @Int32()
  external int debug;
  external Pointer<Utf8> modelType;
  external Pointer<Utf8> modelingUnit;
  external Pointer<Utf8> bpeVocab;
  external Pointer<Utf8> tokensBuf;
  @Int32()
  external int tokensBufSize;
}

final class _CtcFstDecoderConfig extends Struct {
  external Pointer<Utf8> graph;
  @Int32()
  external int maxActive;
}

final class _HrConfig extends Struct {
  external Pointer<Utf8> lexicon;
  external Pointer<Utf8> ruleFsts;
}

final class _RecognizerConfig extends Struct {
  external _FeatConfig featConfig;
  external _ModelConfig modelConfig;
  external Pointer<Utf8> decodingMethod;
  @Int32()
  external int maxActivePaths;
  @Int32()
  external int enableEndpoint;
  @Float()
  external double rule1MinTrailingSilence;
  @Float()
  external double rule2MinTrailingSilence;
  @Float()
  external double rule3MinUtteranceLength;
  external Pointer<Utf8> hotwordsFile;
  @Float()
  external double hotwordsScore;
  external _CtcFstDecoderConfig ctcFstDecoderConfig;
  external Pointer<Utf8> ruleFsts;
  external Pointer<Utf8> ruleFars;
  @Float()
  external double blankPenalty;
  external Pointer<Utf8> hotwordsBuf;
  @Int32()
  external int hotwordsBufSize;
  external _HrConfig hr;
}

final class _Result extends Struct {
  external Pointer<Utf8> text;
  external Pointer<Pointer<Utf8>> tokens;
  external Pointer<Float> timestamps;
  @Int32()
  external int count;
}

typedef _CreateRecognizerNative = Pointer<Void> Function(
    Pointer<_RecognizerConfig>);
typedef _DestroyRecognizerNative = Void Function(Pointer<Void>);
typedef _CreateStreamNative = Pointer<Void> Function(Pointer<Void>);
typedef _DestroyStreamNative = Void Function(Pointer<Void>);
typedef _AcceptWaveformNative = Void Function(
    Pointer<Void>, Float, Pointer<Float>, Int32);
typedef _IsReadyNative = Int32 Function(Pointer<Void>, Pointer<Void>);
typedef _DecodeNative = Void Function(Pointer<Void>, Pointer<Void>);
typedef _GetResultNative = Pointer<_Result> Function(
    Pointer<Void>, Pointer<Void>);
typedef _DestroyResultNative = Void Function(Pointer<_Result>);
typedef _IsEndpointNative = Int32 Function(Pointer<Void>, Pointer<Void>);
typedef _ResetStreamNative = Void Function(Pointer<Void>, Pointer<Void>);
typedef _InputFinishedNative = Void Function(Pointer<Void>);

/// sherpa-onnx 流式识别引擎（C API 子集：OnlineRecognizer 贪心
/// 解码 + 端点检测）。原生件来自 aisub 模块包（管理器给路径），
/// 主包不带任何 .so——本类在模块未装时根本不会被实例化到 start。
class SherpaOnnxAsrEngine extends AsrEngine {
  SherpaOnnxAsrEngine({
    required this.cApiLibPath,
    required this.ortLibPath,
  });

  /// libsherpa-onnx-c-api.so 绝对路径（模块 native 目录）。
  final String cApiLibPath;

  /// libonnxruntime.so 绝对路径（先于 c-api 打开，喂其 DT_NEEDED）。
  final String? ortLibPath;

  Pointer<Void>? _recognizer;
  Pointer<Void>? _stream;
  final List<Pointer<Utf8>> _ownedStrings = [];
  Pointer<_RecognizerConfig>? _config;

  late final _CreateRecognizerNative _createRecognizer;
  late final void Function(Pointer<Void>) _destroyRecognizer;
  late final _CreateStreamNative _createStream;
  late final void Function(Pointer<Void>) _destroyStream;
  late final void Function(Pointer<Void>, double, Pointer<Float>, int)
      _acceptWaveform;
  late final int Function(Pointer<Void>, Pointer<Void>) _isReady;
  late final void Function(Pointer<Void>, Pointer<Void>) _decode;
  late final _GetResultNative _getResult;
  late final void Function(Pointer<_Result>) _destroyResult;
  late final int Function(Pointer<Void>, Pointer<Void>) _isEndpoint;
  late final void Function(Pointer<Void>, Pointer<Void>) _resetStream;
  late final void Function(Pointer<Void>) _inputFinished;

  bool _running = false;
  bool _errored = false;

  /// 已喂样本总数（流时钟基准，16kHz）。
  int _fedSamples = 0;

  /// 当前识别段起点样本号（端点 reset 后清零基准）。
  int _segmentStartSamples = 0;

  /// 当前句首个非空中间结果的流时钟（无 token 时间戳时近似起点）。
  Duration? _utteranceFirstSeenAt;

  String _lastPartialText = '';

  /// PCM 残量缓冲（不足 100ms 的尾巴留下次拼）。
  final BytesBuilder _pending = BytesBuilder(copy: false);

  static const int _sampleRate = 16000;
  static const int _chunkSamples = 1600; // 100ms

  Pointer<Utf8> _str(String value) {
    final p = value.toNativeUtf8();
    _ownedStrings.add(p);
    return p;
  }

  @override
  Future<void> start({
    required String modelDir,
    required AiSubModelEntry model,
  }) async {
    if (_running) await stop();
    _errored = false;
    DynamicLibrary lib;
    try {
      final ort = ortLibPath;
      if (ort != null && ort.isNotEmpty) {
        try {
          DynamicLibrary.open(ort);
        } catch (_) {
          // onnxruntime 打开失败不先判死：c-api 的 DT_NEEDED 可能
          // 自行解析成功，真正的门在下一行。
        }
      }
      lib = DynamicLibrary.open(cApiLibPath);
    } catch (_) {
      throw AsrEngineException('识别引擎原生库加载失败（模块原生件可能不完整，请重装模块）');
    }
    _createRecognizer = lib.lookupFunction<_CreateRecognizerNative,
        Pointer<Void> Function(Pointer<_RecognizerConfig>)>(
        'SherpaOnnxCreateOnlineRecognizer');
    _destroyRecognizer = lib.lookupFunction<_DestroyRecognizerNative,
        void Function(Pointer<Void>)>('SherpaOnnxDestroyOnlineRecognizer');
    _createStream = lib.lookupFunction<_CreateStreamNative,
        Pointer<Void> Function(Pointer<Void>)>('SherpaOnnxCreateOnlineStream');
    _destroyStream = lib.lookupFunction<_DestroyStreamNative,
        void Function(Pointer<Void>)>('SherpaOnnxDestroyOnlineStream');
    _acceptWaveform = lib.lookupFunction<_AcceptWaveformNative,
        void Function(Pointer<Void>, double, Pointer<Float>, int)>(
        'SherpaOnnxAcceptWaveformOnline');
    _isReady = lib.lookupFunction<_IsReadyNative,
        int Function(Pointer<Void>, Pointer<Void>)>(
        'SherpaOnnxIsOnlineRecognizerReady');
    _decode = lib.lookupFunction<_DecodeNative,
        void Function(Pointer<Void>, Pointer<Void>)>(
        'SherpaOnnxDecodeOnlineStream');
    _getResult = lib.lookupFunction<_GetResultNative,
        Pointer<_Result> Function(Pointer<Void>, Pointer<Void>)>(
        'SherpaOnnxGetOnlineStreamResult');
    _destroyResult = lib.lookupFunction<_DestroyResultNative,
        void Function(Pointer<_Result>)>(
        'SherpaOnnxDestroyOnlineRecognizerResult');
    _isEndpoint = lib.lookupFunction<_IsEndpointNative,
        int Function(Pointer<Void>, Pointer<Void>)>('SherpaOnnxIsEndpoint');
    _resetStream = lib.lookupFunction<_ResetStreamNative,
        void Function(Pointer<Void>, Pointer<Void>)>(
        'SherpaOnnxResetOnlineStream');
    _inputFinished = lib.lookupFunction<_InputFinishedNative,
        void Function(Pointer<Void>)>('SherpaOnnxOnlineStreamInputFinished');

    final config = calloc<_RecognizerConfig>();
    _config = config;
    final ref = config.ref;
    ref.featConfig.sampleRate = _sampleRate;
    ref.featConfig.featureDim = 80;
    ref.modelConfig.transducer.encoder = _str('$modelDir/${model.encoder}');
    ref.modelConfig.transducer.decoder = _str('$modelDir/${model.decoder}');
    ref.modelConfig.transducer.joiner = _str('$modelDir/${model.joiner}');
    ref.modelConfig.paraformer.encoder = _str('');
    ref.modelConfig.paraformer.decoder = _str('');
    ref.modelConfig.zipformer2Ctc.model = _str('');
    ref.modelConfig.nemoCtc.model = _str('');
    ref.modelConfig.toneCtc.model = _str('');
    ref.modelConfig.tokens = _str('$modelDir/${model.tokens}');
    ref.modelConfig.numThreads = 2;
    ref.modelConfig.provider = _str('cpu');
    ref.modelConfig.debug = 0;
    ref.modelConfig.modelType = _str('');
    ref.modelConfig.modelingUnit = _str(model.modelingUnit);
    ref.modelConfig.bpeVocab =
        _str(model.bpeVocab.isEmpty ? '' : '$modelDir/${model.bpeVocab}');
    ref.modelConfig.tokensBuf = _str('');
    ref.modelConfig.tokensBufSize = 0;
    ref.decodingMethod = _str('greedy_search');
    ref.maxActivePaths = 4;
    ref.enableEndpoint = 1;
    // 端点口径：静音 2.4s 断句（rule1）/长静音 1.2s（rule2 需
    // 已有文本）/单句最长 20s 强断（rule3）——字幕分句的通行值。
    ref.rule1MinTrailingSilence = 2.4;
    ref.rule2MinTrailingSilence = 1.2;
    ref.rule3MinUtteranceLength = 20.0;
    ref.hotwordsFile = _str('');
    ref.hotwordsScore = 1.5;
    ref.ctcFstDecoderConfig.graph = _str('');
    ref.ctcFstDecoderConfig.maxActive = 3000;
    ref.ruleFsts = _str('');
    ref.ruleFars = _str('');
    ref.blankPenalty = 0.0;
    ref.hotwordsBuf = _str('');
    ref.hotwordsBufSize = 0;
    ref.hr.lexicon = _str('');
    ref.hr.ruleFsts = _str('');

    final recognizer = _createRecognizer(config);
    if (recognizer == nullptr) {
      await stop();
      throw AsrEngineException('识别引擎创建失败（模型文件可能不完整，请在模块页重下模型）');
    }
    _recognizer = recognizer;
    final stream = _createStream(recognizer);
    if (stream == nullptr) {
      await stop();
      throw AsrEngineException('识别引擎创建失败（流创建失败）');
    }
    _stream = stream;
    _fedSamples = 0;
    _segmentStartSamples = 0;
    _utteranceFirstSeenAt = null;
    _lastPartialText = '';
    _pending.clear();
    _running = true;
  }

  @override
  void acceptPcm(Uint8List pcm) {
    if (!_running || _errored || pcm.isEmpty) return;
    _pending.add(pcm);
    try {
      _drain(final_: false);
    } catch (_) {
      _fail('识别引擎运行出错，AI 字幕已停');
    }
  }

  @override
  void inputFinished() {
    if (!_running || _errored) return;
    try {
      _drain(final_: true);
      final stream = _stream;
      if (stream != null) {
        _inputFinished(stream);
        _decodeAvailable();
        _emitResult(final_: true);
      }
    } catch (_) {
      _fail('识别引擎收尾出错');
    }
  }

  /// 把缓冲里满 100ms 的分片逐片喂入并解码出事件；final_ 时残量
  /// 不足一片也喂（预生成收尾不留尾巴）。
  void _drain({required bool final_}) {
    final bytes = _pending.takeBytes();
    var offset = 0;
    final total = bytes.length;
    // s16le：奇数个字节时最后一个字节留作下次拼接（final_ 丢弃）。
    final usable = total - (total % 2);
    while (true) {
      final remain = usable - offset;
      if (remain <= 0) break;
      if (remain < _chunkSamples * 2 && !final_) {
        // 不满一片：把剩余（含奇数尾巴）塞回缓冲等下次。
        _pending.add(Uint8List.sublistView(bytes, offset, total));
        return;
      }
      final take = remain >= _chunkSamples * 2
          ? _chunkSamples * 2
          : remain - (remain % 2);
      _feedChunk(bytes, offset, take);
      offset += take;
    }
    if (final_ && offset < total) {
      // 收尾残量不足 2 字节对齐：忽略不计（<1 个样本）。
    } else if (offset < total) {
      _pending.add(Uint8List.sublistView(bytes, offset, total));
    }
  }

  void _feedChunk(Uint8List bytes, int offset, int byteCount) {
    final recognizer = _recognizer;
    final stream = _stream;
    if (recognizer == null || stream == null) return;
    final n = byteCount ~/ 2;
    final samples = calloc<Float>(n);
    try {
      final view = bytes.buffer.asByteData(bytes.offsetInBytes + offset);
      for (var i = 0; i < n; i++) {
        samples[i] = view.getInt16(i * 2, Endian.little) / 32768.0;
      }
      _acceptWaveform(stream, _sampleRate.toDouble(), samples, n);
      _fedSamples += n;
      _decodeAvailable();
      _emitResult(final_: false);
    } finally {
      calloc.free(samples);
    }
  }

  void _decodeAvailable() {
    final recognizer = _recognizer;
    final stream = _stream;
    if (recognizer == null || stream == null) return;
    var guard = 0;
    while (_isReady(recognizer, stream) != 0 && guard++ < 64) {
      _decode(recognizer, stream);
    }
  }

  Duration get _streamNow =>
      Duration(microseconds: _fedSamples * 1000000 ~/ _sampleRate);

  Duration get _segmentBase => Duration(
      microseconds: _segmentStartSamples * 1000000 ~/ _sampleRate);

  /// 读当前结果并产事件：端点 → 定版事件 + reset 换段；否则文本
  /// 变化时产中间事件（草稿整句替换口径）。
  void _emitResult({required bool final_}) {
    final recognizer = _recognizer;
    final stream = _stream;
    if (recognizer == null || stream == null) return;
    final resultPtr = _getResult(recognizer, stream);
    if (resultPtr == nullptr) return;
    try {
      final r = resultPtr.ref;
      final text = r.text.toDartString().trim();
      Duration start;
      Duration end;
      if (r.count > 0 && r.timestamps != nullptr) {
        final first = r.timestamps[0];
        final last = r.timestamps[r.count - 1];
        start = _segmentBase +
            Duration(microseconds: (first * 1000000).round());
        // 末 token 时间戳是其起点，补 250ms 近似其时长。
        end = _segmentBase +
            Duration(microseconds: (last * 1000000).round()) +
            const Duration(milliseconds: 250);
      } else {
        start = _utteranceFirstSeenAt ?? _segmentBase;
        end = _streamNow;
      }
      final endpoint = final_ || _isEndpoint(recognizer, stream) != 0;
      if (endpoint) {
        if (text.isNotEmpty) {
          onEvent?.call(AsrEvent(
            text: text,
            isFinal: true,
            start: start,
            end: end,
          ));
        }
        _resetStream(recognizer, stream);
        _segmentStartSamples = _fedSamples;
        _utteranceFirstSeenAt = null;
        _lastPartialText = '';
      } else if (text.isNotEmpty) {
        _utteranceFirstSeenAt ??= _streamNow;
        if (text != _lastPartialText) {
          _lastPartialText = text;
          onEvent?.call(AsrEvent(
            text: text,
            isFinal: false,
            start: start,
            end: end,
          ));
        }
      }
    } finally {
      _destroyResult(resultPtr);
    }
  }

  void _fail(String message) {
    if (_errored) return;
    _errored = true;
    _running = false;
    onError?.call(message);
  }

  @override
  Future<void> stop() async {
    _running = false;
    final stream = _stream;
    final recognizer = _recognizer;
    _stream = null;
    _recognizer = null;
    try {
      if (stream != null) _destroyStream(stream);
      if (recognizer != null) _destroyRecognizer(recognizer);
    } catch (_) {
      // 释放失败静默：进程级资源由系统回收兜底。
    }
    final config = _config;
    _config = null;
    if (config != null) calloc.free(config);
    for (final p in _ownedStrings) {
      calloc.free(p);
    }
    _ownedStrings.clear();
    _pending.clear();
  }
}
