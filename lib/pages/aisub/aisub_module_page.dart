import 'dart:async' show unawaited;

import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/widgets/confirm.dart';
import 'package:ds_player/pages/settings/settings_page.dart';
import 'package:ds_player/services/aisub/aisub_module_manager.dart';
import 'package:ds_player/services/fxp_plugin/fxp_loader.dart';
import 'package:ds_player/utils/storage_pref.dart';

/// AI 实时字幕模块主页（鸿蒙 aisub 批）：插件中心「功能模块」区
/// 字幕卡的落点，与演员库/海阔模块的管理页同格——模块状态/启停、
/// 原生件在位情况、识别模型管理、翻译与显示缺省、卸载全在本页
/// 收口。
///
/// 口径：识别在本机跑（sherpa-onnx 流式 ASR，原生件随模块包），
/// 翻译走 AI 助手同一套接口设置（设置 → AI，DeepSeek 一键预设
/// 可用）——本页不另存 Key，只显示配置状态并给跳转入口。模型按
/// 语种下载到应用数据目录，包升级/重装不带走；逐个删与全清在本
/// 页模型区。
class AisubModulePage extends StatefulWidget {
  const AisubModulePage({super.key});

  @override
  State<AisubModulePage> createState() => _AisubModulePageState();
}

class _AisubModulePageState extends State<AisubModulePage> {
  AisubModuleManager get _manager => AisubModuleManager.instance;

  Future<void> _uninstall() async {
    final info = _manager.info.value;
    if (info == null) return;
    final ok = await confirmAction(
      context,
      content: '确定卸载「AI 实时字幕」模块吗？已下载的识别模型会保留'
          '（在应用数据里，可在本页先清除），重新安装模块后可继续用。',
      confirmText: '卸载',
    );
    if (!ok) return;
    final done = await FxpLoader.instance.uninstall(info.pluginId);
    SmartDialog.showToast(done ? '已卸载 AI 实时字幕模块' : '卸载失败，请稍后重试');
    if (done && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('AI 实时字幕')),
      body: Obx(() {
        final manager = _manager;
        if (!manager.installed.value) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'AI 实时字幕模块尚未安装。请到市场「模块」里安装'
                '「AI 实时字幕」模块包后再回来。',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        final info = manager.info.value;
        final desc = manager.descriptor.value;
        final active = manager.active.value;
        final cApi = manager.nativeLibPath(AisubModuleManager.cApiLibName);
        final ort = manager.nativeLibPath(AisubModuleManager.ortLibName);
        final ffmpeg = manager.ffmpegPath;
        final llmReady = Pref.agentBaseUrl.trim().isNotEmpty &&
            Pref.agentApiKey.trim().isNotEmpty &&
            Pref.agentModel.trim().isNotEmpty;
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            // ===== 模块状态 =====
            Text(
              '模块包 v${info?.version ?? ''} · ${active ? '已启用' : '已停用'}',
              style: const TextStyle(fontSize: 13),
            ),
            if (desc == null)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text(
                  '模块清单（module.json）读不出来，原生件清单按包内'
                  '文件表推断；若字幕起不来，建议重新安装模块包。',
                  style: TextStyle(fontSize: 12),
                ),
              ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('启用 AI 实时字幕'),
              subtitle: const Text('停用后字幕面板里的 AI 字幕段不可用，不卸载、模型不删'),
              value: active,
              onChanged: (v) => unawaited(manager.setEnabledPref(v)),
            ),
            const Divider(height: 24),
            // ===== 原生件 =====
            const Text(
              '识别引擎（本机运行）',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            _statusRow(
              'ASR 运行时',
              desc?.asrRuntime.isNotEmpty == true
                  ? desc!.asrRuntime
                  : '随模块包（sherpa-onnx）',
            ),
            _statusRow(
              AisubModuleManager.cApiLibName,
              cApi != null ? '在位' : '缺失（识别起不来）',
              ok: cApi != null,
            ),
            _statusRow(
              AisubModuleManager.ortLibName,
              ort != null ? '在位' : '缺失（识别起不来）',
              ok: ort != null,
            ),
            _statusRow(
              '音频旁路件（ffmpeg）',
              ffmpeg != null ? '在位' : '缺失（取不到声音，字幕起不来）',
              ok: ffmpeg != null,
            ),
            const Divider(height: 24),
            // ===== 翻译接口 =====
            const Text(
              '翻译接口',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            _statusRow(
              '接口与 Key',
              llmReady
                  ? '已配置（${Pref.agentModel}）'
                  : '未配置：只有原文，没有译文',
              ok: llmReady,
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.settings_outlined, size: 20),
              title: const Text('去设置翻译接口', style: TextStyle(fontSize: 14)),
              subtitle: const Text(
                '与 AI 助手共用一套设置，可用 DeepSeek 一键预设',
                style: TextStyle(fontSize: 12),
              ),
              trailing: const Icon(Icons.chevron_right, size: 18),
              onTap: () => Get.to(() => const SettingsPage(initialTab: 3)),
            ),
            const Divider(height: 24),
            // ===== 显示缺省 =====
            const Text(
              '显示方式（新会话缺省）',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'original', label: Text('原文')),
                ButtonSegment(value: 'translated', label: Text('译文')),
                ButtonSegment(value: 'bilingual', label: Text('双语')),
              ],
              selected: {manager.displayModePref},
              onSelectionChanged: (s) {
                manager.displayModePref = s.first;
                setState(() {});
              },
            ),
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                '译文没出来时自动回退原文，不会空屏；播放中可在字幕面板里临时切换。',
                style: TextStyle(fontSize: 12),
              ),
            ),
            // 识别模型区由模型目录/下载件补入（见 aisub_model_section.dart）
            const AisubModelSection(),
            const Divider(height: 24),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.delete_outline, size: 20),
              title: const Text('卸载模块', style: TextStyle(fontSize: 14)),
              onTap: () => unawaited(_uninstall()),
            ),
          ],
        );
      }),
    );
  }

  Widget _statusRow(String label, String value, {bool ok = true}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 150,
            child: Text(label, style: const TextStyle(fontSize: 12)),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 12,
                color: ok ? null : Theme.of(context).colorScheme.error,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 识别模型区占位（模型目录与下载件在同批后续提交补入本区：
/// 语种列表/下载进度/删除/全清，见 aisub_model_store.dart）。
class AisubModelSection extends StatelessWidget {
  const AisubModelSection({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
