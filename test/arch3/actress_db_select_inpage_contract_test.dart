/// 选择数据库本页显示契约（用户 2026-12-05 13:27 令「选择
/// 数据库不能跳转页面，要在当前页面显示」）：演员库里点选
/// 任何一个库（导入库、任一挂载库），内容必须就在当前页面
/// 换显，不许 push 新页。本批钉：
/// ①选库焦点通道真行为——意图登记后 peek 不消费、take 只
/// 消费一次；选中决策纯函数：焦点命中优先并报 focusHit、
/// 焦点失效回落上次选中、上次失效回落第一条、空账为 null；
/// 两库来回切（焦点 A→B→A、上次保留接力）逐个对位不串账；
/// ②接线锚点——管理页点挂载条目改登记焦点＋返回（源码里
/// 不再有 ActressMountedListPage 跳页、也不再 import 挂载
/// 页文件）；本地库面（重）载消费焦点、决策走纯函数；主
/// 页回来时 peek 到焦点就切本地库面＋递增刷新代次；
/// ③既有本页口径不回退——本地库面挂载胶囊点选仍是
/// setState 换选中、浏览面按选中路径做 key 换面、（重）载
/// 仍走登记账 reload()。
/// 路由栈深度不变属接线性质：由①的意图通道＋②的锚点（管
/// 理页点条目只 Get.back 不再 Get.to 浏览页）共同钉住，真
/// 机观感随下一版验。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ds_player/pages/actress/actress_db_focus.dart';

void main() {
  group('选库焦点通道（真行为）', () {
    tearDown(() {
      // 通道是进程级静态量：每例收尾取净，免串例。
      ActressDbFocus.takePendingMountPath();
    });

    test('登记后 peek 不消费、take 只消费一次', () {
      expect(ActressDbFocus.peekPendingMountPath(), isNull);
      ActressDbFocus.requestMount('/db/甲.db');
      expect(ActressDbFocus.peekPendingMountPath(), '/db/甲.db');
      expect(ActressDbFocus.peekPendingMountPath(), '/db/甲.db');
      expect(ActressDbFocus.takePendingMountPath(), '/db/甲.db');
      expect(ActressDbFocus.takePendingMountPath(), isNull);
      expect(ActressDbFocus.peekPendingMountPath(), isNull);
    });

    test('后登记覆盖先登记（连点两条只认最后一条意图）', () {
      ActressDbFocus.requestMount('/db/甲.db');
      ActressDbFocus.requestMount('/db/乙.db');
      expect(ActressDbFocus.takePendingMountPath(), '/db/乙.db');
    });
  });

  group('选中决策（纯函数，两库来回切不串账）', () {
    const paths = ['/db/甲.db', '/db/乙.db'];

    test('焦点命中：选中焦点并报 focusHit（调用方据此切子面）', () {
      final s = actressMountSelectionFor(paths, focusPath: '/db/乙.db');
      expect(s.selectedPath, '/db/乙.db');
      expect(s.focusHit, isTrue);
    });

    test('焦点 A→B→A 逐个对位：每次只认当次焦点', () {
      var s = actressMountSelectionFor(paths, focusPath: '/db/甲.db');
      expect(s.selectedPath, '/db/甲.db');
      s = actressMountSelectionFor(
        paths,
        previousPath: s.selectedPath,
        focusPath: '/db/乙.db',
      );
      expect(s.selectedPath, '/db/乙.db');
      s = actressMountSelectionFor(
        paths,
        previousPath: s.selectedPath,
        focusPath: '/db/甲.db',
      );
      expect(s.selectedPath, '/db/甲.db');
    });

    test('焦点消费后重载：上次选中按路径保留、不回落不串', () {
      final s = actressMountSelectionFor(paths, previousPath: '/db/乙.db');
      expect(s.selectedPath, '/db/乙.db');
      expect(s.focusHit, isFalse);
    });

    test('焦点失效（意图指向已不在账的库）：回落上次选中', () {
      final s = actressMountSelectionFor(
        paths,
        previousPath: '/db/甲.db',
        focusPath: '/db/已取消挂载.db',
      );
      expect(s.selectedPath, '/db/甲.db');
      expect(s.focusHit, isFalse);
    });

    test('上次选中也失效：回落第一条', () {
      final s = actressMountSelectionFor(paths, previousPath: '/db/没了.db');
      expect(s.selectedPath, '/db/甲.db');
      expect(s.focusHit, isFalse);
    });

    test('空账：无选中、无焦点命中', () {
      final s = actressMountSelectionFor(
        const [],
        previousPath: '/db/甲.db',
        focusPath: '/db/甲.db',
      );
      expect(s.selectedPath, isNull);
      expect(s.focusHit, isFalse);
    });

    test('真 slim 库＋异 schema 桩各一条：焦点指谁选中谁', () {
      const mixed = ['/MYTV/db/女优库.db', '/doc/全球丽影库.db'];
      final toSlim = actressMountSelectionFor(
        mixed,
        focusPath: '/MYTV/db/女优库.db',
      );
      expect(toSlim.selectedPath, '/MYTV/db/女优库.db');
      expect(toSlim.focusHit, isTrue);
      final toStub = actressMountSelectionFor(
        mixed,
        previousPath: toSlim.selectedPath,
        focusPath: '/doc/全球丽影库.db',
      );
      expect(toStub.selectedPath, '/doc/全球丽影库.db');
      expect(toStub.focusHit, isTrue);
    });
  });

  group('接线锚点', () {
    String read(String path) => File(path).readAsStringSync();

    test('管理页：点挂载条目登记焦点＋返回、不再跳独立浏览页', () {
      final src = read('lib/pages/actress/actress_db_manage_page.dart');
      expect(src, contains('ActressDbFocus.requestMount(entry.path)'));
      expect(src, contains('Get.back();'));
      expect(src, isNot(contains('ActressMountedListPage')));
      expect(src, isNot(contains('actress_mounted_pages')));
    });

    test('本地库面：（重）载消费焦点、选中走纯函数决策', () {
      final src = read('lib/pages/actress/actress_local_db_view.dart');
      expect(src, contains('ActressDbFocus.takePendingMountPath()'));
      expect(src, contains('actressMountSelectionFor('));
      expect(src, contains('if (selection.focusHit) _tab = 1;'));
    });

    test('主页：回来 peek 到焦点就切本地库面＋递增代次', () {
      final src = read('lib/pages/actress/actress_home_page.dart');
      expect(src, contains('ActressDbFocus.peekPendingMountPath()'));
      expect(src, contains('bool _showLocalDbWithFocus()'));
      expect(src, contains('_showLocalDb = true;'));
    });

    test('既有本页口径不回退：胶囊 setState 换选中、按路径 key 换面、重载走 reload', () {
      final src = read('lib/pages/actress/actress_local_db_view.dart');
      expect(src, contains('onTap: () => setState(() => _selectedMount = entry)'));
      expect(src, contains('ValueKey(selected.path)'));
      expect(src, contains('MountedLibraryStore.instance.reload()'));
    });
  });
}
