import 'dart:async' show Timer, unawaited;

import 'package:collection/collection.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/common/widgets/confirm.dart';
import 'package:ds_player/services/log/audit_log.dart';
import 'package:ds_player/services/site/site_check_history.dart';
import 'package:ds_player/services/site/site_checker.dart';
import 'package:ds_player/services/site/site_health_store.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/site_trash.dart' show SiteTrash;
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';

/// 批量源检测页控制器（SOURCE-CHECK-DESIGN §四）：
/// 配置（范围/模式/参数）+ 调度编排（SiteChecker.run）+ 统计/筛选 +
/// 多选批量（禁用/启用/软删进回收站）。结果持久化走 SiteCheckReport
///（setting box），重进页面回看上次报告。
class SourceCheckController extends GetxController {
  static SourceCheckController get to => Get.find();

  // ── 配置（§4.2-2，默认全量 + 全部 + 爱）──
  final scope = SiteCheckScope.all.obs;
  final mode = SiteCheckMode.full.obs;
  final concurrency = 16.obs;
  final stepTimeoutSec = 10.obs;
  final keyword = '爱'.obs;
  final playCheck = false.obs;
  final slowMs = 8000.obs;

  /// 列表搜索词（名称/地址，§4.2-2b：单源定位 → 行内「重测」）
  final query = ''.obs;

  // ── 运行态 ──
  final isChecking = false.obs;

  /// 停止收尾中（点了停止 / 退出页面自动停）：等在途步收尾的过渡态，
  /// UI 显示「正在停止…」。run 收尾（含 finally）时复位
  final stopping = false.obs;
  final done = 0.obs;
  final total = 0.obs;
  final elapsedSec = 0.obs;
  final startedAt = 0.obs;
  Timer? _tick;

  /// 本轮逐源结果（按完成顺序 append；项级 Obx 局部重建防整页洪流 §六-8）
  final results = <SiteCheckResult>[].obs;

  /// 待测源 key 集合（本轮范围）与其运行态（pending/checking）
  final pendingKeys = <String>[].obs;

  /// 上次报告（重进回看；新报告完成时覆盖）
  final lastReport = Rxn<SiteCheckReport>();

  // ── 结果消费 ──
  /// 列表筛选（统计卡点击）：all/healthy/partial/dead/not_supported
  final filter = 'all'.obs;

  // ── 多选（§4.2-6）──
  final multiselect = false.obs;
  final selected = <String>{}.obs;

  @override
  void onInit() {
    super.onInit();
    lastReport.value = SiteCheckReport.load();
    // 记忆上次参数（Pref 持久化；无记忆用默认）
    scope.value = _scopeOf(Pref.siteCheckScope);
    mode.value = Pref.siteCheckMode == 'quick'
        ? SiteCheckMode.quick
        : SiteCheckMode.full;
    concurrency.value = Pref.siteCheckConcurrency.clamp(1, 32);
    stepTimeoutSec.value = Pref.siteCheckTimeout.clamp(3, 30);
    final kw = Pref.siteCheckKeyword.trim();
    if (kw.isNotEmpty) keyword.value = kw;
    playCheck.value = Pref.siteCheckPlayCheck;
  }

  @override
  void onClose() {
    _tick?.cancel();
    // 用户拍板（2026-10-08）：退出页面 = 放弃本轮，自动停止后台任务。
    // 不停的话引擎静态 _checking 随旧轮存活，重进页面「开始」被守卫
    // 静默弹回（点不动，重启才恢复）——退出即停，重进立即可用
    SiteChecker.stop();
    super.onClose();
  }

  static SiteCheckScope _scopeOf(String? s) =>
      SiteCheckScope.values.firstWhereOrNull((e) => e.name == s) ??
      SiteCheckScope.all;

  SiteCheckOptions buildOptions() => SiteCheckOptions(
        scope: scope.value,
        mode: mode.value,
        concurrency: concurrency.value,
        stepTimeoutSec: stepTimeoutSec.value,
        keyword: keyword.value.trim().isEmpty ? '爱' : keyword.value.trim(),
        playCheck: playCheck.value,
        slowMs: slowMs.value,
      );

  /// 当前范围下的待测源（检测与启停正交：不过滤 disabled，§五-9）
  List<T4Site> get scopeSites => SiteController.to.sites
      .where((s) => scopeMatches(s, scope.value))
      .toList();

  // ============ 统计五卡（§4.2-3） ============

  Map<String, SiteCheckResult> get resultMap => {
        for (final r in results) r.siteKey: r,
      };

  /// 本轮 + 上次报告的合并表（本轮结果优先 = 重测覆盖语义，其余回落上次
  /// 报告）。**列表与统计卡必须共用这一份**：此前统计卡用「本轮非空就只用
  /// 本轮」，单源重测后整块统计从 346/0/62 塌成 1/0/0（2026-10-16 实锤）。
  List<SiteCheckResult> get _mergedResults {
    final last = lastReport.value?.results ?? const <SiteCheckResult>[];
    final run = resultMap;
    return [
      ...results,
      ...last.where((r) => !run.containsKey(r.siteKey)),
    ];
  }

  int countOf(String verdict) {
    // 统计口径与列表一致（scope 过滤；不受 verdict 筛选与搜索词影响，
    // 2026-10-06 修订：完成态切范围 chips 统计卡随之对齐）
    return _scopeFilterResults(_mergedResults)
        .where((r) => r.verdict == verdict)
        .length;
  }

  /// 报告结果按当前范围过滤。已删源的行隐藏（R4：回收站恢复后自动重新
  /// 对上——§147 报告数据不动，仅展示层排除；统计卡与列表同口径）：
  /// 「全部」范围直接按存在性过滤；其余范围存在性 + scope 双重过滤
  Iterable<SiteCheckResult> _scopeFilterResults(
      Iterable<SiteCheckResult> src) sync* {
    final site = SiteController.to;
    if (scope.value == SiteCheckScope.all) {
      yield* src.where((r) => site.byKey(r.siteKey) != null);
      return;
    }
    for (final r in src) {
      final s = site.byKey(r.siteKey);
      if (s == null || scopeMatches(s, scope.value)) yield r;
    }
  }

  /// 被隐藏的已删源结果条数（列表顶部「N 条已删除源的结果已隐藏」提示）
  int get hiddenDeletedCount {
    if (isChecking.value) return 0;
    final last = lastReport.value?.results ?? const <SiteCheckResult>[];
    final run = resultMap;
    final site = SiteController.to;
    return [
      ...results,
      ...last.where((r) => !run.containsKey(r.siteKey)),
    ].where((r) => site.byKey(r.siteKey) == null).length;
  }

  int get scopeCount => isChecking.value ? total.value : scopeSites.length;

  // ============ 调度（§2.3） ============

  /// 开始检测（检测中重入 = 提示不叠加，设计裁决「实现取提示更简」）。
  /// 双守卫：controller 态（重进即重置）+ 引擎静态态（随旧轮存活，
  /// 退出页面未停干净时仍真）——只看前者会放行被引擎秒拒的空转
  Future<void> start() async {
    if (isChecking.value || SiteChecker.isChecking) {
      SmartDialog.showToast(
          SiteChecker.isChecking ? '上一轮检测仍在收尾，请稍候' : '已有检测在进行，请先停止');
      return;
    }
    final sites = scopeSites;
    if (sites.isEmpty) {
      SmartDialog.showToast('当前范围没有源');
      return;
    }
    final opt = buildOptions();
    _persistPrefs();
    results.clear();
    pendingKeys.assignAll(sites.map((s) => s.key));
    isChecking.value = true;
    stopping.value = false;
    done.value = 0;
    total.value = sites.length;
    startedAt.value = DateTime.now().millisecondsSinceEpoch;
    elapsedSec.value = 0;
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      // 差值是毫秒——归一到秒存（首版把 ms 差直接当秒显示，真机实锤 12001s）
      elapsedSec.value =
          (DateTime.now().millisecondsSinceEpoch - startedAt.value) ~/ 1000;
    });
    List<SiteCheckResult>? delivered;
    try {
      delivered = await SiteChecker.run(
        sites: sites,
        options: opt,
        onResult: (r) {
          results.add(r);
          pendingKeys.remove(r.siteKey);
        },
        onProgress: (d, t) {
          done.value = d;
          total.value = t;
        },
      );
    } finally {
      _tick?.cancel();
      isChecking.value = false;
      stopping.value = false;
      pendingKeys.clear();
    }
    if (delivered == null) {
      // 双守卫之间的竞态窗口被并行轮占位：不清上次报告、不落空报告
      SmartDialog.showToast('上一轮检测仍在收尾，请稍后再试');
      return;
    }
    // 报告整表持久化（已完成部分；停止亦保留）
    final report = SiteCheckReport(
      checkedAt: DateTime.now().millisecondsSinceEpoch,
      options: opt,
      results: delivered,
    )
      ..save();
    SiteCheckHistory.appendAll(report.results);
    // 检测结论折进站点健康账（AI 一键修复的检出面之一）
    SiteHealthStore.instance.foldCheckReport(report);
    lastReport.value = report;
    unawaited(_loadTrashCount());
  }

  /// 停止检测：引擎侧协作式 + 步间折返（等待 ≤ 当前 1 步超时），
  /// 已完成结果保留。[stopping] 驱动「正在停止…」反馈
  void stop() {
    if (!isChecking.value) return;
    stopping.value = true;
    SiteChecker.stop();
  }

  void _persistPrefs() {
    Pref.siteCheckScope = scope.value.name;
    Pref.siteCheckMode = mode.value.name;
    Pref.siteCheckConcurrency = concurrency.value;
    Pref.siteCheckTimeout = stepTimeoutSec.value;
    Pref.siteCheckKeyword = keyword.value.trim();
    Pref.siteCheckPlayCheck = playCheck.value;
  }

  // ============ 列表合成（检测中 = 全量范围含 pending；完成后 = 报告结果）============

  /// 列表行模型：结果 + 运行态合并（两态都叠加搜索词过滤）
  List<SiteCheckResult> get displayList {
    if (isChecking.value) {
      final map = resultMap;
      final list = <SiteCheckResult>[];
      for (final s in scopeSites) {
        final r = map[s.key];
        list.add(r ??
            SiteCheckResult(
              siteKey: s.key,
              siteName: s.name,
              siteType: typeBadgeOf(s),
              verdict: SiteVerdict.pending,
              okSteps: 0,
              totalSteps: 0,
              costMs: 0,
              steps: const [],
              checkedAt: 0,
            ));
      }
      return _applyFilter(list);
    }
    // 本轮结果优先（重测覆盖），其余回落上次报告；scope 过滤与统计卡
    // 同口径（2026-10-06 修订：切范围后列表跟随，不再显示范围外旧报告）
    return _applyFilter(_scopeFilterResults(_mergedResults).toList());
  }

  List<SiteCheckResult> _applyFilter(List<SiteCheckResult> list) {
    var out = list;
    final f = filter.value;
    if (f != 'all') {
      out = out.where((r) => r.verdict == f).toList();
    }
    // 搜索词（名称/api/类型徽标，本地过滤零请求）叠加在筛选之后——
    // 统计卡计数不受搜索影响（保持全量口径），仅收窄列表
    final q = query.value.trim().toLowerCase();
    if (q.isNotEmpty) {
      out = out
          .where((r) =>
              r.siteName.toLowerCase().contains(q) ||
              r.siteKey.toLowerCase().contains(q) ||
              r.siteType.toLowerCase().contains(q))
          .toList();
    }
    return out;
  }

  // ============ 多选与批量（§4.2-6 / §4.3） ============

  void toggleSelect(String key) {
    selected.contains(key) ? selected.remove(key) : selected.add(key);
    if (selected.isEmpty) multiselect.value = false;
  }

  void enterMultiselect(String key) {
    multiselect.value = true;
    selected.add(key);
  }

  void exitMultiselect() {
    multiselect.value = false;
    selected.clear();
  }

  /// 全选当前筛选下的失效源（主推动线 §4.3）
  void selectAllDead() {
    multiselect.value = true;
    selected.addAll(displayList
        .where((r) => r.verdict == SiteVerdict.dead)
        .map((r) => r.siteKey));
  }

  /// 全选当前筛选 + 搜索后的可见列表（2026-10-06 修订：批量操作补全）
  void selectAllVisible() {
    multiselect.value = true;
    selected.addAll(displayList.map((r) => r.siteKey));
  }

  /// 反选：可见列表内取补集（范围外的已选项保留不动）
  void invertSelection() {
    multiselect.value = true;
    final visible = displayList.map((r) => r.siteKey).toSet();
    for (final k in visible) {
      selected.contains(k) ? selected.remove(k) : selected.add(k);
    }
    if (selected.isEmpty) multiselect.value = false;
  }

  /// 取消全选（保留多选态，用户可继续手点；再点空处退出）
  void clearSelection() => selected.clear();

  /// 禁用所选（含禁用首页源确认弹窗 §3.2）。已删源的 key 过滤（R4 与
  /// recheckOne「源已不存在」口径统一），差额提示
  Future<void> bulkDisable(List<String> keys) async {
    if (keys.isEmpty) return;
    final site = SiteController.to;
    final alive = keys.where((k) => site.byKey(k) != null).toList();
    final missing = keys.length - alive.length;
    if (alive.isEmpty) {
      SmartDialog.showToast('源已不存在');
      exitMultiselect();
      return;
    }
    if (alive.contains(site.homeSiteKey.value)) {
      final ok = await confirmAction(Get.context!,
          content: '所选包含首页源，禁用后首页将回落到第一个可用源。确定禁用 ${alive.length} 个源？',
          confirmText: '禁用');
      if (!ok) return;
    }
    site.disableSites(alive);
    Audit.log('site.disable', after: {'count': '${alive.length}'});
    SmartDialog.showToast(
        '已禁用 ${alive.length} 个源${missing > 0 ? '，$missing 个已不在列表中，已跳过' : ''}');
    exitMultiselect();
  }

  Future<void> bulkEnable(List<String> keys) async {
    if (keys.isEmpty) return;
    final site = SiteController.to;
    final alive = keys.where((k) => site.byKey(k) != null).toList();
    if (alive.isEmpty) {
      SmartDialog.showToast('源已不存在');
      exitMultiselect();
      return;
    }
    site.enableSites(alive);
    Audit.log('site.enable', after: {'count': '${alive.length}'});
    SmartDialog.showToast('已启用 ${alive.length} 个源');
    exitMultiselect();
  }

  /// 删除所选 → 软删进回收站（D8；带检测结论随行）。已删源的 key 先过滤
  ///（R4：确认弹窗数与结果一致，差额提示）
  Future<void> bulkTrash(List<String> keys) async {
    if (keys.isEmpty) return;
    final site = SiteController.to;
    final alive = keys.where((k) => site.byKey(k) != null).toList();
    final missing = keys.length - alive.length;
    if (alive.isEmpty) {
      SmartDialog.showToast('所选源已不在列表中');
      exitMultiselect();
      return;
    }
    final ok = await confirmAction(
      Get.context!,
      content: '确定删除所选 ${alive.length} 个源？将移入回收站，30 天内可恢复。',
      confirmText: '删除',
    );
    if (!ok) return;
    final map = resultMap;
    final n = await site.trashSites(
      alive,
      from: 'check',
      verdictOf: (k) => map[k]?.verdict ?? '',
    );
    SmartDialog.showToast(
        '已删除 $n 个源（进回收站）${missing > 0 ? '，$missing 个已不在列表中，已跳过' : ''}');
    exitMultiselect();
    unawaited(_loadTrashCount());
  }

  // ============ 回收站角标（源管理页/检测页 ⋮ 消费） ============

  final trashCount = 0.obs;

  Future<void> _loadTrashCount() async {
    try {
      trashCount.value = await SiteTrash.count();
    } catch (_) {}
  }

  @override
  void onReady() {
    super.onReady();
    unawaited(_loadTrashCount());
  }

  // ============ 报告管理 ============

  void clearReport() {
    SiteCheckReport.clear();
    lastReport.value = null;
    results.clear();
    SmartDialog.showToast('已清除检测报告');
  }

  /// 单源重测（§2.4：列表 ⋮ → 重测，覆盖旧结果）
  Future<void> recheckOne(String key) async {
    final site = SiteController.to.byKey(key);
    if (site == null) {
      SmartDialog.showToast('源已不存在');
      return;
    }
    if (isChecking.value || SiteChecker.isChecking) {
      SmartDialog.showToast('检测进行中，请稍后');
      return;
    }
    SmartDialog.showLoading(msg: '重测 ${site.name}…');
    final opt = buildOptions();
    try {
      final r = await checkOne(site, opt);
      // 覆盖旧结果（本轮 + 持久报告同表）：**必须原位替换**——此前是
      // removeWhere+add，等于把该卡片挪到列表末尾，重测完用户看到它"跑出
      // 屏幕"（2026-10-16 实锤：重测的源在列表里已滚动到当前位置，重测后
      // 忽然出现在末尾，滚动位置自然对不上）
      final idx = results.indexWhere((x) => x.siteKey == key);
      if (idx >= 0) {
        results[idx] = r;
      } else {
        results.add(r);
      }
      final last = lastReport.value;
      if (last != null) {
        final list = last.results.toList();
        final li = list.indexWhere((x) => x.siteKey == key);
        if (li >= 0) {
          list[li] = r;
        } else {
          list.add(r);
        }
        final merged = SiteCheckReport(
          checkedAt: DateTime.now().millisecondsSinceEpoch,
          options: last.options,
          results: list,
        )
          ..save();
        // 历史按 (siteKey, checkedAt) 去重：合并表里只有本次重测的
        // 那条是新键，其余旧结果同键跳过，不会重复入档
        SiteCheckHistory.appendAll(merged.results);
        SiteHealthStore.instance.foldCheckReport(merged);
        lastReport.value = merged;
      }
      SmartDialog.dismiss(status: SmartStatus.loading);
      SmartDialog.showToast('${site.name}：${_verdictLabel(r.verdict)}');
    } catch (e) {
      SmartDialog.dismiss(status: SmartStatus.loading);
      SmartDialog.showToast('重测失败：$e');
      debugPrint('[source_check] recheck failed: $e');
    }
  }

  static String _verdictLabel(String v) => switch (v) {
        SiteVerdict.healthy => '可用',
        SiteVerdict.partial => '部分可用',
        SiteVerdict.dead => '失效',
        SiteVerdict.notSupported => '引擎未装',
        _ => v,
      };
}
