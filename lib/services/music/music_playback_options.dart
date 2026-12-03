/// 音乐/听书播放选项纯逻辑（凡人听书播放器口径，2026-12-02 移植）：
/// 倍速与定时关闭。凡人 AudioPage：倍速 0.5–3.0、定时四档
/// （15/30/60 分钟＋听完本章，与分钟档互斥）；本站听书页
/// （ListenModePage）倍速五档药丸。本文件只放纯函数与枚举，
/// 控制器（MusicController）持有计时器与引擎接线，契约测试钉死。
library;

/// 倍速可选档位（凡人 AudioPage 0.5–3.0 区间内的常用档）。
const List<double> musicRateSteps = [
  0.5,
  0.75,
  1.0,
  1.25,
  1.5,
  2.0,
  2.5,
  3.0,
];

/// 倍速钳制（凡人控制器常量 0.5–3.0）；NaN 回落 1.0。
double clampMusicRate(double rate) {
  if (rate.isNaN) return 1.0;
  return rate.clamp(0.5, 3.0).toDouble();
}

/// 倍速显示文案：`1.0x` / `1.25x` / `0.5x`（至多两位小数去尾零，
/// 但整数保留一位小数，与凡人倍速行口径一致）。
String musicRateLabel(double rate) {
  final r = clampMusicRate(rate);
  var s = r.toStringAsFixed(2);
  if (s.contains('.')) {
    s = s.replaceFirst(RegExp(r'0+$'), '');
    if (s.endsWith('.')) s = '${s}0';
  }
  return '${s}x';
}

/// 定时关闭模式（落盘 int 与枚举 index 对齐，勿改序）。
enum MusicSleepMode {
  /// 不定时。
  off,

  /// 15 分钟后停。
  minutes15,

  /// 30 分钟后停。
  minutes30,

  /// 60 分钟后停。
  minutes60,

  /// 听完本章（当前轨播完即停，不连播下一章）。
  chapterEnd,
}

/// 分钟档的分钟数；off/chapterEnd 回 0。
int musicSleepModeMinutes(MusicSleepMode mode) => switch (mode) {
      MusicSleepMode.minutes15 => 15,
      MusicSleepMode.minutes30 => 30,
      MusicSleepMode.minutes60 => 60,
      _ => 0,
    };

/// 落盘 int → 枚举（越界回 off）。
MusicSleepMode musicSleepModeFromIndex(int i) =>
    (i >= 0 && i < MusicSleepMode.values.length)
        ? MusicSleepMode.values[i]
        : MusicSleepMode.off;

/// 定时模式在选项列与 chip 上的文案。
String musicSleepModeLabel(MusicSleepMode mode) => switch (mode) {
      MusicSleepMode.off => '定时关闭',
      MusicSleepMode.minutes15 => '15 分钟后',
      MusicSleepMode.minutes30 => '30 分钟后',
      MusicSleepMode.minutes60 => '60 分钟后',
      MusicSleepMode.chapterEnd => '听完本章',
    };

/// 剩余时间文案（凡人口径「剩余播放 mm:ss」；≥1 小时显 h:mm:ss）。
String musicSleepRemainingLabel(int seconds) {
  final s = seconds < 0 ? 0 : seconds;
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = s % 60;
  final mm = m.toString().padLeft(2, '0');
  final ss = sec.toString().padLeft(2, '0');
  return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
}

/// chip 上的定时状态文案：分钟档倒计时中显剩余，其余显模式名。
String musicSleepChipLabel(MusicSleepMode mode, int remainingSeconds) {
  if (mode == MusicSleepMode.off) return '定时关闭';
  if (mode == MusicSleepMode.chapterEnd) return '定时·本章后停';
  return '定时 ${musicSleepRemainingLabel(remainingSeconds)}';
}

/// 跳过片头/片尾秒数上限（与视频链滑条 0–180 同口径）。
const int kMusicSkipMaxSeconds = 180;

/// 跳过秒数钳制：0 = 关闭；负数归 0、越界归上限。
int clampMusicSkipSeconds(int seconds) =>
    seconds.clamp(0, kMusicSkipMaxSeconds).toInt();

/// 起播有效起点（秒）：片头跳过与续播点的合成，视频链
/// DetailController 同式——续播点未越过片头（< 片头 + 5）时取大者
/// （落在片头内推到片头末；恰越过片头少许原样保留，防回看被跳）；
/// 越过片头 + 5 的续播点原样恢复，跳过判定不吃续播。片头值不小于
/// 总时长（时长已知时）不跳，防短章被整章跳空。
int musicSkipStartSeconds({
  required int headSkipSeconds,
  required int resumeSeconds,
  required int durationSeconds,
}) {
  final head = clampMusicSkipSeconds(headSkipSeconds);
  final resume = resumeSeconds < 0 ? 0 : resumeSeconds;
  if (head <= 0) return resume;
  if (durationSeconds > 0 && head >= durationSeconds) return resume;
  if (resume < head + 5) return resume > head ? resume : head;
  return resume;
}

/// 片尾到点判定：到达 duration − tail 即切下一集。视频链同式
/// （总时长须 > 60 秒，短章不判）＋防呆一条：片尾值不小于总时长
/// 时不判——否则起播即到点、整章误跳。
bool musicTailSkipReached({
  required int tailSkipSeconds,
  required int positionSeconds,
  required int durationSeconds,
}) {
  final tail = clampMusicSkipSeconds(tailSkipSeconds);
  if (tail <= 0) return false;
  if (durationSeconds <= 60) return false;
  if (tail >= durationSeconds) return false;
  return positionSeconds >= durationSeconds - tail;
}

/// 播放页 chip 文案：双零显功能名，否则显当前值（与视频播放
/// 设置面「片头 Xs / 片尾 Ys」同式）。
String musicSkipLabel(int headSkipSeconds, int tailSkipSeconds) {
  final head = clampMusicSkipSeconds(headSkipSeconds);
  final tail = clampMusicSkipSeconds(tailSkipSeconds);
  if (head <= 0 && tail <= 0) return '跳过片头/片尾';
  return '片头 ${head}s / 片尾 ${tail}s';
}
