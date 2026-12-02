/// 短剧/漫剧单集播放源（`/api/v1/videos/{itemId}` 回包的 Dart 形态）。
///
/// 回包由 fqapi_core 组装：`video_url` 是画质排序后的主地址（可解码
/// 档永远优先、bytevc2 永不顶替），`variants` 是全量兼容档（高→低），
/// 每档带自己的 `key_hex`（CENC 内容密钥，未加密为空串）。
/// 全档都是 bytevc2 时引擎走救援路径出源并在回包打标：顶层
/// `codec="bytevc2"`、档位行带 `codec` 字段——本模型据此分流到带
/// 解码库的 MPV 内核路线（官方真解码路线：市场「MPV 播放内核」
/// 1.0.5 内嵌 libbyteVC2dec.so）。编码（codec）与加密（key_hex）
/// 是正交两轴，见 [dramaSourceNeedsMpv]。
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

  /// 编码标记（引擎行内 `codec`）：`bytevc2` = 须走解码插件路线；
  /// 空串 = 常规可解码档。
  final String codec;

  const EpisodeVariant({
    required this.name,
    required this.url,
    this.keyHex = '',
    this.height = 0,
    this.codec = '',
  });

  bool get isEncrypted => keyHex.isNotEmpty;

  bool get isBytevc2 => codec == 'bytevc2';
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

  /// 主档编码标记（引擎顶层 `codec`）：`bytevc2` = 全档 bytevc2、经
  /// 引擎救援路径出源，须走解码插件路线；空串 = 常规可解码主档。
  final String codec;

  const EpisodeSource({
    required this.url,
    this.keyHex = '',
    this.variants = const [],
    this.vertical,
    this.codec = '',
  });

  bool get isEncrypted => keyHex.isNotEmpty;

  bool get isBytevc2 => codec == 'bytevc2';

  /// 以某个档位为主地址的副本（清晰度切换用）。
  EpisodeSource withVariant(EpisodeVariant variant) => EpisodeSource(
    url: variant.url,
    keyHex: variant.keyHex,
    variants: variants,
    vertical: vertical,
    codec: variant.codec,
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
            codec: '${row['codec'] ?? ''}'.trim(),
          ),
        );
      }
    }
    return EpisodeSource(
      url: url,
      keyHex: '${data['key_hex'] ?? ''}'.trim(),
      variants: List.unmodifiable(variants),
      vertical: data['vertical'] is bool ? data['vertical'] as bool : null,
      codec: '${data['codec'] ?? ''}'.trim(),
    );
  }

  static int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }
}

/// 短剧分流判定（纯函数，契约测试覆盖四象限）：编码与加密正交——
///
/// | 加密(CENC) | bytevc2 | 路线 |
/// |---|---|---|
/// | 否 | 否 | 用户设置选的内核（缺省 Exo） |
/// | 是 | 否 | MPV（lavf 经 decryptionKey 解密） |
/// | 否 | 是 | MPV（内核插件内嵌 libbyteVC2dec 解码，播前过就绪判定） |
/// | 是 | 是 | MPV 一肩挑（密钥照传 decryptionKey、解码靠内嵌库） |
bool dramaSourceNeedsMpv(EpisodeSource source) =>
    source.isEncrypted || source.isBytevc2;

/// 档位版分流判定（清晰度切换用，口径同 [dramaSourceNeedsMpv]）。
bool dramaVariantNeedsMpv(EpisodeVariant variant) =>
    variant.isEncrypted || variant.isBytevc2;
