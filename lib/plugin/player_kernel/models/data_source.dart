import 'package:path/path.dart' as path;

sealed class DataSource {
  final String videoSource;
  final String? audioSource;

  DataSource({
    required this.videoSource,
    required this.audioSource,
  });
}

class NetworkSource extends DataSource {
  /// 播放前探测的 HLS 显式判定（probeStream 产物）：true=按 HLS 解析，
  /// false=渐进流（FLV/TS/MP4 交给 extractors 自动嗅探），null=无探测信息
  /// （内核按后缀+电视推断）。仅 Exo 内核消费；MPV/IJK 是 ffmpeg 自嗅探，
  /// 忽略此字段
  final bool? hlsHint;

  /// CENC 内容密钥（hex）：非空 = 流是 CENC 加密的（如番茄短剧的
  /// 加密档），只有 MPV 内核能消费（经 `demuxer-lavf-o` 的
  /// `decryption_key` 交 ffmpeg 解密，见 MpvKernel.setDataSource）；
  /// Exo/IJK 忽略本字段——宿主遇非空密钥须强制 MPV（与
  /// PlaybackPlan.decryptionKey 的「强制 mpv」语义同口径）。
  /// 空串 = 明文流（缺省）。
  final String decryptionKey;

  NetworkSource({
    required super.videoSource,
    super.audioSource,
    this.hlsHint,
    this.decryptionKey = '',
  });
}

class FileSource extends DataSource {
  FileSource({
    required String filePath,
  }) : super(videoSource: filePath, audioSource: null);

  String get fileName => path.basename(videoSource);
}
