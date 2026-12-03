import 'package:ds_player/services/transform/core_gateway.dart';
import 'package:ds_player/services/transform/transform_icon_switcher.dart';
import 'package:ds_player/services/transform/transform_kv.dart';
import 'package:ds_player/services/transform/transform_manager.dart';
import 'package:ds_player/services/transform/transform_market_binding.dart';
import 'package:ds_player/services/transform/transform_pack.dart';
import 'package:ds_player/services/transform/transform_settings_store.dart';
import 'package:ds_player/services/transform/transform_ui_gateway.dart';
import 'package:ds_player/services/transform/transform_ui_runtime.dart';
import 'package:flutter_test/flutter_test.dart';

/// 记录型假皮肤端口：皮肤存在性/启用态全内存。
class _FakeSkinPort implements TransformSkinPort {
  final Set<String> existing = {};
  String activeSkinId = '';
  int restoreCalls = 0;

  @override
  String? packDrivenSkinId;

  @override
  bool skinExists(String id) => existing.contains(id);

  @override
  void applySkin(String id) => activeSkinId = id;

  @override
  void restoreDefaultSkin() {
    restoreCalls++;
    activeSkinId = '';
    packDrivenSkinId = null;
  }
}

/// 记录型假界面网关：可指定对哪个包抛错。
class _FakeUiGateway implements TransformUiGateway {
  final List<String> calls = [];
  String? failOnPackId;

  @override
  Future<void> applyUi(TransformPackManifest pack) async {
    calls.add(pack.id);
    if (pack.id == failOnPackId) {
      throw TransformUiException('界面切换失败（注入）');
    }
    TransformUiRuntime.homeLayoutKey.value = pack.ui.homeLayoutKey;
  }
}

class _FakeIconSwitcher implements TransformIconSwitcher {
  String? currentAlias;

  @override
  Future<void> switchTo(TransformPackManifest pack) async {
    currentAlias = pack.icon.aliasSuffix;
  }
}

TransformPackManifest _pack({
  required String id,
  String layout = 'builtin',
  String theme = 'builtin',
}) =>
    TransformPackManifest(
      id: id,
      name: '测试包$id',
      version: '1.0.0',
      kernel: const TransformKernelSpec(
        protocol: TransformKernelProtocol.dsNative,
        bridgeApi: kDsBridgeApiLevel,
      ),
      ui: TransformUiSpec(homeLayoutKey: layout, themeKey: theme),
      market: const TransformMarketSpec(
        indexUrl: 'https://example.com/index.json',
        section: 'ds',
      ),
      settings: TransformSettingsSpec(namespace: id),
      icon: const TransformIconSpec(
        aliasSuffix: 'IconPackAlias',
        launcherLabel: '测试',
      ),
    );

/// 变身界面段消费契约（DS 内核对齐第四段，清单 K2/I19/I2）：
/// - 网关：布局键落运行时通知器；skin: 主题键应用皮肤＋包驱动
///   标记；回 builtin 只恢复包带来的皮肤、不冲用户手动皮肤；
///   未登记键/未导入皮肤中文拒绝且零副作用
/// - 编排：界面步在设置步后执行、失败整单回滚（含界面步反序
///   回退）、账本恢复重对齐界面
void main() {
  group('ShellTransformUiGateway', () {
    late _FakeSkinPort port;
    late ShellTransformUiGateway gateway;

    setUp(() {
      port = _FakeSkinPort();
      gateway = ShellTransformUiGateway(skinPort: port);
      TransformUiRuntime.homeLayoutKey.value = 'builtin';
    });

    test('DS 包：换脸到 ds、不动皮肤', () async {
      await gateway.applyUi(dsPackManifest);
      expect(TransformUiRuntime.homeLayoutKey.value, 'ds');
      expect(port.activeSkinId, '');
      expect(port.restoreCalls, 0);
    });

    test('skin: 主题键应用皮肤并记包驱动标记', () async {
      port.existing.add('blue-sky');
      await gateway.applyUi(_pack(id: 'sk', theme: 'skin:blue-sky'));
      expect(port.activeSkinId, 'blue-sky');
      expect(port.packDrivenSkinId, 'blue-sky');
    });

    test('回 builtin 主题键：只恢复包带来的皮肤', () async {
      port.existing.add('blue-sky');
      await gateway.applyUi(_pack(id: 'sk', theme: 'skin:blue-sky'));
      await gateway.applyUi(builtinPackManifest);
      expect(port.restoreCalls, 1);
      expect(port.activeSkinId, '');
      expect(port.packDrivenSkinId, isNull);
      expect(TransformUiRuntime.homeLayoutKey.value, 'builtin');
    });

    test('用户手动皮肤（无包驱动标记）：变身不冲掉', () async {
      port.activeSkinId = 'blue-sky'; // 外观页手动应用后的状态
      await gateway.applyUi(builtinPackManifest);
      expect(port.restoreCalls, 0);
      expect(port.activeSkinId, 'blue-sky');
    });

    test('未导入皮肤：中文拒绝、布局零副作用', () async {
      TransformUiRuntime.homeLayoutKey.value = 'ds';
      await expectLater(
        gateway.applyUi(_pack(id: 'sk', layout: 'ds', theme: 'skin:ghost')),
        throwsA(
          predicate(
            (e) => e is TransformUiException && '$e'.contains('未导入'),
          ),
        ),
      );
      expect(TransformUiRuntime.homeLayoutKey.value, 'ds');
      expect(port.activeSkinId, '');
    });

    test('未登记布局键 / 主题键：中文拒绝', () async {
      await expectLater(
        gateway.applyUi(_pack(id: 'x', layout: 'nope')),
        throwsA(
          predicate(
            (e) => e is TransformUiException && '$e'.contains('未登记'),
          ),
        ),
      );
      await expectLater(
        gateway.applyUi(_pack(id: 'x', theme: 'weird')),
        throwsA(
          predicate(
            (e) => e is TransformUiException && '$e'.contains('未登记'),
          ),
        ),
      );
    });
  });

  group('TransformManager 界面步', () {
    late MemoryTransformKv kv;
    late TransformSettingsStore settings;
    late TransformMarketBinding binding;
    late _FakeUiGateway ui;
    late TransformManager manager;

    // 注意：三份清单是 final（非 const）顶层变量，此处不得写 const
    // 列表（Dart 常量表达式不接受 final 变量引用）。
    final packs = [builtinPackManifest, emptyPackManifest, dsPackManifest];

    TransformManager buildManager() => TransformManager(
          kv: kv,
          settings: settings,
          marketBinding: binding,
          iconSwitcher: _FakeIconSwitcher(),
          gateway: DsCoreGateway(),
          marketSwitcher: (pack) async {},
          knownPacks: packs,
          uiGateway: ui,
        );

    setUp(() async {
      kv = MemoryTransformKv();
      settings = TransformSettingsStore(kv: kv);
      await settings.switchTo(builtinPackManifest.settings);
      binding = TransformMarketBinding();
      ui = _FakeUiGateway();
      manager = buildManager();
      TransformUiRuntime.homeLayoutKey.value = 'builtin';
    });

    test('切 DS 包：界面步执行、账本落 ds、设置进 ds 账', () async {
      await manager.applyPack(dsPackManifest);
      expect(ui.calls, ['ds']);
      expect(TransformUiRuntime.homeLayoutKey.value, 'ds');
      expect(manager.activePackId, 'ds');
      expect(settings.activeNamespace, 'ds');
      expect(manager.journal?.activePackId, 'ds');
    });

    test('界面步失败：整单回滚（界面反序回退、账本不动）', () async {
      ui.failOnPackId = 'ds';
      await expectLater(
        manager.applyPack(dsPackManifest),
        throwsA(
          predicate(
            (e) => e is TransformApplyException && '$e'.contains('已整单回滚'),
          ),
        ),
      );
      // 回滚按反序把界面步退回原包
      expect(ui.calls, ['ds', 'builtin']);
      expect(manager.activePackId, builtinPackId);
      expect(settings.activeNamespace, builtinPackId);
      expect(manager.journal, isNull);
    });

    test('账本恢复：新实例按账本重对齐界面', () async {
      await manager.applyPack(dsPackManifest);
      final manager2 = buildManager();
      ui.calls.clear();
      await manager2.restoreFromJournal();
      expect(manager2.activePackId, 'ds');
      expect(ui.calls, ['ds']);
      expect(TransformUiRuntime.homeLayoutKey.value, 'ds');
    });

    test('不传网关（第三段旧装配形态）：界面步跳过、闭环不变', () async {
      final legacy = TransformManager(
        kv: kv,
        settings: settings,
        marketBinding: binding,
        iconSwitcher: _FakeIconSwitcher(),
        gateway: DsCoreGateway(),
        marketSwitcher: (pack) async {},
        knownPacks: packs,
      );
      await legacy.applyPack(emptyPackManifest);
      expect(legacy.activePackId, 'sample');
      expect(TransformUiRuntime.homeLayoutKey.value, 'builtin');
    });
  });
}
