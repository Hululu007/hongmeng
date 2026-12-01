// CurrentURI 决策表单测（docs/player/DLNA-CAST-DESIGN.md §5 四分支）：
// 直链直填 / 带 headers 走 mediaProxy / 回环走 mediaProxy / file:// 不支持。
// mediaProxy 分支真实拉起 LocalGateway（本机 bind）+ 本机网卡 IP，
// 断言 URL 形态 `http://<LAN-IP>:<port>/mediaProxy?url=<enc>&headers=<json-enc>`。
import 'dart:convert' show jsonDecode;

import 'package:ds_player/services/cast/cast_service.dart';
import 'package:ds_player/services/gateway/local_gateway.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // LocalGateway.start 内部清扫链会碰平台通道（path_provider），需先起绑定
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CurrentURI 决策表（§5）', () {
    test('公网/私网直链无 headers → 原链直填（零开销）', () async {
      final uri = await CastService.resolveCastCurrentUri(
          'http://cdn.example.com/v.mp4', const {});
      expect(uri, 'http://cdn.example.com/v.mp4');
      final lan = await CastService.resolveCastCurrentUri(
          'http://192.0.2.5:8080/stream.m3u8', const {});
      expect(lan, 'http://192.0.2.5:8080/stream.m3u8');
    });

    test('直链带 headers（防盗链）→ 走 mediaProxy，URL 形态与 headers JSON 可还原', () async {
      await LocalGateway.instance.start(); // 幂等；保证 port 非 null
      final port = LocalGateway.instance.port;
      final ip = await lanIpv4();
      final uri = await CastService.resolveCastCurrentUri(
        'http://v.example.com/hls/index.m3u8',
        {'user-agent': 'TestUA/1.0', 'referer': 'http://x.com/'},
      );
      expect(port, isNotNull);
      expect(ip, isNotNull);
      final u = Uri.parse(uri!);
      expect(u.scheme, 'http');
      expect(u.host, ip);
      expect(u.port, port);
      expect(u.path, '/mediaProxy');
      expect(u.queryParameters['url'], 'http://v.example.com/hls/index.m3u8');
      final headers =
          jsonDecode(u.queryParameters['headers']!) as Map<String, dynamic>;
      expect(headers['user-agent'], 'TestUA/1.0');
      expect(headers['referer'], 'http://x.com/');
    });

    test('回环直链（本地 drpyS 等）→ 走 mediaProxy（设备访问不了手机回环）', () async {
      await LocalGateway.instance.start();
      final uri = await CastService.resolveCastCurrentUri(
          'http://127.0.0.1:5757/proxy?do=py', const {});
      final u = Uri.parse(uri!);
      expect(u.path, '/mediaProxy');
      expect(u.host, isNot(anyOf('127.0.0.1', 'localhost')));
      expect(u.queryParameters['url'], 'http://127.0.0.1:5757/proxy?do=py');
      expect(u.queryParameters.containsKey('headers'), isFalse);
    });

    test('file:// 本地文件 → null（P0 不支持，调用方提示）', () async {
      final uri = await CastService.resolveCastCurrentUri(
          'file:///storage/emulated/0/Movies/a.mp4', const {});
      expect(uri, isNull);
    });

    test('buildMediaProxyUrl 直接构造：queryParameters 编码往返一致', () {
      final url = CastService.buildMediaProxyUrl(
        'http://x.com/v.mp4?a=1&b=2',
        {'user-agent': 'UA&=x'},
        '192.0.2.66',
        9978,
      );
      final u = Uri.parse(url);
      expect(url, startsWith('http://192.0.2.66:9978/mediaProxy?'));
      expect(u.queryParameters['url'], 'http://x.com/v.mp4?a=1&b=2');
      expect(
        (jsonDecode(u.queryParameters['headers']!)
                as Map<String, dynamic>)['user-agent'],
        'UA&=x',
      );
    });
  });
}
