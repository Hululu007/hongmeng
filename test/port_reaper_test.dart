import 'dart:io';

import 'package:ds_player/services/infra/port_reaper.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('listenInodes：只取 LISTEN（st=0A）且端口匹配的行 inode', () {
    const table = '''
  sl local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
   0: 0100007F:1F90 00000000:0000 0A 00000000:00000000 00:00000000 00000000  1000        0 11111 1 ffff0000 100 0 0 1 1
   1: 00000000:1F90 00000000:0000 0A 00000000:00000000 00:00000000 00000000  1000        0 22222 1 ffff0000 100 0 0 1 1
   2: 0100007F:1F90 00000000:0000 01 00000000:00000000 00:00000000 00000000  1000        0 33333 1 ffff0000 100 0 0 1 1
   3: 0100007F:1F91 00000000:0000 0A 00000000:00000000 00:00000000 00000000  1000        0 44444 1 ffff0000 100 0 0 1 1
''';
    // 8080 = 0x1F90：行0/行1 命中；行2 是 ESTABLISHED 非监听；行3 是他端口
    expect(PortReaper.listenInodes(table, 8080), {'11111', '22222'});
    expect(PortReaper.listenInodes(table, 8081), {'44444'});
    expect(PortReaper.listenInodes(table, 9999), isEmpty);
  });

  test('PortReapReport：统计与文案', () {
    final r = PortReapReport()
      ..pluginsKilled = 2
      ..servicesKilled = 1;
    expect(r.hasKilled, isTrue);
    expect(r.summary, '已结束 2 个插件进程、1 个服务进程');
    expect(PortReapReport().summary, '未发现被异常占用的端口');
  });

  test('listenerPids：本进程监听端口自探测（/proc 平台 only）', () async {
    if (!Platform.isAndroid && !Platform.isLinux) {
      return; // Windows/macOS 无 /proc 探测路径，逻辑分支恒空已由上两例覆盖
    }
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(socket.close);
    final self =
        int.tryParse(File('/proc/self/stat').readAsStringSync().split(' ').first);
    final pids = await PortReaper.listenerPids(socket.port);
    expect(pids, contains(self));
    expect(await PortReaper.listenerPids(1), isEmpty); // 未监听端口
  });
}
