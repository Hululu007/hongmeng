// ignore_for_file: overridden_fields
import 'package:ds_player/models/video/play/url.dart' show Volume;
import 'package:ds_player/plugin/mpv_kernel/models/data_source.dart';
import 'package:ds_player/plugin/mpv_kernel/models/data_status.dart';
import 'package:ds_player/plugin/mpv_kernel/models/play_status.dart';
import 'package:ds_player/plugin/player_kernel/player_kernel.dart';
import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:get/get.dart';

/// 最小 PlayerKernel 假体：只记录切换流程触发的行为
/// 最小 PlayerKernel 假体：记录切换/播放行为，供内核相关单测复用
class FakeKernel extends PlayerKernel {
  FakeKernel(this.kernelKey);

  final String kernelKey;
  int pauseCalls = 0;
  int releaseCalls = 0;
  int resumeCalls = 0;


  @override
  final playerStatus = MpvPlayerStatus(.playing);

  @override
  final Rx<DataStatus> dataStatus = Rx(.none);

  @override
  final RxInt position = RxInt(0);

  @override
  final RxInt buffered = RxInt(0);

  @override
  final RxInt duration = RxInt(0);

  @override
  int durationInMilliseconds = 0;

  @override
  final RxBool isBuffering = false.obs;

  @override
  final RxBool onlyPlayAudio = false.obs;

  @override
  final RxBool isAudioTrack = false.obs;

  @override
  DataSource get dataSource => NetworkSource(videoSource: 'fake://x');

  @override
  int get positionInMilliseconds => position.value * 1000;

  @override
  bool get isCompleted => false;

  @override
  double? get videoAspect => null;

  @override
  double get playbackSpeed => _playbackSpeed.value;

  final _playbackSpeed = 1.0.obs;

  // 测试假体刻意脱离 Pref：storage 隔离下基类 Pref.speedList 不可用
  @override
  late final List<double> speedList = const [0.5, 1.0, 2.0];

  @override
  double get longPressSpeed => 2.0;

  @override
  Future<void> pause({bool notify = true, bool isInterrupt = false}) async {
    pauseCalls++;
  }

  @override
  void releasePlayCount() => releaseCalls++;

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
  }) async {}

  @override
  Future<void> play({bool repeat = false, bool hideControls = true}) async {}

  @override
  Future<void> seekTo(Duration position, {bool isSeek = true}) async {}

  @override
  Future<void> setPlaybackSpeed(double speed) async {}

  @override
  Future<void> kernelSetVolume(double volume) async {}

  @override
  Future<void> replayOrToggle() async {}
}
