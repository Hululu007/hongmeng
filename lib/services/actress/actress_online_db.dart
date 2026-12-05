import 'package:ds_player/services/plugin_market/market_manager.dart';
import 'package:ds_player/services/plugin_market/market_model.dart';

/// 在线数据库（插件仓库）查找（用户 2026-12-05 17:40 令：数据
/// 库必须有在线导入、各壳按凡人口径对齐——数据库管理里要有
/// 「在线数据库（插件仓库）」一键入口：官方数据库包在线下载 →
/// 进度窗 → 导入激活）。
///
/// 本文件只负责**找包**：数据源就是插件市场同一批来源、同一本
/// 索引（[MarketManager] 的来源集与 merged() 归并），认领判据与
/// 市场改道同源（[fxpIsActressDbDataEntry]）——不新造仓库地址、
/// 不另判一套。下载与导入不在这里：页面层拿到 [MarketOffer] 后
/// 走 [MarketManager.install]（dio 下载＋sha256/peek 校验＋提取
/// data 载荷）→ 既有导入任务链落槽激活，全壳只有这一条数据库
/// 导入实现，本入口不另起炉灶。

/// 查找结论分类：found 之外三类失败面各有中文原因（见
/// [actressOnlineDbLookupReason]），不装空库、不静默失败。
enum ActressOnlineDbLookupKind {
  /// 找到女优库数据库包，offer 可直接交安装链。
  found,

  /// 没有启用的插件仓库来源（来源集为空或全被禁用）。
  noSource,

  /// 索引一份都没拿到且刷新确有失败——网络/仓库不可达。
  fetchFailed,

  /// 索引拿到了，但里面没有女优库数据库包。
  notFound,
}

/// 查找结论（纯值）：found 时 [offer] 非空；其余 [reason] 是
/// 给用户看的中文原因。
class ActressOnlineDbLookup {
  final ActressOnlineDbLookupKind kind;
  final MarketOffer? offer;

  const ActressOnlineDbLookup(this.kind, this.offer);

  bool get found => kind == ActressOnlineDbLookupKind.found && offer != null;

  String get reason => actressOnlineDbLookupReason(kind);
}

/// 失败分类的中文原因（UI 与契约共用一份文案，防两处漂移）。
String actressOnlineDbLookupReason(ActressOnlineDbLookupKind kind) =>
    switch (kind) {
      ActressOnlineDbLookupKind.found => '',
      ActressOnlineDbLookupKind.noSource =>
        '还没有可用的插件仓库来源：请先到插件中心 → 市场里添加或启用'
            '仓库，再回来在线导入。',
      ActressOnlineDbLookupKind.fetchFailed =>
        '插件仓库索引拉取失败（网络不通或仓库暂时不可达），没能查到'
            '在线数据库；请检查网络后重试。',
      ActressOnlineDbLookupKind.notFound =>
        '当前插件仓库里没有女优库数据库包，无法在线导入；可以改用'
            '「导入数据库」选择本地已有的数据库文件。',
    };

/// 纯判定：在市场归并条目里挑女优库数据库包的 offer——认领
/// 只认 [fxpIsActressDbDataEntry]（与市场红绿点判定、安装分发
/// 同一个判据）；归并层已排除下架与卸载隐藏条目，版本择优也
/// 在归并层做完，这里只取首个命中条目的最佳 offer。
MarketOffer? pickActressDbOffer(List<MergedMarketEntry> merged) {
  for (final m in merged) {
    if (fxpIsActressDbDataEntry(m.best.entry)) return m.best;
  }
  return null;
}

/// 纯判定：把查找现场（来源/索引/刷新/命中四面）收成结论分类。
/// 命中永远优先（哪怕刷新失败，缓存索引里有货就用缓存的）；
/// 没来源先于网络失败报（没来源时谈不上拉取）。
ActressOnlineDbLookupKind classifyActressOnlineDbLookup({
  required bool hasEnabledSource,
  required bool anyIndexAvailable,
  required bool anyRefreshFailed,
  required bool found,
}) {
  if (found) return ActressOnlineDbLookupKind.found;
  if (!hasEnabledSource) return ActressOnlineDbLookupKind.noSource;
  if (!anyIndexAvailable && anyRefreshFailed) {
    return ActressOnlineDbLookupKind.fetchFailed;
  }
  return ActressOnlineDbLookupKind.notFound;
}

/// 在线数据库查找编排：加载市场来源 → 刷新启用来源的索引
/// （失败回落缓存，与市场页同口径）→ 归并里认领数据库包。
abstract final class ActressOnlineDb {
  static Future<ActressOnlineDbLookup> lookup() async {
    await MarketManager.ensureLoaded();
    final enabled = MarketManager.sources.where((s) => s.enabled).toList();
    if (enabled.isEmpty) {
      return const ActressOnlineDbLookup(
        ActressOnlineDbLookupKind.noSource,
        null,
      );
    }
    final fails = await MarketManager.refreshAll();
    final offer = pickActressDbOffer(MarketManager.merged());
    final kind = classifyActressOnlineDbLookup(
      hasEnabledSource: true,
      anyIndexAvailable: enabled.any(
        (s) => MarketManager.indexes[s.id] != null,
      ),
      anyRefreshFailed: fails > 0,
      found: offer != null,
    );
    return ActressOnlineDbLookup(kind, offer);
  }
}
