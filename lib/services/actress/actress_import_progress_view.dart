import '../plugin_market/download_progress.dart';
import 'actress_db_import.dart';

/// 演员库导入进度 → XP 弹窗/最小化小条的展示映射（纯逻辑、UI
/// 无关、可单测）。数据全部来自 [ActressImportProgress] 真值，
/// 不编造：
///
/// - 进度比例只按字节算（bytesRead/totalBytes，源文件同口径）；
///   总量未知（totalBytes <= 0）返回 null，进度条画空轨、小条
///   不显百分比；
/// - 已处理行：有语句数报语句（SQL 回放的真实工作量），否则报
///   字节「已处理 X / Y」；
/// - 剩余时间只在字节真推进的阶段（正在识别/正在导入且比例在
///   0..1 之间）按平均速率估；归一化/校验/换库这些字节已读完、
///   工作量不在字节上的阶段只报已用时间，不拿满格字节硬估出
///   「剩余 0 秒」骗人。
class ActressImportProgressView {
  /// 阶段名（正在识别 / 正在导入 / 正在归一化 / 正在校验 / 正在换库）。
  final String phaseLabel;

  /// 已处理行（已处理 N 条语句 / 已处理 X MB / Y MB / 正在准备…）。
  final String processedLine;

  /// 时间行（估计剩余时间 … / 估计剩余时间 计算中… / 已用时间 …）。
  final String timeLine;

  /// 进度比例 0..1；总量未知时 null（进度条画空轨）。
  final double? fraction;

  /// 百分比 0..100；总量未知时 null。
  final int? percent;

  const ActressImportProgressView({
    required this.phaseLabel,
    required this.processedLine,
    required this.timeLine,
    required this.fraction,
    required this.percent,
  });
}

/// 字节还在推进的阶段（剩余时间估算只对这些阶段成立）。
const _byteProgressingPhases = {'正在识别', '正在导入'};

ActressImportProgressView actressImportProgressViewOf(
  ActressImportProgress progress, {
  required DateTime startedAt,
  required DateTime now,
}) {
  var elapsed = now.difference(startedAt);
  if (elapsed.isNegative) elapsed = Duration.zero;
  final total = progress.totalBytes;
  final double? fraction = total > 0 ? progress.fraction : null;
  final int? percent = fraction == null
      ? null
      : (fraction * 100).floor().clamp(0, 100);

  final String processedLine;
  if (progress.statements > 0) {
    processedLine = '已处理 ${progress.statements} 条语句';
  } else if (total > 0) {
    processedLine =
        '已处理 ${DownloadProgressMath.formatSize(progress.bytesRead)}'
        ' / ${DownloadProgressMath.formatSize(total)}';
  } else if (progress.bytesRead > 0) {
    processedLine =
        '已处理 ${DownloadProgressMath.formatSize(progress.bytesRead)}';
  } else {
    processedLine = '正在准备…';
  }

  final String timeLine;
  final f = fraction;
  if (_byteProgressingPhases.contains(progress.phase) &&
      f != null &&
      f > 0 &&
      f < 1) {
    timeLine = DownloadProgressMath.timeLine(
      received: progress.bytesRead,
      total: total,
      elapsed: elapsed,
    );
  } else {
    timeLine = '已用时间 ${DownloadProgressMath.formatDurationZh(elapsed.inSeconds)}';
  }

  return ActressImportProgressView(
    phaseLabel: progress.phase,
    processedLine: processedLine,
    timeLine: timeLine,
    fraction: fraction,
    percent: percent,
  );
}
