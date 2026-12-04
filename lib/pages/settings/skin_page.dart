import 'dart:async' show unawaited;
import 'dart:io' show File;

import 'package:ds_player/common/widgets/clearable_text_field.dart';
import 'package:ds_player/models/common/theme/ds_skin.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/services/infra/path_picker.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/utils/ds_skin_store.dart';
import 'package:ds_player/utils/theme_utils.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// .dsskin 皮肤管理页（DS 内核对齐第四段，清单 I19）：已导入皮肤
/// 列表、应用、删除、从文件/粘贴导入、恢复默认。动作口径与官方
/// 快照字符串实证一致（skin.import.file / skin.import.paste /
/// skin.apply. / skin.delete.）；导入只落账不自动应用。
/// 在本页手动应用/恢复/删除会清掉变身包驱动标记——用户手动选的
/// 皮肤不归变身编排管（DsSkinStore.packDrivenSkinId 纪律）。
/// UiActions id：skin.import.file / skin.import.paste /
/// skin.restore / skin.apply.<id> / skin.delete.<id>
class SkinPage extends StatefulWidget {
  const SkinPage({super.key});

  @override
  State<SkinPage> createState() => _SkinPageState();
}

class _SkinPageState extends State<SkinPage> {
  @override
  void initState() {
    super.initState();
    _bindActions();
  }

  @override
  void dispose() {
    UiActions.unbindOwner('skin');
    super.dispose();
  }

  void _bindActions() {
    UiActions.bindScope('skin', {
      'skin.import.file': () => unawaited(_importFromFile()),
      'skin.import.paste': () => unawaited(_importFromPaste()),
      'skin.restore': _restoreDefault,
      for (final skin in DsSkinStore.importedSkins) ...{
        'skin.apply.${skin.id}': () => _apply(skin),
        'skin.delete.${skin.id}': () => unawaited(_delete(skin)),
      },
    });
  }

  void _refresh() {
    if (!mounted) return;
    setState(() {});
    _bindActions();
  }

  void _apply(DsSkin skin) {
    DsSkinStore.applySkin(skin.id);
    // 手动应用：此皮肤从此归用户管，清变身包驱动标记
    DsSkinStore.packDrivenSkinId = null;
    ThemeUtils.bumpRevision();
    SmartDialog.showToast('已应用皮肤「${skin.name}」');
    _refresh();
  }

  void _restoreDefault() {
    DsSkinStore.restoreDefault();
    ThemeUtils.bumpRevision();
    SmartDialog.showToast('已恢复默认外观');
    _refresh();
  }

  Future<void> _delete(DsSkin skin) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => XpDialog(
        title: '删除皮肤',
        content: Text('确定删除皮肤「${skin.name}」吗？正在使用的话会同时恢复默认外观。'),
        actions: [
          TextButton(
            onPressed: () => Get.back<bool>(result: false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Get.back<bool>(result: true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final wasActive = DsSkinStore.activeSkinId == skin.id;
    DsSkinStore.deleteSkin(skin.id);
    if (wasActive) ThemeUtils.bumpRevision();
    SmartDialog.showToast('已删除皮肤「${skin.name}」');
    _refresh();
  }

  Future<void> _importFromFile() async {
    final path = await PathPicker.pickFile();
    if (path == null) return;
    try {
      final text = await File(path).readAsString();
      _importText(text);
    } catch (_) {
      SmartDialog.showToast('读取文件失败，请稍后重试');
    }
  }

  Future<void> _importFromPaste() async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => XpDialog(
        title: '导入皮肤',
        content: SizedBox(
          width: 420,
          child: ClearableTextField(
            controller: ctrl,
            maxLines: 10,
            style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
            decoration: const InputDecoration(
              hintText: '粘贴 .dsskin 皮肤 JSON（kind 为 dsplayer.skin）',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Get.back<bool>(result: false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Get.back<bool>(result: true),
            child: const Text('导入'),
          ),
        ],
      ),
    );
    if (ok != true || ctrl.text.trim().isEmpty) return;
    _importText(ctrl.text);
  }

  void _importText(String text) {
    try {
      final skin = DsSkinStore.importFromText(text);
      SmartDialog.showToast('已导入皮肤「${skin.name}」，点「应用」启用');
      _refresh();
    } on DsSkinFormatException catch (e) {
      SmartDialog.showToast('导入失败：${e.problems.join('；')}');
    } catch (_) {
      SmartDialog.showToast('导入失败：皮肤文件无法解析');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final skins = DsSkinStore.importedSkins;
    final activeId = DsSkinStore.activeSkinId;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: const Text('皮肤（.dsskin）'),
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
              '皮肤包是 .dsskin（JSON）文件：配色、圆角、阴影、字阶与'
              '首页构成整套随皮肤切换；启用皮肤优先于「界面主题」，'
              '恢复默认即回到界面主题。变身包也可以携带皮肤，'
              '在本页手动选择后以本页为准。',
              style: TextStyle(fontSize: 12.5, color: cs.onPrimaryContainer),
            ),
          ),
          const SizedBox(height: 8),
          _skinCard(
            cs,
            title: '默认外观',
            subtitle: '界面主题（放映手册 / 凡人），未启用皮肤',
            isActive: activeId.isEmpty,
            actions: [
              FilledButton.tonal(
                onPressed: activeId.isEmpty ? null : _restoreDefault,
                child: const Text('恢复默认'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final skin in skins) ...[
            _skinCard(
              cs,
              title: skin.name,
              subtitle: [
                'id：${skin.id}',
                if (skin.author.isNotEmpty) '作者：${skin.author}',
                if (skin.desc.isNotEmpty) skin.desc,
                if (skin.minApp.isNotEmpty) '需要 App ≥ ${skin.minApp}',
              ].join('\n'),
              isActive: skin.id == activeId,
              actions: [
                FilledButton.tonal(
                  onPressed: skin.id == activeId ? null : () => _apply(skin),
                  child: const Text('应用'),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: () => unawaited(_delete(skin)),
                  child: const Text('删除'),
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],
          if (skins.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: Text(
                  '还没有导入皮肤，从文件或粘贴导入一件 .dsskin',
                  style: TextStyle(fontSize: 13, color: cs.outline),
                ),
              ),
            ),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 40,
                  child: FilledButton.tonalIcon(
                    onPressed: () => unawaited(_importFromFile()),
                    icon: const Icon(Icons.folder_open, size: 18),
                    label: const Text('从文件导入'),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SizedBox(
                  height: 40,
                  child: FilledButton.tonalIcon(
                    onPressed: () => unawaited(_importFromPaste()),
                    icon: const Icon(Icons.content_paste, size: 18),
                    label: const Text('粘贴导入'),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _skinCard(
    ColorScheme cs, {
    required String title,
    required String subtitle,
    required bool isActive,
    required List<Widget> actions,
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
              Icon(Icons.palette_outlined, size: 20, color: cs.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (isActive)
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
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: TextStyle(fontSize: 12, color: cs.outline, height: 1.5),
          ),
          const SizedBox(height: 10),
          Row(children: actions),
        ],
      ),
    );
  }
}
