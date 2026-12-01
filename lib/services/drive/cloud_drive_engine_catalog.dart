part of 'cloud_drive_engine.dart';

/// 引擎目录段（自 CloudDriveEngine 拆出，同 library extension 承载）。
extension CloudDriveEngineCatalog on CloudDriveEngine {
  // -------------------------------------------------------------------------
  // 目录
  // -------------------------------------------------------------------------

  Future<CatalogPage> catalog({
    required String source,
    required int page,
    required String query,
    required String category,
    bool force = false,
  }) async {
    final providerId = CloudDriveEngine.providerIdOf(source);
    final provider = _provider(providerId);
    if (provider == null) throw AppFailure('未知的网盘：$providerId');
    final credentials = _credentials(providerId);
    try {
      if (query.trim().isNotEmpty) {
        return await _search(provider, credentials, query.trim(), category, page);
      }
      await _ensureDiskLoaded();
      final accountSeed = _accountSeed(credentials);
      if (category == cloudDriveAllCategory) {
        return await _aggregateCatalog(provider, credentials, accountSeed, force);
      }
      final folderId = category.isEmpty ? provider.rootFolderId : category;
      final key = _pageKey(providerId, accountSeed, folderId, page);
      final isRoot = folderId == provider.rootFolderId && page == 1;
      final memory = force ? null : _folderPages[key];
      if (memory != null) {
        // 热开：内存有这一页，先出画，后台静默刷新换新数据。
        _refreshFolderPage(provider, credentials, folderId, page, key, isRoot);
        _prefetchChildren(provider, credentials, accountSeed, memory.files);
        return _toCatalogPage(
          providerId: providerId,
          files: memory.files,
          hasMore: memory.hasMore,
          page: page,
          isRoot: isRoot,
        );
      }
      final disk = force ? null : _diskPages[key];
      if (disk != null) {
        // 重启后第一开：落盘页先出画，后台刷新回填内存层。
        _refreshFolderPage(provider, credentials, folderId, page, key, isRoot);
        return disk;
      }
      final result = await provider.listFolder(
        _httpClient,
        credentials,
        folderId,
        page,
      );
      final catalogPage = _toCatalogPage(
        providerId: providerId,
        files: result.files,
        hasMore: result.hasMore,
        page: page,
        isRoot: isRoot,
      );
      if (result.files.isNotEmpty) {
        _rememberFolderPage(
          key,
          _FolderPageEntry(result.files, result.hasMore),
        );
        _rememberDiskPage(key, catalogPage);
      }
      _prefetchChildren(provider, credentials, accountSeed, result.files);
      return catalogPage;
    } on CloudDriveException catch (e) {
      throw AppFailure(e.message);
    }
  }

  /// 站内搜索：有接口的用接口；没有的取当前夹列表按名过滤（兜底注明）。
  Future<CatalogPage> _search(
    CloudDriveProvider provider,
    CloudCredentials credentials,
    String keyword,
    String category,
    int page,
  ) async {
    final folderId = category.isEmpty || category == cloudDriveAllCategory
        ? provider.rootFolderId
        : category;
    List<CloudDriveFile> files;
    var fallbackNote = '';
    try {
      files = await provider.search(_httpClient, credentials, keyword, folderId);
    } on UnsupportedError {
      final result = await provider.listFolder(
        _httpClient,
        credentials,
        folderId,
        1,
      );
      final lower = keyword.toLowerCase();
      files = result.files
          .where((f) => f.name.toLowerCase().contains(lower))
          .toList();
      fallbackNote = '（该网盘没有站方搜索接口，只在当前文件夹的第一页里按名过滤）';
    }
    final catalogPage = _toCatalogPage(
      providerId: provider.id,
      files: files,
      hasMore: false,
      page: page,
      isRoot: false,
    );
    if (fallbackNote.isNotEmpty) {
      return CatalogPage(
        catalogPage.items,
        hasMore: catalogPage.hasMore,
        warning: '${catalogPage.warning} $fallbackNote'.trim(),
        page: catalogPage.page,
      );
    }
    return catalogPage;
  }

  /// “全部”聚合目录：与其他目录页同一套两级缓存（问题 6）——
  /// 命中先出画、后台静默刷新；未命中才真遍历。
  Future<CatalogPage> _aggregateCatalog(
    CloudDriveProvider provider,
    CloudCredentials credentials,
    String accountSeed,
    bool force,
  ) async {
    final key = _pageKey(provider.id, accountSeed, cloudDriveAllCategory, 1);
    final memory = force ? null : _folderPages[key];
    if (memory != null) {
      _refreshAggregate(provider, credentials, key);
      // 聚合键的条目里 hasMore 槽存的是“是否触顶”（见
      // _fetchAggregate 返回值），不是分页语义。
      return _aggregatePage(provider.id, memory.files, memory.hasMore);
    }
    final disk = force ? null : _diskPages[key];
    if (disk != null) {
      _refreshAggregate(provider, credentials, key);
      return disk;
    }
    final (videos, hitCap) = await _fetchAggregate(provider, credentials);
    final page = _aggregatePage(provider.id, videos, hitCap);
    if (videos.isNotEmpty) {
      _rememberFolderPage(key, _FolderPageEntry(videos, hitCap));
      _rememberDiskPage(key, page);
    }
    return page;
  }

  void _refreshAggregate(
    CloudDriveProvider provider,
    CloudCredentials credentials,
    String key,
  ) {
    if (!_refreshingPages.add(key)) return;
    unawaited(() async {
      try {
        await _backgroundGate();
        final (videos, hitCap) = await _fetchAggregate(provider, credentials);
        if (videos.isEmpty) return;
        _rememberFolderPage(key, _FolderPageEntry(videos, hitCap));
        _rememberDiskPage(key, _aggregatePage(provider.id, videos, hitCap));
      } catch (_) {
        // 静默：刷新失败不打扰正在看的旧页。
      } finally {
        _refreshingPages.remove(key);
      }
    }());
  }

  CatalogPage _aggregatePage(
    String providerId,
    List<CloudDriveFile> videos,
    bool hitCap,
  ) {
    final catalogPage = _toCatalogPage(
      providerId: providerId,
      files: videos,
      hasMore: false,
      page: 1,
      isRoot: false,
    );
    final notes = <String>[
      if (catalogPage.warning.isNotEmpty) catalogPage.warning,
      if (hitCap)
        '聚合视图有上限（最多 ${_AggregateCaps.maxFolders} 个文件夹、'
            '${_AggregateCaps.maxVideos} 条视频、${_AggregateCaps.maxDepth} 层），'
            '超出部分请进文件夹逐个查看',
    ];
    return CatalogPage(catalogPage.items, warning: notes.join(' '), page: 1);
  }

  /// “全部”聚合的真遍历：广度优先汇总视频（上限见
  /// [_AggregateCaps]）。原来逐个文件夹串行拉满才出画，弱网下
  /// 长时间没动静；改成一波 3 个文件夹并行（同一文件夹的分页
  /// 仍按页串行），返回值第二项是“是否触顶”。
  Future<(List<CloudDriveFile>, bool)> _fetchAggregate(
    CloudDriveProvider provider,
    CloudCredentials credentials,
  ) async {
    final videos = <CloudDriveFile>[];
    final queue = <({String folderId, int depth})>[
      (folderId: provider.rootFolderId, depth: 1),
    ];
    var visitedFolders = 0;
    var hitCap = false;
    while (queue.isNotEmpty && videos.length < _AggregateCaps.maxVideos) {
      final wave = <({String folderId, int depth})>[];
      while (queue.isNotEmpty && wave.length < 3) {
        if (visitedFolders + wave.length >= _AggregateCaps.maxFolders) {
          hitCap = true;
          break;
        }
        wave.add(queue.removeAt(0));
      }
      if (wave.isEmpty) break;
      visitedFolders += wave.length;
      final results = await Future.wait([
        for (final current in wave)
          _listFolderAllPages(provider, credentials, current.folderId),
      ]);
      for (var i = 0; i < wave.length; i++) {
        final current = wave[i];
        for (final file in results[i]) {
          if (file.isFolder) {
            if (current.depth < _AggregateCaps.maxDepth) {
              queue.add((folderId: file.id, depth: current.depth + 1));
            }
          } else if (file.kind == CloudFileKind.video) {
            if (videos.length < _AggregateCaps.maxVideos) videos.add(file);
          }
        }
      }
    }
    if (queue.isNotEmpty) hitCap = true;
    return (videos, hitCap);
  }

  /// 聚合遍历里单个文件夹的全部页（按页串行，页数上限见
  /// [_AggregateCaps.maxPagesPerFolder]）。
  Future<List<CloudDriveFile>> _listFolderAllPages(
    CloudDriveProvider provider,
    CloudCredentials credentials,
    String folderId,
  ) async {
    final files = <CloudDriveFile>[];
    for (var page = 1; page <= _AggregateCaps.maxPagesPerFolder; page++) {
      final result = await provider.listFolder(
        _httpClient,
        credentials,
        folderId,
        page,
      );
      files.addAll(result.files);
      if (!result.hasMore) break;
    }
    return files;
  }

  /// 文件列表 → 目录页：文件夹卡在前、视频卡在后；封面三级兜底；
  /// 非视频文件（推广 html/chm 等）不进列表；疑似广告视频默认隐藏并计数。
  CatalogPage _toCatalogPage({
    required String providerId,
    required List<CloudDriveFile> files,
    required bool hasMore,
    required int page,
    required bool isRoot,
  }) {
    // 同夹图片索引：base 名 → 缩略图（视频封面第二级兜底用）。
    final imageThumbs = <String, String>{};
    for (final file in files) {
      if (file.kind == CloudFileKind.image && file.thumbnailUrl.isNotEmpty) {
        imageThumbs[_baseName(file.name)] = file.thumbnailUrl;
        if (_isPosterName(file.name)) {
          imageThumbs[''] = file.thumbnailUrl;
        }
      }
    }
    final items = <Drama>[];
    var hiddenAds = 0;
    if (isRoot) {
      // 虚拟文件夹卡“全部”：点进去是跨文件夹聚合视图。
      items.add(
        Drama(
          id: CloudDriveEngine.dramaId(providerId, cloudDriveAllCategory),
          source: 'cloud:$providerId',
          title: '全部',
          description: '跨文件夹汇总全部视频',
          kind: 'folder',
          folderId: cloudDriveAllCategory,
        ),
      );
    }
    final folders = files.where((f) => f.isFolder).toList();
    final rest = files.where((f) => !f.isFolder).toList();
    for (final folder in folders) {
      final discType = discTypeOfFolder(folder.name);
      if (discType != null) {
        // 光盘文件夹归成一个光盘条目，不再是可下钻的文件夹卡；
        // 详情时现取夹内内容找正片文件。
        final key = CloudDriveEngine.dramaId(providerId, 'disc:${folder.id}');
        _rememberDisc(
          key,
          _DiscEntry(
            providerId: providerId,
            folderId: folder.id,
            discType: discType,
          ),
        );
        items.add(
          Drama(
            id: key,
            source: 'cloud:$providerId',
            title: discType == 'dvd' ? 'DVD 光盘' : '蓝光光盘',
            description: discType == 'dvd'
                ? 'DVD 光盘（VIDEO_TS）· 点进详情播放正片'
                : '蓝光光盘（BDMV）· 点进详情播放正片',
            kind: 'video',
            tags: ['光盘', discType == 'dvd' ? 'DVD' : '蓝光'],
          ),
        );
        continue;
      }
      final key = CloudDriveEngine.dramaId(providerId, folder.id);
      _remember(key, folder, CloudCoverSource.placeholder);
      items.add(
        Drama(
          id: key,
          source: 'cloud:$providerId',
          title: folder.name,
          description: '文件夹',
          kind: 'folder',
          folderId: folder.id,
        ),
      );
    }
    // 推广文件（html/chm/url/txt 等）不进列表（文件夹已在上面单列）；
    // 其余文件一律成卡；疑似广告过滤只对真视频文件生效。
    final visible = <CloudDriveFile>[];
    for (final file in rest) {
      if (!isListableDriveFile(file)) continue;
      if (isSuspectedAdVideo(file) && !_showSuspectedAds()) {
        hiddenAds++;
        continue;
      }
      visible.add(file);
    }
    // VOB 分段：同一目录里只要有 VOB，就归成一个“DVD 正片”条目，
    // IFO/BUP 元数据文件不再单独成卡；没有 VOB 时 IFO/BUP 保持原样。
    final vobs = visible.where((f) => isVobFile(f.name)).toList();
    final singles = <CloudDriveFile>[];
    final groupables = <CloudDriveFile>[];
    for (final file in visible) {
      if (isVobFile(file.name)) continue;
      if (vobs.isNotEmpty && isDiscMetadataFile(file.name)) continue;
      // ISO 不进剧集分组（一个 ISO 就是一张盘）；其它可分组视频
      // （含 STRM）按文件名解析结果进分组候选。
      if (file.kind == CloudFileKind.video &&
          !isIsoFile(file.name) &&
          parseCloudFileName(file.name).groupable) {
        groupables.add(file);
      } else {
        singles.add(file);
      }
    }
    if (vobs.isNotEmpty) {
      items.add(_vobGroupDrama(providerId, vobs, imageThumbs));
    }
    items.addAll(
      _seriesGroupDramas(providerId, groupables, imageThumbs, singles),
    );
    for (final file in singles) {
      final cover = _coverFor(file, imageThumbs);
      final key = CloudDriveEngine.dramaId(providerId, file.id);
      _remember(key, file, cover.source);
      items.add(
        Drama(
          id: key,
          source: 'cloud:$providerId',
          title: file.name,
          description: _fileDescription(file),
          cover: cover.url,
          kind: 'video',
          tags: [
            if (isSuspectedAdVideo(file)) '疑似广告',
            _kindLabel(file.kind),
            if (isStrmFile(file.name)) 'STRM',
            if (isIsoFile(file.name)) 'ISO 光盘',
          ],
        ),
      );
    }
    return CatalogPage(
      items,
      hasMore: hasMore,
      warning: hiddenAds > 0
          ? '已隐藏 $hiddenAds 个疑似广告视频（设置 → 网盘登录里可显示）'
          : '',
      page: page,
    );
  }

  /// VOB 分段归成一个“DVD 正片”条目：主视频取最大的 VOB（DVD 正片
  /// 通常是最大的 VOB 文件），详情只有一集“正片”，播放强制走 mpv。
  Drama _vobGroupDrama(
    String providerId,
    List<CloudDriveFile> vobs,
    Map<String, String> imageThumbs,
  ) {
    final sorted = [...vobs]
      ..sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
    final main = sorted.first;
    final cover = _coverFor(main, imageThumbs);
    final sortedIds = vobs.map((f) => f.id).toList()..sort();
    final key = CloudDriveEngine.dramaId(
      providerId,
      'vobgroup:${_fnv1aHex(sortedIds.join('|'))}',
    );
    _remember(CloudDriveEngine.dramaId(providerId, main.id), main, cover.source);
    _rememberGroup(
      key,
      _GroupedEntry(
        members: [main],
        episodeTitles: const ['正片'],
        episodeNumbers: const [1],
        coverSource: cover.source,
        forceMpv: true,
      ),
    );
    return Drama(
      id: key,
      source: 'cloud:$providerId',
      title: 'DVD 正片',
      description: 'DVD 光盘正片（${vobs.length} 个 VOB 分段，已合并）',
      cover: cover.url,
      kind: 'video',
      tags: const ['光盘', 'DVD'],
    );
  }

  /// 剧集分组：同一剧名（归一键 + 季号）且集号互不相同的视频归成
  /// 一个剧集条目；集号重复、只有一部的，退回 [leftovers] 各自成单卡。
}
