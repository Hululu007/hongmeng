/// 版本比较单点（DS 内核对齐第一段，清单 D7/D8 · 落点 L3）。
///
/// 官方 1.2.6 修过「构建后缀版本号误判更新」（逆向档案 §四/§七-7）：
/// 形如 `1.2.7-jlmod` 的版本，第三段 `7-jlmod` 按旧逻辑 int 解析失败
/// 落 0，整版被误判成 `1.2.0`——后缀版与无后缀版互判皆错，市场
/// 「有更新」与 minApp 最低版本判定（同一函数）一起受累。
///
/// 本 helper 为全仓唯一比较口径：先剥构建后缀（首个 `-` 起整段丢弃，
/// 与官方修复同义），再按 `.` 分段逐段数字比较；非数字段按 0、缺段
/// 按 0。PluginCenter.compareVersions 与 IdjPluginManifest
/// .compareVersions 均委托至此，不许再各写一份。
abstract final class VersionCompare {
  /// 剥构建后缀：`1.2.7-jlmod` → `1.2.7`；无后缀原样（首尾空白先裁）。
  static String stripBuildSuffix(String v) {
    final t = v.trim();
    final i = t.indexOf('-');
    return i < 0 ? t : t.substring(0, i).trim();
  }

  /// 剥后缀后的数字段（非数字段按 0）。
  static List<int> segments(String v) => stripBuildSuffix(v)
      .split('.')
      .map((s) => int.tryParse(s.trim()) ?? 0)
      .toList();

  /// 返回 -1/0/1（a<b / a==b / a>b），段数不等时缺段按 0 补齐。
  static int compare(String a, String b) {
    final sa = segments(a);
    final sb = segments(b);
    final n = sa.length > sb.length ? sa.length : sb.length;
    for (var i = 0; i < n; i++) {
      final x = i < sa.length ? sa[i] : 0;
      final y = i < sb.length ? sb[i] : 0;
      if (x != y) return x < y ? -1 : 1;
    }
    return 0;
  }
}
