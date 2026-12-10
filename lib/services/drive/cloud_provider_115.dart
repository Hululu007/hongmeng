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
  // alipaymini 不在公开实现支持的绑定集合里。取凭证走 passportapi 的
  // qandroid 路径（p115client、py115、115driver 三家一致：POST
  // https://passportapi.115.com/app/1.0/{app}/1.0/login/qrcode/，
  // 表单 account + app；旧实现错发到 qrcodeapi 且缺 app 字段，是
  // 2026-12-10 用户扫码确认后登不上的根因）、UA 固定 Mozilla/5.0、
  // 凭证在响应体 data.cookie。
  static const _qrTokenUrl =
      'https://qrcodeapi.115.com/api/1.0/web/1.0/token/';
  static const _qrStatusUrl = 'https://qrcodeapi.115.com/get/status/';

  /// 按绑定设备拼换凭证地址（见 [_qrLoginUrlFor] 上方注释）。
  static String _qrLoginUrlFor(String app) =>
      'https://passportapi.115.com/app/1.0/$app/1.0/login/qrcode/';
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
    final read = await _readQrStatus(client, session);
    if (read.status != QrPollStatus.success) return read;
    return _finishLogin(client, session.state['uid'] ?? '');
  }

  /// 轮询一次扫码状态（只读状态，不换凭证）：扫码、电视端登录码、
  /// 开放平台设备码三路共用。status==2 时返回 success（不带凭证，
  /// 由各路自己换凭证）；非 200/格式不对时按等待处理，不判失败。
  Future<QrPollResult> _readQrStatus(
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
    if (status == 2 ||
        (status == null && data['version'] != null && msg.isEmpty)) {
      return const QrPollResult(
        status: QrPollStatus.success,
        message: '已确认，正在换取凭证',
      );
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

  Future<QrPollResult> _finishLogin(
    http.Client client,
    String uid, {
    String app = 'qandroid',
  }) async {
    final response = await _postForm(
      client,
      Uri.parse(_qrLoginUrlFor(app)),
      {'app': app, 'account': uid},
      headers: {'User-Agent': _qrBindUa},
    );
    // 服务端先判 state：state 为假直接按它的 error/message 报错，
    // 不再往下走 set-cookie 兜底——兜底会把网关的 acw_tc 之类
    // 非账号 Cookie 当成凭证，再报一句误导的“凭证不完整”。
    Map<String, dynamic>? root;
    try {
      root = _jsonObject(response.body, '115 扫码登录');
    } catch (_) {
      root = null;
    }
    if (root != null && !_stateOk(root)) {
      final message = _asString(root['error'] ?? root['message'], '登录失败，请重新扫码');
      return QrPollResult(
        status: QrPollStatus.failed,
        message: message.startsWith('115') ? message : '115 登录失败：$message',
      );
    }
    // 凭证在响应体 data.cookie（字符串或键值对象两种形状都认）；
    // 响应体没有时才退回 set-cookie 拼装兜底。
    var cookie = '';
    final data = root?['data'];
    if (data is Map<String, dynamic>) {
      final raw = data['cookie'];
      if (raw is String) {
        cookie = raw;
      } else if (raw is Map) {
        cookie = raw.entries.map((e) => '${e.key}=${e.value}').join('; ');
      }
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

  // -- 账号密码登录 -------------------------------------------------------
  // 115 官网登录页 login-api.js（cdnassets.115.com，2026-12-10 实取）：
  // 先 GET getKey 取 RSA 公钥（10 分钟有效，errno 40101060 表示过期
  // 重取一次），密码按下式处理后 POST /login/login：
  //   passwd = RSAES-PKCS1-v1_5( sha1(密码) + "_" + 当前秒 )，公钥是
  //     getKey 回包 data.key（base64 后的 PEM 文本）；
  //   login[ssopw] = sha1( sha1( transform(密码) + sha1(账号) ) +
  //     ssoext大写 )，transform 见 [pan115PasswordTransform]；
  //   其余字段见 [_loginWithPasswordKey]。成功后会话 Cookie 在
  //   Set-Cookie 里（与扫码同一套 UID/CID/SEID），走同一校验落盘。
  //   errno 40101009 用户名或密码错误（已匿名实测回包口径）；
  //   errno 40101010/70128 表示账号开了二次验证，需走短信二步。
  static const _passwordGetKeyUrl =
      'https://passportapi.115.com/app/1.0/web/5.0.1/login/getKey';
  static const _passwordLoginUrl =
      'https://passportapi.115.com/app/1.0/web/1.0/login/login';
  static const _twoStepSmsSendUrl =
      'https://passportapi.115.com/app/1.0/web/1.0/code/sms/login';
  static const _twoStepSmsVerifyUrl =
      'https://passportapi.115.com/app/1.0/web/1.0/login/vip';

  /// 账号密码登录。返回 ok 时 credentials 已验活可直接落盘；
  /// needsTwoStep 时 message 说明原因，userId/codeId/ssoMode 供
  /// 短信二步继续用；其余失败 message 即服务端原话或中文兜底。
  Future<
    ({
      bool ok,
      CloudCredentials? credentials,
      bool needsTwoStep,
      String userId,
      String codeId,
      String ssoMode,
      String message,
    })
  >
  loginWithPassword(http.Client client, String account, String password) async {
    final key = await _fetchPasswordKey(client);
    return _loginWithPasswordKey(
      client,
      account,
      password,
      key,
      allowKeyRetry: true,
    );
  }

  Future<({String key, int keyTimeSeconds})> _fetchPasswordKey(
    http.Client client,
  ) async {
    final response = await _get(
      client,
      Uri.parse(_passwordGetKeyUrl),
      headers: {'User-Agent': _ua, 'Referer': _referer},
    );
    if (response.statusCode != 200) {
      throw CloudDriveException('获取登录密钥失败（HTTP ${response.statusCode}）');
    }
    final data = _jsonObject(response.body, '115 登录密钥')['data'];
    if (data is! Map<String, dynamic>) {
      throw CloudDriveException('获取登录密钥失败：返回格式不对');
    }
    final key = _asString(data['key']);
    if (key.isEmpty) {
      throw CloudDriveException('获取登录密钥失败：服务器没有返回密钥');
    }
    return (
      key: key,
      keyTimeSeconds: DateTime.now().millisecondsSinceEpoch ~/ 1000,
    );
  }

  Future<
    ({
      bool ok,
      CloudCredentials? credentials,
      bool needsTwoStep,
      String userId,
      String codeId,
      String ssoMode,
      String message,
    })
  >
  _loginWithPasswordKey(
    http.Client client,
    String account,
    String password,
    ({String key, int keyTimeSeconds}) key, {
    required bool allowKeyRetry,
  }) async {
    final nowSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final ssoext = pan115NewSsoExt();
    final passwd = pan115RsaEncryptPassword(
      key.key,
      '${pan115Sha1Hex(password)}_$nowSeconds',
    );
    final response = await _postForm(
      client,
      Uri.parse(_passwordLoginUrl),
      {
        'account': account,
        'passwd': passwd,
        'country': 'CN',
        'time': '${key.keyTimeSeconds}',
        'from_browser': '1',
        'cipher_ver': '2',
        'goto': 'https://115.com/',
        'login[ssoln]': account,
        'login[ssovcode]': ssoext,
        'login[ssoext]': ssoext,
        'login[ssopw]': pan115SsoPassword(password, account, ssoext),
        // 官网 JS：48 位 hex 口令不发 pwd_level。
        if (password.length != 48)
          'login[pwd_level]': '${pan115PasswordLevel(password)}',
        'login[ssoent]': 'A1',
        'login[safe]': '0',
        'login[time]': '0',
        'login[safe_login]': '0',
      },
      headers: {'User-Agent': _ua, 'Referer': 'https://115.com/'},
    );
    if (response.statusCode != 200) {
      return (
        ok: false,
        credentials: null,
        needsTwoStep: false,
        userId: '',
        codeId: '',
        ssoMode: '',
        message: '账号密码登录失败（HTTP ${response.statusCode}）',
      );
    }
    final root = _jsonObject(response.body, '115 账号密码登录');
    final errno = _errnoOf(root);
    // 二次验证优先于“成功”判读（官网 JS 同款顺序）。
    if (errno == 40101010 ||
        errno == 70128 ||
        (root['data'] is Map<String, dynamic> &&
            (root['data'] as Map<String, dynamic>)['is_two'] == true)) {
      final data = root['data'];
      final dataMap = data is Map<String, dynamic> ? data : const {};
      return (
        ok: false,
        credentials: null,
        needsTwoStep: true,
        userId: _asString(dataMap['user_id']).isNotEmpty
            ? _asString(dataMap['user_id'])
            : account,
        codeId: _asString(dataMap['code_id']),
        ssoMode: _asString(dataMap['sso_mode']),
        message: '该账号开启了二次验证，请用短信验证码继续，或改用扫码登录',
      );
    }
    if (errno == 40101060 && allowKeyRetry) {
      // 密钥过期：重取一次再登录（官网 JS 同款重试）。
      final freshKey = await _fetchPasswordKey(client);
      return _loginWithPasswordKey(
        client,
        account,
        password,
        freshKey,
        allowKeyRetry: false,
      );
    }
    if (!_stateOk(root)) {
      return (
        ok: false,
        credentials: null,
        needsTwoStep: false,
        userId: '',
        codeId: '',
        ssoMode: '',
        message:
            '账号密码登录失败：${_asString(root['error'] ?? root['message'], '用户名或密码错误')}',
      );
    }
    final data = root['data'];
    if (data is! Map<String, dynamic> || _asString(data['user_id']).isEmpty) {
      return (
        ok: false,
        credentials: null,
        needsTwoStep: false,
        userId: '',
        codeId: '',
        ssoMode: '',
        message: '账号密码登录失败：服务器没有返回账号信息',
      );
    }
    try {
      final credentials = await _credentialsFromSetCookie(
        client,
        response,
        '账号密码登录',
      );
      return (
        ok: true,
        credentials: credentials,
        needsTwoStep: false,
        userId: '',
        codeId: '',
        ssoMode: '',
        message: '115网盘登录成功',
      );
    } on CloudDriveException catch (e) {
      return (
        ok: false,
        credentials: null,
        needsTwoStep: false,
        userId: '',
        codeId: '',
        ssoMode: '',
        message: e.message,
      );
    }
  }

  /// 从登录响应的 Set-Cookie 里取 UID/CID/SEID 三件套：规范化 +
  /// 验活（index_info），缺件/验活不过都抛中文原因，不存残缺凭证。
  Future<CloudCredentials> _credentialsFromSetCookie(
    http.Client client,
    http.Response response,
    String what,
  ) async {
    final cookie = mergeCookieHeader('', response.headers['set-cookie']);
    if (cookie.isEmpty) {
      throw CloudDriveException('$what失败：服务器没有返回凭证');
    }
    final normalized = normalizePan115Cookie(cookie);
    if (normalized == null) {
      final missing = missingPan115CookieKeys(cookie);
      throw CloudDriveException('$what失败：凭证不完整（缺少 ${missing.join('、')}）');
    }
    final verdict = await _validateCookie(client, normalized);
    if (verdict == Pan115CookieVerdict.expired) {
      throw CloudDriveException('$what失败：凭证已失效，请重新登录');
    }
    _sessionGeneration++;
    return CloudCredentials(
      fields: {'cookie': normalized},
      savedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// 二次验证发短信：POST /code/sms/login（p115client
  /// login_two_step_sms）。userId 是密码登录二步回包里的 user_id。
  /// 成功回包的 data 可能带 code_id/sso_mode，供 /login/vip 用。
  Future<({bool ok, String codeId, String ssoMode, String message})>
  sendTwoStepSms(http.Client client, String userId) async {
    final response = await _postForm(
      client,
      Uri.parse(_twoStepSmsSendUrl),
      {'account': userId},
      headers: {'User-Agent': _ua, 'Referer': _referer},
    );
    if (response.statusCode != 200) {
      return (
        ok: false,
        codeId: '',
        ssoMode: '',
        message: '发送验证码失败（HTTP ${response.statusCode}）',
      );
    }
    final root = _jsonObject(response.body, '115 短信验证码');
    if (!_stateOk(root)) {
      return (
        ok: false,
        codeId: '',
        ssoMode: '',
        message:
            '发送验证码失败：${_asString(root['error'] ?? root['message'], '请稍后再试')}',
      );
    }
    final data = root['data'];
    final dataMap = data is Map<String, dynamic> ? data : const {};
    return (
      ok: true,
      codeId: _asString(dataMap['code_id']),
      ssoMode: _asString(dataMap['sso_mode']),
      message: '验证码已发送到绑定手机',
    );
  }

  /// 二次验证校验短信码：POST /login/vip（官网 login-api.js 的
  /// loginVerify 同款字段）。成功后会话 Cookie 在 Set-Cookie 里。
  Future<CloudCredentials> verifyTwoStepSms(
    http.Client client, {
    required String userId,
    required String code,
    String codeId = '',
    String ssoMode = '',
  }) async {
    final response = await _postForm(
      client,
      Uri.parse(_twoStepSmsVerifyUrl),
      {'account': userId, 'code': code, 'code_id': codeId, 'sso_mode': ssoMode},
      headers: {'User-Agent': _ua, 'Referer': _referer},
    );
    if (response.statusCode != 200) {
      throw CloudDriveException('短信验证失败（HTTP ${response.statusCode}）');
    }
    final root = _jsonObject(response.body, '115 短信验证');
    if (!_stateOk(root)) {
      throw CloudDriveException(
        '短信验证失败：${_asString(root['error'] ?? root['message'], '验证码错误或已过期')}',
      );
    }
    return _credentialsFromSetCookie(client, response, '短信验证');
  }

  // -- 手机号验证码登录 -----------------------------------------------------
  // 115 网页/ App 的短信登录没有独立的公开接口文档；本实现走已验证
  // 存在的同一对接口：/code/sms/login 发码 + /login/vip 校验（与二
  // 次验证同一对，见上）。发码接口对未登录会话的回包是“本账号未绑
  // 定，请重新登录”（已匿名实测），即服务端要求账号已绑定该手机；
  // 独立手机号登录是否被服务端接受、/login/vip 的 account 是否认
  // 手机号，均未用真账号实测——失败时原样显示服务端文案，不静默。
  Future<({bool ok, String codeId, String ssoMode, String message})>
  sendSmsCode(http.Client client, String phone) =>
      sendTwoStepSms(client, phone);

  /// 手机号 + 短信验证码登录（见 [sendSmsCode] 的口径说明）。
  Future<CloudCredentials> loginWithSmsCode(
    http.Client client, {
    required String phone,
    required String code,
    String codeId = '',
    String ssoMode = '',
  }) => verifyTwoStepSms(
    client,
    userId: phone,
    code: code,
    codeId: codeId,
    ssoMode: ssoMode,
  );

  // -- 官方开放平台 OAuth 令牌（PKCE 设备码流）---------------------------
  // 开放平台文档（p115client 常量 + 2026-12-10 实测）：
  //   POST https://passportapi.115.com/open/authDeviceCode
  //     {client_id, code_challenge, code_challenge_method=sha256}
  //     → data {uid, time, sign, qrcode}；AppID 100195125 实测
  //     state=1（旧默认 100195123 回 40140109 账号权益已暂停）；
  //     challenge_method 必须是 sha256/sha1/md5 之一，S256 被拒；
  //   扫码确认后 POST /open/deviceCodeToToken {uid, code_verifier}
  //     → data {access_token, refresh_token, expires_in}；
  //   刷新 POST /open/refreshToken {refresh_token}。
  // 开放凭证与 Cookie 凭证走两条引擎分支：开放凭证无 UID/CID/
  // SEID，不经 _validateCookie；listFolder/accountInfo/directLink
  // 在 open 分支走 proapi.115.com/open/*，401 时用 refresh_token
  // 刷新一次再重试，刷新失败报“开放令牌已失效，请重新登录”。
  static const openAppIdDefault = '100195125';

  static const _openAuthDeviceCodeUrl =
      'https://passportapi.115.com/open/authDeviceCode';
  static const _openDeviceCodeToTokenUrl =
      'https://passportapi.115.com/open/deviceCodeToToken';
  static const _openRefreshTokenUrl =
      'https://passportapi.115.com/open/refreshToken';
  static const _openFilesUrl = 'https://proapi.115.com/open/ufile/files';
  static const _openUserInfoUrl = 'https://proapi.115.com/open/user/info';
  static const _openDownloadUrl = 'https://proapi.115.com/open/files/download';
  static const _openVideoPlayUrl = 'https://proapi.115.com/open/video/play';
  static const _openFileInfoUrl = 'https://proapi.115.com/open/ufile/fileinfo';

  /// 开始开放平台设备码授权：取 uid/qrcode/verifier，调用方把 qrcode
  /// 画出来给用户用 115 App 扫码，再用 [pollOpenDeviceCode] 轮询。
  Future<
    ({
      String uid,
      String time,
      String sign,
      String qrcode,
      String verifier,
      DateTime expiresAt,
    })
  >
  startOpenDeviceCode(http.Client client, String clientId) async {
    final verifier = _newCodeVerifier();
    final challenge = base64Url
        .encode(pan115Sha256Bytes(utf8.encode(verifier)))
        .replaceAll('=', '');
    final response = await _postForm(
      client,
      Uri.parse(_openAuthDeviceCodeUrl),
      {
        'client_id': clientId,
        'code_challenge': challenge,
        'code_challenge_method': 'sha256',
      },
      headers: {'User-Agent': _ua},
    );
    if (response.statusCode != 200) {
      throw CloudDriveException('开放平台授权失败（HTTP ${response.statusCode}）');
    }
    final root = _jsonObject(response.body, '115 开放平台设备码');
    if (!_stateOk(root)) {
      throw CloudDriveException(
        '开放平台授权失败：${_asString(root['error'] ?? root['message'], '请检查 AppID 是否有效')}',
      );
    }
    final data = root['data'];
    if (data is! Map<String, dynamic>) {
      throw CloudDriveException('开放平台授权失败：返回格式不对');
    }
    final uid = _asString(data['uid']);
    final qrcode = _asString(data['qrcode']);
    if (uid.isEmpty || qrcode.isEmpty) {
      throw CloudDriveException('开放平台授权失败：服务器没有返回授权码');
    }
    return (
      uid: uid,
      time: _asString(data['time']),
      sign: _asString(data['sign']),
      qrcode: qrcode,
      verifier: verifier,
      expiresAt: DateTime.now().add(const Duration(minutes: 10)),
    );
  }

  static String _newCodeVerifier() {
    final random = Random.secure();
    final bytes = List<int>.generate(48, (_) => random.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  /// 轮询开放设备码确认状态（只读状态，success 时再换令牌）。
  Future<QrPollResult> pollOpenDeviceCode(
    http.Client client,
    QrLoginSession session,
  ) => _readQrStatus(client, session);

  /// 扫码确认后换取开放令牌（access_token + refresh_token）。
  Future<CloudCredentials> exchangeOpenDeviceCode(
    http.Client client,
    String uid,
    String verifier, {
    String clientId = '',
  }) async {
    final response = await _postForm(
      client,
      Uri.parse(_openDeviceCodeToTokenUrl),
      {'uid': uid, 'code_verifier': verifier},
      headers: {'User-Agent': _ua},
    );
    if (response.statusCode != 200) {
      throw CloudDriveException('换取开放令牌失败（HTTP ${response.statusCode}）');
    }
    final root = _jsonObject(response.body, '115 开放令牌');
    if (!_stateOk(root)) {
      throw CloudDriveException(
        '换取开放令牌失败：${_asString(root['error'] ?? root['message'], '授权未确认或已过期')}',
      );
    }
    final data = root['data'];
    if (data is! Map<String, dynamic>) {
      throw CloudDriveException('换取开放令牌失败：返回格式不对');
    }
    final accessToken = _asString(data['access_token']);
    final refreshToken = _asString(data['refresh_token']);
    if (accessToken.isEmpty || refreshToken.isEmpty) {
      throw CloudDriveException('换取开放令牌失败：服务器没有返回令牌');
    }
    return CloudCredentials(
      fields: {
        'auth_type': 'open',
        'access_token': accessToken,
        'refresh_token': refreshToken,
        'expires_in': _asString(data['expires_in']),
        if (clientId.isNotEmpty) 'client_id': clientId,
      },
      savedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// 用 refresh_token 换新 access_token：失败返回 null（调用方报
  /// “令牌已失效，请重新登录”），不抛异常。
  Future<CloudCredentials?> refreshOpenToken(
    http.Client client,
    String refreshToken,
  ) async {
    try {
      final response = await _postForm(
        client,
        Uri.parse(_openRefreshTokenUrl),
        {'refresh_token': refreshToken},
        headers: {'User-Agent': _ua},
      );
      if (response.statusCode != 200) return null;
      final root = _jsonObject(response.body, '115 开放令牌刷新');
      if (!_stateOk(root)) return null;
      final data = root['data'];
      if (data is! Map<String, dynamic>) return null;
      final accessToken = _asString(data['access_token']);
      if (accessToken.isEmpty) return null;
      final nextRefresh = _asString(data['refresh_token']);
      return CloudCredentials(
        fields: {
          'auth_type': 'open',
          'access_token': accessToken,
          'refresh_token': nextRefresh.isEmpty ? refreshToken : nextRefresh,
          'expires_in': _asString(data['expires_in']),
        },
        savedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
    } catch (_) {
      return null;
    }
  }

  /// 粘贴 refresh_token 路径：先刷新一次，再调开放账号信息验活，
  /// 两步都过才返回可用凭证。
  Future<CloudCredentials> credentialsFromOpenRefreshToken(
    http.Client client,
    String refreshToken,
  ) async {
    final creds = await refreshOpenToken(client, refreshToken);
    if (creds == null) {
      throw CloudDriveException('refresh_token 无效或已过期，换取令牌失败');
    }
    if (!await validateOpenToken(client, creds)) {
      throw CloudDriveException('开放令牌校验失败，请重新授权');
    }
    return creds;
  }

  /// 开放令牌验活：调开放账号信息接口。
  Future<bool> validateOpenToken(
    http.Client client,
    CloudCredentials credentials,
  ) async {
    try {
      final response = await _get(
        client,
        Uri.parse(_openUserInfoUrl),
        headers: _openHeaders(credentials),
      );
      if (response.statusCode != 200) return false;
      final root = _jsonObject(response.body, '115 开放账号信息');
      return _stateOk(root);
    } catch (_) {
      return false;
    }
  }

  bool _isOpenCredentials(CloudCredentials credentials) =>
      credentials.fields['auth_type'] == 'open' &&
      (credentials.fields['access_token'] ?? '').isNotEmpty;

  Map<String, String> _openHeaders(CloudCredentials credentials) => {
    'User-Agent': _ua,
    'Authorization': 'Bearer ${credentials.fields['access_token']}',
  };

  /// 刷新开放令牌并经 [onCredentialsRefreshed] 回写新凭证；刷新
  /// 失败返回 null。
  Future<CloudCredentials?> _refreshOpenCredentials(
    http.Client client,
    CloudCredentials credentials,
  ) async {
    final refreshToken = credentials.fields['refresh_token'] ?? '';
    if (refreshToken.isEmpty) return null;
    final next = await refreshOpenToken(client, refreshToken);
    if (next == null) return null;
    final merged = CloudCredentials(
      fields: {
        ...next.fields,
        if ((credentials.fields['client_id'] ?? '').isNotEmpty)
          'client_id': credentials.fields['client_id']!,
      },
      savedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    onCredentialsRefreshed?.call(id, merged);
    return merged;
  }

  /// 开放接口调用模板：401（或开放错误码段）时刷新令牌重试一次，
  /// 刷新失败抛“开放令牌已失效，请重新登录”。
  Future<T> _runOpen<T>(
    http.Client client,
    CloudCredentials credentials,
    Future<T> Function(CloudCredentials creds) action,
  ) async {
    try {
      return await action(credentials);
    } on _OpenUnauthorized {
      final refreshed = await _refreshOpenCredentials(client, credentials);
      if (refreshed == null) {
        throw CloudDriveException('115 开放令牌已失效，请重新登录');
      }
      return await action(refreshed);
    }
  }

  void _throwIfOpenUnauthorized(
    http.Response response,
    Map<String, dynamic> root,
  ) {
    if (response.statusCode == 401) throw const _OpenUnauthorized();
    final code = _asInt(root['code'], 0);
    if (code >= 40140000 && code < 40150000) {
      throw const _OpenUnauthorized();
    }
  }

  Future<CloudFolderPage> _listFolderOpen(
    http.Client client,
    CloudCredentials credentials,
    String folderId,
    int page,
  ) async {
    final offset = (page - 1) * _pageSize;
    final uri = Uri.parse(_openFilesUrl).replace(
      queryParameters: {
        'cid': folderId,
        'limit': '$_pageSize',
        'offset': '$offset',
      },
    );
    final response = await _get(
      client,
      uri,
      headers: _openHeaders(credentials),
    );
    if (response.statusCode != 200) {
      if (response.statusCode == 401) throw const _OpenUnauthorized();
      throw CloudDriveException('115 文件列表获取失败（HTTP ${response.statusCode}）');
    }
    final root = _jsonObject(response.body, '115 文件列表');
    _throwIfOpenUnauthorized(response, root);
    if (!_stateOk(root)) {
      throw CloudDriveException(
        '115 文件列表获取失败：${_asString(root['error'] ?? root['message'], '接口报错')}',
      );
    }
    final data = root['data'];
    if (data is! List) {
      throw CloudDriveException('115 文件列表获取失败：返回格式不对');
    }
    final files = <CloudDriveFile>[];
    for (final item in data) {
      if (item is Map<String, dynamic>) {
        files.add(_parseOpenItem(item));
      }
    }
    final total = _asInt(root['count'], -1);
    final hasMore = total >= 0
        ? offset + files.length < total
        : files.length >= _pageSize;
    return CloudFolderPage(files: files, hasMore: hasMore, total: total);
  }

  CloudDriveFile _parseOpenItem(Map<String, dynamic> item) {
    final id = _asString(item['file_id']).isNotEmpty
        ? _asString(item['file_id'])
        : _asString(item['fid']);
    final name = _asString(item['file_name']).isNotEmpty
        ? _asString(item['file_name'])
        : _asString(item['n']);
    final type = _asInt(item['file_type'], -1);
    final pickcode = _asString(item['pick_code']).isNotEmpty
        ? _asString(item['pick_code'])
        : _asString(item['pc']);
    // 开放接口文件夹 file_type=1（另认 is_dir）；文件带 pick_code。
    final isDir = type == 1 || item['is_dir'] == true || item['is_dir'] == 1;
    final size = _asInt(item['file_size'] ?? item['s']);
    final kind = classifyCloudFile(name: name, isFolder: isDir);
    return CloudDriveFile(
      id: id,
      name: name.replaceAll('|', ' '),
      isFolder: isDir,
      kind: kind,
      sizeBytes: size,
      modifiedMs: _asInt(item['update_time'] ?? item['t']) * 1000,
      durationSeconds: null,
      thumbnailUrl: _asString(item['thumb']),
      extra: {if (pickcode.isNotEmpty) 'pickcode': pickcode},
    );
  }

  Future<Pan115AccountInfo> _accountInfoOpen(
    http.Client client,
    CloudCredentials credentials,
  ) async {
    final response = await _get(
      client,
      Uri.parse(_openUserInfoUrl),
      headers: _openHeaders(credentials),
    );
    if (response.statusCode != 200) {
      if (response.statusCode == 401) throw const _OpenUnauthorized();
      throw CloudDriveException('115 账号信息获取失败（HTTP ${response.statusCode}）');
    }
    final root = _jsonObject(response.body, '115 账号信息');
    _throwIfOpenUnauthorized(response, root);
    if (!_stateOk(root)) {
      throw CloudDriveException(
        '115 账号信息获取失败：${_asString(root['error'] ?? root['message'], '接口报错')}',
      );
    }
    final info = _parseAccountInfo(root);
    if (info == null) {
      throw CloudDriveException('115 账号信息获取失败：未获取到用户信息');
    }
    return info;
  }

  Future<CloudDirectLink> _directLinkOpen(
    http.Client client,
    CloudCredentials credentials,
    CloudDriveFile file,
  ) async {
    var pickcode = file.extra['pickcode'] ?? '';
    if (pickcode.isEmpty) {
      pickcode = await _fetchOpenPickcode(client, credentials, file.id);
    }
    if (pickcode.isEmpty) {
      throw CloudDriveException('115 取直链失败：没有拿到文件提取码');
    }
    // 先试开放下载接口（POST /open/files/download），再试开放视频
    // 播放接口（GET /open/video/play）。
    final downloadResponse = await _postForm(
      client,
      Uri.parse(_openDownloadUrl),
      {'pick_code': pickcode},
      headers: _openHeaders(credentials),
    );
    if (downloadResponse.statusCode == 401) {
      throw const _OpenUnauthorized();
    }
    if (downloadResponse.statusCode == 200) {
      final root = _jsonObject(downloadResponse.body, '115 开放下载');
      _throwIfOpenUnauthorized(downloadResponse, root);
      final url = _pickOpenUrl(root);
      if (url.isNotEmpty) {
        return CloudDirectLink(
          url: url,
          headers: const {},
          expiresAtMs: DateTime.now()
              .add(const Duration(minutes: 30))
              .millisecondsSinceEpoch,
        );
      }
    }
    final playUri = Uri.parse(
      _openVideoPlayUrl,
    ).replace(queryParameters: {'pick_code': pickcode});
    final playResponse = await _get(
      client,
      playUri,
      headers: _openHeaders(credentials),
    );
    if (playResponse.statusCode == 401) {
      throw const _OpenUnauthorized();
    }
    if (playResponse.statusCode != 200) {
      throw CloudDriveException('115 取直链失败（HTTP ${playResponse.statusCode}）');
    }
    final playRoot = _jsonObject(playResponse.body, '115 开放视频播放');
    _throwIfOpenUnauthorized(playResponse, playRoot);
    final playUrl = _pickOpenUrl(playRoot);
    if (playUrl.isEmpty) {
      throw CloudDriveException('115 取直链失败：服务器没有返回播放地址');
    }
    return CloudDirectLink(
      url: playUrl,
      headers: const {},
      expiresAtMs: DateTime.now()
          .add(const Duration(minutes: 30))
          .millisecondsSinceEpoch,
    );
  }

  String _pickOpenUrl(Map<String, dynamic> root) {
    final data = root['data'];
    if (data is! Map<String, dynamic>) return '';
    for (final key in const ['url', 'file_url', 'video_url', 'play_url']) {
      final value = _asString(data[key]);
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  Future<String> _fetchOpenPickcode(
    http.Client client,
    CloudCredentials credentials,
    String fileId,
  ) async {
    if (fileId.isEmpty) return '';
    final uri = Uri.parse(
      _openFileInfoUrl,
    ).replace(queryParameters: {'file_id': fileId});
    final response = await _get(
      client,
      uri,
      headers: _openHeaders(credentials),
    );
    if (response.statusCode != 200) {
      if (response.statusCode == 401) throw const _OpenUnauthorized();
      return '';
    }
    final root = _jsonObject(response.body, '115 开放文件信息');
    _throwIfOpenUnauthorized(response, root);
    final data = root['data'];
    if (data is! Map<String, dynamic>) return '';
    return _asString(data['pick_code']).isNotEmpty
        ? _asString(data['pick_code'])
        : _asString(data['pc']);
  }

  // -- 电视端登录码 ---------------------------------------------------------
  // 115 客服帮助（115.com/115115/T404988.html）：电视端登录支持扫码
  // 与登录码两种方式，流程是手机 App“生活→设备管理→登录码→输入
  // 大屏版显示的登录码”。
  // 取码接口实测：GET https://qrcodeapi.115.com/api/1.0/tv/1.0/token/
  // 回包只有 uid/time/sign，**没有 code 字段**（又试了 POST、
  // 115Browser UA、client_version 参数、hnqrcodeapi host，均无
  // code）；TV 二维码图端点 /api/1.0/tv/1.0/qrcode?uid=... 实测返
  // 回 PNG；猜测的 /app/1.0/tv/1.0/login/code 404；公开实现里也
  // 没找到取码接口。**取码端点是本批最大未决点**：code 为空时弹窗
  // 改显示 TV 二维码图（同一会话，扫码一样能确认），绝不编造号码。
  static const _tvTokenUrl = 'https://qrcodeapi.115.com/api/1.0/tv/1.0/token/';

  /// 开始电视端登录码会话。code 为空表示服务端本次未下发登录码，
  /// 调用方用 qrImageUrl 画二维码兜底。
  Future<
    ({
      String code,
      String uid,
      String time,
      String sign,
      String qrImageUrl,
      DateTime expiresAt,
    })
  >
  startTvCodeLogin(http.Client client) async {
    final response = await _get(
      client,
      Uri.parse(_tvTokenUrl),
      headers: {'User-Agent': _ua, 'Referer': _referer},
    );
    if (response.statusCode != 200) {
      throw CloudDriveException('获取电视端登录码失败（HTTP ${response.statusCode}）');
    }
    final data = _jsonObject(response.body, '115 电视端登录码')['data'];
    if (data is! Map<String, dynamic>) {
      throw CloudDriveException('获取电视端登录码失败：返回格式不对');
    }
    final uid = _asString(data['uid']);
    if (uid.isEmpty) {
      throw CloudDriveException('获取电视端登录码失败：缺少 uid');
    }
    return (
      code: _asString(data['code']),
      uid: uid,
      time: _asString(data['time']),
      sign: _asString(data['sign']),
      qrImageUrl: 'https://qrcodeapi.115.com/api/1.0/tv/1.0/qrcode?uid=$uid',
      expiresAt: DateTime.now().add(const Duration(seconds: 120)),
    );
  }

  /// 轮询电视端登录码确认状态：已确认后用 app=tv 换凭证。
  Future<QrPollResult> pollTvCodeLogin(
    http.Client client,
    QrLoginSession session,
  ) async {
    final read = await _readQrStatus(client, session);
    if (read.status != QrPollStatus.success) return read;
    return _finishLogin(client, session.state['uid'] ?? '', app: 'tv');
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
    if (_isOpenCredentials(credentials)) {
      return _runOpen(
        client,
        credentials,
        (creds) => _listFolderOpen(client, creds, folderId, page),
      );
    }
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
    if (_isOpenCredentials(credentials)) {
      // 开放平台无站内搜索接口；引擎收到 UnsupportedError 会回落
      // 到只按列表浏览，不报错打断页面。
      throw UnsupportedError('115 开放令牌登录暂不支持站内搜索，可进文件夹浏览');
    }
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
    if (_isOpenCredentials(credentials)) {
      return _runOpen(
        client,
        credentials,
        (creds) => _directLinkOpen(client, creds, file),
      );
    }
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
    if (_isOpenCredentials(credentials)) {
      return _runOpen(
        client,
        credentials,
        (creds) => _accountInfoOpen(client, creds),
      );
    }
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
    if (_isOpenCredentials(credentials)) {
      // 开放平台无容量接口：容量条在网盘页只作展示，抛错由调用方
      // 折叠处理，不影响登录与浏览。
      throw CloudDriveException('115 开放令牌登录暂不支持查看容量');
    }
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
