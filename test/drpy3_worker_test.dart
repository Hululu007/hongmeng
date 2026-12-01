// drpy3 worker isolate 协议测试（dll 真引擎）：
// 手工 spawn drpy3WorkerMain + 手写 RPC 客户端，验证 op 集/回包协议/
// 多源装载与调用——Service 门面（isolate 化）的协议回归门。
// 环境：Windows 需 quickjs_bridge.dll（同 drpy3_acceptance_test 的查找序）。
import 'dart:async';
import 'dart:io' show File;
import 'dart:isolate' show Isolate, ReceivePort, SendPort;

import 'package:ds_player/services/drpy3/drpy3_worker.dart';
import 'package:flutter_test/flutter_test.dart';

String? _findQjsLib() {
  for (final p in [
    'build/windows/x64/runner/Release/quickjs_bridge.dll',
    'build/windows/x64/runner/Debug/quickjs_bridge.dll',
  ]) {
    if (File(p).existsSync()) return p;
  }
  // 仓库自带原生镜像备选（自编译产物未出时兜底）
  final bundled = ['packages/tvbox_native/native/windows/x64/quickjs_bridge.dll'];
  for (final p in bundled) {
    if (File(p).existsSync()) return p;
  }
  return null;
}

/// 极简 RPC 客户端：spawn worker + ready 握手（ready 端口持续接收）+
/// 附加回包端口（worker 收到后切换）——与 Drpy3Service 门面同构。
class _Client {
  final SendPort _toWorker;
  final ReceivePort _fromWorker;
  final _pending = <int, Completer<Object?>>{};
  int _seq = 0;
  final _evicted = <String>[];
  final _snapshots = <String, String>{};

  _Client._(this._toWorker, this._fromWorker) {
    _fromWorker.listen(_on);
  }

  static Future<_Client> spawn(String bundleSource, String libPath) async {
    final ready = ReceivePort();
    // ignore: avoid_types_on_closure_parameters
    late final SendPort workerPort;
    var handshaked = false;
    final sub = ready.listen((raw) {
      if (!handshaked) {
        if (raw is Map && raw['type'] == 'ready') {
          workerPort = raw['port'] as SendPort;
          handshaked = true;
        }
        return;
      }
    });
    await Isolate.spawn(
      drpy3WorkerMain,
      Drpy3WorkerConfig(
          sendPort: ready.sendPort,
          bundleSource: bundleSource,
          libPath: libPath,
          fjsVersion: 'test'),
      debugName: 'drpy3_worker_test',
    );
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (!handshaked) {
      if (DateTime.now().isAfter(deadline)) {
        throw StateError('worker 握手超时');
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    sub.cancel();
    final c = _Client._(workerPort, ReceivePort());
    workerPort.send(c._fromWorker.sendPort); // 回包端口切换（与门面同构）
    return c;
  }

  void _on(dynamic raw) {
    if (raw is! Map) return;
    switch (raw['type']) {
      case 'snapshot':
        _snapshots[raw['key'].toString()] = raw['json'].toString();
        return;
      case 'evicted':
        _evicted.add(raw['key'].toString());
        return;
      default:
        final c = _pending.remove(raw['id']);
        if (c == null) return;
        if (raw['ok'] == true) {
          c.complete(raw['result']);
        } else {
          c.completeError(StateError(
              ((raw['err'] as Map?) ?? const {}).toString()));
        }
    }
  }

  Future<Object?> rpc(String op, Map<String, Object?> extra,
      {Duration? timeout}) {
    final id = _seq++;
    final c = Completer<Object?>();
    _pending[id] = c;
    _toWorker.send({'id': id, 'op': op, ...extra});
    if (timeout == null) return c.future;
    return c.future.timeout(timeout, onTimeout: () {
      _pending.remove(id);
      throw TimeoutException('$op 超时');
    });
  }

  Future<void> load(String key, String code, {String snapshot = ''}) async {
    await rpc('load', {'key': key, 'code': code, 'snapshot': snapshot},
        timeout: const Duration(minutes: 2));
  }

  Future<Map<String, dynamic>> call(String key, String method,
      List<dynamic> args) async {
    final r = await rpc('call', {'key': key, 'method': method, 'args': args},
        timeout: const Duration(minutes: 2));
    return (r as Map).cast<String, dynamic>();
  }

  void dispose() {
    _fromWorker.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final lib = _findQjsLib();
  if (lib == null) {
    test('（跳过）worker 协议：缺 quickjs_bridge.dll', () {},
        skip: 'flutter build windows 后再跑');
    return;
  }

  late _Client c;
  setUpAll(() async {
    final bundle =
        // 2026-10-21：bundle 明文已移出 assets/，测试直读源文件
        await File('third_party/toolkit_src/drpy3/drpy3-qjs.bundle.js').readAsString();
    c = await _Client.spawn(bundle, lib);
  });
  tearDownAll(() => c.dispose());

  test('cntv_local 复现（真机 stack overflow）', () async {
    final code =
        File('test/cntv_local_repro.js').readAsStringSync();
    await c.load('w5_cntv', code);
    final home = await c.call('w5_cntv', 'home', ['']);
    // ignore: avoid_print
    print('cntv home => ${home.keys}');
    final cat = await c.call('w5_cntv', 'category', ['推荐', 1, false, {}]);
    // ignore: avoid_print
    print('cntv cat 推荐 => ${cat.keys}');
    final hv = await c.call('w5_cntv', 'homeVod', ['']);
    // ignore: avoid_print
    print('cntv homeVod => ${hv.keys}');
  });

  test('diag 诊断分层', () async {
    final r = await c.rpc('diag', const {}, timeout: const Duration(minutes: 3));
    // ignore: avoid_print
    print('diag => $r');
  });

  test('最小源对照：export default 空对象 load+call', () async {
    const mini = "export default { meta: { title: 'm', host: 'http://127.0.0.1:9' } };";
    await c.load('w0_mini', mini);
    final r = await c.call('w0_mini', 'home', ['']);
    // ignore: avoid_print
    print('mini home => $r');
  });

  test('load→call 六环节：探针源 home 分类与 action 实测', () async {
    final code = File(
            r'assets\drpy3\samples\dr3能力探针.js')
        .readAsStringSync();
    await c.load('w1_probe', code);
    final home = await c.call('w1_probe', 'home', ['']);
    expect((home['class'] as List).length, 8, reason: '8 组分类');
    // action 钩子返回 toast 字符串（非 Map 契约）——走 callDynamic
    final r = await c.rpc('callDynamic',
        {'key': 'w1_probe', 'method': 'action', 'args': ['md5', '']},
        timeout: const Duration(minutes: 2));
    expect(r, contains('✅'));
    expect(r, contains('4a78945dc744712442eb264a13733720'),
        reason: "md5('dr3')");
  });

  test('多实例并存 + 各自 store 隔离（isolate 化前提）', () async {
    const src = '''
export default {
  meta: { title: 'kv', host: 'http://127.0.0.1:9' },
  async init(ctx) { ctx.store.set('who', 'A'); },
  async category(ctx) {
    return { page: 1, pagecount: 1, limit: 1, total: 1,
      list: [{ vod_id: ctx.store.get('who', ''), vod_name: 'x' }] };
  },
};
''';
    final srcB = src.replaceAll("'A'", "'B'");
    await c.load('w2_a', src);
    await c.load('w2_b', srcB);
    final ra = await c.call('w2_a', 'category', ['1', 1, false, {}]);
    final rb = await c.call('w2_b', 'category', ['1', 1, false, {}]);
    expect(((ra['list'] as List).first as Map)['vod_id'], 'A');
    expect(((rb['list'] as List).first as Map)['vod_id'], 'B',
        reason: '双实例 store 互不串');
  });

  test('callDynamic 返回非 Map（五元组 List 契约）', () async {
    const src = '''
export default {
  meta: { title: 'px', host: 'http://127.0.0.1:9' },
  async proxy(ctx, params) {
    return [200, 'text/plain', 'px-' + (params.do2 || ''), {'X-Timing': '1ms'}, false];
  },
};
''';
    await c.load('w3_px', src);
    final r = await c.rpc('callDynamic', {
      'key': 'w3_px',
      'method': 'proxy',
      'args': [
        {'do2': 'ok'}
      ],
    }, timeout: const Duration(minutes: 1));
    expect(r, isA<List>());
    expect((r as List)[0], 200);
    expect(r[2], 'px-ok');
  });

  test('evict→重载 + 快照回传（store 热更闭环）', () async {
    const src = '''
export default {
  meta: { title: 'snap', host: 'http://127.0.0.1:9' },
  async init(ctx) { if (ctx.store.get('n', 0) == 0) ctx.store.set('n', 1); },
  async category(ctx) {
    return { page: 1, pagecount: 1, limit: 1, total: 1,
      list: [{ vod_id: 'n=' + ctx.store.get('n', 0), vod_name: 'x' }] };
  },
};
''';
    await c.load('w4_snap', src);
    await c.call('w4_snap', 'init', ['']);
    await c.rpc('evict', {'key': 'w4_snap'},
        timeout: const Duration(minutes: 1));
    // 快照异步回传，稍等
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(c._snapshots['w4_snap'], isNotNull, reason: 'evict 应导出快照回传');
    // 重载后快照恢复（模拟门面把快照随 load 带回）
    await c.load('w4_snap', src,
        snapshot: c._snapshots['w4_snap'] ?? '');
    final r = await c.call('w4_snap', 'category', ['1', 1, false, {}]);
    expect(((r['list'] as List).first as Map)['vod_id'], 'n=1',
        reason: '快照恢复后 KV 可读');
  });
}
