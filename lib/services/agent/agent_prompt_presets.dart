/// 提示词预设（按模型生效的附加系统提示词，存 setting box JSON 串）。
///
/// 机制定位：运行时系统提示词 = 内置规矩 + 命中的预设拼接。预设是
/// 「按模型替换/追加提示词」的承接位——数据（预设文本）由用户在设置
/// 里维护，仓内不内置任何第三方提示词文本。匹配规则刻意取简：模型名
/// 不分大小写子串包含；pattern 留空 = 全部模型。
library;

import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_key.dart';

/// 一条提示词预设
class AgentPromptPreset {
  AgentPromptPreset({
    required this.id,
    this.name = '',
    this.modelPattern = '',
    this.prompt = '',
    this.enabled = true,
  });

  String id;

  /// 展示名（设置页列表用）
  String name;

  /// 模型匹配（空 = 全部模型；否则模型名不分大小写子串包含）
  String modelPattern;

  /// 附加系统提示词正文
  String prompt;
  bool enabled;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'modelPattern': modelPattern,
        'prompt': prompt,
        'enabled': enabled,
      };

  static AgentPromptPreset? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    return AgentPromptPreset(
      id: id,
      name: raw['name']?.toString() ?? '',
      modelPattern: raw['modelPattern']?.toString() ?? '',
      prompt: raw['prompt']?.toString() ?? '',
      enabled: raw['enabled'] != false,
    );
  }
}

/// 预设命中判定（纯函数）
bool agentPresetMatchesModel(AgentPromptPreset preset, String model) {
  if (!preset.enabled) return false;
  final pattern = preset.modelPattern.trim().toLowerCase();
  if (pattern.isEmpty) return true;
  return model.toLowerCase().contains(pattern);
}

/// 按模型解析应拼接的预设文本（纯函数）：命中预设按列表序拼接，
/// 空正文跳过；无命中返回空串
String resolveAgentPresets(List<AgentPromptPreset> presets, String model) {
  final parts = <String>[
    for (final p in presets)
      if (agentPresetMatchesModel(p, model) && p.prompt.trim().isNotEmpty)
        p.prompt.trim(),
  ];
  return parts.join('\n\n');
}

abstract final class AgentPromptPresetStore {
  static List<AgentPromptPreset> load() {
    try {
      final raw = GStorage.setting.get(SettingBoxKey.agentPromptPresets);
      if (raw is! String || raw.trim().isEmpty) return const [];
      final list = JsonUtils.parse(raw);
      if (list is! List) return const [];
      return [
        for (final e in list)
          if (AgentPromptPreset.fromJson(e) case final p?) p,
      ];
    } catch (_) {
      return const [];
    }
  }

  static Future<void> saveAll(List<AgentPromptPreset> presets) =>
      GStorage.setting.put(
        SettingBoxKey.agentPromptPresets,
        JsonUtils.encode([for (final p in presets) p.toJson()]),
      );

  /// 当前配置模型应拼接的预设文本（运行时接线点）
  static String resolveForModel(String model) =>
      resolveAgentPresets(load(), model);
}
