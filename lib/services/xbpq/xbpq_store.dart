/// XBPQ 规则导入与落账（多源合映 XBPQ 原生引擎批，清单 J6）：
/// XBPQ JSON 导入（单规则对象 / 数组批量）、按 站名+主页url
/// 去重、落进 DS 站点表登记为一类站点（视频区）。
///
/// 落账形态照 legado 账范式：一规则一文件存
/// `<appSupport>/imported_xbpq/<id>.json`（原始 JSON），另加
/// index.json 账，启动对账以本账为准重建站行。站行口径：
/// key 前缀 `xbpq_`、来源键集 xbpqSiteKeys 独立记、category
/// 显式「影视」（DS 空值默认补「影视」本就同值，仍显式写明
/// 不留含混）、sourceType='xbpq' 路由 T4Client 分发、ext 存
/// 规则文件绝对路径、api 存主页（展示根）。
///
/// 导入校验（逐条中文原因）：站名/主页url/分类url 缺一即跳
/// 过；带「页面解密」扩展字段（壳子私有加密页，非 XBPQ 标准
/// 构造）的规则照常登记，但回执带警告——标准引擎按锚执行，
/// 解密页构造不在标准覆盖内，取不到数时以实拉结果为准，
/// 不冒充支持。
import 'dart:io';

import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/log/audit_log.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/json_utils.dart';

import 'xbpq_rule.dart';

/// 一条已导入 XBPQ 规则的账行。
class XbpqImportedRule {
  const XbpqImportedRule({
    required this.id,
    required this.name,
    required this.home,
    required this.file,
  });

  /// 稳定 id：FNV-1a(name + '\n' + home) 的 8 位 hex（去重键
  /// 同源，重复导入同名同址必落同一 id → 覆盖更新）。
  final String id;
  final String name;
  final String home;

  /// 规则文件相对名（imported_xbpq/<id>.json）。
  final String file;

  String get siteKey => 'xbpq_$id';

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'home': home,
    'file': file,
  };

  static XbpqImportedRule? fromJson(Map<String, dynamic> v) {
    final id = v['id']?.toString() ?? '';
    final file = v['file']?.toString() ?? '';
    if (id.isEmpty || file.isEmpty) return null;
    return XbpqImportedRule(
      id: id,
      name: v['name']?.toString() ?? id,
      home: v['home']?.toString() ?? '',
      file: file,
    );
  }

  /// 本行 → DS 站行（与导入建行同一口径，对账重建共用）。
  T4Site toSite(String absolutePath) => T4Site(
    key: siteKey,
    name: name,
    api: home,
    ext: absolutePath,
    category: '影视',
    sourceType: 'xbpq',
  );
}

/// 一条被跳过的导入条目（带中文原因）。
class XbpqImportSkip {
  const XbpqImportSkip(this.name, this.reason);
  final String name;
  final String reason;
}

/// 一次导入的结果汇总（warnings＝已登记但带边界说明的条目）。
class XbpqImportOutcome {
  const XbpqImportOutcome({
    required this.added,
    required this.updated,
    required this.skipped,
    required this.warnings,
  });
  final List<XbpqImportedRule> added;
  final List<XbpqImportedRule> updated;
  final List<XbpqImportSkip> skipped;
  final List<XbpqImportSkip> warnings;

  int get usable => added.length + updated.length;
}

class XbpqStore {
  XbpqStore._();

  static final XbpqStore instance = XbpqStore._();

  /// 测试接缝：非 null 时用注入的支持目录代替 path_provider
  /// （同 LegadoStore.debugSupportDirectoryProvider 范式）。
  static Future<Directory> Function()? debugSupportDirectoryProvider;

  Future<Directory> _supportDir() {
    final provider = debugSupportDirectoryProvider;
    if (provider != null) return provider();
    return getApplicationSupportDirectory();
  }

  Future<Directory> _storeDir() async {
    final support = await _supportDir();
    final dir = Directory('${support.path}/imported_xbpq');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<File> _indexFile() async =>
      File('${(await _storeDir()).path}/index.json');

  /// FNV-1a 32 位（稳定跨运行，去重 id 的来源）。
  static String stableIdFor(String name, String home) {
    var hash = 0x811c9dc5;
    for (final unit in '$name\n$home'.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  Future<List<XbpqImportedRule>> readAccount() async {
    final file = await _indexFile();
    if (!await file.exists()) return const [];
    try {
      final decoded = JsonUtils.parse(await file.readAsString());
      if (decoded is Map && decoded['sources'] is List) {
        return [
          for (final raw in decoded['sources'] as List)
            if (raw is Map<String, dynamic>) XbpqImportedRule.fromJson(raw),
        ].whereType<XbpqImportedRule>().toList();
      }
    } catch (_) {}
    return const [];
  }

  Future<void> _writeAccount(List<XbpqImportedRule> rows) async {
    final file = await _indexFile();
    await file.writeAsString(
      JsonUtils.encode({
        'sources': [for (final r in rows) r.toJson()],
      }),
    );
  }

  /// 导入 XBPQ JSON 文本（对象或对象数组）。坏规则逐条跳过并
  /// 给中文原因；一条可用都没有时抛 StateError 汇总原因。
  Future<XbpqImportOutcome> importFromJsonText(String jsonText) async {
    final decoded = JsonUtils.parse(jsonText.trim());
    final raws = <Map<String, dynamic>>[];
    var nonObjectCount = 0;
    if (decoded is Map<String, dynamic>) {
      raws.add(decoded);
    } else if (decoded is List) {
      for (final item in decoded) {
        if (item is Map<String, dynamic>) {
          raws.add(item);
        } else {
          nonObjectCount++;
        }
      }
    } else {
      throw StateError('XBPQ 规则 JSON 必须是对象或对象数组');
    }

    final dir = await _storeDir();
    final account = await readAccount();
    final byId = {for (final r in account) r.id: r};
    final added = <XbpqImportedRule>[];
    final updated = <XbpqImportedRule>[];
    final skipped = <XbpqImportSkip>[
      for (var i = 0; i < nonObjectCount; i++)
        const XbpqImportSkip('', '条目不是规则对象，已跳过'),
    ];
    final warnings = <XbpqImportSkip>[];

    for (final raw in raws) {
      final rule = XbpqRule.fromJson(raw);
      if (rule.name.isEmpty) {
        skipped.add(const XbpqImportSkip('', '缺少站名，已跳过'));
        continue;
      }
      if (rule.homeUrl.isEmpty) {
        skipped.add(XbpqImportSkip(rule.name, '缺少主页url，已跳过'));
        continue;
      }
      if (rule.categoryUrl.isEmpty) {
        skipped.add(XbpqImportSkip(rule.name, '缺少分类url，已跳过'));
        continue;
      }
      if (rule.pageDecrypt.isNotEmpty) {
        warnings.add(
          XbpqImportSkip(
            rule.name,
            '带「页面解密」扩展（${rule.pageDecrypt}），非 XBPQ 标准构造：'
            '已登记，标准引擎按锚执行，解密页部分可能取不到数',
          ),
        );
      }
      final id = stableIdFor(rule.name, rule.homeUrl);
      final fileName = '$id.json';
      await File('${dir.path}/$fileName').writeAsString(JsonUtils.encode(raw));
      final row = XbpqImportedRule(
        id: id,
        name: rule.name,
        home: rule.homeUrl,
        file: fileName,
      );
      (byId.containsKey(id) ? updated : added).add(row);
      byId[id] = row;
    }

    if (added.isEmpty && updated.isEmpty) {
      final first = skipped.isNotEmpty ? skipped.first.reason : '无可用条目';
      throw StateError('没有可用的 XBPQ 规则：$first');
    }
    final rows = byId.values.toList();
    await _writeAccount(rows);
    await _applyRowsToSites(rows);
    Audit.log(
      'xbpq.import',
      after: {
        'added': '${added.length}',
        'updated': '${updated.length}',
        'skipped': '${skipped.length}',
        'warnings': '${warnings.length}',
      },
    );
    return XbpqImportOutcome(
      added: added,
      updated: updated,
      skipped: skipped,
      warnings: warnings,
    );
  }

  /// 把账行同步进站点表：账内行建/更新站行，账外残留的 xbpq
  /// 站行摘除（只动 xbpqSiteKeys 标记内的行）。
  Future<void> _applyRowsToSites(List<XbpqImportedRule> rows) async {
    if (!Get.isRegistered<SiteController>()) return;
    final dir = await _storeDir();
    final c = SiteController.to;
    final wantKeys = {for (final r in rows) r.siteKey};
    final stale = c.xbpqSiteKeys.where((k) => !wantKeys.contains(k)).toList();
    await c.suspendPersistDuring(() async {
      for (final k in stale) {
        c.removeSite(k);
      }
      for (final row in rows) {
        c.addSite(row.toSite('${dir.path}/${row.file}'));
      }
    });
    c.markXbpqSites(wantKeys);
    if (stale.isNotEmpty) c.unmarkXbpqSites(stale);
  }

  /// 启动对账：以落盘账为准重建/清理 xbpq 站行
  /// （PluginIntakeService.onInit 触发）。
  Future<void> syncIntoSites() async {
    final rows = await readAccount();
    await _applyRowsToSites(rows);
  }

  /// 卸载一条规则：删规则文件、摘账、摘站行。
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
    Audit.log('xbpq.remove', after: {'siteKey': siteKey});
    return true;
  }
}
