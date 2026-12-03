import 'package:ds_player/utils/json_utils.dart';

import 'transform_kv.dart';
import 'transform_pack.dart';

/// 外壳级设置键（不许跟变身包走，用户定版＋清单 §一界定）：
/// 身份类（授权/设备标识）、壳账类（市场来源账归市场绑定管、
/// 不是任何一套包的设置）。变身设置账对这些键一律拒写——
/// 防后续接线把壳账误种进某个包的账里。
const List<String> kShellLevelSettingKeys = [
  'proLicenseKey',
  'proDeviceRawId',
  'proLeaseToken',
  'marketList',
];

/// 随包走的设置面（清单 §一界定，文档性登记）：播放、外观、
/// AI 助手、数据四类是包的设置；包账里存的就是这些面的包内值，
/// 宿主 Pref 逐项接线随设置段后续批落（与 S1 的 S5 同序）。
const List<String> kPackFollowSettingScopes = ['播放', '外观', 'AI', '数据'];

/// 变身设置双账（用户定版：设置随包切换、两套并存互不覆盖）。
///
/// 每包一份设置账：变身盒里一个键 `settings:<命名空间>`（JSON 串）。
/// [TransformSettingsStore] 只管「当前生效账」的读写；切包＝换当前
/// 账，另一包的账原样躺着不动，变回去读回它自己的值。内置包的账
/// 键就是 [builtinPackId]，恢复内置即切回它。
///
/// 与鸿蒙影视线 S1 的 TransformSettingsStore 语义逐项同（切账、
/// 出厂默认种账、坏账按空账处理）；落账介质按本壳口径走 Hive
/// 变身盒（见 transform_kv.dart 的差异说明）。
class TransformSettingsStore {
  TransformSettingsStore({
    TransformKv? kv,
    String activeNamespace = builtinPackId,
  })  : _kv = kv ?? HiveTransformKv(),
        _activeNamespace = activeNamespace;

  final TransformKv _kv;
  String _activeNamespace;
  Map<String, dynamic>? _cache;

  /// 当前生效的设置命名空间。
  String get activeNamespace => _activeNamespace;

  static String _keyOf(String namespace) => 'settings:$namespace';

  Map<String, dynamic> _load(String namespace) {
    final raw = _kv.get(_keyOf(namespace))?.toString();
    if (raw == null || raw.isEmpty) return <String, dynamic>{};
    final decoded = JsonUtils.parseMap(raw);
    // 账损坏按空账处理，不许拿坏账卡死变身（与 S1 同口径）。
    return decoded ?? <String, dynamic>{};
  }

  Future<void> _save(String namespace, Map<String, dynamic> values) =>
      _kv.put(_keyOf(namespace), JsonUtils.encode(values));

  Future<Map<String, dynamic>> _active() async =>
      _cache ??= _load(_activeNamespace);

  static void _guardKey(String key) {
    if (kShellLevelSettingKeys.contains(key)) {
      throw ArgumentError('外壳级设置不随变身包走：$key');
    }
  }

  Future<T?> read<T>(String key) async {
    _guardKey(key);
    final value = (await _active())[key];
    return value is T ? value : null;
  }

  Future<void> write(String key, Object? value) async {
    _guardKey(key);
    final values = await _active();
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
    await _save(_activeNamespace, values);
  }

  /// 读某包的整本账（不切当前账，供变身页预览/诊断）。
  Future<Map<String, dynamic>> snapshotOf(String namespace) async =>
      _load(namespace);

  /// 切生效账：目标账不存在时以包清单的出厂默认值种账；存在则
  /// 原样用它自己的值。返回切过去后的整本账。
  Future<Map<String, dynamic>> switchTo(TransformSettingsSpec spec) async {
    if (spec.namespace == _activeNamespace && _cache != null) {
      return _cache!;
    }
    final raw = _kv.get(_keyOf(spec.namespace))?.toString();
    if (raw != null && raw.isNotEmpty) {
      _cache = _load(spec.namespace);
    } else {
      _cache = Map<String, dynamic>.of(spec.defaults);
      await _save(spec.namespace, _cache!);
    }
    _activeNamespace = spec.namespace;
    return _cache!;
  }
}
