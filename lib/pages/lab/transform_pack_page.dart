import 'dart:async' show unawaited;

import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/services/transform/transform_manager.dart';
import 'package:ds_player/services/transform/transform_pack.dart';
import 'package:ds_player/services/transform/transform_pack_service.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// 变身包：列已登记的变身包，整单切换 / 恢复内置。切换走
/// TransformManager 编排（内核＋界面＋市场＋设置＋图标＋子生态
/// 六段，失败整单回滚、中文原因 toast）。
/// 已登记内置包、空包（自切换闭环验收用）与 DS 包（第四段：
/// 界面段已接通运行时消费——DS 包带 DS 形态首页脸与 .dsskin
/// 皮肤消费口）；子生态段仍只有清单键、没有真内容——卡片上
/// 如实标注，不假装。
/// UiActions id：transform.apply.<包id> / transform.restore
class TransformPackPage extends StatefulWidget {
  const TransformPackPage({super.key});

  @override
  State<TransformPackPage> createState() => _TransformPackPageState();
}

class _TransformPackPageState extends State<TransformPackPage> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    UiActions.bindScope('transform_pack', {
      for (final pack in TransformPackService.knownPacks)
        'transform.apply.${pack.id}': () => unawaited(_apply(pack)),
      'transform.restore': () => unawaited(_restore()),
    });
  }

  @override
  void dispose() {
    UiActions.unbindOwner('transform_pack');
    super.dispose();
  }

  Future<void> _apply(TransformPackManifest pack) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await TransformPackService.applyPack(pack);
      if (!mounted) return;
      SmartDialog.showToast('已变身为「${pack.name}」');
    } on TransformApplyException catch (e) {
      if (!mounted) return;
      SmartDialog.showToast(e.message);
    } catch (e) {
      if (!mounted) return;
      SmartDialog.showToast('变身失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await TransformPackService.restoreBuiltin();
      if (!mounted) return;
      SmartDialog.showToast('已恢复内置形态');
    } on TransformApplyException catch (e) {
      if (!mounted) return;
      SmartDialog.showToast(e.message);
    } catch (e) {
      if (!mounted) return;
      SmartDialog.showToast('恢复失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final manager = TransformPackService.manager;
    final activeId = manager.activePackId;
    final journal = manager.journal;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: const Text('变身包'),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(12, 12, 12, 24 + safeBottom),
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            decoration: BoxDecoration(
              color: cs.primaryContainer,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Text(
              '整套变身：内核、界面、市场、设置、桌面图标随包一起切换，'
              '两套设置互不覆盖；切换失败自动整单回滚。已登记内置包、'
              '空包与 DS 包（界面段已接通：DS 包带 DS 首页脸与皮肤'
              '消费；子生态段仍留接口、暂无真内容）。',
              style: TextStyle(fontSize: 12.5, color: cs.onPrimaryContainer),
            ),
          ),
          const SizedBox(height: 8),
          for (final pack in TransformPackService.knownPacks) ...[
            _packCard(cs, pack, isActive: pack.id == activeId),
            const SizedBox(height: 8),
          ],
          if (journal != null)
            Text(
              '最近切换：${journal.appliedAtIso}',
              style: TextStyle(fontSize: 11, color: cs.outline),
            ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            height: 40,
            child: FilledButton.tonalIcon(
              onPressed: _busy || activeId == builtinPackId ? null : _restore,
              icon: const Icon(Icons.restart_alt, size: 18),
              label: const Text('恢复内置'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _packCard(
    ColorScheme cs,
    TransformPackManifest pack, {
    required bool isActive,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(12),
        border: AppColors.cardBorder,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.swap_horiz, size: 20, color: cs.primary),
              const SizedBox(width: 8),
              Text(
                pack.name,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'v${pack.version}',
                style: TextStyle(fontSize: 11, color: cs.outline),
              ),
              if (isActive) ...[
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: cs.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '使用中',
                    style: TextStyle(fontSize: 10, color: cs.primary),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '内核：${pack.kernel.protocol.wireName}'
            '｜界面：${pack.ui.homeLayoutKey}/${pack.ui.themeKey}'
            '｜市场：${pack.market.displayName.isEmpty ? pack.market.section : pack.market.displayName}'
            '｜设置空间：${pack.settings.namespace}'
            '｜图标：${pack.icon.launcherLabel}'
            '${pack.subEcosystems.isEmpty ? '｜子生态：无（留接口）' : '｜子生态：${pack.subEcosystems.join('、')}'}',
            style: TextStyle(fontSize: 11, color: cs.outline),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 36,
            child: FilledButton.tonalIcon(
              onPressed: _busy || isActive ? null : () => _apply(pack),
              icon: const Icon(Icons.checkroom_outlined, size: 16),
              label: Text(
                isActive ? '当前形态' : '变身为此包',
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
