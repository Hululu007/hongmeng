import 'package:ds_player/common/widgets/vod_card.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:get/get.dart';

/// 点播卡片布局全局控制器（AUDIT §I2/I3）。
///
/// 布局值从 Pref 读、写回 Pref（Pref 仍作持久化层），但消费侧改为 Obx
/// 依赖读取（VodGridSliver/VodLayoutView/home/vod），切布局只重建依赖
/// 处——替代原 `Get.forceAppUpdate()` 全 App（含电视播放器/详情页/阅读器
/// 等常驻页）rebuild 一轮的机制。
///
/// 注意：favorite/history/shelf 三页是独立页内布局键（favCardLayout 等），
/// 各页用页内 Rx 字段自管，不经本控制器。
class VodCardLayoutController extends GetxController {
  static VodCardLayoutController get to => Get.find();

  final layout = vodCardLayoutFromPref(Pref.vodCardLayout).obs;

  void set(VodCardLayout v) {
    if (layout.value == v) return;
    layout.value = v;
    Pref.setVodCardLayout(v.name);
  }
}

/// 惰性单例入口（组件/页面直接消费；permanent 防挂靠临时路由被连带回收）
VodCardLayoutController get vodCardLayout =>
    Get.isRegistered<VodCardLayoutController>()
        ? Get.find<VodCardLayoutController>()
        : Get.put(VodCardLayoutController(), permanent: true);
