// 小程序安装器＋已装账＋存储分区（J8 宿主 S1 骨架）。
//
// 底本：魔蚁现行实现 lib/miniapp/mini_app_store.dart（用户自家树，
// 跨线移植），按立项书 §1.2/§二.3 N2 与上游包限额校准，差异：
// - 包限额真查：单文件 ≤20MB、解开总量 ≤100MB、文件 ≤2,000、
//   符号链接条目拒（魔蚁只查路径安全）；
// - 升级判定只看 versionCode 且必须变大（魔蚁无此门，同版/降版
//   会静默覆盖，与上游「不升 versionCode 永不替换」冲突）；
// - 装包后真查 entry 文件在包内（缺 entry 是最常见的坏包形态）；
// - 存储分区独立于安装目录（根下 .storage/<appId>.json）：升级
//   清旧版目录不伤 ant.storage 数据，卸载连数据清（上游口径；
//   魔蚁把存储放 SharedPreferences 达到同效，本壳改文件分区，
//   语义一致且可离线自测）；
// - 文件夹导入跳过 .git/.svn/node_modules/.DS_Store（上游口径）。
//
// S3 增量：
// - 在线站型：manifest-only 安装（installFromManifestJson，
//   魔蚁同名件移植＋本壳升级门口径）与按网址拉取安装
//   （installFromManifestUrl：拉 manifest.json 本体→校验→
//   落账，拉的是清单不是页面）；zip/文件夹装在线站型时
//   _promote 跳过 entry 文件在包门（页面在远端）；
// - 启停开关：停用集落根下 .disabled.json（与 .storage 同
//   级的宿主自有状态，升级不伤、卸载清账），运行时
//   ensureRunning 对停用应用拒启（执法点在运行时，任何入
//   口都绕不过）；停用不删数据，随时可再启用。
//
// 已装账 = 磁盘实况（逐目录读清单折算），不另建第二份账
// （FXPK 装载器账折算的同款思路，见立项书 §二.1）。
import 'dart:convert' show utf8;
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'mini_app_manifest.dart';

/// 包限额（上游口径，魔蚁同）。
const int kMiniAppMaxFiles = 2000;
const int kMiniAppMaxSingleFileBytes = 20 * 1024 * 1024;
const int kMiniAppMaxTotalBytes = 100 * 1024 * 1024;

/// 文件夹导入跳过的名字（上游口径）。
const Set<String> kMiniAppImportSkipNames = {
  '.git',
  '.svn',
  'node_modules',
  '.DS_Store',
};

/// 在线清单拉取（可注入便于自检）：给 manifest.json 网址，
/// 回清单文本。默认实现走 dart:io（30 秒超时、正文 ≤1MB）。
typedef MiniAppManifestFetch = Future<String> Function(String url);

Future<String> ioMiniAppManifestFetch(String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
    throw const FormatException('清单网址只支持 http/https');
  }
  final client = HttpClient();
  try {
    final request = await client
        .getUrl(uri)
        .timeout(const Duration(seconds: 30));
    final response = await request.close().timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw FormatException('拉取清单失败：HTTP ${response.statusCode}');
    }
    final bytes = <int>[];
    await for (final chunk in response) {
      bytes.addAll(chunk);
      if (bytes.length > 1024 * 1024) {
        throw const FormatException('清单文件超过 1MB');
      }
    }
    return utf8.decode(bytes);
  } finally {
    client.close(force: true);
  }
}

/// 单个小程序的 ant.storage 分区：一个 JSON 文件一应用，
/// 与安装目录平级存放——升级换目录不动它，卸载才删。
class MiniAppStoragePartition {
  MiniAppStoragePartition(this.file);

  final File file;
  Map<String, String>? _cache;

  Future<Map<String, String>> _load() async {
    final cache = _cache;
    // 缓存命中以文件仍在为前提：卸载/外部删除把文件清掉
    // 后，其它分区实例不许再回缓存里的旧值（S3 对账抓到：
    // deleteApp 用的是另一个实例清文件，旧实例缓存曾把已
    // 卸载应用的数据又报回来）。
    if (cache != null && await file.exists()) return cache;
    var map = <String, String>{};
    if (await file.exists()) {
      final decoded = JsonUtils.parseMap(await file.readAsString());
      if (decoded != null) {
        map = decoded.map((k, v) => MapEntry(k, v?.toString() ?? ''));
      }
    }
    _cache = map;
    return map;
  }

  Future<void> _save() async {
    await file.parent.create(recursive: true);
    await file.writeAsString(JsonUtils.encode(_cache ?? const {}));
  }

  Future<String?> get(String key) async => (await _load())[key];

  Future<void> set(String key, String value) async {
    (await _load())[key] = value;
    await _save();
  }

  Future<void> remove(String key) async {
    (await _load()).remove(key);
    await _save();
  }

  Future<List<String>> keys() async => (await _load()).keys.toList();

  Future<void> clear() async {
    _cache = <String, String>{};
    if (await file.exists()) await file.delete();
  }
}

class MiniAppStore {
  MiniAppStore({Directory? rootOverride}) : _rootOverride = rootOverride;

  final Directory? _rootOverride;

  /// 分账钩子（S4）：装成（含升级转正与 manifest-only 落账）
  /// 后、卸载后各回调一次，装配层（MiniAppHost）据此维护
  /// 归属账。默认 null＝不记账——直用 store 的测试与旧路径
  /// 行为逐字不变；钩子失败不回滚安装（记账是隔离面，
  /// 不是安装成败面）。
  Future<void> Function(String appId)? onAppInstalled;
  Future<void> Function(String appId)? onAppRemoved;

  Future<void> _notifyInstalled(String appId) async {
    final hook = onAppInstalled;
    if (hook == null) return;
    try {
      await hook(appId);
    } catch (_) {
      // 记账失败不回滚安装：归属缺印时 ownerOf 按内置包账
      // 兜底，最坏是隔离面归属不准，不假装安装失败。
    }
  }

  Future<void> _notifyRemoved(String appId) async {
    final hook = onAppRemoved;
    if (hook == null) return;
    try {
      await hook(appId);
    } catch (_) {
      // 同 _notifyInstalled：摘账失败不回滚卸载。
    }
  }

  Future<Directory> get root async {
    final override = _rootOverride;
    if (override != null) return override;
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'miniapps'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<Directory> _storageDir() async {
    final base = await root;
    final dir = Directory(p.join(base.path, '.storage'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// 某应用的存储分区（文件可能尚不存在，读写时自建）。
  Future<MiniAppStoragePartition> storageOf(String appId) async {
    final dir = await _storageDir();
    return MiniAppStoragePartition(File(p.join(dir.path, '$appId.json')));
  }

  Future<List<MiniAppManifest>> listInstalled() async {
    final base = await root;
    if (!await base.exists()) return const [];
    final items = <MiniAppManifest>[];
    await for (final entity in base.list()) {
      if (entity is! Directory) continue;
      if (p.basename(entity.path).startsWith('.')) continue;
      final manifest = await readManifest(entity);
      if (manifest != null && manifest.isValid) items.add(manifest);
    }
    items.sort((a, b) => a.name.compareTo(b.name));
    return items;
  }

  Future<MiniAppManifest?> readManifest(Directory dir) async {
    final file = File(p.join(dir.path, 'manifest.json'));
    if (!await file.exists()) return null;
    try {
      return MiniAppManifest.tryParse(await file.readAsString());
    } catch (_) {
      return null;
    }
  }

  Future<Directory?> installedDir(String appId) async {
    final base = await root;
    final dir = Directory(p.join(base.path, appId));
    if (!await dir.exists()) return null;
    return dir;
  }

  Future<MiniAppManifest?> installedManifest(String appId) async {
    final dir = await installedDir(appId);
    if (dir == null) return null;
    return readManifest(dir);
  }

  Future<MiniAppManifest> installFromZipBytes(
    List<int> bytes, {
    String? expectedMd5,
  }) async {
    if (expectedMd5 != null && expectedMd5.isNotEmpty) {
      final actual = md5.convert(bytes).toString();
      if (actual != expectedMd5.toLowerCase()) {
        throw const FormatException('安装包校验失败：md5 不一致');
      }
    }
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } catch (_) {
      throw const FormatException('安装包不是合法的 zip 包');
    }
    return _installArchive(archive);
  }

  Future<MiniAppManifest> installFromZipFile(
    File file, {
    String? expectedMd5,
  }) async {
    return installFromZipBytes(
      await file.readAsBytes(),
      expectedMd5: expectedMd5,
    );
  }

  Future<MiniAppManifest> installFromDirectory(Directory source) async {
    final manifest = await readManifest(source);
    if (manifest == null) {
      throw const FormatException('文件夹里没有合法的 manifest.json');
    }
    _throwIfInvalid(manifest);
    final base = await root;
    final staging = Directory(p.join(base.path, '.staging-${manifest.appId}'));
    if (await staging.exists()) await staging.delete(recursive: true);
    await _copyDirectory(source, staging);
    return _promote(staging, manifest);
  }

  /// manifest-only 安装（在线站型，S3）：只带一份 manifest
  /// 本体（entry 为 http(s) 网址、包内无页面文件），落盘只写
  /// manifest.json，与本地包型共用同一安装账（listInstalled
  /// 同样折算得出）。升级门与 zip 路同口径（versionCode 必
  /// 须变大）——魔蚁同名件无门、整目录替换，本壳按 S1 定版
  /// 补齐；存储分区在目录外，换账不伤 ant.storage 数据。
  Future<MiniAppManifest> installFromManifestJson(String manifestJson) async {
    final manifest = MiniAppManifest.tryParse(manifestJson);
    if (manifest == null) {
      throw const FormatException('manifest.json 不合法');
    }
    _throwIfInvalid(manifest);
    if (!manifest.entryIsRemote) {
      throw const FormatException(
        'manifest-only 安装只收在线站型（entry 为 http/https 网址）',
      );
    }
    final base = await root;
    final target = Directory(p.join(base.path, manifest.appId));
    final existing = await readManifest(target);
    if (existing != null && manifest.versionCode <= existing.versionCode) {
      throw FormatException(
        '版本号没有变大：已装 ${existing.versionCode}，新包 ${manifest.versionCode}'
        '（更新判定只看 versionCode）',
      );
    }
    if (await target.exists()) await target.delete(recursive: true);
    await target.create(recursive: true);
    await File(p.join(target.path, 'manifest.json'))
        .writeAsString(JsonUtils.encode(manifest.toJson()));
    await _notifyInstalled(manifest.appId);
    return manifest;
  }

  /// 按网址拉取安装（在线站型，S3）：拉的是 manifest.json
  /// 本体（不是页面），校验与落账走 installFromManifestJson
  /// 同一路。
  Future<MiniAppManifest> installFromManifestUrl(
    String url, {
    MiniAppManifestFetch? fetch,
  }) async {
    final text = await (fetch ?? ioMiniAppManifestFetch)(url);
    return installFromManifestJson(text);
  }

  Future<MiniAppManifest> _installArchive(Archive archive) async {
    var fileCount = 0;
    var totalBytes = 0;
    for (final entry in archive.files) {
      if (!isSafeZipEntryName(entry.name)) {
        throw FormatException('安装包里有非法路径：${entry.name}');
      }
      if (!entry.isFile) continue;
      // zip 条目 unix 模式的高 4 位是文件类型，0xA = 符号链接。
      if ((entry.mode & 0xF000) == 0xA000) {
        throw FormatException('安装包里有符号链接（不收）：${entry.name}');
      }
      fileCount++;
      totalBytes += entry.size;
      if (entry.size > kMiniAppMaxSingleFileBytes) {
        throw FormatException('单个文件超过 20MB：${entry.name}');
      }
    }
    if (fileCount > kMiniAppMaxFiles) {
      throw FormatException('安装包文件数超过 $kMiniAppMaxFiles 个');
    }
    if (totalBytes > kMiniAppMaxTotalBytes) {
      throw const FormatException('安装包解开后超过 100MB');
    }
    final manifestEntry = _findManifestEntry(archive);
    if (manifestEntry == null) {
      throw const FormatException('安装包里没有 manifest.json');
    }
    final prefix = _commonPrefix(manifestEntry.name);
    final manifest = _parseManifestBytes(manifestEntry.content);
    if (manifest == null) {
      throw const FormatException('安装包里的 manifest.json 不合法');
    }
    _throwIfInvalid(manifest);
    final base = await root;
    final staging = Directory(p.join(base.path, '.staging-${manifest.appId}'));
    if (await staging.exists()) await staging.delete(recursive: true);
    await staging.create(recursive: true);
    try {
      for (final entry in archive.files) {
        if (!entry.isFile) continue;
        final name = entry.name.replaceAll('\\', '/');
        if (prefix.isNotEmpty && !name.startsWith(prefix)) continue;
        final relative = prefix.isEmpty ? name : name.substring(prefix.length);
        if (relative.isEmpty) continue;
        final targetPath = safeJoinPath(staging.path, relative);
        if (targetPath == null) {
          throw FormatException('安装包里有非法路径：${entry.name}');
        }
        final target = File(targetPath);
        await target.parent.create(recursive: true);
        await target.writeAsBytes(entry.content);
      }
    } catch (_) {
      if (await staging.exists()) await staging.delete(recursive: true);
      rethrow;
    }
    return _promote(staging, manifest);
  }

  /// 暂存目录转正：先过升级门（versionCode 必须变大）与 entry
  /// 在包门，再换目录。存储分区在目录外，换目录不伤数据。
  Future<MiniAppManifest> _promote(
    Directory staging,
    MiniAppManifest manifest,
  ) async {
    final base = await root;
    final target = Directory(p.join(base.path, manifest.appId));
    final existing = await readManifest(target);
    if (existing != null && manifest.versionCode <= existing.versionCode) {
      if (await staging.exists()) await staging.delete(recursive: true);
      throw FormatException(
        '版本号没有变大：已装 ${existing.versionCode}，新包 ${manifest.versionCode}'
        '（更新判定只看 versionCode）',
      );
    }
    // 在线站型的页面在远端，包内没有 entry 文件可查（S3）。
    if (!manifest.entryIsRemote) {
      final entryFile = File(p.join(staging.path, manifest.entry));
      if (!await entryFile.exists()) {
        if (await staging.exists()) await staging.delete(recursive: true);
        throw FormatException('安装包里缺少入口文件：${manifest.entry}');
      }
    }
    if (await target.exists()) await target.delete(recursive: true);
    await staging.rename(target.path);
    await _notifyInstalled(manifest.appId);
    return manifest;
  }

  /// 卸载：安装目录与存储分区一起清（上游口径），停用账
  /// 一并摘除（S3）。
  Future<void> deleteApp(String appId) async {
    final dir = await installedDir(appId);
    if (dir != null) await dir.delete(recursive: true);
    final partition = await storageOf(appId);
    await partition.clear();
    await setDisabled(appId, false);
    await _notifyRemoved(appId);
  }

  // ------------------------------------------------------ 启停（S3）

  Set<String>? _disabledCache;

  Future<File> _disabledFile() async {
    final base = await root;
    return File(p.join(base.path, '.disabled.json'));
  }

  /// 停用集（appId 集合）：落根下 .disabled.json，与安装目录
  /// 平级——升级换目录不伤此账，卸载经 deleteApp 摘除。
  Future<Set<String>> disabledAppIds() async {
    final cache = _disabledCache;
    if (cache != null) return cache;
    var ids = <String>{};
    final file = await _disabledFile();
    if (await file.exists()) {
      final decoded = JsonUtils.parse(await file.readAsString());
      if (decoded is List) {
        ids = decoded.map((item) => item.toString()).toSet();
      }
    }
    _disabledCache = ids;
    return ids;
  }

  Future<bool> isDisabled(String appId) async =>
      (await disabledAppIds()).contains(appId);

  Future<void> setDisabled(String appId, bool disabled) async {
    final ids = await disabledAppIds();
    final changed = disabled ? ids.add(appId) : ids.remove(appId);
    if (!changed) return;
    final file = await _disabledFile();
    await file.parent.create(recursive: true);
    await file.writeAsString(JsonUtils.encode(ids.toList()));
  }

  void _throwIfInvalid(MiniAppManifest manifest) {
    final errors = manifest.validate();
    if (errors.isNotEmpty) {
      throw FormatException('清单校验失败：${errors.join('；')}');
    }
  }

  ArchiveFile? _findManifestEntry(Archive archive) {
    ArchiveFile? nested;
    for (final entry in archive.files) {
      if (!entry.isFile) continue;
      final name = entry.name.replaceAll('\\', '/');
      if (name == 'manifest.json') return entry;
      if (name.endsWith('/manifest.json') && nested == null) nested = entry;
    }
    return nested;
  }

  String _commonPrefix(String manifestName) {
    final name = manifestName.replaceAll('\\', '/');
    final index = name.lastIndexOf('/');
    if (index < 0) return '';
    return name.substring(0, index + 1);
  }

  MiniAppManifest? _parseManifestBytes(List<int> bytes) {
    try {
      return MiniAppManifest.tryParse(utf8.decode(bytes));
    } catch (_) {
      return null;
    }
  }

  Future<void> _copyDirectory(Directory source, Directory target) async {
    await target.create(recursive: true);
    await for (final entity in source.list(recursive: false)) {
      final name = p.basename(entity.path);
      if (kMiniAppImportSkipNames.contains(name)) continue;
      if (entity is Directory) {
        await _copyDirectory(entity, Directory(p.join(target.path, name)));
      } else if (entity is File) {
        await entity.copy(p.join(target.path, name));
      }
    }
  }
}
