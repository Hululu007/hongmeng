import 'package:flutter/foundation.dart';

import 'transform_pack.dart';

/// 市场归属族口径（与 plugin_market/market_model.dart 的
/// kMarketFamilyHome/kMarketFamilyCommon/kMarketFamilyForeign 同值，
/// 契约测试钉住逐字相等——本文件不反向依赖市场域，常量在此镜像）：
/// 'home'＝多源合映（DS 系）本家、'common'＝通用、'foreign'＝凡人系。

/// 变身包市场段的归属范围：该包市场里能装的条目族集合。
/// 本壳索引无物理段（S1 的 section 在其线是索引物理段），section
/// 在本壳按归属族解释：'ds'＝本家＋通用（即 marketCompatOf 不判
/// familyBlock 的全集）；其它值按族名本身单族解释。
Set<String> familyScopeOf(String section) => switch (section) {
      'ds' => const {'home', 'common'},
      _ => {section},
    };

/// 市场随包绑定（用户定版：市场随包替换非并存）。
///
/// 变身后市场只认当前包的市场段（索引＋归属段），恢复内置即绑回
/// 内置段。本类是绑定的唯一持有者：市场页后续接线时读 [current]
/// 取索引与段，不许在页面里另记一份「现在是哪个市场」。
/// 来源集的整集换键由 MarketManager.switchSourceSetForPack 执行
/// （编排层在 bind 同步调用），本类只持绑定态与分账键。
/// 已装插件按包分账只隔离不删除（用户定版）：分账键就是
/// [installedLedgerKey]，绑定切换只换「看哪本账」，不删任何一本
/// 账里的条目——分账本见 transform_installed_ledger.dart。
class TransformMarketBinding {
  TransformMarketBinding({TransformMarketSpec? initial})
      : _current = initial ?? builtinPackManifest.market,
        _ownerPackId = builtinPackId;

  TransformMarketSpec _current;
  String _ownerPackId;

  final ValueNotifier<TransformMarketSpec> listenable =
      ValueNotifier(builtinPackManifest.market);

  /// 当前绑定的市场段。
  TransformMarketSpec get current => _current;

  /// 当前市场归属的包 id（已装插件分账键的包维）。
  String get ownerPackId => _ownerPackId;

  /// 已装插件分账键：条目记录必须带此键，按包隔离、互不删除。
  /// 键形与鸿蒙影视线 S1 逐字一致（'installed@<包id>'）。
  static String installedLedgerKey(String packId) => 'installed@$packId';

  void bind(TransformPackManifest pack) {
    _current = pack.market;
    _ownerPackId = pack.id;
    listenable.value = pack.market;
  }

  void restoreBuiltin() => bind(builtinPackManifest);
}
