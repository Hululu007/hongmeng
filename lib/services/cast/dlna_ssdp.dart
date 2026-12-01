/// SSDP 发现层（docs/player/DLNA-CAST-DESIGN.md §2/§3）：
/// M-SEARCH 构造/响应解析（纯函数，本文件上半）+ UDP 组播收发（IO）。
/// 响应是设备对源端口的单播回包，通常无需组播锁即可收到（§8，P1 才加
/// MulticastLock 加固）。
library;

import 'dart:async';
import 'dart:convert' show ascii;
import 'dart:io';

/// SSDP 组播地址与端口（UPnP 规范常量）
const String ssdpMulticastAddress = '239.255.255.250';
const int ssdpPort = 1900;

/// 只搜 MediaRenderer（投屏目标）；ControlPoint/其它 ST 不需要
const String ssdpStMediaRenderer =
    'urn:schemas-upnp-org:device:MediaRenderer:1';

/// M-SEARCH 报文构造（§3 表：`MAN: "ssdp:discover"` 带引号、MX 3、
/// ST=MediaRenderer:1）。行尾必须 CRLF，结尾空行结束报头。
String buildMSearch({String st = ssdpStMediaRenderer, int mx = 3}) {
  return 'M-SEARCH * HTTP/1.1\r\n'
      'HOST: $ssdpMulticastAddress:$ssdpPort\r\n'
      'MAN: "ssdp:discover"\r\n'
      'MX: $mx\r\n'
      'ST: $st\r\n'
      'USER-AGENT: DsPlayer/1.0 UPnP/1.0\r\n'
      '\r\n';
}

/// SSDP 单播响应（HTTP/1.1 200 OK 报头）：LOCATION 必需，USN/ST 去重用。
class SsdpResponse {
  const SsdpResponse({this.location, this.usn, this.st});

  /// 设备描述 XML 地址（`http://ip:port/path`）
  final String? location;
  final String? usn;
  final String? st;

  /// 设备 IP（LOCATION host）；LOCATION 残缺返回 null（上层丢弃）
  String? get host {
    final loc = location;
    if (loc == null) return null;
    return Uri.tryParse(loc)?.host;
  }
}

/// 解析 SSDP 响应报文（字节 → 头字段）。非 HTTP 200 首行 / 无 LOCATION
/// 返回 null（notify 类广播、其它 ST 的混杂包在上层过滤）。
SsdpResponse? parseSsdpResponse(String packet) {
  final sep = packet.indexOf('\r\n');
  if (sep < 0) return null;
  final status = packet.substring(0, sep).trim();
  if (!status.startsWith('HTTP/1.') || !status.contains(' 200')) return null;
  String? location;
  String? usn;
  String? st;
  // 头解析不区分大小写（设备实现键序/大小写不一）
  for (final line in packet.substring(sep + 2).split('\r\n')) {
    final i = line.indexOf(':');
    if (i <= 0) continue;
    final key = line.substring(0, i).trim().toUpperCase();
    final value = line.substring(i + 1).trim();
    switch (key) {
      case 'LOCATION':
        location = value;
      case 'USN':
        usn = value;
      case 'ST':
        st = value;
    }
  }
  if (location == null || location.isEmpty) return null;
  return SsdpResponse(location: location, usn: usn, st: st);
}

/// 去重 key：USN 优先（同一设备多个 ST 会各有 USN，按 USN 即同一通告去重），
/// 缺失退 LOCATION。
String ssdpKey(SsdpResponse r) =>
    (r.usn != null && r.usn!.isNotEmpty) ? r.usn! : r.location!;

/// SSDP 扫描结果：响应列表（IO 层按 key 去重后逐条回调/聚合）。
typedef SsdpResponseSink = void Function(SsdpResponse response);

/// 执行一轮 SSDP 发现（IO）：组播 M-SEARCH 两轮间隔 1s，监听窗 4s 收渐次
/// 到达的单播响应（§3），USN 去重。[onDevice] 对每个去重后设备回调一次。
/// 任何 socket 异常吞掉返回空（组播不可用 ≠ 流程失败，UI 走空态）。
Future<void> discoverRenderers(
  SsdpResponseSink onDevice, {
  Duration listenWindow = const Duration(seconds: 4),
}) async {
  RawDatagramSocket? socket;
  try {
    socket = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      0,
      reuseAddress: true,
    )
      // 加入组播组；CHANGE_WIFI_MULTICAST_STATE 权限已声明（§8），个别 ROM
      // 组播过滤时 send 均会静默失败——异常兜底返回
      ..joinMulticast(InternetAddress(ssdpMulticastAddress));
    final packet = buildMSearch();
    final targets = [
      InternetAddress(ssdpMulticastAddress),
    ];
    var rounds = 0;
    Timer.periodic(const Duration(seconds: 1), (t) {
      rounds++;
      for (final addr in targets) {
        socket?.send(ascii.encode(packet), addr, ssdpPort);
      }
      if (rounds >= 2) t.cancel();
    });
    final seen = <String>{};
    final timer = Timer(listenWindow, () {
      try {
        socket?.close();
      } catch (_) {}
    });
    try {
      await for (final event in socket) {
        if (event != RawSocketEvent.read) continue;
        final datagram = socket.receive();
        if (datagram == null) continue;
        final resp = parseSsdpResponse(String.fromCharCodes(datagram.data));
        if (resp == null) continue;
        // ST 过滤：只收 MediaRenderer 响应（设备对非匹配 ST 不回包是规范
        // 行为，但混杂网络里可能有通配响应）
        final st = resp.st;
        if (st != null &&
            st.isNotEmpty &&
            !st.contains(':MediaRenderer')) {
          continue;
        }
        final key = ssdpKey(resp);
        if (!seen.add(key)) continue;
        onDevice(resp);
      }
    } catch (_) {
      // socket 已被收尾关闭属正常路径
    } finally {
      timer.cancel();
    }
  } catch (_) {
    // bind/join 失败：组播环境不可用，交上层空态
  } finally {
    try {
      socket?.close();
    } catch (_) {}
  }
}
