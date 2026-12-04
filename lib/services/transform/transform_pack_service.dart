import 'dart:async';

import 'package:flutter/foundation.dart';

import '../plugin_market/market_manager.dart';
import 'core_gateway.dart';
import 'transform_icon_switcher.dart';
import 'transform_installed_ledger.dart';
import 'transform_kv.dart';
import 'transform_manager.dart';
import 'transform_market_binding.dart';
import 'transform_pack.dart';
import 'transform_pack_registry.dart';
import 'transform_settings_store.dart';
import 'transform_sub_ecosystem.dart';
import 'transform_sub_ecosystem_consumers.dart';
import 'transform_ui_gateway.dart';

/// 变身包地基的装配层（DS 内核对齐第三段）：把编排各件接到本壳
/// 真实设施上——设置账/分账本走变身盒、市场整集切换走
/// MarketManager 的按包换键、安装成功钩子在此注册进分账本。
/// main.dart 在 GStorage.init 后调 [init] 一次；页面只认本类，
/// 不许各自拼装编排件（绑定唯一持有口径的装配面）。
class TransformPackService {
  TransformPackService._();

  static bool _ready = false;
  static bool get isReady => _ready;

  /// 本壳已登记的变身包（内置包＋空包自切换闭环＋DS 包为
  /// 内置登记；外部清单导入的包由 [importPackFromText] 追加
  /// 进同一张表——TransformManager 持有本表引用，增删即时
  /// 对编排可见）。
  static final List<TransformPackManifest> knownPacks = [
    builtinPackManifest,
    emptyPackManifest,
    dsPackManifest,
  ];

  /// 内置登记包 id 集（外部导入不得占用，导入校验的保留集）。
  static final Set<String> reservedPackIds = {
    for (final p in [builtinPackManifest, emptyPackManifest, dsPackManifest])
      p.id,
  };

  /// 当前在册的外部导入包 id 集（与 knownPacks 同步维护）。
  static final Set<String> _importedIds = {};

  static bool isImportedPack(String id) => _importedIds.contains(id);

  static late final TransformPackRegistry registry;
  static late final TransformSettingsStore settingsStore;
  static late final TransformMarketBinding marketBinding;
  static late final TransformInstalledLedger installedLedger;
  static late final DsCoreGateway gateway;
  static late final TransformUiGateway uiGateway;
  static late final TransformSubEcosystemGateway subEcosystemGateway;
  static late final TransformManager manager;

  static Future<void> init() async {
    if (_ready) return;
    _ready = true;
    final kv = HiveTransformKv();
    registry = TransformPackRegistry(kv);
    settingsStore = TransformSettingsStore(kv: kv);
    marketBinding = TransformMarketBinding();
    gateway = DsCoreGateway();
    installedLedger = TransformInstalledLedger(
      kv: kv,
      activePackId: () => marketBinding.ownerPackId,
    );
    MarketManager.onEntryInstalled = (entryId) {
      unawaited(installedLedger.recordInstalled(entryId));
    };
    uiGateway = ShellTransformUiGateway();
    subEcosystemGateway = RegistryTransformSubEcosystemGateway([
      MiniAppSubEcosystemConsumer(),
      HikerSubEcosystemConsumer(),
    ]);
    manager = TransformManager(
      kv: kv,
      settings: settingsStore,
      marketBinding: marketBinding,
      iconSwitcher: PlatformTransformIconSwitcher(),
      gateway: gateway,
      uiGateway: uiGateway,
      subEcosystemGateway: subEcosystemGateway,
      marketSwitcher: (pack) => MarketManager.switchSourceSetForPack(
        pack.id,
        seedIndexUrl: pack.market.indexUrl,
        seedDisplayName: pack.market.displayName,
      ),
      knownPacks: knownPacks,
    );
    // 外部导入包读账并入包表（在恢复账本之前：在用包若是导入
    // 包，编排按 id 找包必须先找得到，不许回落内置包顶替）。
    _syncImported(registry.load());
    try {
      await manager.restoreFromJournal();
    } catch (e) {
      // 账本恢复失败不拦启动：按内置包形态继续，账本下次切换重写
      debugPrint('[transform] restoreFromJournal failed: $e');
    }
  }

  static Future<void> applyPack(TransformPackManifest pack) =>
      manager.applyPack(pack);

  static Future<void> restoreBuiltin() => manager.restoreBuiltin();

  /// 子生态当前状态行（变身页如实露出）：装配未就绪时为空表。
  static List<String> subEcosystemStatusLines() =>
      _ready ? subEcosystemGateway.describeStates() : const [];

  /// 把登记册全表同步进包表（导入段按 id 整体替换，内置段
  /// 不动）。
  static void _syncImported(List<TransformPackManifest> imported) {
    knownPacks.removeWhere((p) => _importedIds.contains(p.id));
    _importedIds
      ..clear()
      ..addAll(imported.map((p) => p.id));
    knownPacks.addAll(imported);
  }

  /// 从外部清单文本导入变身包（清单 K1）：解码＋全量校验
  /// （六段＋核心名称必填＋内核协议种凭据门＋id 不撞内置）
  /// 全过才登记进包账并入包表；任一不合格抛 FormatException
  /// 中文原因，包账与包表零变化。返回本次导入/更新的清单列。
  static Future<List<TransformPackManifest>> importPackFromText(
    String source,
  ) async {
    final candidates = TransformPackRegistry.decodeManifests(source);
    final merged = await registry.importManifests(
      candidates,
      reservedIds: reservedPackIds,
    );
    _syncImported(merged);
    return candidates;
  }

  /// 删除一份外部导入的变身包（登记册＋包表同步摘除）。
  /// 正在使用的包拒绝删除（先恢复内置或切换到其它包）。
  static Future<void> removeImportedPack(String id) async {
    if (!_importedIds.contains(id)) return;
    if (manager.activePackId == id) {
      throw StateError('正在使用的变身包不能删除，请先恢复内置或切换到其它包');
    }
    _syncImported(await registry.remove(id));
  }
}
