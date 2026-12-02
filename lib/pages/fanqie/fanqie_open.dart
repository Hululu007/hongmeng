/// 番茄条目点击分发（首页/搜索共用）。
///
/// 可消费三类（小说/漫画/听书）→ DS 详情页（番茄虚拟站接既有
/// 阅读/漫画/音乐接管链）；播放类（短剧/漫剧/影视）→ 番茄短剧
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
import 'fanqie_drama_detail_page.dart';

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
