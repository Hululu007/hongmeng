import 'dart:io';

import 'dart:async' show unawaited;

import 'package:material_ui/material_ui.dart'
    show
        AlertDialog,
        BuildContext,
        FilledButton,
        FocusNode,
        Text,
        TextEditingController,
        TextButton,
        showDialog;
import 'package:flutter/services.dart'
    show Clipboard, ClipboardData;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';

import 'package:ds_player/common/widgets/dialog_actions.dart';
import 'package:ds_player/services/binary_plugin/one_shot_runner.dart';
import 'package:ds_player/services/py_plugin/py_plugin_manager.dart';
import 'package:ds_player/services/qjs_plugin/qjs_runner_pool.dart';
import 'package:ds_player/services/workspace/playground_runtime.dart';
import 'package:ds_player/services/workspace/run_log_buffer.dart';
import 'package:ds_player/services/workspace/workspace_service.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:ds_player/common/widgets/xp_dialog.dart';

/// 一个打开的文件 Tab（内存态，会话内保留不持久化，§六·一）
class WorkspaceTabState {
  WorkspaceTabState(this.rel, this.controller, {this.dirty = false});

  /// 相对路径；重命名时由 [WorkspaceController.renameNode] 就地迁移
  String rel;
  final TextEditingController controller;
  bool dirty;
}

/// 编程调试页控制器：树/多 Tab/单飞行运行/CRUD/运行时记忆。
/// 全局同时最多一个运行任务（§三 单任务模型）；运行中「运行」按钮置
/// 「停止」。运行前自动保存 dirty 文件（IDE 惯例）。
class WorkspaceController extends GetxController {
  final WorkspaceService service = WorkspaceService();

  // ============ 状态 ============

  final tree = RxList<WorkspaceNode>([]);
  final seeded = false.obs;
  final seedReason = Rxn<String>();

  final tabs = RxList<WorkspaceTabState>();
  final activeRel = Rxn<String>();

  final running = false.obs;
  final runStatus = Rxn<String>(); // 状态行文本（终态/运行中）
  final runOk = Rxn<bool>(); // 终态色彩（null=空闲，true=绿，false=红）
  final guideNeeded = false.obs; // 未装引导态（状态行显示「去安装」跳转）

  /// 运行时选择（.js / .py 各自维度记忆；php 现仅 auto 留键位）
  final runtimeJs = Pref.playgroundRuntimeJs.obs;
  final runtimePy = Pref.playgroundRuntimePy.obs;

  /// 竖屏控制台三态：0 收起 / 1 半屏 / 2 全屏；横屏 0=右栏收成状态条
  final consoleState = 1.obs;

  final drawerOpen = false.obs;

  /// 返回退出中（pop 转场已启动）：立即摘除抽屉树——抽屉的 220ms 关闭
  /// 动画若与页面滑出转场并行，会以半开残影「闪现一下」随页消失（用户
  /// 真机实锤）。置位后抽屉 Obx 直接落 SizedBox.shrink。
  final popping = false.obs;
  final fontSize = Pref.playgroundFontSize.obs;
  // softWrap：一期 TextField 恒软换行（能力上限见 editor_host.dart 注释），
  // Pref.playgroundSoftWrap 键位保留、二期增强编辑器生效

  // ============ 终端（控制台「终端」tab）============

  /// 控制台 tab：false=输出 / true=终端（日志共用 RunLogBuffer，
  /// 终端执行结果切回输出 tab 仍在）
  final termMode = false.obs;
  final termCtrl = TextEditingController();
  final termFocus = FocusNode();

  /// 命令历史（会话内存态，最新在尾，点 chip 回填输入框）
  final termHistory = RxList<String>();
  static const maxTermHistory = 20;

  /// shell 回落通道的持久工作目录（cd 内建维护；'' = 工作区根）。
  /// 每条 sh -c 都是新进程，目录持久只能在 Dart 侧记。
  String _shellCwd = '';

  /// 树中当前选中项（CRUD 菜单作用对象）
  final selectedRel = Rxn<String>();

  static const maxTabs = 8;

  PlaygroundRuntimeId? _activeRuntimeId; // 本次运行解析出的具体档位
  bool _cancelRequested = false;

  String? get activeTabRel => activeRel.value;

  WorkspaceTabState? get activeTab {
    final r = activeRel.value;
    if (r == null) return null;
    return tabs.where((t) => t.rel == r).firstOrNull;
  }

  // ============ 生命周期 ============

  Future<void> init() async {
    final r = await service.ensureReady();
    seeded.value = r.seeded;
    seedReason.value = r.reason;
    tree.assignAll(r.tree);
  }

  Future<void> refreshTree() async {
    tree.assignAll(await service.listTree());
  }

  // ============ Tab 管理 ============

  /// 打开文件（已开则激活；超上限 LRU 关最早未 dirty）
  Future<void> openFile(String rel) async {
    final existing = tabs.where((t) => t.rel == rel).firstOrNull;
    if (existing != null) {
      activeRel.value = rel;
      return;
    }
    if (tabs.length >= maxTabs) {
      final victim = tabs
          .where((t) => !t.dirty && t.rel != activeRel.value)
          .firstOrNull;
      if (victim != null) closeTab(victim.rel);
    }
    try {
      final content = await service.readFile(rel);
      final tab = WorkspaceTabState(rel, TextEditingController(text: content));
      tab.controller.addListener(() {
        if (!tab.dirty) {
          tab.dirty = true;
          tabs.refresh();
        }
      });
      tabs.add(tab);
      activeRel.value = rel;
    } catch (e) {
      SmartDialog.showToast('打开失败：$e');
    }
  }

  /// 关闭 Tab；dirty 时由 UI 层先确认（保存/丢弃），[discard]=true 直接丢
  Future<void> closeTab(String rel, {bool discard = false}) async {
    final tab = tabs.where((t) => t.rel == rel).firstOrNull;
    if (tab == null) return;
    if (tab.dirty && !discard) {
      // UI 层职责：先保存再进来（discard=false 且 dirty 不应走到这）
      return;
    }
    final idx = tabs.indexOf(tab);
    tab.controller.dispose();
    tabs.remove(tab);
    if (activeRel.value == rel) {
      final next = tabs.isEmpty
          ? null
          : tabs[(idx - 1).clamp(0, tabs.length - 1)].rel;
      activeRel.value = next;
    }
  }

  /// dirty Tab 关闭流程：确认（保存并关闭 / 丢弃）→ 执行
  Future<void> closeTabWithConfirm(String rel, BuildContext context) async {
    final tab = tabs.where((t) => t.rel == rel).firstOrNull;
    if (tab == null) return;
    if (!tab.dirty) {
      await closeTab(rel, discard: true);
      return;
    }
    final save = await _confirm3(
      context,
      content: '「${rel.split('/').last}」有未保存修改',
      confirmText: '保存并关闭',
      cancelText: '丢弃',
    );
    if (save == null) return; // 取消
    if (save) {
      await saveTab(tab);
    }
    await closeTab(rel, discard: true);
  }

  Future<void> saveActive() async {
    final tab = activeTab;
    if (tab == null) return;
    await saveTab(tab);
    SmartDialog.showToast('已保存');
  }

  Future<void> saveTab(WorkspaceTabState tab) async {
    try {
      await service.writeFile(tab.rel, tab.controller.text);
      tab.dirty = false;
      tabs.refresh();
    } catch (e) {
      SmartDialog.showToast('保存失败：$e');
    }
  }

  // ============ 运行（单飞行）============

  Future<void> run() async {
    if (running.value) {
      await stop();
      return;
    }
    final tab = activeTab;
    if (tab == null) {
      SmartDialog.showToast('先在抽屉里打开一个文件');
      return;
    }
    if (tab.dirty) await saveTab(tab); // 运行前自动保存

    // auto 解析（后缀判定，与目录层级无关）
    final lang = WorkspaceService.langOf(tab.rel.split('/').last);
    if (lang == null) {
      RunLogBuffer.instance
          .append(RunLogLevel.err, '✗ 无法识别运行时（后缀限 .js/.php/.py）');
      _setFinal(ok: false, status: '✗ 无法识别运行时');
      return;
    }
    await _runResolved(
        lang, tab.rel, '${service.root}${tab.rel}', const []);
  }

  /// 终端 tab 切入（收起态自动抬半屏——终端需要输入行可见）。
  /// 不自动聚焦：切 tab 即弹键盘会挤压控制台可用空间，且聚焦时机与
  /// 键盘 resize 的联动在真机上不稳（半屏控制台被挤没实锤）；
  /// 用户点输入框聚焦，自动化走 editor.term.focus。
  void showTerminal() {
    termMode.value = true;
    if (consoleState.value == 0) consoleState.value = 1;
  }

  /// 执行终端输入（回车 / 发送钮 / UiActions 三通道同入口）。
  /// 终端执行 =「带参运行」：解析 → 校验 → 复用 [run] 的共享骨架。
  Future<void> execTerminal() async {
    final raw = termCtrl.text.trim();
    if (raw.isEmpty) return;
    termCtrl.clear();
    termHistory
      ..remove(raw) // 去重置尾
      ..add(raw);
    if (termHistory.length > maxTermHistory) {
      termHistory.removeRange(0, termHistory.length - maxTermHistory);
    }
    RunLogBuffer.instance.append(RunLogLevel.system, '\$ $raw');
    if (running.value) {
      RunLogBuffer.instance
          .append(RunLogLevel.err, '✗ 已有任务在运行（单飞行），结束后再试');
      return;
    }
    final parsed = parseTerminalCommand(raw);
    if (parsed.builtin != null) {
      switch (parsed.builtin) {
        case 'clear':
          consoleClear();
        case 'cd':
          await _handleCd(splitQuotedTokens(raw));
        default:
          _printTerminalHelp();
      }
      return;
    }
    final shell = parsed.shell;
    if (shell != null) {
      if (!Platform.isAndroid) {
        RunLogBuffer.instance
            .append(RunLogLevel.err, '✗ shell 命令仅 Android 支持（桌面无 /system/bin/sh）');
        _setFinal(ok: false, status: '✗ 仅 Android');
        return;
      }
      await _runShell(shell);
      return;
    }
    final err = parsed.error;
    if (err != null) {
      RunLogBuffer.instance.append(RunLogLevel.err, '✗ $err');
      _setFinal(ok: false, status: '✗ 终端命令有误');
      return;
    }
    final cmd = parsed.cmd!;
    final rel = service.normalizeRel(cmd.fileRel);
    if (rel == null) {
      RunLogBuffer.instance.append(
          RunLogLevel.err, '✗ 路径非法或越界：${cmd.fileRel}（仅限工作区相对路径）');
      _setFinal(ok: false, status: '✗ 路径非法');
      return;
    }
    final abs = '${service.root}$rel';
    if (!File(abs).existsSync()) {
      RunLogBuffer.instance.append(RunLogLevel.err, '✗ 文件不存在：$rel');
      _setFinal(ok: false, status: '✗ 文件不存在');
      return;
    }
    // 打开的 dirty tab 恰是该文件 → 先保存（与运行按钮同惯例）
    final tab = tabs.where((t) => t.rel == rel).firstOrNull;
    if (tab != null && tab.dirty) await saveTab(tab);
    await _runResolved(cmd.lang, rel, abs, cmd.args);
  }

  void _printTerminalHelp() {
    RunLogBuffer.instance
      ..append(RunLogLevel.system, '终端用法（等价 shell 带参执行）：')
      ..append(RunLogLevel.system, '  python|py  <文件.py>  [参数...]  → sys.argv')
      ..append(RunLogLevel.system, '  node|js    <文件.js>  [参数...]  → process.argv')
      ..append(RunLogLevel.system, '  php        <文件.php> [参数...]  → \$argv')
      ..append(RunLogLevel.system,
          '  文件为工作区相对路径（如 py/hello.py）；参数支持引号："a b"')
      ..append(RunLogLevel.system,
          '  其余输入 → sh -c（管道/重定向/&& 可用；cd 切目录持久，仅 Android）')
      ..append(RunLogLevel.system, '  内建命令：help / clear / cd');
  }

  /// 运行共享骨架（运行按钮 / 终端命令两入口；调用方已过单飞行与
  /// lang 判定）：运行时解析 → qjs 副作用明示 → 执行 → 终态。
  Future<void> _runResolved(
      String lang, String rel, String absPath, List<String> args) async {
    var id = _manualRuntimeOf(lang);
    String? reason;
    if (id == null) {
      final (resolved, r) = await _resolveAuto(lang);
      id = resolved;
      reason = r;
    }
    if (reason != null) {
      RunLogBuffer.instance.append(RunLogLevel.err, '✗ $reason');
      RunLogBuffer.instance
          .append(RunLogLevel.system, '※ 可在「插件」页安装对应运行时');
      guideNeeded.value = true;
      _setFinal(ok: false, status: '✗ 未安装运行时');
      return;
    }
    guideNeeded.value = false;
    _activeRuntimeId = id;

    // qjs 副作用明示（§四·A：eval worker 与源引擎互斥拉锯）
    if (id == PlaygroundRuntimeId.qjs) {
      RunLogBuffer.instance
          .append(RunLogLevel.system, '※ 已暂停 QJS 源运行引擎，返回源页面自动恢复');
    }
    // 闭包捕获的变量不保持提升（id 在上方 if 里被再赋值过），final 固化
    final rid = id;
    await _executeWithLifecycle(
      '$rel · ${_runtimeLabel(rid)}',
      () => PlaygroundRuntime.runPlaygroundFile(
        absPath: absPath,
        id: rid,
        args: args,
        onLine: RunLogBuffer.instance.appendBulk,
      ),
    );
  }

  /// shell 回落通道（未知命令 → sh -c）：工作目录 = cd 内建维护的持久 cwd
  Future<void> _runShell(String raw) async {
    guideNeeded.value = false;
    _activeRuntimeId = PlaygroundRuntimeId.sh;
    final root = service.root;
    if (root == null) {
      RunLogBuffer.instance.append(RunLogLevel.err, '✗ 工作区不可用');
      return;
    }
    final cwdAbs = _shellCwd.isEmpty ? root : '$root$_shellCwd';
    await _executeWithLifecycle(
      'sh -c${_shellCwd.isEmpty ? '' : ' · $_shellCwd/'}',
      () => PlaygroundRuntime.runShell(
        raw: raw,
        workingDirectory: cwdAbs,
        onLine: RunLogBuffer.instance.appendBulk,
      ),
    );
  }

  /// cd 内建：Dart 侧持久 cwd（每条 sh -c 都是新进程，目录切换只能这里记）；
  /// 无参/`/`/`~` 按 shell 惯例回工作区根
  Future<void> _handleCd(List<String> tokens) async {
    final arg = tokens.length > 1 ? tokens[1] : '';
    if (arg.isEmpty || arg == '/' || arg == '~') {
      _shellCwd = '';
      RunLogBuffer.instance.append(RunLogLevel.system, '※ cwd → 工作区根');
      return;
    }
    final target = resolveCdTarget(_shellCwd, arg);
    if (target == null) {
      RunLogBuffer.instance
          .append(RunLogLevel.err, '✗ 已在工作区根，无法再上跳');
      return;
    }
    if (target.isNotEmpty &&
        !Directory('${service.root}$target').existsSync()) {
      RunLogBuffer.instance.append(RunLogLevel.err, '✗ 目录不存在：$target');
      return;
    }
    _shellCwd = target;
    RunLogBuffer.instance.append(
        RunLogLevel.system, target.isEmpty ? '※ cwd → 工作区根' : '※ cwd → $target/');
  }

  /// 执行 + 生命周期终态（脚本通道 / shell 通道共享）：status 行 → 运行中
  /// → 结果终态（超时/exit/耗时）；停止后的后到结果由 _cancelRequested 静默丢弃
  Future<void> _executeWithLifecycle(
      String label, Future<PlaygroundRunResult> Function() task) async {
    RunLogBuffer.instance.append(RunLogLevel.status, '● 运行中 · $label');
    running.value = true;
    runOk.value = null;
    runStatus.value = '● 运行中';
    try {
      final r = await task();
      if (_cancelRequested) {
        _cancelRequested = false;
        return; // 用户已停止：UI 已恢复，后到的结果静默丢弃
      }
      final code = r.exitCode;
      final status = r.timedOut
          ? '✗ 超时'
          : r.success
              ? '✓ 完成 · ${_fmtElapsed(r.elapsed)}'
              : '✗ 失败${code != null ? ' · exit $code' : ''}';
      RunLogBuffer.instance.append(
          RunLogLevel.system,
          '${r.success ? "✓" : "✗"} ${_fmtElapsed(r.elapsed)}'
          '${code != null ? ' · exit $code' : ''}'
          '${r.timedOut ? ' · 超时' : ''}');
      _setFinal(ok: r.success, status: status);
    } catch (e) {
      if (_cancelRequested) {
        _cancelRequested = false;
        return;
      }
      RunLogBuffer.instance.append(RunLogLevel.err, '✗ $e');
      _setFinal(ok: false, status: '✗ $e');
    } finally {
      running.value = false;
    }
  }

  /// 停止：php/node 杀进程立即生效；qjs 杀 eval worker；py 重启插件进程。
  /// UI 立即恢复（后到的结果由 _cancelRequested 静默丢弃）。
  Future<void> stop() async {
    if (!running.value) return;
    final id = _activeRuntimeId;
    _cancelRequested = true;
    try {
      if (id == PlaygroundRuntimeId.php ||
          id == PlaygroundRuntimeId.node ||
          id == PlaygroundRuntimeId.pybin ||
          id == PlaygroundRuntimeId.sh) {
        OneShotRunner.stopCurrent();
      } else if (id == PlaygroundRuntimeId.qjs) {
        unawaited(QjsRunnerPool.instance.stopEval());
      } else if (id == PlaygroundRuntimeId.py) {
        PyPluginManager.stopExec();
      }
    } catch (_) {}
    running.value = false;
    runOk.value = false;
    runStatus.value = '已停止（用户中断）';
    RunLogBuffer.instance.append(RunLogLevel.system, '※ 已停止（用户中断）');
  }

  PlaygroundRuntimeId? _manualRuntimeOf(String lang) {
    if (lang == 'js') {
      final v = runtimeJs.value;
      return v == 'qjs'
          ? PlaygroundRuntimeId.qjs
          : v == 'node'
              ? PlaygroundRuntimeId.node
              : null; // auto
    }
    if (lang == 'py') {
      final v = runtimePy.value;
      return v == 'cha'
          ? PlaygroundRuntimeId.py
          : v == 'bin'
              ? PlaygroundRuntimeId.pybin
              : null; // auto
    }
    return null; // php 现仅 auto
  }

  Future<(PlaygroundRuntimeId, String?)> _resolveAuto(String lang) async {
    final (qjsOk, nodeOk, phpOk, pyOk) = (
      await PlaygroundAvailability.qjs(),
      await PlaygroundAvailability.node(),
      await PlaygroundAvailability.php(),
      await PlaygroundAvailability.py(),
    );
    return PlaygroundRuntime.resolveAuto(lang,
        qjsOk: qjsOk,
        nodeOk: nodeOk,
        phpOk: phpOk,
        pyOk: pyOk,
        pyBinOk: await PlaygroundAvailability.pybin());
  }

  String _runtimeLabel(PlaygroundRuntimeId id) => switch (id) {
        PlaygroundRuntimeId.qjs => 'QuickJS',
        PlaygroundRuntimeId.node => 'Node.js',
        PlaygroundRuntimeId.php => 'PHP',
        PlaygroundRuntimeId.py => 'Python',
        PlaygroundRuntimeId.pybin => 'Python 3.12',
        _ => '自动',
      };

  void _setFinal({required bool ok, required String status}) {
    runOk.value = ok;
    runStatus.value = status;
  }

  String _fmtElapsed(Duration d) {
    final ms = d.inMilliseconds;
    if (ms < 1000) return '${ms}ms';
    return '${(ms / 1000).toStringAsFixed(1)}s';
  }

  // ============ CRUD ============

  Future<void> createFileAt(String dirRel, String name) async {
    final rel = dirRel.isEmpty ? name : '$dirRel/$name';
    try {
      await service.createFile(rel);
      await refreshTree();
      await openFile(rel);
    } catch (e) {
      SmartDialog.showToast('$e');
    }
  }

  Future<void> createDirAt(String dirRel, String name) async {
    final rel = dirRel.isEmpty ? name : '$dirRel/$name';
    try {
      await service.createDir(rel);
      await refreshTree();
    } catch (e) {
      SmartDialog.showToast('$e');
    }
  }

  Future<void> renameNode(String rel, String newName) async {
    try {
      // 打开中的 Tab 路径同步迁移（同目录改名）
      final tab = tabs.where((t) => t.rel == rel).firstOrNull;
      await service.rename(rel, newName);
      if (tab != null) {
        final parent = rel.split('/')..removeLast();
        tab.rel = '${parent.join('/')}${parent.isEmpty ? '' : '/'}$newName';
        if (activeRel.value == rel) activeRel.value = tab.rel;
      }
      if (selectedRel.value == rel) selectedRel.value = null;
      await refreshTree();
    } catch (e) {
      SmartDialog.showToast('$e');
    }
  }

  Future<void> deleteNode(String rel) async {
    try {
      await service.delete(rel);
      // 关闭受影响 Tab（被删目录之下的全部 Tab）
      for (final t in tabs.where((t) =>
          t.rel == rel || t.rel.startsWith('$rel/')).toList()) {
        await closeTab(t.rel, discard: true);
      }
      if (selectedRel.value == rel) selectedRel.value = null;
      await refreshTree();
    } catch (e) {
      SmartDialog.showToast('$e');
    }
  }

  // ============ 偏好 ============

  void setRuntimeJs(String v) {
    runtimeJs.value = v;
    Pref.playgroundRuntimeJs = v;
  }

  void setRuntimePy(String v) {
    runtimePy.value = v;
    Pref.playgroundRuntimePy = v;
  }

  void setFontSize(double v) {
    fontSize.value = v.clamp(10.0, 16.0);
    Pref.playgroundFontSize = fontSize.value;
  }

  // ============ 控制台工具 ============

  void consoleClear() => RunLogBuffer.instance.clear();

  void consoleCopy() {
    final text = RunLogBuffer.instance.snapshot()
        .map((l) => l.text)
        .join('\n');
    Clipboard.setData(ClipboardData(text: text));
    SmartDialog.showToast('已复制 ${RunLogBuffer.instance.length} 行');
  }

  /// 导出 txt 到 workspace/.log/（返回路径；失败 toast null）
  Future<String?> consoleExport() async {
    try {
      final root = service.root;
      if (root == null) return null;
      final dir = Directory('$root.log');
      await dir.create(recursive: true);
      final ts = DateTime.now()
          .toIso8601String()
          .replaceAll(':', '-')
          .substring(0, 19);
      final f = File('${dir.path}/playground_log_$ts.txt');
      await f.writeAsString(RunLogBuffer.instance.snapshot()
          .map((l) =>
              '${l.ts.toIso8601String()} [${l.level.name}] ${l.text}')
          .join('\n'),
          flush: true);
      SmartDialog.showToast('已导出：${f.path}');
      return f.path;
    } catch (e) {
      SmartDialog.showToast('导出失败：$e');
      return null;
    }
  }

  @override
  void onClose() {
    for (final t in tabs) {
      t.controller.dispose();
    }
    termCtrl.dispose();
    termFocus.dispose();
    super.onClose();
  }
}

/// 三选确认：返回 true=确认 / false=cancelText / null=取消关闭
Future<bool?> _confirm3(
  BuildContext context, {
  required String content,
  required String confirmText,
  required String cancelText,
}) {
  return showDialog<bool>(
    context: context,
    builder: (_) => XpDialog(
      title: '提示',
      content: Text(content),
      actions: [
        dialogActionRow([
          TextButton(
            onPressed: () => Get.back<bool>(result: null),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Get.back<bool>(result: false),
            child: Text(cancelText),
          ),
          FilledButton(
            onPressed: () => Get.back<bool>(result: true),
            child: Text(confirmText),
          ),
        ]),
      ],
    ),
  );
}
