import 'dart:convert' show utf8;
import 'dart:io' show HttpClient;

import 'package:ds_player/utils/json_utils.dart';

import 'hiker_store.dart';
import 'hiker_token.dart';

/// 海阔口令导入服务（多源合映海阔对齐批·件2）：口令文本 → 云短码
/// 先联网取回 → 解码规则 → HikerStore 口令落账（同名原位
/// 替换）。单条与批量共用同一条链：批量只是把成段文本按
/// [HikerTokenScan] 切段后逐条走单条链，逐条成败分开记账、
/// 最后给中文汇总（成功逐条列名、失败列名＋原因）。

/// 一条口令的导入结果（一条口令可含多条规则，标题全量收）。
class HikerTokenImportOutcome {
  const HikerTokenImportOutcome({
    required this.titles,
    required this.replaced,
    required this.moduleNameConflict,
  });

  final List<String> titles;

  /// 是否原位替换了同名旧规则（给用户一句中文提示的依据）。
  final bool replaced;

  /// 账内另有同名模块规则未动（回执附注）。
  final bool moduleNameConflict;

  String get titleLabel => titles.join('、');
}

/// 批量导入里一条失败的记录。
class HikerTokenFailure {
  const HikerTokenFailure({required this.label, required this.reason});

  /// 失败条目的名字（解不出规则名时用口令前半截）。
  final String label;

  /// 失败原因（中文）。
  final String reason;
}

/// 批量导入汇总。
class HikerTokenBatchOutcome {
  const HikerTokenBatchOutcome({
    required this.successes,
    required this.failures,
  });

  final List<HikerTokenImportOutcome> successes;
  final List<HikerTokenFailure> failures;

  bool get isSingle => successes.length + failures.length == 1;
}

abstract final class HikerTokenImport {
  /// 导入一条口令段：含云短码时先联网取回标准口令再解码。
  static Future<HikerTokenImportOutcome> importOne(String segmentText) async {
    var text = segmentText;
    final apiUrl = HikerToken.cloudApiUrl(text); // 未知云在此抛中文原因
    if (apiUrl != null) {
      text = await _fetchCloud(apiUrl);
    }
    final maps = HikerToken.decodeTokenToRuleMaps(text);
    if (maps.isEmpty) {
      throw const HikerTokenException('没认出这是海阔口令，请确认复制完整');
    }
    var replaced = false;
    var conflict = false;
    final titles = <String>[];
    for (final map in maps) {
      final result = await HikerStore.instance.installImportedRule(
        JsonUtils.encode(map),
      );
      titles.add(result.row.title);
      replaced = replaced || result.replacedSameTitle;
      conflict = conflict || result.moduleNameConflict;
    }
    return HikerTokenImportOutcome(
      titles: titles,
      replaced: replaced,
      moduleNameConflict: conflict,
    );
  }

  /// 逐条导入多段口令（逐条走同名替换，成败分开记账）。
  static Future<HikerTokenBatchOutcome> importSegments(
    List<String> segments,
  ) async {
    final successes = <HikerTokenImportOutcome>[];
    final failures = <HikerTokenFailure>[];
    for (final segment in segments) {
      try {
        successes.add(await importOne(segment));
      } on HikerTokenException catch (e) {
        failures.add(
          HikerTokenFailure(label: labelForSegment(segment), reason: e.message),
        );
      } on StateError catch (e) {
        failures.add(
          HikerTokenFailure(label: labelForSegment(segment), reason: e.message),
        );
      } catch (_) {
        failures.add(
          HikerTokenFailure(
            label: labelForSegment(segment),
            reason: '导入失败，请稍后重试',
          ),
        );
      }
    }
    return HikerTokenBatchOutcome(successes: successes, failures: failures);
  }

  /// 成段文本批量导入：扫描切段后逐条导入；扫不出段时把
  /// 整段当一条试（整段 JSON 等形态）。
  static Future<HikerTokenBatchOutcome> importBatchText(String text) {
    final segments = [
      for (final c in HikerTokenScan.extract(text)) c.text,
    ];
    if (segments.isEmpty) return importSegments([text]);
    return importSegments(segments);
  }

  /// 失败条目的展示名：离线能解出规则名就用规则名（云短码
  /// 离线解不出，回落口令前半截预览）。
  static String labelForSegment(String segment) {
    try {
      final maps = HikerToken.decodeTokenToRuleMaps(segment);
      final names = [
        for (final m in maps) m['title']?.toString() ?? '',
      ].where((e) => e.isNotEmpty).toList();
      if (names.isNotEmpty) return names.join('、');
    } catch (_) {
      // 解不出名字就走预览
    }
    final trimmed = segment.trim();
    final runes = trimmed.runes.toList();
    if (runes.length <= 24) return trimmed;
    return '${String.fromCharCodes(runes.take(24))}…';
  }

  /// 云剪贴板取回（30s 超时，与市场拉取同级的裸 HTTP 路；
  /// 失败一律中文原因，不露技术原文）。
  static Future<String> _fetchCloud(String apiUrl) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client
          .getUrl(Uri.parse(apiUrl))
          .timeout(const Duration(seconds: 30));
      final resp = await req.close().timeout(const Duration(seconds: 30));
      final body = await resp
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 30));
      if (resp.statusCode != 200) {
        throw HikerTokenException(
          '云剪贴板取回失败（HTTP ${resp.statusCode}），请稍后重试',
        );
      }
      return HikerToken.parseCloudApiResponse(body);
    } on HikerTokenException {
      rethrow;
    } catch (_) {
      throw const HikerTokenException('云剪贴板取回失败，请检查网络后重试');
    } finally {
      client.close();
    }
  }
}
