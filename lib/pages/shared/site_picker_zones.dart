import 'package:ds_player/models/t4/t4.dart';

/// 选站弹层分区与透视卡的共享常量/纯函数（多源合映规格单第四节，
/// 2026-12-01 第三批）：弹层本体（site_picker_sheet）与列表区组件
/// （site_picker_list_area）共用，单测直接对本文件断言。

/// 计数口径开关：true = 标题行计数显示**当前区**的数量（区内总数，
/// 筛选时追加「· 匹配 M」）；false = 回 DS 原全量口径（作用域总数）。
/// 用户尚未定版（V3 遗留未定项），暂按 true 实现——将来切换口径
/// 只改这一处常量（LOG.md 第三批段有标注）。
const bool kSitePickerCountByZone = true;

/// 分区页序：0 = 扩展区，1 = 导入区。
const int kSitePickerZonePlugin = 0;
const int kSitePickerZoneImport = 1;

/// 分区翻页动画：280ms 横向滑动（用户定版口径——新区滑入、旧区
/// 滑出、像翻书页）。**严禁 rotateY 立方体**（用户 2026-11-24 已
/// 废止该形态），PageView 默认横滑即此形态，不加任何 3D 变换。
const Duration kSitePickerZoneFlipDuration = Duration(milliseconds: 280);

/// 透视卡每行张数（定版形态：每行三张，一站一卡）。
const int kSitePickerPerspectivePerRow = 3;

/// 透视卡横/纵间距（与 site_picker_list_area 的 delegate 对账）。
const double kSitePickerPerspectiveSpacing = 8;
const double kSitePickerPerspectiveMainSpacing = 10;

/// 透视卡站名区高度：封面下间距 4 + 站名至多两行（12px/1.2 行高
/// ≈ 29）+ 底部留白，与 site_picker_list_area 的卡内布局对账。
const double kSitePickerPerspectiveNameZone = 42;

/// 透视卡单卡高度：宽按三列均分，封面 16:9，叠站名区。
double sitePickerPerspectiveCardExtent(double contentWidth) {
  final cardWidth =
      (contentWidth - kSitePickerPerspectiveSpacing * 2) /
          kSitePickerPerspectivePerRow;
  return cardWidth * 9 / 16 + kSitePickerPerspectiveNameZone;
}

/// 打开弹层自动定位当前源用：透视网格主轴步长 = 卡高 + 纵间距
/// （与 sitePickerItemStride 同职责，改 delegate 必须同步这里）。
double sitePickerPerspectiveStride(double contentWidth) =>
    sitePickerPerspectiveCardExtent(contentWidth) +
    kSitePickerPerspectiveMainSpacing;

/// 名单按来源分区（纯函数）：plugin = [isPlugin] 命中（弹层传
/// SiteController.isPluginSite，即 pluginSiteKeys 键集判据），
/// imported = 其余全部。两边保持入参相对顺序；交集为空、并集
/// 恰为入参（不重不漏）。小说/听书/漫画站不经此函数——它们与
/// DS 自带同表合并走原选源路（用户 13:58 口径），本分区只切
/// 选站弹层里的视频站名单。
({List<T4Site> plugin, List<T4Site> imported}) partitionPickerZones(
  List<T4Site> sites,
  bool Function(T4Site site) isPlugin,
) {
  final plugin = <T4Site>[];
  final imported = <T4Site>[];
  for (final s in sites) {
    (isPlugin(s) ? plugin : imported).add(s);
  }
  return (plugin: plugin, imported: imported);
}

/// 分区是否成立：作用域内至少有一个插件站。扩展区为空 → 整组
/// 分区不显示，列表区回 DS 原四布局形态（零回归）。
bool pickerZonesActive(
  List<T4Site> scoped,
  bool Function(T4Site site) isPlugin,
) =>
    scoped.any(isPlugin);

/// 收藏筛选 tag（用户 2026-12-02「站点收藏添加」）：tag 行里的
/// 伪 tag（不是站名 [xx] 标签、也不是家族 tag），排在「全部」之后。
/// 作用域内无收藏站时不出现在 tag 行（同固定家族 tag 的无命中
/// 隐藏口径：点了只会出空态的 tag 没有存在价值）。
const String kSitePickerFavoriteTag = '收藏';

/// 收藏筛选（纯函数）：从 [sites] 取收藏站，按 [favoriteKeys]
/// 表序（= 收藏时间倒序，SiteController.favoriteSiteKeys 口径）
/// 排列；收藏账里的死条目（key 不在 [sites]，如站点已卸载）自动
/// 不显，同 key 重新装回即按原位复现。
List<T4Site> favoritePickerSites(
  List<T4Site> sites,
  List<String> favoriteKeys,
) {
  final byKey = {for (final s in sites) s.key: s};
  return [
    for (final k in favoriteKeys)
      if (byKey[k] != null) byKey[k]!,
  ];
}

/// 导入区「+」瓦片是否出现（用户 2026-12-02 令：导入区加凡人那种
/// 「+」号导入源）：只在导入区出、且宿主接了导入动作
/// （hasImportAction）时才出——扩展区永不出。瓦片是导入区的固定
/// 首格，站点瓦片全体排在它之后；导入区为空时瓦片独立成格，
/// 不被空态文案顶掉（空区正是用户要点「+」的场景）。
bool pickerImportTileVisible({
  required int zone,
  required bool hasImportAction,
}) =>
    zone == kSitePickerZoneImport && hasImportAction;

/// 分区网格项数 = 站点数 +（瓦片可见时 1）。列表区渲染与弹层
/// 定位共用本口径，改瓦片位置必须同步两处。
int pickerZoneGridItemCount({
  required int zone,
  required int siteCount,
  required bool hasImportAction,
}) =>
    siteCount +
    (pickerImportTileVisible(zone: zone, hasImportAction: hasImportAction)
        ? 1
        : 0);

/// 某站在网格中的下标：瓦片占首格时导入区站点全体后移一格。
/// 弹层 _locateCurrent 按行定位当前源时用——不走本函数推行号，
/// 瓦片落码后当前源定位会偏一行。
int pickerZoneGridIndexOf({
  required int zone,
  required int siteIndex,
  required bool hasImportAction,
}) =>
    siteIndex +
    (pickerImportTileVisible(zone: zone, hasImportAction: hasImportAction)
        ? 1
        : 0);
