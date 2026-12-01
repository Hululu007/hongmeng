import 'dart:convert' show jsonDecode;
import 'dart:io' show Platform;

/// 二进制插件（binary plugin）纯模型层：plugin.json 解析 / config.json
/// 用户配置 / 参数拆分 / 平台二进制选择 / 魔数校验 / 端口解析。
/// 不含 IO 与进程管理（docs/plugin/BINARY-PLUGIN-DESIGN.md §二·四）。
///
/// 包元数据（plugin.json，随包升级覆盖）与用户配置（config.json，
/// 升级不覆盖）分离；config 首次从包默认值派生。

/// 运行状态机：stopped / starting / running / unhealthy / crashed
/// （探活超时→unhealthy 不杀进程；退出码≠0→crashed）
enum BinaryPluginStatus { stopped, starting, running, unhealthy, crashed }

/// 描述文案（卡片 hints 行共用口径）
String binaryStatusText(BinaryPluginStatus s) => switch (s) {
      BinaryPluginStatus.stopped => '服务已停止',
      BinaryPluginStatus.starting => '服务启动中…',
      BinaryPluginStatus.running => '服务运行中',
      BinaryPluginStatus.unhealthy => '服务探活超时（进程存活但无响应）',
      BinaryPluginStatus.crashed => '服务异常退出',
    };

/// 包内 plugin.json（runtime=="binary" 单服务 / "binary-runtime" 运行时）解析结果
class BinaryPluginInfo {
  final String name;
  final String title;
  final String version;
  final String desc;
  final String author;

  /// 类别（docs/plugin/SERVICES-DESIGN.md §1.2）：false = 单服务插件
  ///（runtime=="binary"，一插件即一服务，插件卡直接配置启停）；
  /// true = 运行时插件（runtime=="binary-runtime"，本身不启动服务，
  /// 供「服务」页引用承载 N 个服务实例，插件卡动作收归服务页）
  final bool isRuntime;

  /// native-lib 插件（runtime=="native-lib"，PC 拆包
  /// PC-NATIVE-PLUGIN-SPLIT-DESIGN §三）：宿主进程内 FFI 按路径 dlopen 的
  /// dll 载体（qjs-win/mpv-win）。复用 binary 安装/校验/落盘全套，但
  /// 不建服务卡、不进服务表单运行时选择——由内核/引擎面板消费
  final bool isNativeLib;

  /// 包默认启动参数（如 `-port 5575`）
  final String params;

  /// 包默认环境变量
  final Map<String, String> env;

  /// 平台 → 二进制相对路径（bin/ 相对或包根裸名，导入时解析）
  final Map<String, String> binaries;

  /// 探活类型：http / tcp；null = 未声明（进程存活即健康）
  final String? healthType;

  /// 探活路径（http 用，如 `/`）
  final String healthPath;

  /// 探活/展示端口（portField 解析失败时的兜底）
  final int? healthPort;

  /// 单次探活超时（ms）
  final int healthTimeoutMs;

  /// 端口参数名（如 `-port`），从启动参数解析实际端口
  final String portField;

  /// pyRuntime.pythonBin（Python 运行时插件专用）：包内 python 解释器
  /// 二进制相对路径（如 `bin/python3.12`）。binaries.android 是动态加载器
  ///（ld-musl），直接执行它会挂起——编程调试跑脚本必须走此字段。
  final String pyBin;

  const BinaryPluginInfo({
    required this.name,
    this.title = '',
    this.version = '',
    this.desc = '',
    this.author = '',
    this.isRuntime = false,
    this.isNativeLib = false,
    this.params = '',
    this.env = const {},
    this.binaries = const {},
    this.healthType,
    this.healthPath = '/',
    this.healthPort,
    this.healthTimeoutMs = 3000,
    this.portField = '',
    this.pyBin = '',
  });

  bool get hasHealthCheck => healthType == 'http' || healthType == 'tcp';

  /// 卡片标题（缺省回退 name）
  String get displayTitle => title.isNotEmpty ? title : name;

  /// 解析 plugin.json；runtime 词表（binary / binary-runtime / native-lib）
  /// 之外或无法解析返回 null
  static BinaryPluginInfo? parse(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final v = _jsonMap(raw);
    if (v == null) return null;
    final runtime = v['runtime']?.toString();
    final isNativeLib = runtime == 'native-lib';
    final isRuntime = switch (runtime) {
      'binary' => false,
      'binary-runtime' => true,
      _ => null,
    };
    if (isRuntime == null && !isNativeLib) return null;
    final name = v['name']?.toString() ?? '';
    if (name.isEmpty) return null;
    return BinaryPluginInfo(
      name: name,
      title: v['title']?.toString() ?? '',
      version: v['version']?.toString() ?? '',
      desc: v['desc']?.toString() ?? '',
      author: v['author']?.toString() ?? '',
      isRuntime: isRuntime ?? false,
      isNativeLib: isNativeLib,
      params: v['params']?.toString() ?? '',
      env: _stringMap(v['env']),
      binaries: _stringMap(v['binaries']),
      healthType: v['healthCheck'] is Map
          ? (v['healthCheck'] as Map)['type']?.toString()
          : null,
      healthPath: v['healthCheck'] is Map
          ? ((v['healthCheck'] as Map)['path']?.toString() ?? '/')
          : '/',
      healthPort: v['healthCheck'] is Map
          ? int.tryParse((v['healthCheck'] as Map)['port']?.toString() ?? '')
          : null,
      healthTimeoutMs: v['healthCheck'] is Map
          ? int.tryParse(
                  (v['healthCheck'] as Map)['timeoutMs']?.toString() ?? '') ??
              3000
          : 3000,
      portField: v['portField']?.toString() ?? '',
      pyBin: v['pyRuntime'] is Map
          ? ((v['pyRuntime'] as Map)['pythonBin']?.toString() ?? '')
          : '',
    );
  }

  /// 平台键映射（dart:io operatingSystem → binaries 键）；
  /// 未知平台（macos 等）返回 null = 不支持二进制插件
  static String? platformKeyOf(String os) => switch (os) {
        'android' => 'android',
        'windows' => 'win32',
        'linux' => 'linux',
        _ => null,
      };

  static String? platformKey() => platformKeyOf(Platform.operatingSystem);

  /// 目标平台的二进制相对路径；未声明返回 null。
  /// **归一口径（2026-10-09 win 包实锤）**：Android 包声明值是 bin/ 相对名
  ///（如 node24-arm64），win 包是包根相对名（如 bin/node.exe）——两种
  /// 官方布局都在 binary-runtime 语义内。本方法统一归一为 **bin/ 相对名**
  ///（剥 bin/ 前缀），消费端（落盘 `bin/<rel>` / 启动解析 / 表单回填
  /// `__plugin:x__/bin/<rel>`）恒按单一布局工作
  String? resolveBinary(String platform) {
    final rel = binaries[platform];
    if (rel == null || rel.isEmpty) return null;
    var r = rel.replaceAll('\\', '/');
    if (r.startsWith('bin/')) r = r.substring('bin/'.length);
    return r;
  }

  /// 逻辑运行时角色与已装实体名的双形态互认（PC-PLUGIN-DESIGN §4.4：
  /// win 包独立 id `nodejs-win`/`php-win`/`python-win`；Android 包名
  /// `nodejs`/`php`/`python` 无后缀）。[role] = 逻辑名（无后缀形态），
  /// [name] = 实体名（扫描结果的 name），两种形态等价
  static bool matchesRuntimeRole(String name, String role) =>
      name == role || name == '$role-win';

  /// 当前平台的二进制相对路径（PC-PLUGIN-DESIGN §4.6-1 统一分叉，原
  /// `resolveBinary('android')` 硬编码调用点一律换此方法）：platformKey
  /// 命中优先；未声明回落首个声明项——fallback 与主路径同口径归一
  /// （剥 bin/ 前缀，双布局声明都不拼出 bin/bin 死路径），平台正确性以
  /// 安装期 validatePackage 的平台键终判为准
  String? resolveBinaryForCurrentPlatform() {
    final key = platformKey();
    if (key != null) {
      final rel = resolveBinary(key);
      if (rel != null) return rel;
    }
    for (final v in binaries.values) {
      if (v.isEmpty) continue;
      final r = v.replaceAll('\\', '/');
      return r.startsWith('bin/') ? r.substring('bin/'.length) : r;
    }
    return null;
  }

  /// 从启动参数解析实际端口：portField（如 `-port`）后的整数 token 优先，
  /// 兜底 healthCheck.port。改参 `-port 58080` 后探活/展示都跟 params 走。
  int? resolvePort(String effectiveParams) {
    final field = portField.trim();
    if (field.isNotEmpty) {
      final args = splitArgs(effectiveParams);
      for (var i = 0; i < args.length - 1; i++) {
        if (args[i] == field) {
          final p = int.tryParse(args[i + 1]);
          if (p != null && p > 0 && p < 65536) return p;
        }
      }
    }
    return healthPort;
  }
}

/// 用户配置（config.json，编辑配置动作读写；升级/重装不覆盖）
class BinaryConfig {
  /// 生效启动参数（覆盖包默认）
  final String params;

  /// 生效环境变量（merge 覆盖包默认）
  final Map<String, String> env;

  /// 「启动服务时自动运行」（网关启动钩子消费）
  final bool autoStart;

  /// 用户备注（缺省 = 包 desc）
  final String desc;

  const BinaryConfig({
    this.params = '',
    this.env = const {},
    this.autoStart = false,
    this.desc = '',
  });

  /// 首次派生：包默认值 + autoStart=false（导入后需手动启动一次）
  static BinaryConfig deriveFrom(BinaryPluginInfo info) => BinaryConfig(
        params: info.params,
        env: info.env,
        autoStart: false,
        desc: info.desc,
      );

  /// 解析 config.json；字段缺失回退包默认值（env 键存在但为空 = 用户
  /// 显式清空，保留空——「没存过」与「存过为空」语义分离）
  static BinaryConfig parse(String? raw, {required BinaryPluginInfo fallback}) {
    final v = _jsonMap(raw);
    if (v == null) return deriveFrom(fallback);
    return BinaryConfig(
      params: v['params']?.toString() ?? fallback.params,
      env: v.containsKey('env') ? _stringMap(v['env']) : fallback.env,
      autoStart: v['autoStart'] == true,
      desc: v['desc']?.toString() ?? fallback.desc,
    );
  }

  Map<String, dynamic> toJson() =>
      {'params': params, 'env': env, 'autoStart': autoStart, 'desc': desc};
}

/// 启动参数拆分：空白切分，不经 shell（Process.start 直传，防注入口径）
List<String> splitArgs(String params) =>
    params.trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();

/// ELF 魔数（7F 45 4C 46）
bool isElfMagic(List<int> b) =>
    b.length >= 4 && b[0] == 0x7F && b[1] == 0x45 && b[2] == 0x4C && b[3] == 0x46;

/// PE 魔数（MZ）
bool isPeMagic(List<int> b) => b.length >= 2 && b[0] == 0x4D && b[1] == 0x5A;

/// 平台二进制魔数校验（android/linux=ELF，win32=MZ）
bool magicMatches(String platform, List<int> b) =>
    platform == 'win32' ? isPeMagic(b) : isElfMagic(b);

/// 条目名是否含路径穿越（任意一段为 `..`）
bool hasPathTraversal(String name) =>
    name.replaceAll('\\', '/').split('/').any((seg) => seg == '..');

/// 管理事件（状态流转/启停/探活结果；stdout 行不逐条发，避免 UI 重建风暴）
class BinaryPluginEvent {
  final String name;
  final String kind; // start / stop / exit / health / status / error
  final String message;
  final DateTime time;

  const BinaryPluginEvent(this.name, this.kind, this.message, this.time);
}

// —— 内部 JSON 容错解析：包内 plugin.json / config.json 均为我方或源仓库
// 产出的标准 JSON，dart:convert 即可（坏包由 parse 返回 null 兜底）。
// 源侧用户配置才需要 JsonUtils 的 json5 容错，此处不引 app 工具层，
// 保持纯模型可离线单测。
Map<String, dynamic>? _jsonMap(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  try {
    final v = jsonDecode(raw);
    return v is Map ? v.cast<String, dynamic>() : null;
  } catch (_) {
    return null;
  }
}

Map<String, String> _stringMap(dynamic v) {
  if (v is Map) {
    return v.map((k, val) => MapEntry(k.toString(), val?.toString() ?? ''));
  }
  return const {};
}
