import 'dart:io';

import 'package:get/get.dart';

import 'package:ds_player/services/actress/actress_module_manager.dart'
    show ModuleVisibility;
import 'package:ds_player/utils/json_utils.dart';

import 'hiker_rule.dart';
import 'hiker_store.dart';

/// 海阔小程序模块管理器（多源合映海阔模块批，用户 2026-12-02 裁定按
/// 模块口径与演员库同格）：「可安装模块」的海阔侧收口，与
/// ActressModuleManager 同账法——页面（插件中心模块区条目＋模块
/// 主页）预埋在壳里、模块包（.exe 的 module 载荷）只带规则与激活
/// 凭据，装上才出现入口、卸掉连规则带入口消失。
///
/// 账的事实来源同为装载器（FxpLoader 的 installed.json 账）：本
/// 管理器不自建第二份安装账，只把装载器每次装/卸/启动对账后的
/// 全量账折算成模块运行态（applyRecords）。
///
/// 与演员库的形态差（定版口径）：演员库的载荷是 py 源＋数据、激活
/// 面是底栏槽位；海阔的载荷是规则 JSON、没有底栏位，激活面是
/// 插件中心模块区，规则本体仍登记进 HikerStore 引擎账（origin=
/// 'module'、pluginId=模块包 id、一包多规则共存）由引擎账对账建站
/// ——与规则包路（origin='fxp'，市场「海阔规则」类别点装）并行不
/// 互斥：模块未装/停用只摘 module 来源的规则，fxp 与裸导入的规则
/// 一概不经手。
///
/// 启停口径（与演员库显隐同源）：启用开关落 ModuleVisibility 映射
/// （moduleId='hiker'），关掉 = 规则全部摘账停用、入口转停用态，
/// 不卸载、包与落盘数据不动；缺省 = 开（装上即用）。

/// 装载器账折算出的一份模块记录（纯数据，管理器消费口径；
/// 与 ActressModuleRecord 同形）。
class HikerModuleRecord {
  const HikerModuleRecord({
    required this.pluginId,
    required this.moduleId,
    required this.name,
    required this.version,
    required this.dirPath,
    required this.files,
  });

  /// 来源插件包 id（卸载/对账凭据）。
  final String pluginId;

  /// 模块 id（本管理器只认 hiker）。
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

/// module.json 里的一条模块规则（规则 JSON 文件 + 展示名）。
class HikerModuleRuleEntry {
  const HikerModuleRuleEntry({required this.file, this.title = ''});

  /// 规则文件（相对 module/ 子目录，如 rules/huangguo.json）。
  final String file;

  /// 展示名（可空：真标题以规则 JSON 内 title 为准，本字段只作
  /// 清单自述/降级展示）。
  final String title;
}

/// module.json 描述（海阔模块包自带清单的内存形态）。
class HikerModuleDescriptor {
  const HikerModuleDescriptor({
    required this.id,
    required this.name,
    required this.rules,
  });

  final String id;
  final String name;

  /// 规则表（顺序即模块主页展示序）。
  final List<HikerModuleRuleEntry> rules;
}

/// 解析海阔 module.json（纯函数）：骨架不对（id 缺失/rules 不是
/// 列表/规则行缺 file）返回 null——装载器落盘前先验（坏清单整包
/// 拒装），管理器读盘时再解析一遍，读不出按「已装但描述缺失」
/// 降级（退到账内文件表的 rules/ 段成行，页面给出中文说明）。
HikerModuleDescriptor? parseHikerModuleDescriptor(String text) {
  final map = JsonUtils.parseMap(text);
  if (map == null) return null;
  final id = '${map['id'] ?? ''}'.trim();
  if (id.isEmpty) return null;
  final rawRules = map['rules'];
  if (rawRules is! List) return null;
  final rules = <HikerModuleRuleEntry>[];
  for (final raw in rawRules) {
    if (raw is! Map) return null;
    final file = '${raw['file'] ?? ''}'.trim();
    if (file.isEmpty) return null;
    rules.add(
      HikerModuleRuleEntry(
        file: file,
        title: '${raw['title'] ?? ''}'.trim(),
      ),
    );
  }
  return HikerModuleDescriptor(
    id: id,
    name: '${map['name'] ?? id}'.trim(),
    rules: rules,
  );
}

class HikerModuleManager extends GetxService {
  static HikerModuleManager get instance => Get.find<HikerModuleManager>();

  static bool get isRegistered => Get.isRegistered<HikerModuleManager>();

  /// 本管理器认领的模块 id。
  static const String moduleId = 'hiker';

  /// 模块带入的规则在 HikerStore 账里的 origin 标记（与 'fxp'
  /// 规则包路、'import' 裸导入路三分）。
  static const String originModule = 'module';

  /// 模块是否已装（账里有 hiker 模块记录）。
  final installed = false.obs;

  /// 当前模块记录（未装为 null）。
  final info = Rxn<HikerModuleRecord>();

  /// module.json 描述（已装但清单读不出时为 null，页面降级提示）。
  final descriptor = Rxn<HikerModuleDescriptor>();

  /// 实际启用态 = 已装 ∩ 启用开关（规则在不在引擎账里以此为准）。
  final active = false.obs;

  /// 模块规则在 HikerStore 账里的规则 id（确定性：一包多规则按
  /// 「包 id + 规则文件」逐条定版，与 fxp 一包一规则的
  /// HikerStore.ruleIdForPlugin 分开命名空间，互不覆盖）。
  static String ruleIdForModuleRule(String pluginId, String file) =>
      'mod_${hikerRuleIdFor(pluginId, file)}';

  /// 启用开关当前值（未装时读它无意义，页面不渲染开关）。
  bool get enabledPref => ModuleVisibility.isVisible(moduleId);

  /// 启用开关写入：只改启停，规则登记即时联动；不卸载、数据不动。
  Future<void> setEnabledPref(bool enabled) async {
    ModuleVisibility.setVisible(moduleId, enabled);
    await _syncRules();
  }

  /// 装载器账折算入口（装/卸/启动对账后由 FxpLoader 以全量账调用）：
  /// 有 hiker 记录 → 激活（解析描述、按启停态对账规则）；无 →
  /// module 来源规则全摘、置未装。幂等，可重复调用。
  Future<void> applyRecords(List<HikerModuleRecord> records) async {
    HikerModuleRecord? rec;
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
      await _removeModuleRules();
      return;
    }
    HikerModuleDescriptor? desc;
    try {
      final text = await File(
        '${rec.dirPath}/module/module.json',
      ).readAsString();
      desc = parseHikerModuleDescriptor(text);
    } catch (_) {
      desc = null;
    }
    installed.value = true;
    info.value = rec;
    descriptor.value = desc;
    await _syncRules();
  }

  /// 规则表（描述优先；描述读不出时退到账内文件表的 rules/*.json
  /// 段成行——页面能出规则而不是整模块哑火）。
  List<HikerModuleRuleEntry> _ruleEntries() {
    final desc = descriptor.value;
    if (desc != null) return desc.rules;
    final rec = info.value;
    if (rec == null) return const [];
    return [
      for (final f in rec.files)
        if (f.startsWith('rules/') && f.endsWith('.json'))
          HikerModuleRuleEntry(file: f),
    ];
  }

  /// 规则对账（启停/换代共用）：期望集 = 启用态下描述里的全部
  /// 规则；账内 module 来源行不在期望集的摘除（停用即全摘），
  /// 期望集逐条登记进 HikerStore（同 id 覆盖，内容换代自动跟随）。
  /// 只动 origin='module' 且属本包 pluginId 的行——fxp 规则包与
  /// 裸导入的规则不在本管理器的账上。
  Future<void> _syncRules() async {
    final rec = info.value;
    final on = installed.value && enabledPref;
    active.value = on;
    final want = <String, String>{};
    if (on && rec != null) {
      for (final e in _ruleEntries()) {
        want[ruleIdForModuleRule(rec.pluginId, e.file)] =
            '${rec.dirPath}/module/${e.file}';
      }
    }
    final rows = await HikerStore.instance.readAccount();
    for (final row in rows) {
      if (row.origin != originModule) continue;
      if (rec != null && row.pluginId != rec.pluginId) continue;
      if (!want.containsKey(row.id)) {
        await HikerStore.instance.removeBySiteKey(row.siteKey);
      }
    }
    if (rec == null) return;
    for (final entry in want.entries) {
      try {
        final text = await File(entry.value).readAsString();
        await HikerStore.instance.installRule(
          text,
          origin: originModule,
          pluginId: rec.pluginId,
          ruleId: entry.key,
        );
      } catch (_) {
        // 单条规则读不出/骨架坏：跳过该条不整模块陪葬（安装时
        // 装载器已全验，此处只兜底落盘后损坏）。
      }
    }
  }

  /// 卸载/外部删包后的全摘：module 来源规则逐条摘账（规则文件
  /// 在 HikerStore 目录的副本一并删，走 removeBySiteKey 口径）。
  Future<void> _removeModuleRules() async {
    final rows = await HikerStore.instance.readAccount();
    for (final row in rows) {
      if (row.origin != originModule) continue;
      await HikerStore.instance.removeBySiteKey(row.siteKey);
    }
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
