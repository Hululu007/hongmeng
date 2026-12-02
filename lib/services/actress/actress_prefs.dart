import 'package:get/get.dart';

import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_key.dart' show SettingBoxKey;

/// 演员库名单排序（设置页与名单查询共用同一口径）。
enum ActressRosterSort {
  /// 作品多在前（默认，与此前写死口径一致）。
  worksDesc,

  /// 按姓名排序。
  nameAsc,
}

/// 演员库设置项（模块设置页的开关账）：Rx 镜像＋设置箱落盘
/// 双写——壳内演员库主页是常驻页，只落盘不发信号的话改完开关
/// 回到主页不会生效（全仓「普通 Pref 控制常驻页显隐必失效」
/// 的既定坑），故每项都是 Rx 值、页面订阅即时联动，进程重启
/// 时从设置箱回读初值。与模块显隐账 [ModuleVisibility] 同范式
/// （那张账在 actress_module_manager.dart，本文件只管演员库
/// 自有设置项，不重复收口）。
abstract final class ActressPrefs {
  /// 在线内容参与合并开关（键 actressOnlineEnabled 不变，
  /// 2026-12-02 合并批改口径）：开＝在线源参与名单/分类/作品/
  /// 搜索的合并展示；关＝合并层跳过在线源、纯本地。
  static final RxBool onlineEnabled = RxBool(
    GStorage.setting.get(SettingBoxKey.actressOnlineEnabled) != false,
  );

  /// 名单排序当前值。
  static final Rx<ActressRosterSort> rosterSort = Rx<ActressRosterSort>(
    _readRosterSort(),
  );

  static ActressRosterSort _readRosterSort() {
    final raw = GStorage.setting.get(SettingBoxKey.actressRosterSort);
    return raw == ActressRosterSort.nameAsc.name
        ? ActressRosterSort.nameAsc
        : ActressRosterSort.worksDesc;
  }

  static void setOnlineEnabled(bool value) {
    onlineEnabled.value = value;
    GStorage.setting.put(SettingBoxKey.actressOnlineEnabled, value);
  }

  static void setRosterSort(ActressRosterSort value) {
    rosterSort.value = value;
    GStorage.setting.put(SettingBoxKey.actressRosterSort, value.name);
  }
}
