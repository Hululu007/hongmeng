import 'package:ds_player/utils/json_utils.dart';

import 'transform_kv.dart';
import 'transform_market_binding.dart';

/// 已装插件按包分账本（清单 K6，用户定版：只隔离不删除）。
///
/// 键＝[TransformMarketBinding.installedLedgerKey]（`installed@<包id>`，
/// 与鸿蒙影视线 S1 同键形），值＝该包名下装过的市场条目 id 的 JSON
/// 数组。装插件时记进**当前包**的账；切包只换看哪本账，他包的账
/// 原样留存、不删一条。条目的真实安装态仍由各装载器注册表探测
/// （MarketManager.probeLocal 口径不变）——本账是变身维度的归属账，
/// 回答「这条是在哪套包下装的」，不是第二份安装态真相。
class TransformInstalledLedger {
  TransformInstalledLedger({
    TransformKv? kv,
    required String Function() activePackId,
  })  : _kv = kv ?? HiveTransformKv(),
        _activePackId = activePackId;

  final TransformKv _kv;
  final String Function() _activePackId;

  List<String> entriesOf(String packId) {
    final raw =
        _kv.get(TransformMarketBinding.installedLedgerKey(packId))?.toString();
    if (raw == null || raw.isEmpty) return const [];
    final list = JsonUtils.parseList(raw);
    if (list == null) return const [];
    return list.map((e) => e.toString()).toList();
  }

  /// 当前包账里是否有此条目。
  bool isActiveEntry(String entryId) =>
      entriesOf(_activePackId()).contains(entryId);

  /// 记一笔到当前包的账（去重；已在账不重复记）。
  Future<void> recordInstalled(String entryId) async {
    final packId = _activePackId();
    final entries = entriesOf(packId);
    if (entries.contains(entryId)) return;
    entries.add(entryId);
    await _kv.put(
      TransformMarketBinding.installedLedgerKey(packId),
      JsonUtils.encode(entries),
    );
  }
}
