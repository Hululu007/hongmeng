/// 全局动作模型/聚合/过滤单测（纯 Dart，无需设备）：
/// more.actions 容错解析 / toDbMap 往返 / 聚合排序 / 过滤匹配。
library;

import 'dart:convert' show jsonDecode;

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/global_actions.dart';
import 'package:flutter_test/flutter_test.dart';

T4Site _site(Map<String, dynamic> json) =>
    T4Site.fromJson(Map<String, dynamic>.from(json));

void main() {
  group('T4Site.moreActions 解析', () {
    test('标准 {name, action} 数组', () {
      final s = _site({
        'key': 'wogg',
        'name': '玩偶',
        'api': 'http://x',
        'more': {
          'actions': [
            {'name': '夸克 Cookie', 'action': 'quarkCookieConfig'},
            {
              'name': '设置中心',
              'action': {'type': 'menu', 'actionId': '设置', 'option': []},
            },
          ],
        },
      });
      expect(s.moreActions.length, 2);
      expect(s.moreActions[0].name, '夸克 Cookie');
      expect(s.moreActions[0].action, 'quarkCookieConfig');
      // 内联对象 action 编码为 JSON 串
      final cfg = jsonDecode(s.moreActions[1].action);
      expect(cfg['type'], 'menu');
    });

    test('more 缺失 / 非 Map / actions 非 List → 空表不抛', () {
      expect(_site({'key': 'a', 'name': 'a', 'api': ''}).moreActions, isEmpty);
      expect(
        _site({'key': 'a', 'name': 'a', 'api': '', 'more': 'x'}).moreActions,
        isEmpty,
      );
      expect(
        _site({
          'key': 'a',
          'name': 'a',
          'api': '',
          'more': {'actions': 'x'},
        }).moreActions,
        isEmpty,
      );
    });

    test('字符串形态声明（基础动作）与 null 元素容错', () {
      final s = _site({
        'key': 'a',
        'name': 'a',
        'api': '',
        'more': {
          'actions': ['hello world', null],
        },
      });
      expect(s.moreActions.length, 1);
      expect(s.moreActions[0].name, 'hello world');
      expect(s.moreActions[0].action, 'hello world');
    });

    test('toDbMap 往返保留 more（Hive/JSON 备份持久化）', () {
      final s = _site({
        'key': 'wogg',
        'name': '玩偶',
        'api': 'http://x',
        'more': {
          'actions': [
            {'name': '设置中心', 'action': '设置'},
          ],
        },
      });
      final restored = T4Site.fromJson(s.toDbMap());
      expect(restored.moreActions.length, 1);
      expect(restored.moreActions[0].name, '设置中心');
      expect(restored.moreActions[0].action, '设置');
    });

    test('无 moreActions 的源 toDbMap 不写 more 键', () {
      final s = _site({'key': 'a', 'name': 'a', 'api': ''});
      expect(s.toDbMap().containsKey('more'), isFalse);
    });
  });

  group('聚合与过滤', () {
    final sites = [
      _site({
        'key': 'wogg',
        'name': '玩偶',
        'api': '',
        'more': {
          'actions': [
            {'name': '夸克 Cookie', 'action': 'quarkCookieConfig'},
            {'name': 'DOH 开关', 'action': 'setDoh'},
          ],
        },
      }),
      _site({'key': 'plain', 'name': '无动作源', 'api': ''}),
      _site({
        'key': 'ds',
        'name': 'DS音乐',
        'api': '',
        'more': {
          'actions': [
            {'name': '歌单导入', 'action': 'importList'},
          ],
        },
      }),
    ];

    test('内置动作置顶，源动作按 sites 顺序与声明顺序', () {
      final all = aggregateGlobalActions(sites);
      expect(all.length, 4); // 1 内置 + 2 + 1
      expect(all.first.isBuiltIn, isTrue);
      expect(all[1].groupKey, 'wogg');
      expect(all[1].name, '夸克 Cookie');
      expect(all[2].name, 'DOH 开关');
      expect(all[3].groupKey, 'ds');
    });

    test('源动作携带声明它的 site（回传上下文）', () {
      final all = aggregateGlobalActions(sites);
      final e = all.firstWhere((e) => e.name == '歌单导入');
      expect(e.site!.key, 'ds');
      expect(e.site!.api, '');
    });

    test('按组过滤', () {
      final all = aggregateGlobalActions(sites);
      expect(filterGlobalActions(all, groupKey: '内置').length, 1);
      expect(filterGlobalActions(all, groupKey: 'wogg').length, 2);
      expect(filterGlobalActions(all, groupKey: 'plain'), isEmpty);
    });

    test('关键词匹配动作名与源名（大小写不敏感）', () {
      final all = aggregateGlobalActions(sites);
      expect(
        filterGlobalActions(all, keyword: '夸克').map((e) => e.name),
        contains('夸克 Cookie'),
      );
      // 源名匹配：DS音乐 组内条目全命中
      expect(filterGlobalActions(all, keyword: 'ds音乐').length, 1);
      expect(filterGlobalActions(all, keyword: 'NOPE'), isEmpty);
    });

    test('kindHint：内联 JSON 嗅探 type，纯指令显示「指令」', () {
      const e1 = GlobalActionEntry(
        name: 'x',
        rawAction: '{"type":"menu","actionId":"a"}',
      );
      expect(e1.kindHint, 'menu');
      const e2 = GlobalActionEntry(name: 'y', rawAction: 'setDoh');
      expect(e2.kindHint, '指令');
      expect(e2.isBuiltIn, isFalse);
    });

    test('kindHint：JSON5 声明（单引号/注释/尾逗号）容错嗅探', () {
      // 设置中心 more.actions 实际形态：单引号 JS 对象字面量
      const e1 = GlobalActionEntry(
        name: 'x',
        rawAction: "{'type':'input','actionId':'push',}",
      );
      expect(e1.kindHint, 'input');
      const e2 = GlobalActionEntry(
        name: 'y',
        rawAction: "{\n // 注释\n type: 'msgbox', // 无引号键\n}",
      );
      expect(e2.kindHint, 'msgbox');
      // JSON5 也解不出的纯垃圾仍显示「指令」
      const e3 = GlobalActionEntry(name: 'z', rawAction: '{oops');
      expect(e3.kindHint, '指令');
    });
  });
}
