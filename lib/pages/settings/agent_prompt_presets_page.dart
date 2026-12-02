/// 提示词预设管理页（设置 → AI 助手 → 提示词预设）。
///
/// 预设 = 按模型命中的附加系统提示词（agent_prompt_presets.dart）：
/// 新一轮对话起轮时按当前模型解析拼接。增删改/启停即时落盘。
/// 自动化 bindScope = settings.ai.presets（add 一条）。
library;

import 'package:ds_player/common/widgets/clearable_text_field.dart';
import 'package:ds_player/common/widgets/confirm.dart';
import 'package:ds_player/services/agent/agent_prompt_presets.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

class AgentPromptPresetsPage extends StatefulWidget {
  const AgentPromptPresetsPage({super.key});

  @override
  State<AgentPromptPresetsPage> createState() =>
      _AgentPromptPresetsPageState();
}

class _AgentPromptPresetsPageState extends State<AgentPromptPresetsPage> {
  List<AgentPromptPreset> _presets = [];
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _presets = AgentPromptPresetStore.load();
    UiActions.bindScope('settings.ai.presets', {
      'settings.ai.presets.add': () => _edit(null),
    });
  }

  @override
  void dispose() {
    UiActions.unbindOwner('settings.ai.presets');
    super.dispose();
  }

  Future<void> _persist() async {
    await AgentPromptPresetStore.saveAll(_presets);
    if (mounted) setState(() {});
  }

  Future<void> _edit(AgentPromptPreset? preset) async {
    final nameCtl = TextEditingController(text: preset?.name ?? '');
    final patternCtl =
        TextEditingController(text: preset?.modelPattern ?? '');
    final promptCtl = TextEditingController(text: preset?.prompt ?? '');
    final saved = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: Text(preset == null ? '新增预设' : '编辑预设'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClearableTextField(
                  controller: nameCtl,
                  decoration: const InputDecoration(
                    labelText: '名称',
                    hintText: '如：深度思考增强',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                ClearableTextField(
                  controller: patternCtl,
                  decoration: const InputDecoration(
                    labelText: '模型匹配（留空 = 全部模型）',
                    hintText: '如 deepseek-reasoner（不分大小写子串）',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                ClearableTextField(
                  controller: promptCtl,
                  minLines: 4,
                  maxLines: 10,
                  decoration: const InputDecoration(
                    labelText: '附加系统提示词',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(dlgCtx).pop(false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.of(dlgCtx).pop(true),
              child: const Text('保存')),
        ],
      ),
    );
    if (saved == true) {
      if (promptCtl.text.trim().isEmpty) {
        SmartDialog.showToast('提示词正文不能为空');
      } else if (preset == null) {
        _presets = [
          ..._presets,
          AgentPromptPreset(
            id: 'preset-${DateTime.now().millisecondsSinceEpoch}-${_seq++}',
            name: nameCtl.text.trim(),
            modelPattern: patternCtl.text.trim(),
            prompt: promptCtl.text,
          ),
        ];
        await _persist();
      } else {
        preset.name = nameCtl.text.trim();
        preset.modelPattern = patternCtl.text.trim();
        preset.prompt = promptCtl.text;
        await _persist();
      }
    }
    nameCtl.dispose();
    patternCtl.dispose();
    promptCtl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('提示词预设'),
        actions: [
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: '新增预设',
            onPressed: () => _edit(null),
          ),
        ],
      ),
      body: _presets.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  '暂无预设。预设会在每轮对话开始时，按当前模型名命中并拼进系统提示词。',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView.builder(
              itemCount: _presets.length,
              itemBuilder: (_, i) {
                final p = _presets[i];
                return ListTile(
                  title: Text(p.name.isEmpty ? '未命名预设' : p.name),
                  subtitle: Text(
                    '模型：${p.modelPattern.trim().isEmpty ? '全部' : p.modelPattern} · ${p.prompt.runes.length} 字',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Switch(
                        value: p.enabled,
                        onChanged: (v) async {
                          p.enabled = v;
                          await _persist();
                        },
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline, size: 19),
                        tooltip: '删除',
                        onPressed: () async {
                          final ok = await confirmAction(context,
                              content: '删除预设「${p.name.isEmpty ? '未命名预设' : p.name}」？',
                              confirmText: '删除');
                          if (!ok) return;
                          _presets = [
                            for (final e in _presets)
                              if (e.id != p.id) e,
                          ];
                          await _persist();
                        },
                      ),
                    ],
                  ),
                  onTap: () => _edit(p),
                );
              },
            ),
    );
  }
}
