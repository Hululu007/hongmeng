/// 解析丢弃台账契约（2026-12-05 市场统一方案本线认领件）：
/// 索引解析丢弃条目不再静默消失——[MarketIndex.parse] 在每个丢弃点
/// 收集 [MarketIndexDrop]（条目 id＋中文原因）随索引实例携带，
/// 市场来源管理面显计数＋可展开明细。
/// ①三类坏条目夹具（非 fxp1／FXP 四要素缺／原生四要素缺）＋核心
/// 缺名，台账逐条对平（id、原因关键词、段标记、序号占位）；
/// ②好条目零误记（解析成功条目绝不出现在台账里）；
/// ③[MarketEntry.parse] / [MarketCoreEntry.parse] 既有公开行为
/// 不回退（坏条目仍返回 null、好条目仍可解析）；
/// ④接线钉死——model 层台账类型与管理面台账行在位。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/plugin_market/market_model.dart';

String _read(String rel) {
  final f = File(rel);
  expect(f.existsSync(), isTrue, reason: '缺少文件：$rel');
  return f.readAsStringSync();
}

/// 夹具索引：好条目 2（fxp＋原生）＋坏条目 4（非 fxp1、FXP 四要素
/// 缺、原生四要素缺、无 id 占位）＋好核心 1＋缺名核心 1。
const _fixture = '''
{
  "name": "台账契约夹具",
  "plugins": [
    {"pluginId": "com.fanren.plugin.py.good", "format": "fxp1",
     "name": "好条目", "version": "1.0.0", "url": "packages/good.exe",
     "category": "影视"},
    {"pluginId": "com.fanren.plugin.py.badfmt", "format": "zip",
     "name": "坏格式", "version": "1.0.0", "url": "packages/bad.exe"},
    {"pluginId": "com.fanren.plugin.py.badfxp", "format": "fxp1",
     "name": "", "version": "1.0.0", "url": "packages/bad2.exe"},
    {"id": "native-good", "name": "原生好条目", "version": "1.0.0",
     "url": "packages/n.zip", "type": "import"},
    {"id": "native-bad", "name": "原生坏条目", "version": "",
     "url": "packages/n2.zip"},
    {"name": "无 id 条目", "version": "1.0.0", "url": "packages/n3.zip"}
  ],
  "cores": [
    {"id": "core-good", "name": "好核心", "url": "cores/good.so",
     "fingerprint": 107169241},
    {"id": "core-noname", "url": "cores/bad.so", "fingerprint": 107169241}
  ]
}
''';

void main() {
  group('解析丢弃台账', () {
    final index = MarketIndex.parse(_fixture)!;

    test('好条目解析成功、坏条目不进列表', () {
      expect(
        index.plugins.map((e) => e.id),
        ['com.fanren.plugin.py.good', 'native-good'],
      );
      expect(index.cores.map((e) => e.id), ['core-good']);
      expect(index.visibleCount, 2);
    });

    test('台账逐条对平（id＋原因＋段标记＋序号占位）', () {
      expect(index.dropCount, 5);
      final byId = {for (final d in index.drops) d.id: d};
      expect(
        byId.keys,
        containsAll([
          'com.fanren.plugin.py.badfmt',
          'com.fanren.plugin.py.badfxp',
          'native-bad',
          '#5',
          'core-noname',
        ]),
      );
      expect(byId['com.fanren.plugin.py.badfmt']!.reason, contains('fxp1'));
      expect(byId['com.fanren.plugin.py.badfmt']!.isCore, isFalse);
      expect(
        byId['com.fanren.plugin.py.badfxp']!.reason,
        contains('FXP 条目四要素不全'),
      );
      expect(byId['native-bad']!.reason, contains('条目四要素不全'));
      // 无 pluginId 又无 id 的条目以原始序号占位（plugins 段第 5 号）
      expect(byId['#5']!.reason, contains('条目四要素不全'));
      expect(byId['#5']!.isCore, isFalse);
      expect(byId['core-noname']!.reason, contains('核心条目缺名或缺要素'));
      expect(byId['core-noname']!.isCore, isTrue);
    });

    test('好条目零误记', () {
      final dropIds = index.drops.map((d) => d.id).toSet();
      expect(dropIds.contains('com.fanren.plugin.py.good'), isFalse);
      expect(dropIds.contains('native-good'), isFalse);
      expect(dropIds.contains('core-good'), isFalse);
    });

    test('全好索引台账为空', () {
      final clean = MarketIndex.parse('''
        {"name": "干净夹具", "plugins": [
          {"id": "a", "name": "甲", "version": "1.0.0", "url": "a.zip"}
        ], "cores": [
          {"id": "c", "name": "核心", "url": "cores/c.so"}
        ]}
      ''')!;
      expect(clean.plugins, hasLength(1));
      expect(clean.cores, hasLength(1));
      expect(clean.drops, isEmpty);
      expect(clean.dropCount, 0);
    });

    test('既有公开 parse 行为不回退', () {
      expect(
        MarketEntry.parse({
          'pluginId': 'com.fanren.plugin.py.badfmt',
          'format': 'zip',
          'name': '坏格式',
          'version': '1.0.0',
          'url': 'packages/bad.exe',
        }),
        isNull,
      );
      expect(
        MarketEntry.parse({
          'pluginId': 'com.fanren.plugin.py.good',
          'format': 'fxp1',
          'name': '好条目',
          'version': '1.0.0',
          'url': 'packages/good.exe',
        }),
        isNotNull,
      );
      expect(
        MarketCoreEntry.parse({'id': 'core-noname', 'url': 'cores/bad.so'}),
        isNull,
      );
    });
  });

  group('接线（源码级）', () {
    test('model 层台账类型与携带字段在位', () {
      final model =
          _read('lib/services/plugin_market/market_model.dart');
      expect(model, contains('class MarketIndexDrop'));
      expect(model, contains('final List<MarketIndexDrop> drops'));
      expect(model, contains('int get dropCount'));
    });

    test('来源管理面台账行在位（计数＋展开明细）', () {
      final tab = _read('lib/pages/plugins/widgets/market_tab.dart');
      expect(tab, contains('_sourceDropLedger('));
      expect(tab, contains('解析丢弃'));
      expect(tab, contains('MarketIndexDrop'));
    });
  });
}
