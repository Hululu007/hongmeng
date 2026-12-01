import 'dart:io' show File;

import 'package:ds_player/pages/source_check/risk_check_controller.dart';
import 'package:ds_player/services/security/risk_check_report.dart';
import 'package:ds_player/services/infra/path_picker.dart' show PathPicker;
import 'package:ds_player/services/security/risk_rule_store.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 风险检测模式 body（docs/security/SOURCE-RISK-CHECK-DESIGN.md §五）：
/// 配置卡（开始/停止 + 规则包版本与导入）→ 进度卡 → 统计五卡 → 搜索 →
/// 结果列表（展开三色风险明细）。与有效性模式并列（页面顶层切换）。
class RiskCheckBody extends StatelessWidget {
  const RiskCheckBody({super.key});

  RiskCheckController get c => RiskCheckController.to;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (c.isScanning.value) return _progressCard(context);
      return ListView(
        // 底部垫系统导航栏 inset（三大金刚虚拟键机型，2026-10-17 用户
        // 实锤：滑到最后 1-2 张卡片被虚拟键遮挡）
        padding: EdgeInsets.fromLTRB(
            12, 8, 12, 24 + MediaQuery.paddingOf(context).bottom),
        children: [
          _configCard(context),
          if (c.lastReport.value != null ||
              (c.results.isNotEmpty && !c.isScanning.value)) ...[
            const SizedBox(height: 8),
            _statRow(context),
            const SizedBox(height: 8),
            _searchBar(context),
            if (c.filter.value != 'all' || c.query.value.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  children: [
                    TextButton.icon(
                      onPressed: () {
                        c.filter.value = 'all';
                        c.query.value = '';
                      },
                      icon: const Icon(Icons.filter_alt_off, size: 16),
                      label: const Text('清除筛选', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 4),
            ..._buildList(),
          ],
        ],
      );
    });
  }

  // ============ 配置卡 ============

  Widget _configCard(BuildContext context) {
    final pack = c.pack.value;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.security_outlined,
                    size: 18, color: AppColors.primary),
                const SizedBox(width: 6),
                const Text('风险检测',
                    style: TextStyle(
                        fontSize: 13, fontWeight: FontWeight.bold)),
                const Spacer(),
                if (c.lastReport.value != null)
                  Text(
                    '上次：${_fmtTime(c.lastReport.value!.checkedAt)} · '
                    '${c.lastReport.value!.results.length} 源',
                    style: TextStyle(fontSize: 10, color: AppColors.text3),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '批量静态扫描本地脚本源（py/js/dr2/dr3/php/html）的代码风险：'
              'Java 桥弹窗劫持、隐私窃取、外传、混淆载荷、挖矿等——纯规则'
              '算法毫秒级，不联网。判定仅供自查，不自动拦截。',
              style: TextStyle(fontSize: 10, color: AppColors.text3, height: 1.5),
            ),
            const SizedBox(height: 10),
            // 规则包状态行
            Row(
              children: [
                Icon(
                  c.packLoadFailed.value
                      ? Icons.error_outline
                      : Icons.rule_folder_outlined,
                  size: 14,
                  color: c.packLoadFailed.value
                      ? AppColors.danger
                      : AppColors.text3,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    c.packLoadFailed.value
                        ? '规则包加载失败（点右侧「规则包」恢复内置规则）'
                        : pack == null
                            ? '规则包加载中…'
                            : '规则包 v${pack.version} · '
                                '${pack.rules.length} 条'
                                '${c.packIsCustom.value ? '（自定义）' : '（内置）'}',
                    style: TextStyle(
                      fontSize: 11,
                      color: c.packLoadFailed.value
                          ? AppColors.danger
                          : AppColors.text2,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton.icon(
                  onPressed: () => _showRulesMenu(context),
                  icon: const Icon(Icons.upload_file, size: 16),
                  label: const Text('规则包', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                // 准备阶段（枚举目标/读规则包）也禁用并显示「准备中…」：
                // 原实现此时按钮照常可点且无任何反馈，用户会连点
                //（iQOO12Pro 连点闪退的一半原因）
                onPressed: (pack == null || c.preparing.value)
                    ? null
                    : () => c.start(),
                icon: c.preparing.value
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.radar, size: 18),
                label: Text(
                  c.preparing.value
                      ? '准备中…'
                      : c.results.isEmpty && c.lastReport.value == null
                          ? '开始风险检测'
                          : '重新检测',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showRulesMenu(BuildContext context) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              dense: true,
              leading: const Icon(Icons.upload_file, size: 20),
              title: const Text('导入规则包 JSON', style: TextStyle(fontSize: 13)),
              subtitle: const Text('整体替换当前规则集，规则可持续更新',
                  style: TextStyle(fontSize: 10)),
              onTap: () => Get.back<String>(result: 'import'),
            ),
            if (c.packIsCustom.value)
              ListTile(
                dense: true,
                leading: const Icon(Icons.restore, size: 20),
                title: const Text('恢复内置规则包',
                    style: TextStyle(fontSize: 13)),
                onTap: () => Get.back<String>(result: 'reset'),
              ),
            ListTile(
              dense: true,
              leading: const Icon(Icons.delete_outline, size: 20),
              title: const Text('清除检测报告', style: TextStyle(fontSize: 13)),
              onTap: () => Get.back<String>(result: 'clear'),
            ),
          ],
        ),
      ),
    );
    if (action == 'import') await _importRules();
    if (action == 'reset') {
      await RiskRuleStore.resetToBuiltin();
      await c.reloadPack();
      SmartDialog.showToast('已恢复内置规则包');
    }
    if (action == 'clear') c.clearReport();
  }

  Future<void> _importRules() async {
    final path = await PathPicker.pickFile();
    if (path == null || path.isEmpty) return;
    try {
      final raw = File(path).readAsStringSync();
      SmartDialog.showLoading(msg: '校验规则包…');
      final err = await RiskRuleStore.importFrom(raw);
      SmartDialog.dismiss(status: SmartStatus.loading);
      if (err != null) {
        SmartDialog.showToast(err);
        return;
      }
      await c.reloadPack();
      SmartDialog.showToast('规则包已导入并生效');
    } catch (e) {
      SmartDialog.dismiss(status: SmartStatus.loading);
      SmartDialog.showToast('读取文件失败：$e');
    }
  }

  // ============ 进度卡 ============

  Widget _progressCard(BuildContext context) {
    final p = c.total.value == 0 ? 0.0 : c.done.value / c.total.value;
    return ListView(
      // 底部垫系统导航栏 inset（三大金刚虚拟键机型，2026-10-17 变体排查）
      padding: EdgeInsets.fromLTRB(
          12, 8, 12, 24 + MediaQuery.paddingOf(context).bottom),
      children: [
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                const SizedBox(height: 8),
                SizedBox(
                  width: 48,
                  height: 48,
                  child: CircularProgressIndicator(value: p),
                ),
                const SizedBox(height: 16),
                Text(
                  c.stopping.value ? '正在停止…' : '风险检测中',
                  style: const TextStyle(fontSize: 14),
                ),
                const SizedBox(height: 4),
                Text(
                  '${c.done.value}/${c.total.value} · ${c.elapsedSec.value}s',
                  style: TextStyle(fontSize: 11, color: AppColors.text3),
                ),
                const SizedBox(height: 16),
                OutlinedButton(
                  onPressed: c.stop,
                  child: const Text('停止'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ============ 统计五卡 ============

  Widget _statRow(BuildContext context) {
    final items = [
      ('all', '全部', Icons.list, AppColors.text2),
      ('safe', '安全', Icons.check_circle_outline, AppColors.success),
      ('warn', '警告', Icons.warning_amber_rounded, AppColors.warning),
      ('block', '危险', Icons.dangerous_outlined, AppColors.danger),
      ('skipped', '跳过', Icons.skip_next, AppColors.text3),
    ];
    return Row(
      children: [
        for (final (v, label, icon, color) in items)
          Expanded(child: _statCard(context, v, label, icon, color)),
      ],
    );
  }

  Widget _statCard(
      BuildContext context, String v, String label, IconData icon, Color color) {
    final active = c.filter.value == v;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Material(
        color: active ? color.withValues(alpha: 0.12) : AppColors.bgHover,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => c.filter.value = c.filter.value == v ? 'all' : v,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(
              children: [
                Icon(icon, size: 16, color: color),
                const SizedBox(height: 4),
                Text('${c.countOf(v)}',
                    style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: color)),
                Text(label,
                    style: TextStyle(fontSize: 10, color: AppColors.text3)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ============ 搜索与列表 ============

  Widget _searchBar(BuildContext context) {
    return TextField(
      onChanged: (v) => c.query.value = v,
      decoration: const InputDecoration(
        isDense: true,
        hintText: '搜索源名 / 规则 ID',
        prefixIcon: Icon(Icons.search, size: 18),
        border: OutlineInputBorder(),
      ),
      style: const TextStyle(fontSize: 13),
    );
  }

  List<Widget> _buildList() {
    final list = c.displayList;
    if (list.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 40),
          child: Center(
            child: Text('无匹配结果',
                style: TextStyle(fontSize: 12, color: AppColors.text3)),
          ),
        ),
      ];
    }
    return [for (final r in list) _RiskRowTile(row: r)];
  }

  static String _fmtTime(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
  }
}

/// 结果行：记号 + 名称 + 语言徽标 + 分数 + findings 数；展开三色明细
class _RiskRowTile extends StatelessWidget {
  const _RiskRowTile({required this.row});
  final RiskRow row;

  RiskCheckController get c => RiskCheckController.to;

  @override
  Widget build(BuildContext context) {
    final (mark, markColor, verdictLabel) = _verdictVisual(row.verdict);
    final findings = row.findings ?? const [];
    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          dense: true,
          tilePadding: const EdgeInsets.symmetric(horizontal: 12),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
          title: Row(
            children: [
              Text(mark, style: TextStyle(fontSize: 13, color: markColor)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  row.siteName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              const SizedBox(width: 6),
              _langBadge(row.lang),
              const SizedBox(width: 6),
              Text(
                row.verdict == 'skipped'
                    ? '跳过'
                    : '$verdictLabel ${row.score}',
                style: TextStyle(fontSize: 11, color: markColor),
              ),
            ],
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              row.verdict == 'skipped'
                  ? (row.skippedReason ?? '')
                  : findings.isEmpty
                      ? '无风险命中'
                      : '${findings.length} 项发现 · 首要：${_sevLabel(findings.first)} ${(findings.first['rule'] ?? '').toString().split('-').skip(1).join('-')}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10, color: AppColors.text3),
            ),
          ),
          children: [
            if (findings.isNotEmpty) ...[
              for (final f in findings.take(30)) _findingTile(f),
              if (findings.length > 30)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('… 其余 ${findings.length - 30} 项从略',
                      style:
                          TextStyle(fontSize: 10, color: AppColors.text3)),
                ),
            ],
            if (row.urls.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '外部 URL ${row.urls.length} 个：${row.urls.take(3).join('、')}${row.urls.length > 3 ? ' 等' : ''}',
                  style: TextStyle(fontSize: 10, color: AppColors.text3),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            if (row.skippedReason == null && row.siteKey.isNotEmpty)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => c.bulkDisable([row.siteKey]),
                  icon: const Icon(Icons.block, size: 14),
                  label:
                      const Text('禁用该源', style: TextStyle(fontSize: 11)),
                  style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact),
                ),
              ),
          ],
        ),
      ),
    );
  }

  static (String, Color, String) _verdictVisual(String v) => switch (v) {
        'block' => ('✗', AppColors.danger, '危险'),
        'warn' => ('!', AppColors.warning, '警告'),
        'safe' => ('✓', AppColors.success, '安全'),
        _ => ('–', AppColors.text3, '跳过'),
      };

  static String _sevLabel(Map f) =>
      switch (f['severity']?.toString()) {
        'high' => '[高危]',
        'medium' => '[中危]',
        'low' => '[低危]',
        _ => '[提示]',
      };

  Widget _langBadge(String lang) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        decoration: BoxDecoration(
          color: AppColors.bgHover,
          borderRadius: BorderRadius.circular(5),
        ),
        child: Text(lang.toUpperCase(),
            style: TextStyle(fontSize: 9, color: AppColors.text3)),
      );

  Widget _findingTile(Map f) {
    final (color, icon) = switch (f['severity']?.toString()) {
      'high' => (AppColors.danger, Icons.dangerous_outlined),
      'medium' => (AppColors.warning, Icons.warning_amber_rounded),
      'low' => (AppColors.text3, Icons.info_outline),
      _ => (AppColors.text3, Icons.info_outline),
    };
    final line = (f['line'] as num?)?.toInt() ?? 0;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${_sevLabel(f)}${f['desc'] ?? ''}  L$line',
                  style: TextStyle(fontSize: 11, color: color),
                ),
                if ((f['snippet']?.toString() ?? '').isNotEmpty)
                  Text(
                    f['snippet'].toString(),
                    style: TextStyle(
                        fontSize: 9,
                        color: AppColors.text3,
                        fontFamily: 'monospace'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
