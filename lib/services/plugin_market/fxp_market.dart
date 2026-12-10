import 'dart:convert' show utf8;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:http/http.dart' as http;

import 'package:ds_player/services/fxp_plugin/fxp_loader.dart';
import 'package:ds_player/services/fxp_plugin/fxp_package.dart';
import 'package:ds_player/services/plugin_center.dart';
import 'package:ds_player/services/plugin_market/market_model.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/storage.dart';
import 'package:ds_player/utils/storage_pref.dart';

/// .exe 站点插件仓库服务（多源合映规格单第三节市场接线批，2026-12-01）：
/// 我们仓库（fanren-apk-plugins）的索引拉取 / 校验安装汇合点 / 静默
/// 对账新版 / 已卸载隐藏记录。规则逐项对齐凡人现行仓库客户端
/// （apk_plugin_repo.dart）与 2026-11-27 定版老规矩三条：
/// ① 装过的包在索引里出现更高 version 时静默覆盖装新版，界面不
///    出现任何「更新」字样（本服务只做事不弹窗，触发点在 intake
///    启动对账，不新造轮询）；
/// ② 卸载走市场条目长按（market_tab），卸载动作走装载器卸载路；
/// ③ 卸载过的包在市场隐藏：本地留 pluginId→卸载时 version 记录，
///    仅当索引 version 高于记录版本才重新出现（已装条目豁免隐藏，
///    保证卸载入口可达——与 DS marketEntryVisible「已装豁免」同口径）。
///
/// 仓库地址写死在程序里、界面不显示明文（同凡人落法，只显示仓库名）。

/// 内置仓库索引地址（逐字取自凡人树现行配置
/// lib/services/apk_plugin_repo.dart 的 apkPluginRepoIndexUrl）。
const String fxpRepoIndexUrl =
    'https://raw.githubusercontent.com/hoyittvggfh45/fanren-apk-plugins/main/index.json';

/// 仓库显示名（与索引 name 一致）。
const String fxpRepoLabel = '凡人APK站点插件仓库';

typedef FxpRepoIndexFetcher = Future<String> Function(Uri uri);
typedef FxpRepoPackageFetcher = Future<Uint8List> Function(Uri uri);

class FxpMarket {
  FxpMarket({
    FxpRepoIndexFetcher? indexFetcher,
    FxpRepoPackageFetcher? packageFetcher,
    this.indexUrl = fxpRepoIndexUrl,
  })  : _indexFetcher = indexFetcher ?? _defaultFetchIndex,
        _packageFetcher = packageFetcher ?? _defaultFetchPackage;

  static final FxpMarket instance = FxpMarket();

  final String indexUrl;
  final FxpRepoIndexFetcher _indexFetcher;
  final FxpRepoPackageFetcher _packageFetcher;

  // ---------- 纯规则（同凡人口径，单测锁定） ----------

  /// 索引版本是否高于已装版本（静默覆盖装的判定）。
  static bool updateAvailable({
    required String installedVersion,
    required String indexVersion,
  }) =>
      PluginCenter.compareVersions(indexVersion, installedVersion) > 0;

  /// 「已卸载隐藏」判定：有已卸载记录且索引版本不高于卸载时版本 →
  /// 隐藏；索引出了更高版本 → 重新出现。已装条目恒不隐藏（豁免）。
  static bool entryHiddenAfterUninstall({
    required String indexVersion,
    required String? uninstalledVersion,
    required bool installed,
  }) {
    if (installed) return false;
    if (uninstalledVersion == null) return false;
    return PluginCenter.compareVersions(indexVersion, uninstalledVersion) <=
        0;
  }

  /// 包内清单 → 市场档位（仓库分类字段缺失时的客户端推断落点：
  /// 以包内站行 zone 为准，与装载器建行口径同源）。海阔包先判：
  /// 带 hiker 载荷的包归海阔规则档（纯海阔包无站行、行推断会
  /// 兜底站点档，必须先于行推断）。模块包同理先判：带 module
  /// 声明的包归应用档（用户 2026-12-02 定版：模块是应用不能是
  /// 站点；模块包无站行、行推断同样会兜底站点档）。
  static String manifestCategory(FxpManifest manifest) {
    if (manifest.hikerFile.isNotEmpty) return kMarketCategoryHiker;
    if (manifest.moduleId.isNotEmpty) return kMarketCategoryApp;
    if (manifest.idjFile.isNotEmpty) return kMarketCategoryIdj;
    return fxpRowsMarketCategory([
      for (final s in manifest.stations)
        (zone: s.zone, contentType: s.contentType, kind: s.kind),
    ]);
  }

  // ---------- 已卸载记录（setting box，pluginId → 卸载时版本） ----------

  static const String _uninstalledKey = 'market_fxp_uninstalled';

  static Map<String, String> readUninstalledVersions() {
    try {
      final v = JsonUtils.parseMap(
        GStorage.setting.get(_uninstalledKey)?.toString() ?? '',
      );
      if (v == null) return {};
      return {
        for (final e in v.entries)
          if (e.value?.toString().isNotEmpty ?? false)
            e.key: e.value.toString(),
      };
    } catch (_) {
      return {};
    }
  }

  static void recordUninstalled(String pluginId, String version) {
    if (pluginId.isEmpty) return;
    final map = readUninstalledVersions();
    map[pluginId] = version;
    try {
      GStorage.setting.put(_uninstalledKey, JsonUtils.encode(map));
    } catch (_) {}
  }

  static void clearUninstalled(String pluginId) {
    final map = readUninstalledVersions();
    if (map.remove(pluginId) == null) return;
    try {
      GStorage.setting.put(_uninstalledKey, JsonUtils.encode(map));
    } catch (_) {}
  }

  // ---------- 网络（可注入，测试用假索引/假包） ----------

  /// GitHub 代理重写（与 MarketManager.applyGithubProxy 同规则的本地
  /// 副本：静默链不反向依赖 market_manager，避免服务层循环引用；
  /// 代理候选与生效值仍以 MarketManager/Pref 为单一事实源）。
  static String _proxied(String url) {
    final proxy = Pref.marketGithubProxy;
    if (proxy.isEmpty) return url;
    if (!url.contains('github.com/') &&
        !url.contains('githubusercontent.com/')) {
      return url;
    }
    if (RegExp(r'^https?://[^/]+/https?://').hasMatch(url)) return url;
    return proxy.endsWith('/') ? '$proxy$url' : '$proxy/$url';
  }

  static Future<String> _defaultFetchIndex(Uri uri) async {
    final res = await http
        .get(Uri.parse(_proxied(uri.toString())))
        .timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw FormatException('仓库索引拉取失败（HTTP ${res.statusCode}）');
    }
    return utf8.decode(res.bodyBytes, allowMalformed: true);
  }

  static Future<Uint8List> _defaultFetchPackage(Uri uri) async {
    final res = await http
        .get(Uri.parse(_proxied(uri.toString())))
        .timeout(const Duration(seconds: 60));
    if (res.statusCode != 200) {
      throw FormatException('插件包下载失败（HTTP ${res.statusCode}）');
    }
    return res.bodyBytes;
  }

  /// 拉仓库索引并解析（条目经 MarketEntry 的 fxp 适配归一，url 已按
  /// 索引地址解析为绝对地址）。失败抛中文 FormatException。
  Future<(String, List<(MarketEntry, String)>)> fetchRepoIndex() async {
    final text = await _indexFetcher(Uri.parse(indexUrl));
    final idx = MarketIndex.parse(text);
    if (idx == null) {
      throw const FormatException('仓库索引解析失败：不是有效的市场 JSON');
    }
    return (
      idx.name,
      [
        for (final e in idx.plugins)
          if (e.isFxp) (e, resolveMarketUrl(e.url, indexUrl)),
      ],
    );
  }

  // ---------- 校验安装汇合点（市场点装与静默对账共用同一条链） ----------

  /// 校验并安装一个 .exe 包字节：sha256 与索引登记一致（条目声明了
  /// 才验）→ 只读头核 pluginId 与条目一致（凡人口径：一站一包、索引
  /// 与包内清单必须一致）→ 交装载器安装 → 清该包的已卸载记录。
  /// 失败抛带中文原因的 Exception（装载器的 FormatException 在此
  /// 转成纯文案，UI toast 不带类型前缀）。
  Future<FxpInstallResult> installBytesVerified(
    MarketEntry entry,
    Uint8List bytes,
  ) async {
    final sha = entry.sha256;
    if (sha != null && sha.isNotEmpty) {
      final actual = crypto.sha256.convert(bytes).toString();
      if (actual != sha.toLowerCase()) {
        throw Exception('包校验失败（与仓库登记不一致），已放弃安装');
      }
    }
    try {
      final manifest = peekFxpManifest(bytes);
      if (manifest.pluginId != entry.id) {
        throw Exception(
          '插件包与市场条目不一致（包内 ${manifest.pluginId}），已放弃安装',
        );
      }
    } on FormatException catch (e) {
      throw Exception(e.message);
    }
    try {
      final result = await FxpLoader.instance.installFromBytes(bytes);
      clearUninstalled(entry.id);
      return result;
    } on FormatException catch (e) {
      throw Exception(e.message);
    }
  }

  /// 静默对账新版：已装包在索引里有更高 version 的逐个下载校验覆盖
  /// 装（装载器覆盖装保站行启用态），单个失败不拦其余、不抛、不产生
  /// 任何界面文案。返回实际装上新版的 pluginId 清单（只供日志/测试）。
  /// 条目未声明 sha256 的不静默装（无从校验，不冒险）。
  Future<List<String>> autoUpdateInstalled() async {
    final updated = <String>[];
    final (_, entries) = await fetchRepoIndex();
    if (entries.isEmpty) return updated;
    final byId = {for (final (e, u) in entries) e.id: (e, u)};
    final accounts = await FxpLoader.instance.listInstalled();
    for (final account in accounts) {
      final hit = byId[account.pluginId];
      if (hit == null) continue;
      final (entry, resolvedUrl) = hit;
      if (!updateAvailable(
        installedVersion: account.version,
        indexVersion: entry.version,
      )) {
        continue;
      }
      if (entry.sha256 == null || entry.sha256!.isEmpty) continue;
      try {
        final bytes = await _packageFetcher(Uri.parse(resolvedUrl));
        await installBytesVerified(entry, bytes);
        updated.add(account.pluginId);
      } catch (_) {
        // 静默：失败留旧版，下次触发再对账。
      }
    }
    return updated;
  }
}
