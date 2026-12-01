// DLNA 投屏纯函数层单测（docs/player/DLNA-CAST-DESIGN.md §10）：
// M-SEARCH 报文/响应解析、描述 XML（相对 controlURL join，当贝形态样本）、
// SOAP 构造（&→&amp;、DIDL 双重转义、InstanceID=0）、Fault 提取、
// RelTime 双向转换 + 四种脏格式容错、transportState 五枚举。
// IO 层（UDP 收发/HTTP 动作）由真机验收覆盖（T6）。
import 'package:ds_player/services/cast/dlna_ssdp.dart';
import 'package:ds_player/services/cast/upnp_device.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('M-SEARCH 报文构造', () {
    test('固定字段齐全：MAN 带引号 / MX 3 / ST MediaRenderer:1 / CRLF 行尾', () {
      final p = buildMSearch();
      expect(p, startsWith('M-SEARCH * HTTP/1.1\r\n'));
      expect(p, contains('HOST: 239.255.255.250:1900\r\n'));
      expect(p, contains('MAN: "ssdp:discover"\r\n'));
      expect(p, contains('MX: 3\r\n'));
      expect(
        p,
        contains('ST: urn:schemas-upnp-org:device:MediaRenderer:1\r\n'),
      );
      expect(p, endsWith('\r\n\r\n'));
    });
  });

  group('SSDP 响应解析', () {
    const sample = 'HTTP/1.1 200 OK\r\n'
        'CACHE-CONTROL: max-age=1800\r\n'
        'LOCATION: http://192.0.2.227:56789/description.xml\r\n'
        'SERVER: Linux/1.0 UPnP/1.0 DDP/1.0\r\n'
        'ST: urn:schemas-upnp-org:device:MediaRenderer:1\r\n'
        'USN: uuid:abc-123::urn:schemas-upnp-org:device:MediaRenderer:1\r\n'
        '\r\n';
    test('标准响应：LOCATION/USN/ST 提取 + host 解析', () {
      final r = parseSsdpResponse(sample);
      expect(r, isNotNull);
      expect(r!.location, 'http://192.0.2.227:56789/description.xml');
      expect(r.host, '192.0.2.227');
      expect(r.usn, contains('uuid:abc-123'));
    });
    test('响应头大小写不敏感（location 小写键）', () {
      final r = parseSsdpResponse(
          'HTTP/1.1 200 OK\r\nlocation: http://10.0.0.2/d.xml\r\n\r\n');
      expect(r?.location, 'http://10.0.0.2/d.xml');
    });
    test('非 200 / 无 LOCATION / 乱包 → null', () {
      expect(parseSsdpResponse('NOTIFY * HTTP/1.1\r\n\r\n'), isNull);
      expect(parseSsdpResponse('HTTP/1.1 200 OK\r\nUSN: x\r\n\r\n'), isNull);
      expect(parseSsdpResponse('garbage'), isNull);
    });
    test('USN 去重 key：USN 优先，缺失退 LOCATION', () {
      final r1 = parseSsdpResponse(sample)!;
      final r2 = parseSsdpResponse('HTTP/1.1 200 OK\r\n'
          'LOCATION: http://10.0.0.9/d.xml\r\n\r\n')!;
      expect(ssdpKey(r1), contains('uuid:abc-123'));
      expect(ssdpKey(r2), 'http://10.0.0.9/d.xml');
    });
  });

  group('设备描述 XML 解析', () {
    // 当贝形态样本：AVTransport:1 + 相对 controlURL + RenderingControl 并存
    const dabaiDesc = '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<root xmlns="urn:schemas-upnp-org:device-1-0">'
        '<specVersion><major>1</major><minor>0</minor></specVersion>'
        '<device>'
        '<deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType>'
        '<friendlyName>当贝投屏 J1</friendlyName>'
        '<UDN>uuid:5e2ac0f0-1234-5678-9abc-def01234abcd</UDN>'
        '<serviceList>'
        '<service>'
        '<serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType>'
        '<serviceId>urn:upnp-org:serviceId:RenderingControl</serviceId>'
        '<controlURL>/dev/uuid:5e2ac0f0/rc/control</controlURL>'
        '</service>'
        '<service>'
        '<serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>'
        '<serviceId>urn:upnp-org:serviceId:AVTransport</serviceId>'
        '<controlURL>/dev/uuid:5e2ac0f0/avt/control</controlURL>'
        '</service>'
        '</serviceList>'
        '</device></root>';
    test('friendlyName + 相对 controlURL 按 LOCATION join 成绝对地址', () {
      final d = parseDeviceDescription(
          dabaiDesc, 'http://192.0.2.227:56789/description.xml');
      expect(d, isNotNull);
      expect(d!.friendlyName, '当贝投屏 J1');
      expect(
        d.controlUrl,
        'http://192.0.2.227:56789/dev/uuid:5e2ac0f0/avt/control',
      );
      expect(d.castable, isTrue);
    });
    test('LOCATION 带子路径时相对路径按目录级 resolve', () {
      final d = parseDeviceDescription(dabaiDesc, 'http://10.0.0.3:49152/d/upnp.xml');
      expect(
        d!.controlUrl,
        'http://10.0.0.3:49152/dev/uuid:5e2ac0f0/avt/control',
      );
    });
    test('无 AVTransport 服务 → castable false（丢弃不投）', () {
      const noAvt = '<root><device><friendlyName>X</friendlyName>'
          '<serviceList><service>'
          '<serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType>'
          '<controlURL>/rc</controlURL></service></serviceList>'
          '</device></root>';
      final d = parseDeviceDescription(noAvt, 'http://10.0.0.4/d.xml');
      expect(d?.castable, isFalse);
    });
    test('残缺 XML → null 不抛异常', () {
      expect(parseDeviceDescription('<root><device>', 'http://x/d.xml'), isNull);
    });
  });

  group('SOAP envelope 构造', () {
    const st = avTransportServiceType;
    test('SetAVTransportURI：URL 的 & 转义 &amp;，DIDL 双重转义 &amp;amp;，InstanceID 恒 0', () {
      final args = buildSetUriArgs(
          'http://gw:9978/mediaProxy?url=http%3A%2F%2Fx%3Fa%3D1%26b%3D2',
          title: '测试<片>');
      expect(args, contains('<InstanceID>0</InstanceID>'));
      final args2 = buildSetUriArgs('http://x/v.mp4?a=1&b=2');
      // CurrentURI 字段：单层转义（&amp;），精确整段验证不双重
      expect(
        args2,
        contains('<CurrentURI>http://x/v.mp4?a=1&amp;b=2</CurrentURI>'),
      );
      // DIDL 元数据整体作为字符串再转义一层：res 内 URL 呈双重 &amp;amp;
      expect(args2, contains('http://x/v.mp4?a=1&amp;amp;b=2'));
      // DIDL 内 title 特殊字符两重转义后不残留裸 <
      expect(args2, isNot(contains('<片>')));
    });
    test('envelope 结构：u:Action 绑定 serviceType，SOAPACTION 值带引号', () {
      final env = soapEnvelope(st, 'Play', buildPlayArgs());
      expect(env, contains('<u:Play xmlns:u="$st">'));
      expect(env, contains('</u:Play>'));
      expect(soapActionValue(st, 'Play'), '"$st#Play"');
    });
    test('Seek：REL_TIME + H:MM:SS Target + InstanceID 0', () {
      final args = buildSeekArgs(const Duration(hours: 1, minutes: 22, seconds: 36));
      expect(args, contains('<Unit>REL_TIME</Unit>'));
      expect(args, contains('<Target>1:22:36</Target>'));
      expect(args, contains('<InstanceID>0</InstanceID>'));
    });
    test('Play/Pause/Stop/Get* 参数均含 InstanceID 0', () {
      for (final a in [
        buildPlayArgs(),
        buildPauseArgs(),
        buildStopArgs(),
        buildGetPositionArgs(),
        buildGetTransportArgs(),
      ]) {
        expect(a, contains('<InstanceID>0</InstanceID>'));
      }
    });
  });

  group('SOAP Fault 提取', () {
    test('UPnPError/errorDescription 优先', () {
      const body = '<s:Envelope><s:Body><s:Fault>'
          '<faultcode>s:Client</faultcode>'
          '<UPnPError><errorCode>714</errorCode>'
          '<errorDescription>Illegal MIME-Type</errorDescription></UPnPError>'
          '</s:Fault></s:Body></s:Envelope>';
      expect(parseSoapFault(body), 'Illegal MIME-Type');
    });
    test('退 faultstring；正常响应无 Fault → null', () {
      expect(parseSoapFault('<Fault><faultstring>bad</faultstring></Fault>'),
          'bad');
      expect(parseSoapFault('<u:PlayResponse/>'), isNull);
    });
  });

  group('RelTime 双向转换与脏格式容错', () {
    test('规范 H:MM:SS ↔ Duration 双向', () {
      expect(parseRelTimeMs('1:22:36'), (1 * 3600 + 22 * 60 + 36) * 1000);
      expect(formatRelTime(const Duration(hours: 1, minutes: 22, seconds: 36)),
          '1:22:36');
      expect(formatRelTime(Duration.zero), '0:00:00');
    });
    test('四种脏格式：前导零不一 / 毫秒尾 / MM:SS / 纯秒数', () {
      expect(parseRelTimeMs('01:02:03'), 3723000);
      expect(parseRelTimeMs('1:2:3'), 3723000);
      expect(parseRelTimeMs('0:04:05.123'), 245123);
      expect(parseRelTimeMs('0:04:05.1'), 245100); // 缺位毫秒补齐
      expect(parseRelTimeMs('12:34'), (12 * 60 + 34) * 1000); // 省时形态
      expect(parseRelTimeMs('75'), 75000); // 纯秒数
    });
    test('脏值回落 null：NOT_IMPLEMENTED / 负值 / 空 / 多余段', () {
      expect(parseRelTimeMs('NOT_IMPLEMENTED'), isNull);
      expect(parseRelTimeMs('-1:00:00'), isNull);
      expect(parseRelTimeMs(''), isNull);
      expect(parseRelTimeMs('1:2:3:4'), isNull);
      expect(parseRelTimeMs('0:00:0x'), isNull);
    });
  });

  group('transportState 五枚举', () {
    test('五枚举精确映射 + 大小写容错 + 未知落 unknown', () {
      expect(parseTransportState('PLAYING'), CastTransportState.playing);
      expect(
          parseTransportState('PAUSED_PLAYBACK'),
          CastTransportState.pausedPlayback);
      expect(parseTransportState('STOPPED'), CastTransportState.stopped);
      expect(
          parseTransportState('TRANSITIONING'),
          CastTransportState.transitioning);
      expect(
          parseTransportState('NO_MEDIA_PRESENT'),
          CastTransportState.noMediaPresent);
      expect(parseTransportState('PAUSED'), CastTransportState.unknown);
      expect(parseTransportState(''), CastTransportState.unknown);
    });
    test('GetTransportInfo 响应提取', () {
      const body = '<u:GetTransportInfoResponse '
          'xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">'
          '<CurrentTransportState>PLAYING</CurrentTransportState>'
          '<CurrentTransportStatus>OK</CurrentTransportStatus>'
          '<CurrentSpeed>1</CurrentSpeed></u:GetTransportInfoResponse>';
      expect(parseTransportInfo(body), CastTransportState.playing);
    });
    test('GetPositionInfo 双字段独立提取', () {
      const body = '<u:GetPositionInfoResponse '
          'xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">'
          '<Track>1</Track><TrackDuration>1:22:36</TrackDuration>'
          '<TrackMetaData>...</TrackMetaData><TrackURI>http://x</TrackURI>'
          '<RelTime>0:14:22</RelTime><AbsTime>0:14:22</AbsTime>'
          '</u:GetPositionInfoResponse>';
      final p = parsePositionInfo(body);
      expect(p.durationMs, 4956000);
      expect(p.positionMs, 862000);
    });
  });
}
