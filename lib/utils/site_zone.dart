import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/utils/source_kind.dart';

/// 内容区域（多源合映「源按区分显示」批，规格单第三之二节；用户 2026-12-01
/// 17:57 定版）：影视/小说/听书/漫画源必须区分，哪个区域只显示哪个
/// 区域的源。本文件是区域判据的唯一单点——一切选源面（选站弹层各
/// 入口、详情页换源）都走这里，不许各入口自拼 category 判定。
///
/// 判据基座是 [siteCategoryOf]（category 字面优先、源名标签兜底），
/// legado 源与蜘蛛源同判据一视同仁（legado 建行时 category 已按
/// bookSourceType 显式写 小说/听书/漫画，与蜘蛛源同表同口径）。
enum SiteZone { video, novel, audio, comic }

/// 听书（音乐）区判定：与 detail_controller._isMusicSite 同口径——
/// category ∈ {音乐, 听, 听书} 或源名带 [听] 标签。_isMusicSite 管
/// 播放接管、本函数管列表可见性，两边判定式必须保持一致（红线 R8
/// 的双口径是「用途」双轨，不是判定式双轨）。
bool isAudioSite(T4Site site) =>
    const {'音乐', '听', '听书'}.contains(site.category.trim()) ||
    site.name.contains('[听]');

/// 源所属区域（互斥归一：一个源只归一个区）：
/// - 听书优先于 category 字面（[听] 标签源即使 category 写影视，
///   按 _isMusicSite 口径也是音乐源，归听书区不在影视区露）；
/// - 小说 → 小说区；漫画/图片 → 漫画区（图片源随漫画类，与
///   resolveSourceKind 同口径）；
/// - 其余（影视/短剧/动漫/未知类别与缺省）→ 影视区（影视区收
///   影视＋短剧，与 siteCategoryOf 缺省归影视一致）。
SiteZone siteZoneOf(T4Site site) {
  if (isAudioSite(site)) return SiteZone.audio;
  return switch (siteCategoryOf(site)) {
    '小说' => SiteZone.novel,
    '漫画' || '图片' => SiteZone.comic,
    _ => SiteZone.video,
  };
}

/// 源是否属于某区域（选源面过滤谓词）
bool siteInZone(T4Site site, SiteZone zone) => siteZoneOf(site) == zone;

/// 区域展示名（弹层作用域徽标用）
String siteZoneLabel(SiteZone zone) => switch (zone) {
      SiteZone.video => '影视',
      SiteZone.novel => '小说',
      SiteZone.audio => '听书',
      SiteZone.comic => '漫画',
    };

/// 区内可切源名单（空区不弹判据）：在 [sites]（调用方传弹层同基集
/// activeSites）内按区域＋可选额外作用域过滤，保序。结果为空 =
/// 该区域没有源，入口不得弹列表（规格单第三之二节）。
List<T4Site> sitesInZone(
  List<T4Site> sites,
  SiteZone zone, {
  bool Function(T4Site)? also,
}) =>
    sites
        .where((s) => siteInZone(s, zone) && (also == null || also(s)))
        .toList();
