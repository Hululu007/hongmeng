import 'dart:async' show unawaited;

import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/common/widgets/confirm.dart';
import 'package:ds_player/services/binary_plugin/one_shot_runner.dart';
import 'package:ds_player/services/binary_plugin/py_runtime.dart';
import 'package:ds_player/services/py_plugin/py_worker_client.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// Python 运行时「依赖管理」弹层（插件卡专属动作，仅 name=="python"
/// 运行时显示）：已装 pip 包列表（扫 dist-info 零进程开销）+ 安装
/// （OneShotRunner 流式日志）+ 卸载（RECORD 逐文件删）+ 镜像源选择。
/// 依赖装进随包 site-packages，服务/脚本免 PYTHONPATH 直接 import。
Future<void> showPyDepsSheet(BuildContext context) {
  return showAppSheet<void>(
    context,
    title: 'Python 依赖管理',
    heightFactor: 0.68,
    child: const _PyDepsSheet(),
  );
}

class _PyDepsSheet extends StatefulWidget {
  const _PyDepsSheet();

  @override
  State<_PyDepsSheet> createState() => _PyDepsSheetState();
}

class _PyDepsSheetState extends State<_PyDepsSheet> {
  PyRuntimeInfo? _rt;
  List<PyPackage> _pkgs = [];
  bool _loading = true;
  bool _installing = false;
  String? _error;
  String _mirror = PyRuntime.mirrors.entries.first.value;
  final _pkgCtl = TextEditingController();
  final _searchCtl = TextEditingController();
  final _logLines = <String>[];
  final _logScroll = ScrollController();

  /// 列表过滤（名称/版本不区分大小写子串）
  List<PyPackage> get _filtered {
    final q = _searchCtl.text.trim().toLowerCase();
    if (q.isEmpty) return _pkgs;
    return _pkgs
        .where((p) =>
            p.name.toLowerCase().contains(q) ||
            p.version.toLowerCase().contains(q))
        .toList();
  }

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    if (_installing) OneShotRunner.stopCurrent(); // 终止在途 pip（单飞行模型）
    _pkgCtl.dispose();
    _searchCtl.dispose();
    _logScroll.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    final rt = await PyRuntime.locate();
    if (!mounted) return;
    setState(() {
      _rt = rt;
      _error = rt == null ? '未找到 Python 运行时插件（或布局不完整）' : null;
      _pkgs = rt?.installedPackages() ?? [];
      _loading = false;
    });
  }

  /// 当前镜像显示名（确认文案用）
  String get _mirrorName => PyRuntime.mirrors.entries
      .firstWhere((m) => m.value == _mirror)
      .key;

  /// 安装入口：二次确认（防误触——输入框残留旧词误装/手滑）后执行
  Future<void> _confirmAndInstall() async {
    final spec = _pkgCtl.text.trim();
    if (spec.isEmpty || _rt == null || _installing) return;
    final ok = await confirmAction(
      context,
      content: '安装依赖「$spec」？\n从$_mirrorName 镜像下载，安装到插件 '
          'site-packages（服务与脚本直接可用）。',
      confirmText: '安装',
    );
    if (!ok || !mounted) return;
    await _install();
  }

  Future<void> _install() async {
    final spec = _pkgCtl.text.trim();
    if (spec.isEmpty || _rt == null || _installing) return;
    setState(() {
      _installing = true;
      _logLines.clear();
    });
    try {
      final r = await _rt!.pipInstall(spec, _mirror, onLine: (line, isErr) {
        if (!mounted) return;
        setState(() {
          _logLines.add(line);
          if (_logLines.length > 300) _logLines.removeRange(0, _logLines.length - 300);
        });
        _scrollLog();
      });
      if (!mounted) return;
      setState(() => _logLines.add(r.exitCode == 0
          ? '—— 安装成功（${r.elapsed.inSeconds}s）——'
          : '—— 安装失败 exit=${r.exitCode}${r.timedOut ? '（超时）' : ''} ——'));
      if (r.exitCode == 0) {
        _pkgCtl.clear();
        // pip 改的是磁盘 site-packages，运行中 worker 已 import 的模块不刷新
        // ——重启使新依赖生效（未运行 no-op；PC-PY-EXEC-DESIGN §5.6-2）
        unawaited(PyWorkerClient.restart());
        await _reload();
      } else {
        // 失败根因提到 toast（仅看尾部日志行容易被「下载完成」误导以为
        // 装上了——lxml 无 musl 标签时回落源码编译必败，真机实锤）
        final err = _logLines
            .lastWhere((l) => l.startsWith('ERROR') || l.startsWith('error:'),
                orElse: () => '')
            .replaceAll(RegExp(r'^error:\s*'), '');
        SmartDialog.showToast(
          err.isEmpty ? '安装失败（exit=${r.exitCode}），详见日志' : '安装失败：$err',
        );
      }
    } catch (e) {
      if (mounted) setState(() => _logLines.add('启动失败：$e'));
    } finally {
      if (mounted) setState(() => _installing = false);
    }
  }

  void _scrollLog() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_logScroll.hasClients) {
        _logScroll.animateTo(
          _logScroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
        );
      }
    });
  }

  /// 一键装齐爬虫必备（PyRuntime.crawlerEssentials，对齐 Chaquopy py
  /// 插件构建期清单）：跳过已装，逐个顺序装（OneShotRunner 单飞行天然
  /// 串行），单个失败不中断继续，最后汇总。前置确认列出待装清单。
  Future<void> _installEssentials() async {
    if (_rt == null || _installing) return;
    final installed = _rt!.installedNormalized();
    final missing = PyRuntime.crawlerEssentials
        .where((p) => !installed.contains(p.replaceAll('_', '-').toLowerCase()))
        .toList();
    if (missing.isEmpty) {
      SmartDialog.showToast('爬虫必备依赖已齐全（${PyRuntime.crawlerEssentials.length} 个）');
      return;
    }
    final missingLength = missing.length;
    final ok = await confirmAction(
      context,
      content: '一键安装爬虫必备依赖（$missingLength 个）？\n'
          '${missing.join('、')}\n'
          '从$_mirrorName 镜像逐个安装，已装 ${PyRuntime.crawlerEssentials.length - missingLength} 个自动跳过。',
      confirmText: '开始安装',
    );
    if (!ok || !mounted) return;
    setState(() {
      _installing = true;
      _logLines.clear();
    });
    final failed = <String>[];
    try {
      for (var i = 0; i < missing.length; i++) {
        final pkg = missing[i];
        if (!mounted) return;
        setState(() => _logLines.add('—— [${i + 1}/$missingLength] $pkg ——'));
        final r = await _rt!.pipInstall(pkg, _mirror, onLine: (line, _) {
          if (!mounted) return;
          setState(() {
            _logLines.add(line);
            if (_logLines.length > 400) {
              _logLines.removeRange(0, _logLines.length - 400);
            }
          });
          _scrollLog();
        });
        if (r.exitCode != 0) failed.add(pkg);
      }
      if (!mounted) return;
      setState(() => _logLines.add(failed.isEmpty
          ? '—— 全部完成（${missing.length} 个）——'
          : '—— 完成：${missing.length - failed.length} 成功，失败：${failed.join('、')} ——'));
      SmartDialog.showToast(failed.isEmpty
          ? '已装齐爬虫必备依赖'
          : '${failed.length} 个失败：${failed.join('、')}（详见日志）');
      if (failed.isEmpty) unawaited(PyWorkerClient.restart()); // 重启使新依赖生效
      await _reload();
    } finally {
      if (mounted) setState(() => _installing = false);
    }
  }

  Future<void> _uninstall(PyPackage p) async {
    if (_rt == null || _installing) return;
    final ok = await confirmAction(
      context,
      content: '卸载依赖 ${p.name} ${p.version}？使用该包的服务将无法 import。',
      confirmText: '卸载',
    );
    if (!ok || !mounted) return;
    try {
      _rt!.uninstall(p);
      SmartDialog.showToast('已卸载 ${p.name}');
      unawaited(PyWorkerClient.restart()); // 已 import 的旧模块随进程淘汰
    } catch (e) {
      SmartDialog.showToast('卸载失败：$e');
    }
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (_loading) {
      return const Center(child: Padding(
        padding: EdgeInsets.all(24),
        child: CircularProgressIndicator(),
      ));
    }
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.error_outline, color: cs.error, size: 36),
          const SizedBox(height: 10),
          Text(_error!, style: TextStyle(fontSize: 13, color: cs.outline)),
        ]),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // —— 安装行：包名输入 + 镜像选择 + 安装按钮 ——
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _pkgCtl,
                  enabled: !_installing,
                  style: const TextStyle(fontSize: 13),
                  onSubmitted: (_) => _confirmAndInstall(),
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: '包名或 包名==版本（如 flask、requests==2.32）',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                onPressed: _installing ? null : _confirmAndInstall,
                icon: _installing
                    ? const SizedBox(
                        width: 14, height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.download, size: 16),
                label: const Text('安装', style: TextStyle(fontSize: 13)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // —— 镜像 chips + 爬虫必备一键安装 ——
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  children: [
                    for (final m in PyRuntime.mirrors.entries)
                      ChoiceChip(
                        label: Text(m.key, style: const TextStyle(fontSize: 12)),
                        selected: _mirror == m.value,
                        onSelected: _installing
                            ? null
                            : (_) => setState(() => _mirror = m.value),
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              OutlinedButton.icon(
                onPressed: _installing ? null : _installEssentials,
                icon: const Icon(Icons.bolt, size: 15),
                label: const Text('爬虫一键装',
                    style: TextStyle(fontSize: 12)),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
              ),
            ],
          ),
          if (_installing) ...[
            const SizedBox(height: 8),
            // 弹层内滚动体禁套 shrinkWrap ListView（TV 菜单三杀清列坑同源）
            Container(
              constraints: const BoxConstraints(maxHeight: 130),
              width: double.infinity,
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(8),
              ),
              child: ListView.builder(
                controller: _logScroll,
                padding: const EdgeInsets.all(8),
                itemCount: _logLines.length,
                itemBuilder: (_, i) => Text(
                  _logLines[i],
                  style: TextStyle(
                      fontSize: 11,
                      fontFamily: 'monospace',
                      color: cs.onSurfaceVariant,
                      height: 1.4),
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          // —— 已装区标题行 + 刷新 ——
          Row(
            children: [
              Text(
                _searchCtl.text.trim().isEmpty
                    ? '已装依赖（${_pkgs.length}）'
                    : '已装依赖（${_filtered.length}/${_pkgs.length}）',
                style: TextStyle(fontSize: 12, color: cs.outline),
              ),
              const Spacer(),
              IconButton(
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                tooltip: '刷新列表',
                onPressed: _installing ? null : _reload,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          // —— 搜索过滤框（名称/版本子串，实时） ——
          TextField(
            controller: _searchCtl,
            enabled: _pkgs.isNotEmpty && !_installing,
            style: const TextStyle(fontSize: 12),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              isDense: true,
              hintText: '搜索已装依赖（名称/版本）',
              prefixIcon: const Icon(Icons.search, size: 16),
              prefixIconConstraints: const BoxConstraints(minWidth: 34),
              suffixIcon: _searchCtl.text.isEmpty
                  ? null
                  : IconButton(
                      iconSize: 14,
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.close),
                      onPressed: () {
                        _searchCtl.clear();
                        setState(() {});
                      },
                    ),
              border: const OutlineInputBorder(),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            ),
          ),
          const SizedBox(height: 4),
          // 键盘收缩态防溢出：说明文字随列表滚动（作为列表尾项），Column
          // 固定件只留到搜索框——收缩下限时列表收到 0 也不溢出（真机
          // BOTTOM OVERFLOWED BY 37 PIXELS 实锤，固定尾在收缩态必炸）
          Expanded(
            child: _pkgs.isEmpty
                ? Center(
                    child: Text('暂无第三方依赖，输入包名安装',
                        style: TextStyle(fontSize: 12, color: cs.outline)))
                : _filtered.isEmpty
                    ? Center(
                        child: Text('无匹配「${_searchCtl.text.trim()}」的依赖',
                            style:
                                TextStyle(fontSize: 12, color: cs.outline)))
                    : ListView.separated(
                        itemCount: _filtered.length + 1, // 尾项=说明文字
                        separatorBuilder: (_, _) => const SizedBox(height: 2),
                        itemBuilder: (_, i) {
                          if (i == _filtered.length) {
                            return Padding(
                              padding: const EdgeInsets.only(top: 6, bottom: 2),
                              child: Text(
                                '依赖装入插件 site-packages，服务与脚本直接 import；'
                                '升级运行时插件会重置依赖（重装即可）。',
                                style: TextStyle(
                                    fontSize: 11,
                                    color: cs.outline,
                                    height: 1.5),
                              ),
                            );
                          }
                          final p = _filtered[i];
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          p.builtin ? Icons.verified_outlined : Icons.extension_outlined,
                          size: 18,
                          color: p.builtin ? cs.outline : cs.primary,
                        ),
                        title: Text(p.name,
                            style: const TextStyle(
                                fontSize: 13, fontFamily: 'monospace')),
                        subtitle: Text(
                          p.builtin ? '运行时内置' : p.version,
                          style: TextStyle(fontSize: 11, color: cs.outline),
                        ),
                        trailing: p.builtin
                            ? null
                            : IconButton(
                                icon: Icon(Icons.delete_outline,
                                    size: 18, color: cs.error),
                                onPressed: _installing ? null : () => _uninstall(p),
                              ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
