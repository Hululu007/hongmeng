import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:ds_player/services/binary_plugin/binary_plugin_manager.dart';

/// 音频旁路端口（多源合映 aisub 批 P1）：对**同一条播流**另起一路
/// 只解音频，输出 16kHz 单声道 s16le PCM 喂 ASR。旁路与在播内
/// 核完全独立——不动内核、不抢解码器，旁路失败只停字幕不扰
/// 播放（会话层口径：onError 后静默收尾）。
///
/// [onPcm] 的 firstSampleIndex 是本段 PCM 在「会话流时钟」里的
/// 起点样本号（start 时由 [startAt] 折算：媒体位置 × 16000），
/// 会话层据此把识别事件锚到媒体时间轴。
abstract class AudioTap {
  /// PCM 数据回调（任意分块，s16le）。
  void Function(Uint8List pcm, int firstSampleIndex)? onPcm;

  /// 旁路失败回调（中文原因；回调后旁路已停）。
  void Function(String message)? onError;

  /// 起旁路。[startAt] = 从媒体哪个位置起解（点播 Seek/重对齐
  /// 用，直播恒零）；[live] = 直播流（开断流重连参数、无终点）。
  Future<void> start({
    required String url,
    required Map<String, String> headers,
    Duration startAt = Duration.zero,
    bool live = false,
  });

  /// 停旁路（幂等；主动停不触发 onError）。
  Future<void> stop();
}

/// ffmpeg -headers 头块拼装（纯函数）：`K: V\r\n` 逐行，空键值
/// 跳过。ffmpeg 的 -headers 只认一整个字符串块。
String buildFfmpegHeaderBlock(Map<String, String> headers) {
  final buf = StringBuffer();
  for (final e in headers.entries) {
    final k = e.key.trim();
    final v = e.value.trim();
    if (k.isEmpty || v.isEmpty) continue;
    buf.write('$k: $v\r\n');
  }
  return buf.toString();
}

/// ffmpeg 旁路参数表（纯函数，契约测试钉死关键项）：
/// 只解音频（-vn）→ 单声道 16kHz → s16le 裸流走 stdout；
/// 直播加断流重连三件套；[startAt] 走输入端 -ss（关键帧快寻，
/// 旁路与播放位置允许亚秒级偏差，识别时轴以样本计数锚定）。
List<String> buildFfmpegTapArgs({
  required String url,
  required Map<String, String> headers,
  Duration startAt = Duration.zero,
  bool live = false,
}) {
  final headerBlock = buildFfmpegHeaderBlock(headers);
  return [
    '-hide_banner',
    '-loglevel', 'error',
    if (live) ...[
      '-reconnect', '1',
      '-reconnect_streamed', '1',
      '-reconnect_delay_max', '5',
    ],
    if (headerBlock.isNotEmpty) ...['-headers', headerBlock],
    if (startAt > Duration.zero)
      ...['-ss', (startAt.inMilliseconds / 1000).toStringAsFixed(3)],
    '-i', url,
    '-vn',
    '-ac', '1',
    '-ar', '16000',
    '-f', 's16le',
    'pipe:1',
  ];
}

/// ffmpeg 旁路实现：二进制来自 aisub 模块包（native/ffmpeg，
/// Android bionic 构建的 LGPL 静态件——DNS 与执行位两坑的口径
/// 见 REPORT_AISUB.md），Process 直拉、stdout 即 PCM。
class FfmpegAudioTap extends AudioTap {
  FfmpegAudioTap({required this.ffmpegPath});

  /// ffmpeg 二进制绝对路径（模块管理器给）。
  final String ffmpegPath;

  Process? _process;
  StreamSubscription<List<int>>? _outSub;
  StreamSubscription<List<int>>? _errSub;
  bool _stopping = false;
  bool _errored = false;

  /// 本轮已发样本数（会话流时钟内的相对计数）。
  int _emittedSamples = 0;

  /// 本轮起点样本号（startAt 折算）。
  int _baseSample = 0;

  @override
  Future<void> start({
    required String url,
    required Map<String, String> headers,
    Duration startAt = Duration.zero,
    bool live = false,
  }) async {
    await stop();
    _stopping = false;
    _errored = false;
    _emittedSamples = 0;
    _baseSample = startAt.inMilliseconds * 16;
    // zip/落盘件不带执行位：照 BinaryPluginManager 的现行口径补。
    await BinaryPluginManager.ensureExecutable(ffmpegPath);
    Process process;
    try {
      process = await Process.start(
        ffmpegPath,
        buildFfmpegTapArgs(
          url: url,
          headers: headers,
          startAt: startAt,
          live: live,
        ),
      );
    } catch (_) {
      throw const AudioTapException('音频旁路启动失败（旁路件不可执行或缺失）');
    }
    _process = process;
    _outSub = process.stdout.listen(
      (chunk) {
        if (_stopping || _errored) return;
        final cb = onPcm;
        if (cb == null) return;
        cb(chunk is Uint8List ? chunk : Uint8List.fromList(chunk),
            _baseSample + _emittedSamples);
        _emittedSamples += chunk.length ~/ 2;
      },
      onError: (_) => _fail('音频旁路读取中断'),
      onDone: () {
        // 进程自己收尾（点播流放完/直播断流重连耗尽）：非主动停
        // 且没报错时也算一路终结，通知会话层决定是否重连。
        if (!_stopping && !_errored) _fail('音频旁路已结束');
      },
      cancelOnError: true,
    );
    // stderr 必须抽干（管道满会把进程堵死）；内容只作排障，本层
    // 不消费——失败语义由退出码/onDone 收口。
    _errSub = process.stderr.listen((_) {}, onError: (_) {});
    unawaited(process.exitCode.then((code) {
      if (!_stopping && !_errored && code != 0) {
        _fail('音频旁路进程异常退出（$code）');
      }
    }));
  }

  void _fail(String message) {
    if (_errored) return;
    _errored = true;
    onError?.call(message);
  }

  @override
  Future<void> stop() async {
    _stopping = true;
    final process = _process;
    _process = null;
    await _outSub?.cancel();
    await _errSub?.cancel();
    _outSub = null;
    _errSub = null;
    if (process != null) {
      try {
        process.kill();
      } catch (_) {}
    }
  }
}

/// 旁路异常（中文原因）。
class AudioTapException implements Exception {
  const AudioTapException(this.message);
  final String message;
  @override
  String toString() => message;
}
