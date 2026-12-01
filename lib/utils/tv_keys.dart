import 'dart:async' show Timer;

import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:flutter/services.dart' show LogicalKeyboardKey;

/// TV 遥控键位映射（docs/ui/TV-FOCUS-NAV-DESIGN.md §七）。
///
/// 盒子碎片化实锤：OK 键不同 ROM 可能发 select / enter / gameButtonA
/// 任意一种，**三者一律同义处理**，不要只判一个。方向/菜单/返回同理
/// 收敛为集合判定。音量键系统接管，不处理。
abstract final class TvKeys {
  /// OK/确认：KEYCODE_DPAD_CENTER(23) / KEYCODE_ENTER(66) / 部分盒子
  /// gameButtonA（盒子差异，三者同义）
  static final Set<LogicalKeyboardKey> ok = {
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.gameButtonA,
  };

  /// 返回：KEYCODE_BACK(4)（Flutter 引擎转路由 pop，多数场景不经 KeyEvent；
  /// 键盘形态的 escape/goBack/browserBack 归这里）
  static final Set<LogicalKeyboardKey> back = {
    LogicalKeyboardKey.escape,
    LogicalKeyboardKey.goBack,
    LogicalKeyboardKey.browserBack,
  };

  /// 菜单：KEYCODE_MENU(82) → contextMenu / F10（部分遥控）
  static final Set<LogicalKeyboardKey> menu = {
    LogicalKeyboardKey.contextMenu,
    LogicalKeyboardKey.f10,
  };

  static final Set<LogicalKeyboardKey> up = {LogicalKeyboardKey.arrowUp};
  static final Set<LogicalKeyboardKey> down = {LogicalKeyboardKey.arrowDown};
  static final Set<LogicalKeyboardKey> left = {LogicalKeyboardKey.arrowLeft};
  static final Set<LogicalKeyboardKey> right = {LogicalKeyboardKey.arrowRight};

  /// 播放/暂停：KEYCODE_MEDIA_PLAY_PAUSE(85)
  static final Set<LogicalKeyboardKey> playPause = {
    LogicalKeyboardKey.mediaPlayPause,
  };

  /// 快进/快退：KEYCODE_MEDIA_FAST_FORWARD(90) / REWIND(89)
  static final Set<LogicalKeyboardKey> fastForward = {
    LogicalKeyboardKey.mediaFastForward,
  };
  static final Set<LogicalKeyboardKey> rewind = {
    LogicalKeyboardKey.mediaRewind,
  };

  static bool isOk(LogicalKeyboardKey k) => ok.contains(k);
  static bool isBack(LogicalKeyboardKey k) => back.contains(k);
  static bool isMenu(LogicalKeyboardKey k) => menu.contains(k);
  static bool isUp(LogicalKeyboardKey k) => up.contains(k);
  static bool isDown(LogicalKeyboardKey k) => down.contains(k);
  static bool isLeft(LogicalKeyboardKey k) => left.contains(k);
  static bool isRight(LogicalKeyboardKey k) => right.contains(k);
  static bool isPlayPause(LogicalKeyboardKey k) => playPause.contains(k);
  static bool isFastForward(LogicalKeyboardKey k) => fastForward.contains(k);
  static bool isRewind(LogicalKeyboardKey k) => rewind.contains(k);
}

/// 遥控长按连续进退计时器（设计稿 §七 坑 2）：Flutter 的 KeyRepeatEvent
/// 在部分 ROM 上不发/延迟大——长按连续进退要**自己计时**：按下
/// [repeatAfter] 后进入连续模式并触发一次 [onRepeat]，之后每 [interval]
/// 步进一次，直到 [onKeyUp]/[cancel]。
class TvLongPressStepper {
  TvLongPressStepper({
    required this.onRepeat,
    this.repeatAfter = const Duration(milliseconds: 400),
    this.interval = const Duration(milliseconds: 200),
  });

  final VoidCallback onRepeat;
  final Duration repeatAfter;
  final Duration interval;

  Timer? _delay;
  Timer? _periodic;
  bool _repeating = false;

  /// 是否已进入连续模式（[onKeyUp] 返回值可据此让调用方跳过单击语义）
  bool get repeating => _repeating;

  void onKeyDown() {
    cancel();
    _delay = Timer(repeatAfter, () {
      _repeating = true;
      onRepeat();
      _periodic = Timer.periodic(interval, (_) => onRepeat());
    });
  }

  /// 返回 true = 曾进入连续模式（调用方可据此跳过松开时的单击语义）
  bool onKeyUp() {
    final wasRepeating = _repeating;
    cancel();
    return wasRepeating;
  }

  void cancel() {
    _delay?.cancel();
    _delay = null;
    _periodic?.cancel();
    _periodic = null;
    _repeating = false;
  }
}
