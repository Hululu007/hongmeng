import 'package:ds_player/utils/json_utils.dart';

import 'core_gateway.dart';
import 'transform_icon_switcher.dart';
import 'transform_sub_ecosystem.dart';
import 'transform_ui_gateway.dart';
import 'transform_kv.dart';
import 'transform_market_binding.dart';
import 'transform_pack.dart';
import 'transform_settings_store.dart';

/// 变身失败（中文原因；失败时已整单回滚，账本未动）。
class TransformApplyException implements Exception {
  TransformApplyException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 变身账本（与鸿蒙影视线 S1 的 transform_state.json 同字段）：
/// 哪套包在用、暂存了哪颗芯、桌面别名是哪个、何时变的。
/// 本壳落账介质为变身盒的 'journal' 键（介质差异已在
/// transform_kv.dart 登记，语义逐项同 S1）。
class TransformJournal {
  const TransformJournal({
    required this.activePackId,
    this.stagedKernel,
    required this.iconAlias,
    required this.appliedAtIso,
  });

  final String activePackId;

  /// 暂存内核所属包 id（ds_native 记账形态；无暂存为 null）。
  final String? stagedKernel;
  final String iconAlias;
  final String appliedAtIso;

  Map<String, dynamic> toJson() => {
        'activePackId': activePackId,
        if (stagedKernel != null) 'stagedKernel': stagedKernel,
        'iconAlias': iconAlias,
        'appliedAtIso': appliedAtIso,
      };

  static TransformJournal? fromJson(Object? raw) {
    if (raw == null) return null;
    final map = JsonUtils.parseMap(raw.toString());
    if (map == null) return null;
    final active = map['activePackId']?.toString() ?? '';
    if (active.isEmpty) return null;
    return TransformJournal(
      activePackId: active,
      stagedKernel: map['stagedKernel']?.toString(),
      iconAlias: map['iconAlias']?.toString() ?? '',
      appliedAtIso: map['appliedAtIso']?.toString() ?? '',
    );
  }
}

/// 市场整集切换回调（装配层接 MarketManager.switchSourceSetForPack；
/// 编排层只认清单不认市场实现，测试可注入假实现）。
typedef TransformMarketSwitcher = Future<void> Function(
  TransformPackManifest pack,
);

/// 变身切换编排（清单 K2；编排顺序与回滚口径与鸿蒙影视线 S1 同构）：
/// 校验清单 → 验芯＋暂存 → 设置换账 → 界面切换（首页脸＋皮肤，
/// 第四段接通）→ 市场绑定＋整集换源 → 图标切换 → 子生态对齐
/// （S4 接通：miniapp 分账/收起、海阔消费形态）→ 账本最后落字。
/// 中间任何一步失败：按反序把子生态/界面/设置/市场/图标/暂存
/// 全部退回原包，账本一字不动，抛中文原因。
/// 恢复内置＝对内置包跑同一条编排（无特殊通道）。
/// [uiGateway] 为可选注入：地基段的旧装配/旧测试不传时界面步
/// 整体跳过（与第三段行为逐字一致）；生产装配恒传。
/// [subEcosystemGateway] 同理：不传时子生态步整体跳过，
/// 生产装配恒传（子生态消费件见 transform_sub_ecosystem.dart）。
class TransformManager {
  TransformManager({
    required TransformKv kv,
    required TransformSettingsStore settings,
    required TransformMarketBinding marketBinding,
    required TransformIconSwitcher iconSwitcher,
    required CoreGateway gateway,
    required TransformMarketSwitcher marketSwitcher,
    required List<TransformPackManifest> knownPacks,
    TransformUiGateway? uiGateway,
    TransformSubEcosystemGateway? subEcosystemGateway,
  })  : _kv = kv,
        _settings = settings,
        _marketBinding = marketBinding,
        _iconSwitcher = iconSwitcher,
        _gateway = gateway,
        _marketSwitcher = marketSwitcher,
        _knownPacks = knownPacks,
        _uiGateway = uiGateway,
        _subEcosystemGateway = subEcosystemGateway;

  static const _journalKey = 'journal';

  final TransformKv _kv;
  final TransformSettingsStore _settings;
  final TransformMarketBinding _marketBinding;
  final TransformIconSwitcher _iconSwitcher;
  final CoreGateway _gateway;
  final TransformMarketSwitcher _marketSwitcher;
  final List<TransformPackManifest> _knownPacks;
  final TransformUiGateway? _uiGateway;
  final TransformSubEcosystemGateway? _subEcosystemGateway;

  TransformJournal? _journal;

  TransformJournal? get journal => _journal;

  String get activePackId => _journal?.activePackId ?? builtinPackId;

  TransformPackManifest get activePack => packById(activePackId);

  TransformPackManifest packById(String id) => _knownPacks.firstWhere(
        (p) => p.id == id,
        orElse: () => builtinPackManifest,
      );

  /// 读账本（坏账按无账处理＝内置包，不抛）。
  Future<void> loadJournal() async {
    _journal = TransformJournal.fromJson(_kv.get(_journalKey));
  }

  /// 启动恢复：按账本把设置账/界面/市场绑定/图标重新对齐到在用包
  /// （原生别名态本身跨重启持久，此处重对齐是防漂移的保险；
  /// 内核暂存属进程内记账，重启后由下次切换重建，不在此恢复）。
  Future<void> restoreFromJournal() async {
    await loadJournal();
    final pack = activePack;
    await _settings.switchTo(pack.settings);
    await _uiGateway?.applyUi(pack);
    _marketBinding.bind(pack);
    await _marketSwitcher(pack);
    await _iconSwitcher.switchTo(pack);
    await _subEcosystemGateway?.applySubEcosystems(pack);
  }

  Future<void> applyPack(TransformPackManifest pack) async {
    final problems = pack.validate();
    if (problems.isNotEmpty) {
      throw TransformApplyException('变身包清单不合格：${problems.join('；')}');
    }
    final prev = activePack;
    StagedKernel? staged;
    try {
      await _gateway.verifyKernel(pack);
      staged = await _gateway.stageKernel(pack);
      await _settings.switchTo(pack.settings);
      await _uiGateway?.applyUi(pack);
      _marketBinding.bind(pack);
      await _marketSwitcher(pack);
      await _iconSwitcher.switchTo(pack);
      await _subEcosystemGateway?.applySubEcosystems(pack);
    } catch (e) {
      await _rollbackTo(prev);
      throw TransformApplyException('变身失败，已整单回滚：$e');
    }
    _journal = TransformJournal(
      activePackId: pack.id,
      stagedKernel: staged.packId,
      iconAlias: pack.icon.aliasSuffix,
      appliedAtIso: DateTime.now().toIso8601String(),
    );
    await _kv.put(_journalKey, JsonUtils.encode(_journal!.toJson()));
  }

  /// 恢复内置：走同一条编排，无特殊通道。
  Future<void> restoreBuiltin() => applyPack(builtinPackManifest);

  /// 整单回滚：反序退回原包；每步尽力而为互不阻塞，账本不动——
  /// 回滚自身失败也只吞掉，绝不覆盖原始失败原因。
  Future<void> _rollbackTo(TransformPackManifest prev) async {
    try {
      await _subEcosystemGateway?.applySubEcosystems(prev);
    } catch (_) {}
    try {
      await _iconSwitcher.switchTo(prev);
    } catch (_) {}
    try {
      _marketBinding.bind(prev);
      await _marketSwitcher(prev);
    } catch (_) {}
    try {
      await _uiGateway?.applyUi(prev);
    } catch (_) {}
    try {
      await _settings.switchTo(prev.settings);
    } catch (_) {}
    try {
      await _gateway.clearStagedKernel();
    } catch (_) {}
  }
}
