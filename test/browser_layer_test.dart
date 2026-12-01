// 首页浏览器分层守卫（交接单 §3.2）：L0 import / Pref 单点 / WebView 单点 /
// 兄弟 widget 不互引。纯文件扫描，不依赖 Flutter binding。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

List<File> _dartFiles(Directory dir, {bool recursive = true}) => dir
    .listSync(recursive: recursive)
    .whereType<File>()
    .where((f) => f.path.endsWith('.dart'))
    .toList();

Iterable<String> _imports(File f) sync* {
  for (final line in f.readAsLinesSync()) {
    final m = RegExp(r"^import '([^']+)'").firstMatch(line.trim());
    if (m != null) yield m.group(1)!;
  }
}

void main() {
  test('L0 目录（lib/services/browser）只允许 dart:*/foundation/同级纯函数', () {
    final offenders = <String>[];
    for (final f in _dartFiles(Directory('lib/services/browser'))) {
      for (final uri in _imports(f)) {
        final allowed = uri.startsWith('dart:') ||
            uri == 'package:flutter/foundation.dart' ||
            uri.startsWith('package:ds_player/services/browser/');
        if (!allowed) {
          offenders.add('${f.path.replaceAll('\\', '/')}: $uri');
        }
      }
    }
    expect(offenders, isEmpty,
        reason: 'L0 目录出现非纯依赖（页面/服务/UI）：$offenders');
  });

  test('存储/平台边界文件位于 L0 目录之外，且 Pref.browser* 只在 gateway 读写', () {
    expect(File('lib/services/browser/browser_prefs.dart').existsSync(), isFalse);
    expect(File('lib/services/browser/browser_downloader.dart').existsSync(),
        isFalse);
    expect(File('lib/services/browser_prefs.dart').existsSync(), isTrue);
    expect(File('lib/services/browser_downloader.dart').existsSync(), isTrue);

    // widget/controller 与纯 L0 都不得直读 Pref.browser*/homeBrowser*
    final prefPattern = RegExp(r'Pref\.(browser|homeBrowser)');
    final offenders = <String>[];
    for (final root in ['lib/pages/browser', 'lib/services/browser']) {
      for (final f in _dartFiles(Directory(root))) {
        if (prefPattern.hasMatch(f.readAsStringSync())) {
          offenders.add(f.path.replaceAll('\\', '/'));
        }
      }
    }
    expect(offenders, isEmpty,
        reason: '偏好读写必须只经 lib/services/browser_prefs.dart：$offenders');
  });

  test('浏览器子系统内 InAppWebView 只在 browser_tab_host.dart 构造', () {
    final offenders = <String>[];
    for (final f in _dartFiles(Directory('lib/pages/browser'))) {
      final name = f.path.replaceAll('\\', '/');
      if (!name.endsWith('/browser_tab_host.dart') &&
          f.readAsStringSync().contains('InAppWebView(')) {
        offenders.add(name);
      }
    }
    expect(offenders, isEmpty, reason: '出现第二处 InAppWebView 构造：$offenders');
  });

  test('widgets 兄弟不互引（common/ 例外）', () {
    final root = Directory('lib/pages/browser/widgets');
    final offenders = <String>[];
    for (final f in _dartFiles(root, recursive: false)) {
      for (final uri in _imports(f)) {
        if (uri.startsWith('package:ds_player/pages/browser/widgets/') &&
            !uri.contains('/widgets/common/')) {
          offenders.add('${f.path.replaceAll('\\', '/')}: $uri');
        }
      }
    }
    expect(offenders, isEmpty, reason: '兄弟 widget 直接互引：$offenders');
  });
}
