part of 'cloud_drive_engine.dart';

/// 引擎详情/播放解析段（自 CloudDriveEngine 拆出，同 library extension 承载）。
extension CloudDriveEngineResolve on CloudDriveEngine {
  // -------------------------------------------------------------------------
  // 详情
  // -------------------------------------------------------------------------

  Future<DramaDetail> detail(Drama drama) async {
    final disc = _discs[drama.id];
    if (disc != null) return _discDetail(drama, disc);
    final group = _groups[drama.id];
    if (group != null) {
      return DramaDetail(
        drama,
        [
          for (var i = 0; i < group.members.length; i++)
            Episode({
              'id': group.members[i].id,
              'title': group.episodeTitles[i],
              'currentEpisode': group.episodeNumbers[i],
            }, group.episodeNumbers[i]),
        ],
        warning: group.forceMpv ? 'DVD 菜单无法导航，已直接播放正片' : '',
        backdrop: drama.cover,
        tags: [
          const DetailTag(id: 'kind', name: '视频'),
          const DetailTag(id: 'group', name: '剧集'),
          DetailTag(id: 'cover', name: '封面：${group.coverSource.label}'),
        ],
      );
    }
    final entry = _cache[drama.id];
    if (entry == null) {
      // 缓存未命中（进程重启后直接打开旧详情）：只剩卡片自带信息，
      // 如实提示返回列表刷新，不编文件信息。
      return DramaDetail(
        drama,
        const [],
        warning: '文件信息已过期，请返回列表重新打开',
      );
    }
    final file = entry.file;
    if (file.isFolder) {
      return DramaDetail(drama, const [], warning: '文件夹请点卡片下钻浏览');
    }
    final tags = <DetailTag>[
      DetailTag(id: 'kind', name: _kindLabel(file.kind)),
      DetailTag(id: 'cover', name: '封面：${entry.coverSource.label}'),
      if (isSuspectedAdVideo(file))
        const DetailTag(id: 'ad', name: '疑似广告视频'),
    ];
    switch (file.kind) {
      case CloudFileKind.video:
      case CloudFileKind.audio:
      case CloudFileKind.image:
        return DramaDetail(
          drama,
          [Episode({'id': file.id, 'title': file.name}, 1)],
          backdrop: drama.cover,
          tags: tags,
        );
      case CloudFileKind.subtitle:
      case CloudFileKind.folder:
      case CloudFileKind.other:
        return DramaDetail(
          drama,
          const [],
          warning: '该文件类型不可播放，仅展示文件信息',
          backdrop: drama.cover,
          tags: tags,
        );
    }
  }

  /// 光盘详情：现取光盘文件夹内容找正片文件。
  ///
  /// DVD（VIDEO_TS）：取最大的 VOB 作“正片”一集，菜单无法导航如实
  /// 提示；夹里没有 VOB 时零集 + 提示，不编选集。
  /// 蓝光（BDMV）：先看有没有 AACS 文件夹，有则零集 + 加密提示
  /// （正版加密蓝光播不了，不假播）；没有则进 STREAM 文件夹取
  /// 最大的 .m2ts 作“正片”。列表读取失败时零集 + 失败原因。
  Future<DramaDetail> _discDetail(Drama drama, _DiscEntry disc) async {
    final provider = _provider(disc.providerId);
    if (provider == null) throw AppFailure('未知的网盘：${disc.providerId}');
    final credentials = _credentials(disc.providerId);
    final tags = <DetailTag>[
      DetailTag(id: 'kind', name: disc.discType == 'dvd' ? 'DVD 光盘' : '蓝光光盘'),
      const DetailTag(id: 'player', name: 'mpv 播放'),
    ];
    DramaDetail noEpisodes(String warning) => DramaDetail(
      drama,
      const [],
      warning: warning,
      backdrop: drama.cover,
      tags: tags,
    );
    DramaDetail mainFeature(CloudDriveFile file, String warning) {
      _remember(CloudDriveEngine.dramaId(disc.providerId, file.id), file, CloudCoverSource.placeholder);
      return DramaDetail(
        drama,
        [
          Episode({'id': file.id, 'title': '正片', 'currentEpisode': 1}, 1),
        ],
        warning: warning,
        backdrop: drama.cover,
        tags: tags,
      );
    }

    try {
      final listing = await provider.listFolder(
        _httpClient,
        credentials,
        disc.folderId,
        1,
      );
      if (disc.discType == 'dvd') {
        final vobs = listing.files.where((f) => isVobFile(f.name)).toList()
          ..sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
        if (vobs.isEmpty) {
          return noEpisodes('该 DVD 文件夹里没有找到 VOB 视频文件');
        }
        return mainFeature(vobs.first, 'DVD 菜单无法导航，已直接播放正片');
      }
      // 蓝光：AACS 文件夹存在即加密盘。
      final hasAacs = listing.files.any(
        (f) => f.isFolder && f.name.trim().toUpperCase() == 'AACS',
      );
      if (hasAacs) {
        _rememberDisc(
          drama.id,
          _DiscEntry(
            providerId: disc.providerId,
            folderId: disc.folderId,
            discType: disc.discType,
            encrypted: true,
          ),
        );
        return noEpisodes('检测到 AACS 加密，无法播放正版加密蓝光');
      }
      final stream = listing.files
          .where((f) => f.isFolder && f.name.trim().toUpperCase() == 'STREAM')
          .firstOrNull;
      if (stream == null) {
        return noEpisodes('该蓝光文件夹里没有找到 STREAM 流目录');
      }
      final streams = await provider.listFolder(
        _httpClient,
        credentials,
        stream.id,
        1,
      );
      final clips = streams.files
          .where((f) => fileExtension(f.name) == 'm2ts')
          .toList()
        ..sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
      if (clips.isEmpty) {
        return noEpisodes('STREAM 目录里没有找到 m2ts 视频文件');
      }
      return mainFeature(clips.first, '蓝光菜单无法导航，已直接播放正片');
    } on CloudDriveException catch (e) {
      return noEpisodes('光盘内容读取失败：${e.message}');
    }
  }

  // -------------------------------------------------------------------------
  // 播放
  // -------------------------------------------------------------------------

  Future<PlaybackPlan> resolve(Drama drama, Episode episode) async {
    final providerId = CloudDriveEngine.providerIdOf(drama.source);
    final provider = _provider(providerId);
    if (provider == null) throw AppFailure('未知的网盘：$providerId');
    // 加密蓝光纵深拦截：详情已零集，正常流程到不了这里；万一到了
    // 也诚实报错，绝不把加密盘地址交给播放器假播。
    final disc = _discs[drama.id];
    if (disc != null && disc.encrypted) {
      throw AppFailure('该蓝光盘带 AACS 加密，无法播放');
    }
    final fileId = episode.id.isNotEmpty ? episode.id : CloudDriveEngine.fileIdOf(drama.id);
    final key = CloudDriveEngine.dramaId(providerId, fileId);
    final entry = _cache[key] ?? _cache[drama.id];
    if (entry == null) {
      throw AppFailure('文件信息已过期，请返回列表重新打开');
    }
    final file = entry.file;
    if (file.kind != CloudFileKind.video &&
        file.kind != CloudFileKind.audio &&
        file.kind != CloudFileKind.image) {
      throw AppFailure('该文件类型不可播放');
    }
    final credentials = _credentials(providerId);
    try {
      final link = await _directOrTranscode(provider, credentials, file);
      if (isStrmFile(file.name)) {
        // STRM 指针文件：读内容取第一行流地址，再走正常播放链；
        // 内容无效时诚实报错。只展开一层，不递归。
        final target = await _fetchStrmTarget(link);
        if (target == null) {
          throw AppFailure('STRM 文件内容不是有效的流地址');
        }
        return PlaybackPlan(
          url: target,
          originalUrl: target,
          headers: link.headers,
        );
      }
      if (file.kind == CloudFileKind.image) {
        // 图片走 pics:// 浏览链路（与现有非视频内容协议一致）。
        // 注意：图片查看器只透传 User-Agent/Referer，不透传 Cookie，
        // 需要 Cookie 的图片直链在应用内可能打不开，
        // 已在回报里列为已知缺口。
        return PlaybackPlan(
          url: 'pics://${link.url}',
          originalUrl: link.url,
          headers: link.headers,
        );
      }
      // 光盘类强制走 mpv：ISO 文件、光盘条目、VOB 正片组。
      final forceMpv =
          isIsoFile(file.name) ||
          disc != null ||
          (_groups[drama.id]?.forceMpv ?? false);
      return PlaybackPlan(
        url: link.url,
        originalUrl: link.url,
        headers: link.headers,
        forceMpv: forceMpv,
      );
    } on CloudDriveException catch (e) {
      throw AppFailure(e.message);
    }
  }

  /// 取播放地址：一般网盘只走直链；115 的视频多一条转码兜底——
  /// 直链取不到、或直链首请求被 CDN 明确拒掉（403，多半是 f 校验
  /// 在当前环境对不上）时，回退转码 m3u8（安卓路）。两条都失败时
  /// 把两边的原因一起报，不让用户只看到一条路的错。
  Future<CloudDirectLink> _directOrTranscode(
    CloudDriveProvider provider,
    CloudCredentials credentials,
    CloudDriveFile file,
  ) async {
    final canTranscode =
        provider is Pan115Provider &&
        file.kind == CloudFileKind.video &&
        !isStrmFile(file.name);
    if (!canTranscode) {
      return provider.directLink(_httpClient, credentials, file);
    }
    CloudDriveException? directError;
    CloudDirectLink? link;
    try {
      link = await provider.directLink(_httpClient, credentials, file);
    } on CloudDriveException catch (e) {
      directError = e;
    }
    if (link != null && !await _probeForbidden(link)) return link;
    try {
      return await provider.transcodeLink(_httpClient, credentials, file);
    } on CloudDriveException catch (transError) {
      if (directError != null) {
        throw CloudDriveException(
          '115 直链取不到（${directError.message}），'
          '转码兜底也失败（${transError.message}）',
        );
      }
      throw CloudDriveException(
        '115 直链被服务器拒绝，转码兜底也失败（${transError.message}）',
      );
    }
  }

  /// 直链首请求探针：带上计划的请求头打一个 1 字节的 Range GET，
  /// 不跟重定向（302 跳 CDN 是正常形态）。只有明确回 403 才算被拒；
  /// 网络失败、超时、其它状态一律不拦——探不准就不惩罚，交给
  /// 播放器自己试。
  Future<bool> _probeForbidden(CloudDirectLink link) async {
    try {
      final request = http.Request('GET', Uri.parse(link.url));
      request.followRedirects = false;
      request.headers.addAll(link.headers);
      request.headers.putIfAbsent('Range', () => 'bytes=0-0');
      final response = await _httpClient
          .send(request)
          .timeout(const Duration(seconds: 10));
      await response.stream.listen(null).cancel().catchError((_) {});
      return response.statusCode == 403;
    } catch (_) {
      return false;
    }
  }

  /// 读 STRM 文件内容取流地址：直链 GET 只读前 8KB 就停（指针文件
  /// 只有几行）。读不到/超时/非 2xx 时抛“读取失败”；内容读到了但
  /// 第一行不是有效流地址时返回 null（调用方按“内容无效”报错）。
  /// 两者分开，报错才诚实。
  Future<String?> _fetchStrmTarget(CloudDirectLink link) async {
    final uri = Uri.tryParse(link.url);
    if (uri == null) return null;
    http.StreamedResponse streamed;
    try {
      final request = http.Request('GET', uri)..headers.addAll(link.headers);
      streamed = await _httpClient.send(request).timeout(CloudDriveEngine._strmTimeout);
    } catch (_) {
      throw AppFailure('STRM 文件读取失败，请检查网络后重试');
    }
    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      await streamed.stream.listen(null).cancel().catchError((_) {});
      throw AppFailure('STRM 文件读取失败（HTTP ${streamed.statusCode}）');
    }
    try {
      final bytes = <int>[];
      await for (final chunk in streamed.stream) {
        bytes.addAll(chunk);
        if (bytes.length >= CloudDriveEngine._strmMaxBytes) break;
      }
      return parseStrmContent(utf8.decode(bytes, allowMalformed: true));
    } catch (_) {
      throw AppFailure('STRM 文件读取失败，请检查网络后重试');
    }
  }
}
