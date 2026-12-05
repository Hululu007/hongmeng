/// 红果设备身份运维：身份快照/一键重置（芯内 PlaybackIdentity 的
/// Dart 面）＋真实拉流检测＋检测结论落盘。
///
/// 本壳的红果设备身份是芯内真注册制（aid=8662 匿名注册、进程内
/// 单例＋TTL 钉死），不在 Dart 侧派生——本文件的身份操作全部经芯
/// 路由 /api/v1/hongguo/identity：一键重置只让芯换代次清身份，
/// 外加清本文件的检测结论；播放源缓存在本壳均为进程/页内瞬态
/// （会话源缓存、裁决器按剧缓存、芯内回落体缓存都不落盘），随
/// 进程与页面生命周期自然作废。收藏/历史/登录一律不碰。
library;

import 'dart:async';

import 'package:http/http.dart' as http;

import '../../models/fanqie/episode_source.dart';
import '../../utils/json_utils.dart';
import '../../utils/storage.dart';
import 'api_client.dart';
import 'drama_history.dart';
import 'hongguo_primary.dart';

/// 身份 id 打码：留头 4 尾 4，中间 ****（短 id 整体打码）。
String maskHongguoId(String id) {
  if (id.length <= 8) return id.isEmpty ? '' : '****';
  return '${id.substring(0, 4)}****${id.substring(id.length - 4)}';
}

/// 芯内红果播放设备身份快照（GET /api/v1/hongguo/identity 的回包）。
class HongguoIdentityInfo {
  const HongguoIdentityInfo({
    required this.registered,
    required this.deviceId,
    required this.installId,
    required this.cdid,
    required this.generation,
    required this.ttlRemainingSecs,
  });

  final bool registered;
  final String deviceId;
  final String installId;
  final String cdid;

  /// 重置代次（0 起，每重置一次 +1）。
  final int generation;

  /// 当前注册剩余有效秒数；未注册为 null。
  final int? ttlRemainingSecs;

  static HongguoIdentityInfo fromPayload(Map<String, dynamic> payload) {
    int? intOrNull(Object? v) =>
        v is num ? v.toInt() : (v is String ? int.tryParse(v) : null);
    return HongguoIdentityInfo(
      registered: payload['registered'] == true,
      deviceId: '${payload['device_id'] ?? ''}',
      installId: '${payload['install_id'] ?? ''}',
      cdid: '${payload['cdid'] ?? ''}',
      generation: intOrNull(payload['generation']) ?? 0,
      ttlRemainingSecs: intOrNull(payload['ttl_remaining_secs']),
    );
  }
}

/// 检测结论落盘（GStorage 单键，照 DramaHistory 存法）：重置时清。
abstract final class HongguoDeviceCheckStatus {
  static const String storageKey = 'hongguo_device_check_status_v1';

  static String? load() {
    try {
      final raw = GStorage.localCache.get(storageKey);
      if (raw is String && raw.isNotEmpty) {
        final decoded = JsonUtils.parse(raw);
        if (decoded is Map) {
          final text = '${decoded['text'] ?? ''}'.trim();
          if (text.isNotEmpty) return text;
        }
      }
    } catch (_) {
      // 存储未就绪：当作无结论。
    }
    return null;
  }

  static void save(String text) {
    try {
      GStorage.localCache.put(
        storageKey,
        JsonUtils.encode({
          'text': text,
          'atMs': DateTime.now().millisecondsSinceEpoch,
        }),
      );
    } catch (_) {
      // 存储未就绪：结论记不下不挡检测本身。
    }
  }

  static void clear() {
    try {
      GStorage.localCache.put(storageKey, '');
    } catch (_) {
      // 存储未就绪：无可清。
    }
  }
}

/// 身份运维编排（接缝可注入，测试钉行为用）。
class HongguoDeviceOps {
  HongguoDeviceOps({
    Future<Map<String, dynamic>> Function()? statusFetch,
    Future<int> Function()? resetCall,
    void Function()? clearCheckStatus,
  }) : _statusFetch =
           statusFetch ?? (() => ApiClient.instance.hongguoIdentityStatus()),
       _resetCall = resetCall ?? (() => ApiClient.instance.hongguoIdentityReset()),
       _clearCheckStatus = clearCheckStatus ?? HongguoDeviceCheckStatus.clear;

  final Future<Map<String, dynamic>> Function() _statusFetch;
  final Future<int> Function() _resetCall;
  final void Function() _clearCheckStatus;

  Future<HongguoIdentityInfo> status() async =>
      HongguoIdentityInfo.fromPayload(await _statusFetch());

  /// 一键重置：芯内换代次清身份 → 清旧检测结论。回新代次。
  /// 不触任何收藏/历史/登录存储（本类根本不引用它们）。
  Future<int> resetIdentity() async {
    final generation = await _resetCall();
    _clearCheckStatus();
    return generation;
  }
}

/// 编码显示名（只认映射表内的，认不出回空串——结论不编造）。
String hongguoCodecDisplayName(String codecToken) {
  final token = codecToken.trim().toLowerCase();
  if (token.startsWith('bytevc2')) return 'BYTEVC2';
  if (token.startsWith('bytevc1')) return 'BYTEVC1';
  if (token.startsWith('avc1') || token.startsWith('avc3')) return 'AVC';
  if (token.startsWith('hvc1') || token.startsWith('hev1')) return 'HEVC';
  if (token.startsWith('vp09') || token.startsWith('vp9')) return 'VP9';
  if (token.startsWith('av01')) return 'AV1';
  return '';
}

/// m3u8 主清单最佳档（纯函数）：取 RESOLUTION 高度最大的一档，
/// 回 (高度, 编码显示名)；媒体清单（无 STREAM-INF）回 (0, '')。
(int, String) hongguoPlaylistBestQuality(String body) {
  var bestHeight = 0;
  var bestCodec = '';
  for (final rawLine in body.split('\n')) {
    final line = rawLine.trim();
    if (!line.startsWith('#EXT-X-STREAM-INF')) continue;
    var height = 0;
    var codec = '';
    final resMatch = RegExp(r'RESOLUTION=\d+x(\d+)').firstMatch(line);
    if (resMatch != null) height = int.tryParse(resMatch.group(1)!) ?? 0;
    final codecMatch = RegExp(r'CODECS="([^",]+)').firstMatch(line);
    if (codecMatch != null) {
      codec = hongguoCodecDisplayName(codecMatch.group(1)!);
    }
    if (height > bestHeight) {
      bestHeight = height;
      bestCodec = codec;
    }
  }
  return (bestHeight, bestCodec);
}

/// 一次探针的实测结果：只记真测到的（高度 0/编码空 = 没测到，不编造）。
class HongguoProbeResult {
  const HongguoProbeResult({required this.alive, this.height = 0, this.codec = ''});

  final bool alive;
  final int height;
  final String codec;

  static const dead = HongguoProbeResult(alive: false);
}

/// 真实拉流探针（自写）：m3u8 拉清单验真（主清单取最佳档、媒体
/// 清单有 #EXTINF 判活）；直链文件 Range 0-2047，200/206 且
/// content-type 为 video/* 或体内有 ftyp 签名判活。
Future<HongguoProbeResult> hongguoProbeStream(
  String url, {
  http.Client? client,
  Duration timeout = const Duration(seconds: 8),
}) async {
  final own = client == null;
  final c = client ?? http.Client();
  try {
    if (url.contains('.m3u8')) {
      final response = await c.get(Uri.parse(url)).timeout(timeout);
      if (response.statusCode != 200) return HongguoProbeResult.dead;
      final body = response.body;
      if (!body.contains('#EXTM3U')) return HongguoProbeResult.dead;
      if (body.contains('#EXT-X-STREAM-INF')) {
        final (height, codec) = hongguoPlaylistBestQuality(body);
        return HongguoProbeResult(alive: true, height: height, codec: codec);
      }
      return HongguoProbeResult(alive: body.contains('#EXTINF'));
    }
    final response = await c
        .get(Uri.parse(url), headers: {'Range': 'bytes=0-2047'})
        .timeout(timeout);
    if (response.statusCode != 200 && response.statusCode != 206) {
      return HongguoProbeResult.dead;
    }
    final contentType = (response.headers['content-type'] ?? '').toLowerCase();
    final bytes = response.bodyBytes;
    final hasFtyp =
        bytes.length >= 8 &&
        String.fromCharCodes(bytes.sublist(4, 8)) == 'ftyp';
    if (contentType.startsWith('video/') || hasFtyp) {
      return const HongguoProbeResult(alive: true);
    }
    return HongguoProbeResult.dead;
  } catch (_) {
    return HongguoProbeResult.dead;
  } finally {
    if (own) c.close();
  }
}

/// 检测候选（一部待验的剧＋要验的那一集）。
class HongguoCheckCandidate {
  const HongguoCheckCandidate({
    required this.seriesId,
    required this.title,
    required this.episodeIndex,
    required this.totalEpisodes,
  });

  final String seriesId;
  final String title;
  final int episodeIndex;
  final int totalEpisodes;
}

/// 真实拉流检测：候选优先最近观看（DramaHistory 前 3 部，唐三果
/// 口径优先最近观看——本壳短剧历史现成；鸿蒙影视线无按站历史才
/// 用首页候选，此差异已登记），全灭回落网页搜索热门词前 3 候选。
/// 每候选走裁决器真链取源，再探针验轨道；结论只写实测到的
/// 清晰度/编码。总预算 20 秒，结论落盘供设置页回显。
class HongguoDeviceChecker {
  HongguoDeviceChecker({
    HongguoPrimaryResolver? resolver,
    Future<HongguoProbeResult> Function(String url)? probe,
    List<HongguoCheckCandidate> Function()? historyCandidates,
    Future<List<HongguoSearchCandidate>> Function(String query)? search,
    Duration budget = const Duration(seconds: 20),
  }) : _resolver = resolver ?? HongguoPrimaryResolver(),
       _probe = probe ?? ((url) => hongguoProbeStream(url)),
       _historyCandidates = historyCandidates ?? _defaultHistoryCandidates,
       _search = search ?? HongguoWebClient().search,
       _budget = budget;

  final HongguoPrimaryResolver _resolver;
  final Future<HongguoProbeResult> Function(String url) _probe;
  final List<HongguoCheckCandidate> Function() _historyCandidates;
  final Future<List<HongguoSearchCandidate>> Function(String query) _search;
  final Duration _budget;

  static List<HongguoCheckCandidate> _defaultHistoryCandidates() => [
    for (final e in DramaHistory.recentEntries(limit: 3))
      HongguoCheckCandidate(
        seriesId: e.key,
        title: e.value.title,
        episodeIndex: e.value.episodeIndex,
        totalEpisodes: e.value.episodeIndex + 1,
      ),
  ];

  /// 跑一次检测，回结论文案（同时落盘）。
  Future<String> run() async {
    final conclusion = await _runGuarded();
    HongguoDeviceCheckStatus.save(conclusion);
    return conclusion;
  }

  /// 预算与故障的统一收口：超时/异常一律回「拉不到」结论，
  /// 检测本身永不把异常抛给设置页。
  Future<String> _runGuarded() async {
    try {
      return await _runInner().timeout(_budget);
    } on TimeoutException {
      return '异常 · 红果目录暂时拉不到，请检查网络后重试';
    } catch (_) {
      return '异常 · 红果目录暂时拉不到，请检查网络后重试';
    }
  }

  Future<String> _runInner() async {
    var sawCandidate = false;
    // 第一梯队：最近观看。
    for (final candidate in _historyCandidates()) {
      sawCandidate = true;
      final text = await _checkCandidate(candidate);
      if (text != null) return text;
    }
    // 第二梯队：网页搜索热门词候选（自带集数，裁决更稳）。
    List<HongguoSearchCandidate> results;
    try {
      results = await _search('总裁');
    } catch (_) {
      results = const [];
    }
    for (final result in results.take(3)) {
      sawCandidate = true;
      final text = await _checkCandidate(
        HongguoCheckCandidate(
          seriesId: result.id,
          title: result.title,
          episodeIndex: 0,
          totalEpisodes: result.episodeCount ?? 0,
        ),
      );
      if (text != null) return text;
    }
    if (!sawCandidate) return '异常 · 红果目录暂时是空的，请稍后重试';
    return '异常 · 红果暂时取不到可播地址，请检查网络后重试';
  }

  /// 验一候选：裁决取源 → 探主址、灭了依次探档位。成回结论，
  /// 不成回 null 换下一候选。
  Future<String?> _checkCandidate(HongguoCheckCandidate candidate) async {
    final EpisodeSource? source;
    try {
      source = await _resolver.fetch(
        seriesId: candidate.seriesId,
        title: candidate.title,
        episodeIndex: candidate.episodeIndex,
        totalEpisodes: candidate.totalEpisodes,
      );
    } catch (_) {
      return null;
    }
    if (source == null) return null;
    var probe = await _probe(source.url);
    if (!probe.alive) {
      for (final variant in source.variants) {
        if (variant.url == source.url) continue;
        probe = await _probe(variant.url);
        if (probe.alive) break;
      }
    }
    if (!probe.alive) return null;
    var height = probe.height;
    if (height <= 0) {
      for (final variant in source.variants) {
        if (variant.height > height) height = variant.height;
      }
    }
    final quality = [
      if (height > 0) '${height}P',
      if (probe.codec.isNotEmpty) probe.codec,
    ].join(' ');
    final title = candidate.title.isEmpty ? '红果短剧' : candidate.title;
    return quality.isEmpty
        ? '正常 · $title 可播'
        : '正常 · $title 可播（$quality）';
  }
}
