import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart' as archive;
import 'package:ds_player/services/plugin_market/market_manager.dart';
import 'package:ds_player/services/plugin_market/market_model.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> _zip(Map<String, List<int>> files) {
  final a = archive.Archive();
  for (final e in files.entries) {
    a.addFile(archive.ArchiveFile(e.key, e.value.length, e.value));
  }
  return archive.ZipEncoder().encode(a);
}

void main() {
  group('MarketEntry source type', () {
    test('type=source 解析为源码包 + 应用类别', () {
      final idx = MarketIndex.parse('{"name":"m","plugins":['
          '{"id":"s","name":"S","version":"1.0.0","url":"p.zip",'
          '"type":"source","category":"app"}]}');
      final e = idx!.plugins.single;
      expect(e.isSourceApp, isTrue);
      expect(e.isAppCategory, isTrue);
      expect(e.isApk, isFalse);
    });
  });

  group('extractSourcePackage', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('srcpkg'));
    tearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    test('整包解压：顶层目录平铺落位，manifest 不落盘', () async {
      final f = File('${tmp.path}/a.zip')
        ..writeAsBytesSync(_zip({
          'source.json': utf8.encode('{"note":"install manifest only"}'),
          'dr3/源a.js': [1, 2, 3],
          'js/源b.js': [4],
          'js/_lib.dep.js': [5],
        }));
      final dest = Directory('${tmp.path}/spider');
      final n = await MarketManager.extractSourcePackage(f.path, dest);
      expect(n, 3);
      expect(File('${dest.path}/dr3/源a.js').readAsBytesSync(), [1, 2, 3]);
      expect(File('${dest.path}/js/_lib.dep.js').existsSync(), isTrue);
      expect(File('${dest.path}/source.json').existsSync(), isFalse);
    });

    test('dirs 白名单：只解压声明的顶层目录', () async {
      final f = File('${tmp.path}/b.zip')
        ..writeAsBytesSync(_zip({
          'source.json': utf8.encode('{"dirs":["js"]}'),
          'dr3/源a.js': [1],
          'js/源b.js': [4],
        }));
      final dest = Directory('${tmp.path}/spider');
      expect(await MarketManager.extractSourcePackage(f.path, dest), 1);
      expect(File('${dest.path}/js/源b.js').existsSync(), isTrue);
      expect(File('${dest.path}/dr3/源a.js').existsSync(), isFalse);
    });

    test('路径穿越防呆', () async {
      final f = File('${tmp.path}/c.zip')
        ..writeAsBytesSync(_zip({
          '../evil.txt': [1],
          'dr3/ok.js': [2],
        }));
      final dest = Directory('${tmp.path}/spider');
      expect(await MarketManager.extractSourcePackage(f.path, dest), 1);
      expect(File('${tmp.path}/evil.txt').existsSync(), isFalse);
    });

    test('覆盖式重装：同名文件以新包内容为准（更新语义）', () async {
      final dest = Directory('${tmp.path}/spider');
      final f1 = File('${tmp.path}/v1.zip')
        ..writeAsBytesSync(_zip({'dr3/源.js': utf8.encode('old')}));
      await MarketManager.extractSourcePackage(f1.path, dest);
      final f2 = File('${tmp.path}/v2.zip')
        ..writeAsBytesSync(_zip({'dr3/源.js': utf8.encode('new')}));
      await MarketManager.extractSourcePackage(f2.path, dest);
      expect(File('${dest.path}/dr3/源.js').readAsStringSync(), 'new');
    });

    test('更新不删存量：包外既有目录（php/js_dr2）与旧文件原样保留', () async {
      final dest = Directory('${tmp.path}/spider');
      // 用户存量：php 源目录、js_dr2 目录、dr2 下的旧源
      File('${dest.path}/php/mine.php')
        ..createSync(recursive: true)
        ..writeAsStringSync('old-php');
      File('${dest.path}/js_dr2/mine.js')
        ..createSync(recursive: true)
        ..writeAsStringSync('old-js');
      File('${dest.path}/dr2/legacy.js')
        ..createSync(recursive: true)
        ..writeAsStringSync('old-dr2');
      // 新版包只含 spider/dr2 与 spider/js（target=dsplayer）
      final f = File('${tmp.path}/v2.zip')
        ..writeAsBytesSync(_zip({
          'source.json': utf8.encode('{"target":"dsplayer"}'),
          'spider/dr2/新源.js': utf8.encode('new'),
          'spider/js/新源.js': utf8.encode('new'),
        }));
      await MarketManager.extractSourcePackage(f.path, dest);
      expect(File('${dest.path}/php/mine.php').readAsStringSync(), 'old-php');
      expect(File('${dest.path}/js_dr2/mine.js').readAsStringSync(), 'old-js');
      expect(File('${dest.path}/dr2/legacy.js').readAsStringSync(), 'old-dr2');
      expect(File('${dest.path}/dr2/新源.js').readAsStringSync(), 'new');
    });

    test('target=dsplayer：按包内路径落 dsplayer 树（spider + server 共存）',
        () async {
      final f = File('${tmp.path}/d.zip')
        ..writeAsBytesSync(_zip({
          'source.json': utf8.encode('{"target":"dsplayer"}'),
          'spider/dr3/源a.js': [1],
          'server/php/mysite/config.json': [2],
        }));
      // 约定：destRoot 传 …/dsplayer/spider（生产即 ${sdcard}/dsplayer/spider）
      final dest = Directory('${tmp.path}/dsplayer/spider');
      expect(await MarketManager.extractSourcePackage(f.path, dest), 2);
      expect(File('${dest.parent.path}/spider/dr3/源a.js').readAsBytesSync(),
          [1]);
      expect(File('${dest.parent.path}/server/php/mysite/config.json')
          .existsSync(), isTrue);
    });

    test('target=dsplayer + dirs 白名单按新顶层目录过滤', () async {
      final f = File('${tmp.path}/e.zip')
        ..writeAsBytesSync(_zip({
          'source.json':
              utf8.encode('{"target":"dsplayer","dirs":["spider"]}'),
          'spider/js/源b.js': [1],
          'server/php/x.json': [2],
        }));
      final dest = Directory('${tmp.path}/dsplayer/spider');
      expect(await MarketManager.extractSourcePackage(f.path, dest), 1);
      expect(File('${dest.parent.path}/spider/js/源b.js').existsSync(),
          isTrue);
      expect(
          File('${dest.parent.path}/server/php/x.json').existsSync(), isFalse);
    });

    test('target=dsplayer 下路径穿越防呆仍生效', () async {
      final f = File('${tmp.path}/g.zip')
        ..writeAsBytesSync(_zip({
          'source.json': utf8.encode('{"target":"dsplayer"}'),
          'spider/../../evil.txt': [1],
          'spider/dr3/ok.js': [2],
        }));
      final dest = Directory('${tmp.path}/dsplayer/spider');
      expect(await MarketManager.extractSourcePackage(f.path, dest), 1);
      expect(File('${tmp.path}/evil.txt').existsSync(), isFalse);
    });
  });
}
