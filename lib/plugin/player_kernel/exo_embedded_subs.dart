import 'package:flutter/services.dart';

/// Exo 内嵌字幕轨旁路通道（fork D5b，docs/player/EXO-EMBEDDED-SUBTITLE-DESIGN.md
/// §四）：官方 video_player Dart 层零改动，Dart 直连 fork 原生注册的
/// `ds_player/exoSubs`（与 exo_decoder 自建通道同模式）。
///
/// 契约（fork README 补丁面表）：
/// - native→Dart：`onCues({"texts": [行…]})`（文本节流，空列表=清屏）、
///   `onTextTracks([{id, language, label, selected}])`（TEXT 组扁平枚举）；
/// - Dart→native：`selectTextTrack(id|-1)`（-1 = 清 override + 禁选文本轨）。
abstract final class ExoSubsChannel {
  static const MethodChannel _ch = MethodChannel('ds_player/exoSubs');

  static void Function(List<String> texts)? _onCues;
  static void Function(List<ExoTextTrack> tracks)? _onTracks;

  /// 注册回调（幂等，handler 常驻；单例分发由 ExoKernel 闭包内做）
  static void init({
    required void Function(List<String> texts) onCues,
    required void Function(List<ExoTextTrack> tracks) onTracks,
  }) {
    _onCues = onCues;
    _onTracks = onTracks;
    _ch.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onCues':
          final list = (call.arguments as Map?)?['texts'];
          if (list is List) {
            _onCues?.call([
              for (final t in list)
                if (t is String) t,
            ]);
          }
        case 'onTextTracks':
          final list = call.arguments;
          if (list is List) {
            _onTracks?.call([
              for (final m in list.whereType<Map>())
                ExoTextTrack(
                  id: (m['id'] as num?)?.toInt() ?? -1,
                  language: m['language'] as String?,
                  label: m['label'] as String?,
                  selected: m['selected'] == true,
                ),
            ]);
          }
      }
      return null;
    });
  }

  /// 选择内嵌轨（id 来自 onTextTracks 上报；-1 = 关闭并禁选文本轨）。
  /// 通道未挂载（官方包/非 Android）静默——字幕是增强特性不炸播放
  static Future<void> select(int id) async {
    try {
      await _ch.invokeMethod<void>('selectTextTrack', id);
    } on PlatformException {
      // 忽略
    } on MissingPluginException {
      // 忽略
    }
  }
}

/// 原生文本轨条目（{id, language, label, selected} 简单模型）
class ExoTextTrack {
  final int id;
  final String? language;
  final String? label;
  final bool selected;

  const ExoTextTrack({
    required this.id,
    this.language,
    this.label,
    this.selected = false,
  });
}
