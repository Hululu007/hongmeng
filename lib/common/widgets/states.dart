import 'dart:io' show File;
import 'dart:math' as math;

import 'package:ds_player/common/density.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:material_ui/material_ui.dart';

/// 加载失败 + 重试按钮（全项目统一的错误态）
class ErrorRetry extends StatelessWidget {
  const ErrorRetry(
    this.message, {
    super.key,
    this.onRetry,
    this.actionLabel = '重试',
    this.secondaryLabel,
    this.onSecondary,
  });

  final String message;
  final VoidCallback? onRetry;
  final String actionLabel;

  /// 次要动作按钮（可选，与重试并排）：如电视「电视源为空」的「设置」——
  /// 换源/配置入口，给出错态一条明确的修复路径
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  @override
  Widget build(BuildContext context) {
    final hasSecondary = onSecondary != null && secondaryLabel != null;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Text(message, textAlign: TextAlign.center),
          ),
          const SizedBox(height: 12),
          if (onRetry != null || hasSecondary)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (onRetry != null)
                  FilledButton.tonal(
                      onPressed: onRetry, child: Text(actionLabel)),
                if (onRetry != null && hasSecondary) const SizedBox(width: 10),
                if (hasSecondary)
                  OutlinedButton(
                      onPressed: onSecondary, child: Text(secondaryLabel!)),
              ],
            ),
        ],
      ),
    );
  }
}

/// 空态提示（全项目统一的空态）
class EmptyState extends StatelessWidget {
  const EmptyState(this.text, {super.key, this.icon = Icons.inbox_outlined});

  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 42, color: cs.outline),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(text,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: Ds.fsBody, color: cs.outline)),
          ),
        ],
      ),
    );
  }
}

/// 首屏加载占位动图（替代骨架屏）：home/vod 页经
/// PagedVodScrollView.loadingPlaceholder 传入，占位容器居中
/// 展示；自愈窗口 loading 恒 true 由各页 controller 保证动画不拆装重播
class LoadingDance extends StatelessWidget {
  const LoadingDance({super.key});

  @override
  Widget build(BuildContext context) {
    // 尺寸随剩余空间收缩：横屏/矮视口下滚动区剩余高不足 240，固定尺寸
    // 会被裁切且视觉下坠（2026-09-29 横屏实锤）
    return LayoutBuilder(builder: (context, cons) {
      final h = cons.maxHeight;
      final side = h.isFinite ? math.min(240.0, h) : 240.0;
      return Image.asset('assets/images/dance_loading.webp', width: side);
    });
  }
}

/// 加载动画占位解析（外观 tab「加载动画」配置的唯一消费口，
/// docs/ui/LOADING-ANIM-CUSTOM-DESIGN.md §五）：返回 null = 走调用方
/// 骨架屏回退；非 null = 占位 widget。home/vod 的 loadingPlaceholder
/// 传 `LoadingAnim.resolved()` 一处生效两页。
abstract final class LoadingAnim {
  /// 内置素材：dance = 现状 LoadingDance（dance_loading.webp，q75 转自
  /// GIF 原 950KB→337KB），
  /// hudie/dance4 = 通用资产壳。新增内置动图 = 资产（webp 优先）
  /// 入 assets/images/ + 在 default 分支加一行映射
  /// （设计稿 §5.1 表驱动）
  static const _hudieAsset = 'assets/images/hudie.gif';
  static const _dance4Asset = 'assets/images/dance4.webp';

  static Widget? resolved() {
    switch (Pref.loadingAnimMode) {
      case 'off':
        return null; // 关闭 → PagedVodScrollView 落 SkeletonGrid
      case 'custom':
        final p = Pref.loadingAnimPath;
        if (p.isNotEmpty && File(p).existsSync()) {
          return _AnimImage(FileImage(File(p)));
        }
        // 路径失效静默回落内置 dance（不重写 Pref）
        return const LoadingDance();
      default:
        // dance 走现有 LoadingDance；其余内置走通用资产壳（表驱动）
        return switch (Pref.loadingAnimBuiltin) {
          'hudie' => const _AnimImage(AssetImage(_hudieAsset)),
          'dance4' => const _AnimImage(AssetImage(_dance4Asset)),
          _ => const LoadingDance(),
        };
    }
  }
}

/// 自定义/内置动图通用壳：沿用 LoadingDance 的 LayoutBuilder 口径
/// （min(240, h)，横屏/矮视口不裁切），BoxFit.contain 防超大自定义图撑爆
class _AnimImage extends StatelessWidget {
  const _AnimImage(this.provider);

  final ImageProvider provider;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, cons) {
      final h = cons.maxHeight;
      final side = h.isFinite ? math.min(240.0, h) : 240.0;
      return Image(image: provider, width: side, fit: BoxFit.contain);
    });
  }
}
