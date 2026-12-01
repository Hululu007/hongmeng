/// 番茄条目点击分发（首页/搜索共用）。
///
/// 可消费三类（小说/漫画/听书）→ DS 详情页（番茄虚拟站接既有
/// 阅读/漫画/音乐接管链）；播放类（短剧/漫剧/视频）二期接入，
/// 一期点按只给中文提示，不假跳。
library;

import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/fanqie/media_item.dart';
import '../../models/t4/t4.dart';
import '../../router/app_pages.dart';
import '../../services/fanqie/fanqie_sites.dart';
import '../detail/detail_controller.dart' show DetailArgs;

void openFanqieItem(BuildContext context, MediaItem item) {
  final siteKey = FanqieSites.keyForKind(item.kind);
  if (siteKey == null) {
    SmartDialog.showToast('短剧 / 漫剧播放将在二期接入');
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
        vodRemarks: item.status,
      ),
    ),
  );
}
