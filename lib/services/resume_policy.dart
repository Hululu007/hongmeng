/// 续播清尾口径（纯函数、无 IO，可单测）。
///
/// 口径对齐火蚁 resume_playback（2026-12-02 用户令）：进度达到总长
/// 95% 视为看完——断点清除、下次从头；剩余不超过 2 秒同样不续
/// （避免片尾一两秒的假续播）。时长未知（≤0）时不判完。
/// 站点视频链消费（DetailController 恢复点＋记录写入口）；短剧
/// DramaHistory 是另一套已定版口径（距结尾 <30s 归零），不在此列。
library;

/// 看完判定线：进度达到总长的 95% 视为看完。
const double kResumeFinishedRatio = 0.95;

/// 剩余路程不超过这个秒数时不再续播。
const int kResumeTailSeconds = 2;

/// 是否已看完（该清断点）：时长未知（≤0）时不判完。
bool resumeIsFinished(int positionSeconds, int durationSeconds) =>
    durationSeconds > 0 &&
    positionSeconds >= durationSeconds * kResumeFinishedRatio;

/// 从一条已存断点算起播位置：看完或只剩尾巴都归 0（从头播）。
int resumeStartFrom(int positionSeconds, int durationSeconds) {
  if (positionSeconds <= 0) return 0;
  if (resumeIsFinished(positionSeconds, durationSeconds)) return 0;
  if (durationSeconds > 0 &&
      durationSeconds - positionSeconds <= kResumeTailSeconds) {
    return 0;
  }
  return positionSeconds;
}
