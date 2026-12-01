import 'dart:async' show Timer, unawaited;

import 'package:ds_player/services/log/audit_log.dart';
import 'package:ds_player/services/security/risk_check_report.dart';
import 'package:ds_player/services/security/risk_rule.dart';
import 'package:ds_player/services/security/risk_rule_store.dart';
import 'package:ds_player/services/security/risk_scan_runner.dart';
import 'package:ds_player/services/security/risk_scan_service.dart';
import 'package:ds_player/services/site/site_service.dart' show SiteController;
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';

/// 风险检测模式控制器（docs/security/SOURCE-RISK-CHECK-DESIGN.md）：
/// 枚举本地脚本源 → Isolate.run 静态审计（纯 CPU，并发 4）→ 统计/筛选/
/// 批量禁用。报告持久化 setting box riskCheckReport。
class RiskCheckController extends GetxController {
  static RiskCheckController get to => Get.find();

  /// 并发 worker 数（纯 CPU 正则扫描；Isolate 池按需创建）
  static const concurrency = 4;

  // ── 运行态 ──
  final isScanning = false.obs;

  /// 准备阶段（枚举目标/读规则包）：按钮置「准备中」并禁用。
  /// 2026-10-18 iQOO12Pro 实锤——准备阶段（数百源 × 平台通道）要几百 ms
  /// 到数秒，期间 isScanning 还是 false，用户以为没反应会连点；连点会并发
  /// 起多轮扫描 → isolate 数量爆炸 → OOM 闪退。
  final preparing = false.obs;
  final stopping = false.obs;
  final done = 0.obs;
  final total = 0.obs;
  final elapsedSec = 0.obs;
  int _startedAt = 0;
  Timer? _tick;
  Timer? _watchdog;
  bool _cancelled = false;

  /// 启动/扫描在途（防重入的第二道闸：preparing 与 isScanning 之间的空窗）
  bool _busy = false;

  final results = <RiskRow>[].obs;
  final lastReport = Rxn<RiskCheckReport>();

  // ── 规则包 ──
  final pack = Rxn<RiskRulePack>();
  final packIsCustom = false.obs;

  /// 规则包加载失败（区分「加载中」与「加载不出来」：原实现两者都显示
  /// 「规则包加载中…」且按钮永久禁用，用户只会看到「点了没反应」）
  final packLoadFailed = false.obs;

  // ── 结果消费 ──
  final filter = 'all'.obs; // all/safe/warn/block/skipped
  final query = ''.obs;

  @override
  void onInit() {
    super.onInit();
    lastReport.value = RiskCheckReport.load();
    unawaited(_loadPack());
    // automation 通道（风险模式开始/停止）
    UiActions.bindScope('siterisk', {
      'siterisk.start': start,
      'siterisk.stop': stop,
    });
  }

  @override
  void onClose() {
    UiActions.unbindOwner('siterisk');
    _cancel();
    super.onClose();
  }

  Future<void> _loadPack() async {
    packIsCustom.value = await RiskRuleStore.usingCustom();
    pack.value = await RiskRuleStore.load();
    packLoadFailed.value = pack.value == null;
    if (pack.value == null) {
      debugPrint('[risk-check] 规则包加载失败（assets 或用户包不可用）');
    }
  }

  /// 规则包导入/恢复后刷新（UI 调用）
  Future<void> reloadPack() => _loadPack();

  // ============ 调度 ============

  /// 启动风险检测。
  ///
  /// 2026-10-18 iQOO12Pro 反馈「点开始没反应，连点就闪退」的三层修复：
  /// 1. **准备阶段可见**：枚举目标/读规则包期间置 [preparing]（按钮显示
  ///    「准备中…」并禁用），不再出现「点了毫无反应」；
  /// 2. **防重入**：[_busy] 覆盖准备+扫描全程（原实现只有 isScanning
  ///    一道闸，准备阶段是空的——连点会并发起多轮）；
  /// 3. **单 isolate 流水线**：原实现每个源 `Isolate.run` 一次（数百源 =
  ///    数百 isolate 反复创建 + 每次在 isolate 内重新 parse 116 条正则）
  ///    → 低内存/高核数机型上连点即 OOM。改为**一个常驻 isolate** 顺序
  ///    扫完全部目标（规则包只 parse 一次），结果逐条回流。
  Future<void> start() async {
    if (_busy || isScanning.value) {
      SmartDialog.showToast('风险检测进行中，请先停止');
      return;
    }
    _busy = true;
    preparing.value = true;
    try {
      await _startInner();
    } catch (e, st) {
      // 兜底：任何未预期异常都要复位 UI，绝不让扫描态卡死（卡死=用户
      // 只能连点，进一步放大问题）
      debugPrint('[risk-check] start failed: $e\n$st');
      SmartDialog.showToast('风险检测启动失败：$e');
    } finally {
      preparing.value = false;
      _busy = false;
      isScanning.value = false;
      stopping.value = false;
      _tick?.cancel();
      _watchdog?.cancel();
    }
  }

  Future<void> _startInner() async {
    // 规则包：之前加载失败则这里再试一次（用户可能刚恢复了内置规则）
    final p = pack.value ?? await RiskRuleStore.load();
    if (p == null) {
      packLoadFailed.value = true;
      SmartDialog.showToast('规则包不可用，请恢复内置规则');
      return;
    }
    pack.value = p;
    packLoadFailed.value = false;
    final targets = await RiskScanService.collectTargets();
    if (targets.isEmpty) {
      SmartDialog.showToast('没有可检测的本地脚本源');
      return;
    }
    // isolate 消费规则原始 JSON（RegExp 不可跨 isolate 发送）
    final rulesJson = await _rulesJsonOf();
    if (rulesJson == null) {
      SmartDialog.showToast('规则包读取失败');
      return;
    }
    results.clear();
    isScanning.value = true;
    stopping.value = false;
    _cancelled = false;
    done.value = 0;
    total.value = targets.length;
    _startedAt = DateTime.now().millisecondsSinceEpoch;
    elapsedSec.value = 0;
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      elapsedSec.value =
          (DateTime.now().millisecondsSinceEpoch - _startedAt) ~/ 1000;
    });
    // 看门狗：极端情况下（isolate 无响应/单文件超大）不让用户无限等
    _watchdog?.cancel();
    _watchdog = Timer(const Duration(minutes: 10), () {
      if (isScanning.value) {
        debugPrint('[risk-check] watchdog timeout，强制收尾');
        _cancelled = true;
      }
    });

    final delivered = <RiskRow>[];
    // 单 isolate 流水线（RiskScanRunner，与托管页桥共用同一实现）：
    // 目录/路径在宿主侧已解析成纯字符串，isolate 只做「读文件 + 正则扫」
    await for (final out in RiskScanRunner.run(
      paths: [for (final t in targets) t.path ?? ''],
      langs: [for (final t in targets) t.lang],
      rulesJson: rulesJson,
    )) {
      if (_cancelled) break;
      final t = targets[out.index];
      final row = RiskRow(
        siteKey: t.siteKey,
        siteName: t.label,
        lang: t.lang,
        path: t.path,
        verdict: out.row.verdict,
        score: out.row.score,
        findings: out.row.findings,
        urls: out.row.urls,
        skippedReason: out.row.skippedReason,
        checkedAt: DateTime.now().millisecondsSinceEpoch,
      );
      delivered.add(row);
      results.add(row);
      done.value = delivered.length;
    }
    _tick?.cancel();
    _watchdog?.cancel();
    if (_cancelled && delivered.isEmpty) return;
    final report = RiskCheckReport(
      checkedAt: DateTime.now().millisecondsSinceEpoch,
      packVersion: pack.value?.version ?? p.version,
      results: delivered,
    )..save();
    lastReport.value = report;
    debugPrint(
      '[risk-check] done ${delivered.length}/${targets.length}: '
      'safe=${delivered.where((r) => r.verdict == 'safe').length} '
      'warn=${delivered.where((r) => r.verdict == 'warn').length} '
      'block=${delivered.where((r) => r.verdict == 'block').length} '
      'skipped=${delivered.where((r) => r.verdict == 'skipped').length}',
    );
    if (_cancelled) SmartDialog.showToast('已停止（保留已完成 ${delivered.length} 项）');
  }

  void stop() {
    if (!isScanning.value && !preparing.value) return;
    stopping.value = true;
    _cancel();
  }

  void _cancel() {
    _cancelled = true;
    _tick?.cancel();
    _watchdog?.cancel();
    // 终止在跑的 isolate 流水线（否则它会把剩余源白白扫完）
    unawaited(RiskScanRunner.stopAll());
  }

  static Future<String?> _rulesJsonOf() async {
    // 用户包优先原文；否则读 assets（rootBundle 在 isolate 外读）
    try {
      final custom = await RiskRuleStore.customRawJson();
      if (custom != null) return custom;
      return await RiskRuleStore.builtinRawJson();
    } catch (e) {
      debugPrint('[risk-check] rules json load failed: $e');
      return null;
    }
  }


  // ============ 统计与列表 ============

  int countOf(String verdict) {
    final src =
        results.isNotEmpty ? results : (lastReport.value?.results ?? const []);
    if (verdict == 'all') return src.length;
    return src.where((r) => r.verdict == verdict).length;
  }

  List<RiskRow> get displayList {
    final src =
        results.isNotEmpty ? results : (lastReport.value?.results ?? const []);
    var out = src.toList();
    final f = filter.value;
    if (f != 'all') out = out.where((r) => r.verdict == f).toList();
    final q = query.value.trim().toLowerCase();
    if (q.isNotEmpty) {
      out = out
          .where((r) =>
              r.siteName.toLowerCase().contains(q) ||
              r.lang.contains(q) ||
              (r.findings?.any((x) => (x['rule']?.toString() ?? '')
                      .toLowerCase()
                      .contains(q)) ??
                  false))
          .toList();
    }
    return out;
  }

  // ============ 批量禁用（复用现有禁用链） ============

  Future<void> bulkDisable(List<String> keys) async {
    if (keys.isEmpty) return;
    SiteController.to.disableSites(keys);
    Audit.log('site.disable', after: {'count': '${keys.length}', 'from': 'risk'});
    SmartDialog.showToast('已禁用 ${keys.length} 个源');
  }

  void clearReport() {
    RiskCheckReport.clear();
    lastReport.value = null;
    results.clear();
    SmartDialog.showToast('已清除风险检测报告');
  }
}
