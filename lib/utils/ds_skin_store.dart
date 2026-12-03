import 'package:ds_player/common/constants.dart';
import 'package:ds_player/models/common/theme/ds_skin.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_key.dart';
import 'package:ds_player/utils/storage_pref.dart';

/// .dsskin 皮肤存储（DS 内核对齐第四段，清单 I19 · 落点 L2/L3）。
///
/// 存储键名对官方快照字符串实证：注册表键 `skinPacks`、启用键
/// `skinActiveId`、单件记录前缀 `dsplayer_skin_`（官方存储前缀）。
/// 三键都落在 setting 箱：注册表存 id 列表、单件记录存导入原文
/// （JSON 文本，导出/回存原样）、启用 id 走 Pref.skinActiveId 门面。
///
/// 本层只管账（导入/应用/恢复/删除/读取），不触发界面刷新——
/// 应用/恢复后由调用方（外观页/变身界面网关）ThemeUtils
/// .bumpRevision() 驱动整树重取色，避免 utils 层反向依赖。
///
/// 变身包驱动标记 [packDrivenSkinId]：变身界面网关应用皮肤时
/// 记下「当前启用皮肤是变身包带来的」；用户在外观页手动应用/
/// 恢复/删除皮肤时清掉——切回内置主题键的包时只恢复「包带来的」
/// 皮肤，绝不冲掉用户手动选的皮肤（第三段双账纪律的皮肤侧）。
abstract final class DsSkinStore {
  /// 单件皮肤记录键前缀（官方存储前缀实证）。
  static const String recordKeyPrefix = 'dsplayer_skin_';

  static String recordKeyOf(String id) => '$recordKeyPrefix$id';

  static DsSkin? _cachedActive;
  static String? _cachedActiveId;
  static bool _cacheWarm = false;

  /// 变身包驱动的皮肤 id（内存账，进程级）：null＝当前启用皮肤
  /// 不是变身包带来的（或没有启用皮肤）。
  static String? packDrivenSkinId;

  static List<String> get _packIds {
    try {
      final raw = GStorage.setting.get(SettingBoxKey.skinPacks);
      if (raw is List) {
        return [for (final e in raw) if (e != null) e.toString()];
      }
    } catch (_) {}
    return const [];
  }

  /// 已导入皮肤 id 列表（导入顺序）。
  static List<String> get importedIds => _packIds;

  /// 按 id 读一件皮肤；未导入/记录损坏/版本门不过返回 null
  /// （损坏记录按不存在处理，不让一件坏皮肤卡死整条皮肤链）。
  static DsSkin? skinById(String id) {
    if (id.isEmpty) return null;
    try {
      final raw = GStorage.setting.get(recordKeyOf(id));
      if (raw is! String || raw.isEmpty) return null;
      return DsSkin.decode(raw, currentAppVersion: Constants.appVersion);
    } catch (_) {
      return null;
    }
  }

  /// 全部已导入且可读的皮肤（管理页列表用）。
  static List<DsSkin> get importedSkins => [
        for (final id in _packIds)
          if (skinById(id) != null) skinById(id)!,
      ];

  /// 当前启用皮肤 id（空串＝未启用，走界面主题）。
  static String get activeSkinId {
    try {
      return Pref.skinActiveId;
    } catch (_) {
      return '';
    }
  }

  static bool get hasActiveSkin => activeSkin != null;

  /// 当前启用皮肤（带进程缓存；存储未就绪/记录失效返回 null）。
  static DsSkin? get activeSkin {
    final id = activeSkinId;
    if (id.isEmpty) {
      _cachedActive = null;
      _cachedActiveId = null;
      _cacheWarm = true;
      return null;
    }
    if (_cacheWarm && _cachedActiveId == id) return _cachedActive;
    final skin = skinById(id);
    _cachedActive = skin;
    _cachedActiveId = id;
    _cacheWarm = true;
    return skin;
  }

  /// 当前启用皮肤在指定亮暗下的全量配色；无皮肤返回 null
  /// （AppColors 皮肤轨的唯一入口）。
  static DsSkinPaletteResolved? activePalette({required bool dark}) {
    final skin = activeSkin;
    if (skin == null) return null;
    try {
      return skin.paletteFor(dark: dark);
    } catch (_) {
      return null;
    }
  }

  /// 导入一件皮肤（文件/粘贴共用）：解析校验合格才落账，
  /// 同 id 覆盖旧记录；不合格抛 [DsSkinFormatException]。
  /// 只导入不应用（与官方 skin.import / skin.apply 分开同义）。
  static DsSkin importFromText(String source) {
    final skin = DsSkin.decode(
      source,
      currentAppVersion: Constants.appVersion,
    );
    GStorage.setting.put(recordKeyOf(skin.id), source);
    final ids = _packIds;
    if (!ids.contains(skin.id)) {
      GStorage.setting.put(SettingBoxKey.skinPacks, [...ids, skin.id]);
    }
    if (_cachedActiveId == skin.id) _invalidateCache();
    return skin;
  }

  /// 应用一件已导入皮肤（只落启用键 + 清缓存；刷新由调用方做）。
  static void applySkin(String id) {
    Pref.skinActiveId = id;
    _invalidateCache();
  }

  /// 恢复默认：停用皮肤，回到界面主题（放映手册/凡人）。
  static void restoreDefault() {
    Pref.skinActiveId = '';
    packDrivenSkinId = null;
    _invalidateCache();
  }

  /// 删除一件已导入皮肤；删的正是启用件时一并恢复默认。
  static void deleteSkin(String id) {
    GStorage.setting.delete(recordKeyOf(id));
    GStorage.setting.put(
      SettingBoxKey.skinPacks,
      [for (final e in _packIds) if (e != id) e],
    );
    if (packDrivenSkinId == id) packDrivenSkinId = null;
    if (activeSkinId == id) {
      Pref.skinActiveId = '';
    }
    _invalidateCache();
  }

  static void _invalidateCache() {
    _cacheWarm = false;
    _cachedActive = null;
    _cachedActiveId = null;
  }
}
