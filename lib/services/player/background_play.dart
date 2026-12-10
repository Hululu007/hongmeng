import 'dart:io' show Platform;

import 'package:flutter/services.dart' show MethodChannel;

import 'package:ds_player/services/qjs_plugin/qjs_plugin_manager.dart'
    show LocalGatewayPort;
import 'package:ds_player/utils/storage_pref.dart';

/// 后台播放前台服务桥：锁屏/切后台保活（听歌场景）。
/// 开关在播放器设置（默认关）；播放页打开时 [startIfEnabled]，关闭时 [stop]。
/// 网关在跑时通知文案升级为「网关运行中 + 地址」（带复制按钮，2026-10-13
/// 用户要求）——地址在 start 时快照传入（组装走 [LocalGatewayPort.lanUrl]
/// 单一事实源）；端口漂移不做动态刷新（onPortChanged 单播槽位已被 drpy3
/// 占用），detail 页每次进入幂等重建通知自然刷新，足够用。
abstract final class BackgroundPlay {
  static const _channel = MethodChannel('com.duoyuan.heying/background');

  static Future<void> startIfEnabled() async {
    if (!Platform.isAndroid || !Pref.backgroundPlay) return;
    try {
      await _channel.invokeMethod<bool>(
        'start',
        {'gw': await LocalGatewayPort.lanUrl()},
      );
    } catch (_) {}
  }

  static Future<void> stop() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('stop');
    } catch (_) {}
  }
}
