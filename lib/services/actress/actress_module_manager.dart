import 'dart:io';

import 'package:get/get.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/py_plugin/py_source_store.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_key.dart' show SettingBoxKey;

/// 演员库模块管理器（多源合映规格单第八节，2026-12-01 演员库模块批）：
/// 「可安装模块」的壳侧收口——页面预埋在壳里、插件包（.exe 的
/// module 载荷）只带数据与激活凭据，装上才在导航出现、卸掉消失。
///
/// 账的事实来源是装载器（FxpLoader 的 installed.json 账）：本管理器
/// 不自建第二份安装账，只把装载器每次装/卸/启动对账后的全量账
/// 折算成模块运行态（applyRecords）——已装判定、module.json 描述
/// 解析、模块 py 源路径登记（PySourceStore 外部路径表，key 前缀
/// actressmod_，不进站点表、不进扫描目录）、导航显隐 Rx。
///
/// 显隐口径（用户 17:52 定版）：导航出现 = 已装 ∩ 外观开关开。
/// 开关只藏入口：不卸载、不动数据；开关值按模块 id 存一张 JSON
/// 映射（SettingBoxKey.moduleVisibility），模块管理器统一出开关行
/// 数据（外观页「底部导航」分组按已装模块逐行渲染）。
/// 本批只有 actress 一个模块，管理器按单模块收口、多模块同 id
/// 只认第一份账（打包方 pluginId 全局唯一，正常不会撞）。

/// 装载器账折算出的一份模块记录（纯数据，管理器消费口径）。
class ActressModuleRecord {
  const ActressModuleRecord({
    required this.pluginId,
    required this.moduleId,
    required this.name,
    required this.version,
    required this.dirPath,
    required this.files,
  });

  /// 来源插件包 id（卸载/对账凭据）。
  final String pluginId;

  /// 模块 id（本批只认 actress）。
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

/// module.json 里的一条模块源（py 蜘蛛文件 + 展示名）。
class ActressModuleSource {
  const ActressModuleSource({
    required this.file,
    required this.name,
    this.homeUrl = '',
  });

  /// py 文件（相对 module/ 子目录，如 py/missav.py）。
  final String file;
  final String name;
  final String homeUrl;

  /// py 运行时取文件用的 key（PySourceStore 外部路径表键）：
  /// actressmod_<文件主名>（主名非 [A-Za-z0-9_] 字符折成 _）。
  String get pyKey => ActressModuleManager.pyKeyForFile(file);
}

/// module.json 描述（模块包自带清单的内存形态）。
class ActressModuleDescriptor {
  const ActressModuleDescriptor({
    required this.id,
    required this.name,
    required this.sources,
    this.dataFiles = const [],
  });

  final String id;
  final String name;
  final List<ActressModuleSource> sources;

  /// 数据文件表（相对 module/ 子目录，如 data/categories.json）。
  final List<String> dataFiles;
}

/// 解析 module.json（纯函数）：骨架不对（id 缺失/sources 不是
/// 列表/源行缺 file）返回 null——装载器落盘前先验（坏清单整包
/// 拒装），管理器读盘时再解析一遍，读不出按「已装但描述缺失」
/// 降级（页面给出中文说明，不崩）。
ActressModuleDescriptor? parseActressModuleDescriptor(String text) {
  final map = JsonUtils.parseMap(text);
  if (map == null) return null;
  final id = '${map['id'] ?? ''}'.trim();
  if (id.isEmpty) return null;
  final rawSources = map['sources'];
  if (rawSources is! List) return null;
  final sources = <ActressModuleSource>[];
  for (final raw in rawSources) {
    if (raw is! Map) return null;
    final file = '${raw['file'] ?? ''}'.trim();
    if (file.isEmpty) return null;
    sources.add(
      ActressModuleSource(
        file: file,
        name: '${raw['name'] ?? file}'.trim(),
        homeUrl: '${raw['homeUrl'] ?? ''}'.trim(),
      ),
    );
  }
  final rawData = map['data'];
  return ActressModuleDescriptor(
    id: id,
    name: '${map['name'] ?? id}'.trim(),
    sources: sources,
    dataFiles: [
      if (rawData is List)
        for (final raw in rawData)
          if ('$raw'.trim().isNotEmpty) '$raw'.trim(),
    ],
  );
}

/// 模块显隐开关存储（统一出开关行的数据层）：一张 JSON 映射
/// {moduleId: bool} 落设置箱；缺省 = 显示（装上即出现，用户
/// 17:52 口径「已装才出现」——默认开才符合「装上才在导航出现」）。
abstract final class ModuleVisibility {
  static Map<String, dynamic> _readMap() {
    final raw = GStorage.setting.get(SettingBoxKey.moduleVisibility);
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return <String, dynamic>{};
  }

  static bool isVisible(String moduleId) => _readMap()[moduleId] != false;

  static void setVisible(String moduleId, bool visible) {
    final map = _readMap();
    map[moduleId] = visible;
    GStorage.setting.put(SettingBoxKey.moduleVisibility, map);
  }
}

class ActressModuleManager extends GetxService {
  static ActressModuleManager get instance => Get.find<ActressModuleManager>();

  static bool get isRegistered =>
      Get.isRegistered<ActressModuleManager>();

  /// 本管理器认领的模块 id。
  static const String moduleId = 'actress';

  /// 模块 py 源在 PySourceStore 外部路径表里的 key 前缀（与站点
  /// 表 key 空间隔离：模块源不建站行，只登记路径供 T4Client 按
  /// key 取文件跑蜘蛛）。
  static const String pyKeyPrefix = 'actressmod_';

  /// 模块是否已装（账里有 actress 模块记录）。
  final installed = false.obs;

  /// 当前模块记录（未装为 null）。
  final info = Rxn<ActressModuleRecord>();

  /// module.json 描述（已装但清单读不出时为 null，页面降级提示）。
  final descriptor = Rxn<ActressModuleDescriptor>();

  /// 导航显隐 = 已装 ∩ 外观开关（ShellController 订阅本 Rx）。
  final navVisible = false.obs;

  /// 已登记的模块 py key 集（换账时注销过期键用）。
  Set<String> _pyKeys = const {};

  static String pyKeyForFile(String file) {
    var base = file.split('/').last;
    final dot = base.lastIndexOf('.');
    if (dot > 0) base = base.substring(0, dot);
    return '$pyKeyPrefix${base.replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_')}';
  }

  /// 外观开关当前值（未装时读它无意义，页面不渲染开关行）。
  bool get visiblePref => ModuleVisibility.isVisible(moduleId);

  /// 外观开关写入：只改显隐，导航即时联动；不卸载、数据不动。
  void setVisiblePref(bool visible) {
    ModuleVisibility.setVisible(moduleId, visible);
    _refreshNav();
  }

  void _refreshNav() {
    navVisible.value = installed.value && visiblePref;
  }

  /// 装载器账折算入口（装/卸/启动对账后由 FxpLoader 以全量账调用）：
  /// 有 actress 记录 → 激活（解析描述、登记 py 路径、置已装）；
  /// 无 → 注销全部模块 py 路径并置未装。幂等，可重复调用。
  Future<void> applyRecords(List<ActressModuleRecord> records) async {
    ActressModuleRecord? rec;
    for (final r in records) {
      if (r.moduleId == moduleId) {
        rec = r;
        break;
      }
    }
    if (rec == null) {
      _unregisterPyKeys(_pyKeys);
      _pyKeys = const {};
      installed.value = false;
      info.value = null;
      descriptor.value = null;
      _refreshNav();
      return;
    }
    ActressModuleDescriptor? desc;
    try {
      final text = await File(
        '${rec.dirPath}/module/module.json',
      ).readAsString();
      desc = parseActressModuleDescriptor(text);
    } catch (_) {
      desc = null;
    }
    // py 登记面：描述里的源表优先；描述读不出时退到账内文件表
    // 的 py/ 段（页面能出「源不可用」降级而不是整模块消失）。
    final sourceFiles = <String>[
      if (desc != null)
        for (final s in desc.sources) s.file
      else
        for (final f in rec.files)
          if (f.startsWith('py/') && f.endsWith('.py')) f,
    ];
    final paths = <String, String>{
      for (final f in sourceFiles)
        pyKeyForFile(f): '${rec.dirPath}/module/$f',
    };
    final stale = _pyKeys.difference(paths.keys.toSet());
    _unregisterPyKeys(stale);
    if (paths.isNotEmpty) {
      PySourceStore.registerExternalLocalPaths(paths);
    }
    _pyKeys = paths.keys.toSet();
    installed.value = true;
    info.value = rec;
    descriptor.value = desc;
    _refreshNav();
  }

  void _unregisterPyKeys(Set<String> keys) {
    if (keys.isEmpty) return;
    PySourceStore.unregisterExternalLocalPaths(keys);
  }

  /// 模块源 → 内存站行（不进 SiteController 站点表）：在线链按
  /// 番号取数时以 T4Client 驱动这些 py 蜘蛛（路径已登记）。
  List<T4Site> moduleSites() {
    final desc = descriptor.value;
    if (desc == null) return const [];
    return [
      for (final s in desc.sources)
        T4Site(
          key: s.pyKey,
          name: s.name,
          api: '',
          category: '影视',
          sourceType: 'py-local',
        ),
    ];
  }

  /// 按 py 文件名找模块源站行（在线链按源名认领，如 missav）。
  T4Site? moduleSiteByFile(String fileName) {
    for (final site in moduleSites()) {
      if (site.key == pyKeyForFile(fileName)) return site;
    }
    return null;
  }

  /// 读模块数据文件（相对 module/ 子目录）；不存在/未装返回 null。
  Future<String?> readDataFile(String relPath) async {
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
