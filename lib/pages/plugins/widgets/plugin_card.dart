import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:material_ui/material_ui.dart';

/// 插件卡置顶语境（列表层 `_pinWrap` 注入，2026-10-13）：PluginCard 经
/// InheritedWidget 祖先读取置顶键与切换回调——8 个卡片构造零参数侵入，
/// 列表层统一包一层即全卡生效（含长按手势与置顶排序，plugins_page 侧）。
class PluginPinScope extends InheritedWidget {
  const PluginPinScope({
    super.key,
    required this.pinKey,
    required this.onTogglePin,
    required super.child,
  });

  /// 置顶锚点（Pref.pinnedPlugins 的 key）
  final String pinKey;

  /// 置顶切换回调（卡片内按钮直接调；长按手势在列表层）
  final VoidCallback onTogglePin;

  static PluginPinScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PluginPinScope>();

  @override
  bool updateShouldNotify(PluginPinScope oldWidget) =>
      pinKey != oldWidget.pinKey || onTogglePin != oldWidget.onTogglePin;
}

/// 插件卡片底部动作（特殊按钮/固化/卸载）
class PluginCardAction {
  const PluginCardAction(
    this.label,
    this.icon,
    this.onTap, {
    this.danger = false,
    this.busy = false,
    this.warn = false,
    this.onLongPress,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  /// 长按动作（可选，只增不改，2026-12-02：「打开 Web」长按一键存
  /// 为 Web 源用；经渲染钮 TextButton.icon 的 onLongPress 通道）
  final VoidCallback? onLongPress;

  /// 卸载类红色按钮
  final bool danger;

  /// 警示色按钮（binary 卡「停止服务」运行态区分，docs/plugin/BINARY-PLUGIN-DESIGN.md §五）
  final bool warn;

  /// 进行中：转圈并禁用（固化链路）
  final bool busy;
}

/// 插件卡片统一模板（2026-09-14 用户要求五插件卡片结构一致）：
/// 头部（图标+名字+启停开关）/ 状态行 / 提示行 / 描述 /
/// 通栏「固化并卸载」（按类型与 APK 态显示）/ 底部（特殊按钮 + 卸载）。
/// 数据组装留在 plugins_page（各插件版本行/提示逻辑不同），UI 骨架唯一。
class PluginCard extends StatelessWidget {
  const PluginCard({
    super.key,
    required this.icon,
    required this.title,
    this.enabled = true,
    this.onToggle,
    required this.statusLine,
    required this.description,
    this.hints = const [],
    this.solidify,
    this.specialActions = const [],
    this.uninstall,
  });

  final IconData icon;
  final String title;
  /// 启停开关可空 = 无启停语义（如 fjs 退役卡），Switch 呈禁用态
  final bool enabled;
  final ValueChanged<bool>? onToggle;
  final String statusLine;
  final String description;

  /// 提示行（并存识别/网关状态等）；highlight = 主题色强调（如「有更新」）
  final List<PluginCardHint> hints;

  /// 通栏「固化并卸载」按钮（APK 安装态才传；null 不显示）
  final PluginCardAction? solidify;

  /// 左下特殊按钮（按插件类型：切换内核/授权/自启动/py 源管理/打开助手…）
  final List<PluginCardAction> specialActions;

  /// 右下卸载（红色）；null 不渲染（QJS 内置态等不可卸来源，
  /// PC-PLUGIN-DESIGN §4.2——「能力边界诚实表达」，不渲染假按钮）
  final PluginCardAction? uninstall;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // 置顶语境（列表层注入；无 scope = 无置顶语义，如整合包横幅/降级卡）
    final pin = PluginPinScope.maybeOf(context);
    final pinned = pin != null && Pref.pinnedPlugins.contains(pin.pinKey);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                // 置顶图钉（插件图标前，2026-10-13 用户拍板位置）
                if (pinned) ...[
                  Icon(
                    Icons.push_pin,
                    size: 13,
                    color: cs.primary.withValues(alpha: 0.85),
                  ),
                  const SizedBox(width: 5),
                ],
                Icon(icon, size: 22, color: cs.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                ),
                Switch(value: enabled, onChanged: onToggle),
              ],
            ),
            const SizedBox(height: 6),
            Text(statusLine,
                style:
                    TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
            for (final h in hints) ...[
              const SizedBox(height: 4),
              Text(
                h.text,
                style: TextStyle(
                  fontSize: 12,
                  color: h.error
                      ? cs.error
                      : h.highlight
                          ? cs.primary
                          : cs.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 4),
            Text(
              description,
              style: TextStyle(
                fontSize: 12,
                color: cs.onSurfaceVariant,
                height: 1.5,
              ),
            ),
            if (solidify != null) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  onPressed: solidify!.busy ? null : solidify!.onTap,
                  icon: solidify!.busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child:
                              CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(solidify!.icon, size: 16),
                  label: Text(solidify!.label,
                      style: const TextStyle(fontSize: 13)),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      // 置顶按钮（首位，2026-10-13 用户要求显式入口——
                      // 长按手势保留为快捷通道，两通道同回调）
                      if (pin != null)
                        TextButton.icon(
                          onPressed: pin.onTogglePin,
                          icon: Icon(
                            pinned
                                ? Icons.push_pin
                                : Icons.push_pin_outlined,
                            size: 16,
                          ),
                          label: Text(
                            pinned ? '取消置顶' : '置顶',
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      for (final a in specialActions)
                        TextButton.icon(
                          onPressed: a.busy ? null : a.onTap,
                          onLongPress: a.busy ? null : a.onLongPress,
                          icon: a.busy
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2),
                                )
                              : Icon(a.icon, size: 16),
                          label: Text(a.label,
                              style: TextStyle(
                                  fontSize: 13,
                                  color: a.danger
                                      ? cs.error
                                      : a.warn
                                          ? AppColors.warning
                                          : null)),
                        ),
                    ],
                  ),
                ),
                if (uninstall != null)
                  TextButton.icon(
                    onPressed: uninstall!.onTap,
                    icon: Icon(Icons.delete_outline,
                        size: 16, color: cs.error),
                    label:
                        Text('卸载', style: TextStyle(color: cs.error)),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 提示行条目
class PluginCardHint {
  const PluginCardHint(this.text, {this.highlight = false, this.error = false});

  final String text;
  final bool highlight;

  /// 错误类提示（如未授权文件访问）
  final bool error;
}
