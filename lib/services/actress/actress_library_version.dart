import 'package:sqflite/sqflite.dart';

/// 女优库版本字段读取（留痕/分流用，自凡人同名文件移植）：库内
/// `schema_meta` 表（key/value）里的 format 等字段。
///
/// **数据库版本门已全拆（用户 2026-11-28 令）**：format_version
/// 缺失、写任意值，都不据此拒收或比对；导入收不收只看结构完整
/// 性。format 值只有一个用途：区分瘦身结构
/// （actress_library_slim）与完整结构，导入与读层据此分流。

/// 完整库 schema_meta 的 format 标识值。
const actressLibraryMetaFormat = 'actress_library';

/// 瘦身库 schema_meta 的 format 标识值（只留头像/封面/剧照/
/// 分类/标签/标题/播放链接的瘦表结构，与完整库并行、互不顶替）。
/// 这个值**参与判定**——导入与读库层靠它（或等价的结构特征）
/// 切换到瘦身口径。
const actressLibrarySlimMetaFormat = 'actress_library_slim';

/// 一个 format 值是不是瘦身库。
bool isSlimActressFormat(String format) =>
    format == actressLibrarySlimMetaFormat;

/// 从一个库里读到的版本信息（读不到的字段为空字符串）。
/// 纯留痕/分流数据，不参与收不收的判定、不上屏显示。
class ActressLibraryVersionInfo {
  const ActressLibraryVersionInfo({
    this.format = '',
    this.formatVersion = '',
    this.coreVersion = '',
    this.libraryVersion = '',
  });

  final String format;
  final String formatVersion;
  final String coreVersion;
  final String libraryVersion;
}

/// 查询函数形态：给一句 SQL 回行（与 SqlImportExecutor.query /
/// sqflite rawQuery 同形状）。
typedef ActressMetaQuery = Future<List<Map<String, Object?>>> Function(
  String sql,
);

/// 从任意查询通道读 schema_meta（表不存在/查不动回全空信息，
/// 不抛错——留痕读不到不挡导入）。
Future<ActressLibraryVersionInfo> readActressLibraryVersion(
  ActressMetaQuery query,
) async {
  try {
    final tables = await query(
      "SELECT name FROM sqlite_master WHERE type='table' "
      "AND name='schema_meta'",
    );
    if (tables.isEmpty) return const ActressLibraryVersionInfo();
    final rows = await query('SELECT key, value FROM schema_meta');
    final map = <String, String>{
      for (final row in rows)
        '${row['key'] ?? ''}': '${row['value'] ?? ''}',
    };
    return ActressLibraryVersionInfo(
      format: map['format'] ?? '',
      formatVersion: map['format_version'] ?? '',
      coreVersion: map['core_version'] ?? '',
      libraryVersion: map['library_version'] ?? '',
    );
  } catch (_) {
    return const ActressLibraryVersionInfo();
  }
}

/// 已打开的库是不是瘦身结构：先认 schema_meta 的 format 标记；
/// 标记缺失时按结构特征兜底（videos 有 category 与 tags 两列、
/// 且没有 video_category 表——完整库恰好相反）。只读探测，
/// 任何异常按非瘦身处理（回落完整库口径）。
Future<bool> isSlimLibraryDb(Database db) async {
  try {
    final info = await readActressLibraryVersion(
      (sql) => db.rawQuery(sql),
    );
    if (info.format.isNotEmpty) return isSlimActressFormat(info.format);
    final cols = await db.rawQuery('PRAGMA table_info(videos)');
    final names = {for (final row in cols) '${row['name'] ?? ''}'};
    if (!names.contains('category') || !names.contains('tags')) {
      return false;
    }
    final tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' "
      "AND name='video_category'",
    );
    return tables.isEmpty;
  } catch (_) {
    return false;
  }
}
