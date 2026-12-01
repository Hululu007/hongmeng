/// 插件市场下载进度计算（纯逻辑、UI 无关、可单测）：供 XP 样式下载
/// 弹窗（pages/plugins/widgets/xp_download_dialog.dart）消费。
///
/// 数据来源是真值，不编造：
/// - 已下载/总量字节来自 dio 下载回调（received, total）；服务端没给
///   Content-Length 时 total 为 -1/0（未知）；
/// - 总量未知时回落市场索引里条目声明的 size（仓库声明值，仍属真值）；
/// - 两者都无 → 总量未知：只显已下载量＋已用时间，剩余时间不估算。
class DownloadProgressMath {
  DownloadProgressMath._();

  /// 生效总量：dio 总量优先，其次条目声明 size，都无为 null（未知）。
  static int? effectiveTotal(int rawTotal, int? declaredSize) {
    if (rawTotal > 0) return rawTotal;
    if (declaredSize != null && declaredSize > 0) return declaredSize;
    return null;
  }

  /// 进度比例 0..1；总量未知返回 null（进度条画空轨，不做假动画）。
  static double? fraction(int received, int? total) {
    if (total == null || total <= 0) return null;
    if (received <= 0) return 0;
    if (received >= total) return 1;
    return received / total;
  }

  /// 百分比整数 0..100；总量未知返回 null。
  static int? percent(int received, int? total) {
    final f = fraction(received, total);
    if (f == null) return null;
    return (f * 100).floor().clamp(0, 100);
  }

  /// 字节数人性化：B 原样、KB/MB/GB 一位小数且整数值去尾零
  /// （128 MB 而非 128.0 MB，与 XP 样图行文一致）。
  static String formatSize(int bytes) {
    final b = bytes < 0 ? 0 : bytes;
    if (b < 1024) return '$b B';
    if (b < 1024 * 1024) return '${_trimZero(b / 1024)} KB';
    if (b < 1024 * 1024 * 1024) return '${_trimZero(b / 1024 / 1024)} MB';
    return '${_trimZero(b / 1024 / 1024 / 1024)} GB';
  }

  static String _trimZero(double v) {
    final s = v.toStringAsFixed(1);
    return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
  }

  /// 状态行一：总量已知「已下载 128 MB / 256 MB」；未知只显已下载量。
  static String downloadedLine(int received, int? total) {
    if (total == null) return '已下载 ${formatSize(received)}';
    return '已下载 ${formatSize(received)} / ${formatSize(total)}';
  }

  /// 剩余秒数估算（平均速度法：已下载字节 ÷ 已用时长）：
  /// 总量未知、样本不足（已用 <2 秒或尚无字节）返回 null，不编造。
  static int? estimateRemainingSeconds({
    required int received,
    required int? total,
    required Duration elapsed,
  }) {
    if (total == null || total <= 0) return null;
    final remaining = total - received;
    if (remaining <= 0) return 0;
    if (received <= 0) return null;
    final ms = elapsed.inMilliseconds;
    if (ms < 2000) return null;
    final bytesPerSecond = received * 1000 / ms;
    if (bytesPerSecond <= 0) return null;
    return (remaining / bytesPerSecond).ceil();
  }

  /// 时长中文：12 秒 / 1 分 5 秒 / 2 分 / 1 小时 2 分 5 秒。
  static String formatDurationZh(int seconds) {
    final s = seconds < 0 ? 0 : seconds;
    if (s < 60) return '$s 秒';
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    final r = s % 60;
    if (h > 0) {
      if (m == 0 && r == 0) return '$h 小时';
      if (r == 0) return '$h 小时 $m 分';
      return '$h 小时 $m 分 $r 秒';
    }
    if (r == 0) return '$m 分';
    return '$m 分 $r 秒';
  }

  /// 状态行二：总量已知且有估算 →「估计剩余时间 N 秒」；总量已知但
  /// 样本不足 →「估计剩余时间 计算中…」；总量未知 →「已用时间 N 秒」
  /// （只报真值，不拿未知总量硬估剩余）。
  static String timeLine({
    required int received,
    required int? total,
    required Duration elapsed,
  }) {
    if (total == null) {
      return '已用时间 ${formatDurationZh(elapsed.inSeconds)}';
    }
    final eta = estimateRemainingSeconds(
      received: received,
      total: total,
      elapsed: elapsed,
    );
    if (eta == null) return '估计剩余时间 计算中…';
    return '估计剩余时间 ${formatDurationZh(eta)}';
  }
}

/// 下载进度快照（不可变，替换式更新 ValueNotifier——同实例赋同值
/// 会被 Rx/ValueNotifier 相等判断短路，必须换新实例才通知）。
class DownloadProgressState {
  /// 已下载字节（dio 回调真值）。
  final int received;

  /// dio 回调的原始总量（<=0 表示服务端未给）。
  final int rawTotal;

  /// 条目在市场索引声明的包大小（可空）：dio 总量未知时的兜底总量。
  final int? declaredSize;

  /// 下载开始时刻（已用时间/速度估算的基准）。
  final DateTime startedAt;

  const DownloadProgressState({
    this.received = 0,
    this.rawTotal = -1,
    this.declaredSize,
    required this.startedAt,
  });

  DownloadProgressState copyWith({int? received, int? rawTotal}) {
    return DownloadProgressState(
      received: received ?? this.received,
      rawTotal: rawTotal ?? this.rawTotal,
      declaredSize: declaredSize,
      startedAt: startedAt,
    );
  }

  /// 生效总量（见 [DownloadProgressMath.effectiveTotal]）。
  int? get total => DownloadProgressMath.effectiveTotal(rawTotal, declaredSize);

  /// 按当前时刻产出弹窗三要素（两行文字＋进度比例）。
  DownloadProgressView view(DateTime now) {
    final t = total;
    final elapsed = now.difference(startedAt);
    return DownloadProgressView(
      downloadedLine: DownloadProgressMath.downloadedLine(received, t),
      timeLine: DownloadProgressMath.timeLine(
        received: received,
        total: t,
        elapsed: elapsed,
      ),
      fraction: DownloadProgressMath.fraction(received, t),
    );
  }
}

/// 弹窗一帧的展示数据。
class DownloadProgressView {
  final String downloadedLine;
  final String timeLine;

  /// 0..1；总量未知时 null（进度条空轨）。
  final double? fraction;

  const DownloadProgressView({
    required this.downloadedLine,
    required this.timeLine,
    required this.fraction,
  });
}
