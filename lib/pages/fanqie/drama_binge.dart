/// 短剧/漫剧详情页刷剧入口纯判定（2026-12-10 刷剧批）。
///
/// 口径对齐点播详情页 `_showBingePill`（`lib/pages/detail/binge_mode.dart`，
/// 入口 A）减去「视频源/lines」两项——短剧/漫剧无线路概念，有集数即
/// 可刷；开关/TV/横屏三项与点播页一致。成人档不进流：成人档条目点
/// 开走点播详情页，不走本详情页，故本函数不设成人参数。
///
/// 漫剧同样走本详情页（`FanqieDramaDetailPage`，kind=manju）——
/// 视界漫剧本无刷剧流，本批是新增（与视界当前形态的差异，见
/// `REPORT_SHUAJU_DRAMA.md` §七），入口判定与短剧同一份。
///
/// 纯函数：契约测试与 dartvm sim 直测，不依赖 Flutter。
library;

/// 短剧/漫剧详情页是否显示「刷剧 ▶」入口。
bool dramaBingeEntryVisible({
  required bool bingeEnabled,
  required bool isTv,
  required bool isLandscape,
  required bool hasEpisodes,
}) =>
    bingeEnabled && !isTv && !isLandscape && hasEpisodes;
