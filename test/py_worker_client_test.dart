import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show md5;
import 'package:ds_player/services/binary_plugin/py_runtime.dart';
import 'package:ds_player/services/py_plugin/py_plugin_manager.dart';
import 'package:ds_player/services/py_plugin/py_worker_client.dart';
import 'package:flutter_test/flutter_test.dart';

/// PyWorkerClient 离线单测（docs/plugin/PC-PY-EXEC-DESIGN.md §十-1）：
/// 本地 HttpServer 桩 + 注入钩子模拟 worker 协议，覆盖请求封包 / 端口段
/// 收养扫描（残留 worker→收养）/ 逐口递补（第三方占用→跳过）/ 全段占用→
/// 报错 / 连接失败→重启重试状态机。全程不真 spawn python、不依赖
/// python-win 插件在装。
void main() {
  final spawnCalls = <({String exe, List<String> args, String workDir})>[];

  setUp(() {
    spawnCalls.clear();
    PyWorkerClient.debugReset();
  });
  tearDown(PyWorkerClient.debugReset);

  /// 协议桩：记录各路由收到的 body；/ping 按 [role] 回应（空 role=非 worker
  /// 占用者，/ping 404）；其余路由回 `{"success":true,"path":...,"echo":...}`
  Future<HttpServer> startStub({String role = PyWorkerClient.workerRole}) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final body = await utf8.decoder.bind(req).join();
      req.response.headers.contentType = ContentType.json;
      if (req.uri.path == '/ping') {
        if (role.isEmpty) {
          req.response.statusCode = 404;
          await req.response.close();
          return;
        }
        req.response.write(jsonEncode({
          'success': true,
          'role': role,
          'python': '3.12.10',
          'engine': '1.1.4',
        }));
      } else {
        req.response.write(jsonEncode({'success': true, 'path': req.uri.path, 'echo': body}));
      }
      await req.response.close();
    });
    return server;
  }

  PyRuntimeInfo fakeRuntime(Directory dir) => PyRuntimeInfo.test(dir: dir, pythonBin: '${dir.path}/bin/python.exe');

  /// fake /ping 探测：仅 [port] 命中且 [armed] 时回应完整 worker 信息；
  /// [engineMd5] 模拟 worker /ping 的引擎指纹（缺省不带该字段 = 旧版 worker）
  Future<Map<String, dynamic>?> Function(int) fakeProbe(int port,
          {bool armed = true, String? engineMd5}) =>
      (p) async => (armed && p == port)
          ? <String, dynamic>{
              'success': true,
              'role': PyWorkerClient.workerRole,
              'python': '3.12.10',
              'engine': '1.1.4',
              'engine_md5': ?engineMd5,
            }
          : null;

  Directory stubPluginDir() {
    final tmp = Directory.systemTemp.createTempSync('pywc');
    addTearDown(() => tmp.deleteSync(recursive: true));
    Directory('${tmp.path}/bin').createSync();
    File('${tmp.path}/bin/py_worker_server.py').writeAsStringSync('# stub\n');
    return tmp;
  }

  test('callRaw 各方法封包与响应透传（§六协议表）', () async {
    final stub = await startStub();
    addTearDown(stub.close);
    PyWorkerClient.gateFn = () => null;
    PyWorkerClient.debugInject(port: stub.port, running: true);

    final r1 = await PyWorkerClient.callRaw('loadSource', {'path': r'C:\x\src.py'});
    expect(r1, contains('"/load_source"'));
    final r2 = await PyWorkerClient.callRaw('call', {
      'key': 'abc', 'method': 'home', 'env': '{"ext":""}', 'args': '["1"]',
    });
    expect(r2, contains('"/call"'));
    final r3 = await PyWorkerClient.callRaw('unloadSource', {'key': 'abc'});
    expect(r3, contains('"/unload_source"'));
    final r4 = await PyWorkerClient.callRaw('setFsGuardMode', {'mode': 'audit'});
    expect(r4, contains('"/set_fs_guard"'));
    final r5 = await PyWorkerClient.callRaw('ping', {});
    expect(r5, contains('"role"'));

    // 响应 body 原样透传（envelope 不二次包装），此处桩回显即断言封包内容：
    // call 的 body 必须是 key/method/env/args 四字段 JSON 串
    final callBody =
        jsonDecode(jsonDecode(r2)['echo'] as String) as Map<String, dynamic>;
    expect(callBody, {
      'key': 'abc', 'method': 'home', 'env': '{"ext":""}', 'args': '["1"]',
    });
    final loadBody =
        jsonDecode(jsonDecode(r1)['echo'] as String) as Map<String, dynamic>;
    expect(loadBody['path'], r'C:\x\src.py');
  });

  test('callRaw 不支持的方法抛 PyPluginException', () async {
    final stub = await startStub();
    addTearDown(stub.close);
    PyWorkerClient.gateFn = () => null;
    PyWorkerClient.debugInject(port: stub.port, running: true);
    await expectLater(
      PyWorkerClient.callRaw('execCode', {'code': '1'}),
      throwsA(isA<PyPluginException>()),
    );
  });

  test('收养扫描：段内残留 worker（role 命中）即收养，不 spawn', () async {
    final tmp = stubPluginDir();
    PyWorkerClient.locateFn = () async => fakeRuntime(tmp);
    PyWorkerClient.gateFn = () => null;
    // fake 探测：段内 57593 是残留 worker，其余口连接拒绝
    PyWorkerClient.probePingFn = fakeProbe(57593);

    final err = await PyWorkerClient.ensureStarted();
    expect(err, isNull);
    expect(PyWorkerClient.activePort, 57593);
    expect(PyWorkerClient.isRunning, isTrue);
    expect(spawnCalls, isEmpty, reason: '收养路径绝不 spawn');
    expect(PyWorkerClient.pythonVersion, '3.12.10');
    expect(PyWorkerClient.engineVersion, '1.1.4');
  });

  test('选口递补：收养无命中时 bind 试探跳过占用口，第一个空闲口 spawn', () async {
    final tmp = stubPluginDir();
    PyWorkerClient.locateFn = () async => fakeRuntime(tmp);
    PyWorkerClient.gateFn = () => null;
    // 无残留可收养；spawn 后探活轮询开始应答（模拟 worker 进程监听就位）
    var spawned = false;
    final probe = fakeProbe(57593);
    PyWorkerClient.probePingFn =
        (p) async => (p == 57593 && spawned) ? await probe(p) : null;
    // fake bind：57591/57592 被第三方占用
    PyWorkerClient.canBindFn = (p) async => p >= 57593;
    PyWorkerClient.spawnFn = (exe, args, workDir) async {
      spawned = true;
      spawnCalls.add((exe: exe, args: List.of(args), workDir: workDir));
      return _FakeProcess();
    };

    final err = await PyWorkerClient.ensureStarted();
    expect(err, isNull);
    expect(PyWorkerClient.activePort, 57593);
    expect(spawnCalls, hasLength(1));
    expect(spawnCalls.single.args,
        ['${tmp.path}/bin/py_worker_server.py', '--port', '57593']);
  });

  test('全段占用：ensureStarted 返回端口段占用文案，不 spawn', () async {
    final tmp = stubPluginDir();
    PyWorkerClient.locateFn = () async => fakeRuntime(tmp);
    PyWorkerClient.gateFn = () => null;
    PyWorkerClient.probePingFn = (_) async => null;
    PyWorkerClient.canBindFn = (_) async => false; // 全段 bind 失败

    final err = await PyWorkerClient.ensureStarted();
    expect(err, contains('57591~57610 端口段均被占用'));
    expect(PyWorkerClient.isRunning, isFalse);
  });

  test('ensureStarted：未装 python-win 返回引导文案（不 spawn）', () async {
    PyWorkerClient.locateFn = () async => null;
    PyWorkerClient.gateFn = () => null;
    final err = await PyWorkerClient.ensureStarted();
    expect(err, contains('未安装 Python 运行时插件（python-win）'));
  });

  test('callRaw 连接失败 → 重启链 → 门检查失败文案透传为 PyPluginException', () async {
    // 起桩后立刻关：得到一个确定「连接拒绝」的死端口
    final dead = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final deadPort = dead.port;
    await dead.close();
    PyWorkerClient.debugInject(port: deadPort, running: true);
    PyWorkerClient.gateFn = () => null;
    var locateCalls = 0;
    PyWorkerClient.locateFn = () async {
      locateCalls++;
      return null; // restart 后 locate 失败 → 门文案
    };

    await expectLater(
      PyWorkerClient.callRaw('call', {'key': 'k', 'method': 'home', 'env': '', 'args': '[]'}),
      throwsA(isA<PyPluginException>().having(
          (e) => e.message, 'message', contains('未安装 Python 运行时插件'))),
    );
    expect(locateCalls, 1, reason: '连接失败必须触发一次重启链（locate 被重查）');
    expect(PyWorkerClient.activePort, isNull, reason: 'restart 后状态复位');
  });

  test('收养/选口顺序：先全段收养扫描后选口 spawn（残留 worker 在段内后段时不得双开）', () async {
    final tmp = stubPluginDir();
    PyWorkerClient.locateFn = () async => fakeRuntime(tmp);
    PyWorkerClient.gateFn = () => null;
    PyWorkerClient.canBindFn = (_) async => true; // 前段全部「空闲」
    // 残留 worker 在段内后段 57608——若先 spawn 会双开
    PyWorkerClient.probePingFn = fakeProbe(57608);

    final err = await PyWorkerClient.ensureStarted();
    expect(err, isNull);
    expect(PyWorkerClient.activePort, 57608);
    expect(spawnCalls, isEmpty);
  });

  test('收养态 restart：无进程句柄时按端口杀残留 worker（python-win 覆盖安装前置）',
      () async {
    var killedPort = -1;
    PyWorkerClient.killPortOwnerFn = (p) async => killedPort = p;
    // 收养态 = _running 且无句柄（app 重启后 ping 收养的残留 worker）
    PyWorkerClient.debugInject(port: 57595, running: true);

    await PyWorkerClient.restart();

    expect(killedPort, 57595, reason: '收养态必须按端口杀进程，否则 bin/ 锁不解除');
    expect(PyWorkerClient.activePort, isNull);
    expect(PyWorkerClient.isRunning, isFalse);
  });

  test('restart 停止态 no-op：不误杀端口进程', () async {
    var killed = false;
    PyWorkerClient.killPortOwnerFn = (_) async => killed = true;
    // 未启动（_running=false 且无端口）→ 什么都不杀
    await PyWorkerClient.restart();
    expect(killed, isFalse);
  });

  test('收养版本检查：引擎指纹不匹配的旧 worker 不收养（换口起新）', () async {
    // 包内有 manager.py（指纹可计算）+ 段头残留旧指纹 worker → 不可收养：
    // 插件升级后旧 worker 残留若被收养，新引擎修复不生效（1.1.5 slot 实测）
    final tmp = stubPluginDir();
    final mgr = File('${tmp.path}/bin/engine/manager.py')
      ..createSync(recursive: true)
      ..writeAsStringSync('# new engine');
    final expectedMd5 = md5.convert(mgr.readAsBytesSync()).toString();
    PyWorkerClient.locateFn = () async => fakeRuntime(tmp);
    PyWorkerClient.gateFn = () => null;
    // 旧 worker 占着 57591：收养扫描 ping 得到但不匹配（不收养），bind
    // 试探也失败（端口被占）→ 段内递补 57592 起新
    PyWorkerClient.canBindFn = (p) async => p != 57591;
    var spawned = false;
    PyWorkerClient.probePingFn = (p) async {
      if (p == 57591) {
        // 段头残留的旧引擎 worker（指纹不匹配）
        return fakeProbe(57591, engineMd5: 'old-engine-md5')(p);
      }
      if (p == 57592 && spawned) {
        // 新 worker（同包引擎）就位应答
        return fakeProbe(57592, engineMd5: expectedMd5)(p);
      }
      return null;
    };
    PyWorkerClient.spawnFn = (exe, args, workDir) async {
      spawned = true;
      spawnCalls.add((exe: exe, args: List.of(args), workDir: workDir));
      return _FakeProcess();
    };

    final err = await PyWorkerClient.ensureStarted();
    expect(err, isNull);
    expect(PyWorkerClient.activePort, isNot(57591),
        reason: '旧引擎 worker 不得被收养');
    expect(spawnCalls, hasLength(1), reason: '应换口 spawn 新引擎 worker');
    expect(PyWorkerClient.activePort, 57592,
        reason: '旧口被视为占用，段内递补下一口');
  });

  test('收养版本检查：指纹匹配才收养（包内与 worker 同引擎）', () async {
    final tmp = stubPluginDir();
    final mgr = File('${tmp.path}/bin/engine/manager.py')
      ..createSync(recursive: true);
    final bytes = mgr.readAsBytesSync();
    final expectedMd5 = md5.convert(bytes).toString();
    PyWorkerClient.locateFn = () async => fakeRuntime(tmp);
    PyWorkerClient.gateFn = () => null;
    PyWorkerClient.canBindFn = (_) async => true;
    PyWorkerClient.probePingFn = fakeProbe(57597, engineMd5: expectedMd5);

    final err = await PyWorkerClient.ensureStarted();
    expect(err, isNull);
    expect(PyWorkerClient.activePort, 57597, reason: '指纹匹配的残留 worker 收养');
    expect(spawnCalls, isEmpty);
  });
}

/// 假进程：仅实现 spawn 后探活链需要的成员（stdout/stderr 空流、exitCode
/// 广播、kill 生效），其余 noSuchMethod 兜底
class _FakeProcess implements Process {
  final _exit = StreamController<int>.broadcast();

  @override
  Future<int> get exitCode => _exit.stream.first;
  @override
  Stream<List<int>> get stdout => const Stream.empty();
  @override
  Stream<List<int>> get stderr => const Stream.empty();
  @override
  int get pid => 424242;
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    _exit.add(0);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
