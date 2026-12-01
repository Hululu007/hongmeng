/// MPV 属性写守卫（docs/player/MPV-UPSTREAM-REFERENCE-DESIGN.md §四 T1）。
///
/// media_kit 的 setProperty/getProperty/command 均带 throwIfDisposed()：
/// dispose 竞态下 StateError 裸进调用链——经手势闭包触发的外部链
/// （超分辨率面板/听视频开关等 onTap）无任何 catch，直接落成 Flutter
/// 未捕获异常；内部链落 setDataSource 的 catch 则会把会话误标 init.error。
/// 本守卫只接「写目标已不可用」类失败：留痕后静默，禁止重试/降级；
/// happy path 一次不进 catch，结构上零回归。
library;

import 'package:ds_player/services/diag/play_diag.dart';
import 'package:flutter/foundation.dart';

abstract final class MpvWriteGuard {
  /// 留痕通道（单测注入口）。默认 PlayDiag.event——无会话时静默丢弃，
  /// 绝不反向炸调用点。
  static void Function(String event, String detail)? onDiag = PlayDiag.event;

  /// 同步属性写（void 形态：setProperty / setMediaHeader）。
  /// 返回写入是否成功；失败 = 留痕后静默吞并。
  static bool sync(String tag, void Function() write) {
    try {
      write();
      return true;
    } catch (e) {
      _gone(tag, e);
      return false;
    }
  }

  /// 异步属性写（Future 形态：command）。
  static Future<bool> async(String tag, Future<void> Function() write) async {
    try {
      await write();
      return true;
    } catch (e) {
      _gone(tag, e);
      return false;
    }
  }

  static void _gone(String tag, Object e) {
    onDiag?.call('mpv.write.gone', '$tag: $e');
    debugPrint('[mpv.write.gone] $tag: $e');
  }
}
