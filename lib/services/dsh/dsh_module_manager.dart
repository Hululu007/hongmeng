import 'dart:io';

import 'package:get/get.dart';

import 'package:ds_player/services/actress/actress_module_manager.dart'
    show ModuleVisibility;
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/path_utils.dart' show appSupportDirPath;
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_key.dart';

import 'dsh_engine_port.dart';

/// DSH 本机引擎模块管理器（鸿蒙 DSH 三档批，用户 2026-12-02 定版：
/// 本机引擎做成 FXPK 模块插件、不进主包）：「可安装模块」的引擎侧
/// 收口，与 ActressModuleManager / HikerModuleManager /
/// AisubModuleManager 同账法——页面（插件中心模块区条目＋模块主页
/// ＋助手页引导卡）预埋在壳里，模块包（.exe 的 module 载荷）只带
/// 桥接层与安装器，装上才出现入口、卸掉入口消失；主包不带任何
/// 引擎运行时（增量≈0），运行时（PRoot 根文件系统 + Node + DSH，
/// 约 1GB）由用户在模块页首启下载到应用数据目录（见
/// [DshRuntimeStore]），不随包走。
///
/// 账的事实来源同为装载器（FxpLoader 的 installed.json 账）：本
/// 管理器不自建第二份安装账，只把装载器每次装/卸/启动对账后的
/// 全量账折算成模块运行态（applyRecords）。
///
/// 启停口径（与另三模块同源）：启用开关落 ModuleVisibility 映射
/// （moduleId='dsh'），关掉 = 引擎不可起、助手页本机后端转停用态，
/// 不卸载、已下载运行时不动；缺省 = 开（装上即用）。
///
/// 与另三模块的形态差：dsh 没有内容账（不建站、不登记规则），
/// 运行态是「模块包在不在 + 运行时下没下 + 引擎进程起没起」三层，
/// 进程启停经 [DshEnginePort] 出壳（原生 PRoot 桥待接入前端口未
/// 绑定，启动如实失败、不假装运行中）。
///
/// 破甲配对（硬约束，照 purge 的 dshTarget 钉死，跨配对不许自由
/// 组合）：本批开工按 ZXEB 本源复核——purge 本源现行 **1.1.79
/// （MIT）**、dshTarget = DSH **0.2.2-rc.5**；2026-12-02 旧钉
/// 「1.2.15（Apache-2.0）」是同源维护线（qiuqianyi66）的版本号与
/// 许可，与本源不是一条线，本批起改钉本源（见
/// REPORT_DSH_TIER3.md 复核节）。

/// 装载器账折算出的一份模块记录（纯数据，管理器消费口径；
/// 与 AisubModuleRecord 同形）。
class DshModuleRecord {
  const DshModuleRecord({
    required this.pluginId,
    required this.moduleId,
    required this.name,
    required this.version,
    required this.dirPath,
    required this.files,
  });

  /// 来源插件包 id（卸载/对账凭据）。
  final String pluginId;

  /// 模块 id（本管理器只认 dsh）。
  final String moduleId;

  /// 包名（展示用）。
  final String name;

  /// 包版本（展示用）。
  final String version;

  /// 包落盘目录绝对路径（模块文件在其 module/ 子目录下）。
  final String dirPath;

  /// 模块载荷文件名表（相对 module/ 子目录，可带子路径）。
  final List<String> files;
}

/// 运行时下载清单（module.json 的 runtime 段）：钉死版本的文件名/
/// 地址/sha256/大小。url 或 sha256 为空 = 发布侧尚未备齐该运行时
/// （打包管线待回填），管理器据此把下载口关掉并如实提示，不拿空
/// 地址去下、更不跳过校验。
class DshRuntimeSpec {
  const DshRuntimeSpec({
    this.file = '',
    this.url = '',
    this.sha256 = '',
    this.sizeBytes,
    this.version = '',
  });

  /// 运行时包文件名（如 dsh-runtime-0.2.2-rc.5.tar.gz）。
  final String file;

  /// 下载地址（空 = 未备齐）。
  final String url;

  /// 整包 sha256（小写 hex；空 = 未备齐，下载口径下不许为空落位）。
  final String sha256;

  /// 整包字节数（钉了才在落位前核大小；可空）。
  final int? sizeBytes;

  /// 运行时版本（与引擎版本同串，如 0.2.2-rc.5）。
  final String version;

  /// 下载源是否备齐（地址与校验都在才允许发起下载）。
  bool get sourceReady => url.isNotEmpty && sha256.isNotEmpty;
}

/// module.json 描述（dsh 模块包自带清单的内存形态）：壳侧关心
/// 引擎版本、破甲配对、运行时清单与安装器文件四件——引擎版本与
/// purge 的 dshTarget 必须一致（配对一致性，装载器落盘前硬验）；
/// 运行时清单是首启下载的唯一依据；安装器文件是运行时落位后在
/// 引擎环境内装配 DSH 与 purge 的脚本（随包，壳只验在位）。
class DshModuleDescriptor {
  const DshModuleDescriptor({
    required this.id,
    required this.name,
    this.engineVersion = '',
    this.purgeVersion = '',
    this.purgeLicense = '',
    this.purgeTarget = '',
    this.runtime = const DshRuntimeSpec(),
    this.installerFile = '',
  });

  final String id;
  final String name;

  /// 引擎（DSH 宿主）版本，如 0.2.2-rc.5。
  final String engineVersion;

  /// 出厂预装的 dsh-purge 版本，如 1.1.79。
  final String purgeVersion;

  /// dsh-purge 许可（如 MIT；市场披露与模块页展示用）。
  final String purgeLicense;

  /// purge 的 dshTarget（它认的宿主版本）：必须与 [engineVersion]
  /// 一致，否则配对漂移、整包拒装。
  final String purgeTarget;

  /// 运行时下载清单。
  final DshRuntimeSpec runtime;

  /// 安装器文件（相对 module/ 子目录，如 engine/install.sh；可空
  /// = 包未带安装器，运行时装配无从执行，模块页如实报缺件）。
  final String installerFile;

  /// 包内配对是否与壳钉版一致（信息性：不一致不拦装——拦装只看
  /// 包内自洽；页面把漂移如实显示，供发版对账）。
  bool get matchesShellPins =>
      engineVersion == DshModuleManager.pinnedHostVersion &&
      purgeVersion == DshModuleManager.pinnedPurgeVersion &&
      purgeTarget == DshModuleManager.pinnedHostVersion;
}

/// 解析 dsh module.json（纯函数）：骨架不对（id 缺失）返回 null
/// ——装载器落盘前先验（坏清单整包拒装），管理器读盘时再解析一
/// 遍，读不出按「已装但描述缺失」降级（页面给出中文说明）。各段
/// 缺失/形态不对不判死：缺哪件由消费侧如实报哪件（配对一致性是
/// 唯一在装载器侧硬验的内容项，见 fxp_loader 的 _validateDshModule）。
DshModuleDescriptor? parseDshModuleDescriptor(String text) {
  final map = JsonUtils.parseMap(text);
  if (map == null) return null;
  final id = '${map['id'] ?? ''}'.trim();
  if (id.isEmpty) return null;
  var engineVersion = '';
  final rawEngine = map['engine'];
  if (rawEngine is Map) {
    engineVersion = '${rawEngine['version'] ?? ''}'.trim();
  }
  var purgeVersion = '';
  var purgeLicense = '';
  var purgeTarget = '';
  final rawPurge = map['purge'];
  if (rawPurge is Map) {
    purgeVersion = '${rawPurge['version'] ?? ''}'.trim();
    purgeLicense = '${rawPurge['license'] ?? ''}'.trim();
    purgeTarget = '${rawPurge['dshTarget'] ?? ''}'.trim();
  }
  var runtime = const DshRuntimeSpec();
  final rawRuntime = map['runtime'];
  if (rawRuntime is Map) {
    final size = (rawRuntime['size'] as num?)?.toInt();
    runtime = DshRuntimeSpec(
      file: '${rawRuntime['file'] ?? ''}'.trim(),
      url: '${rawRuntime['url'] ?? ''}'.trim(),
      sha256: '${rawRuntime['sha256'] ?? ''}'.trim().toLowerCase(),
      sizeBytes: (size != null && size > 0) ? size : null,
      version: '${rawRuntime['version'] ?? ''}'.trim(),
    );
  }
  return DshModuleDescriptor(
    id: id,
    name: '${map['name'] ?? id}'.trim(),
    engineVersion: engineVersion,
    purgeVersion: purgeVersion,
    purgeLicense: purgeLicense,
    purgeTarget: purgeTarget,
    runtime: runtime,
    installerFile: '${map['installer'] ?? ''}'.trim(),
  );
}

/// 配对一致性（纯函数）：purge 的 dshTarget 与包内引擎版本逐字
/// 一致才算配对成立——purge 的补丁是按载体键对宿主文件形态打
/// 的，错配就是漂移（装载器硬验、契约钉死）。
bool dshPairingMatches({
  required String engineVersion,
  required String purgeTarget,
}) {
  final e = engineVersion.trim();
  final t = purgeTarget.trim();
  return e.isNotEmpty && t.isNotEmpty && e == t;
}

/// 引擎环境阶段（模块页状态机）：envMissing（运行时未下载）→
/// downloading / verifying / unpacking（首启装环境，瞬时态不落盘）
/// → ready（环境就位、引擎未起）→ starting → running；stopping
/// 回 ready；failed 带中文原因（engineError）。落盘只记稳定态
/// （envMissing / ready / failed），重启后按落盘 + 运行时标记文件
/// 复核，不把瞬时态当事实。
enum DshEnginePhase {
  envMissing,
  downloading,
  verifying,
  unpacking,
  ready,
  starting,
  running,
  stopping,
  failed,
}

/// 阶段中文名（页面/卡片共用）。
String dshPhaseLabel(DshEnginePhase phase) => switch (phase) {
  DshEnginePhase.envMissing => '环境未安装',
  DshEnginePhase.downloading => '正在下载运行时',
  DshEnginePhase.verifying => '正在校验运行时',
  DshEnginePhase.unpacking => '正在安装环境',
  DshEnginePhase.ready => '环境已就绪',
  DshEnginePhase.starting => '正在启动',
  DshEnginePhase.running => '运行中',
  DshEnginePhase.stopping => '正在停止',
  DshEnginePhase.failed => '失败',
};

class DshModuleManager extends GetxService {
  static DshModuleManager get instance => Get.find<DshModuleManager>();

  static bool get isRegistered => Get.isRegistered<DshModuleManager>();

  /// 本管理器认领的模块 id。
  static const String moduleId = 'dsh';

  /// 壳钉版配对（按 ZXEB 本源 dsh-purge 的 dshTarget 钉死）：
  /// 宿主 DSH 版本。purge 与宿主跨配对不许自由组合——宿主升版
  /// 前先过 purge 离线审计（audit-next 报「需重对齐 0」）才换钉。
  static const String pinnedHostVersion = '0.2.2-rc.5';

  /// 壳钉版配对：预装 dsh-purge 版本（ZXEB 本源现行版，2026-12-03
  /// 复核；旧钉 1.2.15 是同源维护线版本号、与本源不是一条线）。
  static const String pinnedPurgeVersion = '1.1.79';

  /// 壳钉版配对：dsh-purge 许可（ZXEB 本源 LICENSE 实读 = MIT；
  /// 旧钉 Apache-2.0 同为维护线口径，本批改钉本源）。
  static const String pinnedPurgeLicense = 'MIT';

  /// 运行时落位标记文件名（运行时根下）：JSON {version, sha256,
  /// file}，下载仓落位时写、管理器据此判环境是否就位（不信阶段
  /// 落盘单证，防半成品冒充就绪）。
  static const String runtimeMarkerFile = '.installed.json';

  /// 模块是否已装（账里有 dsh 模块记录）。
  final installed = false.obs;

  /// 当前模块记录（未装为 null）。
  final info = Rxn<DshModuleRecord>();

  /// module.json 描述（已装但清单读不出时为 null，页面降级提示）。
  final descriptor = Rxn<DshModuleDescriptor>();

  /// 实际启用态 = 已装 ∩ 启用开关（引擎可起与否以此为准）。
  final active = false.obs;

  /// 引擎环境阶段（状态机见 [DshEnginePhase]）。
  final enginePhase = DshEnginePhase.envMissing.obs;

  /// 最近一次失败的中文原因（phase=failed 时页面直显）。
  final engineError = ''.obs;

  /// 安全模式启动标记（落盘：下次启动沿用，直到用户关掉）。
  final safeMode = false.obs;

  /// 启用开关当前值（未装时读它无意义，页面不渲染开关）。
  bool get enabledPref => ModuleVisibility.isVisible(moduleId);

  /// 启用开关写入：只改启停，不卸载、运行时不动；停用时若引擎
  /// 在跑，先经端口停掉（状态机回 ready），不留孤儿进程。
  Future<void> setEnabledPref(bool enabled) async {
    ModuleVisibility.setVisible(moduleId, enabled);
    active.value = installed.value && enabled;
    if (!enabled && enginePhase.value == DshEnginePhase.running) {
      await stopEngine();
    }
  }

  /// 引擎数据根（应用数据目录下独立于模块包：包升级/重装不带走
  /// 已下载的运行时与引擎数据——那是用户流量与会话换回来的，
  /// 与 aisub 模型同口径；清除走 [clearEngineData]）。
  Directory get engineRoot => Directory('$appSupportDirPath/dsh');

  /// 运行时落位根（下载 tar 包解开处）。
  Directory get runtimeDir => Directory('${engineRoot.path}/runtime');

  /// DSH_HOME（引擎数据根：默认 profile、会话、purge 的
  /// .dshpurge.bak 备份都在其内）。
  Directory get homeDir => Directory('${engineRoot.path}/home');

  /// 配置档目录（重置环境时保留的一档：引擎侧用户配置）。
  Directory get configDir => Directory('${engineRoot.path}/config');

  /// 引擎日志目录（桥与引擎的日志尾巴在 engine.log）。
  Directory get logsDir => Directory('${engineRoot.path}/logs');

  /// 运行时是否已落位（标记文件在且版本对得上当前清单——清单
  /// 拿不到时只认标记在位）。
  bool get runtimeInstalled {
    final marker = File('${runtimeDir.path}/$runtimeMarkerFile');
    if (!marker.existsSync()) return false;
    final want = descriptor.value?.runtime.version ?? '';
    if (want.isEmpty) return true;
    try {
      final map = JsonUtils.parseMap(marker.readAsStringSync());
      return '${map?['version'] ?? ''}' == want;
    } catch (_) {
      return false;
    }
  }

  /// 装载器账折算入口（装/卸/启动对账后由 FxpLoader 以全量账调用）：
  /// 有 dsh 记录 → 激活（解析描述、复核环境阶段）；无 → 置未装
  /// （引擎数据不动——卸载模块包不连带删运行时，清除是模块页的
  /// 显式动作）。幂等，可重复调用。
  Future<void> applyRecords(List<DshModuleRecord> records) async {
    DshModuleRecord? rec;
    for (final r in records) {
      if (r.moduleId == moduleId) {
        rec = r;
        break;
      }
    }
    if (rec == null) {
      installed.value = false;
      info.value = null;
      descriptor.value = null;
      active.value = false;
      return;
    }
    DshModuleDescriptor? desc;
    try {
      final text = await File('${rec.dirPath}/module/module.json')
          .readAsString();
      desc = parseDshModuleDescriptor(text);
    } catch (_) {
      desc = null;
    }
    installed.value = true;
    info.value = rec;
    descriptor.value = desc;
    active.value = enabledPref;
    _restorePhase();
  }

  /// 阶段复核（激活时）：落盘稳定态与运行时标记对账——标记在 =
  /// 环境就绪（failed 落盘保留其原因，不被覆盖）；标记不在 =
  /// 环境未安装（落盘 ready 是旧账，一并纠正）。
  void _restorePhase() {
    _loadPersisted();
    if (!runtimeInstalled) {
      enginePhase.value = DshEnginePhase.envMissing;
      engineError.value = '';
      _persistPhase();
      return;
    }
    if (enginePhase.value != DshEnginePhase.failed) {
      enginePhase.value = DshEnginePhase.ready;
    }
  }

  /// 落盘状态读取（phase/safeMode/error 三件；坏数据按缺省）。
  void _loadPersisted() {
    final raw = GStorage.setting.get(SettingBoxKey.dshEngineState);
    if (raw is! String || raw.isEmpty) return;
    final map = JsonUtils.parseMap(raw);
    if (map == null) return;
    safeMode.value = map['safeMode'] == true;
    final phaseName = '${map['phase'] ?? ''}';
    for (final p in DshEnginePhase.values) {
      if (p.name == phaseName) {
        // 瞬时态不落盘，读回的只会是稳定态；万一读到瞬时态按未
        // 安装处理（进程重启后下载/启动都不可能还在进行）。
        enginePhase.value = switch (p) {
          DshEnginePhase.ready => DshEnginePhase.ready,
          DshEnginePhase.failed => DshEnginePhase.failed,
          _ => DshEnginePhase.envMissing,
        };
      }
    }
    engineError.value = '${map['error'] ?? ''}';
  }

  /// 落盘（只记稳定态 + 安全模式 + 失败原因）。
  void _persistPhase() {
    final p = enginePhase.value;
    final stable = switch (p) {
      DshEnginePhase.ready => 'ready',
      DshEnginePhase.failed => 'failed',
      DshEnginePhase.envMissing => 'envMissing',
      _ => null,
    };
    if (stable == null) return;
    GStorage.setting.put(
      SettingBoxKey.dshEngineState,
      JsonUtils.encode({
        'phase': stable,
        'safeMode': safeMode.value,
        'error': engineError.value,
      }),
    );
  }

  /// 安全模式标记写入（落盘，下次启动沿用）。
  void setSafeMode(bool on) {
    safeMode.value = on;
    // 瞬时态不落盘：借当前稳定态一并写入（phase 读回逻辑已兜底）。
    final keep = enginePhase.value;
    if (keep != DshEnginePhase.ready &&
        keep != DshEnginePhase.failed &&
        keep != DshEnginePhase.envMissing) {
      enginePhase.value = runtimeInstalled
          ? DshEnginePhase.ready
          : DshEnginePhase.envMissing;
      _persistPhase();
      enginePhase.value = keep;
      return;
    }
    _persistPhase();
  }

  /// 阶段迁移（下载仓/页面共用）：瞬时态只改内存，稳定态落盘。
  void setPhase(DshEnginePhase phase, {String error = ''}) {
    enginePhase.value = phase;
    engineError.value = error;
    _persistPhase();
  }

  /// 启动引擎：环境未就绪/未启用/已在跑都如实回中文原因，不经
  /// 端口硬起；经端口起失败进 failed 态存原因。
  Future<String?> startEngine() async {
    if (!installed.value) return 'DSH 本机引擎模块尚未安装';
    if (!active.value) return '模块已停用，请先在模块页启用';
    if (!runtimeInstalled) return '运行时环境尚未安装，请先下载运行时';
    final phase = enginePhase.value;
    if (phase == DshEnginePhase.running) return null;
    if (phase == DshEnginePhase.starting || phase == DshEnginePhase.stopping) {
      return '引擎正在${phase == DshEnginePhase.starting ? '启动' : '停止'}，请稍候';
    }
    setPhase(DshEnginePhase.starting);
    final reply = await DshEnginePorts.current.start(
      homePath: homeDir.path,
      runtimePath: runtimeDir.path,
      safeMode: safeMode.value,
    );
    if (reply.ok) {
      setPhase(DshEnginePhase.running);
      return null;
    }
    setPhase(DshEnginePhase.failed, error: reply.message);
    return reply.message;
  }

  /// 停止引擎（幂等：不在跑直接回 null）。
  Future<String?> stopEngine() async {
    final phase = enginePhase.value;
    if (phase != DshEnginePhase.running && phase != DshEnginePhase.starting) {
      return null;
    }
    setPhase(DshEnginePhase.stopping);
    final reply = await DshEnginePorts.current.stop();
    setPhase(
      runtimeInstalled ? DshEnginePhase.ready : DshEnginePhase.envMissing,
    );
    return reply.ok ? null : reply.message;
  }

  /// 重启引擎（停 + 起串行；停失败不拦起，由起步口径回话）。
  Future<String?> restartEngine() async {
    await stopEngine();
    return startEngine();
  }

  /// 重置环境（模块级兜底的壳侧口）：停引擎 → 删运行时与引擎
  /// 数据（DSH_HOME），[keepConfig] 时保留配置档目录（DSH 的
  /// 「重置环境（保留配置档）」口径）；模块包本体不动。重置后
  /// 阶段回 envMissing，运行时需重新下载。
  Future<void> resetEnvironment({bool keepConfig = true}) async {
    await stopEngine();
    if (await runtimeDir.exists()) {
      await runtimeDir.delete(recursive: true);
    }
    if (await homeDir.exists()) {
      await homeDir.delete(recursive: true);
    }
    if (!keepConfig && await configDir.exists()) {
      await configDir.delete(recursive: true);
    }
    setPhase(DshEnginePhase.envMissing);
  }

  /// 清除全部引擎数据（卸载模块的连带动作，页面确认后调用）：
  /// 引擎数据根整删（含已下载运行时与配置档），阶段回 envMissing。
  Future<void> clearEngineData() async {
    await stopEngine();
    if (await engineRoot.exists()) {
      await engineRoot.delete(recursive: true);
    }
    setPhase(DshEnginePhase.envMissing);
  }

  /// 引擎数据占用（字节；页面展示用，含运行时与 DSH_HOME）。
  Future<int> engineDataBytes() async {
    var sum = 0;
    if (!await engineRoot.exists()) return 0;
    await for (final e in engineRoot.list(recursive: true)) {
      if (e is File) {
        try {
          sum += await e.length();
        } catch (_) {}
      }
    }
    return sum;
  }

  /// 日志尾巴（最后 [lines] 行）：日志文件不在/读不出回空表，
  /// 页面据此显示「暂无日志」，不编造内容。
  Future<List<String>> logTail({int lines = 60}) async {
    try {
      final file = File('${logsDir.path}/engine.log');
      if (!await file.exists()) return const [];
      final all = await file.readAsLines();
      return all.length <= lines ? all : all.sublist(all.length - lines);
    } catch (_) {
      return const [];
    }
  }

  /// 模块载荷根目录（未装为 null）。
  String? get moduleDirPath {
    final rec = info.value;
    return rec == null ? null : '${rec.dirPath}/module';
  }

  /// 安装器绝对路径（描述声明且落盘存在才返回；未带/缺失返回
  /// null，消费侧如实报缺件，不静默假活）。
  String? get installerPath {
    final dir = moduleDirPath;
    final rel = descriptor.value?.installerFile ?? '';
    if (dir == null || rel.isEmpty) return null;
    final file = File('$dir/$rel');
    return file.existsSync() ? file.path : null;
  }

  /// 读模块数据文件（相对 module/ 子目录）；不存在/未装返回 null。
  Future<String?> readModuleFile(String relPath) async {
    final rec = info.value;
    if (rec == null) return null;
    try {
      final file = File('${rec.dirPath}/module/$relPath');
      if (!await file.exists()) return null;
      return await file.readAsString();
    } catch (_) {
      return null;
    }
  }
}
