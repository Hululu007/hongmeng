/// 网盘管理成站对账（docs/lab/NETDISKS-DESIGN.md §四）：把
/// NetdiskStore 里「启用 ∩ 成站总开关开」的服务器账号注册为片库
/// py-local 站点（官方 nd_spider.py 驱动），停用/删除/关总开关的
/// 连带下线。由 NetdiskStore.stationSyncHook 触发（main 装配段
/// bind() 绑定）——store 本身不反向依赖站点表。
///
/// 与五家网盘的「网盘当站」（CloudDriveStations）完全分开：这里是
/// Emby/WebDAV/Alist 自建服务器，站点 key 前缀 `py-netdisk-`。
library;

import 'dart:io';

import 'package:ds_player/models/t4/t4.dart' show T4Site;
import 'package:ds_player/services/py_plugin/py_source_store.dart';
import 'package:ds_player/services/site/site_service.dart' show SiteController;
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/path_utils.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:flutter/services.dart' show rootBundle;
import 'package:get/get.dart';
import 'package:path/path.dart' as p;

import 'netdisk_account.dart';
import 'netdisk_store.dart';

abstract final class NetdiskStationSync {
  /// 站点 key 前缀（含官方 py-netdisk 命名口径）。
  static const siteKeyPrefix = 'py-netdisk-';

  static String siteKeyOf(String accountId) => '$siteKeyPrefix$accountId';

  static bool isNetdiskSiteKey(String key) => key.startsWith(siteKeyPrefix);

  /// 装配绑定（main.dart 装配段调用一次）：store 的成站钩子指向本
  /// 对账实现。
  static void bind() {
    NetdiskStore.stationSyncHook = (store) => sync(store);
  }

  /// 期望成站的账号 id 集（纯函数，契约测试钉版）：启用 ∩ 总开关开。
  @visibleForTesting
  static Set<String> desiredAccountIds(
    List<NetdiskAccount> accounts, {
    required bool gateOpen,
  }) {
    if (!gateOpen) return const {};
    return {for (final a in accounts) if (a.enabled) a.id};
  }

  /// 全量对账（幂等）：期望集逐个 upsert、集外同前缀站点逐个下线、
  /// 蜘蛛外部路径按期望集注册/注销。任何失败只记日志不抛——账号
  /// 增删改不能被成站失败连坐。
  static Future<void> sync(NetdiskStore store) async {
    try {
      if (!Get.isRegistered<SiteController>()) return;
      final desiredIds = desiredAccountIds(
        store.accounts,
        gateOpen: Pref.showNetdiskTab,
      );
      final spiderPath = await _ensureSpiderFile();
      if (spiderPath == null) return; // 蜘蛛释放失败：保留现状，下次再对
      final sites = SiteController.to;
      final desiredKeys = <String>{};
      for (final a in store.accounts) {
        if (!desiredIds.contains(a.id)) continue;
        final key = siteKeyOf(a.id);
        desiredKeys.add(key);
        final secrets = await store.secretsOf(a.id);
        final site = T4Site(
          key: key,
          name: a.name,
          api: '',
          ext: JsonUtils.encode(
            netdiskCfgOf(a, pass: secrets.pass, token: secrets.token),
          ),
          category: '影视',
          sourceType: 'py-local',
        );
        if (sites.sites.any((s) => s.key == key)) {
          sites.updateSite(site);
        } else {
          sites.addSite(site);
        }
      }
      // 集外同前缀站点下线（停用/删除/总开关关都收口到这里）
      final staleKeys = [
        for (final s in sites.sites)
          if (isNetdiskSiteKey(s.key) && !desiredKeys.contains(s.key)) s.key,
      ];
      for (final k in staleKeys) {
        sites.removeSite(k);
      }
      // 蜘蛛文件外部路径：期望集注册、其余账号注销
      if (desiredKeys.isNotEmpty) {
        PySourceStore.registerExternalLocalPaths({
          for (final k in desiredKeys) k: spiderPath,
        });
      }
      final deadKeys = [
        for (final a in store.accounts)
          if (!desiredKeys.contains(siteKeyOf(a.id))) siteKeyOf(a.id),
      ];
      if (deadKeys.isNotEmpty) {
        PySourceStore.unregisterExternalLocalPaths(deadKeys);
      }
    } catch (e) {
      debugPrint('[netdisks] station sync failed: $e');
    }
  }

  /// 官方蜘蛛资产释放：assets/py/nd_spider.py → 支持目录
  /// netdisks/nd_spider.py（内容变了才写）。失败回 null。
  static Future<String?> _ensureSpiderFile() async {
    try {
      final target = p.join(appSupportDirPath, 'netdisks', 'nd_spider.py');
      final file = File(target);
      final content = await rootBundle.loadString('assets/py/nd_spider.py');
      if (!await file.exists() || await file.readAsString() != content) {
        await file.parent.create(recursive: true);
        await file.writeAsString(content);
      }
      return target;
    } catch (e) {
      debugPrint('[netdisks] spider release failed: $e');
      return null;
    }
  }
}
