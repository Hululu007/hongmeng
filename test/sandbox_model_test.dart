import 'package:ds_player/services/sandbox/sandbox_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// 实验室 Linux 沙盒纯模型层：argv/env 构建、镜像清单、元数据序列化
void main() {
  group('buildProotArgv', () {
    test('整串命令走 sh -lc 位置参数包裹（防注入口径）', () {
      final argv = buildProotArgv(
        exec: '/p/bin/libproot_exec.so',
        rootfs: '/data/rootfs',
        commandString: 'apk add nodejs',
      );
      expect(argv.first, '/p/bin/libproot_exec.so');
      // proot 核心参数
      expect(argv.sublist(1, 8), [
        '--root-id', '--link2symlink', '--kill-on-exit',
        '-r', '/data/rootfs', '-w', '/root',
      ]);
      // bind 三连 + env -i 清洁环境
      final i = argv.indexOf('/usr/bin/env');
      expect(argv.sublist(i - 6, i + 2),
          ['-b', '/dev', '-b', '/proc', '-b', '/sys', '/usr/bin/env', '-i']);
      // guest 默认环境
      expect(argv, contains('HOME=/root'));
      expect(argv, contains('PATH=${SandboxCatalog.guestPath}'));
      expect(argv, contains('LANG=C.UTF-8'));
      // 收尾：sh -lc 'cd && eval' + 位置参数
      final sh = argv.indexOf('/bin/sh');
      expect(argv.sublist(sh, argv.length - 3),
          ['/bin/sh', '-lc', 'cd -- "\$1" && eval "\$2"']);
      expect(argv[argv.length - 2], '/root'); // $1 = cwd
      expect(argv.last, 'apk add nodejs'); // $2 = 命令原串不拆分
    });

    test('token 命令直拼（服务模式，与服务 params 空白切分同口径）', () {
      final argv = buildProotArgv(
        exec: 'e',
        rootfs: 'r',
        commandTokens: ['node', '/srv/app.js', '--port', '5757'],
      );
      expect(argv.sublist(argv.length - 4),
          ['node', '/srv/app.js', '--port', '5757']);
      expect(argv.where((a) => a == '/bin/sh'), isEmpty);
    });

    test('extraEnv 覆盖默认且 cwd 生效', () {
      final argv = buildProotArgv(
        exec: 'e',
        rootfs: 'r',
        cwd: '/srv',
        commandTokens: ['true'],
        extraEnv: {'HOME': '/home/u', 'FOO': 'bar'},
      );
      expect(argv, contains('HOME=/home/u'));
      expect(argv, isNot(contains('HOME=/root')));
      expect(argv, contains('FOO=bar'));
      expect(argv[argv.indexOf('-w') + 1], '/srv');
      // cwd 位置参数（token 模式无位置参数，-w 已承载）
    });

    test('commandString 与 commandTokens 互斥', () {
      expect(
        () => buildProotArgv(
            exec: 'e', rootfs: 'r', commandString: 'x', commandTokens: ['y']),
        throwsA(isA<AssertionError>()),
      );
    });

    test('interactive 会话：裸 /bin/sh 收尾（无 -i 防 tty 警告）+ 无命令包裹', () {
      final argv = buildProotArgv(exec: 'e', rootfs: 'r', interactive: true);
      expect(argv.last, '/bin/sh');
      expect(argv, isNot(contains('/bin/sh -i')));
      expect(argv, isNot(contains('cd -- "\$1" && eval "\$2"')));
      // interactive 与命令互斥
      expect(
        () => buildProotArgv(
            exec: 'e', rootfs: 'r', interactive: true, commandString: 'x'),
        throwsA(isA<AssertionError>()),
      );
    });
  });

  group('buildProotEnv', () {
    test('loader/tmp/lib 路径齐备', () {
      final env = buildProotEnv(
          loader: '/p/bin/libproot_loader.so',
          tmpDir: '/s/tmp',
          libDir: '/p/bin');
      expect(env['PROOT_LOADER'], '/p/bin/libproot_loader.so');
      expect(env['PROOT_TMP_DIR'], '/s/tmp');
      expect(env['TMPDIR'], '/s/tmp');
      expect(env['LD_LIBRARY_PATH'], '/s/tmp:/p/bin');
      expect(env.length, 4);
    });
  });

  group('SandboxCatalog', () {
    test('两镜像 arm64 URL + 64 位 hex sha256', () {
      for (final img in [SandboxCatalog.alpine, SandboxCatalog.ubuntu]) {
        expect(img.url, startsWith('https://'));
        expect(RegExp(r'^[0-9a-f]{64}$').hasMatch(img.sha256), isTrue,
            reason: img.id);
      }
      expect(SandboxCatalog.alpine.url, contains('aarch64'));
      expect(SandboxCatalog.ubuntu.url, contains('arm64'));
      expect(SandboxCatalog.alpine.minFreeBytes < SandboxCatalog.ubuntu.minFreeBytes,
          isTrue);
    });

    test('byId 回退 alpine', () {
      expect(SandboxCatalog.byId(SandboxCatalog.ubuntu.id).distro, 'ubuntu');
      expect(SandboxCatalog.byId('不存在的id').distro, 'alpine');
    });

    test('ubuntu 镜像带 codename（apt 换源 suite 参数）', () {
      expect(SandboxCatalog.ubuntu.codename, 'noble');
      expect(SandboxCatalog.alpine.codename, isEmpty);
    });
  });

  group('SandboxAptMirror 软件源生成（界面可选，2026-10-17）', () {
    test('五站枚举齐全（含原生官方源通道）且 fromName 缺省回落华为云', () {
      expect(SandboxAptMirror.values.length, 5);
      expect(SandboxAptMirror.fromName('aliyun').label, '阿里云');
      expect(SandboxAptMirror.fromName('official'), SandboxAptMirror.official);
      // 2026-10-17 用户拍板默认华为（真机实证清华对 apk fetch 拒绝）
      expect(SandboxAptMirror.fromName(null), SandboxAptMirror.huawei);
      expect(SandboxAptMirror.fromName('unknown'), SandboxAptMirror.huawei);
      expect(SandboxAptMirror.values.first, SandboxAptMirror.huawei);
    });

    test('alpineRepositories：main+community 同 host；official 用 dl-cdn', () {
      final s = alpineRepositories(SandboxAptMirror.aliyun);
      expect(s.trim().split('\n').length, 2);
      expect(s, contains('https://mirrors.aliyun.com/alpine/v3.22/main'));
      expect(s, contains('https://mirrors.aliyun.com/alpine/v3.22/community'));
      expect(
          alpineRepositories(SandboxAptMirror.official),
          contains(
              'https://dl-cdn.alpinelinux.org/alpine/v3.22/main'));
    });

    test('ubuntuSources：deb822 结构 + ubuntu-ports 随站；official 走 http', () {
      final s = ubuntuSources('noble', SandboxAptMirror.tuna);
      expect(s, contains('URIs: https://mirrors.tuna.tsinghua.edu.cn/ubuntu-ports/'));
      expect(s, contains('Suites: noble noble-updates noble-backports'));
      expect(s, contains('Suites: noble-security'));
      expect(s, contains('Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg'));
      // 两段（主源 + security），均 Types: deb
      expect('Types: deb'.allMatches(s).length, 2);
      // 换站仅 host 变体
      expect(ubuntuSources('noble', SandboxAptMirror.ustc),
          contains('URIs: https://mirrors.ustc.edu.cn/ubuntu-ports/'));
      // 原生：官方 ports + http scheme
      final o = ubuntuSources('noble', SandboxAptMirror.official);
      expect(o, contains('URIs: http://ports.ubuntu.com/ubuntu-ports/'));
      expect('Types: deb'.allMatches(o).length, 2);
    });

    test('默认源华为：Alpine 与 Ubuntu 生成器均产出华为 URL（双套覆盖防漂移）', () {
      expect(
          alpineRepositories(SandboxAptMirror.huawei),
          contains(
              'https://repo.huaweicloud.com/alpine/v3.22/community'));
      expect(
          ubuntuSources('noble', SandboxAptMirror.huawei),
          contains('URIs: https://repo.huaweicloud.com/ubuntu-ports/'));
      // 下载镜像站（rootfs）对 Ubuntu 的华为 cdimage 路径锚（实测华为
      // cdimage 可下、清华为拒绝访问——默认华为对两套镜像都成立）
      final u = SandboxCatalog.ubuntu.mirrorUri(SandboxMirror.huawei);
      expect(u.host, 'repo.huaweicloud.com');
      expect(u.path, startsWith('/ubuntu-cdimage/ubuntu-base/'));
    });
  });

  group('SandboxImage.mirrorUri', () {
    test('alpine 镜像只换 host 不改 path', () {
      final u = SandboxCatalog.alpine.mirrorUri(SandboxMirror.tuna);
      expect(u.host, 'mirrors.tuna.tsinghua.edu.cn');
      expect(u.path, Uri.parse(SandboxCatalog.alpine.url).path);
      final h = SandboxCatalog.alpine.mirrorUri(SandboxMirror.huawei);
      expect(h.host, 'repo.huaweicloud.com');
      expect(SandboxCatalog.alpine.mirrorUri(SandboxMirror.official).toString(),
          SandboxCatalog.alpine.url);
    });

    test('ubuntu 镜像加 /ubuntu-cdimage 段', () {
      final u = SandboxCatalog.ubuntu.mirrorUri(SandboxMirror.tuna);
      expect(u.host, 'mirrors.tuna.tsinghua.edu.cn');
      expect(u.path, startsWith('/ubuntu-cdimage/ubuntu-base/'));
    });
  });

  group('SandboxEnvMeta', () {
    test('toJson/fromJson 往返', () {
      final m = SandboxEnvMeta(
        imageId: SandboxCatalog.alpine.id,
        distro: 'alpine',
        version: '3.22.5',
        installedAt: DateTime.utc(2026, 10, 13, 8),
      );
      final back = SandboxEnvMeta.fromJson(m.toJson());
      expect(back!.imageId, m.imageId);
      expect(back.distro, m.distro);
      expect(back.version, m.version);
      expect(back.installedAt, m.installedAt);
    });

    test('缺关键字段返回 null', () {
      expect(SandboxEnvMeta.fromJson({}), isNull);
      expect(SandboxEnvMeta.fromJson({'distro': 'alpine'}), isNull);
    });
  });

  test('isSandboxService 过滤口径', () {
    expect(isSandboxService('__plugin:proot__/bin/libproot_exec.so'), isTrue);
    expect(isSandboxService('__plugin:nodejs__/bin/node24-arm64'), isFalse);
  });

  group('parseRuntimeVersions（三件套探针输出解析）', () {
    test('三行实样输出 → 大版本映射', () {
      final m = parseRuntimeVersions([
        'PY:Python 3.12.15',
        'NODE:v20.19.1',
        'PHP:PHP 8.3.27 (cli) (built: Dec 10 2025 10:00:00)',
      ]);
      expect(m['python'], '3.12');
      expect(m['node'], '20.19');
      expect(m['php'], '8.3');
    });

    test('未装（空行/缺前缀）→ null；无关行忽略', () {
      final m = parseRuntimeVersions([
        'PY:',
        'some noise line 1.2',
        'NODE:',
        'PHP:',
      ]);
      expect(m['python'], isNull);
      expect(m['node'], isNull);
      expect(m['php'], isNull);
    });

    test('全空输出 → 全 null 骨架', () {
      final m = parseRuntimeVersions(const []);
      expect(m.keys.toSet(), {'python', 'node', 'php'});
      expect(m.values.every((v) => v == null), isTrue);
    });
  });

  group('parseSandboxLaunchCommand（服务 params 反解，编辑表单预填）', () {
    test('buildProotArgv → join → 反解往返', () {
      final argv = buildProotArgv(
        exec: '/p/bin/libproot_exec.so',
        rootfs: '/data/rootfs',
        commandTokens: ['httpd', '-f', '-p', '18080', '-h', '/root/www'],
      );
      final params = argv.sublist(1).join(' ');
      expect(parseSandboxLaunchCommand(params),
          ['httpd', '-f', '-p', '18080', '-h', '/root/www']);
    });

    test('extraEnv 扩展环境段后仍正确跳过', () {
      final argv = buildProotArgv(
        exec: 'e',
        rootfs: 'r',
        extraEnv: {'FOO': 'bar', 'MY_VAR2': 'x=1'},
        commandTokens: ['node', '/srv/app.js'],
      );
      expect(parseSandboxLaunchCommand(argv.sublist(1).join(' ')),
          ['node', '/srv/app.js']);
    });

    test('非沙盒形态 params 返回 null（手工添加服务降级空填）', () {
      expect(parseSandboxLaunchCommand('--foo bar'), isNull);
      expect(parseSandboxLaunchCommand(''), isNull);
      // env 段后无命令（interactive 会话形态）也返回 null
      final argv = buildProotArgv(exec: 'e', rootfs: 'r');
      expect(parseSandboxLaunchCommand(argv.sublist(1).join(' ')), isNull);
    });
  });
}
