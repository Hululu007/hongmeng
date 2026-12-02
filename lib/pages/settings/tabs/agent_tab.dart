import 'dart:async' show unawaited;

import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/pages/common/focus/tv_slider.dart';
import 'package:ds_player/pages/shell/shell_page.dart';
import 'package:ds_player/common/widgets/confirm.dart';
import 'package:ds_player/common/widgets/clearable_text_field.dart';
import 'package:ds_player/pages/settings/agent_prompt_presets_page.dart';
import 'package:ds_player/services/agent/agent_prompt_presets.dart';
import 'package:ds_player/services/agent/llm_client.dart';
import 'package:ds_player/services/agent/source_risk_scanner.dart'
    show SourceRiskScanner;
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/services/log/audit_log.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 设置页「AI 助手」分组（docs/agent/AGENT-DESIGN.md §7）：
/// LLM 接入配置（OpenAI 兼容）+ Agent 页入口。key 密文输入不入日志。
class AgentTab extends StatefulWidget {
  const AgentTab({super.key});

  @override
  State<AgentTab> createState() => _AgentTabState();
}

class _AgentTabState extends State<AgentTab> {
  /// 工具次数滑条拖动中间态（G8：拖动中仅内存，松手落盘）
  int? _loopsEditing;
  late final _baseUrlCtrl = TextEditingController(text: Pref.agentBaseUrl);
  late final _keyCtrl = TextEditingController(text: Pref.agentApiKey);
  late final _modelCtrl = TextEditingController(text: Pref.agentModel);

  @override
  void initState() {
    super.initState();
    // 自动化语义 id（真机禁坐标盲点）
    UiActions.bindScope('settings.ai', {
      'settings.ai.open': () => _openAgentFromSettings(context),
      'settings.ai.pickModel': _pickModel,
      'settings.ai.test': _testModel,
    });
  }

  @override
  void dispose() {
    UiActions.unbindOwner('settings.ai');
    _baseUrlCtrl.dispose();
    _keyCtrl.dispose();
    _modelCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _group(context, 'AI 助手', [
          ListTile(
            dense: true,
            title: const Text('打开 AI 助手', style: TextStyle(fontSize: 13)),
            subtitle: const Text('对话式遥控（底栏 AI tab / 本入口均可直达）',
                style: TextStyle(fontSize: 11)),
            trailing: const Icon(Icons.chevron_right, size: 18),
            onTap: () => _openAgentFromSettings(context),
          ),
        ]),
        _group(context, 'LLM 接入（OpenAI 兼容）', [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: ClearableTextField(
              controller: _baseUrlCtrl,
              decoration: const InputDecoration(
                labelText: 'API 基址（/v1 可省略）',
                hintText: '如 https://api.openai.com 或 https://api.deepseek.com',
                border: OutlineInputBorder(),
              ),
              style: const TextStyle(fontSize: 12),
              onChanged: _saveBaseUrl,
              onSubmitted: _confirmBaseUrl,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: ClearableTextField(
              controller: _keyCtrl,
              obscureText: _keyObscure,
              decoration: InputDecoration(
                labelText: 'API Key（本地存储，不入日志）',
                hintText: 'sk-…',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: Icon(
                    _keyObscure ? Icons.visibility_off : Icons.visibility,
                    size: 18,
                  ),
                  onPressed: () => setState(() => _keyObscure = !_keyObscure),
                ),
              ),
              style: const TextStyle(fontSize: 12),
              onChanged: _saveKey,
              onSubmitted: _saveKey,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: ClearableTextField(
              controller: _modelCtrl,
              decoration: InputDecoration(
                labelText: '模型',
                hintText: '手填或点右侧从 API 拉取（需支持 function calling）',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: '获取模型列表',
                  icon: _loadingModels
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.arrow_drop_down, size: 22),
                  onPressed: _loadingModels ? null : _pickModel,
                ),
              ),
              style: const TextStyle(fontSize: 12),
              onChanged: _saveModel,
              onSubmitted: (v) {
                _saveModel(v);
                Audit.log('pref.set', target: 'AI 模型', after: {'v': v.trim()});
                SmartDialog.showToast('已保存');
              },
            ),
          ),
          ListTile(
            dense: true,
            title: const Text('测试当前模型可用性', style: TextStyle(fontSize: 13)),
            subtitle: const Text('发送一条最小请求验证基址 / Key / 模型是否可用',
                style: TextStyle(fontSize: 11)),
            trailing: _testing
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.network_check, size: 18),
            onTap: _testing ? null : _testModel,
          ),
          ListTile(
            dense: true,
            title: Text(
                '对话工具使用次数：${_loopsEditing ?? Pref.agentMaxLoops} 次',
                style: const TextStyle(fontSize: 13)),
            subtitle: const Text('单轮对话内工具调用的最大次数（含源读写/试跑），'
                    '超出后强制收尾汇报。默认 30',
                style: TextStyle(fontSize: 11)),
            trailing: SizedBox(
              width: 160,
              child: TvSlider(
                // G8：拖动中仅内存预览，松手落盘
                value: (_loopsEditing ?? Pref.agentMaxLoops)
                    .toDouble()
                    .clamp(1, 50),
                min: 1,
                max: 50,
                divisions: 49,
                label: '${_loopsEditing ?? Pref.agentMaxLoops}',
                onChanged: (v) => setState(() => _loopsEditing = v.round()),
                onChangeEnd: (v) {
                  _loopsEditing = null;
                  Pref.agentMaxLoops = v.round();
                  setState(() {});
                },
              ),
            ),
          ),
          ListTile(
            dense: true,
            title: const Text('清空凭据', style: TextStyle(fontSize: 13)),
            subtitle: const Text('移除基址 / Key / 模型配置',
                style: TextStyle(fontSize: 11)),
            trailing: const Icon(Icons.delete_outline, size: 18),
            onTap: () async {
              final ok = await confirmAction(context,
                  content: '将清空 AI 助手的 API 基址、Key 与模型配置，确定继续？',
                  confirmText: '清空');
              if (!ok) return;
              Pref.agentBaseUrl = '';
              Pref.agentApiKey = '';
              Pref.agentModel = '';
              _baseUrlCtrl.clear();
              _keyCtrl.clear();
              _modelCtrl.clear();
              Audit.log('pref.set', target: 'AI 助手凭据', after: const {'cleared': 'true'});
              SmartDialog.showToast('已清空');
              setState(() {});
            },
          ),
        ]),
        _group(context, '助手行为（原生助手面）', [
          ListTile(
            dense: true,
            title: const Text('DeepSeek 一键预设', style: TextStyle(fontSize: 13)),
            subtitle: const Text('基址切到 api.deepseek.com、模型设为 deepseek-chat（Key 保持不变）',
                style: TextStyle(fontSize: 11)),
            trailing: const Icon(Icons.bolt_outlined, size: 18),
            onTap: () {
              Pref.agentBaseUrl = 'https://api.deepseek.com';
              Pref.agentModel = 'deepseek-chat';
              _baseUrlCtrl.text = 'https://api.deepseek.com';
              _modelCtrl.text = 'deepseek-chat';
              unawaited(SourceRiskScanner.syncAiConfiguredFlag());
              Audit.log('pref.set', target: 'AI 预设', after: const {'v': 'deepseek'});
              SmartDialog.showToast('已套用 DeepSeek 预设');
              setState(() {});
            },
          ),
          ListTile(
            dense: true,
            title: const Text('新对话默认自动允许工具',
                style: TextStyle(fontSize: 13)),
            subtitle: const Text('开启后新会话免逐次审批（有风险：助手可直接执行工具）；'
                    '单个会话内仍可随时关回，审批卡里也可只对本对话开启',
                style: TextStyle(fontSize: 11)),
            trailing: Switch(
              value: Pref.agentAutoAllowDefault,
              onChanged: (v) {
                Pref.agentAutoAllowDefault = v;
                setState(() {});
              },
            ),
          ),
          ListTile(
            dense: true,
            title: const Text('提示词预设', style: TextStyle(fontSize: 13)),
            subtitle: Text(
                '按模型附加系统提示词，起轮时拼进系统提示（当前 ${AgentPromptPresetStore.load().length} 条）',
                style: const TextStyle(fontSize: 11)),
            trailing: const Icon(Icons.chevron_right, size: 18),
            onTap: () async {
              await Get.to(() => const AgentPromptPresetsPage());
              if (mounted) setState(() {});
            },
          ),
        ]),
      ],
    );
  }

  bool _keyObscure = true;
  bool _loadingModels = false;
  bool _testing = false;

  /// 打开 AI 助手：先关掉压在壳上的设置页再切 tab——只切不关时 tab 在
  /// 设置页背后静默生效，用户要返回一次才看得到（真机实锤）
  void _openAgentFromSettings(BuildContext context) {
    final nav = Navigator.of(context);
    if (nav.canPop()) nav.pop();
    ShellController.to.openAgentTab();
  }

  /// 探测/拉列表客户端：读 Pref 与 runtime 完全同源（输入框经 onChanged
  /// 即时落库；此前用输入框文本曾掩盖「填了没回车=没保存」的不一致）
  LlmClient get _clientFromInputs => LlmClient(
        baseUrl: Pref.agentBaseUrl,
        apiKey: Pref.agentApiKey,
        model: Pref.agentModel,
      );

  /// 拉取模型列表 → 弹选择 sheet → 回填保存
  Future<void> _pickModel() async {
    if (_baseUrlCtrl.text.trim().isEmpty) {
      SmartDialog.showToast('请先填写 API 基址');
      return;
    }
    setState(() => _loadingModels = true);
    List<String> models;
    try {
      models = await _clientFromInputs.listModels();
    } catch (e) {
      SmartDialog.showToast('获取失败：$e');
      return;
    } finally {
      if (mounted) setState(() => _loadingModels = false);
    }
    if (!mounted) return;
    if (models.isEmpty) {
      SmartDialog.showToast('接口返回的模型列表为空');
      return;
    }
    final picked = await showAppSheetBox<String>(
      context,
      builder: (_) => _ModelPickerSheet(
          models: models, current: _modelCtrl.text.trim()),
    );
    if (picked == null || picked.isEmpty) return;
    if (!mounted) return;
    setState(() => _modelCtrl.text = picked);
    _saveModel(picked);
    Audit.log('pref.set', target: 'AI 模型（列表选择）', after: {'v': picked});
  }

  /// 最小请求探测当前配置可用性（结果 toast，不落库）
  Future<void> _testModel() async {
    if (_baseUrlCtrl.text.trim().isEmpty || _modelCtrl.text.trim().isEmpty) {
      SmartDialog.showToast('请先填写 API 基址与模型');
      return;
    }
    setState(() => _testing = true);
    try {
      final r = await _clientFromInputs.probe();
      Audit.log('agent.probe', target: _modelCtrl.text.trim(),
          after: {'ms': '${r.elapsedMs}'});
      // ignore: avoid_print
      print('[AGENT] probe ok: ${r.elapsedMs}ms reply=${r.reply}');
      SmartDialog.showToast('可用 · ${r.elapsedMs}ms · 回复：${r.reply}');
    } catch (e) {
      Audit.log('agent.probe', target: _modelCtrl.text.trim(),
          after: const {'ok': 'false'});
      // ignore: avoid_print
      print('[AGENT] probe fail: $e');
      SmartDialog.showToast('不可用：$e');
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  /// 即时保存（onChanged 高频触发不 toast；回车提交才有确认提示）
  void _saveBaseUrl(String v) {
    Pref.agentBaseUrl = v;
    unawaited(SourceRiskScanner.syncAiConfiguredFlag());
  }

  void _confirmBaseUrl(String v) {
    _saveBaseUrl(v);
    Audit.log('pref.set', target: 'AI 基址', after: {'v': v.trim()});
    SmartDialog.showToast('已保存');
  }

  void _saveKey(String v) {
    Pref.agentApiKey = v;
  }

  void _saveModel(String v) {
    Pref.agentModel = v;
    unawaited(SourceRiskScanner.syncAiConfiguredFlag());
  }

  Widget _group(BuildContext context, String title, List<Widget> children) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text(title,
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: cs.primary)),
        ),
        Card(
          margin: EdgeInsets.zero,
          child: Column(children: children),
        ),
        const SizedBox(height: 16),
      ],
    );
  }
}

/// 模型选择 sheet：顶部过滤框 + 按字母序列表（几百条中转站列表可快筛）
class _ModelPickerSheet extends StatefulWidget {
  const _ModelPickerSheet({required this.models, required this.current});

  final List<String> models;

  /// 当前已配置模型（列表中打勾标记）
  final String current;

  @override
  State<_ModelPickerSheet> createState() => _ModelPickerSheetState();
}

class _ModelPickerSheetState extends State<_ModelPickerSheet> {
  final _filterCtrl = TextEditingController();
  String _filter = '';

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final shown = _filter.isEmpty
        ? widget.models
        : widget.models
            .where((m) => m.toLowerCase().contains(_filter.toLowerCase()))
            .toList();
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text('选择模型（${widget.models.length}）',
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w600)),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    icon: const Icon(Icons.close, size: 20),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: ClearableTextField(
                controller: _filterCtrl,
                autofocus: false,
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: '过滤（回车选中首个匹配）',
                  prefixIcon: Icon(Icons.search, size: 20),
                  border: OutlineInputBorder(),
                ),
                onChanged: (v) => setState(() => _filter = v.trim()),
                onSubmitted: (_) {
                  // 回车=选中首个匹配（自动化/键盘流可达，不依赖列表项点击）
                  if (shown.isNotEmpty) Navigator.of(context).pop(shown.first);
                },
              ),
            ),
            Expanded(
              child: shown.isEmpty
                  ? Center(
                      child: Text('无匹配模型',
                          style:
                              TextStyle(fontSize: 13, color: cs.onSurfaceVariant)))
                  : ListView.builder(
                      itemCount: shown.length,
                      itemBuilder: (context, i) => ListTile(
                        dense: true,
                        title: Text(shown[i],
                            style: const TextStyle(
                                fontSize: 13, fontFamily: 'monospace')),
                        trailing: shown[i] == widget.current
                            ? Icon(Icons.check, size: 18, color: cs.primary)
                            : null,
                        onTap: () => Navigator.of(context).pop(shown[i]),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

}
