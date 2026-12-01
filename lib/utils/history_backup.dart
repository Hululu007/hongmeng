import 'package:ds_player/utils/box_backup.dart';

/// 观看历史崩溃兜底备份（SiteBackup 同款第三层防护）。
///
/// 背景（2026-09-26 用户实锤）：强杀 app 后观看历史整箱清空——history 是
/// 写频最高的 box（播放中每 5 秒 record 一次），强杀撞上写盘即损坏，而
/// hive_ce 对损坏 box 的自恢复 = 整箱清空（"Recovering corrupted box."），
/// `_openSafe` 隔离层接不住这种静默恢复（open 不抛异常）。site box 有三层
/// 防护，history 此前一层都没有。
///
/// G2（BACKUP-RESTORE-DESIGN §四）收敛为 BoxBackup 通用层实例：本文件保留
/// 为门面（对外 API 与全部调用点不动），实现语义逐行等价——JSON 原子写、
/// 串行化、空箱不拍、discard 清空闭环、box 空且备份在时整箱还原；节流
/// 在调用方（HistoryService._maybeBackup 60s），实例不配 throttle。
abstract final class HistoryBackup {
  static final BoxBackup _impl = BoxBackup('history');

  /// 拍快照（fire-and-forget；内部串行化防并发写竞争）
  static void save() => _impl.save();

  /// 测试钩子：等待串行化队列排空
  static Future<void> flush() => _impl.flush();

  /// history box 为空时的恢复数据；null = 无可用备份（同步读——启动链
  /// 在 HistoryService 注册前调用，service.onInit._load 才能读到恢复态）
  static Map<dynamic, dynamic>? loadEntries() => _impl.loadEntries();

  /// box 空且备份有数据 → 整箱还原（hive_ce 静默清空 / _openSafe 隔离重建
  /// 后走此路）。返回还原条数（0 = 无需恢复）。Box.putAll 内存态同步生效
  /// （写盘异步），随后 HistoryService.onInit._load 即可读到。
  static int restoreIfNeeded() => _impl.restoreIfNeeded();

  /// 用户清空语义（HistoryService.clear / 删至最后一条）：同步作废备份，
  /// 防「清空后下次启动整箱复活」
  static void discard() => _impl.discard();
}
