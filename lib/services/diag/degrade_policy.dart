import 'package:ds_player/plugin/player_kernel/kernel_id.dart';

/// 降级动作（HARMONY-DIAG-DESIGN §5.1 状态机）
enum DegradeAction {
  /// 无需降级（不该出现，防御占位）
  none,

  /// D1：mpv 硬解→软解重建
  softRebuild,

  /// D2：Exo→MPV 单向静默切换
  switchMpv,

  /// D3：mpv 软解仍无首帧。2026-12-02 火蚁口径对齐后宿主消费口径已变：
  /// 先自动环切 Exo（带中文提示、网络类失败除外）再落错误态；本枚举
  /// 值与「Exo 未在本链试过」的前置判断仍由宿主把关
  hintExo,

  /// 降级预算耗尽 / MPV 不可得：落 ErrorRetry（现状 UI）+ 诊断提示
  giveUp,
}

/// 核间回退的失败分类（火蚁口径对齐，2026-12-02）：各播放核上报的
/// 错误形态各异，先统一归到这四类再决定换不换核。与 playback_error
/// 的面向用户分类（网络/站源/解码/权限）分工不同：那套决定报错
/// 文案，这套决定换核与否。
enum CoreFailureKind { decode, network, formatUnsupported, other }

/// 把一个核上报的失败归类。纯函数，可单测。
///
/// 判定顺序定死：格式不支持 → 解码 → 网络 → 其他。
/// 格式优先于解码：「格式不支持」常与 codec 一词同时出现，先判
/// 格式才能把它算作可换核的格式问题。网络放在解码之后：解码错误
/// 文案偶尔带 http 字样（流地址），先判解码避免把核自身的问题
/// 误判成网络问题而不换核。
CoreFailureKind classifyCoreFailure(String message, {Object? code}) {
  final text = '${code ?? ''} $message'.toLowerCase();
  if (_matchesAny(text, const [
    '格式不支持',
    '不支持该格式',
    '不支持的格式',
    '容器不支持',
    'unsupported format',
    'format not supported',
    'unsupported container',
    'unknown format',
    'unrecognized format',
    'invalid data found',
    'moov atom not found',
    'error_code_parser',
    'parser_exception',
    'no playable stream',
    'demuxer failed',
    'failed to open demuxer',
  ])) {
    return CoreFailureKind.formatUnsupported;
  }
  if (_matchesAny(text, const [
    '解码',
    '无法解码',
    '解码器',
    'decode',
    'decoder',
    'codec',
    'mediacodec',
    'hwdec',
    'video_decoder',
    'audio_decoder',
    'error_code_decoder',
    'decoder_init_failed',
    'decoder_query_failed',
    'no decoder',
    '渲染失败',
    'rendering failed',
    'renderer error',
    'error_code_renderer',
  ])) {
    return CoreFailureKind.decode;
  }
  if (_matchesAny(text, const [
    '网络',
    '连接',
    '超时',
    '断网',
    'network',
    'timeout',
    'timed out',
    'socket',
    'dns',
    'failed host lookup',
    'connection refused',
    'connection reset',
    'reset by peer',
    'unreachable',
    'http error',
    'error_code_io',
    'io_network',
    '502',
    '503',
    '504',
    '500 internal',
    '404 not found',
    'failed to load resource',
    '无法加载',
    '加载失败',
  ])) {
    return CoreFailureKind.network;
  }
  return CoreFailureKind.other;
}

bool _matchesAny(String text, List<String> needles) =>
    needles.any(text.contains);

/// 换核提示文案（用户可见，火蚁口径：回退不许无声）：写明原核→新核，
/// 让用户知道所选核没播成、现在是哪个核在播。纯函数。
String coreFallbackNoticeText(KernelId from, KernelId to) =>
    '${from.label} 播放失败，已自动切换到 ${to.label} 继续播放';

/// 降级决策纯函数（宿主 _handlePlayStall 消费；无首帧判定在调用方先行——
/// 已出画不进本函数）。连续降级 ≥2 即放弃（§5.2-1 防降级风暴）；
/// 本函数只产出「同内核软硬解切换」与「Exo→MPV 单向」两类动作；
/// MPV 侧的反向环切（hintExo 后宿主自动切 Exo）是 2026-12-02 火蚁
/// 口径对齐新增的宿主消费层，不在本纯函数内。
/// [autoSwitchAllowed] = Pref.autoSwitchKernel：关闭后禁止 Exo→MPV 跨内核
/// 切换（用户要求播放失败直接落错误态，暴露 Exo 问题本身）；mpv 同内核
/// 软解重建（D1）不受影响——那是重建不是切换。
DegradeAction degradeDecide({
  required KernelId kernelId,
  required bool hwRenderOn,
  required bool mpvAvailable,
  required int degradeCount,
  required bool autoSwitchAllowed,
}) {
  if (degradeCount >= 2) return DegradeAction.giveUp;
  if (kernelId == KernelId.mpv) {
    return hwRenderOn ? DegradeAction.softRebuild : DegradeAction.hintExo;
  }
  if (!autoSwitchAllowed) return DegradeAction.giveUp;
  return mpvAvailable ? DegradeAction.switchMpv : DegradeAction.giveUp;
}
