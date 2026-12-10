/// legado 书源导入与落账（多源合映 legado 批·件3）：书源 JSON 导入
/// （单源对象 / 数组批量）、按 bookSourceName+bookSourceUrl 去重、
/// 按 bookSourceType 分发进 DS 站点表同表合并。
///
/// 落账形态照凡人 imported_legado：一源一文件存
/// `<appSupport>/imported_legado/<id>.json`（原始 JSON），另加
/// index.json 账（凡人靠 SourceRegistry 持久化账，DS 等价物是
/// 本账 + SiteController 站行双写，启动对账以本账为准重建）。
/// 站行口径与 .exe 装载器同范式：装载器直建行（不走扫描目录）、
/// key 前缀 `legado_`、来源键集 legadoSiteKeys 独立记（不进
/// pluginSiteKeys——那是 .exe 插件站的键集，legado 源要能区分）、
/// category 显式必填（DS 空值默认补「影视」会混进视频名单）。
/// 小说/听书/漫画三类与 DS 自带同类同表合并消费（用户 13:58
/// 口径），不单独隔区。
import 'dart:io';

import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/log/audit_log.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/json_utils.dart';

import 'legado_source.dart';

/// bookSourceType → DS category（显式映射，禁止留空）。
String legadoCategoryFor(int sourceType) {
  switch (sourceType) {
    case 1:
      return '听书';
    case 2:
      return '漫画';
    default:
      return '小说';
  }
}

/// 一条已导入书源的账行。
class LegadoImportedSource {
  const LegadoImportedSource({
    required this.id,
    required this.name,
    required this.url,
    required this.sourceType,
    required this.file,
  });

  /// 稳定 id：FNV-1a(name + '\n' + url) 的 8 位 hex（去重键同源，
  /// 重复导入同名同址必落同一 id → 覆盖更新而非新增）。
  final String id;
  final String name;
  final String url;
  final int sourceType;

  /// 源文件相对名（imported_legado/<id>.json）。
  final String file;

  String get siteKey => 'legado_$id';
  String get category => legadoCategoryFor(sourceType);

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'url': url,
        'sourceType': sourceType,
        'file': file,
      };

  static LegadoImportedSource? fromJson(Map<String, dynamic> v) {
    final id = v['id']?.toString() ?? '';
    final file = v['file']?.toString() ?? '';
    if (id.isEmpty || file.isEmpty) return null;
    return LegadoImportedSource(
      id: id,
      name: v['name']?.toString() ?? id,
      url: v['url']?.toString() ?? '',
      sourceType: int.tryParse('${v['sourceType'] ?? 0}') ?? 0,
      file: file,
    );
  }

  /// 本行 → DS 站行（与导入建行同一口径，对账重建共用）。
  /// ext 存源文件绝对路径（引擎适配层据此读源），api 存书源根
  /// 地址（展示/兜底），sourceType='legado' 路由 T4Client 分发。
  T4Site toSite(String absolutePath) => T4Site(
        key: siteKey,
        name: name,
        api: url,
        ext: absolutePath,
        category: category,
        sourceType: 'legado',
      );
}

/// 一条被跳过的导入条目（带中文原因，汇总回执给用户）。
class LegadoImportSkip {
  const LegadoImportSkip(this.name, this.reason);
  final String name;
  final String reason;
}

/// 一次导入的结果汇总。
class LegadoImportOutcome {
  const LegadoImportOutcome({
    required this.added,
    required this.updated,
    required this.skipped,
  });
  final List<LegadoImportedSource> added;
  final List<LegadoImportedSource> updated;
  final List<LegadoImportSkip> skipped;

  int get usable => added.length + updated.length;
}

class LegadoStore {
  LegadoStore._();

  static final LegadoStore instance = LegadoStore._();

  /// 测试接缝：非 null 时用注入的支持目录代替 path_provider
  /// （同 FxpLoader.debugSupportDirectoryProvider 范式）。
  static Future<Directory> Function()? debugSupportDirectoryProvider;

  Future<Directory> _supportDir() {
    final provider = debugSupportDirectoryProvider;
    if (provider != null) return provider();
    return getApplicationSupportDirectory();
  }

  Future<Directory> _storeDir() async {
    final support = await _supportDir();
    final dir = Directory('${support.path}/imported_legado');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<File> _indexFile() async =>
      File('${(await _storeDir()).path}/index.json');

  /// FNV-1a 32 位（稳定跨运行，去重 id 的来源）。
  static String stableIdFor(String name, String url) {
    var hash = 0x811c9dc5;
    for (final unit in '$name\n$url'.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  Future<List<LegadoImportedSource>> readAccount() async {
    final file = await _indexFile();
    if (!await file.exists()) return const [];
    try {
      final decoded = JsonUtils.parse(await file.readAsString());
      if (decoded is Map && decoded['sources'] is List) {
        return [
          for (final raw in decoded['sources'] as List)
            if (raw is Map<String, dynamic>)
              LegadoImportedSource.fromJson(raw),
        ].whereType<LegadoImportedSource>().toList();
      }
    } catch (_) {}
    return const [];
  }

  Future<void> _writeAccount(List<LegadoImportedSource> rows) async {
    final file = await _indexFile();
    await file.writeAsString(
      JsonUtils.encode({'sources': [for (final r in rows) r.toJson()]}),
    );
  }

  /// 导入书源 JSON 文本（对象或对象数组）。坏源逐条跳过并给中文
  /// 原因；一条可用都没有时抛 StateError 汇总原因（凡人
  /// addLegadoImport 同口径）。
  Future<LegadoImportOutcome> importFromJsonText(String jsonText) async {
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
      throw StateError('阅读书源 JSON 必须是对象或对象数组');
    }

    final dir = await _storeDir();
    final account = await readAccount();
    final byId = {for (final r in account) r.id: r};
    final added = <LegadoImportedSource>[];
    final updated = <LegadoImportedSource>[];
    final skipped = <LegadoImportSkip>[
      for (var i = 0; i < nonObjectCount; i++)
        const LegadoImportSkip('', '条目不是书源对象，已跳过'),
    ];

    for (final raw in raws) {
      final source = LegadoSource(raw);
      if (source.name.isEmpty || source.url.isEmpty) {
        skipped.add(
          LegadoImportSkip(source.name, '缺少书源名或书源地址，已跳过'),
        );
        continue;
      }
      if (source.sourceType == 4) {
        skipped.add(
          LegadoImportSkip(source.name, '视频型书源本批不支持，已跳过'),
        );
        continue;
      }
      if (source.sourceType == 3) {
        skipped.add(
          LegadoImportSkip(
            source.name,
            '下载型书源只提供下载、不支持在线阅读，已跳过',
          ),
        );
        continue;
      }
      final id = stableIdFor(source.name, source.url);
      final fileName = '$id.json';
      await File('${dir.path}/$fileName')
          .writeAsString(JsonUtils.encode(raw));
      final row = LegadoImportedSource(
        id: id,
        name: source.name,
        url: source.url,
        sourceType: source.sourceType,
        file: fileName,
      );
      (byId.containsKey(id) ? updated : added).add(row);
      byId[id] = row;
    }

    if (added.isEmpty && updated.isEmpty) {
      final first = skipped.isNotEmpty ? skipped.first.reason : '无可用条目';
      throw StateError('没有可用的书源：$first');
    }
    final rows = byId.values.toList();
    await _writeAccount(rows);
    await _applyRowsToSites(rows);
    Audit.log(
      'legado.import',
      after: {
        'added': '${added.length}',
        'updated': '${updated.length}',
        'skipped': '${skipped.length}',
      },
    );
    return LegadoImportOutcome(
      added: added,
      updated: updated,
      skipped: skipped,
    );
  }

  /// 把账行同步进站点表：账内行建/更新站行，账外残留的 legado
  /// 站行摘除（只动 legadoSiteKeys 标记内的行，其它来源不碰）。
  Future<void> _applyRowsToSites(List<LegadoImportedSource> rows) async {
    if (!Get.isRegistered<SiteController>()) return;
    final dir = await _storeDir();
    final c = SiteController.to;
    final wantKeys = {for (final r in rows) r.siteKey};
    final stale =
        c.legadoSiteKeys.where((k) => !wantKeys.contains(k)).toList();
    await c.suspendPersistDuring(() async {
      for (final k in stale) {
        c.removeSite(k);
      }
      for (final row in rows) {
        c.addSite(row.toSite('${dir.path}/${row.file}'));
      }
    });
    c.markLegadoSites(wantKeys);
    if (stale.isNotEmpty) c.unmarkLegadoSites(stale);
  }

  /// 启动对账：以落盘账为准重建/清理 legado 站行
  /// （PluginIntakeService.onInit 触发，同 FxpLoader 对账范式）。
  Future<void> syncIntoSites() async {
    final rows = await readAccount();
    await _applyRowsToSites(rows);
  }

  /// 卸载一条书源：删源文件、摘账、摘站行。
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
    Audit.log('legado.remove', after: {'siteKey': siteKey});
    return true;
  }
}
