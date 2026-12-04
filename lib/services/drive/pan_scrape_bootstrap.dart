part of 'pan_scrape_auto_queue.dart';

class PanScrapeAutoBootstrap {
  PanScrapeAutoBootstrap._();

  static Future<PanScrapeAutoQueue>? _starting;
  static PanScrapeAutoQueue? _queue;
  static Timer? _tickTimer;

  static PanScrapeAutoQueue? get queueOrNull => _queue;

  static Future<PanScrapeAutoQueue> start() => _starting ??= _start();

  static Future<PanScrapeAutoQueue> _start() async {
    final engine = await CloudDriveFactory.engine();
    var settings = PanScrapeDefaults.settings;
    try {
      settings = await PanScrapeSettingsStore().load();
    } catch (_) {
      // 读不到用出厂默认档，队列是后台补数、不挡任何界面。
    }
    final cache = PanScrapeAutoQueue.sharedCacheFor(settings);
    final queue = PanScrapeAutoQueue(
      service: await _buildService(settings, cache),
      lister: (providerId, folderId, page) =>
          engine.listDriveFolderFiles(providerId, folderId, page),
      rootFolderIdOf: engine.driveRootFolderId,
      disposalStore: PanAdDisposalPrefsStore(),
      // 队列状态走文件实现（2026-12-04 重刮修复批）：Prefs
      // 垫片后端 Hive localCache 整箱清空会连坐指纹账，见
      // PanAutoQueueFileStore 注释；旧 Prefs 账由其首载迁移。
      stateStore: PanAutoQueueFileStore(),
      pacingStore: PanScrapePacingPrefsStore(),
      adMover: ({required providerId, required fileId}) async {
        final executor = EnginePanDriveMoveExecutor(
          engineProvider: CloudDriveFactory.engine,
        );
        return executor.moveToCategoryFolder(
          providerId: providerId,
          itemId: fileId,
          folderName: panAdFolderName,
        );
      },
      adRestorer: ({required providerId, required fileId, required targetFolderId}) async {
        final resolved = await CloudDriveFactory.engine();
        final result = await resolved.moveDriveFileToFolderById(
          providerId: providerId,
          fileId: fileId,
          targetFolderId: targetFolderId,
        );
        return result.moved;
      },
      organizeMover: ({required providerId, required fileId, required anchorFolderId, required segments}) async {
        final resolved = await CloudDriveFactory.engine();
        final result = await resolved.organizeMoveToFolderPath(
          providerId: providerId,
          fileId: fileId,
          anchorFolderId: anchorFolderId,
          segments: segments,
        );
        return PanOrganizeMoveResult(
          moved: result.moved,
          targetFolderId: result.targetFolderId,
          targetFolderPath: result.targetFolderPath,
          reason: result.reason,
        );
      },
      organizeStore: PanOrganizePrefsStore(),
      organizeRestorer: ({required providerId, required fileId, required targetFolderId}) async {
        final resolved = await CloudDriveFactory.engine();
        final result = await resolved.moveDriveFileToFolderById(
          providerId: providerId,
          fileId: fileId,
          targetFolderId: targetFolderId,
        );
        return result.moved;
      },
      organizeEnabled: settings.autoOrganize,
      concurrency: settings.concurrency,
    );
    engine.onFolderPageRefreshed = (providerId, folderId, newFiles) {
      queue.offerRefreshedFiles(providerId, folderId, newFiles);
    };
    _queue = queue;
    await queue.restore();
    queue.onLoggedInProviders(engine.loggedInDriveIds().toSet());
    // 退避到点的任务靠定时器催泵（30 秒一档，队列空转无开销）。
    _tickTimer ??= Timer.periodic(
      const Duration(seconds: 30),
      (_) => queue.pumpNow(),
    );
    return queue;
  }

  /// 设置变更后重建队列服务（与多媒体页换服务同口径：缓存
  /// 实例不变、限速账随服务重建——页面服务本来也这样）。
  static Future<void> reloadSettings(PanScrapeSettings settings) async {
    final queue = _queue;
    if (queue == null) return;
    queue.setOrganizeEnabled(settings.autoOrganize);
    queue.reloadSettings(
      await _buildService(
        settings,
        PanScrapeAutoQueue.sharedCacheFor(settings),
      ),
    );
  }

  static Future<PanScrapeService> _buildService(
    PanScrapeSettings settings,
    PanScrapeCache cache,
  ) async {
    var tmdbConfig = const TmdbConfig();
    try {
      tmdbConfig = await TmdbConfig.load();
    } catch (_) {}
    final deps = PanScrapeDeps(tmdbConfig: tmdbConfig);
    final gfriends = PanGfriendsAvatarSource();
    return PanScrapeService(
      settings: settings,
      deps: deps,
      cache: cache,
      avatarFiller: (name) => gfriends.avatarFor(name, deps),
    );
  }
}
