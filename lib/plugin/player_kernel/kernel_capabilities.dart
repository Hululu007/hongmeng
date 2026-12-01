/// 内核能力位声明（docs/player/CONTROL-BAR-UNIFY-DESIGN.md §3.1）：
/// 控制栏按能力位驱动按钮显隐（不按内核名 hardcode），未来 ijk/vlc 内核
/// 声明各自能力即自动获得一致控制栏。
class KernelCapabilities {
  const KernelCapabilities({
    this.superResolution = false,
    this.screenshot = false,
    this.videoFit = false,
    this.netSpeed = false,
    this.flip = false,
    this.listenVideo = false,
    this.playerVolume = false,
    this.subtitle = true,
  });

  /// 超分辨率菜单（mpv shader 画面增强）
  final bool superResolution;

  /// 截图
  final bool screenshot;

  /// 画面比例菜单
  final bool videoFit;

  /// 本内核能产出实时网速
  final bool netSpeed;

  /// 画面翻转（左右/上下，三点面板 chips）
  final bool flip;

  /// 听视频（关画面只出声，T4 单轨 vid=no 方案）
  final bool listenVideo;

  /// 播放器内音量（区别于系统音量；桌面走系统音量条不提供，配合
  /// PlatformUtils.isMobile 判定）
  final bool playerVolume;

  /// 外挂字幕（docs/player/SUBTITLE-DESIGN.md §5.0 三内核矩阵全 true：
  /// MPV 原生 sub-add 管线 + Exo/IJK 自绘 Overlay；控制栏/面板按此显隐）
  final bool subtitle;
}
