import 'dart:io';

import 'package:ds_player/utils/json_utils.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'mini_app_store.dart';

/// 内置包的分账 id。与变身域的 builtinPackId 同字面——小程序
/// 域不反向依赖变身域，这个等值由契约测试钉住（改一处必红
/// 另一处）。
const String kMiniAppBuiltinAccountId = 'builtin';

/// 小程序按包分账的运行时状态（J8 宿主 S4 变身挂接）。
///
/// 语义（用户定版：宿主已装应用按包分账、只隔离不删除）：
/// - [activePackId]＝当前生效变身包的分账：列表只露本账的
///   应用，启动只放行本账的应用；别账的应用不显示、打不开，
///   但安装目录、存储分区、归属账都原样躺着，切回去即恢复；
/// - [ecosystemCarried]＝当前包带没带 miniapp 子生态：没带
///   → 露出面整体收起（列表给收起态、启动一律拒），内置包
///   恒带（宿主的本家形态，S1–S3 全部行为在此账下逐字不变）。
///
/// 进程内状态，默认值＝内置包＋带子生态：未走变身装配的
/// 路径（测试、直用门面）行为与 S4 之前完全一致。真正的
/// 对齐由变身编排的子生态步在切换/启动恢复时推进。
abstract final class MiniAppPackAccountRuntime {
  static final ValueNotifier<String> activePackId = ValueNotifier<String>(
    kMiniAppBuiltinAccountId,
  );
  static final ValueNotifier<bool> ecosystemCarried = ValueNotifier<bool>(true);

  /// [ownerPackId] 的应用在当前形态下可不可见/可打开。
  static bool accountActive(String ownerPackId) =>
      ecosystemCarried.value && ownerPackId == activePackId.value;
}

/// 小程序归属账：appId → 归属包 id，落小程序根下
/// `.pack_accounts.json`（与安装目录、存储分区、停用账平级，
/// 升级换目录不伤此账）。账上没记的应用归内置包账——S4
/// 之前装的应用全是在内置形态下装的，天然归本家。
///
/// 只记归属，不记第二份安装状态：装没装以安装目录为准
/// （MiniAppStore.listInstalled 折算），本账只回答「归谁」。
/// 卸载经 MiniAppStore 的摘账钩子同步摘除本账条目。
class MiniAppPackAccounts {
  MiniAppPackAccounts(this._store);

  final MiniAppStore _store;
  Map<String, String>? _cache;

  Future<File> _ledgerFile() async {
    final base = await _store.root;
    return File(p.join(base.path, '.pack_accounts.json'));
  }

  Future<Map<String, String>> _load() async {
    final cache = _cache;
    if (cache != null) return cache;
    var map = <String, String>{};
    final file = await _ledgerFile();
    if (await file.exists()) {
      final decoded = JsonUtils.parseMap(await file.readAsString());
      if (decoded != null) {
        map = {
          for (final entry in decoded.entries)
            entry.key: entry.value?.toString() ?? kMiniAppBuiltinAccountId,
        };
      }
    }
    _cache = map;
    return map;
  }

  Future<void> _save() async {
    final file = await _ledgerFile();
    await file.writeAsString(JsonUtils.encode(await _load()));
  }

  /// 某应用的归属包 id；没记账＝内置包账。
  Future<String> ownerOf(String appId) async =>
      (await _load())[appId] ?? kMiniAppBuiltinAccountId;

  /// 记账：把 [appId] 归到 [packId] 名下（安装/升级时由
  /// MiniAppStore 的钩子按当前生效包盖印）。
  Future<void> stamp(String appId, String packId) async {
    final map = await _load();
    if (map[appId] == packId) return;
    map[appId] = packId;
    await _save();
  }

  /// 摘账（卸载时）。
  Future<void> forget(String appId) async {
    final map = await _load();
    if (map.remove(appId) == null) return;
    await _save();
  }

  /// 全账快照（列表页按账过滤用）。
  Future<Map<String, String>> snapshot() async =>
      Map<String, String>.of(await _load());
}
