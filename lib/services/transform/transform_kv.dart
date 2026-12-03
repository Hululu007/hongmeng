import 'package:ds_player/utils/storage.dart';
import 'package:hive_ce/hive.dart' show Box;

/// 变身域的键值接缝：设置双账、变身账本、已装分账共用一只存储。
///
/// 生产实现走 [GStorage.transform] 盒（Hive）；测试可注入
/// [MemoryTransformKv] 离线验编排，不依赖 Hive 初始化。
/// 鸿蒙影视线 S1 用 JSON 文件落账（transform/ 目录）；本壳存储
/// 统一 Hive（备份/恢复/自愈链都挂在盒上），另起文件账会分叉
/// 这条链——落账介质不同、账的语义（命名空间分账/分键）与 S1 同，
/// 差异已在变身包地基报告里登记。
abstract class TransformKv {
  Object? get(String key);
  Future<void> put(String key, Object? value);
  Future<void> delete(String key);
}

/// 生产实现：变身盒。
class HiveTransformKv implements TransformKv {
  HiveTransformKv([Box<dynamic>? box]) : _box = box;

  final Box<dynamic>? _box;

  Box<dynamic> get _effective => _box ?? GStorage.transform;

  @override
  Object? get(String key) => _effective.get(key);

  @override
  Future<void> put(String key, Object? value) => _effective.put(key, value);

  @override
  Future<void> delete(String key) => _effective.delete(key);
}

/// 测试实现：内存表（语义与 Hive 盒一致：put 覆盖、delete 删键）。
class MemoryTransformKv implements TransformKv {
  final Map<String, Object?> values = {};

  @override
  Object? get(String key) => values[key];

  @override
  Future<void> put(String key, Object? value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}
