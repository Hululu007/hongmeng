import 'dart:async';
import 'dart:isolate';

import 'package:ds_player/services/security/risk_detector.dart';
import 'package:ds_player/services/security/risk_rule.dart';
import 'package:ds_player/services/security/risk_rule_store.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;

/// 风险扫描的**单 isolate 流水线**（纯 CPU：读文件 + 正则扫）。
///
/// 为什么是单 isolate 而不是每源一个 `Isolate.run`：后者在数百源时会反复
/// 建 isolate 且每次重新 parse 全部正则（iQOO12Pro 连点 OOM 实锤）。这里
/// **只起一个** isolate，规则包 parse 一次，按序扫完，逐条回流。
///
/// 隔离纪律：只跨 isolate 传 String/List&lt;String&gt;（RegExp 与 T4Site 不可发送），
/// 结果回传为纯 JSON 可序列化 Map。
abstract final class RiskScanRunner {
  RiskScanRunner._();

  /// 单条结果（纯数据）
  static Stream<({int index, RiskScanRow row})> run({
    required List<String> paths,
    required List<String> langs,
    required String rulesJson,
  }) {
    late StreamController<({int index, RiskScanRow row})> ctrl;
    Isolate? iso;
    ReceivePort? recv;
    SendPort? cancelPort;

    Future<void> stop() async {
      cancelPort?.send(true);
      recv?.close();
      iso?.kill(priority: Isolate.immediate);
    }

    ctrl = StreamController<({int index, RiskScanRow row})>(
      onListen: () async {
        final rp = ReceivePort();
        recv = rp;
        final ready = Completer<SendPort>();
        final done = Completer<void>();
        rp.listen((msg) {
          if (msg is SendPort) {
            ready.complete(msg);
            return;
          }
          if (msg is Map && msg['index'] is int) {
            ctrl.add((index: msg['index'] as int, row: RiskScanRow._of(msg)));
            return;
          }
          if (msg == 'done') {
            if (!done.isCompleted) done.complete();
            return;
          }
          if (msg is Map && msg['error'] != null) {
            debugPrint('[risk-runner] isolate error: ${msg['error']}');
            if (!done.isCompleted) done.complete();
          }
        });
        try {
          iso = await Isolate.spawn<Map<String, Object?>>(
            _pipeline,
            <String, Object?>{
              'send': rp.sendPort,
              'paths': paths,
              'langs': langs,
              'rules': rulesJson,
            },
          );
          cancelPort = await ready.future.timeout(
            const Duration(seconds: 30),
            onTimeout: () => rp.sendPort,
          );
          // 握手超时（isolate 起不来）：放弃本轮，避免 UI 卡在扫描态
          if (!ready.isCompleted) {
            debugPrint('[risk-runner] isolate 握手超时，放弃本轮');
            return;
          }
          await done.future;
        } catch (e, st) {
          debugPrint('[risk-runner] pipeline failed: $e\n$st');
        } finally {
          rp.close();
          iso?.kill(priority: Isolate.immediate);
          if (!ctrl.isClosed) await ctrl.close();
        }
      },
      onCancel: stop,
    );
    _stoppers.add(stop);
    ctrl.done.whenComplete(() => _stoppers.remove(stop));
    return ctrl.stream;
  }

  /// 当前在跑的流水线停止句柄（宿主点停止时统一触发）
  static final _stoppers = <Future<void> Function()>{};

  static Future<void> stopAll() async {
    for (final s in _stoppers.toList()) {
      await s();
    }
  }

  /// isolate 入口（顶层 static，入参仅 String/List）
  static void _pipeline(Map<String, Object?> msg) {
    final send = msg['send'] as SendPort;
    final paths = (msg['paths'] as List).cast<String>();
    final langs = (msg['langs'] as List).cast<String>();
    final rulesJson = msg['rules'] as String;
    final cancel = ReceivePort();
    var cancelled = false;
    cancel.listen((v) {
      if (v == true) cancelled = true;
    });
    send.send(cancel.sendPort);
    RiskRulePack? pack;
    try {
      pack = RiskRulePack.parse(
        JsonUtils.parseMap(rulesJson) ?? const {},
        builtin: false,
      );
    } catch (e) {
      send.send({'error': '规则包解析失败: $e'});
      cancel.close();
      return;
    }
    for (var i = 0; i < paths.length; i++) {
      if (cancelled) break;
      final row = pack == null
          ? const RiskScanRow(
              verdict: 'skipped',
              score: 0,
              findings: [],
              urls: [],
              skippedReason: '规则包解析失败',
            )
          : _scanOne(paths[i], langs[i], pack);
      send.send({
        'index': i,
        'verdict': row.verdict,
        'score': row.score,
        'findings': row.findings,
        'urls': row.urls,
        'skipped': row.skippedReason,
      });
    }
    send.send('done');
    cancel.close();
  }

  /// 单目标扫描（isolate 内：同步读文件 + 纯函数匹配）
  @visibleForTesting
  static RiskScanRow scanOne(String path, String lang, RiskRulePack pack) =>
      _scanOne(path, lang, pack);

  static RiskScanRow _scanOne(String path, String lang, RiskRulePack pack) {
    if (path.isEmpty) {
      return const RiskScanRow(
        verdict: 'skipped',
        score: 0,
        findings: [],
        urls: [],
        skippedReason: '无本地源码文件',
      );
    }
    try {
      final code = RiskRuleStore.readSourceText(path);
      final r = RiskDetector.detect(code, lang, pack);
      return RiskScanRow(
        verdict: r.verdict.name == 'block'
            ? 'block'
            : r.verdict.name == 'warn'
                ? 'warn'
                : 'safe',
        score: r.score,
        findings: [for (final f in r.findings) f.toJson()],
        urls: r.urls,
        skippedReason: null,
      );
    } on FormatException {
      return const RiskScanRow(
        verdict: 'skipped',
        score: 0,
        findings: [],
        urls: [],
        skippedReason: '二进制源不支持静态扫描',
      );
    } catch (_) {
      return const RiskScanRow(
        verdict: 'skipped',
        score: 0,
        findings: [],
        urls: [],
        skippedReason: '读取失败',
      );
    }
  }
}

/// 单目标扫描结果（纯数据，可跨 isolate 传输）
class RiskScanRow {
  const RiskScanRow({
    required this.verdict,
    required this.score,
    required this.findings,
    required this.urls,
    required this.skippedReason,
  });

  final String verdict; // safe/warn/block/skipped
  final int score;
  final List<Map<String, dynamic>> findings;
  final List<String> urls;
  final String? skippedReason;

  static RiskScanRow _of(Map msg) => RiskScanRow(
        verdict: msg['verdict']?.toString() ?? 'skipped',
        score: (msg['score'] as num?)?.toInt() ?? 0,
        findings: [
          for (final f in (msg['findings'] as List? ?? const []))
            if (f is Map) Map<String, dynamic>.from(f),
        ],
        urls: [for (final u in (msg['urls'] as List? ?? const [])) '$u'],
        skippedReason: msg['skipped']?.toString(),
      );
}
