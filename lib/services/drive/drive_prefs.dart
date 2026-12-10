import 'package:ds_player/utils/storage.dart';

/// 网盘移植专用键值垫片（多源合映规格单第九节存储接缝）：凡人网盘全套
/// 以 SharedPreferences 为后端，DS 无此依赖、存储正统是 Hive 的
/// GStorage。本垫片沿用 `SharedPreferences` 的同名 API（getInstance
/// ＋get/set/remove 子集），让移植代码调用面零改动，后端落
/// GStorage.localCache；值类型与 SP 对齐（String/bool/int/double/
/// List<String>），Hive 原生支持这几类。
///
/// 测试接缝：[debugMemoryOverride] 非空时全走内存表（不碰 Hive）。
class SharedPreferences {
  SharedPreferences._();

  static final SharedPreferences _instance = SharedPreferences._();

  static Future<SharedPreferences> getInstance() async => _instance;

  /// 测试用内存后端（key 前缀隔离由调用方键名自带）。
  static Map<String, Object?>? debugMemoryOverride;

  Object? _read(String key) {
    final mem = debugMemoryOverride;
    if (mem != null) return mem[key];
    return GStorage.localCache.get(key);
  }

  Future<bool> _write(String key, Object? value) async {
    final mem = debugMemoryOverride;
    if (mem != null) {
      if (value == null) {
        mem.remove(key);
      } else {
        mem[key] = value;
      }
      return true;
    }
    if (value == null) {
      await GStorage.localCache.delete(key);
    } else {
      await GStorage.localCache.put(key, value);
    }
    return true;
  }

  String? getString(String key) {
    final v = _read(key);
    return v is String ? v : null;
  }

  Future<bool> setString(String key, String value) => _write(key, value);

  bool? getBool(String key) {
    final v = _read(key);
    return v is bool ? v : null;
  }

  Future<bool> setBool(String key, bool value) => _write(key, value);

  int? getInt(String key) {
    final v = _read(key);
    return v is int ? v : null;
  }

  Future<bool> setInt(String key, int value) => _write(key, value);

  double? getDouble(String key) {
    final v = _read(key);
    return v is num ? v.toDouble() : null;
  }

  Future<bool> setDouble(String key, double value) => _write(key, value);

  List<String>? getStringList(String key) {
    final v = _read(key);
    if (v is List) return [for (final e in v) '$e'];
    return null;
  }

  Future<bool> setStringList(String key, List<String> value) =>
      _write(key, List<String>.from(value));

  bool containsKey(String key) => _read(key) != null;

  Future<bool> remove(String key) => _write(key, null);

  Set<String> getKeys() {
    final mem = debugMemoryOverride;
    if (mem != null) return mem.keys.toSet();
    return GStorage.localCache.keys.map((e) => '$e').toSet();
  }
}
