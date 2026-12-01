import 'package:ds_player/utils/storage_pref.dart';

/// 播放请求头决策（点播/电视统一入口）：
/// UA 优先级 = 源 headers 显式指定 > 设置里自定义 UA > **空 UA 头**。
/// 始终不放行播放器默认 UA（Exo/mpv 自带 UA 被部分视频源 403 拒绝，实测）；
/// 用户明确要求：宁愿空 UA 也不用播放器默认 UA。
Map<String, String> resolvePlayHeaders(
  Map<String, String> headers, {
  String? url,
}) {
  final deduped = dedupHeaders(headers);
  // mgtv 系 CDN 反爬实测（2026-09-26 真机 curl 矩阵）：拒浏览器形态 UA
  // 与 Lavf 等下载工具 UA（HTTP 400），放行 ExoPlayer/curl/空 UA。Exo 内核
  // 因 video_player fork 的 UA 大小写 bug（只认 'User-Agent' 精确键）恒发
  // 默认 'ExoPlayer' 而幸存，mpv/ijk 忠实注入源 Safari UA 反被拒。该域
  // 强制无害 UA（与 Exo 实际行为对齐），源显式 UA 一并移除防双头。
  final host = url != null ? Uri.tryParse(url)?.host ?? '' : '';
  if (host.endsWith('mgtv.com')) {
    return {
      for (final e in deduped.entries)
        if (e.key.toLowerCase() != 'user-agent') e.key: e.value,
      'User-Agent': 'ExoPlayer',
    };
  }
  final hasUa = deduped.keys.any((k) => k.toLowerCase() == 'user-agent');
  if (hasUa) return deduped;
  return {...deduped, 'User-Agent': Pref.customUserAgent.trim()};
}

/// HTTP 头名大小写归一：头名本不区分大小写，但 Map 合并（源侧下发 +
/// 嗅探 referer 合并等）会产生 Referer/referer 双 key 并存——同时下发
/// 会被部分 CDN/WAF 判畸形拒绝（4kcz 播放实锤双重 Referer）。归并
/// 策略：同名（小写比较）只留一个，保留先出现者的原始大小写（源侧
/// 标准形态通常在前）。
Map<String, String> dedupHeaders(Map<String, String> headers) {
  if (headers.length <= 1) return headers;
  final seen = <String>{};
  final out = <String, String>{};
  for (final e in headers.entries) {
    final lk = e.key.toLowerCase();
    if (seen.contains(lk)) continue;
    seen.add(lk);
    out[e.key] = e.value;
  }
  return out;
}

/// 嗅探产物请求头合并（点播 jx 嗅探兜底 / 电视嗅探线共用）：
/// 嗅探 Referer 优先（源侧 Referer 让位——候选流的 Referer 就是
/// WebView 所在播放页自身，pup-sniffer 同款语义）；嗅探其余头仅在
/// 基础头缺失时补齐，不覆盖源侧显式下发。
Map<String, String> mergeSniffHeaders(
  Map<String, String> base,
  Map<String, String> sniff,
) {
  final out = <String, String>{
    for (final e in base.entries)
      if (e.key.toLowerCase() != 'referer') e.key: e.value,
  };
  if (sniff.isEmpty) return out;
  final baseKeys = out.keys.map((k) => k.toLowerCase()).toSet();
  for (final e in sniff.entries) {
    if (!baseKeys.contains(e.key.toLowerCase())) out[e.key] = e.value;
  }
  return out;
}
