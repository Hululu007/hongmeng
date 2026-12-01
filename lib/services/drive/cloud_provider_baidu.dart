part of 'cloud_providers.dart';


// ---------------------------------------------------------------------------
// 百度网盘
// ---------------------------------------------------------------------------

class BaiduProvider implements CloudDriveProvider {
  @override
  String get id => 'baidu';
  @override
  String get displayName => '百度网盘';
  @override
  String get appName => '百度网盘 App';
  @override
  String get rootFolderId => '/';

  @override
  void Function(String providerId, CloudCredentials credentials)?
  onCredentialsRefreshed;

  @override
  void Function(String providerId, String expiredCookie)? onSessionExpired;

  static const _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/111.0.0.0 Safari/537.36';
  static const _qrCodeUrl = 'https://passport.baidu.com/v2/api/getqrcode';
  static const _channelUrl = 'https://passport.baidu.com/channel/unicast';
  static const _qrLoginUrl =
      'https://passport.baidu.com/v3/login/main/qrbdusslogin';
  static const _xpanUrl = 'https://pan.baidu.com/rest/2.0/xpan/file';
  static const _multimediaUrl =
      'https://pan.baidu.com/rest/2.0/xpan/multimedia';
  static const _pcsUrl = 'https://pcs.baidu.com/rest/2.0/pcs/file';
  static const _pageSize = 100;

  @override
  Future<QrLoginSession> startQrLogin(http.Client client) async {
    final gid = _uuidV4().toUpperCase();
    final tangramGuid = DateTime.now().millisecondsSinceEpoch.toString();
    final tt = DateTime.now().millisecondsSinceEpoch.toString();
    final uri = Uri.parse(_qrCodeUrl).replace(
      queryParameters: {
        'lp': 'pc',
        'qrloginfrom': 'pc',
        'gid': gid,
        'callback': 'tangram_guid_$tangramGuid',
        'apiver': 'v3',
        'tt': tt,
        'tpl': 'netdisk',
        'logPage': '',
      },
    );
    final response = await _get(client, uri, headers: {'User-Agent': _ua});
    if (response.statusCode != 200) {
      throw CloudDriveException('百度二维码参数获取失败（HTTP ${response.statusCode}）');
    }
    // 返回是 JSONP：tangram_guid_xxx({...})，取括号里的 JSON。
    final body = response.body;
    final start = body.indexOf('{');
    final end = body.lastIndexOf('}');
    if (start < 0 || end <= start) {
      throw CloudDriveException('百度二维码参数获取失败：返回格式不对');
    }
    final root = _jsonObject(body.substring(start, end + 1), '百度二维码参数');
    final sign = _asString(root['sign']);
    final imgurl = _asString(root['imgurl']);
    if (sign.isEmpty || imgurl.isEmpty) {
      throw CloudDriveException('百度二维码参数获取失败：缺少 sign 或二维码图');
    }
    final cookie = mergeCookieHeader('', response.headers['set-cookie']);
    return QrLoginSession(
      qrContent: '',
      qrImageUrl: imgurl.startsWith('http') ? imgurl : 'https://$imgurl',
      message: '请用百度网盘 App 扫码确认',
      state: {
        'gid': gid,
        'sign': sign,
        'tangramGuid': tangramGuid,
        'cookie': cookie,
      },
      expiresAt: DateTime.now().add(const Duration(seconds: 120)),
    );
  }

  @override
  Future<QrPollResult> pollQrLogin(
    http.Client client,
    QrLoginSession session,
  ) async {
    final nonce = (DateTime.now().millisecondsSinceEpoch * 1000 + 3000).toString();
    final uri = Uri.parse(_channelUrl).replace(
      queryParameters: {
        'channel_id': session.state['sign'] ?? '',
        'gid': session.state['gid'] ?? '',
        'tpl': 'netdisk',
        '_sdkFrom': '1',
        'callback': 'tangram_guid_${session.state['tangramGuid'] ?? ''}',
        'apiver': 'v3',
        'tt': nonce,
        '_': nonce,
      },
    );
    final cookie = session.state['cookie'] ?? '';
    final response = await _get(
      client,
      uri,
      headers: {'User-Agent': _ua, if (cookie.isNotEmpty) 'Cookie': cookie},
    );
    if (response.statusCode != 200) {
      return const QrPollResult(
        status: QrPollStatus.waiting,
        message: '等待百度网盘 App 扫码确认',
      );
    }
    final match = RegExp(r'\\"v\\":\\"([a-f0-9]{32})\\"').firstMatch(response.body);
    final bdussValue = match?.group(1) ?? '';
    if (bdussValue.isEmpty) {
      return const QrPollResult(
        status: QrPollStatus.waiting,
        message: '等待百度网盘 App 扫码确认',
      );
    }
    return _finishLogin(client, session, bdussValue, nonce);
  }

  Future<QrPollResult> _finishLogin(
    http.Client client,
    QrLoginSession session,
    String bdussValue,
    String nonce,
  ) async {
    final seconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final uri = Uri.parse(_qrLoginUrl).replace(
      queryParameters: {
        'v': nonce,
        'bduss': bdussValue,
        'u':
            'https%3A%2F%2Fpan.baidu.com%2Fdisk%2Fmain%23%2Findex%3Fcategory%3Dall',
        'loginVersion': 'v5',
        'qrcode': '1',
        'tpl': 'netdisk',
        'maskId': '',
        'fileId': '',
        'apiver': 'v3',
        'tt': nonce,
        'traceid': '',
        'time': '$seconds',
        'alg': 'v3',
        'elapsed': '1',
        'callback': 'bd__cbs__tro4ll',
      },
    );
    final cookie = session.state['cookie'] ?? '';
    final request = http.Request('GET', uri)
      ..headers.addAll({
        'User-Agent': _ua,
        if (cookie.isNotEmpty) 'Cookie': cookie,
      })
      ..followRedirects = false;
    final streamed = await client.send(request).timeout(_requestTimeout);
    var body = '';
    if (streamed.statusCode == 302) {
      final location = streamed.headers['location'];
      await streamed.stream.listen(null).cancel().catchError((_) {});
      if (location != null && location.isNotEmpty) {
        final follow = await _get(
          client,
          uri.resolve(location),
          headers: {'User-Agent': _ua, if (cookie.isNotEmpty) 'Cookie': cookie},
        );
        body = follow.body;
      }
    } else {
      body = await streamed.stream.bytesToString().timeout(_requestTimeout);
    }
    final match = RegExp(r'bd__cbs__tro4ll\((.*?)\)').firstMatch(body);
    if (match == null) {
      return const QrPollResult(
        status: QrPollStatus.failed,
        message: '百度登录失败：没有拿到会话信息',
      );
    }
    final root = _jsonObject(match.group(1)!, '百度登录会话');
    final data = root['data'];
    final sessionMap = data is Map<String, dynamic> ? data['session'] : null;
    if (sessionMap is! Map<String, dynamic>) {
      return const QrPollResult(
        status: QrPollStatus.failed,
        message: '百度登录失败：会话格式不对',
      );
    }
    final ubi = _asString(sessionMap['ubi']);
    final stoken = _asString(sessionMap['stoken']);
    final bduss = _asString(sessionMap['bduss']);
    final ptoken = _asString(sessionMap['ptoken']);
    if (bduss.isEmpty) {
      return const QrPollResult(
        status: QrPollStatus.failed,
        message: '百度登录失败：缺少 BDUSS',
      );
    }
    final jar = <String, String>{};
    for (final part in cookie.split(';')) {
      final trimmed = part.trim();
      final eq = trimmed.indexOf('=');
      if (eq > 0) jar[trimmed.substring(0, eq).trim()] = trimmed.substring(eq + 1).trim();
    }
    jar.addAll({
      'newlogin': '1',
      'UBI': ubi,
      'STOKEN': stoken,
      'BDUSS': bduss,
      'PTOKEN': ptoken,
      'BDUSS_BFESS': bduss,
      'STOKEN_BFESS': stoken,
      'PTOKEN_BFESS': ptoken,
      'UBI_BFESS': ubi,
    });
    final fullCookie = jar.entries.map((e) => '${e.key}=${e.value}').join('; ');
    return QrPollResult(
      status: QrPollStatus.success,
      credentials: CloudCredentials(
        fields: {'cookie': fullCookie},
        savedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
      message: '百度网盘登录成功',
    );
  }

  Map<String, String> _authHeaders(CloudCredentials credentials) => {
    'User-Agent': _ua,
    'Cookie': credentials.fields['cookie'] ?? '',
  };

  @override
  Future<CloudFolderPage> listFolder(
    http.Client client,
    CloudCredentials credentials,
    String folderId,
    int page,
  ) async {
    final uri = Uri.parse(_xpanUrl).replace(
      queryParameters: {
        'method': 'list',
        'dir': folderId,
        'order': 'name',
        'desc': '0',
        'showempty': '0',
        'web': '1',
        'page': '$page',
        'num': '$_pageSize',
      },
    );
    final response = await _get(client, uri, headers: _authHeaders(credentials));
    if (response.statusCode != 200) {
      throw CloudDriveException('百度文件列表获取失败（HTTP ${response.statusCode}）');
    }
    final root = _jsonObject(response.body, '百度文件列表');
    if (_asInt(root['errno'], 0) != 0) {
      throw CloudDriveException('百度文件列表获取失败：${_asString(root['errmsg'], '接口报错')}');
    }
    final list = root['list'];
    final files = <CloudDriveFile>[];
    if (list is List) {
      for (final item in list) {
        if (item is Map<String, dynamic>) files.add(_parseItem(item));
      }
    }
    return CloudFolderPage(files: files, hasMore: files.length >= _pageSize);
  }

  CloudDriveFile _parseItem(Map<String, dynamic> item) {
    final isFolder = _asInt(item['isdir']) == 1;
    final name = _asString(item['server_filename']);
    // 百度 category：1 视频 / 2 音频 / 3 图片（最佳推测，扩展名兜底）。
    CloudFileKind? hint;
    switch (_asInt(item['category'])) {
      case 1:
        hint = CloudFileKind.video;
      case 2:
        hint = CloudFileKind.audio;
      case 3:
        hint = CloudFileKind.image;
    }
    final kind = classifyCloudFile(name: name, isFolder: isFolder, providerHint: hint);
    var thumb = '';
    final thumbs = item['thumbs'];
    if (thumbs is Map<String, dynamic>) {
      thumb = _asString(thumbs['url3']);
      if (thumb.isEmpty) thumb = _asString(thumbs['url2']);
      if (thumb.isEmpty) thumb = _asString(thumbs['url1']);
    }
    return CloudDriveFile(
      id: _asString(item['fs_id']),
      name: name,
      isFolder: isFolder,
      kind: kind,
      sizeBytes: _asInt(item['size']),
      modifiedMs: _asInt(item['server_mtime']) * 1000,
      thumbnailUrl: thumb,
      extra: {'path': _asString(item['path'])},
    );
  }

  @override
  Future<List<CloudDriveFile>> search(
    http.Client client,
    CloudCredentials credentials,
    String keyword,
    String folderId,
  ) async {
    final uri = Uri.parse(_xpanUrl).replace(
      queryParameters: {
        'method': 'search',
        'key': keyword,
        'dir': folderId,
        'recursion': '1',
        'web': '1',
        'page': '1',
        'num': '$_pageSize',
      },
    );
    final response = await _get(client, uri, headers: _authHeaders(credentials));
    if (response.statusCode != 200) {
      throw CloudDriveException('百度搜索失败（HTTP ${response.statusCode}）');
    }
    final root = _jsonObject(response.body, '百度搜索');
    final list = root['list'];
    if (list is! List) return const [];
    return [
      for (final item in list)
        if (item is Map<String, dynamic>) _parseItem(item),
    ];
  }

  /// 建夹：百度的文件夹按完整路径寻址——[parentId] 本身就
  /// 是父文件夹路径（根为 '/'）。POST xpan/file?method=
  /// create，表单 path（新文件夹完整路径）+ isdir=1 +
  /// size=0 + rtype=0（重名即失败；引擎先查列表确认不存在
  /// 才调这里）。回包 fs_id 与 path 一并带回（path 存
  /// extra，移动时要用）。
  @override
  Future<CloudDriveFile> createFolder(
    http.Client client,
    CloudCredentials credentials,
    String parentId,
    String name,
  ) async {
    final parentPath = parentId.isEmpty ? '/' : parentId;
    final path = parentPath.endsWith('/')
        ? '$parentPath$name'
        : '$parentPath/$name';
    final uri = Uri.parse(_xpanUrl).replace(
      queryParameters: {'method': 'create'},
    );
    final response = await _postForm(
      client,
      uri,
      {'path': path, 'size': '0', 'isdir': '1', 'rtype': '0'},
      headers: _authHeaders(credentials),
    );
    if (response.statusCode != 200) {
      throw CloudDriveException('百度创建文件夹失败（HTTP ${response.statusCode}）');
    }
    final root = _jsonObject(response.body, '百度创建文件夹');
    if (_asInt(root['errno'], -1) != 0) {
      throw CloudDriveException(
        '百度创建文件夹失败：${_asString(root['errmsg'], '接口报错（errno ${_asInt(root['errno'], -1)}）')}',
      );
    }
    return CloudDriveFile(
      id: _asString(root['fs_id']),
      name: name,
      isFolder: true,
      kind: CloudFileKind.folder,
      extra: {'path': _asString(root['path'], path)},
    );
  }

  /// 移动：POST xpan/file?method=filemanager&opera=move，
  /// 表单 filelist 是 JSON 串 [{path, dest, newname,
  /// ondup:'fail'}]（百度开放平台文件管理同一形态，本树
  /// 走 Cookie 会话与列表同体系）。源路径取 file.extra
  /// ['path']（列表解析时带回），目标路径由引擎经
  /// [targetFolderPath] 传入；newname 保持原文件名（只移
  /// 不改名），ondup=fail 表示目标已有同名时如实失败、
  /// 不覆盖不改名。
  @override
  Future<void> moveFile(
    http.Client client,
    CloudCredentials credentials,
    CloudDriveFile file,
    String targetFolderId, {
    String? targetFolderPath,
  }) async {
    final sourcePath = file.extra['path'] ?? '';
    if (sourcePath.isEmpty) {
      throw CloudDriveException('百度移动文件失败：缺少文件路径，请刷新列表后重试');
    }
    final dest = targetFolderPath ?? '';
    if (dest.isEmpty) {
      throw CloudDriveException('百度移动文件失败：缺少目标文件夹路径');
    }
    final fileName = sourcePath.split('/').last;
    final uri = Uri.parse(_xpanUrl).replace(
      queryParameters: {'method': 'filemanager', 'opera': 'move'},
    );
    final response = await _postForm(
      client,
      uri,
      {
        'async': '0',
        'filelist': JsonUtils.encode([
          {
            'path': sourcePath,
            'dest': dest,
            'newname': fileName,
            'ondup': 'fail',
          },
        ]),
      },
      headers: _authHeaders(credentials),
    );
    if (response.statusCode != 200) {
      throw CloudDriveException('百度移动文件失败（HTTP ${response.statusCode}）');
    }
    final root = _jsonObject(response.body, '百度移动文件');
    if (_asInt(root['errno'], -1) != 0) {
      throw CloudDriveException(
        '百度移动文件失败：${_asString(root['errmsg'], '接口报错（errno ${_asInt(root['errno'], -1)}）')}',
      );
    }
  }

  /// 按 fs_id 补文件路径（2026-11-30 镜像批件①）：种子条
  /// 目（海报墙直达）只有 id 没有 path 时，用 xpan
  /// multimedia 的 filemetas 单文件元数据接口按 fs_id 补
  /// ——这是单文件元数据、不是列表调用，不触发列表限流。
  /// 补不到回空串，调用方维持原报错。
  Future<String> _fetchPathByFsId(
    http.Client client,
    CloudCredentials credentials,
    String fsId,
  ) async {
    try {
      final uri = Uri.parse(_multimediaUrl).replace(
        queryParameters: {
          'method': 'filemetas',
          'fsids': '[$fsId]',
          'dlink': '0',
        },
      );
      final response = await _get(
        client,
        uri,
        headers: _authHeaders(credentials),
      );
      if (response.statusCode != 200) return '';
      final root = _jsonObject(response.body, '百度文件元数据');
      if (_asInt(root['errno'], -1) != 0) return '';
      final list = root['list'];
      if (list is List && list.isNotEmpty) {
        final first = list.first;
        if (first is Map<String, dynamic>) return _asString(first['path']);
      }
      return '';
    } catch (_) {
      return '';
    }
  }

  @override
  Future<CloudDirectLink> directLink(
    http.Client client,
    CloudCredentials credentials,
    CloudDriveFile file,
  ) async {
    var path = file.extra['path'] ?? '';
    if (path.isEmpty) {
      // 缺路径先按 fs_id 自愈补一次（种子条目只有 id）；
      // 补不到维持原中文报错，文案不改。
      path = await _fetchPathByFsId(client, credentials, file.id);
    }
    if (path.isEmpty) {
      throw CloudDriveException('百度取直链失败：缺少文件路径');
    }
    final uri = Uri.parse(_pcsUrl).replace(
      queryParameters: {
        'method': 'download',
        'app_id': '250528',
        'path': path,
      },
    );
    final request = http.Request('GET', uri)..headers.addAll(_authHeaders(credentials));
    final resolved = await resolveRedirects(client, request);
    return CloudDirectLink(url: resolved.url, headers: _authHeaders(credentials));
  }
}
