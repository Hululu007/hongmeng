import 'package:ds_player/services/binary_plugin/system_runtime_probe.dart';
import 'package:flutter_test/flutter_test.dart';

/// 系统运行时探测单测（PC-PLUGIN-DESIGN §4.5）：WindowsApps 存根排除
/// 纯函数 + 探测器会话缓存/快照结构。真实 PATH 扫描依赖宿主环境不断言
/// 具体命中，只验结构与幂等。
void main() {
  group('isWindowsAppsDir（§4.5 存根排除）', () {
    test('Microsoft Store 别名目录命中（大小写/分隔符不敏感）', () {
      expect(
        SystemRuntimeProbe.isWindowsAppsDir(
            r'C:\Users\x\AppData\Local\Microsoft\WindowsApps'),
        isTrue,
      );
      expect(
        SystemRuntimeProbe.isWindowsAppsDir(
            'c:/users/x/appdata/local/microsoft/windowsapps'),
        isTrue,
      );
    });

    test('普通 PATH 目录不误伤', () {
      expect(SystemRuntimeProbe.isWindowsAppsDir(r'C:\Python312'), isFalse);
      expect(SystemRuntimeProbe.isWindowsAppsDir(r'C:\Windows\System32'),
          isFalse);
      // 同名字符串出现在别的段（如目录名尾巴）不算
      expect(SystemRuntimeProbe.isWindowsAppsDir(r'C:\tools\mywindowsapps'),
          isFalse);
    });
  });

  group('probe 会话缓存与快照', () {
    test('probeAll 键集完整；同 id 二次探测走缓存（幂等）', () {
      final a = SystemRuntimeProbe.probeAll(['nodejs', 'php', 'python']);
      expect(a.keys, hasLength(3));
      final b = SystemRuntimeProbe.probeAll(['nodejs', 'php', 'python']);
      expect(b, a, reason: '会话缓存：同 id 重复探测结果一致');
    });
  });
}
