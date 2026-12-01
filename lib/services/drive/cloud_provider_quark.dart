part of 'cloud_providers.dart';


// ---------------------------------------------------------------------------
// 夸克网盘
// ---------------------------------------------------------------------------

class QuarkProvider implements CloudDriveProvider {
  @override
  String get id => 'quark';
  @override
  String get displayName => '夸克网盘';
  @override
  String get appName => '夸克 App';
  @override
  String get rootFolderId => '0';

  @override
  void Function(String providerId, CloudCredentials credentials)?
  onCredentialsRefreshed;

  @override
  void Function(String providerId, String expiredCookie)? onSessionExpired;

  static const _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/111.0.0.0 Safari/537.36';
  static const _tokenUrl =
      'https://uop.quark.cn/cas/ajax/getTokenForQrcodeLogin';
  static const _ticketUrl =
      'https://uop.quark.cn/cas/ajax/getServiceTicketByQrcodeToken';
  static const _loginUrl = 'https://pan.quark.cn/desktop/account/login';
  static const _fileListUrl =
      'https://drive-pc.quark.cn/1/clouddrive/file/sort';
  static const _downloadUrl =
      'https://drive-pc.quark.cn/1/clouddrive/file/download';
  static const _playUrl =
      'https://drive-pc.quark.cn/1/clouddrive/file/v2/play';
  static const _pageSize = 50;

  @override
  Future<QrLoginSession> startQrLogin(http.Client client) async {
    final requestId = _uuidV4();
    final uri = Uri.parse(_tokenUrl).replace(
      queryParameters: {
        'pr': 'ucpro',
        'fr': 'pc',
        'sys': 'win32',
        'client_id': '386',
        'v': '1.2',
        'request_id': requestId,
      },
    );
    final response = await _get(client, uri, headers: {'User-Agent': _ua});
    if (response.statusCode != 200) {
      throw CloudDriveException('夸克二维码参数获取失败（HTTP ${response.statusCode}）');
    }
    final root = _jsonObject(response.body, '夸克二维码参数');
    final token = _asString(
      ((root['data'] as Map?)?['members'] as Map?)?['token'],
    );
    if (token.isEmpty) {
      throw CloudDriveException('夸克二维码参数获取失败：缺少 token');
    }
    final qrUrl =
        'https://su.quark.cn/4_eMHBJ?token=$token&client_id=386'
        '&sch=pckk@other_ch&sve=3.1.8&ssb=weblogin&uc_param_str='
        '&uc_biz_str=S:custom|OPT:SAREA@0|OPT:IMMERSIVE@1|OPT:BACK_BTN_STYLE@0';
    return QrLoginSession(
      qrContent: qrUrl,
      qrImageUrl: '',
      message: '请用夸克 App 扫码确认',
      state: {'requestId': requestId, 'token': token},
      expiresAt: DateTime.now().add(const Duration(seconds: 120)),
    );
  }

  @override
  Future<QrPollResult> pollQrLogin(
    http.Client client,
    QrLoginSession session,
  ) async {
    final uri = Uri.parse(_ticketUrl).replace(
      queryParameters: {
        'pr': 'ucpro',
        'fr': 'pc',
        'sys': 'win32',
        'client_id': '386',
        'v': '1.2',
        'request_id': session.state['requestId'] ?? '',
        'token': session.state['token'] ?? '',
      },
    );
    final response = await _get(client, uri, headers: {'User-Agent': _ua});
    if (response.statusCode != 200) {
      return const QrPollResult(
        status: QrPollStatus.waiting,
        message: '等待夸克 App 扫码确认',
      );
    }
    final root = _jsonObject(response.body, '夸克扫码状态');
    final message = _asString(root['message']);
    final ticket = _asString(
      ((root['data'] as Map?)?['members'] as Map?)?['service_ticket'],
    );
    if (!message.contains('ok') || ticket.isEmpty) {
      return const QrPollResult(
        status: QrPollStatus.waiting,
        message: '等待夸克 App 扫码确认',
      );
    }
    final loginUri = Uri.parse(_loginUrl).replace(
      queryParameters: {
        'pr': 'ucpro',
        'fr': 'pc',
        'sys': 'win32',
        'st': ticket,
      },
    );
    final loginResponse = await _get(
      client,
      loginUri,
      headers: {'User-Agent': _ua},
    );
    final cookie = mergeCookieHeader('', loginResponse.headers['set-cookie']);
    if (cookie.isEmpty) {
      return const QrPollResult(
        status: QrPollStatus.failed,
        message: '夸克登录失败：没有拿到登录凭证',
      );
    }
    return QrPollResult(
      status: QrPollStatus.success,
      credentials: CloudCredentials(
        fields: {'cookie': cookie},
        savedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
      message: '夸克网盘登录成功',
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
    final uri = Uri.parse(_fileListUrl).replace(
      queryParameters: {
        'pr': 'ucpro',
        'fr': 'pc',
        'uc_param_str': '',
        'pdir_fid': folderId,
        '_page': '$page',
        '_size': '$_pageSize',
        '_fetch_total': '1',
        '_fetch_sub_dirs': '0',
        '_sort': 'file_type:asc,updated_at:desc',
      },
    );
    final response = await _get(client, uri, headers: _authHeaders(credentials));
    if (response.statusCode != 200) {
      throw CloudDriveException('夸克文件列表获取失败（HTTP ${response.statusCode}）');
    }
    final root = _jsonObject(response.body, '夸克文件列表');
    final data = root['data'];
    if (data is! Map<String, dynamic>) {
      throw CloudDriveException('夸克文件列表获取失败：返回格式不对');
    }
    final list = data['list'];
    final files = <CloudDriveFile>[];
    if (list is List) {
      for (final item in list) {
        if (item is Map<String, dynamic>) files.add(_parseItem(item));
      }
    }
    final total = _asInt(data['total'], -1);
    final hasMore = total >= 0
        ? (page - 1) * _pageSize + files.length < total
        : files.length >= _pageSize;
    return CloudFolderPage(files: files, hasMore: hasMore, total: total);
  }

  CloudDriveFile _parseItem(Map<String, dynamic> item) {
    final isFolder = item['file'] == false;
    final name = _asString(item['file_name']);
    final duration = item['duration'] is num
        ? (item['duration'] as num).toInt()
        : null;
    final kind = classifyCloudFile(name: name, isFolder: isFolder);
    return CloudDriveFile(
      id: _asString(item['fid']),
      name: name,
      isFolder: isFolder,
      kind: kind,
      sizeBytes: _asInt(item['size']),
      modifiedMs: _asInt(item['updated_at']) * 1000,
      durationSeconds: duration,
      thumbnailUrl: _asString(item['thumbnail']),
    );
  }

  @override
  Future<List<CloudDriveFile>> search(
    http.Client client,
    CloudCredentials credentials,
    String keyword,
    String folderId,
  ) async {
    // 夸克没有公开的站内搜索接口，走引擎的“取列表后按名过滤”兜底。
    throw UnsupportedError('夸克网盘没有站方搜索接口');
  }

  static const _createFolderUrl =
      'https://drive-pc.quark.cn/1/clouddrive/file';
  static const _moveFileUrl =
      'https://drive-pc.quark.cn/1/clouddrive/file/move';

  /// 夸克回包统一信封：status=200 且 code=0 才算成功，失败
  /// 把 message 如实带出。
  void _checkOk(Map<String, dynamic> root, String what) {
    final status = _asInt(root['status'], -1);
    final code = _asInt(root['code'], -1);
    if (status == 200 && code == 0) return;
    final message = _asString(root['message'], '接口报错');
    throw CloudDriveException('$what：$message');
  }

  /// 建夹：POST drive-pc.quark.cn/1/clouddrive/file，JSON
  /// {pdir_fid, file_name, dir_path:'', dir_init_lock:false}，
  /// 同步回包 data.fid 即新文件夹 id（夸克 PC 端同一接口）。
  @override
  Future<CloudDriveFile> createFolder(
    http.Client client,
    CloudCredentials credentials,
    String parentId,
    String name,
  ) async {
    final uri = Uri.parse(_createFolderUrl).replace(
      queryParameters: {'pr': 'ucpro', 'fr': 'pc'},
    );
    final response = await _postJson(
      client,
      uri,
      {
        'pdir_fid': parentId,
        'file_name': name,
        'dir_path': '',
        'dir_init_lock': false,
      },
      headers: _authHeaders(credentials),
    );
    if (response.statusCode != 200) {
      throw CloudDriveException('夸克创建文件夹失败（HTTP ${response.statusCode}）');
    }
    final root = _jsonObject(response.body, '夸克创建文件夹');
    _checkOk(root, '夸克创建文件夹失败');
    final data = root['data'];
    final fid = data is Map<String, dynamic> ? _asString(data['fid']) : '';
    if (fid.isEmpty) {
      throw CloudDriveException('夸克创建文件夹失败：没有返回新文件夹 id');
    }
    return CloudDriveFile(
      id: fid,
      name: name,
      isFolder: true,
      kind: CloudFileKind.folder,
    );
  }

  /// 移动：POST /1/clouddrive/file/move，JSON {action_type:1,
  /// filelist:[fid], to_pdir_fid, exclude_fids:[]}。回包带
  /// task_id 时是异步任务（服务端已受理），本层按已受理算
  /// 成功、如实记在报告里（真机终态待验）。
  @override
  Future<void> moveFile(
    http.Client client,
    CloudCredentials credentials,
    CloudDriveFile file,
    String targetFolderId, {
    String? targetFolderPath,
  }) async {
    final uri = Uri.parse(_moveFileUrl).replace(
      queryParameters: {'pr': 'ucpro', 'fr': 'pc'},
    );
    final response = await _postJson(
      client,
      uri,
      {
        'action_type': 1,
        'filelist': [file.id],
        'to_pdir_fid': targetFolderId,
        'exclude_fids': <String>[],
      },
      headers: _authHeaders(credentials),
    );
    if (response.statusCode != 200) {
      throw CloudDriveException('夸克移动文件失败（HTTP ${response.statusCode}）');
    }
    final root = _jsonObject(response.body, '夸克移动文件');
    _checkOk(root, '夸克移动文件失败');
  }

  @override
  Future<CloudDirectLink> directLink(
    http.Client client,
    CloudCredentials credentials,
    CloudDriveFile file,
  ) async {
    final headers = _authHeaders(credentials);
    // 先取原文件直链。
    final downloadUri = Uri.parse(_downloadUrl).replace(
      queryParameters: {'pr': 'ucpro', 'fr': 'pc'},
    );
    try {
      final response = await _postJson(
        client,
        downloadUri,
        {
          'fids': [file.id],
        },
        headers: headers,
      );
      if (response.statusCode == 200) {
        final root = _jsonObject(response.body, '夸克直链');
        final data = root['data'];
        if (data is List && data.isNotEmpty) {
          final first = data.first;
          if (first is Map<String, dynamic>) {
            final url = _asString(first['download_url']);
            if (url.isNotEmpty) {
              return CloudDirectLink(url: url, headers: headers);
            }
          }
        }
      }
    } catch (_) {
      // 直链接口失败时落到转码流兜底。
    }
    // 兜底：转码播放接口（仍是直链数据，不嵌网页播放器）。
    final playUri = Uri.parse(_playUrl).replace(
      queryParameters: {'pr': 'ucpro', 'fr': 'pc'},
    );
    final playResponse = await _postJson(
      client,
      playUri,
      {
        'fid': file.id,
      },
      headers: headers,
    );
    if (playResponse.statusCode != 200) {
      throw CloudDriveException('夸克取直链失败（HTTP ${playResponse.statusCode}）');
    }
    final root = _jsonObject(playResponse.body, '夸克转码播放');
    final videoList = (root['data'] as Map?)?['video_list'];
    if (videoList is List) {
      for (final entry in videoList) {
        if (entry is Map<String, dynamic>) {
          final info = entry['video_info'];
          if (info is Map<String, dynamic>) {
            final url = _asString(info['url']);
            if (url.isNotEmpty) {
              return CloudDirectLink(
                url: url,
                headers: headers,
                isTranscoded: true,
              );
            }
          }
        }
      }
    }
    throw CloudDriveException('夸克取直链失败：没有返回可播地址');
  }
}
