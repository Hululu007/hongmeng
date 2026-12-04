part of 'pan_scrape_auto_queue.dart';

abstract class PanAutoQueueStore {
  Future<
    ({
      List<PanAutoJob> pending,
      List<PanAutoDisposalJob> disposals,
      List<PanAutoOrganizeJob> organizes,
      Map<String, String> done,
    })
  >
  load();
  Future<void> save({
    required List<PanAutoJob> pending,
    required List<PanAutoDisposalJob> disposals,
    required List<PanAutoOrganizeJob> organizes,
    required Map<String, String> done,
  });
}

/// 队列状态 JSON 解码（Prefs/文件两实现共用一份，不许漂
/// 移）：结构不合回全空。
({
  List<PanAutoJob> pending,
  List<PanAutoDisposalJob> disposals,
  List<PanAutoOrganizeJob> organizes,
  Map<String, String> done,
})
panAutoQueueStateFromJson(Object? decoded) {
  final empty =
      (
        pending: <PanAutoJob>[],
        disposals: <PanAutoDisposalJob>[],
        organizes: <PanAutoOrganizeJob>[],
        done: <String, String>{},
      );
  if (decoded is! Map<String, dynamic>) return empty;
  final done = <String, String>{
    for (final entry in (decoded['done'] as Map? ?? const {}).entries)
      entry.key.toString(): entry.value.toString(),
  };
  // doneCount 是文件实现写时盖的完整性戳：对不上＝文件被
  // 截断/写坏，整份判坏走备份（容错解析会把截断 JSON 读
  // 成「少一半的真账」，不验数就会静默丢一半指纹账）。
  // Prefs 老账没有此字段，不验。
  final doneCount = (decoded['doneCount'] as num?)?.toInt();
  if (doneCount != null && doneCount != done.length) return empty;
  return (
    pending: [
      for (final row in decoded['pending'] as List? ?? const [])
        if (row is Map<String, dynamic>) PanAutoJob.fromJson(row),
    ],
    disposals: [
      for (final row in decoded['disposals'] as List? ?? const [])
        if (row is Map<String, dynamic>) PanAutoDisposalJob.fromJson(row),
    ],
    // 老存档没有 organizes 键 → 空（整理是新功能，无旧账）。
    organizes: [
      for (final row in decoded['organizes'] as List? ?? const [])
        if (row is Map<String, dynamic>) PanAutoOrganizeJob.fromJson(row),
    ],
    done: done,
  );
}

/// SharedPreferences 实现：单键 JSON（2026-12-04 重刮修复
/// 批起降为存量迁移源：生产装配改走文件实现——本垫片的后
/// 端是 Hive localCache box，该 box 写坏自恢复＝整箱清空
/// 会把指纹账连坐丢光，见文件实现的注释）。
class PanAutoQueuePrefsStore implements PanAutoQueueStore {
  PanAutoQueuePrefsStore({
    Future<SharedPreferences> Function()? prefsProvider,
  }) : _prefsProvider = prefsProvider ?? SharedPreferences.getInstance;

  static const String storageKey = 'hm_pan_scrape_auto_queue_v1';

  /// 已办指纹账上限（超出丢最旧）：2026-12-04 重刮修复批
  /// 由 4000 提到 50000（与刮削缓存正记录上限同口径对
  /// 齐）——指纹账是「已刮认住」的凭据，丢一条即该条目
  /// 被重新入队；一条约百字节，不再拿正确性换体积。
  static const int doneCap = 50000;

  final Future<SharedPreferences> Function() _prefsProvider;

  @override
  Future<
    ({
      List<PanAutoJob> pending,
      List<PanAutoDisposalJob> disposals,
      List<PanAutoOrganizeJob> organizes,
      Map<String, String> done,
    })
  >
  load() async {
    try {
      final prefs = await _prefsProvider();
      final raw = prefs.getString(storageKey);
      if (raw == null || raw.isEmpty) {
        return panAutoQueueStateFromJson(null);
      }
      return panAutoQueueStateFromJson(JsonUtils.parse(raw));
    } catch (_) {
      return panAutoQueueStateFromJson(null);
    }
  }

  @override
  Future<void> save({
    required List<PanAutoJob> pending,
    required List<PanAutoDisposalJob> disposals,
    required List<PanAutoOrganizeJob> organizes,
    required Map<String, String> done,
  }) async {
    try {
      var doneTrimmed = done;
      if (done.length > doneCap) {
        final keys = done.keys.toList();
        doneTrimmed = {
          for (final key in keys.sublist(keys.length - doneCap)) key: done[key]!,
        };
      }
      final prefs = await _prefsProvider();
      await prefs.setString(
        storageKey,
        JsonUtils.encode({
          'pending': [for (final job in pending) job.toJson()],
          'disposals': [for (final job in disposals) job.toJson()],
          'organizes': [for (final job in organizes) job.toJson()],
          'done': doneTrimmed,
        }),
      );
    } catch (_) {
      // 落盘失败不挡队列（内存状态继续跑，下次变更再试）。
    }
  }
}

/// 文件实现（2026-12-04 重刮修复批起为生产默认）：状态落
/// 应用文档目录 pan_scrape/pan_scrape_queue.json，与刮削缓
/// 存文件同目录同范式——临时文件＋rename 原子写、主文
/// 件旁恒留一份同内容好账 .bak、加载主账读不回走备份自愈。
///
/// 为什么不用 Prefs 垫片：垫片后端是 Hive localCache box，
/// hive 写坏 box 的自恢复是**整箱清空**（进程被杀卡在写
/// 盘时高发，本仓 AGENTS.md 已知坑；站点/历史两箱有原子
/// 备份兜底，本账原先没有）——指纹账随整箱一起丢光后，
/// 下一轮发现把全部文件当没办过重新入队，正是「刮好的
/// 记录没被认住」的第二条根子。迁到文件后与 localCache
/// 的死活脱钩。
///
/// 存量迁移：首次加载时文件不存在 → 回读旧 Prefs 键一
/// 次，老账原样 adopt 并落文件，升级不丢账（老键保留不
/// 删，Prefs 实现降为迁移源）。
class PanAutoQueueFileStore implements PanAutoQueueStore {
  PanAutoQueueFileStore({
    Future<File> Function()? fileProvider,
    Future<SharedPreferences> Function()? prefsProvider,
  }) : _fileProvider = fileProvider ?? _defaultFile,
       _prefsProvider = prefsProvider ?? SharedPreferences.getInstance;

  static Future<File> _defaultFile() async {
    final docs = await getApplicationDocumentsDirectory();
    return File('${docs.path}/pan_scrape/pan_scrape_queue.json');
  }

  static const int doneCap = PanAutoQueuePrefsStore.doneCap;

  final Future<File> Function() _fileProvider;
  final Future<SharedPreferences> Function() _prefsProvider;

  /// 落盘串行链：并发 save 排队执行，旧快照不许后到盖新
  /// 快照（队列 _persist 已做一层串行化，这里再兜一层，
  /// 防其它调用方直调 save 乱序）。
  Future<void> _saveTail = Future<void>.value();

  /// 读一份状态文件：不存在/结构不合/done 条数与完整性戳
  /// 对不上（截断）都回 null，由调用方走备份/迁移。
  Future<
    ({
      List<PanAutoJob> pending,
      List<PanAutoDisposalJob> disposals,
      List<PanAutoOrganizeJob> organizes,
      Map<String, String> done,
    })?
  >
  _readStateFile(File file) async {
    try {
      if (!await file.exists()) return null;
      final raw = await file.readAsString();
      if (raw.isEmpty) return null;
      final decoded = JsonUtils.parse(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final doneRaw = decoded['done'];
      if (doneRaw is! Map) return null;
      final doneCount = (decoded['doneCount'] as num?)?.toInt();
      if (doneCount != null && doneCount != doneRaw.length) return null;
      return panAutoQueueStateFromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<
    ({
      List<PanAutoJob> pending,
      List<PanAutoDisposalJob> disposals,
      List<PanAutoOrganizeJob> organizes,
      Map<String, String> done,
    })
  >
  load() async {
    final file = await _fileProvider();
    final main = await _readStateFile(file);
    if (main != null) return main;
    final bak = await _readStateFile(File('${file.path}.bak'));
    if (bak != null) {
      // 自愈：备份账回写主文件（经 save 串行链）。
      unawaited(
        save(
          pending: bak.pending,
          disposals: bak.disposals,
          organizes: bak.organizes,
          done: bak.done,
        ),
      );
      return bak;
    }
    // 主备都没有：一次性迁移旧 Prefs 账（升级首载）。
    try {
      final prefs = await _prefsProvider();
      final raw = prefs.getString(PanAutoQueuePrefsStore.storageKey);
      if (raw != null && raw.isNotEmpty) {
        final migrated = panAutoQueueStateFromJson(JsonUtils.parse(raw));
        if (migrated.done.isNotEmpty ||
            migrated.pending.isNotEmpty ||
            migrated.disposals.isNotEmpty ||
            migrated.organizes.isNotEmpty) {
          unawaited(
            save(
              pending: migrated.pending,
              disposals: migrated.disposals,
              organizes: migrated.organizes,
              done: migrated.done,
            ),
          );
          return migrated;
        }
      }
    } catch (_) {
      // 迁移读不到就空起：发现轮会重新喂（刮削缓存还在时
      // 命中缓存回账，不打站点）。
    }
    return panAutoQueueStateFromJson(null);
  }

  @override
  Future<void> save({
    required List<PanAutoJob> pending,
    required List<PanAutoDisposalJob> disposals,
    required List<PanAutoOrganizeJob> organizes,
    required Map<String, String> done,
  }) {
    final run = _saveTail.then(
      (_) => _writeState(pending, disposals, organizes, done),
    );
    _saveTail = run.catchError((_) {});
    return run;
  }

  Future<void> _writeState(
    List<PanAutoJob> pending,
    List<PanAutoDisposalJob> disposals,
    List<PanAutoOrganizeJob> organizes,
    Map<String, String> done,
  ) async {
    try {
      var doneTrimmed = done;
      if (done.length > doneCap) {
        final keys = done.keys.toList();
        doneTrimmed = {
          for (final key in keys.sublist(keys.length - doneCap)) key: done[key]!,
        };
      }
      final file = await _fileProvider();
      await file.parent.create(recursive: true);
      final body = JsonUtils.encode({
        'pending': [for (final job in pending) job.toJson()],
        'disposals': [for (final job in disposals) job.toJson()],
        'organizes': [for (final job in organizes) job.toJson()],
        'done': doneTrimmed,
        'doneCount': doneTrimmed.length,
      });
      // 原子写：临时文件刷盘后 rename 转正，主账与备份账
      // 写同一份内容（备份恒为最新好账）；任何一步被杀，
      // 盘上至少有一份完整好账。
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(body, flush: true);
      await tmp.rename(file.path);
      final bakTmp = File('${file.path}.bak.tmp');
      await bakTmp.writeAsString(body, flush: true);
      await bakTmp.rename('${file.path}.bak');
    } catch (_) {
      // 落盘失败不挡队列（内存状态继续跑，下次变更再试）。
    }
  }
}

/// 内存实现（测试用）。
class PanAutoQueueMemoryStore implements PanAutoQueueStore {
  List<PanAutoJob> savedPending = [];
  List<PanAutoDisposalJob> savedDisposals = [];
  List<PanAutoOrganizeJob> savedOrganizes = [];
  Map<String, String> savedDone = {};

  @override
  Future<
    ({
      List<PanAutoJob> pending,
      List<PanAutoDisposalJob> disposals,
      List<PanAutoOrganizeJob> organizes,
      Map<String, String> done,
    })
  >
  load() async => (
    pending: [...savedPending],
    disposals: [...savedDisposals],
    organizes: [...savedOrganizes],
    done: {...savedDone},
  );

  @override
  Future<void> save({
    required List<PanAutoJob> pending,
    required List<PanAutoDisposalJob> disposals,
    required List<PanAutoOrganizeJob> organizes,
    required Map<String, String> done,
  }) async {
    savedPending = [...pending];
    savedDisposals = [...disposals];
    savedOrganizes = [...organizes];
    savedDone = {...done};
  }
}

/// 刮削封控节奏的休息账本（2026-11-30 镜像批件①）：只存
/// 每家网盘的休息截止时刻——进程被杀后新队列起轮先查它，
/// 没休完先休余量再发第一次列表调用，不许刚撞完限流重
/// 启又立刻去撞。
abstract class PanScrapePacingStore {
  Future<int?> restUntil(String providerId);
  Future<void> saveRestUntil(String providerId, int restUntilMs);
  Future<void> clear(String providerId);
}

/// SharedPreferences 实现：单键 JSON {网盘id: 休息截止毫秒}。
class PanScrapePacingPrefsStore implements PanScrapePacingStore {
  PanScrapePacingPrefsStore({
    Future<SharedPreferences> Function()? prefsProvider,
  }) : _prefsProvider = prefsProvider ?? SharedPreferences.getInstance;

  static const String storageKey = 'hm_pan_scrape_pacing_v1';

  final Future<SharedPreferences> Function() _prefsProvider;

  Future<Map<String, int>> _loadAll() async {
    try {
      final prefs = await _prefsProvider();
      final raw = prefs.getString(storageKey);
      if (raw == null || raw.isEmpty) return {};
      final decoded = JsonUtils.parse(raw);
      if (decoded is! Map<String, dynamic>) return {};
      return {
        for (final entry in decoded.entries)
          entry.key: (entry.value as num?)?.toInt() ?? 0,
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> _saveAll(Map<String, int> rests) async {
    try {
      final prefs = await _prefsProvider();
      await prefs.setString(storageKey, JsonUtils.encode(rests));
    } catch (_) {
      // 落盘失败不挡队列（内存休息态继续跑）。
    }
  }

  @override
  Future<int?> restUntil(String providerId) async {
    final rests = await _loadAll();
    final until = rests[providerId];
    return (until == null || until <= 0) ? null : until;
  }

  @override
  Future<void> saveRestUntil(String providerId, int restUntilMs) async {
    final rests = await _loadAll();
    rests[providerId] = restUntilMs;
    await _saveAll(rests);
  }

  @override
  Future<void> clear(String providerId) async {
    final rests = await _loadAll();
    if (rests.remove(providerId) != null) await _saveAll(rests);
  }
}

/// 内存实现（测试用）。
class PanScrapePacingMemoryStore implements PanScrapePacingStore {
  final rests = <String, int>{};

  @override
  Future<int?> restUntil(String providerId) async => rests[providerId];

  @override
  Future<void> saveRestUntil(String providerId, int restUntilMs) async {
    rests[providerId] = restUntilMs;
  }

  @override
  Future<void> clear(String providerId) async {
    rests.remove(providerId);
  }
}

/// 一家网盘的进度真计数（进度条数据源，见
/// pan_scrape_progress_bar.dart）：发现与刮削分开记账。
