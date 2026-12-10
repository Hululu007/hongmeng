import 'dart:async';

import 'package:ds_player/services/agent/llm_client.dart';
import 'package:ds_player/utils/storage_pref.dart';

import 'aisub_segmenter.dart';

/// 翻译接口是否已配置（与 AI 助手同一套设置：设置 → AI，DeepSeek
/// 一键预设填的就是这三项）。未配置时翻译器整体待命、会话只出
/// 原文并给中文引导（用户口径：无 Key 时引导去设置）。
bool aiSubLlmConfigured() =>
    Pref.agentBaseUrl.trim().isNotEmpty &&
    Pref.agentApiKey.trim().isNotEmpty &&
    Pref.agentModel.trim().isNotEmpty;

/// cue 批量翻译器（多源合映 aisub 批 P3）：定版 cue 攒批后一次
/// completeOnce 译完（编号进编号出），译文按分句器序号回填。
///
/// 攒批口径（降调用量）：满 8 条 / 累计 1200 字 / 最老一条等满
/// 6 秒，三者先到先发。失败口径：整批不回填（cue 保持未译、显
/// 示层回退原文不空屏），10 秒内不重试同批防打爆接口；解析不出
/// 编号对齐时按整批失败处理（宁可不译，不可错位）。
class AiSubTranslator {
  AiSubTranslator({
    required this.segmenter,
    LlmClient Function()? clientFactory,
    this.onTranslationsLanded,
  }) : _clientFactory = clientFactory ??
            (() => LlmClient(
                  baseUrl: Pref.agentBaseUrl,
                  apiKey: Pref.agentApiKey,
                  model: Pref.agentModel,
                ));

  /// cue 账本（读未译表、按序号回填）。
  final AiSubSegmenter segmenter;

  /// 译文落表后的通知（会话层据此刷新上屏 cue 表）。
  final void Function()? onTranslationsLanded;

  final LlmClient Function() _clientFactory;

  static const int batchMaxCues = 8;
  static const int batchMaxChars = 1200;
  static const Duration batchMaxWait = Duration(seconds: 6);
  static const Duration failCooldown = Duration(seconds: 10);

  Timer? _timer;
  bool _flushing = false;
  bool _disposed = false;
  DateTime? _oldestPendingAt;
  DateTime? _lastFailAt;

  /// 接口已配置才工作（未配置时会话层据此出引导文案）。
  bool get configured => aiSubLlmConfigured();

  /// 攒批触发判定（纯函数，契约测试钉死）：满条/满字/满等待任一
  /// 达标即发；无待译不发。
  static bool shouldFlush({
    required int pendingCount,
    required int pendingChars,
    required Duration oldestWait,
  }) {
    if (pendingCount <= 0) return false;
    return pendingCount >= batchMaxCues ||
        pendingChars >= batchMaxChars ||
        oldestWait >= batchMaxWait;
  }

  /// 批量翻译提示词（编号进）：条目内换行压成空格防编号错位。
  static String buildBatchPrompt(List<String> originals) {
    final buf = StringBuffer(
        '把下面编号的字幕逐条译成简体中文，只输出译文，格式与输入'
        '完全一致（一行一条、编号对应），不要解释、不要合并或拆分条目：\n');
    for (var i = 0; i < originals.length; i++) {
      buf.writeln('${i + 1}. ${originals[i].replaceAll('\n', ' ')}');
    }
    return buf.toString();
  }

  /// 编号回复解析（纯函数）：容忍 `1.`/`1、`/`[1]`/`1)` 等常见
  /// 编号形态；按编号对位回填，对不上的位置给 null（该条保持
  /// 未译）。一条编号都解析不出 → 全 null（整批按失败处理）。
  static List<String?> parseBatchReply(String reply, int expected) {
    final out = List<String?>.filled(expected, null);
    final pattern = RegExp(r'^\s*(?:\[(\d+)\]|(\d+)\s*[.、:：)）])\s*(.+)$');
    var hits = 0;
    for ( final rawLine in reply.split('\n')) {
      final m = pattern.firstMatch(rawLine.trim());
      if (m == null) continue;
      final idx = int.tryParse(m.group(1) ?? m.group(2) ?? '');
      if (idx == null || idx < 1 || idx > expected) continue;
      final text = m.group(3)!.trim();
      if (text.isEmpty) continue;
      out[idx - 1] = text;
      hits++;
    }
    if (hits == 0) return List<String?>.filled(expected, null);
    return out;
  }

  /// 新定版 cue 到达时由会话层调用：记最老待译时刻并起轮询。
  void notifyCueFinalized() {
    if (_disposed || !configured) return;
    _oldestPendingAt ??= DateTime.now();
    _timer ??= Timer.periodic(
      const Duration(seconds: 1),
      (_) => unawaited(_maybeFlush()),
    );
    unawaited(_maybeFlush());
  }

  Future<void> _maybeFlush() async {
    if (_disposed || _flushing) return;
    final pending = segmenter.untranslatedIndexes;
    if (pending.isEmpty) {
      _oldestPendingAt = null;
      return;
    }
    final cues = segmenter.finalized;
    var chars = 0;
    for (final i in pending) {
      chars += cues[i].original.length;
    }
    final wait = _oldestPendingAt == null
        ? Duration.zero
        : DateTime.now().difference(_oldestPendingAt!);
    final lastFail = _lastFailAt;
    if (lastFail != null &&
        DateTime.now().difference(lastFail) < failCooldown) {
      return;
    }
    if (!shouldFlush(
      pendingCount: pending.length,
      pendingChars: chars,
      oldestWait: wait,
    )) {
      return;
    }
    await _flush(pending.take(batchMaxCues).toList());
  }

  Future<void> _flush(List<int> indexes) async {
    _flushing = true;
    try {
      final cues = segmenter.finalized;
      final originals = [
        for (final i in indexes)
          if (i < cues.length) cues[i].original,
      ];
      if (originals.length != indexes.length) return; // 表已变，弃批
      final reply = await _clientFactory().completeOnce(
        buildBatchPrompt(originals),
        systemPrompt: '你是字幕翻译引擎。',
        timeout: const Duration(seconds: 45),
      );
      final parsed = parseBatchReply(reply, originals.length);
      if (parsed.every((t) => t == null)) {
        _lastFailAt = DateTime.now();
        return;
      }
      var landed = false;
      for (var j = 0; j < indexes.length; j++) {
        final t = parsed[j];
        if (t == null) continue;
        segmenter.applyTranslation(indexes[j], t);
        landed = true;
      }
      if (landed) onTranslationsLanded?.call();
      // 批里没译全的（解析缺位）不算失败：留待下一轮攒批重试，
      // 但把最老时刻顺延防紧循环。
      if (parsed.any((t) => t == null)) {
        _oldestPendingAt = DateTime.now();
      } else {
        _oldestPendingAt = null;
      }
    } catch (_) {
      // 接口失败整批不回填：显示回退原文，冷却后自动重试。
      _lastFailAt = DateTime.now();
    } finally {
      _flushing = false;
    }
  }

  /// 立即冲刷（点播预生成收尾用：不等攒批条件，循环发到清空或
  /// 失败为止；失败返回 false 让调用方知道有未译段）。
  Future<bool> flushAll() async {
    if (!configured) return false;
    var guard = 0;
    while (guard++ < 512) {
      final pending = segmenter.untranslatedIndexes;
      if (pending.isEmpty) return true;
      final before = pending.length;
      final failBefore = _lastFailAt;
      await _flush(pending.take(batchMaxCues).toList());
      if (_lastFailAt != failBefore) return false; // 本轮新失败
      if (segmenter.untranslatedIndexes.length >= before) return false;
    }
    return segmenter.untranslatedIndexes.isEmpty;
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
  }
}
