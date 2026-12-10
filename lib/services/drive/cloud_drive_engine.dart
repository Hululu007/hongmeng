/// 网盘引擎：把五家网盘的客户端结果归一成魔蚁的目录/详情/播放模型。
///
/// 网盘作为一个“站”进站点列表（id `cloud:<网盘>`），文件夹作分类下钻，
/// 视频文件作卡片，走现有的浏览与播放链路，不做文件管理器式素列表。
///
/// 文件夹浏览：根目录列顶层文件夹卡 + 本夹视频卡；点文件夹卡以
/// `folderId` 为 category 再次请求目录，逐级下钻、层级不限（复用
/// Drama kind=folder 的现有下钻链路）；根目录首张卡是虚拟文件夹
/// “全部”，点进去是跨文件夹聚合视图（遍历上限见 [_AggregateCaps]）。
/// 夹内搜索：有站方搜索接口的用接口，没有的取当前夹列表按名过滤。
///
/// 剧集分组（飞牛式媒体库组织）：同一目录里文件名解析出同一剧名
/// + 不同集号的视频归成一个“剧集”条目，进详情选集；单集、无集号、
/// 集号重复的文件保持单卡，不硬归。光盘结构：VIDEO_TS/BDMV 文件夹
/// 归成一个光盘条目，VOB 分段归成一个“正片”条目；光盘只走 mpv。
///
/// 封面：①网盘缩略图 ②同夹同名图片的缩略图 ③占位；来源记在缓存里，
/// 详情页 tags 如实标注。直链播放：视频/音频取直链进自有播放器，
/// 不嵌网盘官方网页播放器；图片走 pics:// 浏览；字幕与其他类型只
/// 展示、不可播。疑似广告视频默认隐藏（设置里可显示），只过滤显示，
/// 绝不删文件。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'package:ds_player/utils/json_utils.dart';

import 'cloud_drive_models.dart';
import 'cloud_115_offline.dart';
import 'cloud_credential_store.dart';
import 'cloud_drive_types.dart';
import 'cloud_filename.dart';

import 'cloud_providers.dart';

part 'cloud_drive_engine_catalog.dart';
part 'cloud_drive_engine_resolve.dart';

/// “全部”聚合视图的遍历上限（与 TVBox_Web 的 maxDepth 3 口径一致，
/// 再加文件夹数与条数上限，避免大网盘一次遍历拖垮界面）。
class _AggregateCaps {
  /// 最多遍历多少个文件夹。
  static const maxFolders = 24;

  /// 最多汇总多少条视频。
  static const maxVideos = 300;

  /// 最多下钻几层（根目录为第 1 层）。
  static const maxDepth = 3;

  /// 每个文件夹最多取几页（聚合时只取前 2 页，避免单夹巨量拖慢）。
  static const maxPagesPerFolder = 2;
}

/// “全部”聚合视图的虚拟分类 id（文件夹卡的 folderId）。
const cloudDriveAllCategory = '__all__';

/// 目录页内存缓存条目：一个文件夹一页的原始文件列表。
class _FolderPageEntry {
  const _FolderPageEntry(this.files, this.hasMore);
  final List<CloudDriveFile> files;
  final bool hasMore;
}

/// 目录里一条卡片的缓存条目（详情/播放时取回文件信息与封面来源）。
class _CachedEntry {
  const _CachedEntry({required this.file, required this.coverSource});

  final CloudDriveFile file;
  final CloudCoverSource coverSource;
}

/// 剧集分组条目：成员文件按集号排序，详情时展开为选集。
class _GroupedEntry {
  const _GroupedEntry({
    required this.members,
    required this.episodeTitles,
    required this.episodeNumbers,
    required this.coverSource,
    this.forceMpv = false,
  });

  /// 成员文件（已按集号升序；VOB 组只有最大的一个 VOB）。
  final List<CloudDriveFile> members;

  /// 与 [members] 一一对应的选集标题（“第X集”或“正片”）。
  final List<String> episodeTitles;

  /// 与 [members] 一一对应的集号（选集排序与续播定位用）。
  final List<int> episodeNumbers;
  final CloudCoverSource coverSource;

  /// VOB 正片组强制走 mpv（DVD 内容）；普通剧集组为假。
  final bool forceMpv;
}

/// 光盘条目：详情时现取文件夹内容找正片文件。
class _DiscEntry {
  const _DiscEntry({
    required this.providerId,
    required this.folderId,
    required this.discType,
    this.encrypted = false,
  });

  final String providerId;
  final String folderId;

  /// 'dvd'（VIDEO_TS）或 'bd'（BDMV）。
  final String discType;

  /// 是否检出 AACS 加密（BDMV 里有 AACS 文件夹时为真，播不了）。
  final bool encrypted;
}

/// FNV-1a 32 位哈希（十六进制）：分组 id 须跨进程稳定，String.hashCode
/// 不保证跨次运行一致，不能用。
String _fnv1aHex(String value) {
  var hash = 0x811c9dc5;
  for (final unit in value.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

class CloudDriveEngine {
  CloudDriveEngine({
    required CloudCredentialStore credentialStore,
    required http.Client httpClient,
    required bool Function() showSuspectedAds,
    Map<String, CloudDriveProvider>? providers,
    Future<Directory> Function()? catalogCacheDir,
  }) : _credentialStore = credentialStore,
       _httpClient = httpClient,
       _showSuspectedAds = showSuspectedAds,
       _catalogCacheDir = catalogCacheDir,
       _providers = providers ??
           {for (final p in createCloudDriveProviders()) p.id: p} {
    for (final provider in _providers.values) {
      provider.onCredentialsRefreshed = (providerId, credentials) {
        _credentialStore.save(providerId, credentials);
        _clearCatalogCaches();
      };
      provider.onSessionExpired = (providerId, expiredCookie) {
        // 只清「存着的正是那份过期凭证」的情况：在途旧请求的过期
        // 报错不许清掉刚重新登录的新凭证。
        final stored = _credentialStore.load(providerId);
        if (stored != null &&
            (stored.fields['cookie'] ?? '') == expiredCookie) {
          _credentialStore.clear(providerId);
          _clearCatalogCaches();
        }
      };
    }
  }

  final CloudCredentialStore _credentialStore;
  final http.Client _httpClient;
  final bool Function() _showSuspectedAds;
  final Map<String, CloudDriveProvider> _providers;

  /// 卡片缓存（详情/播放时取回文件信息），简单 FIFO，上限 500 条。
  final Map<String, _CachedEntry> _cache = {};
  static const _cacheCap = 500;

  /// 整理路径缓存（2026-11-30 自动整理批）：「网盘|锚点|
  /// 段/段/…」→ 已解析出的夹 (id, 全路径)。整理是成批同
  /// 前缀移动（媒体库/女优专辑被几十个文件共用），逐级列
  /// 夹只走一遍——防封控口径下不为整理猛刷列表接口。建夹
  /// 失败不入缓存；进程重启自然重解析。
  final Map<String, ({String id, String path})> _organizeFolderIds = {};

  /// 剧集分组缓存（卡片 id → 分组成员），与 [_cache] 同口径 FIFO。
  final Map<String, _GroupedEntry> _groups = {};

  /// 光盘条目缓存（卡片 id → 光盘文件夹信息），与 [_cache] 同口径 FIFO。
  final Map<String, _DiscEntry> _discs = {};

  /// 目录页缓存（2026-11-27 问题 6「文件夹秒开」）：片库站入口
  /// 与网盘页都经本引擎取目录，此前零缓存、每次点文件夹都现拉
  /// 网络，弱网下点完长时间没动静。两级缓存：
  /// - 内存层存原始文件页（键 '<盘>|<文件夹>|<页>'），命中后
  ///   照常走 _toCatalogPage 转换（文件条目/分组/光盘缓存一并
  ///   重建），同时后台静默刷新，数据变了下一开就是新的；
  /// - 落盘层存转换后的条目页精简字段（Drama 的 JSON：标题/
  ///   封面/类型/文件夹 id 等展示字段，不含凭证与取链私有字
  ///   段），重启软件后第一开也能先出画、再后台刷新回填。
  /// 凭证刷新/会话过期即整表清掉，不给换账号后看旧账号目录
  /// 的机会。落盘目录由构造方注入（测试不注入即禁用落盘）。
  final Map<String, _FolderPageEntry> _folderPages = {};
  static const _folderPageCap = 96;
  final Set<String> _refreshingPages = {};
  final Map<String, CatalogPage> _diskPages = {};
  static const _diskPageCap = 128;
  Future<void>? _diskLoadFuture;
  Timer? _diskWriteTimer;
  final Future<Directory> Function()? _catalogCacheDir;

  /// 目录页静默刷新发现新文件的钩子（2026-11-29 刮削后台
  /// 自动批挂）：刷新成功且新页里有旧页没有的文件 id 时，
  /// 以 (网盘 id, 文件夹 id, 新出现的文件) 回调一次。队列
  /// 侧据此把新文件喂进后台刮削；钩子本身不做任何判定，
  /// 回调抛错不影响刷新主流程。
  void Function(
    String providerId,
    String folderId,
    List<CloudDriveFile> newFiles,
  )?
  onFolderPageRefreshed;

  /// STRM 内容读取上限（指针文件只有几行，8KB 足够；超了也只取前 8KB）。
  static const _strmMaxBytes = 8192;

  /// STRM 内容读取超时。
  static const _strmTimeout = Duration(seconds: 15);

  /// 站点 id `cloud:<网盘>` → 网盘 id；不是网盘站返回 ''。
  static String providerIdOf(String sourceId) {
    if (!sourceId.startsWith('cloud:')) return '';
    return sourceId.substring('cloud:'.length);
  }

  /// 站点 id 是否网盘站。
  static bool isCloudSource(String sourceId) => sourceId.startsWith('cloud:');

  /// 卡片 id：`<网盘>:<文件 id>`（跨网盘不重，目录合并去重不串台）。
  static String dramaId(String providerId, String fileId) => '$providerId:$fileId';

  /// 从卡片 id 还原文件 id（去掉 `<网盘>:` 前缀）。
  static String fileIdOf(String dramaIdValue) {
    final idx = dramaIdValue.indexOf(':');
    return idx < 0 ? dramaIdValue : dramaIdValue.substring(idx + 1);
  }

  /// 播放历史文件 id：多集按集归一（集 id 非空优先取集），
  /// 单文件回落整剧——与解析侧身份口径一致，防多集剧共用一条
  /// 断点串集（旧口径传剧级 id，各集位置互相覆盖且不记集）。
  static String historyFileIdOf(String dramaIdValue, String episodeIdValue) =>
      episodeIdValue.isNotEmpty
          ? fileIdOf(episodeIdValue)
          : fileIdOf(dramaIdValue);

  CloudDriveProvider? _provider(String providerId) => _providers[providerId];

  CloudCredentials _credentials(String providerId) {
    final creds = _credentialStore.load(providerId);
    if (creds == null) {
      throw AppFailure('该网盘未登录，请先在设置 → 网盘登录里扫码登录');
    }
    return creds;
  }

  // -------------------------------------------------------------------------
  // 115 离线接入（演员库详情页，见 cloud_115_offline.dart）
  // -------------------------------------------------------------------------

  /// 115 是否已登录（存有 cookie 凭证）。
  bool get pan115LoggedIn {
    final creds = _credentialStore.load('pan115');
    return (creds?.fields['cookie'] ?? '').isNotEmpty;
  }

  /// 115 离线客户端：未登录返回 null（复用既有 qandroid
  /// 会话 cookie，不另起登录）。
  Pan115OfflineClient? pan115OfflineClient() {
    final creds = _credentialStore.load('pan115');
    final cookie = creds?.fields['cookie'] ?? '';
    if (cookie.isEmpty) return null;
    return Pan115OfflineClient(client: _httpClient, cookie: cookie);
  }

  /// 115 按关键词搜文件（根目录搜索即全盘范围）。
  ///
  /// 开放令牌（OAuth）凭证没有站方搜索接口：provider.search 抛
  /// UnsupportedError 时退到浏览后按名过滤（与引擎目录的同口径
  /// 兜底一致），不把英文异常抛到界面。
  Future<List<CloudDriveFile>> searchPan115Files(String keyword) async {
    final provider = _provider('pan115');
    if (provider == null) return const [];
    final credentials = _credentials('pan115');
    try {
      return await provider.search(
        _httpClient,
        credentials,
        keyword,
        provider.rootFolderId,
      );
    } on UnsupportedError {
      final result = await provider.listFolder(
        _httpClient,
        credentials,
        provider.rootFolderId,
        1,
      );
      final lower = keyword.toLowerCase();
      return result.files
          .where((f) => f.name.toLowerCase().contains(lower))
          .toList();
    }
  }

  /// 115 账号信息（昵称/VIP 到期等）：未登录、provider 不
  /// 在或接口读不到一律回 null、不抛错——会员状态只是如
  /// 实展示用（见 pan115IsVip），读不到就降级不显，绝不
  /// 挡播放。
  Future<Pan115AccountInfo?> pan115AccountInfo() async {
    final provider = _provider('pan115');
    if (provider is! Pan115Provider) return null;
    if (!pan115LoggedIn) return null;
    try {
      return await provider.accountInfo(_httpClient, _credentials('pan115'));
    } catch (_) {
      return null;
    }
  }

  /// 115 文件取直链（复用 Pan115Provider.directLink 既有链，
  /// 返回的 headers 已按取链口径组装好）。
  Future<CloudDirectLink> pan115DirectLink(CloudDriveFile file) async {
    final provider = _provider('pan115');
    if (provider == null) throw AppFailure('115 网盘不可用');
    final credentials = _credentials('pan115');
    return provider.directLink(_httpClient, credentials, file);
  }

  // -------------------------------------------------------------------------
  // 刮削归档：建分类文件夹 + 移动文件（2026-11-28 补移动批）
  // -------------------------------------------------------------------------

  /// 确保网盘根目录下名为 [folderName] 的文件夹存在，返回
  /// 它的条目：先翻根目录列表按名找（找到直接用、绝不重
  /// 建），找不到才调 provider 建夹。建夹后清目录缓存（根
  /// 列表已变）。只在根目录一层建，不递归建多级。
  Future<CloudDriveFile> ensureRootFolder(
    String providerId,
    String folderName,
  ) async {
    final provider = _provider(providerId);
    if (provider == null) throw AppFailure('未知的网盘：$providerId');
    final credentials = _credentials(providerId);
    try {
      for (var page = 1; page <= 10; page++) {
        final result = await provider.listFolder(
          _httpClient,
          credentials,
          provider.rootFolderId,
          page,
        );
        for (final file in result.files) {
          if (file.isFolder && file.name == folderName) return file;
        }
        if (!result.hasMore) break;
      }
      final created = await provider.createFolder(
        _httpClient,
        credentials,
        provider.rootFolderId,
        folderName,
      );
      _clearCatalogCaches();
      return created;
    } on CloudDriveException catch (e) {
      throw AppFailure(e.message);
    }
  }

  /// 归档移动一步到位：根下确保分类文件夹 → 把条目移入。
  /// [fileId] 是网盘侧文件 id（不是卡片 id）；文件本体优先
  /// 从条目缓存取（百度移动要靠它带回的 extra['path']），
  /// 缓存没有时用只有 id 的最小条目——百度会因此如实报
  /// 「缺少文件路径」，其余四家照常可移。移完清目录缓存
  /// （源文件夹列表已变）。失败回 (false, 原因)，不抛错，
  /// 调用方（归档器）逐条记账、不连坐。
  Future<({bool moved, String reason})> archiveMoveToCategoryFolder({
    required String providerId,
    required String fileId,
    required String folderName,
  }) async {
    final provider = _provider(providerId);
    if (provider == null) return (moved: false, reason: '未知的网盘：$providerId');
    try {
      final folder = await ensureRootFolder(providerId, folderName);
      final credentials = _credentials(providerId);
      final cached = _cache[dramaId(providerId, fileId)]?.file;
      final file =
          cached ??
          CloudDriveFile(
            id: fileId,
            name: '',
            isFolder: false,
            kind: CloudFileKind.other,
          );
      await provider.moveFile(
        _httpClient,
        credentials,
        file,
        folder.id,
        targetFolderPath: folder.extra['path'],
      );
      _clearCatalogCaches();
      return (moved: true, reason: '已移入「$folderName」');
    } on AppFailure catch (e) {
      return (moved: false, reason: e.message);
    } on CloudDriveException catch (e) {
      return (moved: false, reason: e.message);
    } catch (e) {
      return (moved: false, reason: '移动失败：$e');
    }
  }

  /// 后台发现专用列取（2026-11-29 刮削后台自动批）：按页
  /// 直取一家网盘一个文件夹的原始文件页（不经目录页缓存
  /// 转换），顺手把文件条目记进条目缓存（已有不覆盖）——
  /// 广告处置真移要靠条目缓存里的文件本体（百度 path 等
  /// 在 extra 里）。失败抛 [AppFailure]，调用方（队列）按
  /// 退避口径处理。
  Future<({List<CloudDriveFile> files, bool hasMore})> listDriveFolderFiles(
    String providerId,
    String folderId,
    int page,
  ) async {
    final provider = _provider(providerId);
    if (provider == null) throw AppFailure('未知的网盘：$providerId');
    final credentials = _credentials(providerId);
    try {
      final result = await provider.listFolder(
        _httpClient,
        credentials,
        folderId,
        page,
      );
      for (final file in result.files) {
        final key = dramaId(providerId, file.id);
        if (!_cache.containsKey(key)) {
          _remember(key, file, CloudCoverSource.placeholder);
        }
      }
      return (files: result.files, hasMore: result.hasMore);
    } on CloudDriveException catch (e) {
      throw AppFailure(e.message);
    }
  }

  /// 网盘根文件夹 id（未知的网盘回空串）。
  String driveRootFolderId(String providerId) =>
      _provider(providerId)?.rootFolderId ?? '';

  /// 已登录（存有凭证）的网盘 id 列表（限本引擎认识的网盘）。
  List<String> loggedInDriveIds() =>
      _credentialStore.loggedInProviderIds(_providers.keys);

  /// 把文件移回指定 id 的文件夹（广告处置回退用）：文件与
  /// 目标夹本体优先从条目缓存取（百度的路径在 extra 里），
  /// 缓存没有时用只有 id 的最小条目——百度会因此如实报缺
  /// 路径、回退失败，文件仍留在广告夹里可人工移回。失败
  /// 回 (false, 原因)，不抛错。
  Future<({bool moved, String reason})> moveDriveFileToFolderById({
    required String providerId,
    required String fileId,
    required String targetFolderId,
  }) async {
    final provider = _provider(providerId);
    if (provider == null) return (moved: false, reason: '未知的网盘：$providerId');
    try {
      final credentials = _credentials(providerId);
      final file =
          _cache[dramaId(providerId, fileId)]?.file ??
          CloudDriveFile(
            id: fileId,
            name: '',
            isFolder: false,
            kind: CloudFileKind.other,
          );
      final cachedFolder = _cache[dramaId(providerId, targetFolderId)]?.file;
      final targetPath = targetFolderId == provider.rootFolderId
          ? (cachedFolder?.extra['path'] ?? '/')
          : cachedFolder?.extra['path'];
      await provider.moveFile(
        _httpClient,
        credentials,
        file,
        targetFolderId,
        targetFolderPath: targetPath,
      );
      _clearCatalogCaches();
      return (moved: true, reason: '已移回原文件夹');
    } on AppFailure catch (e) {
      return (moved: false, reason: e.message);
    } on CloudDriveException catch (e) {
      return (moved: false, reason: e.message);
    } catch (e) {
      return (moved: false, reason: '移动失败：$e');
    }
  }

  /// 整理移动一步到位（2026-11-30 自动整理批）：从锚点
  /// 夹（[anchorFolderId] 为空＝根目录）起，对 [segments]
  /// 逐级「按名找夹、没有就建」，最后把文件移入最末一
  /// 级。找夹只翻本夹列表（上限 10 页，与 ensureRootFolder
  /// 同口径），解析结果按路径进 [_organizeFolderIds] 缓
  /// 存，同前缀的后续文件不再重复列夹。
  ///
  /// 移动后处理与归档移动同口径：清目录缓存（源/目标列
  /// 表都变了）；条目缓存里的文件本体若带路径（百度的
  /// extra['path']），按新位置重算回填——百度取链靠路径，
  /// 不回填海报墙点卡就会拿着旧路径播不了。其余四家取
  /// 链只凭 id、extra 不动。
  ///
  /// 失败回 (moved: false, 原因)，不抛错（整理是后台低
  /// 优先，失败只记账跳过、不连坐不重试风暴）。
  Future<
    ({
      bool moved,
      String reason,
      String targetFolderId,
      String targetFolderPath,
    })
  >
  organizeMoveToFolderPath({
    required String providerId,
    required String fileId,
    required String anchorFolderId,
    required List<String> segments,
  }) async {
    final provider = _provider(providerId);
    if (provider == null) {
      return (
        moved: false,
        reason: '未知的网盘：$providerId',
        targetFolderId: '',
        targetFolderPath: '',
      );
    }
    if (segments.isEmpty) {
      return (
        moved: false,
        reason: '整理目标路径为空',
        targetFolderId: '',
        targetFolderPath: '',
      );
    }
    try {
      final credentials = _credentials(providerId);
      final rootId = provider.rootFolderId;
      var currentId = anchorFolderId.isEmpty ? rootId : anchorFolderId;
      // 锚点全路径（根下相对、段以 / 连）：根为 ''；非根锚
      // 点（现成女优专辑）优先取条目缓存里的夹本体路径。
      var currentPath = '';
      if (anchorFolderId.isNotEmpty && anchorFolderId != rootId) {
        final anchorFile = _cache[dramaId(providerId, anchorFolderId)]?.file;
        final anchorPath = anchorFile?.extra['path'];
        if (anchorPath != null && anchorPath.isNotEmpty) {
          currentPath = anchorPath.startsWith('/')
              ? anchorPath.substring(1)
              : anchorPath;
        } else if (anchorFile != null && anchorFile.name.isNotEmpty) {
          // 只有夹名没路径：路径记账按夹名近似（仅供账本
          // 显示；移动本身凭 id 落，百度锚点内移动要靠目
          // 标夹路径——取不到时 moveFile 会如实报缺路径）。
          currentPath = anchorFile.name;
        }
      }
      final walked = <String>[];
      for (final segment in segments) {
        walked.add(segment);
        final cacheKey =
            '$providerId|$anchorFolderId|${walked.join('/')}';
        final hit = _organizeFolderIds[cacheKey];
        if (hit != null) {
          currentId = hit.id;
          currentPath = hit.path;
          continue;
        }
        CloudDriveFile? found;
        for (var page = 1; page <= 10; page++) {
          final result = await provider.listFolder(
            _httpClient,
            credentials,
            currentId,
            page,
          );
          for (final file in result.files) {
            if (file.isFolder && file.name == segment) {
              found = file;
              break;
            }
          }
          if (found != null || !result.hasMore) break;
        }
        var folder = found;
        if (folder == null) {
          folder = await provider.createFolder(
            _httpClient,
            credentials,
            currentId,
            segment,
          );
          _clearCatalogCaches();
        }
        final folderPath = folder.extra['path']?.isNotEmpty == true
            ? (folder.extra['path']!.startsWith('/')
                  ? folder.extra['path']!.substring(1)
                  : folder.extra['path']!)
            : (currentPath.isEmpty ? segment : '$currentPath/$segment');
        _organizeFolderIds[cacheKey] = (id: folder.id, path: folderPath);
        currentId = folder.id;
        currentPath = folderPath;
      }

      final cached = _cache[dramaId(providerId, fileId)]?.file;
      final file =
          cached ??
          CloudDriveFile(
            id: fileId,
            name: '',
            isFolder: false,
            kind: CloudFileKind.other,
          );
      await provider.moveFile(
        _httpClient,
        credentials,
        file,
        currentId,
        targetFolderPath: currentPath.isEmpty ? '/' : '/$currentPath',
      );
      // 移后回填条目缓存：带路径的家（百度）按新位置重算
      // 文件路径，免得取链拿着旧路径失效。
      if (cached != null && cached.extra['path']?.isNotEmpty == true) {
        final newPath = currentPath.isEmpty
            ? '/${cached.name}'
            : '/$currentPath/${cached.name}';
        if (newPath != cached.extra['path']) {
          _remember(
            dramaId(providerId, fileId),
            CloudDriveFile(
              id: cached.id,
              name: cached.name,
              isFolder: cached.isFolder,
              kind: cached.kind,
              sizeBytes: cached.sizeBytes,
              modifiedMs: cached.modifiedMs,
              durationSeconds: cached.durationSeconds,
              thumbnailUrl: cached.thumbnailUrl,
              extra: {...cached.extra, 'path': newPath},
            ),
            _cache[dramaId(providerId, fileId)]?.coverSource ??
                CloudCoverSource.placeholder,
          );
        }
      }
      _clearCatalogCaches();
      return (
        moved: true,
        reason: '已移入「$currentPath」',
        targetFolderId: currentId,
        targetFolderPath: currentPath,
      );
    } on AppFailure catch (e) {
      return (
        moved: false,
        reason: e.message,
        targetFolderId: '',
        targetFolderPath: '',
      );
    } on CloudDriveException catch (e) {
      return (
        moved: false,
        reason: e.message,
        targetFolderId: '',
        targetFolderPath: '',
      );
    } catch (e) {
      return (
        moved: false,
        reason: '移动失败：$e',
        targetFolderId: '',
        targetFolderPath: '',
      );
    }
  }

  void _remember(String key, CloudDriveFile file, CloudCoverSource coverSource) {
    if (_cache.length >= _cacheCap) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = _CachedEntry(file: file, coverSource: coverSource);
  }

  /// 预置一条文件条目进卡片缓存（2026-11-30 镜像批件①：
  /// 海报墙点卡直达）——墙上条目凭刮削记录自带的文件名
  /// 直接种进来，详情/播放就不再依赖实时列表回填，冷开
  /// 也能命中。已有真身（列表回填过的完整条目）不覆盖、
  /// 只补缺口：缓存里没有该键才种。返回是否就绪（种上
  /// 或本已有真身都算就绪）；网盘未知回 false。
  bool seedFileEntry(String providerId, CloudDriveFile file) {
    if (_provider(providerId) == null) return false;
    final key = dramaId(providerId, file.id);
    if (_cache.containsKey(key)) return true;
    _remember(key, file, CloudCoverSource.placeholder);
    return true;
  }

  void _rememberGroup(String key, _GroupedEntry entry) {
    if (_groups.length >= _cacheCap) {
      _groups.remove(_groups.keys.first);
    }
    _groups[key] = entry;
  }

  void _rememberDisc(String key, _DiscEntry entry) {
    if (_discs.length >= _cacheCap) {
      _discs.remove(_discs.keys.first);
    }
    _discs[key] = entry;
  }

  // -------------------------------------------------------------------------
  // 目录页缓存（问题 6）
  // -------------------------------------------------------------------------

  /// 缓存键里的账号段（开源目录缓存的通行口径：键＝账号＋cid）：
  /// 凭证内容的 FNV 哈希，不落明文。换账号后键自然不同，旧账号
  /// 的缓存页不会被新账号读到（整表清理是第二道防线）。
  String _accountSeed(CloudCredentials credentials) {
    final keys = credentials.fields.keys.toList()..sort();
    return _fnv1aHex([for (final k in keys) '$k=${credentials.fields[k]}'].join('&'));
  }

  String _pageKey(
    String providerId,
    String accountSeed,
    String folderId,
    int page,
  ) => '$providerId|$accountSeed|$folderId|$page';

  /// 后台列表请求限频闸（问题 6）：刷新/预取这类不挡界面的请求
  /// 彼此至少间隔 300ms，避免一波预取把 115 的 405 限频打出来；
  /// 前台请求（用户正等着的）不走闸、不受影响。
  int _lastBackgroundListMs = 0;

  Future<void> _backgroundGate() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final wait = _lastBackgroundListMs + 300 - now;
    if (wait > 0) {
      await Future<void>.delayed(Duration(milliseconds: wait));
    }
    _lastBackgroundListMs = DateTime.now().millisecondsSinceEpoch;
  }

  void _rememberFolderPage(String key, _FolderPageEntry entry) {
    _folderPages.remove(key);
    _folderPages[key] = entry;
    while (_folderPages.length > _folderPageCap) {
      _folderPages.remove(_folderPages.keys.first);
    }
  }

  void _clearCatalogCaches() {
    _folderPages.clear();
    _diskPages.clear();
    _scheduleDiskWrite();
  }

  Future<File?> _diskCacheFile() async {
    final dirFn = _catalogCacheDir;
    if (dirFn == null) return null;
    try {
      final dir = await dirFn();
      return File('${dir.path}/cloud_catalog_pages.json');
    } catch (_) {
      return null;
    }
  }

  Future<void> _ensureDiskLoaded() {
    return _diskLoadFuture ??= () async {
      final file = await _diskCacheFile();
      if (file == null) return;
      try {
        if (!await file.exists()) return;
        final decoded = JsonUtils.parse(await file.readAsString());
        if (decoded is! Map) return;
        for (final entry in decoded.entries) {
          final value = entry.value;
          if (value is! Map) continue;
          _diskPages[entry.key as String] = CatalogPage(
            [
              for (final row in value['items'] as List? ?? const [])
                Drama.fromJson(Map<String, dynamic>.from(row as Map)),
            ],
            hasMore: value['hasMore'] == true,
            warning: value['warning'] as String? ?? '',
            page: (value['page'] as num?)?.toInt() ?? 1,
          );
        }
      } catch (_) {
        // 缓存文件损坏就当没有，网络现拉为准。
      }
    }();
  }

  void _rememberDiskPage(String key, CatalogPage page) {
    if (_catalogCacheDir == null) return;
    _diskPages.remove(key);
    _diskPages[key] = page;
    while (_diskPages.length > _diskPageCap) {
      _diskPages.remove(_diskPages.keys.first);
    }
    _scheduleDiskWrite();
  }

  void _scheduleDiskWrite() {
    if (_catalogCacheDir == null) return;
    _diskWriteTimer?.cancel();
    _diskWriteTimer = Timer(const Duration(milliseconds: 400), () {
      unawaited(_writeDiskPages());
    });
  }

  Future<void> _writeDiskPages() async {
    final file = await _diskCacheFile();
    if (file == null) return;
    try {
      await file.parent.create(recursive: true);
      final data = <String, dynamic>{
        for (final entry in _diskPages.entries)
          entry.key: {
            'items': [for (final drama in entry.value.items) drama.toJson()],
            'hasMore': entry.value.hasMore,
            'warning': entry.value.warning,
            'page': entry.value.page,
          },
      };
      await file.writeAsString(JsonUtils.encode(data), flush: true);
    } catch (_) {
      // 落盘失败不影响内存缓存继续顶。
    }
  }

  /// 后台静默刷新一页目录：成功就换掉内存/落盘两级缓存，
  /// 失败静默（旧缓存继续顶着，下次打开再试）。
  void _refreshFolderPage(
    CloudDriveProvider provider,
    CloudCredentials credentials,
    String folderId,
    int page,
    String key,
    bool isRoot,
  ) {
    if (!_refreshingPages.add(key)) return;
    final oldFiles = _folderPages[key]?.files;
    unawaited(() async {
      try {
        await _backgroundGate();
        final result = await provider.listFolder(
          _httpClient,
          credentials,
          folderId,
          page,
        );
        // 空结果不进缓存、也不覆盖已有缓存（开源目录缓存口径：
        // 空页多半是临时抽风，钉住会把真文件夹显示成空的）。
        if (result.files.isEmpty) return;
        _rememberFolderPage(
          key,
          _FolderPageEntry(result.files, result.hasMore),
        );
        _rememberDiskPage(
          key,
          _toCatalogPage(
            providerId: provider.id,
            files: result.files,
            hasMore: result.hasMore,
            page: page,
            isRoot: isRoot,
          ),
        );
        // 新文件信号（刮削后台自动批）：新页里旧页没有的
        // 文件 id 喂给钩子，判定与入队都在队列侧。
        final hook = onFolderPageRefreshed;
        if (hook != null) {
          final oldIds = <String>{
            for (final file in oldFiles ?? const <CloudDriveFile>[]) file.id,
          };
          final fresh = [
            for (final file in result.files)
              if (!oldIds.contains(file.id)) file,
          ];
          if (fresh.isNotEmpty) {
            try {
              hook(provider.id, folderId, fresh);
            } catch (_) {
              // 钩子失败不影响刷新主流程。
            }
          }
        }
      } catch (_) {
        // 静默：刷新失败不打扰正在看的旧页。
      } finally {
        _refreshingPages.remove(key);
      }
    }());
  }

  /// 子文件夹预取：当前页出来后，把每个子文件夹的第一页悄悄
  /// 拉进内存缓存（并发 2、最多 6 个、失败静默、不级联），
  /// 用户点哪个子夹都是热开。
  void _prefetchChildren(
    CloudDriveProvider provider,
    CloudCredentials credentials,
    String accountSeed,
    List<CloudDriveFile> files,
  ) {
    final targets = <String>[
      for (final file in files)
        if (file.isFolder) file.id,
    ];
    if (targets.isEmpty) return;
    final limited = targets.length > 6 ? targets.sublist(0, 6) : targets;
    var index = 0;
    Future<void> worker() async {
      while (index < limited.length) {
        final folderId = limited[index++];
        final key = _pageKey(provider.id, accountSeed, folderId, 1);
        if (_folderPages.containsKey(key)) continue;
        if (!_refreshingPages.add(key)) continue;
        try {
          await _backgroundGate();
          final result = await provider.listFolder(
            _httpClient,
            credentials,
            folderId,
            1,
          );
          if (result.files.isNotEmpty) {
            _rememberFolderPage(
              key,
              _FolderPageEntry(result.files, result.hasMore),
            );
          }
        } catch (_) {
          // 预取失败静默，用户点进去时照常现拉。
        } finally {
          _refreshingPages.remove(key);
        }
      }
    }

    unawaited(Future.wait([worker(), worker()]));
  }

  /// 分组 id 由成员 id 排序后哈希，跨进程稳定。
  List<Drama> _seriesGroupDramas(
    String providerId,
    List<CloudDriveFile> groupables,
    Map<String, String> imageThumbs,
    List<CloudDriveFile> leftovers,
  ) {
    final buckets = <String, List<(CloudDriveFile, ParsedCloudFileName)>>{};
    final order = <String>[];
    for (final file in groupables) {
      final parsed = parseCloudFileName(file.name);
      final key = '${parsed.normalizedKey}|${parsed.season ?? ''}';
      if (!buckets.containsKey(key)) {
        buckets[key] = [];
        order.add(key);
      }
      buckets[key]!.add((file, parsed));
    }
    final groups = <Drama>[];
    for (final key in order) {
      final members = buckets[key]!;
      final episodes = members.map((m) => m.$2.episode!).toSet();
      if (members.length < 2 || episodes.length != members.length) {
        leftovers.addAll(members.map((m) => m.$1));
        continue;
      }
      members.sort((a, b) => a.$2.episode!.compareTo(b.$2.episode!));
      final first = members.first.$2;
      final title = first.season != null
          ? '${first.seriesTitle} 第${first.season}季'
          : first.seriesTitle;
      final sortedIds = members.map((m) => m.$1.id).toList()..sort();
      final groupKey = dramaId(
        providerId,
        'group:${_fnv1aHex(sortedIds.join('|'))}',
      );
      // 封面取成员里第一个非占位封面，都没有时用首个成员的。
      var cover = _coverFor(members.first.$1, imageThumbs);
      for (final member in members) {
        final candidate = _coverFor(member.$1, imageThumbs);
        if (candidate.source != CloudCoverSource.placeholder) {
          cover = candidate;
          break;
        }
      }
      for (final member in members) {
        _remember(
          dramaId(providerId, member.$1.id),
          member.$1,
          _coverFor(member.$1, imageThumbs).source,
        );
      }
      _rememberGroup(
        groupKey,
        _GroupedEntry(
          members: members.map((m) => m.$1).toList(),
          episodeTitles: members
              .map((m) => '第${m.$2.episode}集')
              .toList(),
          episodeNumbers: members.map((m) => m.$2.episode!).toList(),
          coverSource: cover.source,
        ),
      );
      groups.add(
        Drama(
          id: groupKey,
          source: 'cloud:$providerId',
          title: title,
          description: '共 ${members.length} 集',
          cover: cover.url,
          episodes: members.length,
          kind: 'video',
          tags: [
            '剧集',
            '共${members.length}集',
            if (members.any((m) => isSuspectedAdVideo(m.$1))) '疑似广告',
          ],
        ),
      );
    }
    return groups;
  }

  /// 封面三级兜底：网盘缩略图 → 同名图片 → 占位（空 cover 走现有占位）。
  ({String url, CloudCoverSource source}) _coverFor(
    CloudDriveFile file,
    Map<String, String> imageThumbs,
  ) {
    if (file.thumbnailUrl.isNotEmpty) {
      return (url: file.thumbnailUrl, source: CloudCoverSource.providerThumbnail);
    }
    final sameName = imageThumbs[_baseName(file.name)];
    if (sameName != null && sameName.isNotEmpty) {
      return (url: sameName, source: CloudCoverSource.sameNameImage);
    }
    final poster = imageThumbs[''];
    if (poster != null && poster.isNotEmpty && file.kind == CloudFileKind.video) {
      return (url: poster, source: CloudCoverSource.sameNameImage);
    }
    return (url: '', source: CloudCoverSource.placeholder);
  }

  String _baseName(String name) {
    final dot = name.lastIndexOf('.');
    final base = dot > 0 ? name.substring(0, dot) : name;
    return base.toLowerCase();
  }

  bool _isPosterName(String name) {
    final base = _baseName(name);
    return base == 'poster' || base == 'cover' || base == '海报' || base == '封面';
  }

  String _kindLabel(CloudFileKind kind) {
    switch (kind) {
      case CloudFileKind.folder:
        return '文件夹';
      case CloudFileKind.video:
        return '视频';
      case CloudFileKind.audio:
        return '音频';
      case CloudFileKind.image:
        return '图片';
      case CloudFileKind.subtitle:
        return '字幕';
      case CloudFileKind.other:
        return '文件';
    }
  }

  String _fileDescription(CloudDriveFile file) {
    final parts = <String>[_kindLabel(file.kind)];
    if (file.sizeBytes > 0) parts.add(_sizeLabel(file.sizeBytes));
    final duration = file.durationSeconds;
    if (duration != null && duration > 0) {
      parts.add(_durationLabel(duration));
    }
    return parts.join(' · ');
  }

  String _sizeLabel(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
    }
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '$bytes B';
  }

  String _durationLabel(int seconds) {
    final hours = seconds ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    final secs = seconds % 60;
    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
    }
    return '$minutes:${secs.toString().padLeft(2, '0')}';
  }
}

