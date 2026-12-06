/// 本地数据库回演员库首页契约（用户 2026-12-05 23:11 真机
/// 实报：在演员库点进「本地数据库」后回不到演员库首页）：
/// 回合并墙的正路是功能行「全部」瓦片的切回分支，但功能行
/// 原本只挂在合并面（_mergedBody）里——一切到本地库面，整
/// 行随合并面卸载，切回分支成了点不到的死代码；本地库面自
/// 身没有回合并墙的入口，壳层页签常驻不重置、返回走退出逻
/// 辑，都不切这个状态，用户进去就出不来。本批钉：
/// ①接线锚点——build 的本地库面分支在 ActressLocalDbView
/// 之上同挂功能行（_entranceRow），合并面的功能行不回退；
/// 「全部」瓦片的 _showLocalDb 切回分支在位；
/// ②路径状态机（按接线语义复刻）——本地库面点「全部」同
/// 页切回合并墙、点「本地数据库」仍是显示＋刷新（代次递
/// 增）、其余瓦推页回来面不变、往返两轮不串；
/// ③既有口径不回退——本地库面（重）载仍走登记账 reload()
/// 并消费选库焦点、挂载内嵌浏览在位；
/// ④丽影族六列形分类（顺带核实报截图的计数/条目形态）——
/// 真分类器对六列 schema 的作品表与四样＋分类＋番号映射对
/// 位（计数走该表 COUNT(*)、条目逐列原样，见报告举证）。
/// 真机观感随下一版验。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/services/actress/actress_generic_db.dart';

String _homeSrc() =>
    File('lib/pages/actress/actress_home_page.dart').readAsStringSync();

/// build 方法体切片（到 _mergedBody 方法开始为止）。
String _buildSlice(String src) {
  final start = src.indexOf('Widget build(');
  final end = src.indexOf('Widget _mergedBody');
  expect(start, greaterThanOrEqualTo(0));
  expect(end, greaterThan(start));
  return src.substring(start, end);
}

/// _mergedBody 方法体切片（到其后第一个方法开始为止）。
String _mergedBodySlice(String src) {
  final start = src.indexOf('Widget _mergedBody');
  final end = src.indexOf('Future<void> _openSettings', start);
  expect(start, greaterThanOrEqualTo(0));
  expect(end, greaterThan(start));
  return src.substring(start, end);
}

void main() {
  group('接线锚点（功能行两个面都在场）', () {
    test('本地库面分支：功能行挂在 ActressLocalDbView 之上', () {
      final build = _buildSlice(_homeSrc());
      final rowAt = build.indexOf('_entranceRow(context)');
      final viewAt = build.indexOf('ActressLocalDbView');
      expect(rowAt, greaterThanOrEqualTo(0), reason: '本地库面分支须挂功能行');
      expect(viewAt, greaterThan(rowAt), reason: '功能行须在本地库面之上');
    });

    test('合并面功能行不回退', () {
      expect(_mergedBodySlice(_homeSrc()), contains('_entranceRow(context)'));
    });

    test('「全部」瓦片的切回分支在位', () {
      final src = _homeSrc();
      expect(src, contains('if (_showLocalDb)'));
      expect(src, contains('_showLocalDb = false'));
    });

    test('本地库面既有口径不回退（reload＋焦点消费＋内嵌浏览）', () {
      final view = File(
        'lib/pages/actress/actress_local_db_view.dart',
      ).readAsStringSync();
      expect(view, contains('reload()'));
      expect(view, contains('takePendingMountPath'));
      expect(view, contains('ActressMountedBrowseView'));
    });
  });

  group('路径状态机（按接线语义复刻）', () {
    // 与 actress_home_page.dart 接线逐条对位的功能行状态机：
    // 瓦在两个面都在场；「全部」在本地库面＝切回合并墙、在
    // 合并面＝推合并作品列表页；「本地数据库」＝进面/在面刷
    // 新（代次递增）；其余瓦推页、回来面不变。
    test('进本地库面→点全部→同页回合并墙，往返两轮不串', () {
      var local = false;
      var token = 0;
      var pushed = 0;
      void tapAll() {
        if (local) {
          local = false;
        } else {
          pushed++;
        }
      }

      void tapLocalDb() {
        local = true;
        token++;
      }

      for (var round = 1; round <= 2; round++) {
        tapLocalDb();
        expect(local, isTrue, reason: '第 $round 轮应进本地库面');
        expect(token, round, reason: '第 $round 轮代次应递增');
        tapAll();
        expect(local, isFalse, reason: '第 $round 轮应切回合并墙');
      }
      expect(pushed, 0, reason: '本地库面的「全部」不许推页');
      tapAll();
      expect(pushed, 1, reason: '合并面的「全部」维持推列表页原行为');
    });
  });

  group('丽影族六列形分类（计数与条目的数据口径）', () {
    test('六列 schema：作品表与四样＋分类＋番号映射对位', () {
      final schema = classifyGenericTables({
        'videos': [
          'vod_id',
          'vod_name',
          'vod_pic',
          'vod_remarks',
          'type_name',
          'vod_play_url',
        ],
      });
      final works = schema.worksTable;
      expect(works, isNotNull);
      expect(works!.table, 'videos');
      expect(works.columnFor(GenericDbRole.title), 'vod_name');
      expect(works.columnFor(GenericDbRole.cover), 'vod_pic');
      expect(works.columnFor(GenericDbRole.playUrl), 'vod_play_url');
      expect(works.columnFor(GenericDbRole.category), 'type_name');
      expect(works.columnFor(GenericDbRole.code), 'vod_id');
      expect(works.idColumn, 'vod_id');
    });
  });
}
