import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/site_zone.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_key.dart';

/// 区域浏览面的「当前源」记忆（小说/听书/漫画各记一个站 key）。
///
/// 与点播的全局当前源分开记账：在小说区切源不许动点播的当前影视
/// 源（分区纪律：各区只认本区源）。落 site box 单键 JSON
/// （{zoneName: siteKey}），与 SiteController 键集同族（同盒、随
/// 备份走），但账归本店——不动 SiteController 门面（门面只增不改
/// 的纪律下，区域当前源不是它的既有语义）。
abstract final class ZoneCurrentSiteStore {
  /// 纯函数：从账面取某区的站 key（无 → null）
  static String? keyIn(Map<String, String> map, SiteZone zone) =>
      map[zone.name];

  /// 纯函数：写回某区的站 key（返回新 map，不改入参）
  static Map<String, String> withKey(
    Map<String, String> map,
    SiteZone zone,
    String siteKey,
  ) =>
      {...map, zone.name: siteKey};

  static Map<String, String> _read() {
    final raw = GStorage.site.get(SiteBoxKey.zoneCurrentSiteKeys);
    if (raw is String && raw.isNotEmpty) {
      final parsed = JsonUtils.parse(raw);
      if (parsed is Map) {
        return {
          for (final e in parsed.entries)
            if (e.key is String && e.value is String)
              e.key as String: e.value as String,
        };
      }
    }
    return const {};
  }

  /// 某区记住的当前源站 key（没记过 → null）
  static String? keyOf(SiteZone zone) => keyIn(_read(), zone);

  /// 记住某区的当前源（区域面内每次切源调用）
  static void setKey(SiteZone zone, String siteKey) {
    final next = withKey(_read(), zone, siteKey);
    GStorage.site.put(SiteBoxKey.zoneCurrentSiteKeys, JsonUtils.encode(next));
  }
}
