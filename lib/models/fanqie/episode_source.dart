/// 短剧/漫剧单集播放源（`/api/v1/videos/{itemId}` 回包的 Dart 形态）。
///
/// 回包由 fqapi_core 组装：`video_url` 是编码门（丢 bytevc2、无解码器
/// 的档不进表）与画质排序后的主地址，`variants` 是全量兼容档
/// （高→低），每档带自己的 `key_hex`（CENC 内容密钥，未加密为空串）。
/// 全档都是 bytevc2 时引擎直接回业务错误「该视频暂不支持播放」，
/// 不会走到本模型——那是转码器缺件的缺口，见修复报告。
library;

import '../../services/fanqie/api_client.dart';

/// 单个清晰度档。
class EpisodeVariant {
  final String name;
  final String url;

  /// CENC 内容密钥（hex）；空串 = 明文流。
  final String keyHex;

  /// 竖边分辨率（官方 `quality_height`，缺失时回退 height）。
  final int height;

  const EpisodeVariant({
    required this.name,
    required this.url,
    this.keyHex = '',
    this.height = 0,
  });

  bool get isEncrypted => keyHex.isNotEmpty;
}

/// 一集的可播源：主地址 + 全部档位。
class EpisodeSource {
  final String url;

  /// 主地址对应的 CENC 密钥；空串 = 明文流。
  final String keyHex;

  /// 全部档位（高→低）；单流时为空表。
  final List<EpisodeVariant> variants;

  /// 服务端分集方向（官方 `VideoInfo.vertical`）；null = 回包没给。
  final bool? vertical;

  const EpisodeSource({
    required this.url,
    this.keyHex = '',
    this.variants = const [],
    this.vertical,
  });

  bool get isEncrypted => keyHex.isNotEmpty;

  /// 以某个档位为主地址的副本（清晰度切换用）。
  EpisodeSource withVariant(EpisodeVariant variant) => EpisodeSource(
    url: variant.url,
    keyHex: variant.keyHex,
    variants: variants,
    vertical: vertical,
  );

  /// 解析取流回包（信封 `{code, data}` 或裸 map 都认，与凡人
  /// EpisodeSource.fromResponse 同口径）。取不到合法 http(s) 地址
  /// 抛 [ApiException]，文案为中文真原因。
  factory EpisodeSource.fromResponse(Map<String, dynamic> response) {
    final data = response['data'] is Map
        ? Map<String, dynamic>.from(response['data'] as Map)
        : response;
    final rawUrl = (data['video_url'] ?? data['main_url'] ?? '')
        .toString()
        .trim();
    final url = ApiClient.instance.absoluteUrl(rawUrl);
    if (url.isEmpty) {
      throw const ApiException('获取播放地址失败：这一集暂时取不到播放地址');
    }
    final variants = <EpisodeVariant>[];
    final rawVariants = data['variants'];
    if (rawVariants is List) {
      for (final row in rawVariants) {
        if (row is! Map) continue;
        final name = '${row['name'] ?? ''}'.trim();
        final raw = '${row['url'] ?? ''}'.trim();
        if (raw.isEmpty) continue;
        final vUrl = ApiClient.instance.absoluteUrl(raw);
        if (vUrl.isEmpty) continue;
        variants.add(
          EpisodeVariant(
            name: name.isEmpty ? '自动' : name,
            url: vUrl,
            keyHex: '${row['key_hex'] ?? ''}'.trim(),
            height: _asInt(row['quality_height']) ?? _asInt(row['height']) ?? 0,
          ),
        );
      }
    }
    return EpisodeSource(
      url: url,
      keyHex: '${data['key_hex'] ?? ''}'.trim(),
      variants: List.unmodifiable(variants),
      vertical: data['vertical'] is bool ? data['vertical'] as bool : null,
    );
  }

  static int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }
}
