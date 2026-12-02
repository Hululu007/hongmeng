import '../../utils/storage_pref.dart';

/// 番茄听书音色选择（详情页「音色」行与取流共用账）。
///
/// 用户在听书详情页选定的音色按 bookId 记在这里，
/// [FanqieSpiderClient] 取流时先按选定音色请求；未选过 =
/// 走默认音色 + NO_THIS_TONE 兜底链（原口径不变）。
/// 2026-12-02 移植批补跨重启持久化：选择表落 setting 箱
/// （Pref.fanqieToneSelections），进程内缓存懒加载、写时直通
/// 落盘；存储未就绪（单测环境）时 try/catch 回落纯内存账，
/// 行为与原内存版一致。
abstract final class FanqieToneSelection {
  static Map<String, String>? _cache;

  /// 选择表上限（防无界增长，超限删最早写入，danmaku 手动表同款）
  static const int _maxEntries = 200;

  static Map<String, String> get _byBook {
    final cached = _cache;
    if (cached != null) return cached;
    var loaded = <String, String>{};
    try {
      loaded = Pref.fanqieToneSelections;
    } catch (_) {
      // 存储未就绪：回落空内存账
    }
    return _cache = loaded;
  }

  static void _persist() {
    try {
      Pref.saveFanqieToneSelections(_byBook);
    } catch (_) {
      // 存储未就绪：内存账已记，落盘跳过
    }
  }

  /// 本书选定音色 id；未选过返回 null。
  static String? toneIdOf(String bookId) {
    final tone = _byBook[bookId];
    return (tone == null || tone.isEmpty) ? null : tone;
  }

  /// 记下选择（toneId 空 = 清除选择，回默认口径）。
  static void select(String bookId, String toneId) {
    if (bookId.isEmpty) return;
    if (toneId.isEmpty) {
      if (_byBook.remove(bookId) != null) _persist();
    } else {
      _byBook[bookId] = toneId;
      while (_byBook.length > _maxEntries) {
        _byBook.remove(_byBook.keys.first);
      }
      _persist();
    }
  }

  /// 测试/重置用（连落盘一并清）。
  static void clearAll() {
    _byBook.clear();
    _persist();
  }
}
