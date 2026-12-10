import 'package:ds_player/services/infra/app_shutdown.dart';
import 'package:flutter/services.dart';

/// 平台通道补齐的 Dart 消费口（DS 内核对齐第一段，清单 G16–G18）：
/// 官方 16 通道里我方原缺三条——app_exit / tts / dsplayer-boot，
/// 宿主注册在 MainActivity（app_exit、tts 随本体改名前缀
/// com.duoyuan.heying/*；boot 名随官方保留 dsplayer/boot，与 dsplayer/pdf
/// 同例）。本文件仅封装通道与契约，不接业务面。

/// 应用退出桥（com.duoyuan.heying/app_exit）。
///
/// 退出纪律（仓内 AGENTS 数据安全条）：任何退出路径必须先走
/// [AppShutdown.run] 完整清算（音乐/投屏/网关/服务/插件全停＋快照
/// 排空），原生侧只做 finishAndRemoveTask 收尾——Activity onDestroy
/// 的 PluginShutdown 统一清算随之触发，不另起退出路径。
abstract final class AppExitChannel {
  static const _channel = MethodChannel('com.duoyuan.heying/app_exit');

  /// 完整清算后退出应用（原生未就绪/桌面端吞异常——桌面退出走窗口
  /// 关闭与托盘 AppShutdown 链，不经本通道）。
  static Future<void> exit() async {
    await AppShutdown.run();
    try {
      await _channel.invokeMethod<bool>('exit');
    } catch (_) {}
  }
}

/// 系统 TTS 桥（com.duoyuan.heying/tts）：speak/stop/isAvailable 三法。
/// 引擎在原生侧懒初始化，speak 在就绪前排队一次（后到覆盖先到）。
/// 听书系统 TTS 的业务接线另行立项，本类只提供通道口。
abstract final class TtsChannel {
  static const _channel = MethodChannel('com.duoyuan.heying/tts');

  /// 朗读一段文本（QUEUE_FLUSH 语义：打断当前朗读）。回 true = 已
  /// 发声；引擎不可用/空文本回 false，通道异常同样回 false 不抛。
  static Future<bool> speak(String text) async {
    try {
      return await _channel.invokeMethod<bool>('speak', {'text': text}) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// 停止当前朗读（含未就绪时排队中的一次）。
  static Future<void> stop() async {
    try {
      await _channel.invokeMethod<bool>('stop');
    } catch (_) {}
  }

  /// 系统 TTS 是否可用（未初始化时触发一次懒初始化并等其结果）。
  static Future<bool> isAvailable() async {
    try {
      return await _channel.invokeMethod<bool>('isAvailable') ?? false;
    } catch (_) {
      return false;
    }
  }
}

/// 开机信息桥（dsplayer/boot，名随官方保留）：只读两法，供启动诊断
/// 对时。不含开机自启语义（宿主未注册 BootReceiver）。
abstract final class BootChannel {
  static const _channel = MethodChannel('dsplayer/boot');

  /// 本次开机时刻（epoch 毫秒；由当前时刻减开机时长推算，设备改过
  /// 系统时间时不精确，仅作诊断对时）。
  static Future<int?> bootTimeMillis() async {
    try {
      return await _channel.invokeMethod<int>('bootTimeMillis');
    } catch (_) {
      return null;
    }
  }

  /// 开机至今毫秒（含休眠，与 Android SystemClock.elapsedRealtime 同义）。
  static Future<int?> elapsedRealtimeMillis() async {
    try {
      return await _channel.invokeMethod<int>('elapsedRealtimeMillis');
    } catch (_) {
      return null;
    }
  }
}
