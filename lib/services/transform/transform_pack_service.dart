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
import 'transform_settings_store.dart';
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

  /// 本壳已登记的变身包（内置包＋空包自切换闭环＋DS 包；
  /// 后续包从市场核心条目进册时往这里登记）。
  static const List<TransformPackManifest> knownPacks = [
    builtinPackManifest,
    emptyPackManifest,
    dsPackManifest,
  ];

  static late final TransformSettingsStore settingsStore;
  static late final TransformMarketBinding marketBinding;
  static late final TransformInstalledLedger installedLedger;
  static late final DsCoreGateway gateway;
  static late final TransformUiGateway uiGateway;
  static late final TransformManager manager;

  static Future<void> init() async {
    if (_ready) return;
    _ready = true;
    final kv = HiveTransformKv();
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
    manager = TransformManager(
      kv: kv,
      settings: settingsStore,
      marketBinding: marketBinding,
      iconSwitcher: PlatformTransformIconSwitcher(),
      gateway: gateway,
      uiGateway: uiGateway,
      marketSwitcher: (pack) => MarketManager.switchSourceSetForPack(
        pack.id,
        seedIndexUrl: pack.market.indexUrl,
        seedDisplayName: pack.market.displayName,
      ),
      knownPacks: knownPacks,
    );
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
}
