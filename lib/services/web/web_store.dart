import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/utils/storage.dart';

/// Web 源桥存储（docs/web/WEB-SOURCE-DESIGN.md §4.5）：
/// Hive `webStore` box，key = `<siteKey>::<ns>::<k>`（siteKey 强制前缀做源
/// 隔离，ns 是页面侧二级命名空间，标杆源用法 fm.cache.get(k, 'bili')）。
/// 值为字符串原样——页面侧 JSON 序列化自决，桥层不解释。
/// 另承载 WebVodRegistry 持久层（`__vod__::` 前缀键，与页面 ns 天然隔离——
/// 页面 keys() 的前缀过滤不会列到它）。
/// 断言域：GStorage.webStore 经 GStorage._openSafe 开箱（损坏隔离自愈）。
class WebStore {
  WebStore._();

  static String _k(String siteKey, String ns, String key) =>
      '$siteKey::${ns.isEmpty ? siteKey : ns}::$key';

  static Future<String?> get(String siteKey, String ns, String key) async {
    final v = GStorage.webStore.get(_k(siteKey, ns, key));
    return v?.toString();
  }

  static Future<void> set(
    String siteKey,
    String ns,
    String key,
    String value,
  ) async {
    await GStorage.webStore.put(_k(siteKey, ns, key), value);
  }

  static Future<void> remove(String siteKey, String ns, String key) async {
    await GStorage.webStore.delete(_k(siteKey, ns, key));
  }

  /// 列命名空间下全部 key（剥掉 `<siteKey>::<ns>::` 前缀后的裸 key）
  static List<String> keys(String siteKey, String ns) {
    final prefix = '$siteKey::${ns.isEmpty ? siteKey : ns}::';
    return GStorage.webStore.keys
        .whereType<String>()
        .where((k) => k.startsWith(prefix))
        .map((k) => k.substring(prefix.length))
        .toList();
  }

  // ============ WebVodRegistry 持久层（历史/收藏重启重进兜底） ============

  static const _vodPrefix = '__vod__::';
  static const _maxVods = 128;

  static String _vodKey(String siteKey, String vodId) =>
      '$_vodPrefix$siteKey::$vodId';

  static Map<String, dynamic> _vodToMap(T4Vod v) => {
    'vod_id': v.vodId,
    'vod_name': v.vodName,
    'vod_pic': v.vodPic,
    'vod_remarks': v.vodRemarks,
    'vod_content': v.content,
    'vod_year': v.year,
    'vod_area': v.area,
    'vod_lang': v.lang,
    'vod_actor': v.actor,
    'vod_director': v.director,
    'vod_class': v.vodClass,
    'vod_score': v.score,
    'vod_play_from': v.playFrom,
    'vod_play_url': v.playUrl,
    'vod_tag': v.vodTag,
  };

  static void putVod(String siteKey, T4Vod vod) {
    GStorage.webStore.put(_vodKey(siteKey, vod.vodId), _vodToMap(vod));
    // 持久层 LRU：hive keys 保插入序（重写键移到末尾），超限删最旧
    final vodKeys = GStorage.webStore.keys
        .whereType<String>()
        .where((k) => k.startsWith(_vodPrefix))
        .toList();
    final overflow = vodKeys.length - _maxVods;
    for (var i = 0; i < overflow; i++) {
      GStorage.webStore.delete(vodKeys[i]);
    }
  }

  static T4Vod? getVod(String siteKey, String vodId) {
    final raw = GStorage.webStore.get(_vodKey(siteKey, vodId));
    if (raw is! Map) return null;
    final vod = T4Vod.fromJson(raw);
    return vod.vodId.isEmpty ? null : vod;
  }
}
