import 'dart:async' show Timer;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'dart:io';

import 'package:ds_player/services/log/log_level.dart';
import 'package:ds_player/services/log/log_record.dart';

/// 错误日志自动落盘（docs/infra/LOGGER-DESIGN.md §5.4）：E 级（含崩溃）
/// 追加写 `<appSupport>/logs/ds-error-YYYYMMDD.log`，按日期分文件；单文件
/// 100KB 轮转，同日最多 10 代（`.1`..`.10`），代满后 current（第 11 个
/// 文件）不再轮转、无限追加；启动时清理 mtime 超 7 天的历史文件。
///
/// 刻意不受悬浮日志开关（LogSettings.enabled）影响：release 关窗场景
/// 事后取错误日志正是本通道的存在意义。也不依赖 Hive/Pref——init 在
/// GStorage.init 之前调用，最早的存储失败也能落盘。旧 crash.log（files
/// 根目录直写、无轮转）由 init 一次性迁移为 logs/crash-legacy.log。
abstract final class FileErrorSink {
  /// 单文件轮转阈值（字节）
  static const rotateSize = 100 * 1024;

  /// 同日最大代数（`.1`..`_maxGenerations` 各 ≤100KB）
  static const maxGenerations = 10;

  /// 历史文件保留天数（按 mtime；rename 不改 mtime，代文件同样受控）
  static const keepDays = 7;

  static const _prefix = 'ds-error-';

  /// null = 未初始化/初始化失败，write 恒短路（宿主单测不会误写 cwd）
  static String? _dir;

  /// 写坏后恒短路：磁盘满/权限等一次性失败不逐条重试刷异常
  static bool _broken = false;

  /// main() 里 _initAppPath 之后、GStorage.init 之前调用一次。
  /// [appSupportDirPath] 为空（未初始化）时不落盘。
  static void init(String appSupportDirPath) {
    if (appSupportDirPath.isEmpty) return;
    try {
      final dir = Directory('$appSupportDirPath${Platform.pathSeparator}logs')
        ..createSync(recursive: true);
      _migrateLegacyCrashLog(appSupportDirPath, dir.path);
      _dir = dir.path;
      _cleanup();
    } catch (_) {
      _dir = null;
    }
  }

  /// 旧 crash.log（files 根目录、跨会话无限追加）一次性迁入 logs/，
  /// 历史崩溃现场保留可查；此后 crash.log 概念消失
  static void _migrateLegacyCrashLog(String supportPath, String logsPath) {
    final legacy =
        File('$supportPath${Platform.pathSeparator}crash.log');
    if (!legacy.existsSync()) return;
    final target = File('$logsPath${Platform.pathSeparator}crash-legacy.log');
    if (target.existsSync()) target.deleteSync();
    legacy.renameSync(target.path);
  }

  /// 清理超保留期的历史文件（current 与代文件 `.log`/`.log.N` 同形态）
  static void _cleanup() {
    final cutoff = DateTime.now().subtract(const Duration(days: keepDays));
    for (final e in Directory(_dir!).listSync()) {
      if (e is! File) continue;
      final name = e.uri.pathSegments.last;
      if (!name.startsWith(_prefix) || !name.contains('.log')) continue;
      try {
        if (e.lastModifiedSync().isBefore(cutoff)) e.deleteSync();
      } catch (_) {}
    }
  }

  /// 常规 E 级（PERF B1-5）：入内存队列 200ms 合批异步落盘——日志风暴
  /// （死源批量失败/网络抖动）时主 isolate 不再逐条同步 fsync（曾 1-50ms/条
  /// 与「日志→卡顿→更多错误日志」正反馈）。队列上限 500 条防风暴撑爆内存。
  static void write(LogRecord r) {
    final dir = _dir;
    if (dir == null || _broken) return;
    if (r.level != LogLevel.error) return;
    _pending.add(r.oneLine());
    if (_pending.length > 500) {
      _pending.removeRange(0, _pending.length - 500);
    }
    _flushTimer ??= Timer(const Duration(milliseconds: 200), _flush);
  }

  /// 崩溃级（进程将亡）：同步直写——合批的丢失窗口对崩溃现场不可接受
  static void writeSync(LogRecord r) {
    final dir = _dir;
    if (dir == null || _broken) return;
    if (r.level != LogLevel.error) return;
    try {
      final f = File(
          '$dir${Platform.pathSeparator}$_prefix${_dateTag(r.time)}.log');
      _rotateIfNeeded(f);
      f.writeAsStringSync('${r.oneLine()}\n',
          mode: FileMode.append, flush: true);
    } catch (_) {
      _broken = true;
    }
  }

  static final List<String> _pending = [];
  static Timer? _flushTimer;
  static bool _flushing = false;

  /// 测试钩子：等待合批落盘 drain 完成
  @visibleForTesting
  static Future<void> flushForTest() async {
    while (_flushTimer != null || _flushing || _pending.isNotEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  static void _flush() {
    _flushTimer = null;
    if (_flushing || _pending.isEmpty) return;
    _flushing = true;
    final lines = List<String>.of(_pending);
    _pending.clear();
    () async {
      final dir = _dir;
      if (dir != null && !_broken) {
        try {
          final f = File(
              '$dir${Platform.pathSeparator}$_prefix${_dateTag(DateTime.now())}.log');
          _rotateIfNeeded(f);
          final sink = f.openWrite(mode: FileMode.append);
          for (final l in lines) {
            sink.writeln(l);
          }
          await sink.flush();
          await sink.close();
        } catch (_) {
          _broken = true;
        }
      }
      _flushing = false;
      if (_broken) {
        // 写失败不丢批（回归审查：原实现一次失败丢整批最多 500 行）：
        // 回灌队头待下次重试；仍受 500 条上限约束防无界增长
        _pending.insertAll(0, lines);
        if (_pending.length > 500) {
          _pending.removeRange(500, _pending.length);
        }
        _broken = false; // 磁盘满等瞬时故障下轮重试；持续故障由上限兜
      } else if (_pending.isNotEmpty) {
        _flushTimer ??= Timer(const Duration(milliseconds: 200), _flush);
      }
    }();
  }

  /// current 达阈值即让位：依次填 `.1`..`.10` 的空位（顺序场景即追加到
  /// 末代+1）；10 代全在则不轮转，current 无限追加
  static void _rotateIfNeeded(File f) {
    if (!f.existsSync() || f.lengthSync() < rotateSize) return;
    for (var n = 1; n <= maxGenerations; n++) {
      final gen = File('${f.path}.$n');
      if (!gen.existsSync()) {
        f.renameSync(gen.path);
        return;
      }
    }
  }

  static String _dateTag(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}${two(t.month)}${two(t.day)}';
  }
}
