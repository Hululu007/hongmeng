part of 'cloud_providers.dart';


// ---------------------------------------------------------------------------
// 阿里云盘（公开 OpenAPI 协议；TVBox_Web 里没有这家，全程标注未实测）
// ---------------------------------------------------------------------------

class AliyunProvider implements CloudDriveProvider {
  @override
  String get id => 'aliyun';
  @override
  String get displayName => '阿里云盘';
  @override
  String get appName => '阿里云盘 App';
  @override
  String get rootFolderId => 'root';

  @override
  void Function(String providerId, CloudCredentials credentials)?
  onCredentialsRefreshed;

  @override
  void Function(String providerId, String expiredCookie)? onSessionExpired;

  static const _generateUrl =
      'https://passport.aliyundrive.com/newlogin/qrcode/generate.do';
  static const _queryUrl =
      'https://passport.aliyundrive.com/newlogin/qrcode/query.do';
  static const _tokenUrl = 'https://auth.aliyundrive.com/v2/account/token';
  static const _listUrl =
      'https://open.aliyundrive.com/adrive/v1.0/openFile/list';
  static const _downloadUrl =
      'https://open.aliyundrive.com/adrive/v1.0/openFile/getDownloadUrl';
  static const _createUrl =
      'https://open.aliyundrive.com/adrive/v1.0/openFile/create';
  static const _moveUrl =
      'https://open.aliyundrive.com/adrive/v1.0/openFile/move';
  static const _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/111.0.0.0 Safari/537.36';

  /// 分页 marker 缓存：folderId -> 按页存的 marker（第 N 页用第 N-1 个）。
  final Map<String, List<String>> _markers = {};

  @override
  Future<QrLoginSession> startQrLogin(http.Client client) async {
    final uri = Uri.parse(_generateUrl).replace(
      queryParameters: {
        'appName': 'aliyun_drive',
        'fromSite': '52',
        'appEntrance': 'web',
      },
    );
    final response = await _postJson(client, uri, {
      'appName': 'aliyun_drive',
      'appEntrance': 'web',
    }, headers: {'User-Agent': _ua});
    if (response.statusCode != 200) {
      throw CloudDriveException('阿里二维码参数获取失败（HTTP ${response.statusCode}）');
    }
    final root = _jsonObject(response.body, '阿里二维码参数');
    final data = (root['content'] as Map?)?['data'];
    if (data is! Map<String, dynamic>) {
      throw CloudDriveException('阿里二维码参数获取失败：返回格式不对');
    }
    final codeContent = _asString(data['codeContent']);
    if (codeContent.isEmpty) {
      throw CloudDriveException('阿里二维码参数获取失败：缺少二维码内容');
    }
    return QrLoginSession(
      qrContent: codeContent,
      qrImageUrl: '',
      message: '请用阿里云盘 App 扫码确认',
      state: {
        't': _asString(data['t']),
        'ck': _asString(data['ck']),
      },
      expiresAt: DateTime.now().add(const Duration(seconds: 120)),
    );
  }

  @override
  Future<QrPollResult> pollQrLogin(
    http.Client client,
    QrLoginSession session,
  ) async {
    final uri = Uri.parse(_queryUrl).replace(
      queryParameters: {
        'appName': 'aliyun_drive',
        'fromSite': '52',
      },
    );
    final response = await _postJson(client, uri, {
      't': session.state['t'] ?? '',
      'ck': session.state['ck'] ?? '',
      'appName': 'aliyun_drive',
      'appEntrance': 'web',
    }, headers: {'User-Agent': _ua});
    if (response.statusCode != 200) {
      return const QrPollResult(
        status: QrPollStatus.waiting,
        message: '等待阿里云盘 App 扫码确认',
      );
    }
    final root = _jsonObject(response.body, '阿里扫码状态');
    final data = (root['content'] as Map?)?['data'];
    if (data is! Map<String, dynamic>) {
      return const QrPollResult(
        status: QrPollStatus.waiting,
        message: '等待阿里云盘 App 扫码确认',
      );
    }
    final status = _asString(data['status']);
    switch (status) {
      case 'LOGINED':
        return _finishLogin(client, data);
      case 'EXPIRED':
        return const QrPollResult(
          status: QrPollStatus.expired,
          message: '二维码已过期，请重新获取',
        );
      case 'SCANED':
        return const QrPollResult(
          status: QrPollStatus.scanned,
          message: '已扫码，请在阿里云盘 App 内确认登录',
        );
      default:
        return const QrPollResult(
          status: QrPollStatus.waiting,
          message: '等待阿里云盘 App 扫码确认',
        );
    }
  }

  Future<QrPollResult> _finishLogin(
    http.Client client,
    Map<String, dynamic> data,
  ) async {
    final bizExt = data['bizExt'];
    final loginResultRaw = bizExt is Map<String, dynamic>
        ? bizExt['pds_login_result']
        : null;
    Map<String, dynamic>? loginResult;
    if (loginResultRaw is String) {
      final decoded = JsonUtils.parse(loginResultRaw);
      if (decoded is Map<String, dynamic>) loginResult = decoded;
    } else if (loginResultRaw is Map<String, dynamic>) {
      loginResult = loginResultRaw;
    }
    final refreshToken = _asString(loginResult?['refreshToken']);
    if (refreshToken.isEmpty) {
      return const QrPollResult(
        status: QrPollStatus.failed,
        message: '阿里登录失败：没有拿到刷新凭证',
      );
    }
    final credentials = await _exchangeToken(client, refreshToken);
    if (credentials == null) {
      return const QrPollResult(
        status: QrPollStatus.failed,
        message: '阿里登录失败：换取访问凭证失败',
      );
    }
    return QrPollResult(
      status: QrPollStatus.success,
      credentials: credentials,
      message: '阿里云盘登录成功',
    );
  }

  /// 手动粘贴 refresh_token 登录（单手机用户扫不了自己屏幕时的兜底）：
  /// 用 refresh_token 换 access_token + drive_id，失败返回 null。
  Future<CloudCredentials?> credentialsFromRefreshToken(
    http.Client client,
    String refreshToken,
  ) =>
      _exchangeToken(client, refreshToken.trim());

  Future<CloudCredentials?> _exchangeToken(
    http.Client client,
    String refreshToken,
  ) async {
    final response = await _postJson(client, Uri.parse(_tokenUrl), {
      'grant_type': 'refresh_token',
      'refresh_token': refreshToken,
    }, headers: {'User-Agent': _ua});
    if (response.statusCode != 200) return null;
    final root = _jsonObject(response.body, '阿里换取凭证');
    final accessToken = _asString(root['access_token']);
    final newRefresh = _asString(root['refresh_token']);
    final driveId = _asString(root['default_drive_id']);
    if (accessToken.isEmpty || newRefresh.isEmpty || driveId.isEmpty) {
      return null;
    }
    return CloudCredentials(
      fields: {
        'refresh_token': newRefresh,
        'access_token': accessToken,
        'drive_id': driveId,
      },
      savedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// 带一次 401 续期重试的请求：续期成功后通知引擎落盘新凭证。
  Future<http.Response> _withAuth(
    http.Client client,
    CloudCredentials credentials,
    Future<http.Response> Function(String accessToken) run,
  ) async {
    var accessToken = credentials.fields['access_token'] ?? '';
    var response = await run(accessToken);
    if (response.statusCode == 401) {
      final refreshed = await _exchangeToken(
        client,
        credentials.fields['refresh_token'] ?? '',
      );
      if (refreshed != null) {
        onCredentialsRefreshed?.call(id, refreshed);
        accessToken = refreshed.fields['access_token'] ?? '';
        response = await run(accessToken);
      }
    }
    return response;
  }

  @override
  Future<CloudFolderPage> listFolder(
    http.Client client,
    CloudCredentials credentials,
    String folderId,
    int page,
  ) async {
    final driveId = credentials.fields['drive_id'] ?? '';
    final markers = _markers.putIfAbsent(folderId, () => []);
    final marker = page > 1 && markers.length >= page - 1
        ? markers[page - 2]
        : '';
    final body = <String, dynamic>{
      'drive_id': driveId,
      'parent_file_id': folderId,
      'limit': 100,
      'order_by': 'name',
      'order_direction': 'ASC',
      if (marker.isNotEmpty) 'marker': marker,
    };
    final response = await _withAuth(
      client,
      credentials,
      (token) => _postJson(
        client,
        Uri.parse(_listUrl),
        body,
        headers: {'Authorization': 'Bearer $token', 'User-Agent': _ua},
      ),
    );
    if (response.statusCode != 200) {
      throw CloudDriveException('阿里文件列表获取失败（HTTP ${response.statusCode}）');
    }
    final root = _jsonObject(response.body, '阿里文件列表');
    final items = root['items'];
    final files = <CloudDriveFile>[];
    if (items is List) {
      for (final item in items) {
        if (item is Map<String, dynamic>) files.add(_parseItem(item));
      }
    }
    final nextMarker = _asString(root['next_marker']);
    if (nextMarker.isNotEmpty) {
      while (markers.length < page) {
        markers.add('');
      }
      markers[page - 1] = nextMarker;
    }
    return CloudFolderPage(files: files, hasMore: nextMarker.isNotEmpty);
  }

  CloudDriveFile _parseItem(Map<String, dynamic> item) {
    final isFolder = _asString(item['type']) == 'folder';
    final name = _asString(item['name']);
    CloudFileKind? hint;
    switch (_asString(item['category'])) {
      case 'video':
        hint = CloudFileKind.video;
      case 'audio':
        hint = CloudFileKind.audio;
      case 'image':
        hint = CloudFileKind.image;
    }
    final kind = classifyCloudFile(name: name, isFolder: isFolder, providerHint: hint);
    int? duration;
    final meta = item['video_media_metadata'];
    if (meta is Map<String, dynamic> && meta['duration'] is num) {
      duration = (meta['duration'] as num).toInt();
    }
    var modifiedMs = 0;
    final updated = _asString(item['updated_at']);
    if (updated.isNotEmpty) {
      modifiedMs = DateTime.tryParse(updated)?.millisecondsSinceEpoch ?? 0;
    }
    return CloudDriveFile(
      id: _asString(item['file_id']),
      name: name,
      isFolder: isFolder,
      kind: kind,
      sizeBytes: _asInt(item['size']),
      modifiedMs: modifiedMs,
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
    // 阿里 OpenAPI 没有搜索接口，走引擎的“取列表后按名过滤”兜底。
    throw UnsupportedError('阿里云盘没有站方搜索接口');
  }

  /// 建夹：阿里 OpenAPI POST /adrive/v1.0/openFile/create，
  /// {drive_id, parent_file_id, name, type:'folder',
  /// check_name_mode:'refuse'}（重名拒绝——引擎先查列表，
  /// 存在就不调这里）；成功回 201 带 file_id。
  @override
  Future<CloudDriveFile> createFolder(
    http.Client client,
    CloudCredentials credentials,
    String parentId,
    String name,
  ) async {
    final driveId = credentials.fields['drive_id'] ?? '';
    final response = await _withAuth(
      client,
      credentials,
      (token) => _postJson(
        client,
        Uri.parse(_createUrl),
        {
          'drive_id': driveId,
          'parent_file_id': parentId,
          'name': name,
          'type': 'folder',
          'check_name_mode': 'refuse',
        },
        headers: {'Authorization': 'Bearer $token', 'User-Agent': _ua},
      ),
    );
    if (response.statusCode != 200 && response.statusCode != 201) {
      throw CloudDriveException('阿里创建文件夹失败（HTTP ${response.statusCode}）');
    }
    final root = _jsonObject(response.body, '阿里创建文件夹');
    final fileId = _asString(root['file_id']);
    if (fileId.isEmpty) {
      throw CloudDriveException('阿里创建文件夹失败：没有返回新文件夹 id');
    }
    return CloudDriveFile(
      id: fileId,
      name: name,
      isFolder: true,
      kind: CloudFileKind.folder,
    );
  }

  /// 移动：POST /adrive/v1.0/openFile/move，{drive_id,
  /// file_id, to_parent_file_id}。回包可能带 async_task_id
  /// （服务端异步执行），本层按已受理算成功、如实记报告
  /// （真机终态待验）；同步完成时回 file_id。
  @override
  Future<void> moveFile(
    http.Client client,
    CloudCredentials credentials,
    CloudDriveFile file,
    String targetFolderId, {
    String? targetFolderPath,
  }) async {
    final driveId = credentials.fields['drive_id'] ?? '';
    final response = await _withAuth(
      client,
      credentials,
      (token) => _postJson(
        client,
        Uri.parse(_moveUrl),
        {
          'drive_id': driveId,
          'file_id': file.id,
          'to_parent_file_id': targetFolderId,
        },
        headers: {'Authorization': 'Bearer $token', 'User-Agent': _ua},
      ),
    );
    if (response.statusCode != 200 &&
        response.statusCode != 201 &&
        response.statusCode != 204) {
      throw CloudDriveException('阿里移动文件失败（HTTP ${response.statusCode}）');
    }
  }

  @override
  Future<CloudDirectLink> directLink(
    http.Client client,
    CloudCredentials credentials,
    CloudDriveFile file,
  ) async {
    final driveId = credentials.fields['drive_id'] ?? '';
    final response = await _withAuth(
      client,
      credentials,
      (token) => _postJson(
        client,
        Uri.parse(_downloadUrl),
        {'drive_id': driveId, 'file_id': file.id},
        headers: {'Authorization': 'Bearer $token', 'User-Agent': _ua},
      ),
    );
    if (response.statusCode != 200) {
      throw CloudDriveException('阿里取直链失败（HTTP ${response.statusCode}）');
    }
    final root = _jsonObject(response.body, '阿里直链');
    final url = _asString(root['url']);
    if (url.isEmpty) {
      throw CloudDriveException('阿里取直链失败：没有返回下载地址');
    }
    return CloudDirectLink(url: url);
  }
}

// ---------------------------------------------------------------------------
// 注册表
// ---------------------------------------------------------------------------

/// 五家网盘客户端（每次调用新建实例；阿里实例带分页 marker 缓存，
/// 移动云盘实例带短信通道记忆与分页游标缓存，引擎内只建一次、复用到底）。
List<CloudDriveProvider> createCloudDriveProviders() => [
  Pan115Provider(),
  QuarkProvider(),
  AliyunProvider(),
  BaiduProvider(),
  Yun139Provider(),
];

/// 网盘 id → 显示名（界面与站点注册共用）。
const cloudDriveDisplayNames = <String, String>{
  'pan115': '115网盘',
  'quark': '夸克网盘',
  'aliyun': '阿里云盘',
  'baidu': '百度网盘',
  'yun139': '移动云盘',
};

