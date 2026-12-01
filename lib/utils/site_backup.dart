import 'package:ds_player/utils/box_backup.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_key.dart';

/// 站点配置崩溃兜底备份（独立于 hive 的第三层防护）。
///
/// 背景（CLAUDE.md「hive_ce 对写坏 box 的自恢复」）：native crash 杀进程时若
/// 正卡在 hive 写盘，box 文件损坏 → 启动被清空。已有 setting-box 快照链存在
/// 两个洞：① 电视地址等非 sites 键的写入不触发快照；② 快照与数据同为 hive，
/// 写 setting 时崩溃则备份同亡。本层用 JSON 原子写（临时文件 + rename）：任意
/// 时刻崩溃，文件要么旧版要么新版，永不半截。覆盖 site box 整箱 +
/// customLiveUrl（setting 键）。
///
/// G2（BACKUP-RESTORE-DESIGN §四）收敛为 BoxBackup 实例：本文件保留为门面
/// （对外 API 与调用点不动）。特有语义两条由参数承载：① customLiveUrl 以
/// 附带键进 payload 顶层；② **空箱也拍**——site 的「箱空即还原」链要求用户
/// 删光全部源后备份同步为空，否则旧备份会把删掉的源复活回来。
abstract final class SiteBackup {
  static final BoxBackup _impl = BoxBackup(
    'site',
    snapshotEmpty: true,
    extra: () => {
      'customLiveUrl':
          (GStorage.setting.get(SettingBoxKey.customLiveUrl) ?? '').toString(),
    },
  );

  /// 拍快照（fire-and-forget；内部串行化防并发写竞争）
  static void save() => _impl.save();

  /// 测试钩子/退出前排空：等待串行化队列排空
  static Future<void> flush() => _impl.flush();

  /// 测试隔离用：作废备份文件与排队快照（与 HistoryBackup.discard 同款）
  static void discard() => _impl.discard();

  /// site box 为空时的恢复数据；null = 无可用备份
  static ({Map<dynamic, dynamic> site, String customLiveUrl})? load() {
    final raw = _impl.loadRaw();
    if (raw == null || raw['entries'] is! Map) return null;
    return (
      site: Map<dynamic, dynamic>.from(raw['entries'] as Map),
      customLiveUrl: raw['customLiveUrl']?.toString() ?? '',
    );
  }
}
