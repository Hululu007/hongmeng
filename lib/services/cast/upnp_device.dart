/// UPnP/DLNA 协议纯函数层（docs/player/DLNA-CAST-DESIGN.md §2/§3）：
/// 设备描述 XML 解析、SOAP envelope 构造与 Fault 解析、RelTime 容错转换、
/// DIDL-Lite 元数据生成。全部纯函数（无 IO），fixture 单测
/// test/cast_upnp_test.dart 覆盖；网络动作封装见 av_transport.dart。
library;

import 'package:xml/xml.dart';

const String avTransportServiceType =
    'urn:schemas-upnp-org:service:AVTransport:1';

/// 设备描述解析结果：friendlyName + AVTransport controlURL（已按 LOCATION
/// 基地址 join 成绝对地址）。
class UpnpDeviceInfo {
  const UpnpDeviceInfo({
    required this.friendlyName,
    this.udn,
    this.controlUrl,
    this.serviceType = avTransportServiceType,
  });

  final String friendlyName;
  final String? udn;

  /// AVTransport controlURL（绝对地址）；null = 设备无 AVTransport 服务（不可投）
  final String? controlUrl;

  /// 设备声明的 AVTransport serviceType（个别设备是 :2，SOAPACTION 须沿用）
  final String serviceType;

  bool get castable => controlUrl != null;
}

/// 解析设备描述 XML（GET LOCATION 的响应体）。
///
/// [locationUrl] 是 SSDP 响应里的 LOCATION（描述 XML 自身地址），
/// controlURL 常为相对路径（当贝形态 `/dev/.../control`），按基地址 join。
/// 容错：XML 残缺/friendlyName 缺失不抛异常，返回 null 交给上层丢弃。
UpnpDeviceInfo? parseDeviceDescription(String xmlText, String locationUrl) {
  XmlDocument doc;
  try {
    doc = XmlDocument.parse(xmlText);
  } on XmlException {
    return null;
  }
  String? textOf(String tag, [XmlDocument? source]) {
    final elems = (source ?? doc).findAllElements(tag);
    return elems.isEmpty ? null : elems.first.innerText.trim();
  }

  final name = textOf('friendlyName') ?? '未知设备';
  final udn = textOf('UDN');
  // 服务发现：取 serviceType 含 AVTransport 的第一个（多数设备只有 :1；
  // 个别 :2 也兼容——投屏动作沿用设备声明的 serviceType）
  String? controlUrl;
  String? serviceType;
  for (final svc in doc.findAllElements('service')) {
    final type = svc.findElements('serviceType').firstOrNull?.innerText.trim();
    if (type == null || !type.contains(':AVTransport')) continue;
    final raw = svc.findElements('controlURL').firstOrNull?.innerText.trim();
    if (raw == null || raw.isEmpty) continue;
    controlUrl = joinUrl(locationUrl, raw);
    serviceType = type;
    if (type == avTransportServiceType) break; // :1 优先，:2 兜底继续找
  }
  return UpnpDeviceInfo(
    friendlyName: name,
    udn: udn,
    controlUrl: controlUrl,
    serviceType: serviceType ?? avTransportServiceType,
  );
}

/// controlURL 相对路径按 LOCATION 基地址 join（UPnP 规范语义）。
/// LOCATION 带路径时（`http://ip:port/desc.xml`）相对 controlURL 按
/// 目录级 resolve（`/control` → 根级；`ctl` → 同目录）。
String joinUrl(String base, String ref) =>
    Uri.parse(base).resolve(ref).toString();

/// SOAP envelope 构造（§3 表：`SOAPACTION` 头值带引号；InstanceID 恒 0）。
String soapEnvelope(String serviceType, String action, String bodyArgs) {
  return '<s:Envelope '
      'xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
      's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">'
      '<s:Body><u:$action xmlns:u="$serviceType">$bodyArgs</u:$action>'
      '</s:Body></s:Envelope>';
}

/// `SOAPACTION` 头值（带引号，设备解析强依赖）。
String soapActionValue(String serviceType, String action) =>
    '"$serviceType#$action"';

/// SetAVTransportURI 参数：CurrentURI XML 转义（`&`→`&amp;`）；
/// DIDL-Lite 元数据以字符串嵌进 envelope，整体再转义一层 → `&amp;amp;`
/// 双重转义（§9.3）。
String buildSetUriArgs(String uri, {String? title}) {
  final didl = buildDidlLite(title ?? 'DsPlayer', uri);
  return '<InstanceID>0</InstanceID>'
      '<CurrentURI>${xmlEscape(uri)}</CurrentURI>'
      '<CurrentURIMetaData>${xmlEscape(didl)}</CurrentURIMetaData>';
}

String buildPlayArgs({String speed = '1'}) =>
    '<InstanceID>0</InstanceID><Speed>$speed</Speed>';

String buildPauseArgs() => '<InstanceID>0</InstanceID>';

String buildStopArgs() => '<InstanceID>0</InstanceID>';

/// Seek(REL_TIME)：Target 用 H:MM:SS 规范格式。
String buildSeekArgs(Duration position) =>
    '<InstanceID>0</InstanceID><Unit>REL_TIME</Unit>'
    '<Target>${formatRelTime(position)}</Target>';

String buildGetPositionArgs() => '<InstanceID>0</InstanceID>';

String buildGetTransportArgs() => '<InstanceID>0</InstanceID>';

/// 最小 DIDL-Lite 元数据（title + res）：部分渲染器（当贝 J1 实测）无
/// 元数据也能播，带上提高兼容面。
String buildDidlLite(String title, String uri) {
  return '<DIDL-Lite '
      'xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
      'xmlns:dc="http://purl.org/dc/elements/1.1/" '
      'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">'
      '<item id="0" parentID="-1" restricted="1">'
      '<dc:title>${xmlEscape(title)}</dc:title>'
      '<upnp:class>object.item.videoItem</upnp:class>'
      '<res protocolInfo="http-get:*:*:*">${xmlEscape(uri)}</res>'
      '</item></DIDL-Lite>';
}

/// SOAP Fault 提取（§9.3）：优先 UPnPError/errorDescription，退
/// faultstring；null = 无 Fault（正常响应）。
String? parseSoapFault(String body) {
  final desc = _extractTag(body, 'errorDescription');
  if (desc != null && desc.isNotEmpty) return desc;
  return _extractTag(body, 'faultstring');
}

/// GetPositionInfo 响应提取（RelTime=当前进度，TrackDuration=总时长）。
/// 两字段独立容错解析，任一脏格式只影响自身。
({int? positionMs, int? durationMs}) parsePositionInfo(String body) => (
      positionMs: parseRelTimeMs(_extractTag(body, 'RelTime') ?? ''),
      durationMs: parseRelTimeMs(_extractTag(body, 'TrackDuration') ?? ''),
    );

/// GetTransportInfo 响应提取。
CastTransportState? parseTransportInfo(String body) =>
    parseTransportState(_extractTag(body, 'CurrentTransportState') ?? '');

/// transportState 五枚举（§3）；未知值落 [CastTransportState.unknown]
/// 而非 null——真机怪设备的私有状态值不应让轮询链中断。
enum CastTransportState {
  playing,
  pausedPlayback,
  stopped,
  transitioning,
  noMediaPresent,
  unknown,
}

CastTransportState parseTransportState(String raw) =>
    switch (raw.trim().toUpperCase()) {
      'PLAYING' => CastTransportState.playing,
      'PAUSED_PLAYBACK' => CastTransportState.pausedPlayback,
      'STOPPED' => CastTransportState.stopped,
      'TRANSITIONING' => CastTransportState.transitioning,
      'NO_MEDIA_PRESENT' => CastTransportState.noMediaPresent,
      _ => CastTransportState.unknown,
    };

/// RelTime 容错解析 → 毫秒（§9.3 设备实现差异大，统一收敛此处）：
/// - `H:MM:SS` / 前导零位数不一（`1:02:03`/`01:02:03`/`1:2:3`）
/// - `H:MM:SS.nnn` 毫秒尾（毫秒向下取整）
/// - `MM:SS` 省时形态
/// - 纯秒数（个别设备返回 `123`）
/// - `NOT_IMPLEMENTED`/负值/空 → null
int? parseRelTimeMs(String raw) {
  var s = raw.trim();
  if (s.isEmpty) return null;
  if (s.startsWith('-')) return null;
  // 毫秒尾剥离（.nnn 向下取整）
  final dot = s.indexOf('.');
  var fracMs = 0;
  if (dot >= 0) {
    final frac = s.substring(dot + 1);
    if (frac.contains(RegExp(r'^\d{1,3}$'))) {
      fracMs = int.parse(frac.padRight(3, '0'));
    } else {
      return null; // 非数字小数尾 = 脏格式
    }
    s = s.substring(0, dot);
  }
  final parts = s.split(':');
  if (parts.length > 3) return null;
  int? sec;
  if (parts.length == 1) {
    // 纯秒数（个别设备直接回 12345）
    sec = int.tryParse(parts[0]);
  } else {
    final units = <int>[];
    for (final p in parts.reversed) {
      final v = int.tryParse(p.trim());
      if (v == null || v < 0) return null;
      units.add(v);
    }
    sec = units[0] + units[1] * 60 + (units.length > 2 ? units[2] * 3600 : 0);
  }
  if (sec == null) return null;
  return sec * 1000 + fracMs;
}

/// 时长 → `H:MM:SS`（Seek Target 与面板显示共用；Seek 始终规范格式）。
String formatRelTime(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes % 60;
  final s = d.inSeconds % 60;
  return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

/// XML 文本转义（`&` 必须最先替换）。Dart 无内置，协议层自持。
String xmlEscape(String raw) => raw
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

/// SOAP 响应体单标签文本提取（大小写敏感直取；响应结构固定由设备保证，
/// 缺失返回 null）。不引入 xml 包二次解析——响应体可能带命名空间前缀
/// 差异，正则直取容错面更小。
String? _extractTag(String body, String tag) {
  final m = RegExp('<(?:[A-Za-z0-9]+:)?$tag(?: [^>]*)?>(.*?)</(?:[A-Za-z0-9]+:)?$tag>',
          dotAll: true)
      .firstMatch(body);
  return m?.group(1)?.trim();
}
