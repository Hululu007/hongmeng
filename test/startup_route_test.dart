// 启动路径契约（多源合映「删除 DS 开屏验证」批，2026-12-01）
//
// DS 原开屏验证＝童锁冷启动拦截：Pref.childLockEnabled 默认开，
// initialRoute() 冷启动先落 /child-lock 验证页（七段 LED 拼随机数字，
// 拼错退出应用）。用户令整段删除、启动直进主界面。本测试钉死：
// ①冷启动入口恒落 shell；②路由表无验证页；③验证专属标识全仓零残留
// （防日后同步/合并把门带回来）。静态守卫形态与 automation_catalog_test
// / tv_focus_guard_test 同先例（读源码断言，不起 UI）。
import 'dart:io';

import 'package:ds_player/router/app_pages.dart' show Routes;
import 'package:flutter_test/flutter_test.dart';

String _read(String path) => File(path).readAsStringSync();

void main() {
  group('冷启动直进主界面', () {
    test('initialRoute 恒落 shell（无条件、无旁路分支）', () {
      final main = _read('lib/main.dart');
      expect(main.contains('String initialRoute() => Routes.shell;'), isTrue,
          reason: 'initialRoute 必须无条件返回 Routes.shell');
      expect(main.contains('childLock'), isFalse,
          reason: 'main.dart 不得再有童锁落点/旁路');
    });

    test('路由表首项是 shell 且无 /child-lock 验证页', () {
      final names = Routes.getPages.map((p) => p.name).toList();
      expect(names.first, Routes.shell);
      expect(names.contains('/child-lock'), isFalse,
          reason: '验证页路由必须摘除');
    });
  });

  group('验证专属残留零回潮', () {
    // 代码标识符级扫描（注释里的历史叙述不在此列，如 app_colors 的
    // child_lock 事故注释——那不是功能残留）。
    const banned = [
      'childLockEnabled', // 存储键 + Pref 访问器
      'Routes.childLock', // 路由落点引用
      'ChildLockPage', // 验证页
      'ChildLockController', // 验证控制器
      'showChildLockVerifyDialog', // 关锁验证对话框
      'pages/child_lock', // 验证页目录 import
      'settings.data.childlock', // 设置页验证语义 id
    ];

    test('lib/ 全仓无验证标识', () {
      final offenders = <String>[];
      for (final entity in Directory('lib').listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final src = entity.readAsStringSync();
        for (final token in banned) {
          if (src.contains(token)) offenders.add('${entity.path} → $token');
        }
      }
      expect(offenders, isEmpty, reason: '开屏验证残留回潮: $offenders');
    });

    test('自动化命令表无 childlock/lock 两命令', () {
      final src = _read('lib/services/automation/debug_automation.dart');
      final keyEntry = RegExp(r"^    '(childlock|lock)':", multiLine: true);
      expect(keyEntry.hasMatch(src), isFalse,
          reason: '童锁自动化命令/旁路命令必须随门一并摘除');
    });

    test('设置→数据页无童锁开关项', () {
      final src = _read('lib/pages/settings/tabs/data_tab.dart');
      expect(src.contains('童锁'), isFalse);
      expect(src.contains('_securityCard'), isFalse);
    });
  });
}
