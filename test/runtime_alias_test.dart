import 'package:ds_player/services/binary_plugin/binary_plugin_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// 运行时双形态别名与 binaries 归一单测（2026-10-10 win 包实锤修复）：
/// PC win 包市场实体名带 -win 后缀（nodejs-win），binaries.win32 声明值是
/// 包根相对名（bin/node.exe）——消费端统一按 bin/ 相对名 + 角色互认工作。
void main() {
  group('matchesRuntimeRole（win 包实体名双形态互认）', () {
    test('无后缀角色与 -win 实体互认', () {
      expect(BinaryPluginInfo.matchesRuntimeRole('nodejs', 'nodejs'), isTrue);
      expect(
          BinaryPluginInfo.matchesRuntimeRole('nodejs-win', 'nodejs'), isTrue);
      expect(BinaryPluginInfo.matchesRuntimeRole('php-win', 'php'), isTrue);
      expect(
          BinaryPluginInfo.matchesRuntimeRole('python-win', 'python'), isTrue);
    });

    test('不同角色与无关名不误匹配', () {
      expect(BinaryPluginInfo.matchesRuntimeRole('php', 'nodejs'), isFalse);
      expect(BinaryPluginInfo.matchesRuntimeRole('nodejs', 'php'), isFalse);
      expect(BinaryPluginInfo.matchesRuntimeRole('mediaProxy', 'nodejs'),
          isFalse);
      // 反向（role 带 -win）不在词表内：角色恒为无后缀形态
      expect(BinaryPluginInfo.matchesRuntimeRole('nodejs', 'nodejs-win'),
          isFalse);
    });
  });

  group('resolveBinary 归一（bin/ 前缀两种布局统一）', () {
    test('win 包包根相对名剥 bin/ 前缀；Android bin/ 相对名原样', () {
      const win = BinaryPluginInfo(
        name: 'nodejs-win',
        binaries: {'win32': 'bin/node.exe'},
      );
      expect(win.resolveBinary('win32'), 'node.exe');
      const android = BinaryPluginInfo(
        name: 'nodejs',
        binaries: {'android': 'node24-arm64'},
      );
      expect(android.resolveBinary('android'), 'node24-arm64');
    });

    test('反斜杠归一 + bin/ 之外的目录前缀不剥', () {
      const info = BinaryPluginInfo(
        name: 'x',
        binaries: {'win32': r'bin\sub\tool.exe', 'android': 'libs/php/php'},
      );
      expect(info.resolveBinary('win32'), 'sub/tool.exe');
      expect(info.resolveBinary('android'), 'libs/php/php');
    });

    test('resolveBinaryForCurrentPlatform 平台优先 + 归一后无 bin/ 前缀', () {
      const dual = BinaryPluginInfo(
        name: 'dual',
        binaries: {'android': 'node24-arm64', 'win32': 'bin/node.exe'},
      );
      final rel = dual.resolveBinaryForCurrentPlatform();
      expect(rel, isNotNull);
      expect(rel?.startsWith('bin/'), isFalse,
          reason: '归一后恒为 bin/ 相对名');
    });

    test('fallback 分支同口径剥 bin/ 前缀（无当前平台键时也不拼 bin/bin）',
        () {
      // 当前平台键缺失（仅声明无关平台）→ 回落首项，剥前缀与主路径一致
      const linuxOnly = BinaryPluginInfo(
        name: 'x',
        binaries: {'linux': 'bin/tool'},
      );
      expect(linuxOnly.resolveBinaryForCurrentPlatform(), 'tool');
      // 无 bin/ 前缀的裸名回落原样
      const bare = BinaryPluginInfo(
        name: 'y',
        binaries: {'linux': 'tool2'},
      );
      expect(bare.resolveBinaryForCurrentPlatform(), 'tool2');
    });
  });
}
