import 'dart:collection' show LinkedHashMap;

import 'package:ds_player/utils/json_utils.dart';

/// py 源结果缓存（docs/infra/IMAGE-PY-PERF-DEV-PLAN.md T15）：同源同法同参的
/// home/homeVod/category(前3页) 结果短 TTL 记忆——回看秒开、第二次起
/// 零引擎调用（引擎 CPU 重活压到「首次进入才发生」）。
///
/// - key：D5 指纹公式的明文形态 `sourceKey ␟ method ␟ argsJson`（组合
///   等价于 sha1 摘要且可按源前缀扫描；sourceKey 即 loadSource 返回的
///   sha256 key，已含源内容哈希 → 源更新后 key 自然变化，无需版本管理。
///   与 T12 合并等待共用此语义）
/// - TTL：home = 5min，其余（category 等）= 60s
/// - 容量：每源最近 20 条（超限逐最旧，全局插入序）
/// - 失效：数据重置场景（换源/切分类/切筛选/下拉刷新）由调用方
///   [invalidate] 按源清空
abstract final class PyResultCache {
  static const _ttlCategory = Duration(seconds: 60);
  static const _ttlHome = Duration(minutes: 5);
  static const _maxPerSource = 20;

  /// key 组成分隔符（\x1f 不会出现在合法组成里，便于按源前缀扫描）
  static const _sep = '\x1f';

  static final LinkedHashMap<String, ({dynamic value, DateTime at})> _store =
      LinkedHashMap();

  /// D5 语义的组合 key（明文，可按源前缀失效/逐出）
  static String keyOf(String sourceKey, String method, List<dynamic> args) =>
      '$sourceKey$_sep$method$_sep${JsonUtils.encode(args)}';

  /// 命中返回缓存值，未命中/过期返回 null。缓存值原样返回，调用方
  /// （PySpiderClient）负责拷贝，防下游改动污染缓存。[isHome] 用 home 的长 TTL。
  static dynamic get(String key, {bool isHome = false}) {
    final e = _store[key];
    if (e == null) return null;
    final ttl = isHome ? _ttlHome : _ttlCategory;
    if (DateTime.now().difference(e.at) > ttl) {
      _store.remove(key);
      return null;
    }
    // 命中移尾（LRU 热度，仅全局序，粗粒度足够）
    _store[key] = _store.remove(key)!;
    return e.value;
  }

  static void put(String sourceKey, String key, dynamic value) {
    _store.remove(key);
    _store[key] = (value: value, at: DateTime.now());
    _trimSource(sourceKey);
  }

  /// 每源最多 [_maxPerSource] 条：从最旧端找该源条目逐出
  static void _trimSource(String sourceKey) {
    final prefix = '$sourceKey$_sep';
    var count = 0;
    for (final k in _store.keys) {
      if (k.startsWith(prefix)) count++;
    }
    while (count > _maxPerSource) {
      String? oldest;
      for (final k in _store.keys) {
        if (k.startsWith(prefix)) {
          oldest = k;
          break;
        }
      }
      if (oldest == null) break;
      _store.remove(oldest);
      count--;
    }
  }

  /// 按源清空（切源/切分类/切筛选/下拉刷新时调用）
  static void invalidate(String sourceKey) {
    final prefix = '$sourceKey$_sep';
    _store.removeWhere((k, _) => k.startsWith(prefix));
  }
}
