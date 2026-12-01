import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart' as archive;
import 'package:ds_player/services/plugin_center.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> _zip(Map<String, List<int>> files) {
  final a = archive.Archive();
  for (final e in files.entries) {
    a.addFile(archive.ArchiveFile(e.key, e.value.length, e.value));
  }
  return archive.ZipEncoder().encode(a);
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('inspect'));
  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Future<PluginImportInspect?> inspect(Map<String, List<int>> files) {
    final f = File('${tmp.path}/p.zip')..writeAsBytesSync(_zip(files));
    return PluginCenter.inspectImport(f.path);
  }

  Future<PluginImportInspect?> inspectRaw(List<int> bytes, String ext) {
    final f = File('${tmp.path}/p.$ext')..writeAsBytesSync(bytes);
    return PluginCenter.inspectImport(f.path);
  }

  test('binary 包：runtime=binary-runtime → kind=binary，版本取 pluginVersion',
      () async {
    final r = await inspect({
      'plugin.json': utf8.encode(
          '{"name":"nodejs","pluginVersion":"1.2.3","runtime":"binary-runtime"}'),
      'bin/node24-arm64': [1],
    });
    expect(r!.kind, PluginImportKind.binary);
    expect(r.meta.name, 'nodejs');
    expect(r.meta.version, '1.2.3');
  });

  test('so 包：quickjs 特征路由 qjs 目录；mpv 包无命中走默认（soTarget null）',
      () async {
    final qjs = await inspect({
      'plugin.json': utf8.encode('{"name":"qjs","pluginVersion":"1.0.2"}'),
      'arm64-v8a/libquickjs.so': [1],
    });
    expect(qjs!.kind, PluginImportKind.soPack);
    expect(qjs.soTarget, 'qjs');
    final mpv = await inspect({
      'plugin.json': utf8.encode('{"name":"mpv","pluginVersion":"1.0.2"}'),
      'lib/arm64-v8a/libmpv.so': [1],
    });
    expect(mpv!.kind, PluginImportKind.soPack);
    expect(mpv.soTarget, isNull);
  });

  test('agent-ui 包：www 资源 + kind 声明两条路都识别', () async {
    final declared = await inspect({
      'plugin.json': utf8.encode('{"name":"agent","kind":"agent-ui"}'),
      'www/index.html': [1],
    });
    expect(declared!.kind, PluginImportKind.agentUi);
    final bare = await inspect({'www/assets/app.js': [1]});
    expect(bare!.kind, PluginImportKind.agentUi); // 无 meta 的 www 裸包按结构识别
  });

  test('源码包：根部 source.json 或顶层目录全属本地源集合都识别', () async {
    final withManifest = await inspect({
      'source.json': utf8.encode('{"dirs":["dr3"]}'),
      'dr3/源a.js': [1],
      'readme.txt': [2],
    });
    expect(withManifest!.kind, PluginImportKind.sourcePack);
    final bare = await inspect({
      'dr2/百忙无果.js': [1],
      'js/央视频cat.js': [2],
    });
    expect(bare!.kind, PluginImportKind.sourcePack);
    expect(bare.meta.name, isEmpty);
  });

  test('服务包：根部 server.json 优先识别（即使顶层目录也像源码集合）', () async {
    final r = await inspect({
      'server.json':
          utf8.encode('{"workDir":"lx","entry":"index.js","port":9527}'),
      'lx/index.js': [1],
    });
    expect(r!.kind, PluginImportKind.serverPack);
  });

  test('直播源包：裸 JSON 含 lives 数组即识别（.json 不走 zip 解析）', () async {
    final r = await inspectRaw(
        utf8.encode('{"lives":[{"name":"CCTV1","url":"http://x"}]}'), 'json');
    expect(r!.kind, PluginImportKind.livePack);
    // 普通 JSON（无 lives）不是插件包
    expect(await inspectRaw(utf8.encode('{"a":1}'), 'json'), isNull);
  });

  test('APK 直装型：installMode=apk 与裸 libpython 特征都识别', () async {
    final declared = await inspect({
      'plugin.json':
          utf8.encode('{"name":"py","installMode":"apk","version":"1.0.9"}'),
      'lib/arm64-v8a/libpython312.so': [1],
    });
    expect(declared!.kind, PluginImportKind.apkOnly);
    final bare = await inspect({'lib/arm64-v8a/libpython3.12.so': [1]});
    expect(bare!.kind, PluginImportKind.apkOnly);
  });

  test('整合包（assets/plugins/*.apk 内嵌特征）识别为 bundlePack', () async {
    final r = await inspect({
      'assets/plugins/mpv-1.0.2.apk': [1],
      'assets/plugins/qjs-1.0.2.apk': [2],
      'lib/arm64-v8a/libflutter.so': [3],
    });
    expect(r!.kind, PluginImportKind.bundlePack);
  });

  test('PC 端 dll 组件包（PC-PLUGIN-DESIGN §4.1-4）：三种布局都识别 soPack '
      '且 windowsDll 置位；非 quickjs 名与非 dll 桌面包不误识别', () async {
    // zip 根裸名 / win32/ / x86_64/ 三种布局
    for (final layout in [
      'quickjs_bridge.dll',
      'win32/quickjs_bridge.dll',
      'x86_64/quickjs_bridge.dll',
    ]) {
      final r = await inspect({layout: [1]});
      expect(r!.kind, PluginImportKind.soPack, reason: layout);
      expect(r.windowsDll, isTrue, reason: layout);
      expect(r.soTarget, 'qjs', reason: layout);
    }
    // 非 quickjs 命名的 dll 不识别（防呆：FFI 按此硬编码名加载）
    final other = await inspect({'win32/evil.dll': [1]});
    expect(other, isNull);
    // 非 dll 目录下的 quickjs dll（如 assets/）不识别
    final misplaced = await inspect({'assets/quickjs_bridge.dll': [1]});
    expect(misplaced, isNull);
  });

  test('非 zip 包返回 null（错误统一由 installFromFile 出口抛）', () async {
    expect(await inspectRaw([1, 2, 3], 'zip'), isNull);
  });
}
