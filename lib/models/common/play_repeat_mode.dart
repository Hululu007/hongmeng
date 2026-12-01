import 'package:flutter/material.dart' show IconData, Icons;

/// 播放循环模式（详情页播放器，控制栏循环按钮循环切换）：
/// 播完停止 / 顺序播放（连播到末尾停）/ 列表循环（末尾回第一集）/ 单集循环
enum PlayRepeatMode {
  stop('播完停止', Icons.stop_circle_outlined),
  sequence('顺序播放', Icons.playlist_play),
  listLoop('列表循环', Icons.repeat),
  oneLoop('单集循环', Icons.repeat_one),
  ;

  final String title;
  final IconData icon;
  const PlayRepeatMode(this.title, this.icon);

  /// 下一个模式（控制栏单击循环切换）
  PlayRepeatMode get next => values[(index + 1) % values.length];
}
