/// 番茄条目点击分发（首页/搜索共用）。
///
/// 小说 → 番茄小说详情页（凡人 DetailPage 形态，起读经 detail
/// 路由 autoReader）；漫画 → DS 详情页（番茄虚拟站接既有漫画链）；
/// 听书 → 番茄听书详情页（凡人口径：书详情＋点章经音乐链
/// 起播＋胶囊承接，2026-12-02 换面，原借道 DS 通用视频详情
/// 页的形态已退役）；播放类（短剧/漫剧/影视）→ 番茄短剧
/// 详情页（选集 + 全屏流播放，2026-12-02 真机首验修复接通，
/// 原「二期接入」提示已摘）。
library;

import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/fanqie/media_item.dart';
import '../../models/t4/t4.dart';
import '../../router/app_pages.dart';
import '../../services/fanqie/fanqie_sites.dart';
import '../detail/detail_controller.dart' show DetailArgs;
import 'fanqie_audio_detail_page.dart';
import 'fanqie_drama_detail_page.dart';
import 'fanqie_novel_detail_page.dart';

void openFanqieItem(BuildContext context, MediaItem item) {
  // 短剧/漫剧/影视：进番茄短剧详情页（seriesId 口径与凡人
  // SeriesDetailPage 入口一致：item.seriesId ?? item.id）。
  if (item.kind == 'video' || item.kind == 'manju' || item.kind == 'film') {
    Get.to<void>(
      () => FanqieDramaDetailPage(
        seriesId: item.seriesId ?? item.id,
        kind: item.kind,
        title: item.title,
        cover: item.cover,
      ),
    );
    return;
  }
  // 听书：进番茄听书详情页（不进 DS 通用详情页——那是视频
  // 详情形态，页首 16:9 播放区与凡人听书面不符）。
  if (item.kind == 'audio') {
    Get.to<void>(
      () => FanqieAudioDetailPage(
        bookId: item.id,
        title: item.title,
        cover: item.cover,
      ),
    );
    return;
  }
  // 小说：进番茄小说详情页（凡人 DetailPage 形态：页头/简介/
  // 目录/书评/书架丸，2026-12-02 移植批；起读经 detail 路由
  // autoReader 直进阅读器。漫画全屏形态与小说阅读路由不同构，
  // 仍走下方 DS 详情链）。
  if (item.kind == 'book') {
    Get.to<void>(
      () => FanqieNovelDetailPage(
        bookId: item.id,
        title: item.title,
        cover: item.cover,
      ),
    );
    return;
  }
  final siteKey = FanqieSites.keyForKind(item.kind);
  if (siteKey == null) {
    // 余下的未知 kind 没有可达页面：静默不跳（不假跳、不弹二期文案）。
    return;
  }
  Get.toNamed(
    Routes.detail,
    arguments: DetailArgs(
      siteKey: siteKey,
      vod: T4Vod(
        vodId: item.id,
        vodName: item.title,
        vodPic: item.cover,
        vodRemarks: item.ep,
      ),
    ),
  );
}
