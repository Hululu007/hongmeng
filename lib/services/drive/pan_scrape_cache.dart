/// 网盘刮削持久缓存（调查 §4.6：结果落库缓存、增量刮、
/// 失败负缓存）：SharedPreferences 单键 JSON，按「网盘条
/// 目 ID」存一份、按「刮后番号/TMDB 标识」再索引一份——
/// 同一番号换个文件夹出现直接命中，不重复打站点。
library;

import 'package:ds_player/utils/json_utils.dart';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'drive_prefs.dart';

import 'pan_scrape_models.dart';

/// 一条缓存记录：meta 为 null 表示负缓存（刮过但没刮到）。
class PanScrapeCacheRecord {
  const PanScrapeCacheRecord({
    required this.atMs,
    required this.identityKey,
    this.meta,
    this.archivedCategory = '',
    this.fileName = '',
    this.folderId = '',
    this.folderPath = '',
    this.generation = 0,
  });

  final int atMs;
  final String identityKey;
  final PanScrapedMeta? meta;

  /// 记录代次（19:29 定版）：写入时由文件式缓存盖当前代次
  /// 章；清扫只对旧代次记录动手（作废三类误判），新代次
  /// 记录是重刮后的现行成果、不被误清。Prefs/内存实现不
  /// 盖章恒 0（=最旧代次）。
  final int generation;

  /// 原始文件名（2026-11-30 镜像批件①）：海报墙点卡直达
  /// 靠它给引擎种条目（引擎详情/播放只认文件名重建的条
  /// 目）。老记录没有这个字段、读回为空串，点卡时如实提
  /// 示、进文件夹打开一次即由重刮补上。
  final String fileName;

  /// 归档标记（2026-11-28 补移动批）：本条目已被真实移动
  /// 归入的分类 id；空 = 未归档。归档幂等靠它：标记与目
  /// 标分类一致时重复执行直接跳过、不重复移。
  final String archivedCategory;

  /// 条目当前所在文件夹 id（2026-11-30 自动整理批）：刮
  /// 削发现时按发现位置写入、整理移动成功后按新位置改
  /// 写——「移动后同步更新刮削记录的位置」的落点。空 =
  /// 还没记过位置（老存档兼容）。播放/海报墙凭条目键取
  /// 数、不依赖本字段，位置只作记账与整理规划的依据。
  final String folderId;

  /// 条目当前所在文件夹全路径（根下相对、段以 / 连，根
  /// 目录为空串），与 [folderId] 同步维护。
  final String folderPath;

  bool get isNegative => meta == null;

  PanScrapeCacheRecord withArchivedCategory(String categoryId) =>
      PanScrapeCacheRecord(
        atMs: atMs,
        identityKey: identityKey,
        meta: meta,
        archivedCategory: categoryId,
        fileName: fileName,
        folderId: folderId,
        folderPath: folderPath,
        generation: generation,
      );

  PanScrapeCacheRecord withLocation(String folderId, String folderPath) =>
      PanScrapeCacheRecord(
        atMs: atMs,
        identityKey: identityKey,
        meta: meta,
        archivedCategory: archivedCategory,
        fileName: fileName,
        folderId: folderId,
        folderPath: folderPath,
        generation: generation,
      );

  /// 换元数据（清扫「只清字段」用：其余记账字段原样保留）。
  PanScrapeCacheRecord withMeta(PanScrapedMeta? next) =>
      PanScrapeCacheRecord(
        atMs: atMs,
        identityKey: identityKey,
        meta: next,
        archivedCategory: archivedCategory,
        fileName: fileName,
        folderId: folderId,
        folderPath: folderPath,
        generation: generation,
      );

  Map<String, dynamic> toJson() => {
    'at': atMs,
    'idk': identityKey,
    'meta': meta?.toJson(),
    if (archivedCategory.isNotEmpty) 'arc': archivedCategory,
    if (fileName.isNotEmpty) 'fn': fileName,
    if (folderId.isNotEmpty) 'fid': folderId,
    if (folderPath.isNotEmpty) 'fpath': folderPath,
    if (generation > 0) 'gen': generation,
  };

  factory PanScrapeCacheRecord.fromJson(Map<String, dynamic> json) {
    final rawMeta = json['meta'];
    return PanScrapeCacheRecord(
      atMs: (json['at'] as num?)?.toInt() ?? 0,
      identityKey: json['idk']?.toString() ?? '',
      meta: rawMeta is Map<String, dynamic>
          ? PanScrapedMeta.fromJson(rawMeta)
          : null,
      archivedCategory: json['arc']?.toString() ?? '',
      fileName: json['fn']?.toString() ?? '',
      folderId: json['fid']?.toString() ?? '',
      folderPath: json['fpath']?.toString() ?? '',
      generation: (json['gen'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 缓存存取（可整体注入内存实现供测试）。
abstract class PanScrapeCache {
  Future<PanScrapeCacheRecord?> byItem(String itemKey);
  Future<PanScrapeCacheRecord?> byIdentity(String identityKey);

  /// 全部记录快照（条目键 → 记录），只读。媒体库海报墙
  /// 枚举刮削成果组墙用；不改任何既有读写语义。
  Future<Map<String, PanScrapeCacheRecord>> allRecords();

  /// 写一条记录。[fileName] 是原始文件名（海报墙直达种子
  /// 用）；为空时保留旧记录已有的文件名，不冲掉。
  Future<void> put(
    String itemKey,
    String identityKey,
    PanScrapedMeta? meta, {
    String fileName = '',
  });

  /// 给条目打归档标记（记录不存在时不动）。同一条目重复
  /// 刮削（put 覆盖）时，只要识别钥匙没变，标记保留——
  /// 幂等不因重刮失效；钥匙变了（改名/换内容）标记作废。
  Future<void> markArchived(String itemKey, String categoryId);

  /// 同步条目的当前位置（记录不存在时不动）：刮削发现
  /// 时按发现位置对齐、整理移动成功后按新位置改写。put
  /// 覆盖时与归档标记同口径——钥匙没变保留位置（位置的
  /// 权威更新走本方法，put 不猜位置）。
  Future<void> markLocation(String itemKey, String folderId, String folderPath);
  Future<void> remove(String itemKey);

  /// 只换元数据不动记账（清扫「瞎猜字段只清字段」用）；
  /// 记录不存在时不动。
  Future<void> updateMeta(String itemKey, PanScrapedMeta? meta);
}

/// SharedPreferences 实现：容量上限按最旧淘汰。
class PanScrapePrefsCache implements PanScrapeCache {
  PanScrapePrefsCache({
    Future<SharedPreferences> Function()? prefsProvider,
    this.maxEntries = 800,
    int Function()? nowMs,
  }) : _prefsProvider = prefsProvider ?? SharedPreferences.getInstance,
       _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  static const String storageKey = 'hm_pan_scrape_cache_v1';

  final Future<SharedPreferences> Function() _prefsProvider;
  final int maxEntries;
  final int Function() _nowMs;

  Map<String, PanScrapeCacheRecord>? _items;
  Map<String, String>? _identityIndex;

  Future<void> _ensureLoaded() async {
    if (_items != null) return;
    _items = {};
    _identityIndex = {};
    try {
      final prefs = await _prefsProvider();
      final raw = prefs.getString(storageKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = JsonUtils.parse(raw);
      if (decoded is! Map<String, dynamic>) return;
      final items = decoded['items'];
      if (items is Map) {
        for (final entry in items.entries) {
          final value = entry.value;
          if (value is Map<String, dynamic>) {
            final record = PanScrapeCacheRecord.fromJson(value);
            _items![entry.key.toString()] = record;
            if (record.identityKey.isNotEmpty) {
              _identityIndex![record.identityKey] = entry.key.toString();
            }
          }
        }
      }
    } catch (_) {
      _items = {};
      _identityIndex = {};
    }
  }

  Future<void> _persist() async {
    try {
      final prefs = await _prefsProvider();
      await prefs.setString(
        storageKey,
        JsonUtils.encode({
          'items': {
            for (final entry in _items!.entries)
              entry.key: entry.value.toJson(),
          },
        }),
      );
    } catch (_) {
      // 缓存写失败不挡刮削主流程。
    }
  }

  @override
  Future<Map<String, PanScrapeCacheRecord>> allRecords() async {
    await _ensureLoaded();
    return Map.unmodifiable(_items!);
  }

  @override
  Future<PanScrapeCacheRecord?> byItem(String itemKey) async {
    await _ensureLoaded();
    return _items![itemKey];
  }

  @override
  Future<PanScrapeCacheRecord?> byIdentity(String identityKey) async {
    await _ensureLoaded();
    final itemKey = _identityIndex![identityKey];
    if (itemKey == null) return null;
    return _items![itemKey];
  }

  @override
  Future<void> put(
    String itemKey,
    String identityKey,
    PanScrapedMeta? meta, {
    String fileName = '',
  }) async {
    await _ensureLoaded();
    final previous = _items![itemKey];
    _items![itemKey] = PanScrapeCacheRecord(
      atMs: _nowMs(),
      identityKey: identityKey,
      meta: meta,
      // 归档标记保留：同一条目、同一识别钥匙的重刮不冲掉
      // 已归档标记（幂等）；钥匙变了标记自然作废。
      archivedCategory:
          previous != null && previous.identityKey == identityKey
          ? previous.archivedCategory
          : '',
      fileName: fileName.isNotEmpty ? fileName : (previous?.fileName ?? ''),
      // 位置同口径保留：put 不知道条目现在在哪，位置由
      // markLocation 按发现/移动事实维护。
      folderId: previous != null && previous.identityKey == identityKey
          ? previous.folderId
          : '',
      folderPath: previous != null && previous.identityKey == identityKey
          ? previous.folderPath
          : '',
    );
    if (identityKey.isNotEmpty) _identityIndex![identityKey] = itemKey;
    while (_items!.length > maxEntries) {
      final oldest = _items!.entries.reduce(
        (a, b) => a.value.atMs <= b.value.atMs ? a : b,
      );
      _items!.remove(oldest.key);
      if (oldest.value.identityKey.isNotEmpty) {
        _identityIndex!.remove(oldest.value.identityKey);
      }
    }
    await _persist();
  }

  @override
  Future<void> markArchived(String itemKey, String categoryId) async {
    await _ensureLoaded();
    final previous = _items![itemKey];
    if (previous == null) return;
    _items![itemKey] = previous.withArchivedCategory(categoryId);
    await _persist();
  }

  @override
  Future<void> markLocation(
    String itemKey,
    String folderId,
    String folderPath,
  ) async {
    await _ensureLoaded();
    final previous = _items![itemKey];
    if (previous == null) return;
    if (previous.folderId == folderId && previous.folderPath == folderPath) {
      return;
    }
    _items![itemKey] = previous.withLocation(folderId, folderPath);
    await _persist();
  }

  @override
  Future<void> remove(String itemKey) async {
    await _ensureLoaded();
    final removed = _items!.remove(itemKey);
    if (removed != null && removed.identityKey.isNotEmpty) {
      _identityIndex!.remove(removed.identityKey);
    }
    await _persist();
  }

  @override
  Future<void> updateMeta(String itemKey, PanScrapedMeta? meta) async {
    await _ensureLoaded();
    final previous = _items![itemKey];
    if (previous == null) return;
    _items![itemKey] = previous.withMeta(meta);
    await _persist();
  }
}

/// 内存实现（测试用，语义与持久实现一致）。
class PanScrapeMemoryCache implements PanScrapeCache {
  PanScrapeMemoryCache({int Function()? nowMs})
    : _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  final int Function() _nowMs;
  final _items = <String, PanScrapeCacheRecord>{};
  final _identityIndex = <String, String>{};

  @override
  Future<Map<String, PanScrapeCacheRecord>> allRecords() async =>
      Map.unmodifiable(_items);

  @override
  Future<PanScrapeCacheRecord?> byItem(String itemKey) async => _items[itemKey];

  @override
  Future<PanScrapeCacheRecord?> byIdentity(String identityKey) async {
    final itemKey = _identityIndex[identityKey];
    return itemKey == null ? null : _items[itemKey];
  }

  @override
  Future<void> put(
    String itemKey,
    String identityKey,
    PanScrapedMeta? meta, {
    String fileName = '',
  }) async {
    final previous = _items[itemKey];
    _items[itemKey] = PanScrapeCacheRecord(
      atMs: _nowMs(),
      identityKey: identityKey,
      meta: meta,
      archivedCategory:
          previous != null && previous.identityKey == identityKey
          ? previous.archivedCategory
          : '',
      fileName: fileName.isNotEmpty ? fileName : (previous?.fileName ?? ''),
      folderId: previous != null && previous.identityKey == identityKey
          ? previous.folderId
          : '',
      folderPath: previous != null && previous.identityKey == identityKey
          ? previous.folderPath
          : '',
    );
    if (identityKey.isNotEmpty) _identityIndex[identityKey] = itemKey;
  }

  @override
  Future<void> markArchived(String itemKey, String categoryId) async {
    final previous = _items[itemKey];
    if (previous == null) return;
    _items[itemKey] = previous.withArchivedCategory(categoryId);
  }

  @override
  Future<void> markLocation(
    String itemKey,
    String folderId,
    String folderPath,
  ) async {
    final previous = _items[itemKey];
    if (previous == null) return;
    _items[itemKey] = previous.withLocation(folderId, folderPath);
  }

  @override
  Future<void> remove(String itemKey) async {
    final removed = _items.remove(itemKey);
    if (removed != null) _identityIndex.remove(removed.identityKey);
  }

  @override
  Future<void> updateMeta(String itemKey, PanScrapedMeta? meta) async {
    final previous = _items[itemKey];
    if (previous == null) return;
    _items[itemKey] = previous.withMeta(meta);
  }
}

/// 文件式实现（鸿蒙生产默认，V5 对账落盘口径：按火蚁文件
/// 式＋保留凡人按番号/识别钥匙二次索引）：全部记录落一个
/// JSON 文件（应用文档目录 pan_scrape/pan_scrape_store.json，
/// 结构 {gen, items}），内存里维护条目表＋识别钥匙索引
/// （byIdentity 即番号二次索引），每次变更整文件写回。
/// 代次：文件头 gen 为当前代次，put 盖章；beginNextGeneration
/// 开新代（手动清理重刮入口调用），旧代记录成清扫对象。
class PanScrapeFileCache implements PanScrapeCache {
  PanScrapeFileCache({
    Future<File> Function()? fileProvider,
    this.maxEntries = 800,
    int Function()? nowMs,
  }) : _fileProvider = fileProvider ?? _defaultFile,
       _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  static Future<File> _defaultFile() async {
    final docs = await getApplicationDocumentsDirectory();
    return File('${docs.path}/pan_scrape/pan_scrape_store.json');
  }

  final Future<File> Function() _fileProvider;
  final int maxEntries;
  final int Function() _nowMs;

  Map<String, PanScrapeCacheRecord>? _items;
  Map<String, String>? _identityIndex;
  var _generation = 1;

  /// 当前代次（清扫的代次界）。
  int get currentGeneration => _generation;

  Future<void> _ensureLoaded() async {
    if (_items != null) return;
    _items = {};
    _identityIndex = {};
    try {
      final file = await _fileProvider();
      if (!await file.exists()) return;
      final raw = await file.readAsString();
      if (raw.isEmpty) return;
      final decoded = JsonUtils.parse(raw);
      if (decoded is! Map<String, dynamic>) return;
      final gen = (decoded['gen'] as num?)?.toInt();
      if (gen != null && gen > 0) _generation = gen;
      final items = decoded['items'];
      if (items is Map) {
        for (final entry in items.entries) {
          final value = entry.value;
          if (value is Map<String, dynamic>) {
            final record = PanScrapeCacheRecord.fromJson(value);
            _items![entry.key.toString()] = record;
            if (record.identityKey.isNotEmpty) {
              _identityIndex![record.identityKey] = entry.key.toString();
            }
          }
        }
      }
    } catch (_) {
      _items = {};
      _identityIndex = {};
    }
  }

  Future<void> _persist() async {
    try {
      final file = await _fileProvider();
      await file.parent.create(recursive: true);
      await file.writeAsString(
        JsonUtils.encode({
          'gen': _generation,
          'items': {
            for (final entry in _items!.entries)
              entry.key: entry.value.toJson(),
          },
        }),
      );
    } catch (_) {
      // 缓存写失败不挡刮削主流程。
    }
  }

  /// 开新一代：现存记录全部成「旧代次」，清扫只对旧代次
  /// 动手；随后重刮写入的记录盖新代次章。
  Future<int> beginNextGeneration() async {
    await _ensureLoaded();
    _generation += 1;
    await _persist();
    return _generation;
  }

  @override
  Future<Map<String, PanScrapeCacheRecord>> allRecords() async {
    await _ensureLoaded();
    return Map.unmodifiable(_items!);
  }

  @override
  Future<PanScrapeCacheRecord?> byItem(String itemKey) async {
    await _ensureLoaded();
    return _items![itemKey];
  }

  @override
  Future<PanScrapeCacheRecord?> byIdentity(String identityKey) async {
    await _ensureLoaded();
    final itemKey = _identityIndex![identityKey];
    if (itemKey == null) return null;
    return _items![itemKey];
  }

  @override
  Future<void> put(
    String itemKey,
    String identityKey,
    PanScrapedMeta? meta, {
    String fileName = '',
  }) async {
    await _ensureLoaded();
    final previous = _items![itemKey];
    _items![itemKey] = PanScrapeCacheRecord(
      atMs: _nowMs(),
      identityKey: identityKey,
      meta: meta,
      archivedCategory:
          previous != null && previous.identityKey == identityKey
          ? previous.archivedCategory
          : '',
      fileName: fileName.isNotEmpty ? fileName : (previous?.fileName ?? ''),
      folderId: previous != null && previous.identityKey == identityKey
          ? previous.folderId
          : '',
      folderPath: previous != null && previous.identityKey == identityKey
          ? previous.folderPath
          : '',
      generation: _generation,
    );
    if (identityKey.isNotEmpty) _identityIndex![identityKey] = itemKey;
    while (_items!.length > maxEntries) {
      final oldest = _items!.entries.reduce(
        (a, b) => a.value.atMs <= b.value.atMs ? a : b,
      );
      _items!.remove(oldest.key);
      if (oldest.value.identityKey.isNotEmpty) {
        _identityIndex!.remove(oldest.value.identityKey);
      }
    }
    await _persist();
  }

  @override
  Future<void> markArchived(String itemKey, String categoryId) async {
    await _ensureLoaded();
    final previous = _items![itemKey];
    if (previous == null) return;
    _items![itemKey] = previous.withArchivedCategory(categoryId);
    await _persist();
  }

  @override
  Future<void> markLocation(
    String itemKey,
    String folderId,
    String folderPath,
  ) async {
    await _ensureLoaded();
    final previous = _items![itemKey];
    if (previous == null) return;
    if (previous.folderId == folderId && previous.folderPath == folderPath) {
      return;
    }
    _items![itemKey] = previous.withLocation(folderId, folderPath);
    await _persist();
  }

  @override
  Future<void> remove(String itemKey) async {
    await _ensureLoaded();
    final removed = _items!.remove(itemKey);
    if (removed != null && removed.identityKey.isNotEmpty) {
      _identityIndex!.remove(removed.identityKey);
    }
    await _persist();
  }

  @override
  Future<void> updateMeta(String itemKey, PanScrapedMeta? meta) async {
    await _ensureLoaded();
    final previous = _items![itemKey];
    if (previous == null) return;
    _items![itemKey] = previous.withMeta(meta);
    await _persist();
  }
}
