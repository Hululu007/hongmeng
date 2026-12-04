/// 海阔规则落账与站点对账（鸿蒙海阔批·件1/件2）：规则 JSON 一源
/// 一文件存 `<appSupport>/hiker_rules/<id>.json`（原始 JSON），
/// index.json 记账（来源 import 裸导入 / fxp 包安装两路），启动
/// 对账以账为准重建站行——照 legado_store 范式。
///
/// 站行口径：key 前缀 `hiker_`、来源键集 hikerSiteKeys 独立记、
/// category 按规则 type 显式写（服从 site_zone 分区判据）、
/// sourceType='hiker' 路由 T4Client 分发、ext 存规则文件绝对
/// 路径（引擎适配层据此读规则）、api 存规则根址（展示/测活兜底）。
/// fxp 来源的行带 pluginId：装载器卸载时按 pluginId 连带清账，
/// 对账时包已不存在则行随账一并摘除。
import 'dart:io';

import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/log/audit_log.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/site/site_thumb_service.dart';
import 'package:ds_player/utils/json_utils.dart';

import 'hiker_consumption.dart';
import 'hiker_rule.dart';

/// 一条已登记海阔规则的账行。
class HikerImportedRule {
  const HikerImportedRule({
    required this.id,
    required this.title,
    required this.ruleType,
    required this.category,
    required this.api,
    required this.file,
    required this.origin,
    this.pluginId = '',
    this.adult = false,
  });

  /// 稳定 id：裸导入 = FNV(title+url)；fxp 来源 =
  /// 'fxp_' + FNV(pluginId)（装载器落盘前就要定 id 写进包账）。
  final String id;
  final String title;

  /// 规则 type 原文（video/music/read/comic…）。
  final String ruleType;

  /// DS category（导入时按 type 显式定版）。
  final String category;

  /// 规则根址（站行 api，展示/兜底）。
  final String api;

  /// 规则文件相对名（hiker_rules/<id>.json）。
  final String file;

  /// 来源：'import' 裸 JSON 直导 / 'fxp' .exe 规则包安装 /
  /// 'module' 海阔模块包带入（由 HikerModuleManager 按模块账对账）。
  final String origin;

  /// 包来源的 pluginId（origin='fxp'/'module' 时非空；module 时
  /// 为模块包 pluginId，一包多条规则共用同一值）。
  final String pluginId;

  /// 成人标记（透视锁定集口径）。
  final bool adult;

  String get siteKey => 'hiker_$id';

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'ruleType': ruleType,
        'category': category,
        'api': api,
        'file': file,
        'origin': origin,
        if (pluginId.isNotEmpty) 'pluginId': pluginId,
        if (adult) 'adult': true,
      };

  static HikerImportedRule? fromJson(Map<String, dynamic> v) {
    final id = v['id']?.toString() ?? '';
    final file = v['file']?.toString() ?? '';
    if (id.isEmpty || file.isEmpty) return null;
    return HikerImportedRule(
      id: id,
      title: v['title']?.toString() ?? id,
      ruleType: v['ruleType']?.toString() ?? '',
      category: v['category']?.toString() ?? '影视',
      api: v['api']?.toString() ?? '',
      file: file,
      origin: v['origin']?.toString() ?? 'import',
      pluginId: v['pluginId']?.toString() ?? '',
      adult: v['adult'] == true,
    );
  }

  /// 本行 → DS 站行（导入建行与对账重建共用同一口径）。
  T4Site toSite(String absolutePath) => T4Site(
        key: siteKey,
        name: title,
        api: api,
        ext: absolutePath,
        category: category,
        sourceType: 'hiker',
      );
}

class HikerStore {
  HikerStore._();

  static final HikerStore instance = HikerStore._();

  /// 测试接缝：非 null 时用注入的支持目录代替 path_provider
  /// （同 LegadoStore/FxpLoader 范式）。
  static Future<Directory> Function()? debugSupportDirectoryProvider;

  Future<Directory> _supportDir() {
    final provider = debugSupportDirectoryProvider;
    if (provider != null) return provider();
    return getApplicationSupportDirectory();
  }

  Future<Directory> _storeDir() async {
    final support = await _supportDir();
    final dir = Directory('${support.path}/hiker_rules');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// saveFile 文件桥落盘根（运行时与 eval 端口共用同一目录）。
  Future<String> filesRootPath() async {
    final support = await _supportDir();
    final dir = Directory('${support.path}/hiker_files');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir.path;
  }

  Future<File> _indexFile() async =>
      File('${(await _storeDir()).path}/index.json');

  Future<List<HikerImportedRule>> readAccount() async {
    final file = await _indexFile();
    if (!await file.exists()) return const [];
    try {
      final decoded = JsonUtils.parse(await file.readAsString());
      if (decoded is Map && decoded['rules'] is List) {
        return [
          for (final raw in decoded['rules'] as List)
            if (raw is Map<String, dynamic>) HikerImportedRule.fromJson(raw),
        ].whereType<HikerImportedRule>().toList();
      }
    } catch (_) {}
    return const [];
  }

  Future<void> _writeAccount(List<HikerImportedRule> rows) async {
    final file = await _indexFile();
    await file.writeAsString(
      JsonUtils.encode({'rules': [for (final r in rows) r.toJson()]}),
    );
  }

  /// fxp 包来源的规则 id（确定性：装载器落盘前定版）。
  static String ruleIdForPlugin(String pluginId) =>
      'fxp_${hikerRuleIdFor('fxp', pluginId)}';

  /// 登记一条规则（裸导入与 fxp 安装共用）：写规则文件、记账、
  /// 对账进站表。同 id 覆盖更新；fxp 载荷来源先摘同 pluginId 的旧行
  /// （一包一规则、换包改规则不留双行）。module 来源（海阔模块包）
  /// 一包可带多条规则、同 pluginId 共存——只按 id 覆盖，批量摘除由
  /// 模块管理器按账对账走 removeBySiteKey，不经此处的整包摘除。
  Future<HikerImportedRule> installRule(
    String ruleJsonText, {
    required String origin,
    String pluginId = '',
    String? ruleId,
  }) async {
    final rule = HikerRule.parse(ruleJsonText);
    final id = ruleId ?? hikerRuleIdFor(rule.title, rule.url);
    final dir = await _storeDir();
    final fileName = '$id.json';
    await File('${dir.path}/$fileName').writeAsString(rule.jsonText);
    final row = HikerImportedRule(
      id: id,
      title: rule.title,
      ruleType: rule.type,
      category: rule.category,
      api: rule.homeOrigin,
      file: fileName,
      origin: origin,
      pluginId: pluginId,
      adult: rule.isAdult,
    );
    var rows = await readAccount();
    rows = [
      for (final r in rows)
        if (r.id != id &&
            !(origin == 'fxp' &&
                pluginId.isNotEmpty &&
                r.pluginId == pluginId))
          r,
    ]..add(row);
    await _writeAccount(rows);
    await _applyRowsToSites(rows);
    Audit.log(
      'hiker.install',
      after: {'id': id, 'origin': origin, 'pluginId': pluginId},
    );
    return row;
  }

  /// 裸 JSON 直导入口（intake 嗅探命中后调用）。
  Future<HikerImportedRule> importFromJsonText(String jsonText) =>
      installRule(jsonText, origin: 'import');

  /// 按 pluginId 卸载（装载器卸载 .exe 海阔包时连带调用）：
  /// 删规则文件、摘账、摘站行。无此包返回 false。
  Future<bool> removeByPluginId(String pluginId) async {
    if (pluginId.isEmpty) return false;
    final rows = await readAccount();
    final target = rows.where((r) => r.pluginId == pluginId).toList();
    if (target.isEmpty) return false;
    final dir = await _storeDir();
    for (final row in target) {
      final f = File('${dir.path}/${row.file}');
      if (await f.exists()) await f.delete();
    }
    final rest = rows.where((r) => r.pluginId != pluginId).toList();
    await _writeAccount(rest);
    await _applyRowsToSites(rest);
    Audit.log('hiker.remove', after: {'pluginId': pluginId});
    return true;
  }

  /// 按站 key 卸载一条规则（裸导入的规则用）。
  Future<bool> removeBySiteKey(String siteKey) async {
    final rows = await readAccount();
    final target = rows.where((r) => r.siteKey == siteKey).toList();
    if (target.isEmpty) return false;
    final dir = await _storeDir();
    for (final row in target) {
      final f = File('${dir.path}/${row.file}');
      if (await f.exists()) await f.delete();
    }
    final rest = rows.where((r) => r.siteKey != siteKey).toList();
    await _writeAccount(rest);
    await _applyRowsToSites(rest);
    Audit.log('hiker.remove', after: {'siteKey': siteKey});
    return true;
  }

  /// 把账行同步进站点表：账内行建/更新站行，账外残留的 hiker
  /// 站行摘除（只动 hikerSiteKeys 标记内的行）；成人站行同步进
  /// 透视锁定集（合并法：保留他家锁定、摘自家旧键、加自家成人键，
  /// 同 idj 口径）。
  Future<void> _applyRowsToSites(List<HikerImportedRule> rows) async {
    if (!Get.isRegistered<SiteController>()) return;
    // 消费形态门（S4 建站层，可摘除）：runner 形态下有效行集
    // 为空——残留站行照摘、新站行不建，规则账与文件不动；
    // 删此一处即回到全量建站。形态口径见 hiker_consumption.dart
    // （宿主本体与变身挂接层都不经此处，只问这一道门）。
    final effectiveRows = HikerConsumption.buildSitesEnabled
        ? rows
        : const <HikerImportedRule>[];
    final dir = await _storeDir();
    final c = SiteController.to;
    final wantKeys = {for (final r in effectiveRows) r.siteKey};
    final stale = c.hikerSiteKeys.where((k) => !wantKeys.contains(k)).toList();
    await c.suspendPersistDuring(() async {
      for (final k in stale) {
        c.removeSite(k);
      }
      for (final row in effectiveRows) {
        c.addSite(row.toSite('${dir.path}/${row.file}'));
      }
    });
    c.markHikerSites(wantKeys);
    if (stale.isNotEmpty) c.unmarkHikerSites(stale);
    final adultKeys = [
      for (final r in effectiveRows)
        if (r.adult) r.siteKey,
    ];
    final locked = SiteThumbService.instance.lockedKeys
        .where((k) => !c.hikerSiteKeys.contains(k))
        .toList();
    SiteThumbService.instance.setLockedKeys([...locked, ...adultKeys]);
  }

  /// 启动对账：以落盘账为准重建/清理 hiker 站行。[fxpAlive]
  /// 非空时，fxp 来源的行先验包还在不在——包没了（外部删包目录）
  /// 连账带文件一并摘除（intake 注入 FxpLoader 账查询，store
  /// 本身不反向依赖装载器）。
  Future<void> syncIntoSites({
    Future<bool> Function(String pluginId)? fxpAlive,
  }) async {
    var rows = await readAccount();
    if (fxpAlive != null) {
      final dead = <HikerImportedRule>[];
      for (final row in rows) {
        if (row.origin == 'fxp' &&
            row.pluginId.isNotEmpty &&
            !await fxpAlive(row.pluginId)) {
          dead.add(row);
        }
      }
      if (dead.isNotEmpty) {
        final dir = await _storeDir();
        for (final row in dead) {
          final f = File('${dir.path}/${row.file}');
          if (await f.exists()) await f.delete();
        }
        final deadIds = {for (final r in dead) r.id};
        rows = [for (final r in rows) if (!deadIds.contains(r.id)) r];
        await _writeAccount(rows);
      }
    }
    await _applyRowsToSites(rows);
  }
}
