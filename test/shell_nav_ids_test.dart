// ignore_for_file: cascade_invocations
// AI 底栏 tab 导航 id 组合枚举单测（docs/ui/AGENT-TAB-DESIGN.md §七/§八.3）
//
// ShellController.bottomNavIds 是底栏 destinations/Rail 高亮/自动化的
// single source——本测试枚举四开关全组合，钉死 id 列表顺序、动态下标与
// 「我的恒末位」恒等式，防 _currentNavId/渲染序漂移。
// desktopRailIds 的 nav.agent 分支带 PlatformUtils.isAndroid 守卫（VM
// 测试环境恒 false），其 Android 行为留待真机验收，此处只测裁剪语义。
import 'dart:io';

import 'package:ds_player/models/common/custom_tab.dart';
import 'package:ds_player/pages/shell/shell_page.dart';

import 'package:ds_player/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';

void main() {
  late Directory temp;

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('dsplayer_nav_test');
    await GStorage.init(dir: temp.path);
  });

  tearDownAll(() async {
    await Hive.close();
    await temp.delete(recursive: true).catchError((_) => temp);
  });

  ShellController make() {
    final c = ShellController();
    Get.put(c);
    return c;
  }

  void cleanup(ShellController c) => Get.delete<ShellController>();

  // 全组合枚举：home/vod/live/shelf/search/agent/lab/drive 八开关
  // （2^8=256）。2026-10-20 起点播/直播也变可关项，且**页面恒挂载**——
  // 本测试同时钉死两张表：pageSlotIds（壳下标语义，含恒挂载的
  // vod/live）与 bottomNavIds（底栏可见集），二者仅在 vod/live 上
  // 允许差异。drive（网盘页签，网盘批新增）与 lab 同式：开关同管两表，
  // 位置在 lab 之后、「我的」之前（Run 3 CI 实败 132 例的根因即本枚举
  // 未含 drive，2026-12-02 接手批补齐）。
  for (final home in [true, false]) {
    for (final vod in [true, false]) {
      for (final live in [true, false]) {
        for (final shelf in [true, false]) {
          for (final search in [true, false]) {
            for (final agent in [true, false]) {
              for (final lab in [true, false]) {
                for (final drive in [true, false]) {
                test(
                    '组合 home=$home vod=$vod live=$live shelf=$shelf '
                    'search=$search agent=$agent lab=$lab drive=$drive', () {
                  final c = make()
                    ..showHomeTab.value = home
                    ..showVodTab.value = vod
                    ..showLiveTab.value = live
                    ..showShelfTab.value = shelf
                    ..showSearchTab.value = search
                    ..showAgentTab.value = agent
                    ..showLabTab.value = lab
                    ..showDriveTab.value = drive;

                  // —— 底栏可见集 ——
                  final ids = c.bottomNavIds;
                  final order = [
                    if (home) 'nav.home',
                    if (vod) 'nav.vod',
                    if (live) 'nav.live',
                    if (shelf) 'nav.shelf',
                    if (search) 'nav.search',
                    if (agent) 'nav.agent',
                    if (lab) 'nav.lab',
                    if (drive) 'nav.drive',
                    'nav.profile',
                  ];
                  expect(ids, order, reason: '底栏渲染序被破坏');
                  expect(ids.last, 'nav.profile', reason: '「我的」恒末位');

                  // —— 页面槽位：vod/live 恒在（页面恒挂载，控制器靠它注册）——
                  final slots = c.pageSlotIds;
                  expect(slots, [
                    if (home) 'nav.home',
                    'nav.vod',
                    'nav.live',
                    if (shelf) 'nav.shelf',
                    if (search) 'nav.search',
                    if (agent) 'nav.agent',
                    if (lab) 'nav.lab',
                    if (drive) 'nav.drive',
                    'nav.profile',
                  ], reason: '页面槽位序被破坏 / vod·live 必须恒挂载');
                  expect(slots.length, c.navCount,
                      reason: 'navCount 必须等于页面槽位数');
                  expect(c.profileTabIndex, slots.length - 1);

                  // 两张表的差异只允许是 vod/live 的「页面在但底栏隐藏」
                  final hiddenOnly = slots.toSet().difference(ids.toSet());
                  expect(hiddenOnly.difference({'nav.vod', 'nav.live'}), isEmpty,
                      reason: '除 vod/live 外不允许有页面存在但底栏隐藏的项');
                  expect(ids.toSet().difference(slots.toSet()), isEmpty,
                      reason: '底栏不允许出现页面上不存在的项');

                  // —— 动态下标：逐 id 与槽位位置一致 ——
                  int slotOf(String id) => slots.indexOf(id);
                  expect(c.tabIndexOf('nav.vod'), slotOf('nav.vod'));
                  expect(c.vodTabIndex, slotOf('nav.vod'));
                  expect(c.liveTabIndex, slotOf('nav.live'));
                  expect(c.shelfTabIndex, shelf ? slotOf('nav.shelf') : -1);
                  expect(c.searchTabIndex, search ? slotOf('nav.search') : -1);
                  expect(c.agentTabIndex, agent ? slotOf('nav.agent') : -1);
                  expect(c.labTabIndex, lab ? slotOf('nav.lab') : -1);
                  expect(c.driveTabIndex, drive ? slotOf('nav.drive') : -1);

                  // —— switchToId：底栏关闭的 vod/live 仍可程序化切到
                  //（自动化/web 桥/播放链依赖；这是「关底栏不断功能」的根）——
                  if (!home) {
                    c.index.value = c.profileTabIndex;
                    expect(c.switchToId('nav.vod'), isTrue);
                    expect(c.index.value, c.vodTabIndex);
                    c.index.value = c.profileTabIndex;
                    expect(c.switchToId('nav.live'), isTrue);
                    expect(c.index.value, c.liveTabIndex);
                  }
                  // 真正不存在的页（关闭的书架等）切不过去
                  if (!shelf) {
                    expect(c.switchToId('nav.shelf'), isFalse);
                  }

                  cleanup(c);
                });
                }
              }
            }
          }
        }
      }
    }
  }

  test('openAgentTab：关闭态自动开启并切换', () {
    final c = make()
      ..showAgentTab.value = false
      ..showSearchTab.value = false
      ..showShelfTab.value = false
      ..showHomeTab.value = false
      ..showLabTab.value = false
      ..openAgentTab();
    expect(c.showAgentTab.value, isTrue);
    expect(c.index.value, c.agentTabIndex);
    Get.delete<ShellController>();
  });

  // 实验室常驻（2026-10-20 用户需求，默认开）：第五个可关 tab。
  // 「紧邻我的之前」是 drive 页签（lab 与 profile 之间）关闭时的
  // 几何，本用例显式关 drive 只验 lab 自身的下标语义。
  test('实验室 tab：下标与 pageSlotIds 位置一致（紧邻「我的」之前）', () {
    final c = make()
      ..showHomeTab.value = false
      ..showShelfTab.value = false
      ..showSearchTab.value = false
      ..showAgentTab.value = false
      ..showDriveTab.value = false
      ..showLabTab.value = true;
    final idx = c.labTabIndex;
    // 下标语义 = 页面槽位序（bottomNavIds 是底栏可见集，vod/live 恒在槽位
    // 但默认不在底栏，两表下标本就不同——2026-10-20）
    expect(idx, c.pageSlotIds.indexOf('nav.lab'),
        reason: 'labTabIndex 必须与 pageSlotIds 中的位置一致');
    expect(idx, c.profileTabIndex - 1, reason: '实验室紧邻「我的」之前');
    c.switchTab(idx);
    expect(c.index.value, idx);
    Get.delete<ShellController>();
  });

  // 自定义特化 tab（docs/ui/CUSTOM-NAV-TAB-DESIGN.md §四）：插入位置
  // （直播后书架前）、动态下标、守门边界。四开关必须显式赋值——前面的
  // 用例（openAgentTab）会把开关写进 Pref，make() 读到残留
  test('自定义项插直播后书架前；navCount/下标同步错位', () {
    final c = make()
      ..showHomeTab.value = true
      ..showVodTab.value = false
      ..showLiveTab.value = false
      ..showShelfTab.value = true
      ..showSearchTab.value = false
      ..showAgentTab.value = false
      ..showDriveTab.value = false
      ..showLabTab.value = false;
    c.saveCustomTabs([
      const CustomTabConfig(id: 'a', label: '小说'),
      const CustomTabConfig(id: 'b', label: '音乐'),
    ]);
    // 底栏可见集：vod/live 默认关（2026-10-20），自定义项紧随首页
    expect(c.bottomNavIds, [
      'nav.home',
      'nav.custom.a',
      'nav.custom.b',
      'nav.shelf',
      'nav.profile',
    ]);
    // 页面槽位：vod/live 恒挂载（控制器注册依赖）
    expect(c.pageSlotIds, [
      'nav.home',
      'nav.vod',
      'nav.live',
      'nav.custom.a',
      'nav.custom.b',
      'nav.shelf',
      'nav.profile',
    ]);
    expect(c.navCount, 7);
    expect(c.customTabBaseIndex, 3);
    expect(c.customTabAt(3)?.id, 'a');
    expect(c.customTabAt(4)?.id, 'b');
    expect(c.customTabAt(5), isNull);
    expect(c.shelfTabIndex, 5);
    expect(c.profileTabIndex, 6);
    Get.delete<ShellController>();
  });

  test('停用项不进 id 列表；navCount 不计', () {
    final c = make()
      ..showHomeTab.value = false
      ..showVodTab.value = false
      ..showLiveTab.value = false
      ..showShelfTab.value = false
      ..showSearchTab.value = false
      ..showAgentTab.value = false
      ..showLabTab.value = false;
    c.saveCustomTabs([
      const CustomTabConfig(id: 'a', label: '小说'),
      const CustomTabConfig(id: 'b', label: '音乐', enabled: false),
    ]);
    expect(c.bottomNavIds.contains('nav.custom.b'), isFalse);
    expect(c.enabledCustomTabs.length, 1);
    Get.delete<ShellController>();
  });

  test('navCountExceeds 守门：12 恰满 13 拒启用；顶替自身旧态不算新增', () {
    final c = make()
      ..showHomeTab.value = true
      ..showVodTab.value = false
      ..showLiveTab.value = false
      ..showShelfTab.value = true // 槽位: vod+live+profile+home+shelf = 5
      ..showSearchTab.value = false
      ..showAgentTab.value = false
      ..showDriveTab.value = false
      ..showLabTab.value = false
      ..saveCustomTabs([
        for (var i = 0; i < 7; i++)
          CustomTabConfig(id: 't$i', label: 'T$i'),
      ]);
    // 5 + 7 自定义 = 12 恰好达上限：启用第八个超限
    const eighth = CustomTabConfig(id: 'x', label: 'X');
    expect(c.navCountExceeds(eighth), isTrue);
    // 顶替已启用项不算新增
    expect(
        c.navCountExceeds(const CustomTabConfig(id: 't0', label: 'T0改')),
        isFalse);
    // 关一个后第八个可启用
    c.saveCustomTabs([
      for (var i = 0; i < 7; i++)
        CustomTabConfig(id: 't$i', label: 'T$i', enabled: i != 0),
    ]);
    expect(c.navCountExceeds(eighth), isFalse);
    Get.delete<ShellController>();
  });

  // 溢出菜单容量裁剪（2026-10-03 用户拍板：超容量收「更多」，不做横滑）
  test('splitBottomNav：未超容量全显无 more；超容量收溢出、可见锚点恒优先', () {
    // 开启 vod/live（老默认形态）验证既有裁剪语义：锚点=home/vod/live
    final c = make()
      ..showHomeTab.value = true
      ..showVodTab.value = true
      ..showLiveTab.value = true
      ..showShelfTab.value = true
      ..showSearchTab.value = false
      ..showAgentTab.value = false
      ..showDriveTab.value = false
      ..showLabTab.value = false
      ..saveCustomTabs([
        const CustomTabConfig(id: 'a', label: '一'),
        const CustomTabConfig(id: 'b', label: '二'),
      ]);
    // 7 项 ≤ capacity 9：全显、无 nav.more、无溢出
    final (v1, o1) = c.splitBottomNav(9);
    expect(v1, [
      'nav.home',
      'nav.vod',
      'nav.live',
      'nav.custom.a',
      'nav.custom.b',
      'nav.shelf',
      'nav.profile',
    ]);
    expect(o1, isEmpty);

    // capacity 6（少 1 槽）：3 可见锚点 + 1 rest + more + profile，其余进溢出
    final (v2, o2) = c.splitBottomNav(6);
    expect(v2, [
      'nav.home',
      'nav.vod',
      'nav.live',
      'nav.custom.a',
      'nav.more',
      'nav.profile',
    ]);
    expect(o2, ['nav.custom.b', 'nav.shelf']);

    // capacity 5 极端：可见锚点 + more + profile 占满，rest 全进溢出
    final (v3, o3) = c.splitBottomNav(5);
    expect(v3, ['nav.home', 'nav.vod', 'nav.live', 'nav.more', 'nav.profile']);
    expect(o3, ['nav.custom.a', 'nav.custom.b', 'nav.shelf']);
    Get.delete<ShellController>();

    // 关闭 vod/live 后锚点只剩 home：pinned 必须只算「当前可见」的锚点，
    // 否则关掉的项白占槽位让 rest 计算错位
    final c2 = make()
      ..showHomeTab.value = true
      ..showVodTab.value = false
      ..showLiveTab.value = false
      ..showShelfTab.value = true
      ..showSearchTab.value = false
      ..showAgentTab.value = false
      ..showDriveTab.value = false
      ..showLabTab.value = false
      ..saveCustomTabs([
        for (var i = 0; i < 5; i++)
          CustomTabConfig(id: '$i', label: '$i'),
      ]);
    final (v4, o4) = c2.splitBottomNav(6);
    expect(v4.first, 'nav.home');
    expect(v4.contains('nav.more'), isTrue);
    expect(v4.last, 'nav.profile');
    expect(o4, isNotEmpty, reason: '6 槽放不下 8 项时必须出溢出');
    Get.delete<ShellController>();
  });

  test('bottomCapacity 固定 9（用户拍板：9 全显、10 出更多）', () {
    expect(ShellController.bottomCapacity(360), 9);
    expect(ShellController.bottomCapacity(393), 9);
    expect(ShellController.bottomCapacity(412), 9);
  });
}
