import 'dart:async' show unawaited;

import 'package:ds_player/services/agent/source_risk_scanner.dart';
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/common/widgets/spin_loading_view.dart';
import 'package:ds_player/utils/app_colors.dart';

/// 智能安装·AI 风险扫描页（2026-10-14 设计定稿）：
/// ImportGateActivity「智能安装」→ 原生存缓存文件转发 → 本页扫描 →
/// safe 自动装 / danger 列风险+仍要安装 / unknown 全文展示 / AI 错误给
/// 「普通安装」退路（不因 AI 故障堵死导入）。
/// args：{path, name, lang, dir, finalName?}（原生页已解析的安装路由）
class SourceScanPage extends StatefulWidget {
  const SourceScanPage({super.key});

  @override
  State<SourceScanPage> createState() => _SourceScanPageState();
}

class _SourceScanPageState extends State<SourceScanPage> {
  static const _channel = MethodChannel('com.duoyuan.heying/py_plugin');

  late final Map _args = Get.arguments as Map;
  String get _path => _args['path']?.toString() ?? '';
  String get _name => _args['name']?.toString() ?? '';
  String get _lang => _args['lang']?.toString() ?? '';
  String get _dir => _args['dir']?.toString() ?? '';
  String? get _finalName {
    final v = _args['finalName']?.toString();
    return (v == null || v.isEmpty) ? null : v;
  }

  bool _scanning = true;
  bool _installing = false;
  SourceRiskReport? _report;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_scan());
  }

  Future<void> _scan() async {
    try {
      final r = await SourceRiskScanner.scan(_path, _name);
      if (!mounted) return;
      setState(() {
        _scanning = false;
        _report = r;
      });
      // safe：自动完成安装（设计拍板：智能安装=安全即装，一步到位）
      if (r.verdict == 'safe') unawaited(_install());
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _scanning = false;
        _error = e.toString();
      });
    }
  }

  /// 安装执行：原生侧复用 ImportGate 的落盘核心（同名覆盖/变体清理/
  /// 源列表刷新通知），Dart 不复刻安装逻辑（双源红线）
  Future<void> _install() async {
    if (_installing) return;
    setState(() => _installing = true);
    try {
      final res = await _channel.invokeMethod<Map>('installScannedSource', {
        'path': _path,
        'name': _name,
        'lang': _lang,
        'dir': _dir,
        'finalName': _finalName ?? '',
      });
      final ok = res?['success'] == true;
      SmartDialog.showToast(
        ok
            ? '已安装：${res?['target'] ?? _name}'
            : '安装失败：${res?['error'] ?? '未知错误'}',
      );
      if (ok && mounted) Get.back<void>();
    } on PlatformException catch (e) {
      SmartDialog.showToast('安装失败：${e.message ?? e.code}');
    } finally {
      if (mounted) setState(() => _installing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('智能安装 · 风险扫描')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('$_name（$_lang）',
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(_dir,
                  style: TextStyle(fontSize: 11, color: cs.outline)),
              const SizedBox(height: 16),
              Expanded(child: _body(cs)),
              const SizedBox(height: 12),
              _actions(cs),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(ColorScheme cs) {
    if (_scanning) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SpinLoadingView('AI 正在审计源码…'),
            const SizedBox(height: 12),
            Text('通常需要几秒到几十秒，取决于模型速度',
                style: TextStyle(fontSize: 11, color: cs.outline)),
          ],
        ),
      );
    }
    final err = _error;
    if (err != null) {
      return _card(
        cs,
        color: cs.errorContainer.withValues(alpha: 0.5),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(Icons.error_outline, size: 18, color: cs.error),
              const SizedBox(width: 6),
              Text('AI 扫描失败',
                  style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: cs.error)),
            ]),
            const SizedBox(height: 8),
            Text(err,
                style: const TextStyle(fontSize: 12, height: 1.5)),
          ],
        ),
      );
    }
    final report = _report!;
    if (report.verdict == 'unknown') {
      // AI 回复不可解析：全文透传，用户自行判断
      return _card(cs, child: SingleChildScrollView(
        child: Text(report.raw,
            style: const TextStyle(fontSize: 11.5, height: 1.5)),
      ));
    }
    if (!report.hasRisk) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.verified_outlined, size: 40, color: cs.primary),
            const SizedBox(height: 8),
            Text('未发现风险行为，正在安装…',
                style: TextStyle(fontSize: 13, color: cs.onSurface)),
            const SizedBox(height: 6),
            Text('（AI 审计基于规则与模型能力，不构成绝对保证）',
                style: TextStyle(fontSize: 10.5, color: cs.outline)),
          ],
        ),
      );
    }
    return ListView(
      children: [
        for (final r in report.risks)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _riskCard(cs, r),
          ),
      ],
    );
  }

  Widget _riskCard(ColorScheme cs, SourceRiskItem r) {
    final (icon, color, label) = switch (r.severity) {
      'high' => (Icons.dangerous_outlined, cs.error, '高危'),
      'low' => (Icons.info_outline, cs.outline, '低危'),
      _ => (Icons.warning_amber_outlined, AppColors.warning, '中危'),
    };
    return _card(
      cs,
      color: r.severity == 'high'
          ? cs.errorContainer.withValues(alpha: 0.4)
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(6),
              ),
              child:
                  Text(label, style: TextStyle(fontSize: 10, color: color)),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(r.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600)),
            ),
          ]),
          if (r.detail.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(r.detail,
                style: TextStyle(
                    fontSize: 11.5, height: 1.5, color: cs.onSurfaceVariant)),
          ],
        ],
      ),
    );
  }

  Widget _actions(ColorScheme cs) {
    if (_scanning) {
      return SizedBox(
        width: double.infinity,
        child: OutlinedButton(
          onPressed: () => Get.back<void>(),
          child: const Text('取消'),
        ),
      );
    }
    final report = _report;
    final risky = report != null && report.hasRisk;
    final failed = _error != null;
    return Row(
      children: [
        Expanded(
          child: OutlinedButton(
            onPressed: () => Get.back<void>(),
            child: Text(risky ? '取消导入' : '取消'),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          flex: 2,
          child: FilledButton.icon(
            onPressed: _installing ? null : _install,
            style: risky
                ? FilledButton.styleFrom(
                    backgroundColor: cs.error,
                    foregroundColor: cs.onError,
                  )
                : null
            // failed（AI 挂）= 普通安装退路；danger = 仍要安装（用户执意）
            ,
            icon: _installing
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(failed ? Icons.download : Icons.warning_amber_outlined,
                    size: 16),
            label: Text(
              _installing
                  ? '安装中…'
                  : failed
                      ? '普通安装'
                      : risky
                          ? '仍有风险，坚持安装'
                          : '安装',
              style: const TextStyle(fontSize: 13),
            ),
          ),
        ),
      ],
    );
  }

  Widget _card(
    ColorScheme cs, {
    required Widget child,
    Color? color,
  }) =>
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: color ?? cs.surface,
          borderRadius: BorderRadius.circular(12),
          border: AppColors.cardBorder,
        ),
        child: child,
      );
}
