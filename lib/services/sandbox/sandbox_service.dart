import 'dart:async';
import 'dart:convert' show LineSplitter, Utf8Decoder;
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:ds_player/services/binary_plugin/binary_plugin_manager.dart'
    show BinaryPluginManager;
import 'package:ds_player/services/sandbox/sandbox_model.dart';
import 'package:ds_player/services/sandbox/tar_gz_extractor.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path_provider/path_provider.dart';

/// 实验室 Linux 沙盒：rootfs 安装器 + proot 执行封装（Android 专用，
/// 桌面有真环境不进实验室）。
///
/// 目录布局（sandbox 基目录 = 应用 support 目录下的 `sandbox/`）：
/// rootfs/（当前环境）、staging/（安装中）、downloads/（镜像缓存）、
/// tmp/（proot 暂存目录）、env.json（环境元数据，rootfs 就绪的判据）。
/// 安装/修补全是低频一次性路径，IO 一律用同步版本（无热路径）。
abstract final class SandboxService {
  static Future<Directory> baseDir() async {
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}/sandbox');
  }

  static Future<Directory> rootfsDir() async =>
      Directory('${(await baseDir()).path}/rootfs');

  static Future<Directory> stagingDir() async =>
      Directory('${(await baseDir()).path}/staging');

  static Future<Directory> downloadsDir() async =>
      Directory('${(await baseDir()).path}/downloads');

  static Future<Directory> tmpDir() async =>
      Directory('${(await baseDir()).path}/tmp');

  static Future<File> metaFile() async =>
      File('${(await baseDir()).path}/env.json');

  /// 已安装环境元数据；未装返回 null（env.json 在 rootfs 就绪后才写入，
  /// 是唯一判据——半途安装不留此文件）
  static Future<SandboxEnvMeta?> meta() async {
    try {
      final f = await metaFile();
      if (!f.existsSync()) return null;
      final v = JsonUtils.parseMap(f.readAsStringSync());
      if (v == null) return null;
      return SandboxEnvMeta.fromJson(v);
    } catch (e) {
      debugPrint('[sandbox] meta read failed: $e');
      return null;
    }
  }

  // ============ proot 运行时定位 ============

  /// proot 插件四件套所在 bin 目录；插件未装返回 null。
  /// 插件目录 = support 下 `plugins/proot/bin/`（binary-runtime 整包
  /// 落盘，bin/ 下 ELF 安装期已补执行位）
  static Future<String?> prootBinDir() async {
    final dir = await BinaryPluginManager.pluginDir('proot');
    final exec = File('${dir.path}/bin/${SandboxCatalog.execName}');
    return exec.existsSync() ? '${dir.path}/bin' : null;
  }

  /// 暂存 libtalloc.so → tmp/libtalloc.so.2（proot DT_NEEDS 是 SONAME
  /// libtalloc.so.2，插件里按 Android 打包规范存为 .so；放可写 tmp 而非
  /// 改插件目录——插件覆盖安装会清掉非 config 文件）
  static Future<void> _stageTalloc(String binDir) async {
    final tmp = await tmpDir();
    tmp.createSync(recursive: true);
    final src = File('$binDir/${SandboxCatalog.tallocName}');
    if (!src.existsSync()) return;
    final dst = File('${tmp.path}/${SandboxCatalog.tallocSoname}');
    if (dst.existsSync() && dst.lengthSync() == src.lengthSync()) return;
    src.copySync(dst.path);
  }

  // ============ 安装 ============

  /// 下载镜像 → sha256 校验 → tar 解压 staging → patch → 原子切换。
  /// [onProgress] 收 (phase, 0~1)；phase 文案直接给 UI 展示。
  /// ponytail: 下载无断点续传（Alpine 3.5MB/Ubuntu 30MB 量级失败重下
  /// 可接受；要续传时按 .part + Range 请求补），失败自动清残档。
  static Future<void> install(
    SandboxImage image,
    SandboxMirror mirror, {
    void Function(String phase, double? progress)? onProgress,
  }) async {
    final base = await baseDir();
    final staging = await stagingDir();
    final downloads = await downloadsDir();
    downloads.createSync(recursive: true);
    final archive = File('${downloads.path}/${image.fileName}');

    onProgress?.call('下载 ${image.label}', null);
    if (!archive.existsSync() ||
        await _sha256OfFile(archive) != image.sha256) {
      try {
        await _download(image.mirrorUri(mirror), archive,
            (p) => onProgress?.call('下载 ${image.label}', p));
      } catch (e) {
        if (archive.existsSync()) archive.deleteSync();
        rethrow;
      }
      final digest = await _sha256OfFile(archive);
      if (digest != image.sha256) {
        archive.deleteSync();
        throw '镜像校验失败（sha256 不符），请重试或换镜像源';
      }
    }

    onProgress?.call('解压中', null);
    if (staging.existsSync()) {
      staging.deleteSync(recursive: true);
    }
    staging.createSync(recursive: true);
    // 自研流式解压：toybox tar 对绝对路径硬链接解析失败（Android 9 实锤）、
    // archive 包把 hardlink 落成空文件（busybox 体系静默全废），见
    // TarGzExtractor 头注释
    var entryCount = 0;
    final (_, executables) = await TarGzExtractor.extract(
      archive,
      staging,
      onEntry: (n) {
        // 进度按条目数近似（官方 minirootfs 条目数稳定：alpine ~1300）
        final total = image.distro == 'alpine' ? 1300 : 25000;
        if (n % 50 == 0 || n == total) {
          onProgress?.call(
              '解压中', (n / total).clamp(0.0, 0.99));
        }
        entryCount = n;
      },
    );
    debugPrint('[sandbox] extracted $entryCount entries, '
        '${executables.length} executables');
    // 注意用 Link 感知检查：bin/sh 是指向 guest 视角 /bin/busybox 的
    // 符号链接，File.existsSync 会 follow 到宿主根下误判不存在
    if (!Link('${staging.path}/bin/sh').existsSync() &&
        !File('${staging.path}/bin/sh').existsSync()) {
      throw '镜像内容异常（缺 /bin/sh），请重试';
    }
    // 批量补执行位：Dart 建文件无 x 位，rootfs 内 bin/lib 无 x 则 guest
    // 内 execve EACCES
    debugPrint('[sandbox] chmod ${executables.length} files...');
    await _chmodBatch(staging.path, executables);
    debugPrint('[sandbox] chmod done');

    onProgress?.call('配置环境', null);
    await _patchRootfs(image, staging);
    debugPrint('[sandbox] patched');

    // 原子切换：旧环境直接删（staging 已验证完整；Kelivo 的
    // previous-rootfs 双 rename 恢复链对本地重装场景是过度设计）
    final rootfs = await rootfsDir();
    if (rootfs.existsSync()) {
      rootfs.deleteSync(recursive: true);
    }
    base.createSync(recursive: true);
    staging.renameSync(rootfs.path);
    debugPrint('[sandbox] renamed to rootfs');
    (await metaFile()).writeAsStringSync(
      JsonUtils.encode(SandboxEnvMeta(
        imageId: image.id,
        distro: image.distro,
        version: image.version,
        installedAt: DateTime.now(),
      ).toJson()),
      flush: true,
    );
    if (downloads.existsSync()) {
      try {
        downloads.deleteSync(recursive: true);
      } catch (_) {}
    }
    onProgress?.call('完成', 1);
  }

  /// 批量补执行位：走 kernel_plugin 的 MethodChannel chmod（binary 插件
  /// 安装同通道）。Dart 建文件无 x 位，rootfs 内 bin/lib 无 x 则 guest 内
  /// execve EACCES。单文件调用 ×N 一次性安装毫秒级完成（实测 Alpine 21
  /// 个 31ms），无需分批优化
  static Future<void> _chmodBatch(String root, List<String> relPaths) async {
    for (final p in relPaths) {
      await BinaryPluginManager.ensureExecutable('$root/$p');
    }
  }

  /// rootfs 修补：DNS / hosts / Android 网络 GID / apk 国内源
  static Future<void> _patchRootfs(SandboxImage image, Directory rootfs) async {
    final etc = Directory('${rootfs.path}/etc')..createSync(recursive: true);
    // DNS：Android guest 拿不到 netd 域名服务，直写公共 DNS
    File('${etc.path}/resolv.conf').writeAsStringSync(
      '${[for (final d in SandboxCatalog.dnsServers) 'nameserver $d'].join('\n')}'
      '\noptions edns0 trust-ad\n',
      flush: true,
    );
    File('${etc.path}/hosts').writeAsString(
      '127.0.0.1 localhost localhost.localdomain\n'
      '::1 localhost ip6-localhost ip6-loopback\n',
      flush: true,
    );
    // Android 网络 GID（3003=inet）：guest 内部分程序校验组成员才建 socket
    final group = File('${etc.path}/group');
    final groupText = group.existsSync() ? group.readAsStringSync() : '';
    if (!groupText.contains('android_gid_3003') &&
        !groupText.contains('x:3003:')) {
      group.writeAsStringSync(
        '${groupText.isEmpty ? '' : '$groupText\n'}android_inet:x:3003:\n',
        flush: true,
      );
    }
    _writeDomesticSources(
        etc, image, SandboxAptMirror.fromName(Pref.sandboxAptMirror));
    // 沙盒 tmp 目录（PROOT_TMP_DIR/TMPDIR 同址）
    (await tmpDir()).createSync(recursive: true);
  }

  /// 国内软件源写入（供安装期修补与界面切换共用，幂等重写）：
  /// Alpine → apk 源；Ubuntu → ubuntu-ports deb822（覆盖官方
  /// ubuntu.sources——官方 ports 国内多数网络慢/不稳，首用 apt update
  /// 即撞墙）。镜像站由 [mirror] 指定（界面可选、偏好由调用侧持久化）
  static void _writeDomesticSources(
      Directory etc, SandboxImage image, SandboxAptMirror mirror) {
    if (image.distro == 'alpine') {
      File('${etc.path}/apk/repositories')
        ..createSync(recursive: true)
        ..writeAsStringSync(alpineRepositories(mirror), flush: true);
    } else if (image.distro == 'ubuntu') {
      final sources = Directory('${etc.path}/apt/sources.list.d')
        ..createSync(recursive: true);
      File('${sources.path}/ubuntu.sources').writeAsStringSync(
        ubuntuSources(image.codename.isEmpty ? 'noble' : image.codename, mirror),
        flush: true,
      );
    }
  }

  /// 应用国内软件源（界面「切换国内软件源」与安装期修补共用入口）：
  /// [mirror] 缺省读偏好 [Pref.sandboxAptMirror]（2026-10-17 用户拍板：
  /// 内部源不定死清华，界面可选且记住）
  static Future<void> applyDomesticMirrors({SandboxAptMirror? mirror}) async {
    final meta = await SandboxService.meta();
    if (meta == null) throw '请先安装沙盒环境';
    final rootfs = await rootfsDir();
    if (!rootfs.existsSync()) throw '沙盒环境未就绪';
    final m = mirror ?? SandboxAptMirror.fromName(Pref.sandboxAptMirror);
    final etc = Directory('${rootfs.path}/etc')..createSync(recursive: true);
    _writeDomesticSources(etc, SandboxCatalog.byId(meta.imageId), m);
  }

  /// 一键装运行环境三件套（Python/pip、Node.js/npm、PHP，2026-10-17
  /// 用户拍板）：先幂等重写国内源（老环境兜底）再装包。流式回传输出行；
  /// 长任务不限时（timeout 0），中断走 [stopCurrent]。
  /// - Alpine：php83 包名对应锁定镜像 v3.22（php 8.3）；
  /// - Ubuntu：DEBIAN_FRONTEND 非交互防 tzdata 配置提示卡死。
  static Future<void> installRuntimes({
    required void Function(String line) onLine,
  }) async {
    final meta = await SandboxService.meta();
    if (meta == null) throw '请先安装沙盒环境';
    onLine('== 步骤 1/2：确保国内软件源 ==');
    await applyDomesticMirrors();
    onLine('软件源已就绪（国内镜像）');
    onLine('== 步骤 2/2：安装 Python / Node.js / PHP ==');
    final cmd = meta.distro == 'ubuntu'
        ? 'export DEBIAN_FRONTEND=noninteractive; '
            'apt-get update -qq && apt-get install -y -qq '
            '--no-install-recommends python3 python3-pip nodejs npm php-cli'
        // Alpine php83 的可执行名带版本后缀（php83），补 php 符号链接
        // 兑现「php 可直接用」；ln -sf 幂等
        : 'apk add --no-cache python3 py3-pip nodejs npm php83 '
            '&& ln -sf /usr/bin/php83 /usr/bin/php';
    final code = await runCommand(
      cmd,
      onLine: (line, _) => onLine(line),
      timeout: Duration.zero,
    );
    if (code != 0) {
      throw '安装失败（exit $code）——可在终端手动排查，或点重试';
    }
    onLine('== 完成 ==');
  }

  /// 流式 sha256（crypto Hash 本身是 StreamTransformer）
  static Future<String> _sha256OfFile(File f) async =>
      (await sha256.bind(f.openRead()).first).toString();

  /// 裸 HttpClient 流式下载（源脚本下载同款纪律：不走 T4Request.dio，
  /// 二进制流直写文件）。ponytail: 单线程单连接，镜像源测速选优不做
  ///（用户手动换源即可）。
  static Future<void> _download(
    Uri uri,
    File dest,
    void Function(double? progress)? onProgress,
  ) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final req = await client.getUrl(uri);
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) {
        throw '下载失败：HTTP ${res.statusCode}';
      }
      final total = res.contentLength < 0 ? null : res.contentLength;
      final sink = dest.openWrite();
      var done = 0;
      try {
        await for (final chunk in res) {
          sink.add(chunk);
          done += chunk.length;
          if (total != null && total > 0) {
            onProgress?.call(done / total);
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
    } finally {
      client.close(force: true);
    }
  }

  /// 探测沙盒内运行环境三件套（环境卡 tag 展示用，2026-10-17 用户拍板：
  /// 一眼可见「环境就绪」，免重复点一键装）。单次 proot 起停 + 三条
  /// --version（实测 ~1s），任何失败静默返回全 null（展示为灰色 tag）
  static Future<Map<String, String?>> probeRuntimes() async {
    final lines = <String>[];
    try {
      final code = await runCommand(
        r'echo "PY:$(python3 --version 2>/dev/null)"; '
        r'echo "NODE:$(node --version 2>/dev/null)"; '
        r'echo "PHP:$(php --version 2>/dev/null | head -1)"',
        onLine: (line, _) => lines.add(line),
        timeout: const Duration(seconds: 20),
      );
      if (code != 0) return parseRuntimeVersions(const []);
    } catch (e) {
      debugPrint('[sandbox] probeRuntimes failed: $e');
      return parseRuntimeVersions(const []);
    }
    return parseRuntimeVersions(lines);
  }

  static Future<void> uninstall() async {
    final base = await baseDir();
    if (base.existsSync()) {
      base.deleteSync(recursive: true);
    }
  }

  // ============ 执行 ============

  /// 当前在途命令（单飞行模型，与 OneShotRunner 同口径）
  static Process? _current;

  /// 杀当前在途命令；无在途返回 false
  static bool stopCurrent() {
    final p = _current;
    if (p == null) return false;
    p.kill(ProcessSignal.sigkill);
    return true;
  }

  /// 一次性命令：整串经 sh -lc 包裹执行（cd && eval，位置参数防注入），
  /// 流式回传输出行；[timeout] 到点杀树（0 = 不限时，靠 [stopCurrent]）。
  /// 返回退出码（超时/被杀 = -1）。
  static Future<int> runCommand(
    String command, {
    required void Function(String line, bool isStderr) onLine,
    Duration timeout = Duration.zero,
    String cwd = '/root',
  }) async {
    final procs = await _resolveProot();
    if (procs == null) throw 'proot 插件未安装或环境未就绪';
    final argv = buildProotArgv(
      exec: procs.exec,
      rootfs: procs.rootfs,
      cwd: cwd,
      commandString: command,
    );
    return _runArgv(argv, procs.env,
        onLine: onLine, timeout: timeout, workDir: procs.rootfsParent);
  }

  /// 服务模式启动参数（ServiceManager 消费）：argv 去掉首项 exec、
  /// 命令以 token 直拼（与服务 params 空白切分口径一致，无嵌套引号）。
  /// 返回 (params 片段, 展开后的 env, proot 进程工作目录)。
  static Future<(String, Map<String, String>, String)> buildServiceLaunch(
    List<String> commandTokens, {
    String cwd = '/root',
  }) async {
    final procs = await _resolveProot();
    if (procs == null) throw 'proot 插件未安装或环境未就绪';
    final argv = buildProotArgv(
      exec: procs.exec,
      rootfs: procs.rootfs,
      cwd: cwd,
      commandTokens: commandTokens,
    );
    // env 值在此刻展开为绝对路径写入（ServiceConfig 的 __plugin: 占位符
    // 只锚定串首，LD_LIBRARY_PATH 双路径无法整段用占位符）；插件目录
    // 路径与版本无关，重装不漂移——服务导出到其他设备失效属已知边界
    return (argv.sublist(1).join(' '), procs.env, procs.rootfsParent);
  }

  static Future<_ProotResolved?> _resolveProot() async {
    final binDir = await prootBinDir();
    if (binDir == null) return null;
    final rootfs = await rootfsDir();
    if (!rootfs.existsSync()) return null;
    await _stageTalloc(binDir);
    final tmp = await tmpDir();
    return _ProotResolved(
      exec: '$binDir/${SandboxCatalog.execName}',
      rootfs: rootfs.path,
      rootfsParent: rootfs.parent.path,
      env: buildProotEnv(
        loader: '$binDir/${SandboxCatalog.loaderName}',
        tmpDir: tmp.path,
        libDir: binDir,
      ),
    );
  }

  // ============ 长驻终端会话（无 PTY 行协议） ============

  /// 启动交互会话：长驻 `proot … /bin/sh -i`，stdin 保持打开。会话内
  /// cd/环境变量/已装软件全部保持；[write] 喂命令行、输出经 [onLine]
  /// 持续回传。页面退出/用户停止时 [close]（--kill-on-exit 清理 tracee）。
  static Future<SandboxSession?> startSession({
    required void Function(String line, bool isStderr) onLine,
  }) async {
    final procs = await _resolveProot();
    if (procs == null) return null;
    final argv = buildProotArgv(
      exec: procs.exec,
      rootfs: procs.rootfs,
      interactive: true,
    );
    final proc = await Process.start(
      argv.first,
      argv.sublist(1),
      workingDirectory: procs.rootfsParent,
      environment: procs.env,
      includeParentEnvironment: false,
    );
    final session = SandboxSession._(proc, onLine).._start();
    return session;
  }

  static Future<int> _runArgv(
    List<String> argv,
    Map<String, String> env, {
    required void Function(String, bool) onLine,
    required Duration timeout,
    required String workDir,
  }) async {
    final proc = await Process.start(
      argv.first,
      argv.sublist(1),
      workingDirectory: workDir,
      environment: env,
      includeParentEnvironment: false,
    );
    _current = proc;
    Timer? killer;
    if (timeout > Duration.zero) {
      killer = Timer(timeout, () => proc.kill(ProcessSignal.sigkill));
    }
    final outs = [
      proc.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen((l) => onLine(l, false))
          .asFuture<void>(),
      proc.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen((l) => onLine(l, true))
          .asFuture<void>(),
    ];
    final code = await proc.exitCode;
    killer?.cancel();
    if (_current == proc) _current = null;
    for (final f in outs) {
      try {
        await f.timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    return code;
  }
}

class _ProotResolved {
  const _ProotResolved({
    required this.exec,
    required this.rootfs,
    required this.rootfsParent,
    required this.env,
  });
  final String exec;
  final String rootfs;
  final String rootfsParent;
  final Map<String, String> env;
}

/// 长驻沙盒 shell 会话（行协议，无 PTY）：进程 + 双流订阅 + stdin 喂行。
/// close() 后 onLine 不再触发；进程退出码经 onExit 回调（页面刷新态用）。
class SandboxSession {
  SandboxSession._(this._proc, this._onLine)
      : _outSub = _proc.stdout
            .transform(const Utf8Decoder(allowMalformed: true))
            .transform(const LineSplitter())
            .listen((l) => _onLine(l, false)),
        _errSub = _proc.stderr
            .transform(const Utf8Decoder(allowMalformed: true))
            .transform(const LineSplitter())
            .listen((l) => _onLine(l, true));

  final Process _proc;
  final void Function(String, bool) _onLine;
  final StreamSubscription<String> _outSub;
  final StreamSubscription<String> _errSub;
  bool _closed = false;

  int get pid => _proc.pid;
  bool get isClosed => _closed;

  void _start() {
    _proc.exitCode.whenComplete(() {
      _closed = true;
      _onLine('（会话已退出）', false);
    });
  }

  /// 往会话 stdin 写一行命令（sh 读取执行；引号语义由 sh 解析）
  void write(String command) {
    if (_closed) return;
    _proc.stdin
      ..writeln(command)
      ..flush();
  }

  /// 结束会话：SIGKILL 进程树（proot --kill-on-exit 清 tracee）
  void close() {
    if (_closed) return;
    _proc.kill(ProcessSignal.sigkill);
    _outSub.cancel();
    _errSub.cancel();
    _closed = true;
  }
}
