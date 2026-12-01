import 'package:flutter/foundation.dart' show VoidCallback, debugPrint;
import 'package:flutter/scheduler.dart' show SchedulerBinding;

/// UI 自动化控件注册表：页面/控制栏把可交互控件按语义 id 注册进来，
/// DebugAutomation 的 `tap <id>` / `list` 派发（adb 驱动 UI，替代坐标盲点）。
///
/// 用法（State 持有者）：
/// ```dart
/// // build 末尾（幂等覆盖）：
/// UiActions.bindScope('exo', {
///   'player.play_pause': () => ctr.playOrPause(),
///   'player.next': () => widget.onNextEpisode?.call(),
/// });
/// // dispose：
/// UiActions.unbindOwner('exo');
/// ```
/// id 约定 `<域>.<控件>[.<参数>]`，如 `player.next`、`episodes.page.1`。
abstract final class UiActions {
  static final _owners = <String, Map<String, VoidCallback>>{};

  /// 覆盖式绑定 owner 名下全部控件
  static void bindScope(String owner, Map<String, VoidCallback> actions) {
    _owners[owner] = Map.of(actions);
  }

  /// 延迟一帧 + 身份校验的解绑。
  ///
  /// **不能同步 remove**：全局重建（forceAppUpdate/界面模式切换等引起
  /// 元素树结构变化）时，新实例的 bind 先于旧实例的 dispose 执行，同步
  /// unbind 会把新注册整表抹掉——外观页切界面模式后 form.* 全部「未找到
  /// 控件」实锤（2026-09-24 tv34）。一帧后 owner 仍指向旧实例 bind 的
  /// 那份 map（无新实例接手）才真正删除。
  static void unbindOwner(String owner) {
    final token = _owners[owner];
    if (token == null) return;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (identical(_owners[owner], token)) _owners.remove(owner);
    });
  }

  /// 触发控件；null=执行成功，否则返回未找到提示
  static String? invoke(String id) {
    for (final actions in _owners.values) {
      final action = actions[id];
      if (action != null) {
        action();
        return null;
      }
    }
    return '未找到控件: $id（用 list 查看当前可用）';
  }

  /// 当前全部可用 id（按 owner 分组排序）
  static List<String> get ids {
    final out = <String>[];
    for (final owner in _owners.keys.toList()..sort()) {
      for (final id in _owners[owner]!.keys.toList()..sort()) {
        out.add(id);
      }
    }
    return out;
  }

  /// dump 到 logcat（DebugAutomation list 用）
  static void dumpToLog() {
    for (final owner in _owners.keys.toList()..sort()) {
      debugPrint('[DSDEBUG] ui[$owner]: ${_owners[owner]!.keys.toList()..sort()}');
    }
  }
}
