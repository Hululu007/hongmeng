import 'dart:convert' show latin1, utf8;
import 'dart:io' show File;

import 'package:ds_player/services/infra/asset_pack.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:ds_player/services/agent/llm_client.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/storage_pref.dart';

/// 源码 AI 风险扫描（智能安装，2026-10-14 设计定稿）：
/// 导入确认前的安全审计——读源文件全文 + assets/agent/source_risk_prompt.md
/// 提示词 → 设置-Agent 配置的模型（LlmClient 非流式）→ 结构化风险报告。
/// AI 错误原样抛（调用方 toast）；JSON 解析失败降级为纯文本全文展示
///（verdict=unknown，用户自行阅读判断）。
abstract final class SourceRiskScanner {
  /// 源码注入上限（字符）：防超长源码爆模型上下文/费用——截断保头尾
  ///（头部 import/类定义与尾部主逻辑都有诊断价值）
  static const _maxChars = 60 * 1024;

  static String? _promptCache;

  /// 提示词（assets/agent/source_risk_prompt.md，会话内缓存）
  static Future<String> _prompt() async =>
      // 加密资产包（2026-10-21）：明文已移出 APK。
      // 解密失败返回空串——后续拼接出来的提示词为空，AI 审计会自然降级
      //（不给攻击者「提示这里被加密」的信号）。
      _promptCache ??= await AssetPack.read('assets/agent/source_risk_prompt.md') ?? '';

  /// Agent 是否已配置（baseUrl+model 双非空；apiKey 允许空=本地网关免鉴权）
  static bool get aiConfigured =>
      Pref.agentBaseUrl.trim().isNotEmpty && Pref.agentModel.trim().isNotEmpty;

  static const _channel = MethodChannel('com.duoyuan.heying/py_plugin');

  /// 配置标记同步到原生 SP（ImportGateActivity 无引擎读不了 Hive，据此
  /// 控制智能安装按钮显隐）。启动幂等 + agent 配置保存时调用；失败静默
  ///（非 Android/桥未起——下次启动再同步）
  static Future<void> syncAiConfiguredFlag() async {
    try {
      await _channel.invokeMethod<bool>(
          'setAiConfigured', {'configured': aiConfigured});
    } catch (_) {}
  }

  /// 扫描 [path] 指向的源文件，返回风险报告。失败抛 [LlmException]/
  /// 文件读取异常（调用方 toast 原文）。
  static Future<SourceRiskReport> scan(String path, String fileName) async {
    if (!aiConfigured) {
      throw LlmException('未配置 AI：请到 设置 → Agent 配置模型后使用智能安装');
    }
    // 读取兼容：pyc/so 等二进制源形态 utf8 解码会抛——回退 latin1
    //（逐字节保真可审计的伪文本）；AI 对真二进制通常判 unknown/低危
    final bytes = await File(path).readAsBytes();
    String raw;
    try {
      raw = utf8.decode(bytes);
    } catch (_) {
      raw = latin1.decode(bytes);
    }
    final code = raw.length > _maxChars
        ? '${raw.substring(0, _maxChars)}\n\n…（源码过长已截断，共 ${raw.length} 字符）'
        : raw;
    final client = LlmClient(
      baseUrl: Pref.agentBaseUrl,
      apiKey: Pref.agentApiKey,
      model: Pref.agentModel,
    );
    final reply = await client.completeOnce(
      '待审计源文件：$fileName\n\n```$code```',
      systemPrompt: await _prompt(),
      maxTokens: 3072,
    );
    return _parse(reply);
  }

  /// 解析模型回复：剥离可能的 markdown 围栏后按 JSON 解析；失败降级纯文本
  static SourceRiskReport _parse(String reply) {
    var text = reply.trim();
    final fence = RegExp(r'^```(?:json)?\s*([\s\S]*?)\s*```$');
    final m = fence.firstMatch(text);
    if (m != null) text = m.group(1)!.trim();
    final json = JsonUtils.parseMap(text);
    if (json != null && json['verdict'] is String) {
      final risks = <SourceRiskItem>[];
      final rawRisks = json['risks'];
      if (rawRisks is List) {
        for (final r in rawRisks) {
          if (r is Map) {
            risks.add(SourceRiskItem(
              severity: r['severity']?.toString() ?? 'medium',
              title: r['title']?.toString() ?? '未命名风险',
              detail: r['detail']?.toString() ?? '',
            ));
          }
        }
      }
      return SourceRiskReport(
        verdict: json['verdict'].toString() == 'danger' ? 'danger' : 'safe',
        risks: risks,
        raw: reply,
      );
    }
    // JSON 解析失败：全文透传（unknown 态，界面按文本展示让用户自行判断）
    return SourceRiskReport(verdict: 'unknown', risks: const [], raw: reply);
  }
}

/// 风险报告：verdict = safe / danger / unknown（AI 回复不可解析）
class SourceRiskReport {
  final String verdict;
  final List<SourceRiskItem> risks;
  final String raw;

  const SourceRiskReport({required this.verdict, required this.risks, required this.raw});

  bool get hasRisk => verdict == 'danger' && risks.isNotEmpty;
}

class SourceRiskItem {
  final String severity; // high / medium / low
  final String title;
  final String detail;

  const SourceRiskItem({
    required this.severity,
    required this.title,
    required this.detail,
  });
}
