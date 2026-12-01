// 解析器导入合并/导出行为域（T5 拆自 parser_manage_test.dart，断言零改动）。
// ignore_for_file: cascade_invocations
import 'dart:convert' show jsonDecode, jsonEncode;

import 'package:ds_player/services/t4/parse_manager.dart';
import 'package:flutter_test/flutter_test.dart';

import 'common.dart';

void main() {
  setUpAll(parserTestSetup);
  setUp(parserTestReset);

  group('导入合并 / 导出', () {
    test('追加合并：新 id、enabled 强制 true、非法跳过、计数', () {
      final m = newManager();
      final r = m.importFromJson(jsonEncode({
        'parses': [
          {
            'name': '甲',
            'url': 'https://a.com/?url=',
            'type': '1',
            'ext': {'flag': ['qq']},
            'enabled': false,
          },
          {'name': '', 'url': 'https://b.com'}, // 名称空 → 跳过
          {'name': '乙'}, // url 缺失 → 跳过
          'not-a-map', // 非 Map → 跳过
        ]
      }));
      expect(r.imported, 1);
      expect(r.skipped, 3);
      expect(m.parsers.length, 1);
      final p = m.parsers.first;
      expect(p.name, '甲');
      expect(p.enabled, isTrue, reason: '导入强制启用');
      expect(p.type, 1);
      expect(p.flags, ['qq']);
      expect(p.id, startsWith('p_'));
    });

    test('导出 round-trip：内层字段与 TVBox/DrPlayer 一致', () {
      final m = newManager();
      m.add(T4Parser.newId(
        name: '丙',
        url: 'https://c.com/?url=',
        type: 0,
        flags: ['mgtv'],
        header: {'User-Agent': 'UA'},
      ));
      final json = jsonDecode(m.exportJson()) as Map;
      expect(json['version'], '1.0');
      expect(json['exportTime'], isA<int>());
      final list = json['parses'] as List;
      expect(list, hasLength(1));
      final item = list.first as Map;
      expect(item['name'], '丙');
      expect(item['url'], 'https://c.com/?url=');
      expect((item['ext'] as Map)['flag'], ['mgtv']);
      // 再导入无损（新 id 不冲突，追加为 2 条）
      final r = m.importFromJson(m.exportJson());
      expect(r.imported, 1);
      expect(r.skipped, 0);
      expect(m.parsers.length, 2);
    });

    test('非法 JSON 全跳过不抛错', () {
      final m = newManager();
      final r = m.importFromJson('{not json');
      expect(r.imported, 0);
      expect(r.skipped, 0);
      expect(m.parsers, isEmpty);
    });
  });
}
