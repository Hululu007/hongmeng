import 'dart:io';

import 'package:ds_player/services/binary_plugin/binary_plugin_manager.dart';

/// 端口占用对账清查（2026-09-27 需求：退出清算加固 + 插件/服务页快捷清理）。
///
/// 「异常占用」= 配置端口被监听但进程不归当前管理器运行句柄——典型是上轮
/// 退出清算漏网的插件/服务孤儿进程（pid 文件缺失时 PID 复验/目录扫描都
/// 兜不到），也可能是同设备其他程序。链路：`/proc/net/tcp{,6}` 解析 LISTEN
/// socket 的 inode → `/proc/<pid>/fd` 反查占用 pid（同 uid 才可探测，他 uid
/// 视为「无权限结束」）→ 属主校验 → SIGTERM 宽限 → SIGKILL。
///
/// 属主校验口径（2026-10-13 强化，修「识别到占用却清不掉」）：
/// - **Android**：fd 反查天然限定同 uid（app 私有 uid），探测到的 pid 必属
///   本 app 进程体系——**同 uid 即可杀**，不再要求 cmdline 含包名段（服务
///   spawn 的 worker 子进程命令行常走 sdcard 路径不含包名，此前全被误判
///   「其他应用占用」不敢杀）；
/// - Windows/Linux：/proc 与 netstat 全 uid 可见无隔离，必须 cmdline 含
///   `com.duoyuan.heying` 段（本 app 体系 exec/脚本/workDir 必含）；`force`
///   强杀模式同样保留此校验（无 uid 隔离下放开即误杀系统进程）。
///
/// [reap] 杀谁完全由调用方传入的端口集决定：普通清理传 stopped 项端口
///（configuredPorts 默认口径）；强杀传含运行中的全集（includeRunning）。
///
/// Windows（2026-10-10 补）：`netstat -ano -p tcp` 解析 LISTENING 行取 PID
/// → `Get-CimInstance Win32_Process` 一次性取全部 pid→命令行做属主校验
/// → tasklist 确认死亡。
///
/// 调用方：①插件/服务页「端口清理」按钮（统计 toast）；②网关启动自愈
/// （autoStartAll 前，防自启撞端口占用）。**网关自愈必须先完成 pid 复验
/// 收养（ServiceManager.ensureLoaded）再对账**——keepAlive 孤儿收养后由
/// configuredPorts 的 stopped 过滤排除，否则会被当异常占用误杀。
abstract final class PortReaper {
  /// 收集 [rootPid] 的全部后代 pid（杀树前快照——父进程死后子孙 ppid
  /// 改挂 init，事后扫不到）。仅 Android/Linux（Windows /proc 不存在，
  /// 树杀走各自 stop 链现状）。读不了任何条目返回空集（调用方退化单杀）。
  static Set<int> descendantPids(int rootPid) {
    if (!Platform.isAndroid && !Platform.isLinux) return const {};
    final ppidOf = <int, int>{};
    try {
      for (final e in Directory('/proc').listSync()) {
        final p = int.tryParse(e.path.split('/').last);
        if (p == null) continue;
        try {
          final stat = File('/proc/$p/stat').readAsStringSync();
          // stat: pid (comm) state ppid …——comm 含空格/括号，按最后
          // 一个 ')' 切分后 field[1] 是 ppid
          final close = stat.lastIndexOf(')');
          final ppid = int.tryParse(
              stat.substring(close + 1).trim().split(RegExp(r'\s+'))[1]);
          if (ppid != null && ppid > 0) ppidOf[p] = ppid;
        } catch (_) {}
      }
    } catch (_) {
      return const {};
    }
    final out = <int>{};
    void visit(int parent) {
      for (final e in ppidOf.entries) {
        if (e.value == parent && out.add(e.key)) visit(e.key);
      }
    }

    visit(rootPid);
    return out;
  }

  /// 对已快照的子孙 pid 补 SIGKILL 并等死亡确认（最多 [wait]）。
  /// 场景：proot 沙盒服务的 tracee、node 服务的 worker——SIGKILL 父进程
  /// 时内核 detach tracee（proot 的 --kill-on-exit 是用户态逻辑没机会
  /// 跑，小米真机实锤孤儿占端口）。调用方须在杀父进程**之前**用
  /// [descendantPids] 快照。
  static Future<void> killDescendants(Set<int> pids,
      {Duration wait = const Duration(seconds: 3)}) async {
    if (pids.isEmpty) return;
    for (final p in pids) {
      Process.killPid(p, ProcessSignal.sigkill);
    }
    final deadline = DateTime.now().add(wait);
    while (DateTime.now().isBefore(deadline)) {
      var anyAlive = false;
      for (final p in pids) {
        if (Directory('/proc/$p').existsSync()) {
          anyAlive = true;
          break;
        }
      }
      if (!anyAlive) return;
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
  }

  /// 对 [ports] 逐端口对账清杀（端口集口径见上）。
  static Future<PortReapReport> reap(
    List<({String kind, String name, int port})> ports,
  ) async {
    final report = PortReapReport();
    if (!Platform.isAndroid && !Platform.isLinux && !Platform.isWindows) {
      return report;
    }
    // Android 属主口径：同 uid 即本 app 进程体系（fd 反查已限定），免 cmdline
    final sameUidIsOurs = Platform.isAndroid;
    // Windows：一次 CIM 查询预取 pid→命令行（属主校验输入，避免逐 pid 起
    // PowerShell）；无候选时跳过查询省 1-2s
    Map<int, String>? winCmdlines;
    if (Platform.isWindows) {
      final candidates = <int>{};
      for (final p in ports) {
        if (await BinaryPluginManager.portBusy(p.port)) {
          candidates.addAll(await listenerPids(p.port));
        }
      }
      if (candidates.isEmpty) return report;
      winCmdlines = await _winCmdlines(candidates);
    }
    final killed = <int, String>{}; // pid -> kind（多端口同 pid 只杀一次）
    final self = _selfPid();
    for (final p in ports) {
      if (!await BinaryPluginManager.portBusy(p.port)) continue;
      final pids = await listenerPids(p.port);
      if (pids.isEmpty) {
        report.stuck.add('${p.name}：端口 ${p.port} 被其他应用占用，无权限结束');
        continue;
      }
      for (final pid in pids) {
        if (self != null && pid == self) continue;
        if (killed.containsKey(pid)) continue;
        // 属主口径见类注释：Android 同 uid 即本 app 进程体系免 cmdline
        // 校验（force 与否同口径）；Windows/Linux 必须 cmdline 含包名段
        if (!sameUidIsOurs && !_isOurs(pid, winCmdlines: winCmdlines)) {
          report.stuck.add('${p.name}：端口 ${p.port} 被其他应用占用（PID $pid）');
          continue;
        }
        if (await _kill(pid)) {
          killed[pid] = p.kind;
        } else {
          report.stuck.add('${p.name}：残留进程（PID $pid）结束失败');
        }
      }
    }
    for (final kind in killed.values) {
      if (kind == 'plugin') {
        report.pluginsKilled++;
      } else {
        report.servicesKilled++;
      }
    }
    return report;
  }

  /// 解析 /proc/net/tcp{,6} 表文本，返回监听 [port]（十进制）的 socket
  /// inode 集合。纯函数，离线可单测。行样例：
  /// `  0: 0100007F:16A8 00000000:0000 0A 00000000:00000000 00:00000000 00000000  1000        0 12345 1 ...`
  /// 字段序：sl local rem st … inode（token[9]）；st=0A 即 LISTEN。
  static Set<String> listenInodes(String tcpTable, int port) {
    final hexPort = port.toRadixString(16).toUpperCase().padLeft(4, '0');
    final out = <String>{};
    for (final line in tcpTable.split('\n')) {
      final t = line.trim().split(RegExp(r'\s+'));
      if (t.length < 10 || t[3] != '0A') continue;
      final local = t[1].split(':');
      if (local.length != 2 || local[1].toUpperCase() != hexPort) continue;
      out.add(t[9]);
    }
    return out;
  }

  /// 监听 [port] 的本 uid 进程 pid 列表（inode → fd 反查）。他 uid 进程的
  /// fd 目录不可读，天然探测不到（调用方按「无权限结束」处理）；非
  /// Android/Linux/Windows 平台恒空（探测路径不存在）。
  static Future<List<int>> listenerPids(int port) async {
    if (Platform.isWindows) return _winListenerPids(port);
    if (!Platform.isAndroid && !Platform.isLinux) return const [];
    final inodes = <String>{
      ...listenInodes(_readOrEmpty('/proc/net/tcp'), port),
      ...listenInodes(_readOrEmpty('/proc/net/tcp6'), port),
    };
    if (inodes.isEmpty) return const [];
    final socketRe = RegExp(r'^socket:\[(\d+)\]$');
    final pids = <int>[];
    for (final e in Directory('/proc').listSync()) {
      final pid = int.tryParse(e.path.split('/').last);
      if (pid == null) continue;
      List<FileSystemEntity> fds;
      try {
        fds = Directory('/proc/$pid/fd').listSync();
      } catch (_) {
        continue; // 他 uid 进程：fd 目录 EACCES
      }
      for (final fd in fds) {
        String target;
        try {
          target = File(fd.path).resolveSymbolicLinksSync();
        } catch (_) {
          continue;
        }
        final m = socketRe.firstMatch(target);
        if (m != null && inodes.contains(m.group(1))) {
          pids.add(pid);
          break;
        }
      }
    }
    return pids;
  }

  /// 属主校验：本 app spawn 的进程 executable 路径必含自身包名段
  ///（/data/user/0/com.duoyuan.heying.…/…，debug/release 同主域）。cmdline 读
  /// 不到（他 uid）= 非我属主，绝不误杀。
  /// Windows：[winCmdlines] 为 CIM 预取的 pid→命令行表——本 app 体系进程
  /// 的 exec/脚本/workDir 路径含 `com.duoyuan.heying` 段（plugins 目录/服务树），
  /// 与 Android cmdline 语义对齐；查不到的 pid 按非我属主处理
  static bool _isOurs(int pid, {Map<int, String>? winCmdlines}) {
    if (winCmdlines != null) {
      return winCmdlines[pid]?.contains('com.duoyuan.heying') ?? false;
    }
    try {
      return File('/proc/$pid/cmdline').readAsStringSync().contains('com.duoyuan.heying');
    } catch (_) {
      return false;
    }
  }

  // ===== Windows 实现（2026-10-10）：netstat 探测 + CIM 属主 + tasklist 存活 =====

  /// netstat -ano -p tcp 解析 LISTENING 行：本地地址列 `<addr>:<port>` 端口
  /// 匹配且状态 LISTENING → 尾列 PID。输出经控制台代码页（GBK）解码无碍
  /// （匹配的 token 全 ASCII）
  static Future<List<int>> _winListenerPids(int port) async {
    try {
      final r = await Process.run(
        'netstat',
        ['-ano', '-p', 'tcp'],
        stdoutEncoding: systemEncoding,
        stderrEncoding: systemEncoding,
      );
      final out = r.stdout?.toString() ?? '';
      final suffix = ':$port';
      final pids = <int>[];
      for (final line in out.split('\n')) {
        final t = line.trim().split(RegExp(r'\s+'));
        if (t.length < 5) continue;
        if (t[3].toUpperCase() != 'LISTENING') continue;
        final local = t[1];
        // [::1]:5757 / 0.0.0.0:5757 两种形态都按尾缀比对
        if (!local.endsWith(suffix)) continue;
        final pid = int.tryParse(t[4]);
        if (pid != null && pid > 0) pids.add(pid);
      }
      return pids;
    } catch (_) {
      return const [];
    }
  }

  /// 一次 CIM 查询取候选 pid 的命令行（`<pid>\t<cmdline>` 行，GBK 控制台
  /// 解码——匹配目标 com.duoyuan.heying 为 ASCII 段不受影响）。查询失败/超时
  /// 返回空表（全部按非我属主，宁可不杀）
  static Future<Map<int, String>> _winCmdlines(Set<int> candidates) async {
    try {
      final r = await Process.run(
        'powershell',
        [
          '-NoProfile',
          '-Command',
          'Get-CimInstance Win32_Process | ForEach-Object { '
              '"\$(\$_.ProcessId)`t\$(\$_.CommandLine)" }',
        ],
        stdoutEncoding: systemEncoding,
        stderrEncoding: systemEncoding,
      ).timeout(const Duration(seconds: 15));
      final out = r.stdout?.toString() ?? '';
      final map = <int, String>{};
      for (final line in out.split('\n')) {
        final i = line.indexOf('\t');
        if (i <= 0) continue;
        final pid = int.tryParse(line.substring(0, i));
        if (pid == null || !candidates.contains(pid)) continue;
        map[pid] = line.substring(i + 1);
      }
      return map;
    } catch (_) {
      return const {};
    }
  }

  /// 当前进程 pid（探测自占端口的自己场景兜底）；读不到返回 null。
  /// dart:io 顶层 `pid` 跨平台，/proc/self 仅作旧路径兼容
  static int? _selfPid() {
    try {
      return pid;
    } catch (_) {
      return null;
    }
  }

  /// 存活探测：Windows 走 tasklist（/proc 不存在）；POSIX 走 /proc
  static Future<bool> _alive(int pid) {
    if (Platform.isWindows) return _winAlive(pid);
    return Future.value(Directory('/proc/$pid').existsSync());
  }

  static bool _winAliveCached(int pid, String tasklistOut) =>
      tasklistOut.contains('"$pid"');

  static Future<bool> _winAlive(int pid) async {
    try {
      final r = await Process.run(
        'tasklist',
        ['/FI', 'PID eq $pid', '/FO', 'CSV', '/NH'],
        stdoutEncoding: systemEncoding,
      );
      return _winAliveCached(pid, r.stdout?.toString() ?? '');
    } catch (_) {
      return false;
    }
  }

  /// SIGTERM 3s 宽限 → SIGKILL 3s 确认；返回是否确认死亡。
  /// Windows：killPid(sigterm) 即 TerminateProcess 硬终止（无宽限语义），
  /// 循环仅为 tasklist 确认死亡留时间
  static Future<bool> _kill(int pid) async {
    Process.killPid(pid, ProcessSignal.sigterm);
    for (var i = 0; i < 6 && await _alive(pid); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    if (await _alive(pid)) {
      Process.killPid(pid, ProcessSignal.sigkill);
      for (var i = 0; i < 6 && await _alive(pid); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
    return !await _alive(pid);
  }

  static String _readOrEmpty(String path) {
    try {
      return File(path).readAsStringSync();
    } catch (_) {
      return '';
    }
  }
}

/// 清查结果：killed 按端口归属 kind 分计（pid 去重后计数）+ 无法处置项
///（用户可读文案，toast 附带条数、logcat 留全量）
class PortReapReport {
  int pluginsKilled = 0;
  int servicesKilled = 0;
  final List<String> stuck = [];

  bool get hasKilled => pluginsKilled + servicesKilled > 0;

  /// toast 主文案
  String get summary => hasKilled
      ? '已结束 $pluginsKilled 个插件进程、$servicesKilled 个服务进程'
      : '未发现被异常占用的端口';

  @override
  String toString() =>
      'PortReapReport(plugins=$pluginsKilled, services=$servicesKilled, '
      'stuck=${stuck.length})';
}
