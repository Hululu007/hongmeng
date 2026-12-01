import 'package:ds_player/models/t4/t4.dart';

/// 番茄官方虚拟站登记（鸿蒙番茄一期）。
///
/// 首页（番茄书城）的卡片点进 DS 详情页时，详情链按 siteKey 找源——
/// 三站（小说/漫画/听书）是壳内虚拟站：不落站点表、不进选站弹层与
/// 点播名单，只经 [SiteController.byKey] 的兜底查找可达。区域归属靠
/// category 显式写（小说/漫画/听书），与分区显示批的 site_zone 判据、
/// 详情页音乐接管判据（_isMusicSite）、阅读器类型判据
/// （resolveSourceKind）天然同口径。
abstract final class FanqieSites {
  static const String novelKey = 'fanqie_novel';
  static const String comicKey = 'fanqie_comic';
  static const String audioKey = 'fanqie_audio';

  /// MediaItem.kind → 站 key（book 小说 / manga 漫画 / audio 听书；
  /// video/manju/film 是短剧/漫剧/视频，二期播放链未落，一期不给站）。
  static String? keyForKind(String kind) => switch (kind) {
    'book' => novelKey,
    'manga' => comicKey,
    'audio' => audioKey,
    _ => null,
  };

  static T4Site novel() => T4Site(
    key: novelKey,
    name: '番茄小说',
    api: '',
    category: '小说',
    sourceType: 'fanqie',
  );

  static T4Site comic() => T4Site(
    key: comicKey,
    name: '番茄漫画',
    api: '',
    category: '漫画',
    sourceType: 'fanqie',
  );

  static T4Site audio() => T4Site(
    key: audioKey,
    name: '番茄听书',
    api: '',
    category: '听书',
    sourceType: 'fanqie',
  );

  static T4Site? byKey(String? key) => switch (key) {
    novelKey => novel(),
    comicKey => comic(),
    audioKey => audio(),
    _ => null,
  };
}
