/// 变身包外部清单导入契约（DS 内核对齐第五段，清单 K1 收尾）：
/// - 登记册真逻辑：解码（对象/数组/坏文本）、全量校验（六段＋
///   核心名称必填＋内核协议种凭据门）、id 撞内置整批拒、批内
///   重复整批拒、任一坏整批零副作用、同 id 覆盖更新、读账
///   坏条目跳过、摘除；
/// - 接线源码锚：装配层 knownPacks 可增长＋导入/删除 API、
///   init 读账在恢复账本之前、实验室页导入入口与动作 id。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/transform/transform_kv.dart';
import 'package:ds_player/services/transform/transform_pack.dart';
import 'package:ds_player/services/transform/transform_pack_registry.dart';

String read(String path) => File(path).readAsStringSync();

const validPackJson =
    '{'
    '"id":"mypack","name":"我的包","version":"1.0.0",'
    '"kernel":{"protocol":"ds_native","bridgeApi":1},'
    '"ui":{"homeLayoutKey":"builtin","themeKey":"builtin"},'
    '"market":{"indexUrl":"https://example.com/index.json","section":"ds"},'
    '"settings":{"namespace":"mypack"},'
    '"icon":{"aliasSuffix":"IconPackAlias","launcherLabel":"我的包"}'
    '}';

const validFrbPackJson =
    '{'
    '"id":"frbpack","name":"FRB 包","version":"2.0.0",'
    '"kernel":{"protocol":"frb","library":"libfqapi_core.so","frbContentHash":42},'
    '"ui":{"homeLayoutKey":"builtin","themeKey":"builtin"},'
    '"market":{"indexUrl":"https://example.com/index.json","section":"hongmeng"},'
    '"settings":{"namespace":"frbpack"},'
    '"icon":{"aliasSuffix":"IconPackAlias","launcherLabel":"FRB 包"}'
    '}';

void main() {
  group('登记册导入（MemoryTransformKv 真逻辑）', () {
    late MemoryTransformKv kv;
    late TransformPackRegistry registry;
    const reserved = {'builtin', 'sample', 'ds'};

    setUp(() {
      kv = MemoryTransformKv();
      registry = TransformPackRegistry(kv);
    });

    test('单对象解码＋导入落账＋读回等值', () async {
      final candidates = TransformPackRegistry.decodeManifests(validPackJson);
      expect(candidates.single.id, 'mypack');
      final merged = await registry.importManifests(
        candidates,
        reservedIds: reserved,
      );
      expect(merged.single.name, '我的包');
      final loaded = registry.load();
      expect(loaded.single.id, 'mypack');
      expect(loaded.single.kernel.protocol, TransformKernelProtocol.dsNative);
    });

    test('数组批量导入两份（ds_native＋frb 各过协议种门）', () async {
      final candidates = TransformPackRegistry.decodeManifests(
        '[$validPackJson,$validFrbPackJson]',
      );
      final merged = await registry.importManifests(
        candidates,
        reservedIds: reserved,
      );
      expect(merged.length, 2);
    });

    test('同 id 再导入覆盖更新版本', () async {
      await registry.importManifests(
        TransformPackRegistry.decodeManifests(validPackJson),
        reservedIds: reserved,
      );
      final v2 = validPackJson.replaceFirst('"1.0.0"', '"1.1.0"');
      final merged = await registry.importManifests(
        TransformPackRegistry.decodeManifests(v2),
        reservedIds: reserved,
      );
      expect(merged.length, 1);
      expect(merged.single.version, '1.1.0');
    });

    test('核心名称缺失整批拒、零副作用', () async {
      final noName = validPackJson.replaceFirst('"name":"我的包",', '');
      expect(
        () => registry.importManifests(
          TransformPackRegistry.decodeManifests(noName),
          reservedIds: reserved,
        ),
        throwsFormatException,
      );
      expect(registry.load(), isEmpty);
      expect(kv.get(TransformPackRegistry.storageKey), isNull);
    });

    test('FRB 缺内容指纹被协议种门拦下', () async {
      final noHash = validFrbPackJson.replaceFirst(',"frbContentHash":42', '');
      expect(
        () => registry.importManifests(
          TransformPackRegistry.decodeManifests(noHash),
          reservedIds: reserved,
        ),
        throwsFormatException,
      );
      expect(registry.load(), isEmpty);
    });

    test('id 撞内置包整批拒', () async {
      final clash = validPackJson.replaceFirst('"id":"mypack"', '"id":"ds"');
      expect(
        () => registry.importManifests(
          TransformPackRegistry.decodeManifests(clash),
          reservedIds: reserved,
        ),
        throwsFormatException,
      );
      expect(registry.load(), isEmpty);
    });

    test('批内一份坏整批拒（好的一份也不落账）', () async {
      final bad = validFrbPackJson.replaceFirst('"name":"FRB 包",', '');
      expect(
        () => registry.importManifests(
          TransformPackRegistry.decodeManifests('[$validPackJson,$bad]'),
          reservedIds: reserved,
        ),
        throwsFormatException,
      );
      expect(registry.load(), isEmpty);
    });

    test('解码层：坏文本/未知协议种/非对象条目都中文拒', () {
      expect(
        () => TransformPackRegistry.decodeManifests('not json'),
        throwsFormatException,
      );
      expect(
        () => TransformPackRegistry.decodeManifests(
          validPackJson.replaceFirst('"ds_native"', '"unknown_proto"'),
        ),
        throwsFormatException,
      );
      expect(
        () => TransformPackRegistry.decodeManifests('[1,2]'),
        throwsFormatException,
      );
    });

    test('读账坏条目逐个跳过不废整表', () async {
      await registry.importManifests(
        TransformPackRegistry.decodeManifests(validPackJson),
        reservedIds: reserved,
      );
      final raw = kv.get(TransformPackRegistry.storageKey) as String;
      await kv.put(
        TransformPackRegistry.storageKey,
        raw.replaceFirst(']', ',{"id":"broken"}]'),
      );
      final loaded = registry.load();
      expect(loaded.length, 1);
      expect(loaded.single.id, 'mypack');
    });

    test('摘除：删掉在册包，未知 id 无副作用', () async {
      await registry.importManifests(
        TransformPackRegistry.decodeManifests(
          '[$validPackJson,$validFrbPackJson]',
        ),
        reservedIds: reserved,
      );
      final rest = await registry.remove('mypack');
      expect(rest.single.id, 'frbpack');
      final same = await registry.remove('nope');
      expect(same.length, 1);
    });
  });

  group('接线源码锚', () {
    test('装配层：包表可增长＋导入/删除 API＋读账先于恢复账本', () {
      final service = read(
        'lib/services/transform/transform_pack_service.dart',
      );
      expect(
        service,
        contains('static final List<TransformPackManifest> knownPacks'),
      );
      expect(service, contains('importPackFromText'));
      expect(service, contains('removeImportedPack'));
      expect(service, contains('isImportedPack'));
      final loadAt = service.indexOf('_syncImported(registry.load())');
      final restoreAt = service.indexOf('manager.restoreFromJournal()');
      expect(loadAt, greaterThanOrEqualTo(0));
      expect(restoreAt, greaterThan(loadAt));
    });

    test('实验室页：导入入口/删除/动作 id 在位', () {
      final page = read('lib/pages/lab/transform_pack_page.dart');
      expect(page, contains("'transform.import'"));
      expect(page, contains('transform.remove.'));
      expect(page, contains('importPackFromText'));
      expect(page, contains('removeImportedPack'));
      expect(page, contains('外部导入'));
      expect(page, contains("allowedExtensions: ['json']"));
    });
  });
}
