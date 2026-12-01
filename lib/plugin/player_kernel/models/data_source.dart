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

  NetworkSource({
    required super.videoSource,
    super.audioSource,
    this.hlsHint,
  });
}

class FileSource extends DataSource {
  FileSource({
    required String filePath,
  }) : super(videoSource: filePath, audioSource: null);

  String get fileName => path.basename(videoSource);
}
