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

/// SharedPreferences 实现：单键 JSON。
class PanAutoQueuePrefsStore implements PanAutoQueueStore {
  PanAutoQueuePrefsStore({
    Future<SharedPreferences> Function()? prefsProvider,
  }) : _prefsProvider = prefsProvider ?? SharedPreferences.getInstance;

  static const String storageKey = 'hm_pan_scrape_auto_queue_v1';

  /// 已办指纹账上限（超出丢最旧）：指纹账只是增量跳过的凭
  /// 据，丢了最旧的至多让老文件被重刮一遍，不伤正确性。
  static const int doneCap = 4000;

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
        return (pending: <PanAutoJob>[], disposals: <PanAutoDisposalJob>[], organizes: <PanAutoOrganizeJob>[], done: <String, String>{});
      }
      final decoded = JsonUtils.parse(raw);
      if (decoded is! Map<String, dynamic>) {
        return (pending: <PanAutoJob>[], disposals: <PanAutoDisposalJob>[], organizes: <PanAutoOrganizeJob>[], done: <String, String>{});
      }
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
        done: {
          for (final entry
              in (decoded['done'] as Map? ?? const {}).entries)
            entry.key.toString(): entry.value.toString(),
        },
      );
    } catch (_) {
      return (pending: <PanAutoJob>[], disposals: <PanAutoDisposalJob>[], organizes: <PanAutoOrganizeJob>[], done: <String, String>{});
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
