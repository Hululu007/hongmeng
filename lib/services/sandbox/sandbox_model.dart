// 实验室 Linux 沙盒（PRoot）纯模型层：rootfs 镜像清单 / proot 启动
// argv·env 构建 / 环境元数据序列化。不含 IO 与进程管理（离线可单测）。
//
// 机制参考 Kelivo（AGPL-3.0，思路借鉴、代码独立实现）与 Termux PRoot
// 惯例：ptrace 用户态路径翻译，免 root；`--root-id` 假 root、
// `--link2symlink` 硬链接仿真、`-b` bind 伪挂载、`env -i` 清洁环境。

import 'package:ds_player/services/binary_plugin/binary_plugin_model.dart'
    show splitArgs;

/// 一份可安装的 rootfs 镜像（arm64；sha256 对官方发布清单钉定）
class SandboxImage {
  const SandboxImage({
    required this.id,
    required this.distro,
    required this.version,
    required this.url,
    required this.sha256,
    required this.minFreeBytes,
    this.codename = '',
  });

  final String id;
  final String distro; // alpine / ubuntu
  final String version;
  final String url;
  final String sha256;
  final int minFreeBytes;
  final String codename; // Ubuntu suite（noble 等）；alpine 置空

  // 注意是调用 distroName(distro)——裸 $distroName 插值出的是函数引用
  // （真机作业表实锤：command 显示 "Closure: ... from Function"）
  String get label => '${distroName(distro)} $version';
  String get fileName => Uri.parse(url).pathSegments.last;

  static String distroName(String distro) => switch (distro) {
        'alpine' => 'Alpine Linux',
        'ubuntu' => 'Ubuntu',
        _ => distro,
      };

  /// 镜像源变体：官方 / 清华 / 华为（Ubuntu cdimage 源镜像站加
  /// /ubuntu-cdimage 段，Alpine 同 path 只换 host——与 Kelivo 口径一致）
  Uri mirrorUri(SandboxMirror mirror) {
    final u = Uri.parse(url);
    if (mirror == SandboxMirror.official) return u;
    final host = mirror == SandboxMirror.tuna
        ? 'mirrors.tuna.tsinghua.edu.cn'
        : 'repo.huaweicloud.com';
    return u.replace(
      host: host,
      path: distro == 'ubuntu' ? '/ubuntu-cdimage${u.path}' : u.path,
    );
  }
}

enum SandboxMirror { official, tuna, huawei }

abstract final class SandboxCatalog {
  /// Alpine minirootfs：~3.5MB 压缩 / 解压 ~10MB，musl（与本体 musl
  /// python 同生态），apk add 装服务最省——默认推荐
  static const alpine = SandboxImage(
    id: 'alpine-3.22.5',
    distro: 'alpine',
    version: '3.22.5',
    url: 'https://dl-cdn.alpinelinux.org/alpine/v3.22/releases/aarch64/'
        'alpine-minirootfs-3.22.5-aarch64.tar.gz',
    sha256: '3fbc6285032ed46821b511292633d7b2a6306a2e254f590e92bdafff56cf2f70',
    minFreeBytes: 64 * 1024 * 1024,
  );

  /// Ubuntu base：~30MB 压缩 / 解压 ~250MB，glibc 全家桶（apt 生态）；
  /// 最小镜像无 busybox/curl（终端示例命令按发行版分派，见 sandbox_page）
  static const ubuntu = SandboxImage(
    id: 'ubuntu-24.04.4',
    distro: 'ubuntu',
    version: '24.04.4',
    codename: 'noble',
    url: 'https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/'
        'ubuntu-base-24.04.4-base-arm64.tar.gz',
    sha256: '04207713ece899c3740823d33690441ad3a7f0ded1101aca744e2b0f37ac7ff2',
    minFreeBytes: 600 * 1024 * 1024,
  );

  static SandboxImage byId(String id) =>
      id == ubuntu.id ? ubuntu : alpine;

  /// proot 插件（市场 binary-runtime 条目）四件套的 bin 目录内文件名
  static const execName = 'libproot_exec.so';
  static const loaderName = 'libproot_loader.so';
  static const tallocName = 'libtalloc.so';
  static const tallocSoname = 'libtalloc.so.2';
  static const shmemName = 'libandroid-shmem.so';

  /// guest 默认 PATH（Kelivo 同款：env -i 后子进程含 dpkg 都要靠它）
  static const guestPath =
      '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin';

  /// 沙盒内 DNS（Android guest 无 netd 域名通道，直写公共 DNS；
  /// frp 插件同款思路）
  static const dnsServers = ['223.5.5.5', '8.8.8.8'];
}

/// 已安装环境元数据（sandbox/env.json）
class SandboxEnvMeta {
  const SandboxEnvMeta({
    required this.imageId,
    required this.distro,
    required this.version,
    required this.installedAt,
  });

  final String imageId;
  final String distro;
  final String version;
  final DateTime installedAt;

  Map<String, dynamic> toJson() => {
        'imageId': imageId,
        'distro': distro,
        'version': version,
        'installedAt': installedAt.toIso8601String(),
      };

  static SandboxEnvMeta? fromJson(Map<String, dynamic> v) {
    final id = v['imageId']?.toString();
    final distro = v['distro']?.toString();
    if (id == null || id.isEmpty || distro == null) return null;
    return SandboxEnvMeta(
      imageId: id,
      distro: distro,
      version: v['version']?.toString() ?? '',
      installedAt:
          DateTime.tryParse(v['installedAt']?.toString() ?? '') ??
              DateTime.now(),
    );
  }
}

/// proot 启动 argv（宿主进程直跑数组，不经 shell）。
///
/// [commandTokens] 为用户命令按空白拆分后的 token（与 DsPlayer 服务
/// 「params 空白切分直传」同口径，天然防注入）；`sh -lc` + 位置参数的
/// `cd && eval` 包裹（Kelivo BASH_EVAL 同款）用于交互式整串命令，
/// [commandString] 模式走该路径；[interactive] 为长驻终端会话（裸
/// `/bin/sh` 从 stdin 逐行读执行——cd/环境变量/已装软件全程保持。
/// **勿加 -i**：无 tty 时 ash 打「can't access tty; job control turned
/// off」警告（真机实锤），且 job control 本就不可用；无 PTY 行命令运维
/// 场景全覆盖，ponytail: 升级路径 = 自写 PTY JNI，Termux 的 GPL-3 勿抄）。
List<String> buildProotArgv({
  required String exec,
  required String rootfs,
  String cwd = '/root',
  String? commandString,
  List<String> commandTokens = const [],
  Map<String, String> extraEnv = const {},
  bool interactive = false,
}) {
  assert(
      interactive
          ? (commandString == null && commandTokens.isEmpty)
          : (commandString == null || commandTokens.isEmpty),
      'interactive 会话不接命令；commandString 与 commandTokens 二选一');
  final guestEnv = <String, String>{
    'HOME': '/root',
    'PATH': SandboxCatalog.guestPath,
    'LANG': 'C.UTF-8',
    ...extraEnv,
  };
  final argv = <String>[
    exec,
    '--root-id',
    '--link2symlink',
    '--kill-on-exit',
    '-r',
    rootfs,
    '-w',
    cwd,
    '-b', '/dev',
    '-b', '/proc',
    '-b', '/sys',
    '/usr/bin/env', '-i',
    for (final e in guestEnv.entries) '${e.key}=${e.value}',
  ];
  if (interactive) {
    argv.add('/bin/sh');
  } else if (commandString != null) {
    argv.addAll([
      '/bin/sh', '-lc', 'cd -- "\$1" && eval "\$2"', 'ds', cwd, commandString,
    ]);
  } else {
    argv.addAll(commandTokens);
  }
  return argv;
}

/// 终端会话的命令回显前缀（无 PTY 无 prompt，前端回显用锚点）
const String kSandboxPrompt = 'ds@sb> ';

/// 从服务 params 反解沙盒启动命令 tokens（[buildProotArgv] 的字符串逆变换，
/// 编辑沙盒服务表单预填用）。
///
/// params 形态 = proot argv 去 exec 后空白 join（SandboxService.
/// buildServiceLaunch 生成）：锚点固定 `/usr/bin/env -i`，其后为 KEY=value
/// 环境段（HOME/PATH/LANG…），跳过连续环境项后余下即命令本体。切分口径与
/// 启动链（splitArgs 空白切分）一致——含空格 token 往返本就不被启动链
/// 支持，此处同口径不劣化。非本形态（手工 add 的服务等）返回 null，
/// 调用方降级空填让用户重输。
List<String>? parseSandboxLaunchCommand(String params) {
  const anchor = '/usr/bin/env -i ';
  final at = params.indexOf(anchor);
  if (at < 0) return null;
  final tokens = splitArgs(params.substring(at + anchor.length));
  final envRe = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*=');
  var i = 0;
  while (i < tokens.length && envRe.hasMatch(tokens[i])) {
    i++;
  }
  final cmd = tokens.sublist(i);
  return cmd.isEmpty ? null : cmd;
}

/// proot 宿主侧环境变量：loader 指定 / tmp 目录 / 动态库查找路径
///（libtalloc.so.2 暂存在 [tmpDir]，插件 bin 目录提供 libandroid-shmem）
Map<String, String> buildProotEnv({
  required String loader,
  required String tmpDir,
  required String libDir,
}) => {
      'PROOT_LOADER': loader,
      'PROOT_TMP_DIR': tmpDir,
      'TMPDIR': tmpDir,
      'LD_LIBRARY_PATH': '$tmpDir:$libDir',
    };

/// 沙盒内软件包源（apk/apt）备选镜像（2026-10-17 用户拍板：内部源
/// 不定死、界面可选、偏好记忆；**保留原生官方源通道**——国内镜像全坏
/// 时可切回（官方源需自备网络/梯子））。**默认华为云**（用户真机实证：
/// 清华源对 apk 的 fetch 请求返回拒绝（Permission denied），华为云一键
/// 装三件套跑通——2026-10-17 用户拍板华为为默认、清华降级为备选）。
/// 国内四站 host 对 Alpine 与 Ubuntu 同站同规（alpine 直挂根、ubuntu 走
/// /ubuntu-ports）；official 特殊：Alpine=dl-cdn.alpinelinux.org，
/// Ubuntu=ports.ubuntu.com（http，与官方 ubuntu.sources 一致）
enum SandboxAptMirror {
  huawei('华为云', 'repo.huaweicloud.com'),
  tuna('清华', 'mirrors.tuna.tsinghua.edu.cn'),
  aliyun('阿里云', 'mirrors.aliyun.com'),
  ustc('中科大', 'mirrors.ustc.edu.cn'),
  official('原生（官方源，需自备网络/梯子）', 'dl-cdn.alpinelinux.org');

  const SandboxAptMirror(this.label, this.host);

  final String label;
  final String host;

  /// 缺省/未知回落到默认源（华为云）
  static SandboxAptMirror fromName(String? n) =>
      values.firstWhere((m) => m.name == n, orElse: () => huawei);
}

/// Alpine apk 换源内容（main + community）
String alpineRepositories(SandboxAptMirror m) => '''
https://${m.host}/alpine/v3.22/main
https://${m.host}/alpine/v3.22/community
''';

/// Ubuntu apt 换源内容（ubuntu-ports——arm64 属 ports 体系；deb822
/// 格式，与官方 ubuntu.sources 同构）。官方 ports.ubuntu.com 在国内多数
/// 网络下慢/不稳，首次 `apt update` 即是用户首个命令，必须顺畅。
String ubuntuSources(String codename, SandboxAptMirror m) {
  // official 特判：官方 ports 走 http（与官方 ubuntu.sources 一致）
  final uri = m == SandboxAptMirror.official
      ? 'http://ports.ubuntu.com/ubuntu-ports/'
      : 'https://${m.host}/ubuntu-ports/';
  return '''
Types: deb
URIs: $uri
Suites: $codename $codename-updates $codename-backports
Components: main universe restricted multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

Types: deb
URIs: $uri
Suites: $codename-security
Components: main universe restricted multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
''';
}

/// 沙盒服务在 ServiceManager 的过滤口径：executable 引用 proot 插件
bool isSandboxService(String executable) =>
    executable.contains('__plugin:proot__');

/// 解析运行环境探针输出（echo "PY:$(python3 --version)" 等三行）→
/// 名称到大版本号（x.y）的映射；未装/解析不出的项为 null。
/// 输出形态实样：`PY:Python 3.12.15` / `NODE:v20.19.1` /
/// `PHP:PHP 8.3.27 (cli) (built: ...)`（纯函数便于单测）
Map<String, String?> parseRuntimeVersions(List<String> lines) {
  final out = <String, String?>{'python': null, 'node': null, 'php': null};
  final re = RegExp(r'(\d+)\.(\d+)');
  for (final raw in lines) {
    final t = raw.trim();
    final String key;
    if (t.startsWith('PY:')) {
      key = 'python';
    } else if (t.startsWith('NODE:')) {
      key = 'node';
    } else if (t.startsWith('PHP:')) {
      key = 'php';
    } else {
      continue;
    }
    final m = re.firstMatch(t);
    if (m != null) out[key] = '${m.group(1)}.${m.group(2)}';
  }
  return out;
}
