/// JsonUtils 统一 JSON 封装单测（纯 Dart）：
/// 标准快路径 / JSON5 容错（单引号/无引号键/注释/尾逗号）/ Map-List
/// 限定 / parseStrict 不容错 / encode 往返。
library;

import 'package:ds_player/utils/json_utils.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('JsonUtils.parse（容错解析）', () {
    test('标准 JSON 走快路径', () {
      expect(JsonUtils.parse('{"a":1}'), {'a': 1});
      expect(JsonUtils.parse('[1,2]'), [1, 2]);
      expect(JsonUtils.parse('"s"'), 's');
    });
    test('JSON5：单引号 JS 对象字面量（设置中心 more.actions 形态）', () {
      expect(
        JsonUtils.parseMap("{'type':'input','actionId':'push'}"),
        {'type': 'input', 'actionId': 'push'},
      );
    });
    test('JSON5：无引号键 / 注释 / 尾逗号', () {
      expect(
        JsonUtils.parseMap('{a: 1, // 注释\n b: "x",}'),
        {'a': 1, 'b': 'x'},
      );
    });
    test('顶层非 Map 的 parseMap 返回 null', () {
      expect(JsonUtils.parseMap('[1,2]'), isNull);
      expect(JsonUtils.parseMap('setDoh'), isNull);
      expect(JsonUtils.parseMap('{oops'), isNull);
    });
    test('parseList 限定 List', () {
      expect(JsonUtils.parseList('[{"a":1}]'), [{'a': 1}]);
      expect(JsonUtils.parseList('{"a":1}'), isNull);
    });
  });

  group('JsonUtils.parseStrict / encode', () {
    test('parseStrict 走标准 JSON（自有存储快路径）', () {
      expect(JsonUtils.parseStrict('{"a":1}'), {'a': 1});
      expect(() => JsonUtils.parseStrict("{'a':1}"), throwsFormatException);
    });
    test('encode 与 parse 往返', () {
      final raw = JsonUtils.encode({'a': '中文', 'b': [1, 2]});
      expect(JsonUtils.parseMap(raw), {'a': '中文', 'b': [1, 2]});
    });
  });
}
