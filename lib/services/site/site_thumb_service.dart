import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path_provider/path_provider.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/t4/t4_client.dart';
import 'package:ds_player/utils/json_utils.dart';

/// 站点透视取数函数：按站拉一次首页、随机挑一张封面地址；
/// 拉不到 / 超时 / 无封面 / 抛错一律回 null，不编假地址。
typedef SiteThumbFetcher = Future<String?> Function(T4Site site);

/// 默认取数（照凡人 fetchSiteHomeCover 口径）：走 T4Client.home()
/// 首页目录，15 秒超时；从有封面的条目里等概率随机取一张。随机只
/// 发生在首次取数，取到的地址进缓存后固定，不会每次打开换一张。
/// Web 源无协议层（home 恒空）直接跳过，省一次空转调用。
Future<String?> fetchSiteHomeCover(T4Site site) async {
  if (site.key.isEmpty || site.isWeb) return null;
  try {
    final res = await T4Client(site)
        .home()
        .timeout(SiteThumbService.fetchTimeout);
    if (res == null) return null;
    final covers = [
      for (final v in res.list)
        if (v.vodPic.trim().isNotEmpty) v.vodPic.trim(),
    ];
    if (covers.isEmpty) return null;
    covers.shuffle(math.Random());
    return covers.first;
  } catch (_) {
    return null;
  }
}

/// 站点透视封面地址服务（多源合映规格单第四节，2026-12-01）：只存
/// 「站 key → 封面 URL」映射，不存图片本体（图片走 T4Image 自己的
/// 磁盘缓存）。形态照凡人 SiteThumbCache 现行口径逐项对齐——
///
/// - 内存 Map + 落盘应用支持目录 site_thumbs.json，写串行化；
/// - 只记成功：取数回 null / 抛错不写缓存，下次打开重拉，死站
///   恢复后自然有图；
/// - 在途去重：同站并发共享同一个 Future；并发上限 4；
/// - 无过期、无容量上限（与凡人原版同一取舍）；磁盘 JSON 损坏
///   当空缓存，不抛错；
/// - **成人锁定站不取不露**：[lockedKeys] 内的站 key，thumbUrlFor
///   直接回 null——不调取数、不读缓存，卡片恒回落站标/首字块。
///   锁定集由 .exe 装载器按包内站行 adult 标记维护（见 fxp_loader
///   的 _syncThumbLockedKeys），DS 本体无成人门禁状态，adult 标记
///   即锁定信号（凡人口径：未解锁站组表时已过滤，此处等价落到
///   「封面层不取不露」，站行本身仍可点选播放）。
class SiteThumbService {
  SiteThumbService({
    Future<Directory> Function()? directoryProvider,
    SiteThumbFetcher? fetcher,
  })  : _directoryProvider = directoryProvider ?? getApplicationSupportDirectory,
        _fetcher = fetcher ?? fetchSiteHomeCover;

  static final SiteThumbService instance = SiteThumbService();

  static const maxConcurrent = 4;
  static const fetchTimeout = Duration(seconds: 15);
  static const _fileName = 'site_thumbs.json';

  final Future<Directory> Function() _directoryProvider;
  final SiteThumbFetcher _fetcher;
  final Map<String, String> _map = {};
  final Map<String, Future<String?>> _pending = {};
  final List<Completer<void>> _waiters = [];
  final Set<String> _lockedKeys = {};
  int _inFlight = 0;
  bool _loaded = false;
  bool _loading = false;
  Future<void> _writes = Future<void>.value();

  /// 成人锁定站 key 集（只读快照）：命中即不取不露。
  Set<String> get lockedKeys => Set.unmodifiable(_lockedKeys);

  bool isLocked(String siteKey) => _lockedKeys.contains(siteKey);

  /// 整体替换锁定集（装载器在安装/卸载/启动对账后调用）。
  void setLockedKeys(Iterable<String> keys) {
    _lockedKeys
      ..clear()
      ..addAll(keys.where((k) => k.isNotEmpty));
  }

  /// 同步快读：只查内存、不触发加载。弹窗首帧画卡用它决定先画图
  /// 还是先占位。锁定站恒回 null（不露已缓存地址）。
  String? cachedUrl(String siteKey) =>
      isLocked(siteKey) ? null : _map[siteKey];

  Future<void> _ensureLoaded() async {
    if (_loaded || _loading) return;
    _loading = true;
    try {
      final directory = await _directoryProvider();
      final file = File('${directory.path}/$_fileName');
      if (await file.exists()) {
        final decoded = JsonUtils.parse(await file.readAsString());
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            if (entry.key is String && entry.value is String) {
              _map[entry.key as String] = entry.value as String;
            }
          }
        }
      }
    } catch (_) {
      // 损坏 / 读不到当空缓存。
      _map.clear();
    }
    _loaded = true;
    _loading = false;
  }

  /// 直接写一条（测试 / 预置用）：内存 + 排队落盘。
  Future<void> put(String siteKey, String url) async {
    await _ensureLoaded();
    _map[siteKey] = url;
    _queueWrite();
  }

  /// 取某站的封面地址：锁定站直接回 null（不取不露）；缓存命中
  /// 直接回；未命中走取数拉一次（同站并发去重、全站并发限流），
  /// 成功才记缓存。
  Future<String?> thumbUrlFor(T4Site site) async {
    if (isLocked(site.key)) return null;
    await _ensureLoaded();
    final cached = _map[site.key];
    if (cached != null) return cached;
    final pending = _pending[site.key];
    if (pending != null) return pending;
    final future = _fetchAndCache(site);
    _pending[site.key] = future;
    try {
      return await future;
    } finally {
      _pending.remove(site.key);
    }
  }

  Future<String?> _fetchAndCache(T4Site site) async {
    await _acquire();
    try {
      String? url;
      try {
        url = await _fetcher(site);
      } catch (_) {
        url = null;
      }
      if (url == null || url.isEmpty) return null;
      // 取数期间被新标记锁定（装载器刚落账）→ 不记缓存、不外露。
      if (isLocked(site.key)) return null;
      _map[site.key] = url;
      _queueWrite();
      return url;
    } finally {
      _release();
    }
  }

  Future<void> _acquire() async {
    if (_inFlight < maxConcurrent) {
      _inFlight++;
      return;
    }
    final waiter = Completer<void>();
    _waiters.add(waiter);
    await waiter.future;
    _inFlight++;
  }

  void _release() {
    _inFlight--;
    if (_waiters.isNotEmpty) {
      _waiters.removeAt(0).complete();
    }
  }

  void _queueWrite() {
    _writes = _writes.then((_) async {
      try {
        final directory = await _directoryProvider();
        final file = File('${directory.path}/$_fileName');
        await file.writeAsString(JsonUtils.encode(_map), flush: true);
      } catch (_) {
        // 写失败只丢本次，内存照常可用。
      }
    });
  }

  /// 等待已排队的落盘完成（测试用）。
  Future<void> settleWrites() => _writes;

  @visibleForTesting
  void resetForTest() {
    _map.clear();
    _pending.clear();
    _waiters.clear();
    _lockedKeys.clear();
    _inFlight = 0;
    _loaded = false;
    _loading = false;
    _writes = Future<void>.value();
  }
}
