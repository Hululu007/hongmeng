import 'dart:async' show unawaited;
import 'dart:convert' show utf8;
import 'dart:io';

import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:file_picker/file_picker.dart';
import 'package:ds_player/services/transform/transform_manager.dart';
import 'package:ds_player/services/transform/transform_pack.dart';
import 'package:ds_player/services/transform/transform_pack_service.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// 变身包：列已登记的变身包，整单切换 / 恢复内置。切换走
/// TransformManager 编排（内核＋界面＋市场＋设置＋图标＋子生态
/// 六段，失败整单回滚、中文原因 toast）。
/// 已登记内置包、空包（自切换闭环验收用）与 DS 包（第四段：
/// 界面段已接通运行时消费——DS 包带 DS 形态首页脸与 .dsskin
/// 皮肤消费口）；外部清单文件可经右上角导入登记进包账
/// （第五段 K1：六段＋核心名称＋内核协议种凭据全量校验，
/// 坏清单中文拒绝零副作用；导入包带「外部导入」标、可删，
/// 在用包先切换才能删）；子生态段已接通消费（S4：miniapp
/// 按包分账启用/收起、海阔消费形态随包切换），当前状态在
/// 页内如实列出；包声明了本壳没有的子生态 → 变身中文
/// 拒绝整单回滚，不假装。
/// UiActions id：transform.apply.<包id> / transform.restore /
/// transform.import / transform.remove.<包id>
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
    _bindActions();
  }

  void _bindActions() {
    UiActions.bindScope('transform_pack', {
      for (final pack in TransformPackService.knownPacks)
        'transform.apply.${pack.id}': () => unawaited(_apply(pack)),
      'transform.restore': () => unawaited(_restore()),
      'transform.import': () => unawaited(_import()),
      for (final pack in TransformPackService.knownPacks)
        if (TransformPackService.isImportedPack(pack.id))
          'transform.remove.${pack.id}': () => unawaited(_remove(pack)),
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

  /// 导入外部清单文件（.json，单份清单对象或清单数组）：
  /// 校验全过才登记，坏清单中文原因 toast、包表零变化。
  Future<void> _import() async {
    if (_busy) return;
    final res = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    if (res.isEmpty) return;
    final path = res.single.path;
    if (path == null) {
      SmartDialog.showToast('读不到所选文件内容，请换一个文件');
      return;
    }
    setState(() => _busy = true);
    try {
      final text = utf8.decode(await File(path).readAsBytes());
      final imported = await TransformPackService.importPackFromText(text);
      if (!mounted) return;
      _bindActions();
      setState(() {});
      SmartDialog.showToast(
        imported.length == 1
            ? '已导入变身包「${imported.single.name}」'
            : '已导入变身包 ${imported.length} 个',
      );
    } on FormatException catch (e) {
      if (!mounted) return;
      SmartDialog.showToast(e.message);
    } on StateError catch (e) {
      if (!mounted) return;
      SmartDialog.showToast(e.message);
    } catch (_) {
      if (!mounted) return;
      SmartDialog.showToast('清单文件读取失败，请换一个文件重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 删除外部导入包（确认后摘账；在用包由装配层拒绝并给
  /// 中文原因）。
  Future<void> _remove(TransformPackManifest pack) async {
    if (_busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => XpDialog(
        title: '删除变身包',
        content: Text('删除外部导入的变身包「${pack.name}」？删除后需重新导入才能再用。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await TransformPackService.removeImportedPack(pack.id);
      if (!mounted) return;
      _bindActions();
      setState(() {});
      SmartDialog.showToast('已删除变身包「${pack.name}」');
    } on StateError catch (e) {
      if (!mounted) return;
      SmartDialog.showToast(e.message);
    } catch (_) {
      if (!mounted) return;
      SmartDialog.showToast('删除失败，请稍后重试');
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
        actions: [
          IconButton(
            onPressed: _busy ? null : _import,
            icon: const Icon(Icons.upload_file_outlined, size: 20),
            tooltip: '导入清单',
          ),
        ],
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
              '消费；子生态段已接通：声明带 miniapp 的包启用小程序'
              '露出面并按包分账、未带的收起，海阔消费形态随包在'
              'runner 基线与建站间切换）。右上角可导入'
              '外部清单文件（.json）登记新包，坏清单会被中文拒绝、'
              '不进包表。',
              style: TextStyle(fontSize: 12.5, color: cs.onPrimaryContainer),
            ),
          ),
          const SizedBox(height: 8),
          for (final pack in TransformPackService.knownPacks) ...[
            _packCard(cs, pack, isActive: pack.id == activeId),
            const SizedBox(height: 8),
          ],
          _subEcosystemStatusCard(cs),
          const SizedBox(height: 8),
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

  /// 当前子生态状态卡（S4）：各消费件的实时状态行——分账/
  /// 收起、海阔消费形态，以生效包对齐后的进程内状态为准，
  /// 不读清单声明冒充状态。
  Widget _subEcosystemStatusCard(ColorScheme cs) {
    final lines = TransformPackService.subEcosystemStatusLines();
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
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
              Icon(Icons.hub_outlined, size: 18, color: cs.primary),
              const SizedBox(width: 8),
              const Text(
                '当前子生态状态',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (lines.isEmpty)
            Text(
              '子生态装配未就绪',
              style: TextStyle(fontSize: 11.5, color: cs.outline),
            )
          else
            for (final line in lines)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text(
                  line,
                  style: TextStyle(fontSize: 11.5, color: cs.outline),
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
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1,
                  ),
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
              if (TransformPackService.isImportedPack(pack.id)) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: cs.secondaryContainer,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '外部导入',
                    style: TextStyle(
                      fontSize: 10,
                      color: cs.onSecondaryContainer,
                    ),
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
            '${pack.subEcosystems.isEmpty ? '｜子生态：无' : '｜子生态：${pack.subEcosystems.join('、')}'}',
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
          if (TransformPackService.isImportedPack(pack.id)) ...[
            const SizedBox(height: 4),
            SizedBox(
              width: double.infinity,
              height: 32,
              child: TextButton.icon(
                onPressed: _busy || isActive ? null : () => _remove(pack),
                icon: const Icon(Icons.delete_outline, size: 15),
                label: const Text('删除此导入包', style: TextStyle(fontSize: 12)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
