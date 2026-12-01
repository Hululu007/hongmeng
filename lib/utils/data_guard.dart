import 'package:ds_player/utils/box_backup.dart';
import 'package:ds_player/utils/history_backup.dart';
import 'package:ds_player/utils/site_backup.dart';

/// 数据防损层（L1）聚合器（BACKUP-RESTORE-DESIGN §四 G3）。
///
/// 全部备份实例的统一拍点：main 的退后台钩子只认这里，实例增减不散改
/// 调用点。site/history 走既有门面（语义特殊），六箱走 BoxBackups 注册表。
abstract final class DataGuard {
  /// 退后台/失焦统一拍快照（fire-and-forget，各实例内部串行化；高频箱
  /// 的节流在此绕过——退后台是无条件拍点）
  static void snapshotAll() {
    SiteBackup.save();
    HistoryBackup.save();
    BoxBackups.snapshotAll();
  }

  /// 退出前同步排空串行化队列（sleep_timer exit(0) / 保底退出前调用）：
  /// 队列里的快照写盘毫秒级，排空再退防丢最后一个节流窗口的写入
  static Future<void> flushAll() async {
    await HistoryBackup.flush();
    await SiteBackup.flush();
    await BoxBackups.flushAll();
  }
}
