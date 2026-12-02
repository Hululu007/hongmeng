import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/site/site_health_store.dart';
import 'package:ds_player/services/site/site_repair_task.dart';
import 'package:ds_player/services/site/site_service.dart';

/// 站点行上的 AI 修复状态/入口（用户 2026-12-02 18:50 令）。
///
/// 消费两路响应式状态：健康账（SiteHealthStore.entries）＋修复
/// 任务快照（SiteRepairTask.tasks）。好站渲染为空——只有坏站出
/// 「AI 一键修复」、判死站出「源站已失效」、修复中出进行态、
/// 失败出可重试入口、修好出「已修复」标（置顶的生效版行）。
class SiteRepairChip extends StatelessWidget {
  final T4Site site;

  /// 紧凑形态（透视卡角标）：字号更小。
  final bool compact;

  const SiteRepairChip({super.key, required this.site, this.compact = false});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Map<String, SiteRepairTaskSnapshot>>(
      valueListenable: SiteRepairTask.instance.tasks,
      builder: (context, tasks, _) => Obx(() {
        final store = SiteHealthStore.instance;
        final entry = store.entryOf(site.key);
        // 影子源行本身没有账条目：它是哪条账的生效版也要出标
        SiteHealthEntry? pinEntry;
        for (final e in store.entries.values) {
          if (e.state == SiteRepairState.repairedPinned &&
              e.effectiveKey == site.key) {
            pinEntry = e;
            break;
          }
        }
        final repairing = tasks.containsKey(site.key) ||
            entry?.state == SiteRepairState.repairing;
        if (repairing) {
          return _pill(
            context,
            label: compact ? '修复中' : 'AI 修复中…',
            spinning: true,
            tint: _Tint.primary,
          );
        }
        if (pinEntry != null && entry?.state != SiteRepairState.repairedPinned) {
          return _pill(
            context,
            label: '已修复',
            icon: Icons.check_circle_outline,
            tint: _Tint.primary,
          );
        }
        if (entry == null) return const SizedBox.shrink();
        switch (entry.state) {
          case SiteRepairState.dead:
            return _pill(
              context,
              label: '源站已失效',
              icon: Icons.cloud_off_outlined,
              tint: _Tint.muted,
            );
          case SiteRepairState.repairedPinned:
            // 本行是原件（生效版是影子源，在列表更前面）
            if (entry.effectiveKey.isNotEmpty &&
                entry.effectiveKey != site.key) {
              return _pill(
                context,
                label: '修复前版本',
                tint: _Tint.muted,
              );
            }
            return _pill(
              context,
              label: '已修复',
              icon: Icons.check_circle_outline,
              tint: _Tint.primary,
            );
          case SiteRepairState.broken:
          case SiteRepairState.repairFailed:
            final substrate = repairSubstrateOf(
              site,
              isPlugin: Get.isRegistered<SiteController>()
                  ? SiteController.to.isPluginSite(site.key)
                  : false,
            );
            if (substrate == RepairSubstrate.none) {
              return const SizedBox.shrink();
            }
            return _pill(
              context,
              label: 'AI 一键修复',
              icon: Icons.auto_fix_high_outlined,
              tint: entry.state == SiteRepairState.repairFailed
                  ? _Tint.error
                  : _Tint.primary,
              onTap: () => SiteRepairTask.instance.repair(site),
            );
          case SiteRepairState.ok:
          case SiteRepairState.repairing:
            return const SizedBox.shrink();
        }
      }),
    );
  }

  Widget _pill(
    BuildContext context, {
    required String label,
    IconData? icon,
    bool spinning = false,
    required _Tint tint,
    VoidCallback? onTap,
  }) {
    final cs = Theme.of(context).colorScheme;
    final (bg, fg) = switch (tint) {
      _Tint.primary => (cs.primary.withValues(alpha: 0.12), cs.primary),
      _Tint.error => (cs.error.withValues(alpha: 0.12), cs.error),
      _Tint.muted => (
          cs.surfaceContainerHigh,
          cs.onSurfaceVariant,
        ),
    };
    final content = Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : 8,
        vertical: compact ? 2 : 4,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (spinning)
            SizedBox(
              width: 11,
              height: 11,
              child: CircularProgressIndicator(strokeWidth: 2, color: fg),
            )
          else if (icon != null)
            Icon(icon, size: compact ? 11 : 13, color: fg),
          if (spinning || icon != null) const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: compact ? 10 : 11.5,
              color: fg,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
    final Widget pill = onTap == null
        ? content
        : Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: onTap,
              child: content,
            ),
          );
    // 行内形态自带右间距（与「当前使用」标并排时不贴死）；
    // 紧凑角标形态贴边放，不加
    return compact
        ? pill
        : Padding(padding: const EdgeInsets.only(right: 6), child: pill);
  }
}

enum _Tint { primary, error, muted }

/// 一键修复入口是否应出现（菜单/源管理共用，与 [SiteRepairChip]
/// 同口径）：健康账判坏/修复失败＋有可修基底；判死与修复中不出。
bool siteRepairEntryVisible(T4Site site) {
  final entry = SiteHealthStore.instance.entryOf(site.key);
  if (entry == null) return false;
  if (entry.state != SiteRepairState.broken &&
      entry.state != SiteRepairState.repairFailed) {
    return false;
  }
  return repairSubstrateOf(
        site,
        isPlugin: Get.isRegistered<SiteController>()
            ? SiteController.to.isPluginSite(site.key)
            : false,
      ) !=
      RepairSubstrate.none;
}

/// 回滚入口的落账 key：本行是原件 → 本行 key；本行是生效的
/// 影子源 → 它所属账条目的原件 key；无已修复置顶账 → null。
String? siteRollbackKeyFor(T4Site site) {
  final store = SiteHealthStore.instance;
  final own = store.entryOf(site.key);
  if (own != null && own.state == SiteRepairState.repairedPinned) {
    return site.key;
  }
  for (final e in store.entries.values) {
    if (e.state == SiteRepairState.repairedPinned &&
        e.effectiveKey == site.key) {
      return e.siteKey;
    }
  }
  return null;
}

/// 修复失败的一句中文原因（列表行站名下小字行；无失败渲染为空）。
class SiteRepairReasonLine extends StatelessWidget {
  final T4Site site;

  const SiteRepairReasonLine({super.key, required this.site});

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final entry = SiteHealthStore.instance.entryOf(site.key);
      if (entry == null ||
          entry.state != SiteRepairState.repairFailed ||
          entry.lastRepairError.isEmpty) {
        return const SizedBox.shrink();
      }
      return Text(
        entry.lastRepairError,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 10,
          color: Theme.of(context).colorScheme.error,
        ),
      );
    });
  }
}
