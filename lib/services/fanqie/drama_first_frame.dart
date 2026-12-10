/// 短剧播放首帧看门狗与分层文案（对齐凡人/火蚁 F1 与 PlaybackIssue
/// 分层口径，2026-12-02 移植）。
///
/// 此前多源合映短剧链在「源已拿到、播放器既不出首帧也不发错误事件」时
/// 完全无界：加载态可以无限挂着，用户只看到黑屏或转圈。凡人的定式
/// 是起播后 arm 一个 15 秒首帧截止，到期未出首帧按独立的
/// stalledFirstFrame 定性报错，与取流失败分开报。
library;

/// 首帧截止（F1）：播放器装载完成、源已交内核后 arm，首帧到达即
/// satisfy；到期仍未出首帧判为播放段卡死。纯判定类（时间由调用方
/// 注入），一次性 Timer 由播放页持有：到期时页面再核对内核确实没
/// 有进度才发失败，本类只管「装没装、满没满足、过没过期」。
class FirstFrameDeadline {
  FirstFrameDeadline({this.timeout = const Duration(seconds: 15)});

  /// 首帧截止时长：与凡人同口径 15 秒。
  final Duration timeout;

  DateTime? _armedAt;
  bool _satisfied = true;

  void arm(DateTime now) {
    _armedAt = now;
    _satisfied = false;
  }

  void satisfy() {
    _satisfied = true;
  }

  void disarm() {
    _armedAt = null;
    _satisfied = true;
  }

  /// 已 arm 且首帧还没到。
  bool get pending => _armedAt != null && !_satisfied;

  bool expired(DateTime now) {
    final armedAt = _armedAt;
    if (armedAt == null || _satisfied) return false;
    return now.difference(armedAt) >= timeout;
  }
}

/// 首帧看门狗触发时的上屏文案（凡人 PlaybackIssue.stalledFirstFrame
/// 的标题＋说明合行，与本页单行错误形态对齐）。
const String dramaStalledFirstFrameText = '本集加载超时无画面，可以重试，或切换清晰度后再试。';

/// 引擎确证缺源（「本集暂无可播放的源」）时的上屏文案（凡人
/// PlaybackIssue.missing 的标题＋说明合行）：与整链取流失效分开报，
/// 不让用户对着注定没源的集反复重试取流。
const String dramaMissingSourceText = '本集暂无播放源：这一集暂时没有可播的地址，可以切换其他剧集，或稍后再试。';

/// 切核拦口判定（2026-12-02 切核修复，纯函数）：当前集须 MPV
/// （CENC 加密解密走 MPV 的 lavf 通道、bytevc2 解码库只在 MPV
/// 内核内嵌，Exo 侧渲染器类未移植）时，切去任何非 MPV 内核必然
/// 播不了——拦住切换并明示，不许装作能切然后黑屏报错。
bool dramaKernelSwitchBlocked({
  required bool sourceNeedsMpv,
  required bool targetIsMpv,
}) =>
    sourceNeedsMpv && !targetIsMpv;

/// 切核拦口的上屏文案（判定与文案同处，页面/测试共用一处口径）。
const String dramaKernelSwitchBlockedText =
    '本集是加密/bytevc2 编码，只能用 MPV 内核播放，无法切换到其它内核。';
