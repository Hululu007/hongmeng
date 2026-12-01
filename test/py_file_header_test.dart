import 'dart:io';

import 'package:ds_player/services/py_plugin/py_file_header.dart';
import 'package:flutter_test/flutter_test.dart';

/// PyFileHeader 解析单测：以 drpy-node spider/py/七猫小说[书].py 的真实
/// 文件头为基准（"""docstring + @header JSON5：单引号值/中文键/无引号键）。
void main() {
  const qimaoHeader = '''
"""
@header({
  searchable: 1,
  filterable: 1,
  quickSearch: 1,
  title: '七猫小说',
  类型: '小说',
  logo: 'https://cdn-front.qimao.com/global/static/images/favicon2022.ico',
  lang: 'hipy'
})
"""
''';

  test('七猫真实头部：三开关/标题/中文键类型/logo 全解析', () {
    final m = PyFileHeader.parse('$qimaoHeader\n# coding=utf-8\nclass Spider:\n    pass\n');
    expect(m, isNotNull);
    expect(m!.searchable, 1);
    expect(m.filterable, 1);
    expect(m.quickSearch, 1);
    expect(m.title, '七猫小说');
    expect(m.category, '小说');
    expect(m.logo, contains('qimao.com'));
    expect(m.lang, 'hipy');
  });

  test('coding 注释行在 docstring 前（红果漫剧实锤）→ 正常解析', () {
    const src = '# -*- coding: utf-8 -*-\n"""\n@header({\n  searchable: 1,\n'
        "  filterable: 1,\n  quickSearch: 0,\n  title: '红果漫剧',\n  类型: '动漫',\n})\n\"\"\"\n"
        'from __future__ import annotations\nclass Spider:\n    pass\n';
    final m = PyFileHeader.parse(src);
    expect(m, isNotNull);
    expect(m!.searchable, 1);
    expect(m.filterable, 1);
    expect(m.quickSearch, 0);
    expect(m.title, '红果漫剧');
    expect(m.category, '动漫');
  });

  test('无 docstring → null', () {
    expect(PyFileHeader.parse('# coding=utf-8\nclass Spider:\n    pass\n'), isNull);
  });

  test('docstring 无 @header → null', () {
    expect(PyFileHeader.parse('"""\n普通说明注释\n"""\nclass Spider:\n    pass\n'), isNull);
  });

  test('三开关默认全关场景（缺字段）→ null 标志', () {
    const src = '"""\n@header({\n  title: \'只有标题\',\n})\n"""\nclass Spider:\n    pass\n';
    final m = PyFileHeader.parse(src);
    expect(m, isNotNull);
    expect(m!.searchable, isNull);
    expect(m.quickSearch, isNull);
    expect(m.filterable, isNull);
    expect(m.title, '只有标题');
  });

  test('值含括号/字符串内特殊字符不破坏括号平衡', () {
    const src = '"""\n@header({\n  title: "片单(合集)#精选",\n  searchable: 0,\n'
        '  logo: \'http://a/b)\',\n})\n"""\nclass Spider:\n    pass = "});"\n';
    final m = PyFileHeader.parse(src);
    expect(m, isNotNull);
    expect(m!.title, '片单(合集)#精选');
    expect(m.searchable, 0);
    expect(m.logo, 'http://a/b)');
  });

  test('声明为 bool/字符串数字也能归一化为 0/1', () {
    const src = '"""\n@header({\n  searchable: true,\n  quickSearch: \'0\',\n'
          '  filterable: 0,\n})\n"""\nclass Spider:\n    pass\n';
    final m = PyFileHeader.parse(src);
    expect(m!.searchable, 1);
    expect(m.quickSearch, 0);
    expect(m.filterable, 0);
  });

  test('demo-sources 真实源文件：资源管理 assets:// logo 解析', () {
    // 守卫真实源头部不被改坏：assets:// 图标协议（T4Image 直读内置资产）
    final f = File('plugins/demo-sources/spider/hipy/资源管理.py');
    final m = PyFileHeader.parse(f.readAsStringSync());
    expect(m, isNotNull);
    expect(m!.logo, 'assets://images/app_icon.png');
  });
}
