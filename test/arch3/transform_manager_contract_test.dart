import 'dart:io';

import 'package:ds_player/services/transform/core_gateway.dart';
import 'package:ds_player/services/transform/transform_icon_switcher.dart';
import 'package:ds_player/services/transform/transform_kv.dart';
import 'package:ds_player/services/transform/transform_manager.dart';
import 'package:ds_player/services/transform/transform_market_binding.dart';
import 'package:ds_player/services/transform/transform_pack.dart';
import 'package:ds_player/services/transform/transform_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// 记录型假图标切换器：可指定对哪个包抛错。
class _FakeIconSwitcher implements TransformIconSwitcher {
  final List<String> calls = [];
  String? failOnPackId;
  String? currentAlias;

  @override
  Future<void> switchTo(TransformPackManifest pack) async {
    calls.add(pack.id);
    if (pack.id == failOnPackId) {
      throw TransformIconException('图标切换失败（注入）');
    }
    currentAlias = pack.icon.aliasSuffix;
  }
}

/// 变身编排契约（DS 内核对齐第三段·地基五，清单 K1/K2）：
/// - 空包/内置包自切换闭环：六段各就各位、账本最后落字
/// - 任一步失败整单回滚：设置/市场/图标/暂存全退原包、账本不动
/// - 内核门：frb 芯中文拒收、桥级别过高中文拒收、清单不合格先拦
/// - 账本跨实例可读回、启动恢复按账本重对齐
void main() {
  late MemoryTransformKv kv;
  late TransformSettingsStore settings;
  late TransformMarketBinding binding;
  late _FakeIconSwitcher icons;
  late DsCoreGateway gateway;
  late List<String> marketCalls;
  late bool marketFailsOnSample;
  late TransformManager manager;

  TransformManager buildManager() => TransformManager(
        kv: kv,
        settings: settings,
        marketBinding: binding,
        iconSwitcher: icons,
        gateway: gateway,
        marketSwitcher: (pack) async {
          marketCalls.add(pack.id);
          if (marketFailsOnSample && pack.id == 'sample') {
            throw StateError('市场切换失败（注入）');
          }
        },
        knownPacks: kTestPacks,
      );

  setUp(() async {
    kv = MemoryTransformKv();
    settings = TransformSettingsStore(kv: kv);
    await settings.switchTo(builtinPackManifest.settings);
    binding = TransformMarketBinding();
    icons = _FakeIconSwitcher();
    gateway = DsCoreGateway();
    marketCalls = [];
    marketFailsOnSample = false;
    manager = buildManager();
  });

  test('自切换闭环：内置→空包→恢复内置，账本随动', () async {
    await manager.applyPack(emptyPackManifest);
    expect(manager.activePackId, 'sample');
    expect(settings.activeNamespace, 'sample');
    expect(binding.ownerPackId, 'sample');
    expect(icons.currentAlias, 'IconPackAlias');
    expect(marketCalls, ['sample']);
    expect(gateway.stagedKernel?.packId, 'sample');
    expect(manager.journal?.activePackId, 'sample');
    expect(manager.journal?.iconAlias, 'IconPackAlias');

    await manager.restoreBuiltin();
    expect(manager.activePackId, builtinPackId);
    expect(settings.activeNamespace, builtinPackId);
    expect(binding.ownerPackId, builtinPackId);
    expect(icons.currentAlias, 'IconDefaultAlias');
    expect(marketCalls, ['sample', 'builtin']);
    expect(manager.journal?.activePackId, builtinPackId);
  });

  test('图标步失败：整单回滚、账本一字不动', () async {
    await manager.applyPack(emptyPackManifest);
    final journalBefore = manager.journal;
    icons.failOnPackId = builtinPackId;
    await expectLater(
      manager.restoreBuiltin(),
      throwsA(
        predicate(
          (e) => e is TransformApplyException && '$e'.contains('已整单回滚'),
        ),
      ),
    );
    // 退回的仍是空包形态（回滚目标＝失败前的在用包）
    expect(manager.activePackId, 'sample');
    expect(settings.activeNamespace, 'sample');
    expect(binding.ownerPackId, 'sample');
    expect(manager.journal, same(journalBefore));
  });

  test('市场步失败：设置/绑定/暂存全退、账本未落', () async {
    marketFailsOnSample = true;
    await expectLater(
      manager.applyPack(emptyPackManifest),
      throwsA(isA<TransformApplyException>()),
    );
    expect(settings.activeNamespace, builtinPackId);
    expect(binding.ownerPackId, builtinPackId);
    expect(gateway.stagedKernel, isNull);
    expect(manager.journal, isNull);
    expect(kv.get('journal'), isNull);
    // 市场先行一步、回滚再退一步
    expect(marketCalls, ['sample', 'builtin']);
  });

  test('内核门：frb 芯中文拒收且零副作用', () async {
    const frbPack = TransformPackManifest(
      id: 'frbtest',
      name: '番茄芯包',
      version: '1',
      kernel: TransformKernelSpec(
        protocol: TransformKernelProtocol.frb,
        libraryFileName: 'libfqapi_core.so',
        frbContentHash: 123,
      ),
      ui: TransformUiSpec(homeLayoutKey: 'x', themeKey: 'x'),
      market: TransformMarketSpec(
        indexUrl: 'https://example.com/i.json',
        section: 'ds',
      ),
      settings: TransformSettingsSpec(namespace: 'frbtest'),
      icon: TransformIconSpec(
        aliasSuffix: 'IconPackAlias',
        launcherLabel: '测试',
      ),
    );
    await expectLater(
      manager.applyPack(frbPack),
      throwsA(
        predicate(
          (e) =>
              e is TransformApplyException && '$e'.contains('接不了 frb 内核'),
        ),
      ),
    );
    expect(marketCalls, isEmpty);
    expect(icons.calls, isEmpty);
    expect(manager.journal, isNull);
  });

  test('内核门：桥级别高于本壳中文拒收', () async {
    const futurePack = TransformPackManifest(
      id: 'future',
      name: '未来包',
      version: '1',
      kernel: TransformKernelSpec(
        protocol: TransformKernelProtocol.dsNative,
        bridgeApi: 99,
      ),
      ui: TransformUiSpec(homeLayoutKey: 'x', themeKey: 'x'),
      market: TransformMarketSpec(
        indexUrl: 'https://example.com/i.json',
        section: 'ds',
      ),
      settings: TransformSettingsSpec(namespace: 'future'),
      icon: TransformIconSpec(
        aliasSuffix: 'IconPackAlias',
        launcherLabel: '测试',
      ),
    );
    await expectLater(
      manager.applyPack(futurePack),
      throwsA(
        predicate(
          (e) => e is TransformApplyException && '$e'.contains('高于本壳'),
        ),
      ),
    );
  });

  test('清单不合格先拦（核心名称必填）', () async {
    const badPack = TransformPackManifest(
      id: 'bad',
      name: '',
      version: '1',
      kernel: TransformKernelSpec(
        protocol: TransformKernelProtocol.dsNative,
        bridgeApi: 1,
      ),
      ui: TransformUiSpec(homeLayoutKey: 'x', themeKey: 'x'),
      market: TransformMarketSpec(
        indexUrl: 'https://example.com/i.json',
        section: 'ds',
      ),
      settings: TransformSettingsSpec(namespace: 'bad'),
      icon: TransformIconSpec(
        aliasSuffix: 'IconPackAlias',
        launcherLabel: '测试',
      ),
    );
    await expectLater(
      manager.applyPack(badPack),
      throwsA(
        predicate(
          (e) =>
              e is TransformApplyException && '$e'.contains('核心名称不能为空'),
        ),
      ),
    );
    expect(marketCalls, isEmpty);
  });

  test('账本跨实例读回＋启动恢复重对齐', () async {
    await manager.applyPack(emptyPackManifest);
    // 新实例（模拟重启）：同账盒、新各件
    final settings2 = TransformSettingsStore(kv: kv);
    final binding2 = TransformMarketBinding();
    final icons2 = _FakeIconSwitcher();
    final marketCalls2 = <String>[];
    final manager2 = TransformManager(
      kv: kv,
      settings: settings2,
      marketBinding: binding2,
      iconSwitcher: icons2,
      gateway: DsCoreGateway(),
      marketSwitcher: (pack) async => marketCalls2.add(pack.id),
      knownPacks: kTestPacks,
    );
    await manager2.restoreFromJournal();
    expect(manager2.activePackId, 'sample');
    expect(settings2.activeNamespace, 'sample');
    expect(binding2.ownerPackId, 'sample');
    expect(icons2.currentAlias, 'IconPackAlias');
    expect(marketCalls2, ['sample']);
  });

  test('装配层锚点：main 启动接线与实验室入口', () {
    final main = File('lib/main.dart').readAsStringSync();
    expect(main, contains('await TransformPackService.init();'));
    final lab = File('lib/pages/lab/lab_page.dart').readAsStringSync();
    expect(lab, contains("'lab.transform': _openTransform,"));
    expect(lab, contains('TransformPackPage'));
  });
}

/// 测试用包册（与装配层 knownPacks 同内容，避免测试反向依赖装配层
/// 的静态初始化时机）。
const kTestPacks = [builtinPackManifest, emptyPackManifest];
