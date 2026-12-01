part of 'cloud_providers.dart';

class Pan115Provider implements CloudDriveProvider {
  @override
  String get id => 'pan115';
  @override
  String get displayName => '115网盘';
  @override
  String get appName => '115 App';
  @override
  String get rootFolderId => '0';

  @override
  void Function(String providerId, CloudCredentials credentials)?
  onCredentialsRefreshed;

  @override
  void Function(String providerId, String expiredCookie)? onSessionExpired;

  static const _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/111.0.0.0 Safari/537.36 115Browser/26.0.7.2';
  static const _referer = 'https://cdnassets.115.com/';
  // 扫码绑 qandroid（安卓端）：115 的视频接口按会话绑定的设备认人，
  // 绑错设备会被接口拒绝（公开实现 p115client 的实测结论）；旧实现绑
  // alipaymini 不在公开实现支持的绑定集合里。取凭证走 qrcodeapi 的
  // qandroid 路径、UA 固定 Mozilla/5.0、凭证在响应体 data.cookie。
  static const _qrTokenUrl =
      'https://qrcodeapi.115.com/api/1.0/web/1.0/token/';
  static const _qrStatusUrl = 'https://qrcodeapi.115.com/get/status/';
  static const _qrLoginUrl =
      'https://qrcodeapi.115.com/app/1.0/qandroid/1.0/login/qrcode/';
  static const _qrBindUa = 'Mozilla/5.0';
  static const _filesUrl = 'https://webapi.115.com/files';
  static const _categoryUrl = 'https://webapi.115.com/category/get';
  static const _downloadUrl = 'https://webapi.115.com/files/download';
  static const _indexInfoUrl = 'https://webapi.115.com/files/index_info';
  static const _userInfoUrl = 'https://webapi.115.com/user/info';
  static const _navUrl = 'https://my.115.com/';
  static const _uploadInfoUrl = 'https://webapi.115.com/files/uploadinfo';
  static const _initUploadUrl = 'https://uplb.115.com/4.0/initupload.php';
  static const _ossTokenUrl = 'https://uplb.115.com/3.0/gettoken.php';
  // 转码安卓路：官方安卓 App 的视频接口，只认安卓绑定的会话——扫码
  // 已改绑 qandroid（一期），配套成立。web 路要 web 绑会话、我们没有，
  // 不做。取地址与播放必须用同一个 UA（Mozilla/5.0）。
  static const _videoPlayUrl = 'https://proapi.115.com/android/2.0/video/play';
  // 分页大小（2026-11-27 问题 6）：40 条/页时大文件夹要拉很多
  // 页才出齐，改 200 条/页（网页口实测可承受的量级，开源实现
  // 常用 200-1000）；hasMore/offset 都按本常量推导，自动跟随。
  static const _pageSize = 200;

  /// 登录过期三码：凭证无效 / 已退出 / 会话已退出。命中才算凭证失效；
  /// HTTP 405 是限频信号，不当凭证失效。
  static const _expiredErrnos = {40101032, 40101035, 40101037};

  /// 下载会话 Cookie 的形状：32 位 hex 名 = 32 位 hex 值。
  static final _downloadCookiePattern = RegExp(r'[0-9a-f]{32}=[0-9a-f]{32}');

  /// 登录世代：登录成功、判定过期各 +1。请求发出时记下世代，回来时
  /// 若世代已变，说明登录已经换过，旧请求的过期报错不许清掉新登录。
  int _sessionGeneration = 0;

  @override
  Future<QrLoginSession> startQrLogin(http.Client client) async {
    final response = await _get(
      client,
      Uri.parse(_qrTokenUrl),
      headers: {'User-Agent': _ua, 'Referer': _referer},
    );
    if (response.statusCode != 200) {
      throw CloudDriveException('115 二维码参数获取失败（HTTP ${response.statusCode}）');
    }
    final data = _jsonObject(response.body, '115 二维码参数')['data'];
    if (data is! Map<String, dynamic>) {
      throw CloudDriveException('115 二维码参数获取失败：返回格式不对');
    }
    final uid = _asString(data['uid']);
    if (uid.isEmpty) {
      throw CloudDriveException('115 二维码参数获取失败：缺少 uid');
    }
    // 二维码由 115 直接出图（web 通道的 qrcode 字段就是图片地址）；
    // 字段是 /scan/ 内容时才当二维码内容本地绘制，没有字段时用
    // qrcodeapi 的出图地址兜底。
    final qrcode = _asString(data['qrcode']);
    var qrContent = '';
    var qrImageUrl = '';
    if (qrcode.contains('/scan/')) {
      qrContent = qrcode;
    } else if (qrcode.isNotEmpty) {
      qrImageUrl = qrcode;
    } else {
      qrImageUrl = 'https://qrcodeapi.115.com/api/1.0/web/1.0/qrcode?uid=$uid';
    }
    return QrLoginSession(
      qrContent: qrContent,
      qrImageUrl: qrImageUrl,
      message: '请用 115 App 扫码确认',
      state: {
        'uid': uid,
        'time': _asString(data['time']),
        'sign': _asString(data['sign']),
      },
      expiresAt: DateTime.now().add(const Duration(seconds: 120)),
    );
  }

  @override
  Future<QrPollResult> pollQrLogin(
    http.Client client,
    QrLoginSession session,
  ) async {
    final uid = session.state['uid'] ?? '';
    final time = session.state['time'] ?? '';
    final sign = session.state['sign'] ?? '';
    final seconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final uri = Uri.parse(_qrStatusUrl).replace(
      queryParameters: {
        'uid': uid,
        'time': time,
        'sign': sign,
        '_': '$seconds.112',
      },
    );
    final response = await _get(
      client,
      uri,
      headers: {'User-Agent': _ua, 'Referer': _referer},
    );
    if (response.statusCode != 200) {
      return const QrPollResult(
        status: QrPollStatus.waiting,
        message: '等待 115 App 扫码确认',
      );
    }
    final root = _jsonObject(response.body, '115 扫码状态');
    final data = root['data'];
    if (data is! Map<String, dynamic>) {
      return const QrPollResult(
        status: QrPollStatus.waiting,
        message: '等待 115 App 扫码确认',
      );
    }
    // 按 data.status 数值判读：0 等待、1 已扫、2 已确认、-1 过期、
    // -2 取消。status 缺失时保留旧启发式（有 version 且没有 msg 视为
    // 已确认）兜底，避免个别返回形状没有 status 时卡死在等待态。
    final msg = _asString(data['msg']);
    final statusValue = data['status'];
    final status = statusValue == null ? null : _asInt(statusValue, 0);
    if (status == 2 || (status == null && data['version'] != null && msg.isEmpty)) {
      return _finishLogin(client, uid);
    }
    if (status == -1) {
      return const QrPollResult(
        status: QrPollStatus.expired,
        message: '二维码已过期，请重新获取',
      );
    }
    if (status == -2) {
      return const QrPollResult(
        status: QrPollStatus.failed,
        message: '扫码已取消，请重新获取二维码',
      );
    }
    return QrPollResult(
      status: status == 1 ? QrPollStatus.scanned : QrPollStatus.waiting,
      message: msg.isEmpty ? '等待 115 App 扫码确认' : msg,
    );
  }

  Future<QrPollResult> _finishLogin(http.Client client, String uid) async {
    final response = await _postForm(
      client,
      Uri.parse(_qrLoginUrl),
      {'account': uid},
      headers: {'User-Agent': _qrBindUa},
    );
    // 凭证在响应体 data.cookie（字符串或键值对象两种形状都认）；
    // 响应体没有时才退回 set-cookie 拼装兜底。
    var cookie = '';
    try {
      final root = _jsonObject(response.body, '115 扫码登录');
      final data = root['data'];
      if (data is Map<String, dynamic>) {
        final raw = data['cookie'];
        if (raw is String) {
          cookie = raw;
        } else if (raw is Map) {
          cookie = raw.entries
              .map((e) => '${e.key}=${e.value}')
              .join('; ');
        }
      }
    } catch (_) {
      // 响应体不是 JSON 时走 set-cookie 兜底。
    }
    if (cookie.isEmpty) {
      cookie = mergeCookieHeader('', response.headers['set-cookie']);
    }
    if (cookie.isEmpty) {
      return const QrPollResult(
        status: QrPollStatus.failed,
        message: '115 登录失败：服务器没有返回凭证',
      );
    }
    // 三件套校验：UID/CID/SEID 缺一不算登录成功（残缺 Cookie 存下来
    // 只会让后续接口全挂且报不出原因）。通过后规范化成固定键序。
    final normalized = normalizePan115Cookie(cookie);
    if (normalized == null) {
      final missing = missingPan115CookieKeys(cookie);
      return QrPollResult(
        status: QrPollStatus.failed,
        message: '115 登录失败：凭证不完整（缺少 ${missing.join('、')}），请重新扫码',
      );
    }
    // 落盘前验活：凭证被服务端判过期就不报成功；网络类失败（含限频
    // 405）不拦登录——Cookie 可能没事，后续请求会再判。
    final verdict = await _validateCookie(client, normalized);
    if (verdict == Pan115CookieVerdict.expired) {
      return const QrPollResult(
        status: QrPollStatus.failed,
        message: '115 登录失败：凭证已失效，请重新扫码',
      );
    }
    // 新登录成立：世代 +1，在途旧请求的过期报错从此清不掉这份登录。
    _sessionGeneration++;
    return QrPollResult(
      status: QrPollStatus.success,
      credentials: CloudCredentials(
        fields: {'cookie': normalized},
        savedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
      message: '115网盘登录成功',
    );
  }

  /// Cookie 验活（调 files/index_info）：结构化分类，不靠文案匹配。
  /// 传输层失败 / HTTP 405（限频）/ 408 / 429 / 5xx 归网络问题，
  /// Cookie 可能没事；过期三码与服务端明确拒绝才归凭证失效。
  /// 本方法只判读不清登录态（清不清由统一响应处理按世代决定）。
  Future<Pan115CookieVerdict> validateCookies(
    http.Client client,
    CloudCredentials credentials,
  ) => _validateCookie(client, credentials.fields['cookie'] ?? '');

  Future<Pan115CookieVerdict> _validateCookie(
    http.Client client,
    String cookie,
  ) async {
    if (cookie.isEmpty) return Pan115CookieVerdict.expired;
    http.Response response;
    try {
      response = await _get(
        client,
        Uri.parse(_indexInfoUrl),
        headers: {
          'User-Agent': _ua,
          'Referer': _referer,
          'Cookie': cookie,
        },
      );
    } catch (_) {
      return Pan115CookieVerdict.networkError;
    }
    final code = response.statusCode;
    if (code == 405 || code == 408 || code == 429 || code >= 500) {
      return Pan115CookieVerdict.networkError;
    }
    if (code != 200) return Pan115CookieVerdict.expired;
    try {
      final root = _jsonObject(response.body, '115 凭证校验');
      if (_stateOk(root)) return Pan115CookieVerdict.valid;
      return Pan115CookieVerdict.expired;
    } catch (_) {
      return Pan115CookieVerdict.networkError;
    }
  }

  bool _stateOk(Map<String, dynamic> root) {
    final state = root['state'];
    return state == true || state == 1 || state == '1' || state == 'true';
  }

  int? _errnoOf(Map<String, dynamic> root) {
    for (final key in ['errno', 'errNo', 'errcode']) {
      final value = root[key];
      if (value != null) return _asInt(value, -1);
    }
    return null;
  }

  /// 统一响应判读：state 为假时先分过期 / 限频 / 一般错误，再让调用方
  /// 解析 data。命中过期三码时按世代清登录态（世代已变则不清）。
  void _checkState(
    Map<String, dynamic> root, {
    required String cookieUsed,
    required int generation,
    required String what,
  }) {
    if (!root.containsKey('state') || _stateOk(root)) return;
    final errno = _errnoOf(root);
    if (errno != null && _expiredErrnos.contains(errno)) {
      _expireSession(cookieUsed, generation);
      throw CloudDriveException('115 登录已过期，请重新登录');
    }
    final message = _asString(
      root['error_msg'] ?? root['error'] ?? root['message'],
      errno == null ? '接口报错' : '接口报错（错误码 $errno）',
    );
    throw CloudDriveException('$what：$message');
  }

  void _expireSession(String cookieUsed, int generation) {
    // 世代对不上：登录已经换过，旧请求的过期报错不许清新登录。
    if (generation != _sessionGeneration) return;
    _sessionGeneration++;
    onSessionExpired?.call(id, cookieUsed);
  }

  void _throwIfRateLimited(http.Response response, String what) {
    if (response.statusCode == 405) {
      throw CloudDriveException('$what：请求太频繁，请稍后再试');
    }
  }

  Map<String, String> _authHeaders(CloudCredentials credentials) => {
    'User-Agent': _ua,
    'Referer': _referer,
    'Cookie': credentials.fields['cookie'] ?? '',
  };

  @override
  Future<CloudFolderPage> listFolder(
    http.Client client,
    CloudCredentials credentials,
    String folderId,
    int page,
  ) async {
    final offset = (page - 1) * _pageSize;
    final uri = Uri.parse(_filesUrl).replace(
      queryParameters: {
        'aid': '1',
        'cid': folderId,
        'o': 'file_name',
        'asc': '1',
        'offset': '$offset',
        'show_dir': '1',
        'limit': '$_pageSize',
        'format': 'json',
        'natsort': '1',
      },
    );
    final generation = _sessionGeneration;
    final cookieUsed = credentials.fields['cookie'] ?? '';
    final response = await _get(client, uri, headers: _authHeaders(credentials));
    _throwIfRateLimited(response, '115 文件列表获取失败');
    if (response.statusCode != 200) {
      throw CloudDriveException('115 文件列表获取失败（HTTP ${response.statusCode}）');
    }
    final root = _jsonObject(response.body, '115 文件列表');
    _checkState(
      root,
      cookieUsed: cookieUsed,
      generation: generation,
      what: '115 文件列表获取失败',
    );
    final data = root['data'];
    if (data is! List) {
      throw CloudDriveException('115 文件列表获取失败：返回格式不对');
    }
    final files = <CloudDriveFile>[];
    for (final item in data) {
      if (item is! Map<String, dynamic>) continue;
      files.add(_parseItem(item));
    }
    final total = _asInt(root['count'], -1);
    final hasMore = total >= 0
        ? offset + files.length < total
        : files.length >= _pageSize;
    return CloudFolderPage(files: files, hasMore: hasMore, total: total);
  }

  CloudDriveFile _parseItem(Map<String, dynamic> item) {
    final fid = _asString(item['fid']);
    final cid = _asString(item['cid']);
    final isFolder = fid.isEmpty;
    final name = _asString(item['n']).replaceAll('|', ' ');
    final size = _asInt(item['s']);
    final pickcode = _asString(item['pc']);
    final duration = item['play_long'] is num
        ? (item['play_long'] as num).toInt()
        : (item['duration'] is num ? (item['duration'] as num).toInt() : null);
    final thumb = _asString(item['thumb']);
    final kind = classifyCloudFile(name: name, isFolder: isFolder);
    return CloudDriveFile(
      id: isFolder ? cid : fid,
      name: name,
      isFolder: isFolder,
      kind: kind,
      sizeBytes: size,
      modifiedMs: _asInt(item['t']) * 1000,
      durationSeconds: duration,
      thumbnailUrl: thumb,
      extra: {if (pickcode.isNotEmpty) 'pickcode': pickcode},
    );
  }

  @override
  Future<List<CloudDriveFile>> search(
    http.Client client,
    CloudCredentials credentials,
    String keyword,
    String folderId,
  ) async {
    final uri = Uri.parse('https://webapi.115.com/files/search').replace(
      queryParameters: {
        'search_value': keyword,
        'aid': '1',
        'cid': folderId,
        'o': 'file_name',
        'asc': '1',
        'offset': '0',
        'limit': '$_pageSize',
        'format': 'json',
      },
    );
    final generation = _sessionGeneration;
    final cookieUsed = credentials.fields['cookie'] ?? '';
    final response = await _get(client, uri, headers: _authHeaders(credentials));
    _throwIfRateLimited(response, '115 搜索失败');
    if (response.statusCode != 200) {
      throw CloudDriveException('115 搜索失败（HTTP ${response.statusCode}）');
    }
    final root = _jsonObject(response.body, '115 搜索');
    _checkState(
      root,
      cookieUsed: cookieUsed,
      generation: generation,
      what: '115 搜索失败',
    );
    final data = root['data'];
    if (data is! List) return const [];
    return [
      for (final item in data)
        if (item is Map<String, dynamic>) _parseItem(item),
    ];
  }

  static const _addFolderUrl = 'https://webapi.115.com/files/add';
  static const _moveFileUrl = 'https://webapi.115.com/files/move';

  /// 建夹：POST webapi.115.com/files/add，表单 pid（父目录
  /// cid）+ cname（文件夹名），回包顶层带新文件夹的 cid
  /// （115 网页端与公开实现 p115client 的同一接口）。
  @override
  Future<CloudDriveFile> createFolder(
    http.Client client,
    CloudCredentials credentials,
    String parentId,
    String name,
  ) async {
    final generation = _sessionGeneration;
    final cookieUsed = credentials.fields['cookie'] ?? '';
    final response = await _postForm(
      client,
      Uri.parse(_addFolderUrl),
      {'pid': parentId, 'cname': name},
      headers: _authHeaders(credentials),
    );
    _throwIfRateLimited(response, '115 创建文件夹失败');
    if (response.statusCode != 200) {
      throw CloudDriveException('115 创建文件夹失败（HTTP ${response.statusCode}）');
    }
    final root = _jsonObject(response.body, '115 创建文件夹');
    _checkState(
      root,
      cookieUsed: cookieUsed,
      generation: generation,
      what: '115 创建文件夹失败',
    );
    var cid = _asString(root['cid']);
    if (cid.isEmpty && root['data'] is Map<String, dynamic>) {
      cid = _asString((root['data'] as Map<String, dynamic>)['cid']);
    }
    if (cid.isEmpty) {
      throw CloudDriveException('115 创建文件夹失败：没有返回新文件夹 id');
    }
    return CloudDriveFile(
      id: cid,
      name: name,
      isFolder: true,
      kind: CloudFileKind.folder,
    );
  }

  /// 移动：POST webapi.115.com/files/move，表单 pid（目标
  /// 文件夹 cid）+ fid（文件 id）+ move_proid（空串，网页端
  /// 同口径）。只移动本文件一个，不批量、不改名。
  @override
  Future<void> moveFile(
    http.Client client,
    CloudCredentials credentials,
    CloudDriveFile file,
    String targetFolderId, {
    String? targetFolderPath,
  }) async {
    final generation = _sessionGeneration;
    final cookieUsed = credentials.fields['cookie'] ?? '';
    final response = await _postForm(
      client,
      Uri.parse(_moveFileUrl),
      {'pid': targetFolderId, 'fid': file.id, 'move_proid': ''},
      headers: _authHeaders(credentials),
    );
    _throwIfRateLimited(response, '115 移动文件失败');
    if (response.statusCode != 200) {
      throw CloudDriveException('115 移动文件失败（HTTP ${response.statusCode}）');
    }
    final root = _jsonObject(response.body, '115 移动文件');
    _checkState(
      root,
      cookieUsed: cookieUsed,
      generation: generation,
      what: '115 移动文件失败',
    );
  }

  @override
  Future<CloudDirectLink> directLink(
    http.Client client,
    CloudCredentials credentials,
    CloudDriveFile file,
  ) async {
    var pickcode = file.extra['pickcode'] ?? '';
    if (pickcode.isEmpty) {
      pickcode = await _fetchPickcode(client, credentials, file.id);
    }
    if (pickcode.isEmpty) {
      throw CloudDriveException('115 取直链失败：没有拿到文件提取码');
    }
    // 现行取链路（p115client 的 download_url_web）：POST files/download，
    // 请求体 {"pickcode": ...} 经 m115 加密作 data 字段（不传 dl——
    // dl≠0 返回的是一次性 302 地址），取链 UA 置空。响应三层剥壳：
    // 外层 AES-128-CBC + LZ4、data 字段 RSA 解密、取扁平结构 file_url
    // （{fid:{url:{url}}} 嵌套结构是 App 接口的形状，只作兜底）。
    final generation = _sessionGeneration;
    final cookieUsed = credentials.fields['cookie'] ?? '';
    final encrypted = m115RsaEncrypt(
      utf8.encode(JsonUtils.encode({'pickcode': pickcode})),
    );
    final response = await _postForm(
      client,
      Uri.parse(_downloadUrl),
      {'data': encrypted},
      headers: {'User-Agent': '', 'Cookie': cookieUsed},
    );
    _throwIfRateLimited(response, '115 取直链失败');
    if (response.statusCode != 200) {
      throw CloudDriveException('115 取直链失败（HTTP ${response.statusCode}）');
    }
    // 下载会话 Cookie：Set-Cookie 里 32 位 hex=32 位 hex 的那一对，
    // 有多个取最后一个；只取这一对，不带账号 Cookie。
    String? downloadCookie;
    final setCookie = response.headers['set-cookie'];
    if (setCookie != null) {
      for (final match in _downloadCookiePattern.allMatches(setCookie)) {
        downloadCookie = match.group(0);
      }
    }
    final Uint8List plainBytes;
    try {
      plainBytes = m115ContentMaybeDecrypt(response.bodyBytes);
    } catch (_) {
      throw CloudDriveException('115 取直链失败：响应解密失败');
    }
    final root = _jsonObject(utf8.decode(plainBytes), '115 取直链');
    _checkState(
      root,
      cookieUsed: cookieUsed,
      generation: generation,
      what: '115 取直链失败',
    );
    final rawData = root['data'];
    Map<String, dynamic> dataObj;
    if (rawData is String) {
      try {
        final decoded = JsonUtils.parse(utf8.decode(m115RsaDecrypt(rawData)));
        if (decoded is! Map<String, dynamic>) {
          throw const FormatException('data 不是对象');
        }
        dataObj = decoded;
      } catch (_) {
        throw CloudDriveException('115 取直链失败：下载链接解析失败');
      }
    } else if (rawData is Map<String, dynamic>) {
      dataObj = rawData;
    } else {
      throw CloudDriveException('115 取直链失败：返回格式不对');
    }
    // 扁平结构优先，嵌套结构（App 接口形状）兜底。
    Map<String, dynamic>? entry;
    for (final value in dataObj.values) {
      if (value is Map<String, dynamic>) {
        entry = value;
        break;
      }
    }
    var url = _asString(dataObj['file_url']);
    if (url.isEmpty) {
      final nested = entry?['url'];
      if (nested is Map<String, dynamic>) url = _asString(nested['url']);
    }
    if (url.isEmpty) {
      throw CloudDriveException('115 取直链失败：服务器没有返回下载链接');
    }
    // 直链请求头契约（按 URL 的 f 参数）：取链 UA 是空，播放器必须
    // 同样发空 UA；f=3（或没给 f 时保守起见）才带下载会话 Cookie，
    // 且只带那一对——账号 Cookie 绝不发给 CDN。
    final query = Uri.tryParse(url)?.queryParameters ?? const {};
    final linkF = int.tryParse(query['f'] ?? '');
    final expiresAtMs = (int.tryParse(query['t'] ?? '') ?? 0) * 1000;
    final headers = <String, String>{'User-Agent': ''};
    if ((linkF == null || linkF == 3) && downloadCookie != null) {
      headers['Cookie'] = downloadCookie;
    }
    return CloudDirectLink(
      url: url,
      headers: headers,
      downloadCookie: downloadCookie,
      expiresAtMs: expiresAtMs,
      linkF: linkF,
      fetchUserAgent: '',
    );
  }

  Future<String> _fetchPickcode(
    http.Client client,
    CloudCredentials credentials,
    String fid,
  ) async {
    final uri = Uri.parse(_categoryUrl).replace(
      queryParameters: {'cid': fid},
    );
    final response = await _get(client, uri, headers: _authHeaders(credentials));
    if (response.statusCode != 200) return '';
    final root = _jsonObject(response.body, '115 文件信息');
    final pickcode = _asString(root['pick_code']);
    if (pickcode.isNotEmpty) return pickcode;
    // 文件夹 id 误传时返回的是夹内列表，取第一条的文件 id 再取一次。
    final data = root['data'];
    if (data is List && data.isNotEmpty) {
      final first = data.first;
      if (first is Map<String, dynamic>) {
        final innerFid = _asString(first['fid']);
        if (innerFid.isNotEmpty && innerFid != fid) {
          return _fetchPickcode(client, credentials, innerFid);
        }
      }
    }
    return '';
  }

  /// 账号信息：先走 my.115.com 的 nav 接口（115 网页版自己用的，
  /// user_id/昵称/头像/VIP 到期都在 data 里），解析不出再走
  /// webapi 的 user/info 备路。两路都拿不到才报错。
  Future<Pan115AccountInfo> accountInfo(
    http.Client client,
    CloudCredentials credentials,
  ) async {
    try {
      final response = await _get(
        client,
        Uri.parse(_navUrl).replace(
          queryParameters: {'ct': 'ajax', 'ac': 'nav'},
        ),
        headers: _authHeaders(credentials),
      );
      if (response.statusCode == 200) {
        final info = _parseAccountInfo(
          _jsonObject(response.body, '115 账号信息'),
        );
        if (info != null) return info;
      }
    } catch (_) {
      // 主路任何失败（网络/限频/返回不是 JSON/字段缺失）都往下试备路；
      // 凭证真过期的话备路的统一判读会给出过期报错并清登录态。
    }
    final generation = _sessionGeneration;
    final cookieUsed = credentials.fields['cookie'] ?? '';
    final response = await _get(
      client,
      Uri.parse(_userInfoUrl),
      headers: _authHeaders(credentials),
    );
    _throwIfRateLimited(response, '115 账号信息获取失败');
    if (response.statusCode != 200) {
      throw CloudDriveException('115 账号信息获取失败（HTTP ${response.statusCode}）');
    }
    final root = _jsonObject(response.body, '115 账号信息');
    _checkState(
      root,
      cookieUsed: cookieUsed,
      generation: generation,
      what: '115 账号信息获取失败',
    );
    final info = _parseAccountInfo(root);
    if (info == null) {
      throw CloudDriveException('115 账号信息获取失败：未获取到用户信息');
    }
    return info;
  }

  /// 从用户信息返回里宽容解析：data 下和顶层都找，字段名多候选。
  /// 昵称/头像/user_id 三者全空才算没拿到（转码只需要 user_id，
  /// 只有 user_id 也认）。
  Pan115AccountInfo? _parseAccountInfo(Map<String, dynamic> root) {
    final data = root['data'];
    final map = data is Map<String, dynamic> ? data : root;
    String pick(List<String> keys) {
      for (final key in keys) {
        final value = _asString(map[key]);
        if (value.isNotEmpty) return value;
      }
      return '';
    }

    final nickname = pick(['user_name', 'nick_name', 'username', 'user_nick_name']);
    var avatar = pick(['face', 'avatar', 'userface']);
    if (avatar.startsWith('//')) avatar = 'https:$avatar';
    final userId = pick(['user_id', 'uid']);
    if (nickname.isEmpty && avatar.isEmpty && userId.isEmpty) return null;
    final forever = map['forever'];
    return Pan115AccountInfo(
      userId: userId,
      nickname: nickname,
      avatarUrl: avatar,
      vipExpireSeconds: _asInt(map['expire']),
      vipForever: forever == true || forever == 1 || forever == '1',
    );
  }

  /// 容量信息（files/index_info 的 space_info）。
  Future<Pan115SpaceInfo> spaceInfo(
    http.Client client,
    CloudCredentials credentials,
  ) async {
    final generation = _sessionGeneration;
    final cookieUsed = credentials.fields['cookie'] ?? '';
    final response = await _get(
      client,
      Uri.parse(_indexInfoUrl),
      headers: _authHeaders(credentials),
    );
    _throwIfRateLimited(response, '115 容量信息获取失败');
    if (response.statusCode != 200) {
      throw CloudDriveException('115 容量信息获取失败（HTTP ${response.statusCode}）');
    }
    final root = _jsonObject(response.body, '115 容量信息');
    _checkState(
      root,
      cookieUsed: cookieUsed,
      generation: generation,
      what: '115 容量信息获取失败',
    );
    final data = root['data'];
    final space = data is Map<String, dynamic> ? data['space_info'] : null;
    int sizeOf(Object? node) =>
        node is Map<String, dynamic> ? _asInt(node['size']) : 0;
    final spaceMap = space is Map<String, dynamic> ? space : null;
    final total = sizeOf(spaceMap?['all_total']);
    if (total <= 0) {
      throw CloudDriveException('115 容量信息获取失败：服务器没有返回容量');
    }
    return Pan115SpaceInfo(
      totalBytes: total,
      usedBytes: sizeOf(spaceMap?['all_use']),
      remainBytes: sizeOf(spaceMap?['all_remain']),
    );
  }

  /// 转码播放地址（安卓路，兜底用）：POST proapi 的
  /// android/2.0/video/play，请求体 {pickcode, user_id} 经 m115 加密
  /// 作 data 字段（与取直链同套加密）；响应同套剥壳，data 是 RSA
  /// 密文字符串，解开后 video_url 按 height 取最高档，再拼 &id={fid}。
  /// state 为假时只有 errno 409 也要解 data（服务端在 409 时仍给
  /// 地址）；video_url 为空时：有 queue_url 是正在转码、没有就是
  /// 没有转码版本，两种都如实报错，不假装能播。
  /// 播放契约与直链同规矩：播放 UA 必须与取地址 UA 一致
  /// （Mozilla/5.0）；f=3 时带响应 Set-Cookie 里那对下载会话 Cookie。
  Future<CloudDirectLink> transcodeLink(
    http.Client client,
    CloudCredentials credentials,
    CloudDriveFile file,
  ) async {
    var pickcode = file.extra['pickcode'] ?? '';
    if (pickcode.isEmpty) {
      pickcode = await _fetchPickcode(client, credentials, file.id);
    }
    if (pickcode.isEmpty) {
      throw CloudDriveException('115 取转码地址失败：没有拿到文件提取码');
    }
    final info = await accountInfo(client, credentials);
    if (info.userId.isEmpty) {
      throw CloudDriveException('115 取转码地址失败：没能拿到账号信息，请重试');
    }
    final userIdNumber = int.tryParse(info.userId);
    final encrypted = m115RsaEncrypt(
      utf8.encode(
        JsonUtils.encode({
          'pickcode': pickcode,
          'user_id': userIdNumber ?? info.userId,
        }),
      ),
    );
    final generation = _sessionGeneration;
    final cookieUsed = credentials.fields['cookie'] ?? '';
    final response = await _postForm(
      client,
      Uri.parse(_videoPlayUrl),
      {'data': encrypted},
      headers: {'User-Agent': pan115TranscodeUserAgent, 'Cookie': cookieUsed},
    );
    _throwIfRateLimited(response, '115 取转码地址失败');
    if (response.statusCode != 200) {
      throw CloudDriveException('115 取转码地址失败（HTTP ${response.statusCode}）');
    }
    String? downloadCookie;
    final setCookie = response.headers['set-cookie'];
    if (setCookie != null) {
      for (final match in _downloadCookiePattern.allMatches(setCookie)) {
        downloadCookie = match.group(0);
      }
    }
    final Uint8List plainBytes;
    try {
      plainBytes = m115ContentMaybeDecrypt(response.bodyBytes);
    } catch (_) {
      throw CloudDriveException('115 取转码地址失败：响应解密失败');
    }
    final root = _jsonObject(utf8.decode(plainBytes), '115 取转码地址');
    if (!_stateOk(root) && _errnoOf(root) != 409) {
      // 过期三码在这里面会被判成过期并清登录态，其余按接口报错抛。
      _checkState(
        root,
        cookieUsed: cookieUsed,
        generation: generation,
        what: '115 取转码地址失败',
      );
      throw CloudDriveException('115 取转码地址失败：接口报错');
    }
    final rawData = root['data'];
    if (rawData is! String) {
      throw CloudDriveException('115 取转码地址失败：服务器没有返回转码地址');
    }
    Map<String, dynamic> dataObj;
    try {
      final decoded = JsonUtils.parse(utf8.decode(m115RsaDecrypt(rawData)));
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('data 不是对象');
      }
      dataObj = decoded;
    } catch (_) {
      throw CloudDriveException('115 取转码地址失败：转码地址解析失败');
    }
    return buildPan115TranscodeLink(
      dataObj,
      fileId: file.id,
      downloadCookie: downloadCookie,
    );
  }

}
