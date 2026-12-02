import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'helpers/fake_player_kernel.dart';
import 'helpers/test_env.dart';
import 'package:ds_player/plugin/player_kernel/kernel_id.dart';
import 'package:ds_player/services/player/kernel_switcher.dart';
import 'package:ds_player/services/player/kernel_bridge.dart';
import 'package:ds_player/services/player/kernel_plugin.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';

/// 内核无缝切换流程单测（docs/player/CONTROL-BAR-UNIFY-DESIGN.md §4.2 P3）：
/// 守卫 / Pref 写回（D2）/ 失败回退（复活原内核原位续播）。
String get rawPref => GStorage.setting.get(SettingBoxKey.playerKernel) ?? '';

void main() {
  setUpAll(initTestEnv);

  setUp(() async {
    // 每用例从干净基线开始
    await resetAllBoxes();
    KernelSwitcher.mpvLoadCheck = () async => null;
    KernelSwitcher.notify = (_) {};
  });

  tearDown(() {
    KernelSwitcher.mpvLoadCheck = KernelPluginManager.ensureMpvLoaded;
    KernelSwitcher.ijkLoadCheck = KernelBridgeManager.ensureBridgeLoaded;
    KernelSwitcher.notify = SmartDialog.showToast;
  });

  test('IJK 加载守卫拒绝：toast 原因且不写 Pref、不建内核', () async {
    final toasts = <String>[];
    KernelSwitcher.notify = toasts.add;
    addTearDown(() => KernelSwitcher.notify = (m) {});
    KernelSwitcher.ijkLoadCheck = () async => '未安装 IJK 插件，可在「插件」页安装';
    addTearDown(() => KernelSwitcher.ijkLoadCheck =
        KernelBridgeManager.ensureBridgeLoaded);
    await GStorage.setting.put(SettingBoxKey.playerKernel, 'exo');
    await KernelSwitcher.switchKernel(
      current: FakeKernel('exo'),
      target: KernelId.ijk,
      currentKey: KernelId.exo,
      create: (_) async => throw StateError('不应创建'),
      resume: (_) async {},
    );
    expect(toasts, contains('未安装 IJK 插件，可在「插件」页安装'));
    expect(rawPref, 'exo', reason: '守卫拒绝后不写 Pref');
  });

  test('目标 == 当前设置：no-op（不写 Pref、不建新内核）', () async {
    await GStorage.setting.put(SettingBoxKey.playerKernel, 'exo');
    var created = 0;
    await KernelSwitcher.switchKernel(
      current: FakeKernel('exo'),
      target: KernelId.exo,
      currentKey: KernelId.exo,
      create: (_) => throw StateError('不应创建'),
      resume: (_) => throw StateError('不应续播'),
    );
    expect(created, 0);
    expect(rawPref, 'exo');
  });

  test('成功切换：停旧 → 写回 Pref（D2）→ resume 收到新实例', () async {
    await GStorage.setting.put(SettingBoxKey.playerKernel, 'exo');
    final old = FakeKernel('exo');
    FakeKernel? resumedWith;
    await KernelSwitcher.switchKernel(
      current: old,
      target: KernelId.mpv,
      currentKey: KernelId.exo,
      create: (key) async => FakeKernel(key.name),
      resume: (fresh) async {
        resumedWith = fresh as FakeKernel;
        resumedWith!.resumeCalls++;
      },
    );
    expect(rawPref, 'mpv');
    expect(old.pauseCalls, 1);
    expect(old.releaseCalls, 1);
    expect(resumedWith?.kernelKey, 'mpv');
    expect(resumedWith?.resumeCalls, 1);
  });

  test('resume 失败：回滚 Pref 并按原内核复活续播', () async {
    await GStorage.setting.put(SettingBoxKey.playerKernel, 'exo');
    final old = FakeKernel('exo');
    final createdKeys = <KernelId>[];
    var resumeCalls = 0;
    await KernelSwitcher.switchKernel(
      current: old,
      target: KernelId.mpv,
      currentKey: KernelId.exo,
      create: (key) async {
        createdKeys.add(key);
        return FakeKernel(key.name);
      },
      resume: (fresh) async {
        resumeCalls++;
        if (resumeCalls == 1) {
          // 新内核续播失败（如 setDataSource 异常）
          throw StateError('fresh resume failed');
        }
        (fresh as FakeKernel).resumeCalls++;
      },
    );
    expect(createdKeys, [KernelId.mpv, KernelId.exo],
        reason: '回退时按原内核 key 复活');
    expect(rawPref, 'exo', reason: '持久化回滚（D2）');
    expect(resumeCalls, 2);
    expect(old.releaseCalls, 1);
  });

  test('settle：目标即实际在播且 Pref 不一致 → 落默认+提示、返回 true', () async {
    await GStorage.setting.put(SettingBoxKey.playerKernel, 'mpv');
    final toasts = <String>[];
    KernelSwitcher.notify = toasts.add;
    addTearDown(() => KernelSwitcher.notify = (m) {});
    final settled = KernelSwitcher.settleIfCurrent(
      actual: KernelId.exo,
      target: KernelId.exo,
    );
    expect(settled, isTrue);
    expect(rawPref, 'exo', reason: '用户点选的实际内核落为默认');
    expect(toasts, hasLength(1));
    expect(toasts.single, contains('已切换为'));
  });

  test('settle：目标即实际且 Pref 已一致 → 返回 true、不重复提示不写回', () async {
    await GStorage.setting.put(SettingBoxKey.playerKernel, 'exo');
    final toasts = <String>[];
    KernelSwitcher.notify = toasts.add;
    addTearDown(() => KernelSwitcher.notify = (m) {});
    final settled = KernelSwitcher.settleIfCurrent(
      actual: KernelId.exo,
      target: KernelId.exo,
    );
    expect(settled, isTrue);
    expect(rawPref, 'exo');
    expect(toasts, isEmpty);
  });

  test('settle：目标与实际不同 → 返回 false、不动 Pref', () async {
    await GStorage.setting.put(SettingBoxKey.playerKernel, 'mpv');
    final settled = KernelSwitcher.settleIfCurrent(
      actual: KernelId.exo,
      target: KernelId.ijk,
    );
    expect(settled, isFalse);
    expect(rawPref, 'mpv');
  });

  test('settle：persistPref=false → 返回 true 但不写 Pref（静默降级口径）', () async {
    await GStorage.setting.put(SettingBoxKey.playerKernel, 'mpv');
    final settled = KernelSwitcher.settleIfCurrent(
      actual: KernelId.exo,
      target: KernelId.exo,
      persistPref: false,
    );
    expect(settled, isTrue);
    expect(rawPref, 'mpv');
  });

  test('回滚按实际在播内核复活：Pref 与实际不一致时不按 Pref 复活', () async {
    // 场景：用户默认 MPV（Pref=mpv），起播守卫回退后实际在播 Exo；
    // 切 IJK 时新内核续播失败——回滚必须复活实际的 Exo 并把 Pref
    // 收敛到 exo，而不是按 Pref 复活一个根本没在播的 MPV
    KernelSwitcher.ijkLoadCheck = () async => null;
    addTearDown(() => KernelSwitcher.ijkLoadCheck =
        KernelBridgeManager.ensureBridgeLoaded);
    await GStorage.setting.put(SettingBoxKey.playerKernel, 'mpv');
    final old = FakeKernel('exo');
    final createdKeys = <KernelId>[];
    var resumeCalls = 0;
    await KernelSwitcher.switchKernel(
      current: old,
      target: KernelId.ijk,
      currentKey: KernelId.exo,
      create: (key) async {
        createdKeys.add(key);
        return FakeKernel(key.name);
      },
      resume: (fresh) async {
        resumeCalls++;
        if (resumeCalls == 1) throw StateError('fresh resume failed');
      },
    );
    expect(createdKeys, [KernelId.ijk, KernelId.exo],
        reason: '复活的是实际在播的 exo，不是 Pref 的 mpv');
    expect(rawPref, 'exo', reason: '回滚后 Pref 收敛到实际复活的内核');
  });
}

