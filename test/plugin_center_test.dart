import 'dart:io';

import 'package:archive/archive.dart';
import 'package:ds_player/services/plugin_center.dart';
import 'package:flutter_test/flutter_test.dart';

/// PluginCenter 导入防呆单测（2026-09-09）：插件元数据（plugin.json
/// installMode）与 Python 运行时特征双重拦截。
void main() {
  group('PluginMeta.parse', () {
    test('apk 模式解析', () {
      final m = PluginMeta.parse(
          '{"name":"DsPlayer Python 引擎","version":"1.0.0","kind":"python-engine","installMode":"apk"}');
      expect(m.installMode, 'apk');
      expect(m.name, 'DsPlayer Python 引擎');
      expect(m.version, '1.0.0');
      expect(m.kind, 'python-engine');
    });

    test('无元数据/坏 json 容错为默认 import', () {
      expect(PluginMeta.parse(null).installMode, 'import');
      expect(PluginMeta.parse('').installMode, 'import');
      expect(PluginMeta.parse('{bad json').installMode, 'import');
      expect(PluginMeta.parse('{"version":"1.2.5"}').installMode, 'import');
    });
  });

  group('installFromFile 防呆', () {
    late Directory tmp;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('plugin_center_test');
    });

    tearDown(() {
      tmp.deleteSync(recursive: true);
    });

    Archive buildApk(Map<String, List<int>> entries) {
      final archive = Archive();
      entries.forEach((path, content) {
        final bytes = List<int>.from(content);
        final f = ArchiveFile(path, bytes.length, bytes);
        archive.addFile(f);
      });
      return archive;
    }

    void writeApk(Archive archive, String name) {
      final encoded = ZipEncoder().encode(archive);
      File('${tmp.path}/$name').writeAsBytesSync(encoded);
    }

    const pyMeta =
        '{"name":"DsPlayer Python 引擎","version":"1.0.0","installMode":"apk"}';

    test('元数据标记 apk → 拒绝导入', () {
      writeApk(buildApk({
        'assets/plugin.json': pyMeta.codeUnits,
        'lib/arm64-v8a/libpython3.12.so': const [1, 2, 3],
      }), 'py.apk');
      expect(
        () => PluginCenter.installFromFile('${tmp.path}/py.apk'),
        throwsA(isA<FormatException>().having(
          (e) => e.message, 'message', contains('APK 直接安装'))),
      );
    });

    test('无元数据但含 libpython so → 特征兜底拒绝', () {
      writeApk(buildApk({
        'lib/arm64-v8a/libpython3.12.so': const [1, 2, 3],
        'lib/arm64-v8a/libmpv.so': const [4, 5, 6],
      }), 'py_legacy.apk');
      expect(
        () => PluginCenter.installFromFile('${tmp.path}/py_legacy.apk'),
        throwsA(isA<FormatException>().having(
            (e) => e.message, 'message', contains('Python 运行时组件'))),
      );
    });

    test('正常 MPV 包（plugin.json import 模式）通过防呆', () {
      writeApk(buildApk({
        'assets/plugin.json':
            '{"name":"DsPlayer MPV 内核","version":"1.2.5","installMode":"import"}'
                .codeUnits,
        'lib/arm64-v8a/libmpv.so': [7, 8, 9],
      }), 'mpv.apk');
      // 通过防呆后走到 filesPluginDir（测试环境无 path_provider 插件），
      // 抛 MissingPluginException 而非 FormatException 即防呆放行
      expect(
        () => PluginCenter.installFromFile('${tmp.path}/mpv.apk'),
        throwsA(isNot(isA<FormatException>())),
      );
    });
  });

  group('compareVersions', () {
    test('逐段数字比较（含多段进位）', () {
      expect(PluginCenter.compareVersions('1.2.10', '1.2.9'), 1);
      expect(PluginCenter.compareVersions('1.2.9', '1.2.10'), -1);
      expect(PluginCenter.compareVersions('1.0.0', '1.0.0'), 0);
      expect(PluginCenter.compareVersions('2.0', '1.9.9'), 1);
      expect(PluginCenter.compareVersions('1.0', '1.0.0'), 0); // 缺段补 0
    });

    test('非数字段按 0', () {
      expect(PluginCenter.compareVersions('a.b', '0.0'), 0);
      expect(PluginCenter.compareVersions('1.x', '1.1'), -1);
    });
  });

  group('PluginMeta.abis 与 soEntryOf（MARKET-ABI-ADAPT-DESIGN §五）', () {
    test('abis 解析：显式数组 / 缺省空（旧包不校验）/ 非数组空', () {
      expect(
          PluginMeta.parse('{"name":"q","abis":["armeabi-v7a"]}').abis,
          ['armeabi-v7a']);
      expect(PluginMeta.parse('{"name":"q"}').abis, isEmpty);
      expect(PluginMeta.parse('{"name":"q","abis":"x"}').abis, isEmpty);
    });

    test('soEntryOf：lib/<abi>/ 与 <abi>/ 两布局识别，非 so 布局 null', () {
      expect(PluginCenter.soEntryOf('lib/arm64-v8a/libquickjs_bridge.so'),
          ('arm64-v8a', 'libquickjs_bridge.so'));
      expect(PluginCenter.soEntryOf('armeabi-v7a/libmpv.so'),
          ('armeabi-v7a', 'libmpv.so'));
      expect(PluginCenter.soEntryOf('lib/x86_64/liba.so'), ('x86_64', 'liba.so'));
      // 非 so 布局：无目录段 / 目录段非 ABI 词表 / 非 so 文件
      expect(PluginCenter.soEntryOf('libx.so'), isNull);
      expect(PluginCenter.soEntryOf('lib/libx.so'), isNull);
      expect(PluginCenter.soEntryOf('assets/www/index.html'), isNull);
      expect(PluginCenter.soEntryOf('classes.dex'), isNull);
    });
  });
}
