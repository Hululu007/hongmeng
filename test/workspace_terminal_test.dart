import 'dart:convert' show jsonDecode;

import 'package:ds_player/services/workspace/playground_runtime.dart';
import 'package:flutter_test/flutter_test.dart';

/// 终端（控制台「终端」tab）纯核心：命令解析 / 引号切分 / qjs-py argv 包装
void main() {
  group('parseTerminalCommand', () {
    test('三语言别名 + 参数透传', () {
      final a = parseTerminalCommand('python py/hello.py --help');
      expect(a.error, isNull);
      expect(a.builtin, isNull);
      expect(a.cmd!.lang, 'py');
      expect(a.cmd!.fileRel, 'py/hello.py');
      expect(a.cmd!.args, ['--help']);

      expect(parseTerminalCommand('py py/x.py').cmd!.lang, 'py');
      expect(parseTerminalCommand('node js/x.js a b').cmd!.lang, 'js');
      expect(parseTerminalCommand('js js/x.js').cmd!.lang, 'js');
      expect(parseTerminalCommand('php php/x.php -v').cmd!.lang, 'php');
    });

    test('内建 help / clear；空输入全空', () {
      expect(parseTerminalCommand('help').builtin, 'help');
      expect(parseTerminalCommand('CLEAR').builtin, 'clear');
      final empty = parseTerminalCommand('   ');
      expect(empty.cmd, isNull);
      expect(empty.builtin, isNull);
      expect(empty.error, isNull);
    });

    test('未知命令回落 shell（方案 A）；脚本形态错误仍报错', () {
      final a = parseTerminalCommand('ls -la');
      expect(a.shell, 'ls -la');
      expect(a.cmd, isNull);
      expect(a.builtin, isNull);
      expect(a.error, isNull);

      expect(parseTerminalCommand('cat py/hello.py').shell, 'cat py/hello.py');
      expect(parseTerminalCommand('echo hi > t.txt').shell, 'echo hi > t.txt');
      // sh 本身也是未知别名 → 整条回落（天然支持跑 .sh）
      expect(parseTerminalCommand('sh x.sh a b').shell, 'sh x.sh a b');

      // cd 内建标记
      expect(parseTerminalCommand('cd php').builtin, 'cd');

      // 像脚本但不对的输入不回落，仍给可读错误
      expect(parseTerminalCommand('python').error, contains('缺少文件'));
      expect(parseTerminalCommand('python js/hello.js').error, contains('不符'));
    });

    test('resolveCdTarget：相对/上跳/绝对/越根', () {
      expect(resolveCdTarget('', 'php'), 'php');
      expect(resolveCdTarget('php', 'lib'), 'php/lib');
      expect(resolveCdTarget('php/lib', '..'), 'php');
      expect(resolveCdTarget('php', '..'), '');
      expect(resolveCdTarget('php/lib', '../..'), '');
      expect(resolveCdTarget('php', '../js'), 'js');
      expect(resolveCdTarget('', '..'), isNull); // 根不能再上跳
      expect(resolveCdTarget('php', '../../..'), isNull);
      expect(resolveCdTarget('php/lib', '/js'), 'js'); // 绝对参数从根算
      expect(resolveCdTarget('php', '.'), 'php'); // 原地（纯函数语义；
      // 「cd 无参回根」的 shell 惯例由 controller 层短路处理，不走这里）
    });

    test('带引号参数完整透传', () {
      final r = parseTerminalCommand('python py/t.py "hello world" -x 2');
      expect(r.cmd!.args, ['hello world', '-x', '2']);
    });
  });

  group('splitQuotedTokens', () {
    test('引号内空白保留、剥引号', () {
      expect(splitQuotedTokens('a "b c" d'), ['a', 'b c', 'd']);
      expect(splitQuotedTokens("x 'y z'"), ['x', 'y z']);
      expect(splitQuotedTokens('a  \t b'), ['a', 'b']);
    });

    test('空引号产出空参数；未闭合引号宽容收尾', () {
      expect(splitQuotedTokens('a "" b'), ['a', '', 'b']);
      expect(splitQuotedTokens('a "bc'), ['a', 'bc']);
      expect(splitQuotedTokens(''), isEmpty);
    });
  });

  group('argv 注入包装', () {
    test('qjs 前缀：process.argv node 形态 + scriptArgs 纯参数', () {
      final s = PlaygroundRuntime.qjsArgvPrelude('/ws/py/hello.py', ['--help']);
      expect(s, contains("globalThis.process = globalThis.process ||"));
      expect(s, contains('globalThis.scriptArgs = ["--help"];'));
      // argv JSON 可解且首两位 = 解释器 + 脚本路径
      final argv =
          jsonDecode(RegExp(r'argv: (\[.*?\])').firstMatch(s)!.group(1)!)
              as List;
      expect(argv[0], 'qjs');
      expect(argv[1], '/ws/py/hello.py');
      expect(argv[2], '--help');
    });

    test('qjs 前缀：空参数也恒注入（两入口行为一致）', () {
      final s = PlaygroundRuntime.qjsArgvPrelude('/ws/js/x.js', const []);
      expect(s, contains('scriptArgs = [];'));
    });

    test('py 包装：sys.argv + __main__ 语义 exec + globals() 透传', () {
      final s = PlaygroundRuntime.pyArgvWrapper('/ws/py/h.py', ['-n', '3']);
      expect(s, contains("import sys as __ds_sys"));
      expect(s, contains('__ds_sys.argv = ["/ws/py/h.py","-n","3"]'));
      expect(s, contains('open("/ws/py/h.py", encoding="utf-8").read()'));
      expect(s, contains('compile(__ds_src, "/ws/py/h.py", "exec")'));
      expect(s, contains('globals())')); // _result 落回 exec_code 的 globs
      expect(s, endsWith('del __ds_sys, __ds_src\n'));
    });

    test('py 包装：路径/参数含引号反斜杠时 jsonEncode 转义安全', () {
      final s = PlaygroundRuntime.pyArgvWrapper(r'/ws/a"b\c.py', [r'x\"y']);
      final lines = s.split('\n');
      // argv 行 = JSON 数组文本（合法 Python list 字面量），JSON 往返还原
      final argvLine = lines.firstWhere((l) => l.startsWith('__ds_sys.argv'));
      expect(jsonDecode(argvLine.substring('__ds_sys.argv = '.length)),
          ['/ws/a"b\\c.py', 'x\\"y']);
      // open 行内嵌路径字面量同样 JSON 往返一致
      final openLine = lines.firstWhere((l) => l.startsWith('__ds_src = open('));
      expect(
        jsonDecode(openLine
            .substring('__ds_src = open('.length)
            .split(',')
            .first),
        r'/ws/a"b\c.py',
      );
    });
  });
}
