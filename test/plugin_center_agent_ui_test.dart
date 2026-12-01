import 'dart:convert' show utf8;
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:ds_player/services/plugin_center.dart';
import 'package:flutter_test/flutter_test.dart';

/// agent-ui 资源型插件导入单测（docs/agent/AGENT-DESIGN.md §3.2）：
/// kind 分流（www 资源 vs so 载体）、两种载体前缀（assets/www/、www/）、
/// 元数据透传、防呆。落盘终点 filesPluginDir 依赖 path_provider 插件
/// （测试环境抛 MissingPluginException），沿用 plugin_center_test 模式：
/// 走到落盘 = 分流放行。
void main() {
  group('agent-ui kind 分流', () {
    late Directory tmp;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('plugin_agent_ui_test');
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

    const agentMeta = '{"name":"DsPlayer AI 助手界面","kind":"agent-ui",'
        '"pluginVersion":"1.0.0","installMode":"import"}';

    test('APK 直装形态（assets/www/ 前缀）→ agent 分流放行', () {
      writeApk(buildApk({
        'assets/plugin.json': utf8.encode(agentMeta),
        'assets/www/index.html': '<html></html>'.codeUnits,
        'assets/www/_next/static/chunk.js': [1, 2, 3],
      }), 'agent.apk');
      // agent-ui 无 so：分流进 www 落盘路径（无 path_provider 时抛
      // MissingPluginException 而非 FormatException = 分流放行）
      expect(
        () => PluginCenter.installFromFile('${tmp.path}/agent.apk'),
        throwsA(isNot(isA<FormatException>())),
      );
    });

    test('裸 zip 形态（www/ 前缀）→ 同样放行', () {
      writeApk(buildApk({
        'www/index.html': '<html></html>'.codeUnits,
        'www/_next/a.js': [4],
      }), 'agent.zip');
      expect(
        () => PluginCenter.installFromFile('${tmp.path}/agent.zip'),
        throwsA(isNot(isA<FormatException>())),
      );
    });

    test('kind=agent-ui 但缺 www 资源 → 拒绝', () {
      writeApk(buildApk({
        'assets/plugin.json': utf8.encode(agentMeta),
        'some/other.txt': [1],
      }), 'agent_empty.apk');
      expect(
        () => PluginCenter.installFromFile('${tmp.path}/agent_empty.apk'),
        throwsA(isA<FormatException>().having(
            (e) => e.message, 'message', contains('www 静态资源'))),
      );
    });

    test('so 载体包（非 agent-ui）不受分流影响：仍按 so 防呆路径', () {
      writeApk(buildApk({
        'assets/plugin.json':
            '{"name":"MPV","kind":"mpv-kernel","version":"1.2.5","installMode":"import"}'
                .codeUnits,
        'lib/arm64-v8a/libmpv.so': [7, 8, 9],
      }), 'mpv.apk');
      expect(
        () => PluginCenter.installFromFile('${tmp.path}/mpv.apk'),
        throwsA(isNot(isA<FormatException>())),
      );
    });

    test('agent-ui 目录条目（以 / 结尾）不参与落盘：仅文件计数', () {
      // 只有目录条目 = 有效资源为零 → 拒绝
      final metaBytes = utf8.encode(agentMeta);
      final archive = Archive()
        ..addFile(ArchiveFile('assets/www/', 0, <int>[]))
        ..addFile(ArchiveFile('assets/plugin.json', metaBytes.length, metaBytes));
      writeApk(archive, 'agent_dirs.apk');
      expect(
        () => PluginCenter.installFromFile('${tmp.path}/agent_dirs.apk'),
        throwsA(isA<FormatException>().having(
            (e) => e.message, 'message', contains('www 静态资源'))),
      );
    });

    test('路径归一：含 .. 的条目名可被解析（落盘层跳过），不抛解析错', () {
      // 落盘层对 .. 跳过的行为无法在无 path_provider 环境直达，
      // 这里验证解析层不会因怪异条目名崩溃（防 FormatException 误报）
      writeApk(buildApk({
        'assets/plugin.json': utf8.encode(agentMeta),
        'assets/www/../index.html': '<html></html>'.codeUnits,
      }), 'agent_dotdot.apk');
      expect(
        () => PluginCenter.installFromFile('${tmp.path}/agent_dotdot.apk'),
        throwsA(isNot(isA<FormatException>())),
      );
    });
  });

  group('compareVersions（agent 固化更新提示复用）', () {
    test('语义比较', () {
      expect(PluginCenter.compareVersions('1.1.0', '1.0.9'), 1);
      expect(PluginCenter.compareVersions('1.0.0', '1.0.0'), 0);
      expect(PluginCenter.compareVersions('0.9', '1.0.0'), -1);
    });
  });
}
