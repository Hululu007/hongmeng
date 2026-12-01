import 'dart:convert' show jsonEncode, utf8;
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:ds_player/services/binary_plugin/binary_plugin_manager.dart';
import 'package:ds_player/services/binary_plugin/binary_plugin_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// 二进制插件机制离线单测（docs/plugin/BINARY-PLUGIN-DESIGN.md §4 测试与验收）：
/// config 派生/合并、params 拆分、binaries 平台选择、ELF 魔数、`..` 穿越
/// 拒绝、探活连通性与退出状态机。全部 localhost/纯逻辑，无设备依赖。
void main() {
  const metaJson = '''
{
  "name": "mediaProxy",
  "version": "1.1.0",
  "title": "Go 媒体代理服务",
  "desc": "Go 媒体代理服务（leader-follower 流式分段引擎）",
  "author": "hjdhnx",
  "runtime": "binary",
  "params": "-port 57574",
  "env": {"GIN_MODE": "release"},
  "binaries": {
    "win32": "mediaProxy-win.exe",
    "linux": "mediaProxy-linux",
    "android": "mediaProxy-android"
  },
  "installMode": "import",
  "healthCheck": {"type": "http", "path": "/", "port": 57574, "timeoutMs": 3000},
  "portField": "-port"
}''';

  group('BinaryPluginInfo.parse', () {
    test('标准 binary 元数据解析', () {
      final info = BinaryPluginInfo.parse(metaJson);
      expect(info, isNotNull);
      expect(info!.name, 'mediaProxy');
      expect(info.version, '1.1.0');
      expect(info.params, '-port 57574');
      expect(info.env['GIN_MODE'], 'release');
      expect(info.hasHealthCheck, isTrue);
      expect(info.healthPort, 57574);
      expect(info.healthTimeoutMs, 3000);
      expect(info.portField, '-port');
      expect(info.displayTitle, 'Go 媒体代理服务');
    });

    test('非 binary runtime / 坏 json / 缺 name → null', () {
      expect(BinaryPluginInfo.parse('{"name":"x","runtime":"cgo"}'), isNull);
      expect(BinaryPluginInfo.parse('{bad'), isNull);
      expect(BinaryPluginInfo.parse('{"runtime":"binary"}'), isNull);
      expect(BinaryPluginInfo.parse(null), isNull);
    });

    test('native-lib 词表（PC 拆包 §三）：可解析、非 runtime 非服务语义', () {
      const raw =
          '{"name":"qjs-win","runtime":"native-lib","version":"1.0.0",'
          '"binaries":{"win32":"quickjs_bridge.dll"}}';
      final info = BinaryPluginInfo.parse(raw);
      expect(info, isNotNull);
      expect(info!.name, 'qjs-win');
      expect(info.isNativeLib, isTrue);
      // native-lib 不进服务面：非 runtime、无健康检查语义
      expect(info.isRuntime, isFalse);
      expect(info.hasHealthCheck, isFalse);
      // 平台二进制解析（纯文件名声明口径）
      expect(info.resolveBinary('win32'), 'quickjs_bridge.dll');
    });

    test('pyRuntime.pythonBin 解析（Python 3.12 运行时包形态）', () {
      final info = BinaryPluginInfo.parse(
          '{"name":"python","runtime":"binary-runtime","version":"1.0.1",'
          '"binaries":{"android":"ld-musl-aarch64.so.1"},'
          '"pyRuntime":{"pythonBin":"bin/python3.12"}}');
      expect(info, isNotNull);
      expect(info!.pyBin, 'bin/python3.12');
      // 无 pyRuntime 段（nodejs/php 等其它运行时）= 空串
      expect(
          BinaryPluginInfo.parse(
                  '{"name":"php","runtime":"binary-runtime","version":"1.0.0"}')!
              .pyBin,
          '');
    });

    test('runtime 类别解析（SERVICES-DESIGN §1.2）：binary 单服务 / binary-runtime 运行时', () {
      // 缺省 runtime 字段 = 单服务（mediaProxy 包形态）
      expect(BinaryPluginInfo.parse(metaJson)!.isRuntime, isFalse);
      // binary-runtime = 运行时插件（nodejs/php 形态，供服务页引用）
      final rt = BinaryPluginInfo.parse(
          '{"name":"nodejs","runtime":"binary-runtime","version":"1.0.0",'
          '"binaries":{"android":"node24-arm64"}}');
      expect(rt, isNotNull);
      expect(rt!.isRuntime, isTrue);
      expect(rt.resolveBinary('android'), 'node24-arm64');
    });
  });

  group('平台与二进制选择', () {
    test('platformKeyOf 映射', () {
      expect(BinaryPluginInfo.platformKeyOf('android'), 'android');
      expect(BinaryPluginInfo.platformKeyOf('windows'), 'win32');
      expect(BinaryPluginInfo.platformKeyOf('linux'), 'linux');
      expect(BinaryPluginInfo.platformKeyOf('macos'), isNull);
    });

    test('resolveBinary 平台键', () {
      final info = BinaryPluginInfo.parse(metaJson)!;
      expect(info.resolveBinary('android'), 'mediaProxy-android');
      expect(info.resolveBinary('win32'), 'mediaProxy-win.exe');
      expect(info.resolveBinary('ios'), isNull);
    });
  });

  group('splitArgs（空格拆分不经 shell）', () {
    test('常规拆分', () {
      expect(splitArgs('-port 57574'), ['-port', '57574']);
      expect(splitArgs('-a 1   -b 2'), ['-a', '1', '-b', '2']);
      expect(splitArgs('  '), isEmpty);
      expect(splitArgs(''), isEmpty);
      expect(splitArgs('-x'), ['-x']);
    });
  });

  group('魔数与穿越校验', () {
    test('ELF / PE / 随机字节', () {
      expect(isElfMagic(const [0x7F, 0x45, 0x4C, 0x46, 0x02]), isTrue);
      expect(isElfMagic(const [0x4D, 0x5A]), isFalse);
      expect(isElfMagic(const [0x7F]), isFalse);
      expect(isPeMagic(const [0x4D, 0x5A, 0x90]), isTrue);
      expect(isPeMagic(const [0x7F, 0x45]), isFalse);
      expect(magicMatches('android', const [0x7F, 0x45, 0x4C, 0x46]), isTrue);
      expect(magicMatches('win32', const [0x4D, 0x5A]), isTrue);
      expect(magicMatches('android', const [0x4D, 0x5A]), isFalse);
    });

    test('路径穿越识别', () {
      expect(hasPathTraversal('bin/mediaProxy-android'), isFalse);
      expect(hasPathTraversal('bin/../evil'), isTrue);
      expect(hasPathTraversal('..'), isTrue);
      expect(hasPathTraversal('a/../../x'), isTrue);
      expect(hasPathTraversal('bin\\..\\evil'), isTrue);
      expect(hasPathTraversal('..hidden'), isFalse);
    });
  });

  group('validatePackage（纯校验，无 IO）', () {
    // 校验目标平台 = 当前宿主（flutter test 跑在 windows → win32），
    // 二进制名与魔数按宿主平台取，用例与执行平台解耦
    final host = BinaryPluginInfo.platformKey()!;
    final isWin = host == 'win32';
    final goodBin =
        isWin ? <int>[0x4D, 0x5A, 0x90, 1] : <int>[0x7F, 0x45, 0x4C, 0x46, 2];
    final binName = isWin ? 'mediaProxy-win.exe' : 'mediaProxy-android';
    final otherBin = <int>[0x7F, 0x45, 0x4C, 0x46];
    final entries = <String, List<int>>{
      'plugin.json': utf8.encode(metaJson),
      'bin/$binName': goodBin,
      'bin/mediaProxy-linux': otherBin,
      'bin/mediaProxy-android': otherBin,
    };

    test('合法包通过（bin/ 布局）', () {
      expect(
        () => BinaryPluginManager.validatePackage(
            BinaryPluginInfo.parse(metaJson)!, entries),
        returnsNormally,
      );
    });

    test('裸布局（binaries 指包根）兼容', () {
      final bare = <String, List<int>>{
        'plugin.json': utf8.encode(metaJson),
        binName: goodBin,
      };
      expect(
        () => BinaryPluginManager.validatePackage(
            BinaryPluginInfo.parse(metaJson)!, bare),
        returnsNormally,
      );
    });

    test('assets/ 前缀（APK 形态 zip 同源）兼容', () {
      final apkLike = <String, List<int>>{
        'assets/plugin.json': utf8.encode(metaJson),
        'assets/bin/$binName': goodBin,
      };
      expect(
        () => BinaryPluginManager.validatePackage(
            BinaryPluginInfo.parse(metaJson)!, apkLike),
        returnsNormally,
      );
    });

    test('包内缺平台二进制 → FormatException', () {
      final bad = <String, List<int>>{
        'plugin.json': utf8.encode(metaJson),
        'bin/mediaProxy-linux': otherBin,
      };
      expect(
        () => BinaryPluginManager.validatePackage(
            BinaryPluginInfo.parse(metaJson)!, bad),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('二进制'))),
      );
    });

    test('魔数不匹配 → FormatException', () {
      final fake = <String, List<int>>{
        'plugin.json': utf8.encode(metaJson),
        'bin/$binName': const [1, 2, 3, 4],
      };
      expect(
        () => BinaryPluginManager.validatePackage(
            BinaryPluginInfo.parse(metaJson)!, fake),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('魔数'))),
      );
    });

    test('条目名 `..` 穿越拒绝', () {
      final evil = <String, List<int>>{
        'plugin.json': utf8.encode(metaJson),
        'bin/../evil': goodBin,
        'bin/$binName': goodBin,
      };
      expect(
        () => BinaryPluginManager.validatePackage(
            BinaryPluginInfo.parse(metaJson)!, evil),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('穿越'))),
      );
    });

    test('插件名 `..` 穿越拒绝', () {
      final evilMeta = metaJson.replaceFirst('"name": "mediaProxy"', '"name": "../evil"');
      expect(
        () => BinaryPluginManager.validatePackage(
            BinaryPluginInfo.parse(evilMeta)!, entries),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('name'))),
      );
    });
  });

  group('BinaryConfig 派生/合并', () {
    test('首次派生 = 包默认值 + autoStart false', () {
      final info = BinaryPluginInfo.parse(metaJson)!;
      final c = BinaryConfig.deriveFrom(info);
      expect(c.params, '-port 57574');
      expect(c.env, {'GIN_MODE': 'release'});
      expect(c.autoStart, isFalse);
      expect(c.desc, info.desc);
    });

    test('config.json 解析缺失字段回退包默认', () {
      final info = BinaryPluginInfo.parse(metaJson)!;
      final c = BinaryConfig.parse(
          jsonEncode({'params': '-port 58080', 'autoStart': true}),
          fallback: info);
      expect(c.params, '-port 58080');
      expect(c.autoStart, isTrue);
      expect(c.env, {'GIN_MODE': 'release'}, reason: 'env 缺省回退包默认');
      expect(c.desc, info.desc);
    });

    test('config.json env 覆盖包默认（merge 而非替换语义由使用方控制）', () {
      final info = BinaryPluginInfo.parse(metaJson)!;
      final c = BinaryConfig.parse(
          jsonEncode({'env': {'FOO': 'bar'}}), fallback: info);
      expect(c.env, {'FOO': 'bar'});
    });

    test('坏 json → 全量回退包默认', () {
      final info = BinaryPluginInfo.parse(metaJson)!;
      final c = BinaryConfig.parse('{bad', fallback: info);
      expect(c.params, info.params);
      expect(c.autoStart, isFalse);
    });

    test('toJson 往返', () {
      final info = BinaryPluginInfo.parse(metaJson)!;
      const c = BinaryConfig(
          params: '-port 1', env: {'A': 'b'}, autoStart: true, desc: 'x');
      final round = BinaryConfig.parse(jsonEncode(c.toJson()), fallback: info);
      expect(round.params, '-port 1');
      expect(round.autoStart, isTrue);
      expect(round.env, {'A': 'b'});
      expect(round.desc, 'x');
    });
  });

  group('resolvePort（portField 解析 + healthCheck 兜底）', () {
    test('params 内 portField 优先（改参生效的验收基础）', () {
      final info = BinaryPluginInfo.parse(metaJson)!;
      expect(info.resolvePort('-port 58080'), 58080);
      expect(info.resolvePort('-port 57574'), 57574);
      expect(info.resolvePort('-verbose -port 1234 -x'), 1234);
    });

    test('params 未含 portField → healthCheck.port 兜底', () {
      final info = BinaryPluginInfo.parse(metaJson)!;
      expect(info.resolvePort('-verbose'), 57574);
    });

    test('未声明 portField/healthCheck → null', () {
      final info = BinaryPluginInfo.parse(
          '{"name":"x","runtime":"binary","params":"-v"}')!;
      expect(info.resolvePort('-v'), isNull);
    });
  });

  group('探活（localhost 真实连通）', () {
    test('http：有响应即健康（状态码不限）', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final port = server.port;
      server.listen((req) async {
        req.response.statusCode = 404;
        await req.response.close();
      });
      addTearDown(server.close);
      expect(
        await BinaryPluginManager.probeHealth(
            type: 'http', path: '/', port: port),
        isTrue,
        reason: '404 也证明服务在（连通性判定，非状态码判定）',
      );
    });

    test('http：无人监听 → false', () async {
      expect(
        await BinaryPluginManager.probeHealth(
            type: 'http', path: '/', port: 1, timeoutMs: 400),
        isFalse,
      );
    });

    test('tcp：连通即健康', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      expect(
        await BinaryPluginManager.probeHealth(
            type: 'tcp', path: '/', port: server.port),
        isTrue,
      );
      expect(
        await BinaryPluginManager.probeHealth(
            type: 'tcp', path: '/', port: 1, timeoutMs: 400),
        isFalse,
      );
    });

    test('port 非法 → false', () async {
      expect(
        await BinaryPluginManager.probeHealth(type: 'http', path: '/', port: 0),
        isFalse,
      );
    });
  });

  group('退出状态机', () {
    // 退出码 → 状态的判定内联在 exitCode 回调；此处覆盖纯判定口径：
    // 手动停止 / 优雅退出(0) → stopped；异常退出(≠0) → crashed
    BinaryPluginStatus next(bool manualStop, int code) =>
        (manualStop || code == 0)
            ? BinaryPluginStatus.stopped
            : BinaryPluginStatus.crashed;

    test('手动停止任意退出码 → stopped', () {
      expect(next(true, 0), BinaryPluginStatus.stopped);
      expect(next(true, 137), BinaryPluginStatus.stopped);
    });

    test('退出码 0 → stopped；非 0 → crashed', () {
      expect(next(false, 0), BinaryPluginStatus.stopped);
      expect(next(false, 1), BinaryPluginStatus.crashed);
      expect(next(false, 137), BinaryPluginStatus.crashed);
    });
  });

  group('整合包内置插件包提取（extractPluginZipsFromBundle）', () {
    test('从合成 bundle APK 提取 assets/plugins/*.zip', () {
      // 内层：标准 binary 插件包（宿主平台二进制）
      final host = BinaryPluginInfo.platformKey()!;
      final isWin = host == 'win32';
      final binName = isWin ? 'mediaProxy-win.exe' : 'mediaProxy-android';
      final goodBin =
          isWin ? <int>[0x4D, 0x5A, 0x90, 1] : <int>[0x7F, 0x45, 0x4C, 0x46, 2];
      final inner = Archive()
        ..addFile(ArchiveFile('plugin.json', utf8.encode(metaJson).length,
            utf8.encode(metaJson)))
        ..addFile(ArchiveFile(
            'bin/$binName', goodBin.length, goodBin));
      final innerBytes = ZipEncoder().encode(inner);

      // 外层：模拟 bundle APK（APK 即 zip），混入无关条目
      final outer = Archive()
        ..addFile(ArchiveFile('AndroidManifest.xml', 10, List.filled(10, 0)))
        ..addFile(ArchiveFile('assets/plugins/mpv.apk', 4, const [1, 2, 3, 4]))
        ..addFile(ArchiveFile(
            'assets/plugins/mediaProxy-binary.zip',
            innerBytes.length,
            innerBytes))
        ..addFile(ArchiveFile('classes.dex', 3, const [9, 9, 9]));
      final outerBytes = ZipEncoder().encode(outer);

      final zips = BinaryPluginManager.extractPluginZipsFromBundle(outerBytes);
      expect(zips.keys, ['mediaProxy-binary.zip']);
      // 提取产物是合法的 binary 插件包（能解出 plugin.json 且通过校验）
      final innerArchive = ZipDecoder().decodeBytes(zips['mediaProxy-binary.zip']!);
      final metaEntry =
          innerArchive.firstWhere((f) => f.name == 'plugin.json');
      final info = BinaryPluginInfo.parse(utf8.decode(metaEntry.content as List<int>));
      expect(info, isNotNull);
      expect(
        () => BinaryPluginManager.validatePackage(
            info!, {for (final f in innerArchive) f.name: f.content as List<int>}),
        returnsNormally,
      );
    });

    test('旧版整合包（无 zip）→ 空表；坏字节优雅降级不崩溃', () {
      final outer = Archive()
        ..addFile(ArchiveFile('assets/plugins/mpv.apk', 4, const [1, 2, 3, 4]));
      expect(
        BinaryPluginManager.extractPluginZipsFromBundle(
            ZipEncoder().encode(outer)),
        isEmpty,
      );
      // archive decoder 对截断/垃圾字节可能容错解出空表、也可能抛
      // FormatException——两者对调用方都是可接受的降级（toast 提示）
      try {
        final r = BinaryPluginManager.extractPluginZipsFromBundle(const [0, 1, 2]);
        expect(r, isEmpty);
      } on FormatException {
        // 可接受
      }
    });
  });
}
