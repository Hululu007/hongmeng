import 'dart:async' show unawaited;
import 'dart:convert' show utf8;
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/fxp_plugin/idj_pending_store.dart';
import 'package:ds_player/services/log/audit_log.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/site/site_thumb_service.dart';
import 'package:ds_player/utils/json_utils.dart';

import 'idj_manifest.dart';
import 'idj_runtime.dart';

/// idj 插件仓库（多源合映 idj 批·件2）：安装链（解析 → 校验 →
/// integrity → probe → 写盘 → 落账 → 站行对账）、待装账消费、
/// 启停/卸载、看门狗、订阅（拉取/逐个安装/静默自动更新）、
/// 下载器、输入解释器。口径与凡人 IdjPluginStore 逐条一致；
/// DS 差异只有落账载体（文件账，照 legado/fxp 先例）与下载器
/// 不带 DoH/镜像回退（DS 无 NetResilience 体系，见 REPORT_IDJ）。
///
/// 落盘布局（应用支持目录）：
/// - `idj_plugins/index.json` 已装账（pluginId → 索引条目）；
/// - `idj_plugins/<安全化 pluginId>/bundle.idjplugin` 包原文；
/// - `idj_plugins/subscriptions.json` 订阅地址 + 已卸载记录；
/// - `idj/<安全化 pluginId>/storage.json` 运行态（运行时写）。
class IdjPluginStore {
  IdjPluginStore._();

  static final IdjPluginStore instance = IdjPluginStore._();

  /// 测试接缝（同 LegadoStore 范式）：非 null 时用注入的支持目录
  /// 代替 path_provider。
  static Future<Directory> Function()? debugSupportDirectoryProvider;

  /// 测试接缝：probe 替身（生产走 [IdjRuntime.probe] 真引擎）。
  static IdjProbeFn? debugProbeOverride;

  /// 测试接缝：下载替身（订阅/更新测试不联网时注入）。
  static Future<String> Function(Uri uri, {required int maxBytes})?
      debugDownloadOverride;

  /// 装/卸串行链：同一插件的包目录与索引不许并发改（自动更新与
  /// 手点安装撞上会踩同一个 staging 目录）。所有改包/改索引的
  /// 操作排队逐个来。
  Future<void> _mutationTail = Future<void>.value();

  Future<T> _serialized<T>(Future<T> Function() action) {
    final result = _mutationTail.then((_) => action());
    _mutationTail = result.then((_) {}, onError: (_) {});
    return result;
  }

  /// 订阅内容只缓存在内存里：重拉失败留旧列表、只记 error。
  final Map<String, IdjSubscription> _subscriptionCache = {};

  Future<Directory> _supportDir() {
    final provider = debugSupportDirectoryProvider;
    if (provider != null) return provider();
    return getApplicationSupportDirectory();
  }

  /// 插件包根目录：`<support>/idj_plugins`。
  Future<Directory> get root async {
    final support = await _supportDir();
    final dir = Directory(p.join(support.path, 'idj_plugins'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// 运行态根目录：`<support>/idj`。
  Future<Directory> get supportRoot async {
    final support = await _supportDir();
    final dir = Directory(p.join(support.path, 'idj'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// 某插件的运行态目录（storage 落点，运行时与清数据共用）。
  Future<Directory> runtimeDir(String pluginId) async {
    final base = await supportRoot;
    return Directory(p.join(base.path, _safeDirName(pluginId)));
  }

  String _safeDirName(String pluginId) =>
      pluginId.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');

  /// 站 key = `idj_` + manifest.id 末段；末段冲突加 `_2` / `_3`。
  /// 占用判定查插件索引自身 + 站点表现有 key（不属于本插件的）。
  Future<String> siteKeyForPluginId(String pluginId) async {
    final short = pluginId.split('.').last;
    final base = 'idj_$short';
    final index = await readIndex();
    final takenByPlugins = {
      for (final entry in index.values)
        if (entry.pluginId != pluginId) entry.siteKey,
    };
    final takenBySites = <String>{
      if (Get.isRegistered<SiteController>())
        for (final s in SiteController.to.sites)
          if (s.ext != pluginId) s.key,
    };
    var candidate = base;
    var suffix = 2;
    while (takenByPlugins.contains(candidate) ||
        takenBySites.contains(candidate)) {
      candidate = '${base}_$suffix';
      suffix++;
    }
    return candidate;
  }

  // ---------- 索引（文件账） ----------

  Future<File> _indexFile() async =>
      File(p.join((await root).path, 'index.json'));

  Future<Map<String, IdjPluginIndexEntry>> readIndex() async {
    final file = await _indexFile();
    if (!await file.exists()) return {};
    try {
      final decoded = JsonUtils.parse(await file.readAsString());
      if (decoded is! Map) return {};
      final entries = <String, IdjPluginIndexEntry>{};
      for (final item in decoded.entries) {
        if (item.value is! Map) continue;
        entries['${item.key}'] = IdjPluginIndexEntry.fromJson(
          '${item.key}',
          Map<String, dynamic>.from(item.value as Map),
        );
      }
      return entries;
    } catch (_) {
      return {};
    }
  }

  Future<void> _writeIndex(Map<String, IdjPluginIndexEntry> entries) async {
    final file = await _indexFile();
    await file.writeAsString(
      JsonUtils.encode({
        for (final entry in entries.entries) entry.key: entry.value.toJson(),
      }),
      flush: true,
    );
  }

  // ---------- probe ----------

  /// probe 试加载：运行时加载入口脚本 → 若导出 `init` 则调一次 →
  /// 检查 `export default` 是否齐 manifest.capabilities 声明的
  /// 能力函数。超时 20 秒。probe 失败不装；引擎未就绪时明确
  /// 报错，不静默跳过。
  Future<void> probeBundle(IdjPluginBundle bundle, {IdjProbeFn? probe}) async {
    final probeFn = probe ?? debugProbeOverride;
    if (probeFn != null) {
      try {
        await probeFn(
          pluginId: bundle.manifest.id,
          script: bundle.script,
          manifest: bundle.manifest.raw,
        ).timeout(
          const Duration(seconds: 20),
          onTimeout: () =>
              throw IdjPluginFailure('试加载失败：插件初始化超时（20 秒）'),
        );
      } on IdjPluginFailure {
        rethrow;
      } catch (error) {
        debugPrint('idj probe 失败（${bundle.manifest.id}）：$error');
        throw IdjPluginFailure('试加载失败：插件初始化没能完成，请稍后重试');
      }
      return;
    }
    await IdjRuntime(store: this).probe(
      pluginId: bundle.manifest.id,
      script: bundle.script,
      manifest: bundle.manifest.raw,
    );
  }

  // ---------- 写盘与安装 ----------

  /// 安装链：解析 → 校验 → integrity → probe → 写盘 + 索引 →
  /// 站行对账。免确认口径：点安装直接装到底，更新时权限有扩大
  /// 也不拦路要确认——差异只供界面在装完后顺带提示一句（见
  /// [IdjPermissionDiff.between]），不作安装门槛。
  /// 安装失败不留半成品：staging 删除、索引不写、站点不登记。
  Future<IdjInstalledPlugin> installBundleText(
    String text, {
    IdjProbeFn? probe,
  }) =>
      _serialized(() => _installBundleText(text, probe: probe));

  /// 安装链兜底包装：链上漏出的未包装原始异常一律收成中文
  /// [IdjPluginFailure]，原文只进日志；已有的中文失败原样透传。
  Future<IdjInstalledPlugin> _installBundleText(
    String text, {
    IdjProbeFn? probe,
  }) async {
    try {
      return await _installBundleTextInner(text, probe: probe);
    } on IdjPluginFailure {
      rethrow;
    } catch (error) {
      debugPrint('idj 安装失败（未包装异常兜底）：$error');
      throw IdjPluginFailure('安装失败：插件没能装上，请稍后重试');
    }
  }

  Future<IdjInstalledPlugin> _installBundleTextInner(
    String text, {
    IdjProbeFn? probe,
  }) async {
    final bundle = IdjPluginBundle.parseText(text);
    final manifest = bundle.manifest;
    final index = await readIndex();
    final existing = index[manifest.id];
    final siteKey = existing?.siteKey ?? await siteKeyForPluginId(manifest.id);
    await probeBundle(bundle, probe: probe);
    await _writeBundle(manifest.id, text);
    final entry = IdjPluginIndexEntry(
      pluginId: manifest.id,
      name: manifest.name,
      version: manifest.version,
      type: manifest.type,
      adult: manifest.adult,
      // 同 id 覆盖安装保留原 enabled 状态，新装默认启用。
      enabled: existing?.enabled ?? true,
      origin: 'import',
      fileHash: bundle.fileHash,
      siteKey: siteKey,
      installedAt:
          existing?.installedAt ?? DateTime.now().millisecondsSinceEpoch,
      failures: 0,
    );
    index[manifest.id] = entry;
    await _writeIndex(index);
    // 装回（含首次安装）清掉该插件的「已卸载」记录。
    await _clearUninstalledRecord(manifest.id);
    await syncIntoSites();
    Audit.log('idj.install', after: {'id': manifest.id});
    return IdjInstalledPlugin(entry: entry, manifest: manifest, damaged: false);
  }

  Future<IdjInstalledPlugin> installBundleBytes(
    List<int> bytes, {
    IdjProbeFn? probe,
  }) async {
    String text;
    try {
      text = utf8.decode(bytes);
    } catch (_) {
      throw IdjPluginFailure('不是合法的 .idjplugin（缺少 manifest 或入口脚本）');
    }
    return installBundleText(text, probe: probe);
  }

  /// 消费待装账一条（打开方式 .idjplugin 登记的待装条目）：读包
  /// 字节走完整安装链，装成后摘除待装条目；装失败待装条目保留，
  /// 用户可在区段里重试或移除。
  Future<IdjInstalledPlugin> installFromPending(String pendingId) async {
    final entries = await IdjPendingStore.list();
    IdjPendingEntry? target;
    for (final e in entries) {
      if (e.id == pendingId) target = e;
    }
    if (target == null) {
      throw IdjPluginFailure('待装条目已不存在，请重新打开一次该文件');
    }
    final file = await IdjPendingStore.fileOf(target);
    if (file == null || !await file.exists()) {
      throw IdjPluginFailure('待装文件已丢失，请重新打开一次该文件');
    }
    final installed = await installBundleBytes(await file.readAsBytes());
    await IdjPendingStore.remove(pendingId);
    return installed;
  }

  /// 写盘：先写 `.staging-<pluginId>/bundle.idjplugin`，写完重
  /// 解析通过后再原子改名成目标目录；失败清掉 staging。
  Future<void> _writeBundle(String pluginId, String rawText) async {
    final base = await root;
    final safeId = _safeDirName(pluginId);
    final staging = Directory(p.join(base.path, '.staging-$safeId'));
    final target = Directory(p.join(base.path, safeId));
    try {
      if (await staging.exists()) {
        await staging.delete(recursive: true);
      }
      await staging.create(recursive: true);
      final file = File(p.join(staging.path, 'bundle.idjplugin'));
      await file.writeAsString(rawText, flush: true);
      final written = await file.readAsString();
      final bundle = IdjPluginBundle.parseText(written);
      if (bundle.fileHash.isEmpty) {
        throw IdjPluginFailure('安装失败：写入失败（存储空间不足？）');
      }
      if (await target.exists()) {
        await target.delete(recursive: true);
      }
      await staging.rename(target.path);
    } catch (error) {
      if (await staging.exists()) {
        try {
          await staging.delete(recursive: true);
        } catch (_) {}
      }
      if (error is IdjPluginFailure) rethrow;
      debugPrint('idj 写包失败（$pluginId）：$error');
      throw IdjPluginFailure('安装失败：写入失败（存储空间不足？）');
    }
  }

  /// 读已安装插件的包文件（唯一事实来源）。缺失 / 损坏回 null。
  Future<IdjPluginBundle?> readBundle(String pluginId) async {
    final base = await root;
    final file = File(
      p.join(base.path, _safeDirName(pluginId), 'bundle.idjplugin'),
    );
    if (!await file.exists()) return null;
    try {
      return IdjPluginBundle.parseText(await file.readAsString());
    } catch (_) {
      return null;
    }
  }

  Future<IdjPluginManifest?> readInstalledManifest(String pluginId) async {
    final bundle = await readBundle(pluginId);
    return bundle?.manifest;
  }

  /// 已安装列表：读索引 + 逐个校验包文件存在且哈希未变；包文件
  /// 缺失 / 损坏的条目标记损坏，不拦启动、不拦列表。
  Future<List<IdjInstalledPlugin>> listInstalled() async {
    final index = await readIndex();
    final items = <IdjInstalledPlugin>[];
    final base = await root;
    for (final entry in index.values) {
      final file = File(
        p.join(base.path, _safeDirName(entry.pluginId), 'bundle.idjplugin'),
      );
      if (!await file.exists()) {
        items.add(
          IdjInstalledPlugin(
            entry: entry,
            manifest: null,
            damaged: true,
            damageReason: '包文件缺失',
          ),
        );
        continue;
      }
      try {
        final bundle = IdjPluginBundle.parseText(await file.readAsString());
        if (bundle.fileHash != entry.fileHash) {
          items.add(
            IdjInstalledPlugin(
              entry: entry,
              manifest: bundle.manifest,
              damaged: true,
              damageReason: '包文件已被改动（哈希不一致）',
            ),
          );
          continue;
        }
        items.add(
          IdjInstalledPlugin(
            entry: entry,
            manifest: bundle.manifest,
            damaged: false,
          ),
        );
      } catch (_) {
        items.add(
          IdjInstalledPlugin(
            entry: entry,
            manifest: null,
            damaged: true,
            damageReason: '包文件损坏',
          ),
        );
      }
    }
    items.sort((a, b) => a.entry.name.compareTo(b.entry.name));
    return items;
  }

  // ---------- 卸载 / 启用 / 停用 / 清数据 ----------

  /// 卸载：删包目录、清索引条目、摘站行，并留一条「已卸载」
  /// 记录（pluginId + 卸载时版本）：订阅/市场里该条目自此隐藏，
  /// 直到远程版本高于记录版本才重新出现。运行态数据默认保留，
  /// [clearData] 为真才连运行态目录一起删。
  Future<void> uninstall(String pluginId, {bool clearData = false}) =>
      _serialized(() => _uninstall(pluginId, clearData: clearData));

  Future<void> _uninstall(String pluginId, {bool clearData = false}) async {
    final index = await readIndex();
    final entry = index[pluginId];
    if (entry == null) {
      throw IdjPluginFailure('未安装该插件');
    }
    index.remove(pluginId);
    await _writeIndex(index);
    final base = await root;
    final dir = Directory(p.join(base.path, _safeDirName(pluginId)));
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    if (clearData) {
      await _deleteRuntimeDir(pluginId);
    }
    await _recordUninstalled(pluginId, entry.version);
    await syncIntoSites();
    Audit.log('idj.uninstall', after: {'id': pluginId});
  }

  /// 启用 / 停用：只改索引 `enabled` + 站行对账，不动包文件与
  /// 运行态。启用时先复读包（损坏明确报错）并清零失败计数；
  /// 停用后该站从站点列表消失，重启用立即回来，不用重装。
  Future<IdjPluginIndexEntry> setEnabled(String pluginId, bool enabled) async {
    final index = await readIndex();
    final entry = index[pluginId];
    if (entry == null) {
      throw IdjPluginFailure('未安装该插件');
    }
    if (enabled) {
      final bundle = await readBundle(pluginId);
      if (bundle == null) {
        throw IdjPluginFailure('插件包文件已损坏，请重新安装');
      }
      final updated = entry.copyWith(enabled: true, failures: 0);
      index[pluginId] = updated;
      await _writeIndex(index);
      await syncIntoSites();
      return updated;
    }
    final updated = entry.copyWith(enabled: false);
    index[pluginId] = updated;
    await _writeIndex(index);
    await syncIntoSites();
    return updated;
  }

  /// 清数据：只删运行态 `storage.json`，不卸载插件。
  Future<void> clearData(String pluginId) async {
    final dir = await runtimeDir(pluginId);
    final file = File(p.join(dir.path, 'storage.json'));
    if (await file.exists()) {
      await file.delete();
    }
  }

  Future<void> _deleteRuntimeDir(String pluginId) async {
    final dir = await runtimeDir(pluginId);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  // ---------- 已卸载记录 ----------

  Future<File> _subscriptionsFile() async =>
      File(p.join((await root).path, 'subscriptions.json'));

  Future<Map<String, dynamic>> _readSubscriptionsAccount() async {
    final file = await _subscriptionsFile();
    if (!await file.exists()) return {};
    try {
      final decoded = JsonUtils.parse(await file.readAsString());
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return {};
  }

  Future<void> _writeSubscriptionsAccount(Map<String, dynamic> data) async {
    final file = await _subscriptionsFile();
    await file.writeAsString(JsonUtils.encode(data), flush: true);
  }

  /// 读「已卸载」记录：pluginId → 卸载时的版本号。
  Future<Map<String, String>> readUninstalledVersions() async {
    final account = await _readSubscriptionsAccount();
    final raw = account['uninstalled'];
    if (raw is! Map) return {};
    return {
      for (final item in raw.entries)
        '${item.key}': (item.value as Object?)?.toString() ?? '',
    };
  }

  Future<void> _recordUninstalled(String pluginId, String version) async {
    final account = await _readSubscriptionsAccount();
    final records = {
      if (account['uninstalled'] is Map)
        for (final item in (account['uninstalled'] as Map).entries)
          '${item.key}': (item.value as Object?)?.toString() ?? '',
    };
    if (records[pluginId] == version) return;
    records[pluginId] = version;
    account['uninstalled'] = records;
    await _writeSubscriptionsAccount(account);
  }

  Future<void> _clearUninstalledRecord(String pluginId) async {
    final account = await _readSubscriptionsAccount();
    final raw = account['uninstalled'];
    if (raw is! Map || !raw.containsKey(pluginId)) return;
    final records = {
      for (final item in raw.entries)
        '${item.key}': (item.value as Object?)?.toString() ?? '',
    }..remove(pluginId);
    account['uninstalled'] = records;
    await _writeSubscriptionsAccount(account);
  }

  /// 「已卸载隐藏」判定：有已卸载记录、且远程版本不高于卸载时
  /// 版本 → 整条不显示；远程版本更高 → 回到可安装显示。
  static bool marketEntryHiddenAfterUninstall({
    required String remoteVersion,
    required String? uninstalledVersion,
  }) {
    if (uninstalledVersion == null) return false;
    return IdjPluginManifest.compareVersions(remoteVersion, uninstalledVersion) <=
        0;
  }

  // ---------- 看门狗 ----------

  /// 看门狗：累计 3 次非瞬时失败自动停用。网络/环境类错误不计数
  /// （断网不是插件坏了）；契约类错误（权限/域名被拒）也不计数
  /// （宿主与插件包对不上账，重试不会自愈，计进去只会误杀）。
  /// 另设计数冷却：同一次使用里连环失败只计一次，跨次累积到
  /// 3 次照样自动停用。
  static const _failureCooldownMs = 10 * 60 * 1000;

  static const _contractFailureCodes = {'E_PERMISSION', 'E_DOMAIN'};

  static const _transientFailureCodes = {
    'E_NET',
    'E_NETWORK',
    'E_TIMEOUT',
    'E_CF_REQUIRED',
    'E_DNS',
    'E_RATE_LIMIT',
    'E_BLOCKED',
    'E_AUTH',
  };

  static bool isTransientFailureCode(String code) =>
      _transientFailureCodes.contains(code);

  /// [now] 供测试注入时钟，生产调用不传。
  Future<void> recordFailure(
    String pluginId, {
    String code = '',
    DateTime? now,
  }) async {
    if (_transientFailureCodes.contains(code) ||
        _contractFailureCodes.contains(code)) {
      return;
    }
    final index = await readIndex();
    final entry = index[pluginId];
    if (entry == null) return;
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    if (nowMs - entry.lastCountedFailureAt < _failureCooldownMs) return;
    final failures = entry.failures + 1;
    index[pluginId] = entry.copyWith(
      failures: failures,
      lastCountedFailureAt: nowMs,
    );
    if (failures >= 3 && entry.enabled) {
      index[pluginId] = index[pluginId]!.copyWith(enabled: false);
      await _writeIndex(index);
      await syncIntoSites();
      debugPrint('idj 看门狗：插件 $pluginId 累计失败 $failures 次，已自动停用');
      return;
    }
    await _writeIndex(index);
  }

  Future<void> recordSuccess(String pluginId) async {
    final index = await readIndex();
    final entry = index[pluginId];
    if (entry == null ||
        (entry.failures == 0 && entry.lastCountedFailureAt == 0)) {
      return;
    }
    index[pluginId] = entry.copyWith(failures: 0, lastCountedFailureAt: 0);
    await _writeIndex(index);
  }

  // ---------- 站行对账 ----------

  /// 本插件 → DS 站行（与装载器/legado 同范式：直建行不走扫描；
  /// key = 索引里的 siteKey、ext 存 pluginId 供适配层找包、
  /// category 按内容类型显式写、sourceType='idj' 路由分发）。
  T4Site siteForEntry(IdjPluginIndexEntry entry, IdjPluginManifest? manifest) {
    var api = '';
    final domains = manifest?.httpDomains ?? const <String>[];
    for (final domain in domains) {
      if (domain.startsWith('*.')) continue;
      api = 'https://$domain/';
      break;
    }
    return T4Site(
      key: entry.siteKey,
      name: entry.name,
      api: api,
      ext: entry.pluginId,
      category: idjCategoryForType(entry.type) ?? '影视',
      sourceType: 'idj',
    );
  }

  /// 启动/装卸启停对账：以落盘账为准重建/清理 idj 站行（只动
  /// idjSiteKeys 标记内的行，其它来源不碰），并同步透视锁定集
  /// 里 idj 的成人部分（fxp 的键不归本批管，保留原样）。
  Future<void> syncIntoSites() async {
    if (!Get.isRegistered<SiteController>()) return;
    final installed = await listInstalled();
    final want = <String, T4Site>{};
    final adultKeys = <String>[];
    for (final plugin in installed) {
      if (plugin.damaged || !plugin.entry.enabled) continue;
      if (idjCategoryForType(plugin.entry.type) == null) continue;
      if (plugin.entry.siteKey.isEmpty) continue;
      want[plugin.entry.siteKey] = siteForEntry(plugin.entry, plugin.manifest);
      if (plugin.entry.adult) adultKeys.add(plugin.entry.siteKey);
    }
    final c = SiteController.to;
    final stale = c.idjSiteKeys.where((k) => !want.containsKey(k)).toList();
    await c.suspendPersistDuring(() async {
      for (final k in stale) {
        c.removeSite(k);
      }
      for (final site in want.values) {
        c.addSite(site);
      }
    });
    c.markIdjSites(want.keys);
    if (stale.isNotEmpty) c.unmarkIdjSites(stale);
    final locked = SiteThumbService.instance.lockedKeys
        .where((k) => !c.idjSiteKeys.contains(k))
        .toList();
    SiteThumbService.instance.setLockedKeys([...locked, ...adultKeys]);
    Audit.log(
      'idj.sync',
      after: {'sites': '${want.length}', 'stale': '${stale.length}'},
    );
  }

  // ---------- 输入解释器 interpret ----------

  /// 输入解释器：粘贴文本或链接统一分流。M3U 报“请走直播导入”；
  /// TVBox JSON 拒绝；含 `plugins` / `cms` 的走订阅流程；含
  /// `manifest` + `files` 的走安装链；含 `schema` 的单个 manifest
  /// 按 entry 从同目录下载脚本拼成包再走安装链；http(s) 链接先
  /// 下载正文再按内容分流。
  Future<IdjInterpretResult> interpret(String input, {Uri? baseUri}) async {
    final trimmed = input.trim();
    if (trimmed.isEmpty) {
      return IdjInterpretResult(
        kind: IdjInterpretKind.unsupported,
        message: '这个链接不是插件 manifest / .idjplugin / 订阅列表 / M3U',
      );
    }
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      final uri = Uri.tryParse(trimmed);
      if (uri == null) {
        return IdjInterpretResult(
          kind: IdjInterpretKind.unsupported,
          message: '这个链接不是插件 manifest / .idjplugin / 订阅列表 / M3U',
        );
      }
      late final String text;
      try {
        text = await downloadText(uri, maxBytes: 2 * 1024 * 1024);
      } on IdjPluginFailure catch (error) {
        return IdjInterpretResult(
          kind: IdjInterpretKind.unsupported,
          message: error.message,
        );
      }
      return interpretText(text, baseUri: uri);
    }
    return interpretText(trimmed, baseUri: baseUri);
  }

  /// 文本分流（interpret 的内容分支，可单独测，不联网）。
  Future<IdjInterpretResult> interpretText(String text, {Uri? baseUri}) async {
    final trimmed = text.trim();
    if (trimmed.startsWith('#EXTM3U')) {
      return IdjInterpretResult(
        kind: IdjInterpretKind.m3u,
        message: '这是 M3U 频道列表，请走直播导入',
      );
    }
    final decoded = JsonUtils.parse(trimmed);
    if (decoded is! Map) {
      return IdjInterpretResult(
        kind: IdjInterpretKind.unsupported,
        message: '这个链接不是插件 manifest / .idjplugin / 订阅列表 / M3U',
      );
    }
    final json = Map<String, dynamic>.from(decoded);
    if (json.containsKey('sites') ||
        json.containsKey('spider') ||
        json.containsKey('lives')) {
      return IdjInterpretResult(
        kind: IdjInterpretKind.tvbox,
        message: '这是 TVBox 配置，不是 idj1 插件；不支持直接运行 JAR / CatVod / Python 源',
      );
    }
    if (json.containsKey('plugins') || json.containsKey('cms')) {
      final subscription = IdjSubscription.parseJson(
        json,
        baseUri ?? Uri.parse('https://localhost/'),
      );
      return IdjInterpretResult(
        kind: IdjInterpretKind.subscription,
        message: '订阅：${subscription.name}',
        subscription: subscription,
      );
    }
    if (json.containsKey('manifest') && json.containsKey('files')) {
      return IdjInterpretResult(
        kind: IdjInterpretKind.bundle,
        message: '插件包',
        bundleText: trimmed,
      );
    }
    if (json.containsKey('schema')) {
      // 裸 manifest：按 entry 从同目录下载脚本，拼成包再走安装链。
      if (baseUri == null) {
        return IdjInterpretResult(
          kind: IdjInterpretKind.unsupported,
          message: '这是单个 manifest，缺少入口脚本地址，请用链接安装或直接粘贴 .idjplugin 包',
        );
      }
      final manifest = IdjPluginManifest.fromJson(json);
      if (manifest.entry.isEmpty) {
        return IdjInterpretResult(
          kind: IdjInterpretKind.unsupported,
          message: '不是合法的 .idjplugin（缺少 manifest 或入口脚本）',
        );
      }
      final scriptUri = baseUri.resolve(manifest.entry);
      late final String script;
      try {
        script = await downloadText(scriptUri, maxBytes: 2 * 1024 * 1024);
      } on IdjPluginFailure catch (error) {
        return IdjInterpretResult(
          kind: IdjInterpretKind.unsupported,
          message: error.message,
        );
      }
      final bundleText = JsonUtils.encode({
        'manifest': json,
        'files': {manifest.entry: script},
      });
      return IdjInterpretResult(
        kind: IdjInterpretKind.bundle,
        message: '插件包',
        bundleText: bundleText,
      );
    }
    return IdjInterpretResult(
      kind: IdjInterpretKind.unsupported,
      message: '这个链接不是插件 manifest / .idjplugin / 订阅列表 / M3U',
    );
  }

  // ---------- 下载器 ----------

  /// 下载器：只接受无凭证 HTTPS 公网域名、443 端口、非 IP 字面
  /// 量；不自动跟随跳转（手动最多 6 跳，每跳重验规则）；请求
  /// 20 秒、资源 30 秒超时；解析到本机 / 内网直接拒绝；单文件
  /// 上限由 [maxBytes] 定（订阅 1MB、插件包 2MB）。
  /// DS 差异：无 DoH/镜像回退（DS 无 NetResilience 体系）。
  Future<String> downloadText(Uri uri, {required int maxBytes}) async {
    final override = debugDownloadOverride;
    if (override != null) return override(uri, maxBytes: maxBytes);
    final bytes = await _downloadBytesOnce(uri, maxBytes: maxBytes);
    try {
      return utf8.decode(bytes);
    } catch (_) {
      throw IdjPluginFailure('下载失败：内容不是合法文本');
    }
  }

  Future<List<int>> _downloadBytesOnce(Uri uri, {required int maxBytes}) async {
    var current = uri;
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 20);
    try {
      for (var hop = 0; hop <= 6; hop++) {
        await _validateDownloadUri(current);
        final request = await client.getUrl(current);
        request.followRedirects = false;
        request.headers.set(
          HttpHeaders.userAgentHeader,
          'DuoyuanHeying plugin-installer',
        );
        final response = await request.close().timeout(
          const Duration(seconds: 20),
          onTimeout: () => throw IdjPluginFailure('下载超时（20 秒）'),
        );
        final location = response.headers.value(HttpHeaders.locationHeader);
        if ((response.statusCode == 301 ||
                response.statusCode == 302 ||
                response.statusCode == 303 ||
                response.statusCode == 307 ||
                response.statusCode == 308) &&
            location != null &&
            location.isNotEmpty) {
          if (hop == 6) {
            throw IdjPluginFailure('下载失败：跳转次数过多');
          }
          current = current.resolve(location);
          await response.drain<void>();
          continue;
        }
        if (response.statusCode != 200) {
          await response.drain<void>();
          throw IdjPluginFailure('下载失败：HTTP ${response.statusCode}');
        }
        final bytes = <int>[];
        await for (final chunk in response.timeout(
          const Duration(seconds: 30),
          onTimeout: (_) => throw IdjPluginFailure('下载超时（30 秒）'),
        )) {
          bytes.addAll(chunk);
          if (bytes.length > maxBytes) {
            throw IdjPluginFailure('下载失败：文件超过上限');
          }
        }
        return bytes;
      }
      throw IdjPluginFailure('下载失败：跳转次数过多');
    } on IdjPluginFailure {
      rethrow;
    } catch (error) {
      debugPrint('idj 下载失败（$current）：$error');
      throw IdjPluginFailure('下载失败：网络连接不通或对方无响应，请检查网络后重试');
    } finally {
      client.close(force: true);
    }
  }

  /// 每跳重验：https、无凭证、443 端口、非 IP 字面量、非本机/内网。
  Future<void> _validateDownloadUri(Uri uri) async {
    if (uri.scheme != 'https') {
      throw IdjPluginFailure('这个地址不是合法的插件下载地址（只支持 HTTPS 公网地址）');
    }
    if (uri.userInfo.isNotEmpty) {
      throw IdjPluginFailure('这个地址不是合法的插件下载地址（只支持 HTTPS 公网地址）');
    }
    if (uri.hasPort && uri.port != 443) {
      throw IdjPluginFailure('这个地址不是合法的插件下载地址（只支持 HTTPS 公网地址）');
    }
    final host = uri.host.toLowerCase();
    if (host.isEmpty ||
        host == 'localhost' ||
        host.endsWith('.local') ||
        RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(host) ||
        host.contains(':')) {
      throw IdjPluginFailure('这个地址不是合法的插件下载地址（只支持 HTTPS 公网地址）');
    }
    List<InternetAddress> addresses;
    try {
      addresses = await InternetAddress.lookup(host);
    } catch (_) {
      throw IdjPluginFailure('下载失败：域名无法解析');
    }
    for (final address in addresses) {
      if (_isPrivateOrLoopback(address)) {
        throw IdjPluginFailure('这个地址不是合法的插件下载地址（只支持 HTTPS 公网地址）');
      }
    }
  }

  static bool _isPrivateOrLoopback(InternetAddress address) {
    if (address.isLoopback || address.isLinkLocal) return true;
    if (address.type == InternetAddressType.IPv4) {
      final raw = address.rawAddress;
      if (raw.length == 4) {
        if (raw[0] == 10) return true;
        if (raw[0] == 172 && raw[1] >= 16 && raw[1] <= 31) return true;
        if (raw[0] == 192 && raw[1] == 168) return true;
      }
      return false;
    }
    final raw = address.rawAddress;
    if (raw.isNotEmpty && (raw[0] & 0xfe) == 0xfc) return true;
    if (raw.length >= 2 && raw[0] == 0xfe && (raw[1] & 0xc0) == 0x80) {
      return true;
    }
    return false;
  }

  // ---------- 订阅 ----------

  Future<List<String>> _subscriptionUrls() async {
    final account = await _readSubscriptionsAccount();
    final raw = account['urls'];
    if (raw is! List) return const [];
    return [for (final u in raw) if (u != null) u.toString()];
  }

  Future<void> _saveSubscriptionUrls(List<String> urls) async {
    final account = await _readSubscriptionsAccount();
    account['urls'] = urls;
    await _writeSubscriptionsAccount(account);
  }

  /// 订阅内容不持久化：每次打开区段时重拉；失败只记 error 不丢
  /// 旧列表。内置远程索引永远排第一（用户又贴了同一地址也不
  /// 重复拉）。
  Future<List<IdjSubscription>> loadSubscriptions() async {
    final userUrls = await _subscriptionUrls();
    final urls = <String>[
      idjBuiltInSubscriptionUrl,
      for (final url in userUrls)
        if (url != idjBuiltInSubscriptionUrl) url,
    ];
    final result = <IdjSubscription>[];
    for (final url in urls) {
      final uri = Uri.tryParse(url);
      if (uri == null) continue;
      try {
        final text = await downloadText(uri, maxBytes: 1024 * 1024);
        final decoded = JsonUtils.parse(text);
        if (decoded is! Map) {
          throw IdjPluginFailure('订阅内容不是合法 JSON');
        }
        final subscription = IdjSubscription.parseJson(
          Map<String, dynamic>.from(decoded),
          uri,
        );
        _subscriptionCache[url] = subscription;
        result.add(subscription);
      } catch (error) {
        final cached = _subscriptionCache[url];
        if (cached != null) {
          final failed = cached.withError(error.toString());
          _subscriptionCache[url] = failed;
          result.add(failed);
        } else {
          final failed = IdjSubscription(
            url: url,
            name: '',
            plugins: const [],
            cms: const [],
            error: error.toString(),
          );
          _subscriptionCache[url] = failed;
          result.add(failed);
        }
      }
    }
    return result;
  }

  /// 逐个重拉（与 [loadSubscriptions] 同款：失败留旧列表记 error）。
  Future<List<IdjSubscription>> refreshSubscriptions() => loadSubscriptions();

  /// 添加订阅先拉取一次成功才保存（失败不保存地址）。
  Future<IdjSubscription> addSubscription(String url) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) {
      throw IdjPluginFailure('这个地址不是合法的插件下载地址（只支持 HTTPS 公网地址）');
    }
    final text = await downloadText(uri, maxBytes: 1024 * 1024);
    final decoded = JsonUtils.parse(text);
    if (decoded is! Map) {
      throw IdjPluginFailure('订阅内容不是合法 JSON');
    }
    final subscription = IdjSubscription.parseJson(
      Map<String, dynamic>.from(decoded),
      uri,
    );
    final urls = await _subscriptionUrls();
    if (!urls.contains(url.trim())) {
      await _saveSubscriptionUrls([...urls, url.trim()]);
    }
    _subscriptionCache[url.trim()] = subscription;
    return subscription;
  }

  /// 删除订阅只删地址，不卸载已装插件（已装插件独立存在）。
  /// 内置远程索引不可删：删它直接返回，下次照样拉它。
  Future<void> removeSubscription(String url) async {
    if (idjIsBuiltInSubscription(url)) return;
    final urls = await _subscriptionUrls();
    await _saveSubscriptionUrls(urls.where((item) => item != url).toList());
    _subscriptionCache.remove(url);
  }

  /// 从订阅安装一个插件：按 manifestUrl 下载正文再分流（包 JSON
  /// 直接装；裸 manifest 从同目录下载脚本拼包再装）。
  Future<IdjInstalledPlugin> installFromSubscriptionPlugin(
    IdjSubscriptionPlugin plugin, {
    IdjProbeFn? probe,
  }) async {
    try {
      return await _installFromSubscriptionPluginInner(plugin, probe: probe);
    } on IdjPluginFailure {
      rethrow;
    } catch (error) {
      debugPrint('idj 订阅安装失败（未包装异常兜底）：$error');
      throw IdjPluginFailure('安装失败：插件没能装上，请稍后重试');
    }
  }

  Future<IdjInstalledPlugin> _installFromSubscriptionPluginInner(
    IdjSubscriptionPlugin plugin, {
    IdjProbeFn? probe,
  }) async {
    if (plugin.manifest != null) {
      // 内联 manifest：没有脚本地址，无法拼包，明确报错。
      throw IdjPluginFailure('该订阅条目只有 manifest、没有插件包地址，无法安装');
    }
    if (plugin.manifestUrl.isEmpty) {
      throw IdjPluginFailure('该订阅条目没有插件地址，无法安装');
    }
    final uri = Uri.tryParse(plugin.manifestUrl);
    if (uri == null) {
      throw IdjPluginFailure('该订阅条目没有合法的插件地址，无法安装');
    }
    final text = await downloadText(uri, maxBytes: 2 * 1024 * 1024);
    final interpreted = await interpretText(text, baseUri: uri);
    if (interpreted.kind != IdjInterpretKind.bundle ||
        interpreted.bundleText == null) {
      throw IdjPluginFailure(interpreted.message);
    }
    return installBundleText(interpreted.bundleText!, probe: probe);
  }

  // ---------- 自动更新（订阅索引路线） ----------

  /// 自动更新：插件第一次由用户手动装上后，之后把各订阅索引里
  /// version 高于已装 version 的条目静默装上，全程无确认、无
  /// 提示、无角标。只更新已经装过的插件；单个失败只记日志、
  /// 保留旧版，不打断其余；包已损坏的跳过（那是重装的事）。
  /// 返回真正更新成功的 pluginId 列表。
  Future<List<String>> autoUpdateFromSubscriptions(
    List<IdjSubscription> subscriptions,
  ) async {
    final index = await readIndex();
    if (index.isEmpty) return const [];
    final bestById = <String, IdjSubscriptionPlugin>{};
    for (final subscription in subscriptions) {
      for (final plugin in subscription.plugins) {
        if (!index.containsKey(plugin.id)) continue;
        final current = bestById[plugin.id];
        if (current == null ||
            IdjPluginManifest.compareVersions(plugin.version, current.version) >
                0) {
          bestById[plugin.id] = plugin;
        }
      }
    }
    final updated = <String>[];
    for (final entry in index.values) {
      final candidate = bestById[entry.pluginId];
      if (candidate == null) continue;
      if (IdjPluginManifest.compareVersions(candidate.version, entry.version) <=
          0) {
        continue;
      }
      final fresh = (await readIndex())[entry.pluginId];
      if (fresh == null) continue;
      if (IdjPluginManifest.compareVersions(candidate.version, fresh.version) <=
          0) {
        continue;
      }
      if (await readInstalledManifest(entry.pluginId) == null) {
        debugPrint('idj 自动更新：${entry.pluginId} 包文件不可用，跳过');
        continue;
      }
      try {
        final installed = await installFromSubscriptionPlugin(candidate);
        if (IdjPluginManifest.compareVersions(
              installed.entry.version,
              entry.version,
            ) >
            0) {
          updated.add(entry.pluginId);
          debugPrint(
            'idj 自动更新：${entry.pluginId} ${entry.version} → '
            '${installed.entry.version}',
          );
        }
      } catch (error) {
        debugPrint('idj 自动更新：${entry.pluginId} 失败，保留旧版：$error');
      }
    }
    return updated;
  }

  // ---------- 更新检查 ----------

  /// 更新检查：只对 manifest 写了 `update.url` 的插件拉新
  /// manifest 比 semver；手动触发。订阅里的更新走
  /// [autoUpdateFromSubscriptions] 静默自动装，不靠界面摆
  /// 「更新」按钮。
  Future<List<IdjUpdateCandidate>> checkUpdates() async {
    final index = await readIndex();
    final candidates = <IdjUpdateCandidate>[];
    for (final entry in index.values) {
      final manifest = await readInstalledManifest(entry.pluginId);
      if (manifest == null || manifest.updateUrl.isEmpty) continue;
      final uri = Uri.tryParse(manifest.updateUrl);
      if (uri == null) continue;
      try {
        final text = await downloadText(uri, maxBytes: 1024 * 1024);
        final decoded = JsonUtils.parse(text);
        if (decoded is! Map) continue;
        final latest = IdjPluginManifest.fromJson(
          Map<String, dynamic>.from(decoded),
        );
        if (IdjPluginManifest.compareVersions(latest.version, entry.version) >
            0) {
          candidates.add(
            IdjUpdateCandidate(
              pluginId: entry.pluginId,
              currentVersion: entry.version,
              latestVersion: latest.version,
              manifest: latest,
            ),
          );
        }
      } catch (error) {
        debugPrint('idj 更新检查：${entry.pluginId} 拉取失败：$error');
        continue;
      }
    }
    return candidates;
  }
}

/// 看门狗记账是旁路动作的收口（引擎客户端用）：不等待、不让它
/// 的失败影响调用结果。
void idjWatchdog(Future<void> future) {
  unawaited(future.then((_) {}, onError: (_) {}));
}
