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

/// 单个小程序的 ant.storage 分区：一个 JSON 文件一应用，
/// 与安装目录平级存放——升级换目录不动它，卸载才删。
class MiniAppStoragePartition {
  MiniAppStoragePartition(this.file);

  final File file;
  Map<String, String>? _cache;

  Future<Map<String, String>> _load() async {
    final cache = _cache;
    if (cache != null) return cache;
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
    final entryFile = File(p.join(staging.path, manifest.entry));
    if (!await entryFile.exists()) {
      if (await staging.exists()) await staging.delete(recursive: true);
      throw FormatException('安装包里缺少入口文件：${manifest.entry}');
    }
    if (await target.exists()) await target.delete(recursive: true);
    await staging.rename(target.path);
    return manifest;
  }

  /// 卸载：安装目录与存储分区一起清（上游口径）。
  Future<void> deleteApp(String appId) async {
    final dir = await installedDir(appId);
    if (dir != null) await dir.delete(recursive: true);
    final partition = await storageOf(appId);
    await partition.clear();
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
