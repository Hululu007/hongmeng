part of 'cloud_provider_139.dart';

class Yun139Provider implements CloudDriveProvider {
  Yun139Provider({Yun139DeviceInfo? fixedDevice})
    : _fixedDevice = fixedDevice;

  /// 测试用固定设备（不随机，请求头可断言）。
  final Yun139DeviceInfo? _fixedDevice;

  Yun139DeviceInfo? _deviceCache;

  Yun139DeviceInfo get _device =>
      _deviceCache ??= _fixedDevice ?? Yun139DeviceInfo.generate();

  @override
  String get id => 'yun139';
  @override
  String get displayName => '移动云盘';
  @override
  String get appName => '移动云盘 App';
  @override
  String get rootFolderId => '/';

  @override
  void Function(String providerId, CloudCredentials credentials)?
  onCredentialsRefreshed;

  @override
  void Function(String providerId, String expiredCookie)? onSessionExpired;

  /// 短信通道记忆（登录按发短信时的通道提交，30 分钟过期）。
  String _smsPhone = '';
  Yun139SmsMode _smsMode = Yun139SmsMode.noSlider;
  DateTime? _smsAt;

  /// 分页游标缓存：`<Authorization>|<文件夹>` → 每页的游标（源头 gWt 语义）。
  final Map<String, List<String>> _pageCursors = {};

  void _rememberSms(String phone, Yun139SmsMode mode) {
    _smsPhone = phone;
    _smsMode = mode;
    _smsAt = DateTime.now();
  }

  void _clearSmsMemory() {
    _smsPhone = '';
    _smsAt = null;
  }

  Yun139SmsMode _smsModeFor(String phone) {
    final at = _smsAt;
    if (_smsPhone != phone || at == null) return Yun139SmsMode.noSlider;
    if (DateTime.now().difference(at) > _smsModeTtl) {
      return Yun139SmsMode.noSlider;
    }
    return _smsMode;
  }

  // -------------------------------------------------------------------------
  // 扫码登录：移动云盘没有，诚实抛错（登录中心走短信方法）。
  // 异步接口必须异步失败：同步抛错会在调用方 await 之前炸开，
  // expectLater/then 链都接不住。
  @override
  Future<QrLoginSession> startQrLogin(http.Client client) async {
    throw UnsupportedError('移动云盘没有扫码登录，请用手机号+短信验证码登录');
  }

  @override
  Future<QrPollResult> pollQrLogin(
    http.Client client,
    QrLoginSession session,
  ) async {
    throw UnsupportedError('移动云盘没有扫码登录，请用手机号+短信验证码登录');
  }

  // -------------------------------------------------------------------------
  // 请求头（四组，端点各异，照源头逐项写）
  // -------------------------------------------------------------------------

  Map<String, String> _plainHeaders(Yun139DeviceInfo device) => {
    'x-NationCode': '+86',
    'x-yun-net-type': '1',
    'x-yun-user-agent': device.userAgent,
    'Connection': 'keep-alive',
    'x-NetType': '1',
    'x-DeviceInfo': device.deviceInfo,
    'x-yun-client-info': device.deviceInfo,
    'x-yun-app-channel': _appChannel,
    'x-huawei-channelSrc': _appChannel,
    'Content-Type': 'application/json; charset=utf-8',
    'x-MM-Source': '000',
    'Accept-Language': 'zh-CN',
    'x-SvcType': '1',
  };

  /// 免滑块通道头：设备串里的 `|000|0|` 改 `|032|0|`，UA 里的 `-000`
  /// 改 `-032`，加 `hcy-cool-flag` 与 okhttp UA。
  Map<String, String> _noSliderHeaders(Yun139DeviceInfo device) {
    final deviceInfo = device.deviceInfo.replaceAll('|000|0|', '|032|0|');
    final userAgent = device.userAgent.replaceAll('-000', '-032');
    return {
      ..._plainHeaders(device),
      'x-DeviceInfo': deviceInfo,
      'x-yun-client-info': deviceInfo,
      'x-yun-user-agent': userAgent,
      'x-MM-Source': '032',
      'hcy-cool-flag': '1',
      'User-Agent': 'okhttp/4.12.0',
    };
  }

  Map<String, String> _refreshHeaders(
    CloudCredentials credentials,
    Yun139DeviceInfo device,
  ) => {
    'Content-Type': 'application/json; charset=UTF-8',
    'x-yun-api-version': 'v1',
    'x-yun-net-type': '1',
    'x-yun-client-info': device.deviceInfo,
    'x-yun-svc-type': '1',
    'x-yun-module-type': '100',
    'x-yun-device-id': device.deviceInfo,
    'x-yun-user-agent': device.userAgent,
    'x-yun-app-channel': _appChannel,
    'Accept-Language': 'zh-CN',
    'x-yun-uni': credentials.fields['x-yun-uni'] ?? '',
    'Authorization': credentials.fields['authorization'] ?? '',
  };

  Map<String, String> _listHeaders(
    CloudCredentials credentials,
    Yun139DeviceInfo device,
  ) => {
    'Content-Type': 'application/json; charset=UTF-8',
    'x-yun-api-version': 'v2',
    'Connection': 'keep-alive',
    'x-yun-net-type': '1',
    'x-yun-client-info': device.deviceInfo,
    'x-yun-svc-type': '1',
    'x-yun-module-type': '100',
    'x-yun-device-id': device.deviceInfo,
    'x-yun-user-agent': device.userAgent,
    'x-yun-app-channel': _appChannel,
    'Accept-Language': 'zh-CN',
    'x-yun-uni': credentials.fields['x-yun-uni'] ?? '',
    'Authorization': credentials.fields['authorization'] ?? '',
  };

  Map<String, String> _downloadHeaders(
    CloudCredentials credentials,
    Yun139DeviceInfo device,
  ) => {
    'Content-Type': 'application/json; charset=UTF-8',
    'x-yun-url-type': '1',
    'x-yun-api-version': 'v1',
    'x-yun-net-type': '1',
    'x-yun-user-agent': device.userAgent,
    'x-yun-client-info': device.deviceInfo,
    'x-yun-app-channel': _appChannel,
    'x-huawei-channelSrc': _appChannel,
    'Accept-Language': 'zh-CN',
    'x-yun-uni': credentials.fields['x-yun-uni'] ?? '',
    'Authorization': credentials.fields['authorization'] ?? '',
  };

  // -------------------------------------------------------------------------
  // 请求小件
  // -------------------------------------------------------------------------

  /// 明文 JSON POST：非 2xx 或非 JSON 对象时抛 [CloudDriveException]。
  Future<Map<String, dynamic>> _postJsonMap(
    http.Client client,
    String url,
    Map<String, dynamic> body,
    Map<String, String> headers,
    String what, {
    Duration timeout = _authTimeout,
  }) async {
    final response = await client
        .post(
          Uri.parse(url),
          headers: headers,
          body: JsonUtils.encode(body),
        )
        .timeout(timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw CloudDriveException('$what请求失败：${response.statusCode}');
    }
    return _jsonObject(response.body, what);
  }

  /// 加密信封 POST：请求体是信封密文字符串，响应体解密后再解析 JSON。
  /// HTTP 失败抛 [CloudDriveException]（不回落）；解密/解析失败抛
  /// [_ProtocolError]（短信流程里回落普通通道）。
  Future<Map<String, dynamic>> _postEncrypted(
    http.Client client,
    String url,
    Map<String, dynamic> body,
    Map<String, String> headers,
    String what,
  ) async {
    final payload = yun139ApiEnvelopeEncrypt(JsonUtils.encode(body), _apiEnvelopeKey);
    final response = await client
        .post(Uri.parse(url), headers: headers, body: payload)
        .timeout(_authTimeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw CloudDriveException('$what请求失败：${response.statusCode}');
    }
    try {
      final plain = yun139ApiEnvelopeDecrypt(response.body, _apiEnvelopeKey);
      return _jsonObject(plain, what);
    } on FormatException catch (e) {
      throw _ProtocolError('$what响应无法解密：$e');
    } on CloudDriveException {
      throw _ProtocolError('$what响应格式异常');
    }
  }

  // -------------------------------------------------------------------------
  // 短信验证码
  // -------------------------------------------------------------------------

  String _validatePhone(String rawPhone) {
    final phone = rawPhone.trim();
    if (!RegExp(r'^1\d{10}$').hasMatch(phone)) {
      throw CloudDriveException('请输入正确的移动手机号');
    }
    return phone;
  }

  /// 发短信：先免滑块通道，风控/协议对不上时落普通通道；普通通道
  /// 触发风控时返回滑块页地址，不抛错（界面打开内嵌页完成滑块）。
  Future<Yun139SmsResult> sendSms(http.Client client, String rawPhone) async {
    final phone = _validatePhone(rawPhone);
    final device = _device;
    try {
      final result = await _sendSmsNoSlider(client, phone, device);
      _rememberSms(phone, Yun139SmsMode.noSlider);
      return result;
    } on _NeedsSlider {
      // 落普通通道。
    } on _ProtocolError {
      // 协议对不上，落普通通道。
    }
    final result = await _sendSmsSlider(client, phone, device);
    _rememberSms(phone, Yun139SmsMode.slider);
    return result;
  }

  Future<Yun139SmsResult> _sendSmsNoSlider(
    http.Client client,
    String phone,
    Yun139DeviceInfo device,
  ) async {
    final headers = _noSliderHeaders(device);
    // 预验证：结果不用，只确认通道通畅。
    await _postEncrypted(client, _smsUrl, {
      'clientType': '414',
      'mode': '0',
      'phoneNumber': phone,
      'random': _randomLetters(6),
      'reqType': '3',
    }, headers, '移动云盘免滑块预验证');
    final verify = await _postEncrypted(client, _verifyUrl, {
      'account': phone,
      'type': '2',
    }, headers, '移动云盘免滑块验证');
    if (_isRisk(verify)) throw const _NeedsSlider();
    final data = verify['data'];
    final puzzleLeft = data is Map ? _asString(data['puzzleLeft']) : '';
    if (puzzleLeft.isEmpty) {
      if (!_isSuccess(verify) && _hasMessage(verify)) {
        throw CloudDriveException(_messageOf(verify, '移动云盘免滑块验证失败'));
      }
      throw _ProtocolError('移动云盘免滑块接口未返回 puzzleLeft');
    }
    String puzzlePlain;
    try {
      puzzlePlain = yun139ApiEnvelopeDecrypt(puzzleLeft, _puzzleKey);
    } catch (e) {
      throw _ProtocolError('移动云盘免滑块校验数据无法解密：$e');
    }
    final puzzleCode = yun139ApiEnvelopeEncrypt(puzzlePlain, _puzzleKey);
    final sent = await _postEncrypted(client, _smsUrl, {
      'clientType': '414',
      'mode': '0',
      'phoneNumber': phone,
      'puzzleVerfycode': puzzleCode,
      'random': _randomLetters(6),
      'reqType': '3',
    }, headers, '移动云盘免滑块验证码发送');
    if (_isSuccess(sent)) {
      return Yun139SmsResult(
        phone: phone,
        mode: Yun139SmsMode.noSlider,
        message: _messageOf(sent, '验证码已发送'),
      );
    }
    if (_isRisk(sent)) throw const _NeedsSlider();
    throw CloudDriveException(_messageOf(sent, '移动云盘验证码发送失败'));
  }

  Future<Yun139SmsResult> _sendSmsSlider(
    http.Client client,
    String phone,
    Yun139DeviceInfo device,
  ) async {
    final result = await _postJsonMap(client, _smsUrl, {
      'clientType': '414',
      'mode': '0',
      'phoneNumber': phone,
      'random': 'pcpuzh',
      'reqType': '3',
    }, _plainHeaders(device), '移动云盘验证码发送');
    if (result['success'] == true) {
      return Yun139SmsResult(
        phone: phone,
        mode: Yun139SmsMode.slider,
        message: _messageOf(result, '验证码已发送'),
      );
    }
    final data = result['data'];
    final captchaType = data is Map ? _asInt(data['captchaType']) : 0;
    if (result['code']?.toString() == '200059554' || captchaType == 2) {
      return Yun139SmsResult(
        phone: phone,
        mode: Yun139SmsMode.slider,
        message: _messageOf(result, '需要完成滑块验证，完成后等待短信验证码'),
        requiresCaptcha: true,
        captchaUrl: yun139CaptchaUrl(phone, device),
        sliderHeaders: yun139SliderLoginHeaders(),
      );
    }
    throw CloudDriveException(_messageOf(result, '移动云盘验证码发送失败'));
  }

  // -------------------------------------------------------------------------
  // 短信验证码登录
  // -------------------------------------------------------------------------

  /// 只取滑块头里的三个键（其余键不透传，与源头 bRt 一致）。
  Map<String, String> _filterSliderHeaders(Map<String, String> headers) {
    const wanted = ['x-DeviceInfo', 'x-yun-client-info', 'x-NationCode'];
    final result = <String, String>{};
    for (final key in wanted) {
      final value = headers[key] ?? headers[key.toLowerCase()] ?? '';
      if (value.trim().isNotEmpty) result[key] = value.trim();
    }
    return result;
  }

  /// 用短信验证码登录。带滑块头、或发短信时走的是普通通道时，走
  /// 滑块通道登录；否则走免滑块通道。成功返回可直接存入
  /// [CloudCredentialStore] 的凭证。
  Future<CloudCredentials> loginWithSms(
    http.Client client,
    String rawPhone,
    String rawCode, {
    Map<String, String> sliderHeaders = const {},
  }) async {
    final phone = _validatePhone(rawPhone);
    final code = rawCode.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      throw CloudDriveException('请输入 6 位短信验证码');
    }
    final device = _device;
    final filtered = _filterSliderHeaders(sliderHeaders);
    final useSlider =
        filtered.isNotEmpty || _smsModeFor(phone) == Yun139SmsMode.slider;
    final Map<String, dynamic> loginData;
    if (useSlider) {
      loginData = await _loginSlider(client, phone, code, device, filtered);
    } else {
      loginData = await _loginNoSlider(client, phone, code, device);
    }
    final token = _asString(loginData['token']).isNotEmpty
        ? _asString(loginData['token'])
        : _asString(loginData['authToken']);
    final userDomainId = _asString(loginData['userDomainId']);
    final account = _asString(loginData['account']).isNotEmpty
        ? _asString(loginData['account'])
        : phone;
    if (token.isEmpty || userDomainId.isEmpty) {
      throw CloudDriveException('移动云盘登录成功但缺少 token 或 userDomainId');
    }
    _clearSmsMemory();
    final authorization =
        'Basic ${base64Encode(utf8.encode('mobile:$phone:$token'))}';
    final expireTime = _asString(loginData['expireTime']);
    return CloudCredentials(
      fields: {
        'authorization': authorization,
        'x-yun-uni': userDomainId,
        'user_domain_id': userDomainId,
        'token': token,
        'phone': phone,
        'account': account,
        'device_info': device.deviceInfo,
        'device_user_agent': device.userAgent,
        'token_expire_time': expireTime,
      },
      savedAtMs: DateTime.now().millisecondsSinceEpoch,
      label: _maskPhone(phone),
    );
  }

  Map<String, dynamic> _loginBody(String phone, String code) => {
    'clienttype': '414',
    'cpid': '58',
    'dycpwd': code,
    'extInfo': {'ifOpenAccount': '1'},
    'loginMode': '1',
    'msisdn': phone,
    'pintype': '8',
    'version': _loginVersion,
  };

  Future<Map<String, dynamic>> _loginSlider(
    http.Client client,
    String phone,
    String code,
    Yun139DeviceInfo device,
    Map<String, String> sliderHeaders,
  ) async {
    final result = await _postJsonMap(
      client,
      _loginUrl,
      _loginBody(phone, code),
      {..._plainHeaders(device), ...sliderHeaders},
      '移动云盘登录',
    );
    final data = result['data'];
    if (result['success'] != true || data is! String) {
      throw CloudDriveException(_messageOf(result, '移动云盘登录失败'));
    }
    try {
      final plain = yun139SliderLoginDecrypt(data, _sliderLoginKey);
      return _jsonObject(plain, '移动云盘登录数据');
    } catch (e) {
      throw CloudDriveException('移动云盘滑块登录数据无法解密：$e');
    }
  }

  Future<Map<String, dynamic>> _loginNoSlider(
    http.Client client,
    String phone,
    String code,
    Yun139DeviceInfo device,
  ) async {
    final headers = _noSliderHeaders(device)..remove('hcy-cool-flag');
    final payload = yun139LoginPayloadEncrypt(
      JsonUtils.encode(_loginBody(phone, code)),
      _noSliderLoginKey,
    );
    final response = await client
        .post(Uri.parse(_loginUrl), headers: headers, body: payload)
        .timeout(_authTimeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw CloudDriveException('移动云盘登录请求失败：${response.statusCode}');
    }
    final Map<String, dynamic> result;
    try {
      result = _jsonObject(response.body, '移动云盘登录');
    } catch (_) {
      throw _ProtocolError('移动云盘免滑块登录响应格式异常');
    }
    final data = result['data'];
    if (!_isSuccess(result) || data == null) {
      throw CloudDriveException(_messageOf(result, '移动云盘登录失败'));
    }
    try {
      final plain = yun139LoginPayloadDecrypt(
        _asString(data),
        _noSliderLoginKey,
      );
      return _jsonObject(plain, '移动云盘登录数据');
    } catch (e) {
      throw _ProtocolError('移动云盘免滑块登录数据无法解密：$e');
    }
  }

  String _maskPhone(String phone) {
    if (phone.length != 11) return phone;
    return '${phone.substring(0, 3)}****${phone.substring(7)}';
  }

  // -------------------------------------------------------------------------
  // 凭证刷新
  // -------------------------------------------------------------------------

  Yun139DeviceInfo _deviceFromCredentials(CloudCredentials credentials) {
    final deviceInfo = credentials.fields['device_info'] ?? '';
    final userAgent = credentials.fields['device_user_agent'] ?? '';
    if (deviceInfo.isNotEmpty && userAgent.isNotEmpty) {
      return Yun139DeviceInfo.fromStored(
        deviceInfo: deviceInfo,
        userAgent: userAgent,
      );
    }
    return _device;
  }

  /// token 过期时间（毫秒时间戳）；算不出来时返回 0（不自动刷新）。
  /// 口径与源头一致：expireTime 字段（>1e9 当时间戳，否则当相对秒数）、
  /// JWT 的 exp、竖线格式 token 的第 4 段，依次尝试。
  int _tokenExpiresAtMs(CloudCredentials credentials) {
    final raw = credentials.fields['token_expire_time'] ?? '';
    final numeric = num.tryParse(raw);
    if (numeric != null && numeric > 0) {
      final value = numeric.toInt();
      if (value > 1000000000) {
        return value < 100000000000 ? value * 1000 : value;
      }
      return credentials.savedAtMs + value * 1000;
    }
    final token = credentials.fields['token'] ?? '';
    if (token.isEmpty) return 0;
    final jwtParts = token.split('.');
    if (jwtParts.length >= 2) {
      try {
        final payload = JsonUtils.parse(
          utf8.decode(
            base64Decode(
              _padBase64(
                jwtParts[1].replaceAll('-', '+').replaceAll('_', '/'),
              ),
            ),
          ),
        );
        if (payload is Map) {
          final exp = num.tryParse('${payload['exp']}');
          if (exp != null && exp > 0) return exp.toInt() * 1000;
        }
      } catch (_) {
        // 不是 JWT，继续试竖线格式。
      }
    }
    final pipeParts = token.split('|');
    if (pipeParts.length >= 4) {
      final value = num.tryParse(pipeParts[3]);
      if (value != null && value > 0) {
        final millis = value.toInt();
        return millis < 100000000000 ? millis * 1000 : millis;
      }
    }
    return 0;
  }

  /// 刷新登录（换新 token）。失败抛 [CloudDriveException]，调用方按
  /// “重新登录”提示，不静默当成功。
  Future<CloudCredentials> refreshCredentials(
    http.Client client,
    CloudCredentials credentials,
  ) async {
    final device = _deviceFromCredentials(credentials);
    final result = await _postJsonMap(
      client,
      _refreshUrl,
      {'clientType': '414'},
      _refreshHeaders(credentials, device),
      '移动云盘刷新登录',
    );
    final data = result['data'];
    final token = data is Map ? _asString(data['token']) : '';
    if (result['success'] != true || token.isEmpty) {
      throw CloudDriveException(_messageOf(result, '移动云盘刷新登录失败'));
    }
    final phone =
        credentials.fields['phone'] ?? credentials.fields['account'] ?? '';
    final expireTime = data is Map ? _asString(data['expireTime']) : '';
    final authorization =
        'Basic ${base64Encode(utf8.encode('mobile:$phone:$token'))}';
    return CloudCredentials(
      fields: {
        ...credentials.fields,
        'token': token,
        'authorization': authorization,
        if (expireTime.isNotEmpty) 'token_expire_time': expireTime,
      },
      savedAtMs: DateTime.now().millisecondsSinceEpoch,
      label: credentials.label,
    );
  }

  /// token 将在 5 分钟内过期时先刷新（失败时用旧凭证继续，服务端
  /// 拒绝时再诚实报错）；算不出过期时间时不刷新。
  Future<CloudCredentials> _ensureFresh(
    http.Client client,
    CloudCredentials credentials,
  ) async {
    final expiresAt = _tokenExpiresAtMs(credentials);
    if (expiresAt <= 0) return credentials;
    if (expiresAt > DateTime.now().millisecondsSinceEpoch +
        _refreshEarlyWindow.inMilliseconds) {
      return credentials;
    }
    try {
      final refreshed = await refreshCredentials(client, credentials);
      onCredentialsRefreshed?.call(id, refreshed);
      return refreshed;
    } catch (_) {
      return credentials;
    }
  }

  // -------------------------------------------------------------------------
  // 文件列表（游标分页，引擎按页号调，这里按源头 gWt 语义走游标）
  // -------------------------------------------------------------------------

  @override
  Future<CloudFolderPage> listFolder(
    http.Client client,
    CloudCredentials credentials,
    String folderId,
    int page,
  ) async {
    final fresh = await _ensureFresh(client, credentials);
    final folder = folderId.isEmpty || folderId == '0' ? '/' : folderId;
    final pageNumber = page < 1 ? 1 : page;
    final cacheKey = '${fresh.fields['authorization']}|$folder';
    final cursors = _pageCursors.putIfAbsent(cacheKey, () => ['']);
    // 逐页走到目标页（游标只能顺序取，与源头一致）。
    while (cursors.length < pageNumber) {
      final fetched = await _fetchListPage(
        client,
        fresh,
        folder,
        cursors.last,
      );
      if (!fetched.hasMore || cursors.contains(fetched.nextCursor)) {
        return const CloudFolderPage(files: [], hasMore: false);
      }
      cursors.add(fetched.nextCursor);
    }
    final result = await _fetchListPage(
      client,
      fresh,
      folder,
      cursors[pageNumber - 1],
    );
    while (cursors.length > pageNumber) {
      cursors.removeLast();
    }
    if (result.hasMore && !cursors.contains(result.nextCursor)) {
      cursors.add(result.nextCursor);
    }
    if (_pageCursors.length > 128) _pageCursors.clear();
    return CloudFolderPage(files: result.files, hasMore: result.hasMore);
  }

  Future<
    ({List<CloudDriveFile> files, String nextCursor, bool hasMore})
  >
  _fetchListPage(
    http.Client client,
    CloudCredentials credentials,
    String folderId,
    String cursor,
  ) async {
    final device = _deviceFromCredentials(credentials);
    final result = await _postJsonMap(
      client,
      _mineListUrl,
      {
        'fields': _mineListFields,
        'imageThumbnailStyleList': ['Small', 'Big'],
        'orderBy': 'updated_at',
        'orderDirection': 'DESC',
        'ownerId': null,
        'pageInfo': {
          'needTotalCount': 0,
          'pageCursor': cursor.isEmpty ? null : cursor,
          'pageSize': _minePageSize,
        },
        'parentFileId': folderId,
        'parentFilePath': true,
        'type': null,
        'workSpaceType': null,
      },
      _listHeaders(credentials, device),
      '移动云盘目录加载',
      timeout: _dataTimeout,
    );
    final data = result['data'];
    if (result['success'] != true || data is! Map<String, dynamic>) {
      throw CloudDriveException(_messageOf(result, '移动云盘目录加载失败'));
    }
    final rawItems = data['items'];
    final files = <CloudDriveFile>[];
    if (rawItems is List) {
      for (final item in rawItems) {
        if (item is Map<String, dynamic>) {
          final parsed = _parseListItem(item);
          if (parsed != null) files.add(parsed);
        }
      }
    }
    var nextCursor = _asString(data['nextPageCursor']).trim();
    if (nextCursor.toLowerCase() == 'null') nextCursor = '';
    // 有没有下一页只认服务端游标：一页不足 pageSize 也可能是服务端
    // 分页切分的结果，不能用条数启发式压掉游标；只有游标重复（与
    // 本次请求游标相同）才算到底。
    if (nextCursor == cursor) {
      nextCursor = '';
    }
    return (files: files, nextCursor: nextCursor, hasMore: nextCursor.isNotEmpty);
  }

  CloudDriveFile? _parseListItem(Map<String, dynamic> item) {
    final id = _asString(item['fileId']);
    var name = _asString(item['name']);
    if (name.isEmpty) name = _asString(item['fileName']);
    if (id.isEmpty || name.isEmpty) return null;
    final type = _asString(item['type']).isNotEmpty
        ? _asString(item['type'])
        : _asString(item['contentType']);
    final isFolder =
        type.toLowerCase() != 'file' && type.toLowerCase() != 'content';
    final size = _asInt(item['size'], -1) >= 0
        ? _asInt(item['size'])
        : _asInt(item['fileSize']);
    final kind = classifyCloudFile(name: name, isFolder: isFolder);
    return CloudDriveFile(
      id: id,
      name: name,
      isFolder: isFolder,
      kind: kind,
      sizeBytes: size,
      modifiedMs: _parseTimeMs(
        item['updatedAt'] ?? item['localUpdatedAt'] ?? item['createdAt'],
      ),
      durationSeconds: _parseDuration(item),
      thumbnailUrl: _parseThumbnail(item),
    );
  }

  /// 时间字段：数字（秒/毫秒自适应）或 ISO 字符串，解析不出为 0。
  int _parseTimeMs(Object? value) {
    if (value is num) {
      final millis = value.toInt();
      if (millis <= 0) return 0;
      if (millis > 1000000000000) return millis;
      if (millis > 1000000000) return millis * 1000;
      return millis * 1000;
    }
    if (value is String) {
      final trimmed = value.trim();
      if (trimmed.isEmpty) return 0;
      final numeric = num.tryParse(trimmed);
      if (numeric != null) return _parseTimeMs(numeric);
      return DateTime.tryParse(trimmed)?.millisecondsSinceEpoch ?? 0;
    }
    return 0;
  }

  /// 缩略图：`thumbnailUrls` 可能是 {Small, Big} 对象、列表或字符串，
  /// 优先取 Big；源头映射里没取该字段，形状对不上时按没有处理。
  String _parseThumbnail(Map<String, dynamic> item) {
    final urls = item['thumbnailUrls'];
    if (urls is Map) {
      for (final key in ['Big', 'Small']) {
        final value = _asString(urls[key]);
        if (value.isNotEmpty) return value;
      }
      for (final value in urls.values) {
        final text = _asString(value);
        if (text.isNotEmpty) return text;
      }
    } else if (urls is List) {
      for (final value in urls) {
        final text = _asString(value);
        if (text.isNotEmpty) return text;
      }
    } else if (urls is String && urls.isNotEmpty) {
      return urls;
    }
    final fallback = _asString(item['thumbnailUrl']);
    if (fallback.isNotEmpty) return fallback;
    return _asString(item['thumbnail']);
  }

  /// 时长：`mediaMetaInfo.duration` 或顶层 `duration`；数值 ≥10000 按
  /// 毫秒算（除以 1000），否则按秒算。源头映射里没取该字段，这里是
  /// 尽力解析，拿不到时返回 null（未知，不猜）。
  int? _parseDuration(Map<String, dynamic> item) {
    Object? raw;
    final meta = item['mediaMetaInfo'];
    if (meta is Map) raw = meta['duration'];
    raw ??= item['duration'] ?? item['playLong'] ?? item['play_long'];
    num? value;
    if (raw is num) {
      value = raw;
    } else if (raw is String) {
      value = num.tryParse(raw.trim());
    }
    if (value == null || value <= 0) return null;
    final seconds = value >= 10000 ? value ~/ 1000 : value.toInt();
    return seconds > 0 ? seconds : null;
  }

  // -------------------------------------------------------------------------
  // 搜索与直链
  // -------------------------------------------------------------------------

  @override
  Future<List<CloudDriveFile>> search(
    http.Client client,
    CloudCredentials credentials,
    String keyword,
    String folderId,
  ) async {
    // 移动云盘个人盘没有站方搜索接口，走引擎的“取列表后按名过滤”兜底。
    throw UnsupportedError('移动云盘没有站方搜索接口');
  }

  /// 建夹：POST hcy/file/create，{parentFileId, name,
  /// description:'', type:'folder'}（与本文件列表/直链同一
  /// hcy 个人盘接口族、同一 Authorization 体系；形态据同
  /// 源协议的公开实现核实）。回包 data.fileId 即新文件夹。
  @override
  Future<CloudDriveFile> createFolder(
    http.Client client,
    CloudCredentials credentials,
    String parentId,
    String name,
  ) async {
    final fresh = await _ensureFresh(client, credentials);
    final device = _deviceFromCredentials(fresh);
    final result = await _postJsonMap(
      client,
      _mineCreateUrl,
      {
        'parentFileId': parentId,
        'name': name,
        'description': '',
        'type': 'folder',
      },
      _listHeaders(fresh, device),
      '移动云盘创建文件夹',
      timeout: _dataTimeout,
    );
    final data = result['data'];
    if (result['success'] != true || data is! Map<String, dynamic>) {
      throw CloudDriveException(_messageOf(result, '移动云盘创建文件夹失败'));
    }
    final parsed = _parseListItem(data);
    if (parsed != null) return parsed;
    final fileId = _asString(data['fileId']);
    if (fileId.isEmpty) {
      throw CloudDriveException('移动云盘创建文件夹失败：没有返回新文件夹 id');
    }
    return CloudDriveFile(
      id: fileId,
      name: name,
      isFolder: true,
      kind: CloudFileKind.folder,
    );
  }

  /// 移动：POST hcy/file/batchMove，{fileIds:[本文件],
  /// toParentFileId}（批量接口单条用，与建夹同一接口族）。
  /// success 为真才算服务端确认完成。
  @override
  Future<void> moveFile(
    http.Client client,
    CloudCredentials credentials,
    CloudDriveFile file,
    String targetFolderId, {
    String? targetFolderPath,
  }) async {
    final fresh = await _ensureFresh(client, credentials);
    final device = _deviceFromCredentials(fresh);
    final result = await _postJsonMap(
      client,
      _mineMoveUrl,
      {
        'fileIds': [file.id],
        'toParentFileId': targetFolderId,
      },
      _listHeaders(fresh, device),
      '移动云盘移动文件',
      timeout: _dataTimeout,
    );
    if (result['success'] != true) {
      throw CloudDriveException(_messageOf(result, '移动云盘移动文件失败'));
    }
  }

  @override
  Future<CloudDirectLink> directLink(
    http.Client client,
    CloudCredentials credentials,
    CloudDriveFile file,
  ) async {
    final fresh = await _ensureFresh(client, credentials);
    final device = _deviceFromCredentials(fresh);
    final result = await _postJsonMap(
      client,
      _mineDownloadUrl,
      {
        'fileId': file.id,
        'fileName': '${file.name}.mcloud.downloading',
      },
      _downloadHeaders(fresh, device),
      '移动云盘播放地址',
      timeout: _dataTimeout,
    );
    final data = result['data'];
    final url = data is Map ? _asString(data['url']) : '';
    if (result['success'] != true || url.isEmpty) {
      throw CloudDriveException(_messageOf(result, '移动云盘播放地址为空'));
    }
    return CloudDirectLink(
      url: url,
      headers: {'User-Agent': _playUserAgent, 'Referer': _playReferer},
    );
  }
}

