import 'dart:convert' show jsonEncode;

import 'package:ds_player/utils/storage_pref.dart';

import 'package:ds_player/services/log/log_bus.dart';
import 'package:ds_player/services/log/log_level.dart';

/// 操作审计轨（docs/infra/LOGGER-DESIGN.md §3.5）：与运行日志同管道、A 级别。
/// 原则：只记事实不记内容（记「切到了哪个源」不记 URL/用户输入）、
/// 不可单条删除（只能整体清空，清空本身落 log.clear 审计）。
/// 开关默认关（关于页长按版本号解锁）；关闭时全部短路。
abstract final class Audit {
  /// 记录一条审计事件。[action] 为动作标识（site.switch / play.start /
  /// parse.edit / pref.set / data.import / data.export / site.restore /
  /// app.crash / log.clear），tag 即 action（日志行 tag 列显示动作标识）。
  static void log(
    String action, {
    String? target,
    Map<String, String?>? before,
    Map<String, String?>? after,
    bool ok = true,
  }) {
    try {
      if (!Pref.logAudit) return;
      final parts = <String>[
        if (target != null && target.isNotEmpty) target,
        if (before != null && after != null)
          '${_flat(before)} → ${_flat(after)}'
        else if (before != null)
          _flat(before)
        else if (after != null)
          _flat(after),
        if (!ok) '失败',
      ];
      LogBus.instance.log(
        LogLevel.audit,
        action,
        parts.isEmpty ? action : parts.join(' · '),
        detail: jsonEncode({
          'action': action,
          'target': ?target,
          'before': ?before,
          'after': ?after,
          'ok': ok,
          'trace': ?LogBus.instance.currentTrace,
        }),
      );
    } catch (_) {
      // 审计绝不能反向炸业务路径
    }
  }

  /// app.crash 快捷入口（FlutterError / zone 兜底 / PlatformDispatcher）
  static void crash(String error) =>
      log('app.crash', target: _brief(error), ok: false);

  static String _flat(Map<String, String?> m) => m.entries
      .where((e) => e.value != null)
      .map((e) => '${e.key}=${e.value}')
      .join(' ');

  /// 异常摘要首行（全文进 detail，主行别被堆栈刷屏）
  static String _brief(String s) {
    final i = s.indexOf('\n');
    final first = i < 0 ? s : s.substring(0, i);
    return first.length > 120 ? first.substring(0, 120) : first;
  }
}
