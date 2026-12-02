/// 番茄听书音色选择（详情页「音色」行与取流共用账）。
///
/// 用户在听书详情页选定的音色按 bookId 记在这里，
/// [FanqieSpiderClient] 取流时先按选定音色请求；未选过 =
/// 走默认音色 + NO_THIS_TONE 兜底链（原口径不变）。
/// 本批先做内存账（进程内有效）；跨重启持久化留待后续
/// （与听书历史一并落盘时再做）。
abstract final class FanqieToneSelection {
  static final Map<String, String> _byBook = {};

  /// 本书选定音色 id；未选过返回 null。
  static String? toneIdOf(String bookId) {
    final tone = _byBook[bookId];
    return (tone == null || tone.isEmpty) ? null : tone;
  }

  /// 记下选择（toneId 空 = 清除选择，回默认口径）。
  static void select(String bookId, String toneId) {
    if (bookId.isEmpty) return;
    if (toneId.isEmpty) {
      _byBook.remove(bookId);
    } else {
      _byBook[bookId] = toneId;
    }
  }

  /// 测试/重置用。
  static void clearAll() => _byBook.clear();
}
