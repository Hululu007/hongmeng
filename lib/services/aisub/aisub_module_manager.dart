import 'dart:io';

import 'package:get/get.dart';

import 'package:ds_player/services/actress/actress_module_manager.dart'
    show ModuleVisibility;
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/path_utils.dart' show appSupportDirPath;
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_key.dart';

/// AI 实时字幕模块管理器（多源合映 aisub 批，用户 2026-12-02 令「自研」
/// 等效移植魔改 FongMi TV 的 AI 实时字幕/实时翻译）：「可安装模块」
/// 的字幕侧收口，与 ActressModuleManager / HikerModuleManager 同账
/// 法——页面（插件中心模块区条目＋模块主页＋字幕面板 AI 段）预埋在
/// 壳里，模块包（.exe 的 module 载荷）只带 sherpa-onnx 原生库与
/// ffmpeg 音频旁路件，装上才出现入口、卸掉入口消失；主包不带任何
/// ASR 原生件（增量≈0），模型按语种下载到应用数据目录（见
/// [modelsRoot]），不随包走。
///
/// 账的事实来源同为装载器（FxpLoader 的 installed.json 账）：本
/// 管理器不自建第二份安装账，只把装载器每次装/卸/启动对账后的
/// 全量账折算成模块运行态（applyRecords）。
///
/// 启停口径（与演员库/海阔同源）：启用开关落 ModuleVisibility 映射
/// （moduleId='aisub'），关掉 = 字幕面板 AI 段转停用态、会话不可
/// 起，不卸载、包与已下载模型不动；缺省 = 开（装上即用）。
///
/// 与另两模块的形态差：aisub 没有自己的内容账（不建站、不登记
/// 规则），运行态只有「原生件在不在 + 模型下没下」两件事，分别由
/// 本管理器（原生件随包记录）与 AiSubModelStore（模型账）收口。

/// 装载器账折算出的一份模块记录（纯数据，管理器消费口径；
/// 与 HikerModuleRecord 同形）。
class AisubModuleRecord {
  const AisubModuleRecord({
    required this.pluginId,
    required this.moduleId,
    required this.name,
    required this.version,
    required this.dirPath,
    required this.files,
  });

  /// 来源插件包 id（卸载/对账凭据）。
  final String pluginId;

  /// 模块 id（本管理器只认 aisub）。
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

/// module.json 描述（aisub 模块包自带清单的内存形态）：壳侧只关心
/// 原生件清单——ASR 运行时版本自述（展示/排障用）、原生库相对路径
/// 表（装载器落盘前逐个验在包内，会话起 ASR 时按名取件）、音频
/// 旁路件相对路径（ffmpeg 静态件，可空 = 包未带旁路件，点播/直播
/// 会话起不来时如实报「模块包缺音频旁路件」）。
class AisubModuleDescriptor {
  const AisubModuleDescriptor({
    required this.id,
    required this.name,
    this.asrRuntime = '',
    this.nativeLibs = const [],
    this.ffmpegFile = '',
  });

  final String id;
  final String name;

  /// ASR 运行时自述（如 'sherpa-onnx 1.13.4'；仅展示，不参与判定）。
  final String asrRuntime;

  /// 原生库文件表（相对 module/ 子目录，如
  /// native/arm64-v8a/libsherpa-onnx-c-api.so）。
  final List<String> nativeLibs;

  /// 音频旁路件（相对 module/ 子目录，如 native/ffmpeg；空 = 未带）。
  final String ffmpegFile;
}

/// 解析 aisub module.json（纯函数）：骨架不对（id 缺失）返回 null
/// ——装载器落盘前先验（坏清单整包拒装），管理器读盘时再解析一
/// 遍，读不出按「已装但描述缺失」降级（原生件清单退到账内文件表
/// 的 native/ 段推断，页面给出中文说明）。native 段缺失/形态不对
/// 不判死：老包/瘦包可能只带部分件，缺哪件由会话起不来时报哪件。
AisubModuleDescriptor? parseAisubModuleDescriptor(String text) {
  final map = JsonUtils.parseMap(text);
  if (map == null) return null;
  final id = '${map['id'] ?? ''}'.trim();
  if (id.isEmpty) return null;
  var asrRuntime = '';
  var ffmpegFile = '';
  final nativeLibs = <String>[];
  final rawNative = map['native'];
  if (rawNative is Map) {
    asrRuntime = '${rawNative['runtime'] ?? ''}'.trim();
    ffmpegFile = '${rawNative['ffmpeg'] ?? ''}'.trim();
    final rawLibs = rawNative['libs'];
    if (rawLibs is List) {
      for (final raw in rawLibs) {
        final lib = '$raw'.trim();
        if (lib.isNotEmpty) nativeLibs.add(lib);
      }
    }
  }
  return AisubModuleDescriptor(
    id: id,
    name: '${map['name'] ?? id}'.trim(),
    asrRuntime: asrRuntime,
    nativeLibs: nativeLibs,
    ffmpegFile: ffmpegFile,
  );
}

class AisubModuleManager extends GetxService {
  static AisubModuleManager get instance => Get.find<AisubModuleManager>();

  static bool get isRegistered => Get.isRegistered<AisubModuleManager>();

  /// 本管理器认领的模块 id。
  static const String moduleId = 'aisub';

  /// ASR 原生库文件名（C API 入口 + onnxruntime；会话引擎按名在
  /// 模块 native 目录里取件，缺任一 = 引擎不可用）。
  static const String cApiLibName = 'libsherpa-onnx-c-api.so';
  static const String ortLibName = 'libonnxruntime.so';

  /// 模块是否已装（账里有 aisub 模块记录）。
  final installed = false.obs;

  /// 当前模块记录（未装为 null）。
  final info = Rxn<AisubModuleRecord>();

  /// module.json 描述（已装但清单读不出时为 null，页面降级提示）。
  final descriptor = Rxn<AisubModuleDescriptor>();

  /// 实际启用态 = 已装 ∩ 启用开关（字幕面板 AI 段以此为准）。
  final active = false.obs;

  /// 启用开关当前值（未装时读它无意义，页面不渲染开关）。
  bool get enabledPref => ModuleVisibility.isVisible(moduleId);

  /// 启用开关写入：只改启停，不卸载、包与模型不动。
  Future<void> setEnabledPref(bool enabled) async {
    ModuleVisibility.setVisible(moduleId, enabled);
    active.value = installed.value && enabled;
  }

  /// 装载器账折算入口（装/卸/启动对账后由 FxpLoader 以全量账调用）：
  /// 有 aisub 记录 → 激活（解析描述）；无 → 置未装。幂等，可重复
  /// 调用。本管理器没有内容账要对账，折算只落运行态三件。
  Future<void> applyRecords(List<AisubModuleRecord> records) async {
    AisubModuleRecord? rec;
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
    AisubModuleDescriptor? desc;
    try {
      final text = await File(
        '${rec.dirPath}/module/module.json',
      ).readAsString();
      desc = parseAisubModuleDescriptor(text);
    } catch (_) {
      desc = null;
    }
    installed.value = true;
    info.value = rec;
    descriptor.value = desc;
    active.value = enabledPref;
  }

  /// 模块载荷根目录（未装为 null）。
  String? get moduleDirPath {
    final rec = info.value;
    return rec == null ? null : '${rec.dirPath}/module';
  }

  /// 原生库相对路径表（描述优先；描述缺失时退到账内文件表的
  /// native/ 段——页面/引擎能拿到件而不是整模块哑火）。
  List<String> get nativeLibFiles {
    final desc = descriptor.value;
    if (desc != null && desc.nativeLibs.isNotEmpty) return desc.nativeLibs;
    final rec = info.value;
    if (rec == null) return const [];
    return [
      for (final f in rec.files)
        if (f.startsWith('native/') && f.endsWith('.so')) f,
    ];
  }

  /// 按文件名取原生库绝对路径（在声明表里且落盘存在才返回；
  /// 会话引擎取 c-api/onnxruntime 两件用）。
  String? nativeLibPath(String fileName) {
    final dir = moduleDirPath;
    if (dir == null) return null;
    for (final rel in nativeLibFiles) {
      if (rel.split('/').last != fileName) continue;
      final file = File('$dir/$rel');
      if (file.existsSync()) return file.path;
    }
    return null;
  }

  /// 音频旁路件绝对路径（描述声明且落盘存在才返回；未带/缺失
  /// 返回 null，会话如实报缺件，不静默假活）。
  String? get ffmpegPath {
    final dir = moduleDirPath;
    if (dir == null) return null;
    var rel = descriptor.value?.ffmpegFile ?? '';
    if (rel.isEmpty) {
      // 描述缺失兜底：账内文件表里认 native/ffmpeg 一件。
      final rec = info.value;
      if (rec != null && rec.files.contains('native/ffmpeg')) {
        rel = 'native/ffmpeg';
      }
    }
    if (rel.isEmpty) return null;
    final file = File('$dir/$rel');
    return file.existsSync() ? file.path : null;
  }

  /// 模型根目录（应用数据目录下独立于模块包：包升级/重装不带走
  /// 已下载的模型——模型是用户流量下回来的数据，与演员库数据库
  /// 同口径；模块页提供逐个删与全清）。
  Directory get modelsRoot => Directory('$appSupportDirPath/aisub/models');

  /// 某语种模型的落盘目录。
  Directory modelDir(String langCode) =>
      Directory('${modelsRoot.path}/$langCode');

  /// 预生成 SRT 缓存根目录（点播整片预生成落点，与模型同级）。
  Directory get srtCacheRoot => Directory('$appSupportDirPath/aisub/srt');

  /// 显示态缺省（'original' 原文 / 'translated' 译文（默认）/
  /// 'bilingual' 双语；字幕面板改的是会话态，本缺省是新会话起点，
  /// 枚举映射在 aisub_cue.dart 的 AiSubDisplayMode）。
  String get displayModePref {
    final v = GStorage.setting.get(SettingBoxKey.aisubDisplayMode);
    return v is String && v.isNotEmpty ? v : 'translated';
  }

  set displayModePref(String mode) =>
      GStorage.setting.put(SettingBoxKey.aisubDisplayMode, mode);

  /// 识别语种缺省（模型目录 code，如 'en'；缺省英语——参考产品
  /// 的主用例是外语片源译中文）。
  String get langPref {
    final v = GStorage.setting.get(SettingBoxKey.aisubLang);
    return v is String && v.isNotEmpty ? v : 'en';
  }

  set langPref(String code) =>
      GStorage.setting.put(SettingBoxKey.aisubLang, code);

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
