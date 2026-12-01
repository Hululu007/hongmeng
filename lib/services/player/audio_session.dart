import 'package:ds_player/plugin/player_kernel/player_kernel.dart';
import 'package:ds_player/plugin/mpv_kernel/models/play_status.dart';
import 'package:audio_session/audio_session.dart';

/// 全局音频会话句柄（main.dart 启动时初始化，播放内核读取）
AudioSessionHandler? audioSessionHandler;

Future<void> setupAudioSession() async {
  audioSessionHandler ??= AudioSessionHandler();
}

class AudioSessionHandler {
  late AudioSession session;
  bool _playInterrupted = false;
  DateTime _lastFocusRequestAt = DateTime.fromMillisecondsSinceEpoch(0);

  Future<bool> setActive(bool active) {
    // 记录主动请求焦点的时刻：部分 ROM/模拟器（如雷电）焦点状态机在
    // play 请求焦点后会立即回发 pause 型 interruption，照单全收会把刚
    // play 的播放器误杀暂停（点播放按钮不起播的直接原因之一）
    if (active) _lastFocusRequestAt = DateTime.now();
    return session.setActive(active);
  }

  AudioSessionHandler() {
    initSession();
  }

  Future<void> initSession() async {
    session = await AudioSession.instance;
    session.configure(const AudioSessionConfiguration.music());

    session.interruptionEventStream.listen((event) {
      final playerStatus = PlayerKernel.getPlayerStatusIfExists();
      if (event.begin) {
        if (playerStatus != PlayerStatus.playing) return;
        // 请求焦点后短窗口内来的 pause 型 interruption 视为状态机抖动，
        // 忽略；真实中断（来电等）不会恰好落在请求后 500ms 内
        if (DateTime.now().difference(_lastFocusRequestAt) <
            const Duration(milliseconds: 500)) {
          return;
        }
        switch (event.type) {
          case AudioInterruptionType.duck:
            PlayerKernel.setVolumeIfExists(
              (PlayerKernel.getVolumeIfExists() ?? 0) * 0.5,
              showIndicator: false,
            );
            break;
          case AudioInterruptionType.pause:
          case AudioInterruptionType.unknown:
            PlayerKernel.pauseIfExists(isInterrupt: true);
            _playInterrupted = true;
            break;
        }
      } else {
        switch (event.type) {
          case AudioInterruptionType.duck:
            PlayerKernel.setVolumeIfExists(
              (PlayerKernel.getVolumeIfExists() ?? 0) * 2,
              showIndicator: false,
            );
            break;
          case AudioInterruptionType.pause:
            if (_playInterrupted) PlayerKernel.playIfExists();
            break;
          case AudioInterruptionType.unknown:
            break;
        }
        _playInterrupted = false;
      }
    });

    // 耳机拔出暂停
    session.becomingNoisyEventStream.listen((_) {
      PlayerKernel.pauseIfExists();
    });
  }
}
