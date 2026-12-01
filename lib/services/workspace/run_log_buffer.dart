import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding;

/// 编程调试控制台的运行日志环形缓冲（docs/plugin/PLAYGROUND-DESIGN.md
/// §十二.2，照 LogBus 模式）：全局单例，环形 2000 行 + revision 合批
/// 通知 + snapshot() 拉取。与 App 全局 LogBus **不合并**（运行输出不进
/// 悬浮日志）；php/node 逐行流式 append，qjs/py 完成后批量 append——
/// 对 UI 无差别，都是逐条入队。
enum RunLogLevel { out, err, result, system, status }

class RunLogLine {
  final DateTime ts;
  final RunLogLevel level;
  final String text;

  const RunLogLine(this.ts, this.level, this.text);
}

class RunLogBuffer {
  RunLogBuffer._();
  static final RunLogBuffer instance = RunLogBuffer._();

  /// 环形上限（FIFO 淘汰；防死循环 print / MB 级响应撑爆内存）
  static const capacity = 2000;

  /// 单行截断上限（对齐 LogRecord.clipForUi 口径的防撑爆安全阀）
  static const lineMaxChars = 4000;

  /// 过程输出行数上限（§七 风险 4：qjs log / py fd 输出灌入超过即丢弃
  /// 后续行，buffer 侧再兜环形淘汰——双层防线）
  static const maxFeedLines = 5000;

  final ListQueue<RunLogLine> _buf = ListQueue();
  int dropped = 0;
  bool _feedOverLimit = false;

  /// 合批通知：同一帧内多次 append 只 +1；消费者拉 snapshot() 自渲染
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  bool _dirty = false;
  bool _flushScheduled = false;

  /// 缓冲快照（旧 → 新）
  List<RunLogLine> snapshot() => List.of(_buf);

  int get length => _buf.length;

  /// 追加一条；多行文本按 \n 拆行逐条入（php/node 单行回调天然一条）
  void append(RunLogLevel level, String text) {
    for (final line in text.split('\n')) {
      _push(level, line);
    }
    _scheduleFlush();
  }

  /// 批量过程输出（qjs/py 完成后一次性灌入；超 [maxFeedLines] 丢弃尾部
  /// 并补一条提示行，杜绝无界缓冲）
  void appendBulk(RunLogLevel level, String text) {
    final lines = text.split('\n');
    for (final line in lines.length > maxFeedLines
        ? lines.take(maxFeedLines)
        : lines) {
      _push(level, line);
    }
    if (lines.length > maxFeedLines && !_feedOverLimit) {
      _feedOverLimit = true;
      _push(RunLogLevel.system,
          '※ 输出超过 $maxFeedLines 行，超出部分已丢弃（防止内存无界增长）');
    }
    _scheduleFlush();
  }

  void _push(RunLogLevel level, String line) {
    if (_buf.length >= capacity) {
      _buf.removeFirst();
      dropped++;
    }
    _buf.add(RunLogLine(
      DateTime.now(),
      level,
      line.length <= lineMaxChars
          ? line
          : '${line.substring(0, lineMaxChars)}…[截断 ${line.length - lineMaxChars} 字符]',
    ));
    _dirty = true;
  }

  void clear() {
    _buf.clear();
    dropped = 0;
    _feedOverLimit = false;
    _dirty = true;
    _flushNow();
  }

  // ============ 合批广播（每帧最多一次，LogBus 同款） ============

  void _scheduleFlush() {
    if (_flushScheduled) return;
    _flushScheduled = true;
    try {
      SchedulerBinding.instance
        ..addPostFrameCallback((_) => _flushNow())
        ..ensureVisualUpdate();
    } catch (_) {
      // 无 Flutter binding（纯 Dart 单测）→ 立即广播
      _flushNow();
    }
  }

  void _flushNow() {
    _flushScheduled = false;
    if (_dirty) {
      _dirty = false;
      revision.value++;
    }
  }
}
