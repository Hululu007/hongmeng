/// AVTransport 动作封装（docs/player/DLNA-CAST-DESIGN.md §2/§3）：
/// 对设备 controlURL 发 SOAP（HTTP POST）的六动作薄封装。
/// envelope 构造/Fault 解析/RelTime 转换全在 upnp_device.dart 纯函数层，
/// 本文件只做 HTTP IO；桌面 Windows 同样可跑（纯 dart:io，协议层跨平台）。
library;

import 'dart:convert' show utf8;
import 'dart:io';

import 'package:ds_player/services/cast/upnp_device.dart';

class AvTransport {
  AvTransport({required this.controlUrl, this.serviceType = avTransportServiceType});

  /// 设备 AVTransport controlURL（绝对地址，解析层已 join）
  final String controlUrl;
  final String serviceType;

  /// app 级共享 client：投屏动作频率低（1.5s 轮询），连接复用足够
  static final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 4);

  /// 单动作超时：局域网 SOAP 应答通常 <300ms，4s 覆盖慢设备唤醒场景
  static const _timeout = Duration(seconds: 4);

  /// SetAVTransportURI：把视频 URL 交给设备（含最小 DIDL 元数据）。
  /// 设备拒收（不支持格式等）抛 [AvTransportException] 带设备错误文案。
  Future<void> setUri(String url, {String? title}) =>
      _post('SetAVTransportURI', buildSetUriArgs(url, title: title));

  Future<void> play() => _post('Play', buildPlayArgs());

  Future<void> pause() => _post('Pause', buildPauseArgs());

  Future<void> stop() => _post('Stop', buildStopArgs());

  /// Seek(REL_TIME)：ms → H:MM:SS 由纯函数层转换。
  Future<void> seekMs(int ms) =>
      _post('Seek', buildSeekArgs(Duration(milliseconds: ms)));

  /// GetPositionInfo：当前进度 + 总时长（脏格式由 RelTime 容错解析兜住，
  /// 任一字段解析失败只影响自身为 null）。
  Future<({int? positionMs, int? durationMs})> getPos() async {
    final body = await _post('GetPositionInfo', buildGetPositionArgs());
    return parsePositionInfo(body);
  }

  /// GetTransportInfo：设备播放态。
  Future<CastTransportState?> getTransport() async {
    final body = await _post('GetTransportInfo', buildGetTransportArgs());
    return parseTransportInfo(body);
  }

  /// SOAP POST 通用链路：非 2xx 或 Fault 体抛 [AvTransportException]。
  Future<String> _post(String action, String args) async {
    final uri = Uri.parse(controlUrl);
    final req = await _client.postUrl(uri).timeout(_timeout);
    req.headers.set(HttpHeaders.contentTypeHeader, 'text/xml; charset="utf-8"');
    req.headers.set('SOAPACTION', soapActionValue(serviceType, action));
    // UTF-8 字节发送：DIDL title 含中文/emoji 时 codeUnits（UTF-16）必坏
    req.add(utf8.encode(soapEnvelope(serviceType, action, args)));
    final resp = await req.close().timeout(_timeout);
    final body = await resp.transform(utf8.decoder).join().timeout(_timeout);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw AvTransportException(
          parseSoapFault(body) ?? 'HTTP ${resp.statusCode}');
    }
    return body;
  }
}

/// 设备侧动作失败（Fault 描述 / HTTP 状态）；网络层异常（超时/断连）原样
/// 透传 SocketException —— 断线检测在上层按连续失败计数。
class AvTransportException implements Exception {
  AvTransportException(this.message);
  final String message;

  @override
  String toString() => message;
}
