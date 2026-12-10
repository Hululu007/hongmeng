/// 网盘登录共享层（修仙版）：对某一家网盘发起登录的统一入口，
/// 网盘页（cloud_drive_screen）与登入中心（红果账号页的网盘账号
/// 区）共用，不各写一套弹窗。
///
/// 包含：扫码登录弹窗、移动云盘短信登录弹窗、滑块验证内嵌页，
/// 115 五种登录弹窗（账号密码 / 手机号验证码 / 开放平台 OAuth /
/// 电视端登录码，扫码仍走 [CloudQrLoginDialog]），
/// 以及三个共享动作——[startCloudDriveLogin]（按 provider 能力
/// 分发：移动云盘走短信、115 走登录方式选择、其余走扫码）、
/// [startCloudDriveManualLogin]
/// （手动粘贴凭证）、[refreshCloudDriveCredentials]（移动云盘刷新）。
/// 115 另有四个专用入口：[startPan115PasswordLogin]、
/// [startPan115SmsLogin]、[startPan115OpenLogin]、
/// [startPan115TvCodeLogin]。
/// 登录成功统一落盘 + [CloudDriveStations.refresh] 刷新网盘站表；
/// 返回 true 表示已登录成功，失败/取消返回 false，失败原因由
/// 函数经 [onError] 回调交给调用方显示（不在这里弹 SnackBar，
/// 两个调用方的提示口径各自保留）。
library;

import 'package:ds_player/common/widgets/xp_dialog.dart';
import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'cloud_credential_store.dart';
import 'cloud_drive_factory.dart';
import 'cloud_drive_stations.dart';
import 'cloud_provider_139.dart';
import 'cloud_providers.dart';
import 'qr_code_widget.dart';

/// 对某一家网盘发起登录：移动云盘走短信登录，115 走登录方式选择
/// （扫码/账号密码/短信验证码/开放平台 OAuth/电视端登录码），其余
/// 走扫码登录。成功落盘并刷新站表后返回 true。
Future<bool> startCloudDriveLogin(
  BuildContext context, {
  required CloudDriveProvider provider,
  required http.Client client,
  required CloudCredentialStore store,
  void Function(String message)? onError,
}) async {
  CloudCredentials? credentials;
  if (provider is Yun139Provider) {
    credentials = await showDialog<CloudCredentials>(
      context: context,
      barrierDismissible: false,
      builder: (context) =>
          CloudSmsLoginDialog(provider: provider, client: client),
    );
  } else if (provider is Pan115Provider) {
    final method = await _pickPan115LoginMethod(context);
    if (method == null || !context.mounted) return false;
    switch (method) {
      case _Pan115LoginMethod.password:
        return startPan115PasswordLogin(
          context,
          provider: provider,
          client: client,
          store: store,
          onError: onError,
        );
      case _Pan115LoginMethod.sms:
        return startPan115SmsLogin(
          context,
          provider: provider,
          client: client,
          store: store,
          onError: onError,
        );
      case _Pan115LoginMethod.open:
        return startPan115OpenLogin(
          context,
          provider: provider,
          client: client,
          store: store,
          onError: onError,
        );
      case _Pan115LoginMethod.tv:
        return startPan115TvCodeLogin(
          context,
          provider: provider,
          client: client,
          store: store,
          onError: onError,
        );
      case _Pan115LoginMethod.qr:
        credentials = await _showQrLoginDialog(
          context,
          provider: provider,
          client: client,
          onError: onError,
        );
    }
  } else {
    credentials = await _showQrLoginDialog(
      context,
      provider: provider,
      client: client,
      onError: onError,
    );
  }
  if (credentials == null) return false;
  await store.save(provider.id, credentials);
  await CloudDriveStations.refresh(store);
  return true;
}

/// 扫码登录共享流程：取二维码会话 → 扫码弹窗轮询 → 凭证。
/// 会话获取失败时经 [onError] 报错并返回 null。
Future<CloudCredentials?> _showQrLoginDialog(
  BuildContext context, {
  required CloudDriveProvider provider,
  required http.Client client,
  void Function(String message)? onError,
}) async {
  QrLoginSession session;
  try {
    session = await provider.startQrLogin(client);
  } catch (e) {
    onError?.call(cloudDriveErrorMessage(e, '获取二维码失败，请检查网络后重试'));
    return null;
  }
  if (!context.mounted) return null;
  return showDialog<CloudCredentials>(
    context: context,
    barrierDismissible: false,
    builder: (context) => CloudQrLoginDialog(
      provider: provider,
      session: session,
      client: client,
    ),
  );
}

/// 115 登录方式：扫码 / 账号密码 / 短信验证码 / 开放平台 OAuth /
/// 电视端登录码。
enum _Pan115LoginMethod { qr, password, sms, open, tv }

Future<_Pan115LoginMethod?> _pickPan115LoginMethod(
  BuildContext context,
) {
  const methods = [
    (_Pan115LoginMethod.qr, '扫码登录', '用 115 App 扫码确认'),
    (_Pan115LoginMethod.password, '账号密码登录', '手机号 / 邮箱 / 用户名 + 密码'),
    (_Pan115LoginMethod.sms, '短信验证码登录', '手机号收验证码登录'),
    (_Pan115LoginMethod.open, '开放平台 OAuth', '官方开放平台扫码授权'),
    (_Pan115LoginMethod.tv, '电视端登录码', '手机 App 设备管理里输登录码'),
  ];
  return showDialog<_Pan115LoginMethod>(
    context: context,
    builder: (context) => XpDialog(
      title: '115 登录方式',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (method, label, hint) in methods)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(label),
              subtitle: Text(hint),
              onTap: () => Navigator.of(context).pop(method),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
      ],
    ),
  );
}

/// 115 登录的瞬时网络错（轮询可重试）：连接被断/重置、Socket/Http
/// 层错误、请求超时。其余异常不是网络抖动，不重试，立即判失败。
bool isTransientCloudPollError(Object error) {
  return error is TimeoutException ||
      error is SocketException ||
      error is HttpException ||
      error is http.ClientException;
}

/// 115 五种登录的共享收尾：弹窗返回凭证后落盘 + 刷新站表。
Future<bool> _savePan115Credentials(
  BuildContext context, {
  required Pan115Provider provider,
  required CloudCredentialStore store,
  required Widget Function(BuildContext context) dialogBuilder,
}) async {
  final credentials = await showDialog<CloudCredentials>(
    context: context,
    barrierDismissible: false,
    builder: dialogBuilder,
  );
  if (credentials == null) return false;
  await store.save(provider.id, credentials);
  await CloudDriveStations.refresh(store);
  return true;
}

/// 115 账号密码登录入口：弹窗走完账号密码（+短信二步）全程。
/// 成功落盘并刷新站表后返回 true；失败经 [onError] 报原因。
Future<bool> startPan115PasswordLogin(
  BuildContext context, {
  required Pan115Provider provider,
  required http.Client client,
  required CloudCredentialStore store,
  void Function(String message)? onError,
}) {
  return _savePan115Credentials(
    context,
    provider: provider,
    store: store,
    dialogBuilder: (context) =>
        Pan115PasswordLoginDialog(provider: provider, client: client),
  );
}

/// 115 手机号验证码登录入口。
Future<bool> startPan115SmsLogin(
  BuildContext context, {
  required Pan115Provider provider,
  required http.Client client,
  required CloudCredentialStore store,
  void Function(String message)? onError,
}) {
  return _savePan115Credentials(
    context,
    provider: provider,
    store: store,
    dialogBuilder: (context) =>
        Pan115SmsLoginDialog(provider: provider, client: client),
  );
}

/// 115 官方开放平台 OAuth 登录入口（扫码授权 / 粘贴 refresh_token）。
Future<bool> startPan115OpenLogin(
  BuildContext context, {
  required Pan115Provider provider,
  required http.Client client,
  required CloudCredentialStore store,
  void Function(String message)? onError,
}) {
  return _savePan115Credentials(
    context,
    provider: provider,
    store: store,
    dialogBuilder: (context) =>
        Pan115OpenLoginDialog(provider: provider, client: client),
  );
}

/// 115 电视端登录码登录入口（服务端下发登录码时显示号码，否则
/// 显示 TV 二维码图兜底，扫码一样能确认）。
Future<bool> startPan115TvCodeLogin(
  BuildContext context, {
  required Pan115Provider provider,
  required http.Client client,
  required CloudCredentialStore store,
  void Function(String message)? onError,
}) {
  return _savePan115Credentials(
    context,
    provider: provider,
    store: store,
    dialogBuilder: (context) =>
        Pan115TvCodeLoginDialog(provider: provider, client: client),
  );
}

/// 手动粘贴凭证登录（扫码之外的兜底）：阿里粘 refresh_token
/// 换凭证，其余粘整串 Cookie。成功返回 true；失败经 [onError]
/// 报原因，空输入/取消返回 false 不报错。
Future<bool> startCloudDriveManualLogin(
  BuildContext context, {
  required CloudDriveProvider provider,
  required http.Client client,
  required CloudCredentialStore store,
  void Function(String message)? onError,
}) async {
  final controller = TextEditingController();
  final isAliyun = provider.id == 'aliyun';
  final pasted = await showDialog<String>(
    context: context,
    builder: (context) => XpDialog(
      title: '手动登录${provider.displayName}',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            isAliyun
                ? '粘贴 refresh_token（从阿里云盘网页版登录态里取）。'
                : '粘贴登录后的 Cookie（从浏览器/抓包里取整串 Cookie）。',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: controller,
            maxLines: 4,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              hintText: '粘贴到这里',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(controller.text.trim()),
          child: const Text('保存'),
        ),
      ],
    ),
  );
  if (pasted == null || pasted.isEmpty) return false;
  try {
    if (isAliyun) {
      final aliyun = provider as AliyunProvider;
      final credentials = await aliyun.credentialsFromRefreshToken(
        client,
        pasted,
      );
      if (credentials == null) {
        throw CloudDriveException('refresh_token 无效，换取凭证失败');
      }
      await store.save(provider.id, credentials);
    } else {
      await store.save(
        provider.id,
        CloudCredentials(
          fields: {'cookie': pasted},
          savedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    }
  } catch (e) {
    onError?.call('保存失败：$e');
    return false;
  }
  await CloudDriveStations.refresh(store);
  return true;
}

/// 移动云盘刷新登录态。成功返回 true；失败经 [onError] 报原因。
Future<bool> refreshCloudDriveCredentials({
  required Yun139Provider provider,
  required http.Client client,
  required CloudCredentialStore store,
  void Function(String message)? onError,
}) async {
  final current = store.load(provider.id);
  if (current == null) return false;
  try {
    final refreshed = await provider.refreshCredentials(client, current);
    await store.save(provider.id, refreshed);
    await CloudDriveStations.refresh(store);
    return true;
  } catch (e) {
    onError?.call('刷新失败：$e，请清除后重新登录');
    return false;
  }
}

/// 退出一家网盘：清凭证 + 刷新站表。确认弹窗由调用方负责。
Future<void> logoutCloudDrive(
  CloudCredentialStore store,
  String providerId,
) async {
  await store.clear(providerId);
  await CloudDriveStations.refresh(store);
}
/// 扫码流程里给用户看的错误文案：网盘侧抛的中文说明（[CloudDriveException]，
/// 文案是写死的中文、不含地址）直接显示；其余异常一律用干净的通用文案，
/// 绝不把异常原文（可能含完整请求地址与凭证参数）显示出来。
String cloudDriveErrorMessage(Object error, String fallback) =>
    error is CloudDriveException ? error.message : fallback;

/// 扫码登录弹窗：二维码 + 轮询 + 过期重取 + 内容链接复制。
class CloudQrLoginDialog extends StatefulWidget {
  const CloudQrLoginDialog({
    super.key,
    required this.provider,
    required this.session,
    required this.client,
  });

  final CloudDriveProvider provider;
  final QrLoginSession session;
  final http.Client client;

  @override
  State<CloudQrLoginDialog> createState() => CloudQrLoginDialogState();
}

class CloudQrLoginDialogState extends State<CloudQrLoginDialog> {
  /// 连续瞬时网络失败达到这么多次才判失败（轮询间隔 2 秒，5 次约
  /// 10 秒，盖住一次网络抖动；超过就是真断网，没必要再等）。
  static const _maxConsecutivePollFailures = 5;

  Timer? _timer;
  String _status = '';
  bool _expired = false;
  bool _failed = false;
  QrLoginSession? _currentSession;
  int _consecutivePollFailures = 0;

  /// 一次轮询请求在途时跳过后续 tick：请求超时 20 秒、tick 间隔
  /// 2 秒，不加这个网络一挂就会叠起一串并发请求。
  bool _pollInFlight = false;

  @override
  void initState() {
    super.initState();
    _currentSession = widget.session;
    _status = widget.session.message;
    _startPolling();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startPolling() {
    _timer?.cancel();
    _consecutivePollFailures = 0;
    _pollInFlight = false;
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _pollOnce());
  }

  Future<void> _pollOnce() async {
    final session = _currentSession;
    if (session == null || _pollInFlight) return;
    if (DateTime.now().isAfter(session.expiresAt)) {
      _timer?.cancel();
      if (mounted) {
        setState(() {
          _expired = true;
          _status = '二维码已过期，请重新获取';
        });
      }
      return;
    }
    _pollInFlight = true;
    QrPollResult result;
    try {
      result = await widget.provider.pollQrLogin(widget.client, session);
    } catch (e) {
      if (!mounted) return;
      // 瞬时网络错（连接被断/重置/超时）不终结轮询：继续等下一个
      // tick，只提示“正在重试”；连续失败到上限才判失败。一次抖动
      // 就停轮询是 2026-11-18 用户手机上 115 扫码报障的根因。
      if (_isTransientPollError(e)) {
        _consecutivePollFailures++;
        if (_consecutivePollFailures >= _maxConsecutivePollFailures) {
          _timer?.cancel();
          setState(() {
            _failed = true;
            _status = '网络不稳定，获取扫码状态失败，请重新获取';
          });
        } else {
          setState(() {
            _status = '网络波动，正在重试…';
          });
        }
        return;
      }
      _timer?.cancel();
      setState(() {
        _failed = true;
        _status = cloudDriveErrorMessage(e, '获取扫码状态失败，请重新获取');
      });
      return;
    } finally {
      _pollInFlight = false;
    }
    if (!mounted) return;
    // 拿到任何一次正常结果都清零：只数“连续”失败。
    _consecutivePollFailures = 0;
    switch (result.status) {
      case QrPollStatus.success:
        _timer?.cancel();
        Navigator.of(context).pop(result.credentials);
      case QrPollStatus.expired:
        _timer?.cancel();
        setState(() {
          _expired = true;
          _status = result.message;
        });
      case QrPollStatus.failed:
        _timer?.cancel();
        setState(() {
          _failed = true;
          _status = result.message;
        });
      case QrPollStatus.scanned:
        setState(() => _status = '已扫码，请在 ${widget.provider.appName} 内确认登录');
      case QrPollStatus.waiting:
        setState(() => _status = result.message);
    }
  }

  /// 轮询里可重试的瞬时网络错（见顶层 [isTransientCloudPollError]）。
  bool _isTransientPollError(Object error) =>
      isTransientCloudPollError(error);

  Future<void> _refreshQr() async {
    setState(() {
      _expired = false;
      _failed = false;
      _status = '正在获取二维码…';
    });
    try {
      final session = await widget.provider.startQrLogin(widget.client);
      if (!mounted) return;
      setState(() {
        _currentSession = session;
        _status = session.message;
      });
      _startPolling();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _failed = true;
        _status = cloudDriveErrorMessage(e, '获取二维码失败，请检查网络后重试');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = _currentSession ?? widget.session;
    final qr = session.qrImageUrl.isNotEmpty
        ? Image.network(
            session.qrImageUrl,
            width: 220,
            height: 220,
            errorBuilder: (_, _, _) => const SizedBox(
              width: 220,
              height: 220,
              child: Center(child: Text('二维码图片加载失败')),
            ),
          )
        : QrCodeWidget(
            content: session.qrContent,
            size: 220,
            fallback: const SizedBox(
              width: 220,
              height: 220,
              child: Center(child: Text('二维码内容过长，无法生成图片，请复制链接')),
            ),
          );
    return XpDialog(
      title: '${widget.provider.displayName}扫码登录',
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            qr,
            const SizedBox(height: 12),
            Text(_status, textAlign: TextAlign.center),
            if (session.qrContent.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                session.qrContent,
                style: Theme.of(context).textTheme.bodySmall,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              TextButton(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: session.qrContent));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('二维码链接已复制')),
                  );
                },
                child: const Text('复制二维码链接'),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (_expired || _failed)
          TextButton(onPressed: _refreshQr, child: const Text('重新获取')),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
      ],
    );
  }
}

/// 115 账号密码登录弹窗：账号 + 密码登录；账号开了二次验证时自动
/// 转短信二步（发码 → 输码校验），全程在同一个弹窗里完成。
class Pan115PasswordLoginDialog extends StatefulWidget {
  const Pan115PasswordLoginDialog({
    super.key,
    required this.provider,
    required this.client,
  });

  final Pan115Provider provider;
  final http.Client client;

  @override
  State<Pan115PasswordLoginDialog> createState() =>
      _Pan115PasswordLoginDialogState();
}

class _Pan115PasswordLoginDialogState
    extends State<Pan115PasswordLoginDialog> {
  final _accountController = TextEditingController();
  final _passwordController = TextEditingController();
  final _codeController = TextEditingController();
  Timer? _cooldownTimer;
  int _cooldownSeconds = 0;
  bool _busy = false;
  bool _smsSent = false;
  bool _needsTwoStep = false;
  String _twoStepUserId = '';
  String _twoStepCodeId = '';
  String _twoStepSsoMode = '';
  String _status = '输入 115 账号和密码登录。';

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _accountController.dispose();
    _passwordController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  void _startCooldown() {
    _cooldownTimer?.cancel();
    setState(() => _cooldownSeconds = 60);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_cooldownSeconds <= 1) {
        timer.cancel();
        setState(() => _cooldownSeconds = 0);
      } else {
        setState(() => _cooldownSeconds--);
      }
    });
  }

  Future<void> _login() async {
    final account = _accountController.text.trim();
    final password = _passwordController.text;
    if (account.isEmpty || password.isEmpty) {
      setState(() => _status = '请先输入账号和密码');
      return;
    }
    setState(() {
      _busy = true;
      _status = '正在登录…';
    });
    final result = await widget.provider.loginWithPassword(
      widget.client,
      account,
      password,
    );
    if (!mounted) return;
    if (result.ok && result.credentials != null) {
      Navigator.of(context).pop(result.credentials);
      return;
    }
    if (result.needsTwoStep) {
      setState(() {
        _busy = false;
        _needsTwoStep = true;
        _twoStepUserId = result.userId;
        _twoStepCodeId = result.codeId;
        _twoStepSsoMode = result.ssoMode;
        _status = result.message;
      });
      return;
    }
    setState(() {
      _busy = false;
      _status = result.message;
    });
  }

  Future<void> _sendSms() async {
    setState(() {
      _busy = true;
      _status = '正在发送验证码…';
    });
    try {
      final result = await widget.provider.sendTwoStepSms(
        widget.client,
        _twoStepUserId,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _smsSent = true;
        if (result.codeId.isNotEmpty) _twoStepCodeId = result.codeId;
        if (result.ssoMode.isNotEmpty) _twoStepSsoMode = result.ssoMode;
        _status = result.ok ? result.message : '发送失败：${result.message}';
      });
      if (result.ok) _startCooldown();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = '发送失败：${cloudDriveErrorMessage(e, '请检查网络后重试')}';
      });
    }
  }

  Future<void> _verifySms() async {
    final code = _codeController.text.trim();
    if (code.isEmpty) {
      setState(() => _status = '请先输入短信验证码');
      return;
    }
    setState(() {
      _busy = true;
      _status = '正在验证…';
    });
    try {
      final credentials = await widget.provider.verifyTwoStepSms(
        widget.client,
        userId: _twoStepUserId,
        code: code,
        codeId: _twoStepCodeId,
        ssoMode: _twoStepSsoMode,
      );
      if (!mounted) return;
      Navigator.of(context).pop(credentials);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = cloudDriveErrorMessage(e, '短信验证失败，请重试');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return XpDialog(
      title: '115 账号密码登录',
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!_needsTwoStep) ...[
              TextField(
                controller: _accountController,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  labelText: '115 账号',
                  hintText: '手机号 / 邮箱 / 用户名',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _passwordController,
                obscureText: true,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  labelText: '密码',
                ),
              ),
            ] else ...[
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _codeController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        labelText: '短信验证码',
                        hintText: '6 位数字',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: (_busy || _cooldownSeconds > 0)
                        ? null
                        : _sendSms,
                    child: Text(
                      _cooldownSeconds > 0 ? '$_cooldownSeconds 秒后重发' : '获取验证码',
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            Text(_status),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _busy
              ? null
              : (_needsTwoStep
                  ? (_smsSent ? _verifySms : null)
                  : _login),
          child: Text(_needsTwoStep ? '验证并登录' : '登录'),
        ),
      ],
    );
  }
}

/// 115 手机号验证码登录弹窗：手机号 + 获取验证码 + 验证码 + 登录。
///
/// 发码接口对未绑定手机的账号回“本账号未绑定，请重新登录”（服务端
/// 原话照显）；独立手机号登录是否被服务端接受未用真账号实测。
class Pan115SmsLoginDialog extends StatefulWidget {
  const Pan115SmsLoginDialog({
    super.key,
    required this.provider,
    required this.client,
  });

  final Pan115Provider provider;
  final http.Client client;

  @override
  State<Pan115SmsLoginDialog> createState() => _Pan115SmsLoginDialogState();
}

class _Pan115SmsLoginDialogState extends State<Pan115SmsLoginDialog> {
  final _phoneController = TextEditingController();
  final _codeController = TextEditingController();
  Timer? _cooldownTimer;
  int _cooldownSeconds = 0;
  bool _busy = false;
  bool _smsSent = false;
  String _codeId = '';
  String _ssoMode = '';
  String _status = '输入手机号获取验证码登录；若提示账号未绑定，请改用扫码或账号密码登录。';

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _phoneController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  void _startCooldown() {
    _cooldownTimer?.cancel();
    setState(() => _cooldownSeconds = 60);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_cooldownSeconds <= 1) {
        timer.cancel();
        setState(() => _cooldownSeconds = 0);
      } else {
        setState(() => _cooldownSeconds--);
      }
    });
  }

  Future<void> _sendSms() async {
    final phone = _phoneController.text.trim();
    if (phone.isEmpty) {
      setState(() => _status = '请先输入手机号');
      return;
    }
    setState(() {
      _busy = true;
      _status = '正在发送验证码…';
    });
    try {
      final result = await widget.provider.sendSmsCode(
        widget.client,
        phone,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _smsSent = result.ok;
        if (result.codeId.isNotEmpty) _codeId = result.codeId;
        if (result.ssoMode.isNotEmpty) _ssoMode = result.ssoMode;
        _status = result.ok ? result.message : '发送失败：${result.message}';
      });
      if (result.ok) _startCooldown();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = '发送失败：${cloudDriveErrorMessage(e, '请检查网络后重试')}';
      });
    }
  }

  Future<void> _login() async {
    final phone = _phoneController.text.trim();
    final code = _codeController.text.trim();
    if (phone.isEmpty || code.isEmpty) {
      setState(() => _status = '请先输入手机号和短信验证码');
      return;
    }
    setState(() {
      _busy = true;
      _status = '正在登录…';
    });
    try {
      final credentials = await widget.provider.loginWithSmsCode(
        widget.client,
        phone: phone,
        code: code,
        codeId: _codeId,
        ssoMode: _ssoMode,
      );
      if (!mounted) return;
      Navigator.of(context).pop(credentials);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = cloudDriveErrorMessage(e, '登录失败，请重试');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return XpDialog(
      title: '115 短信验证码登录',
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _phoneController,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                labelText: '手机号',
                hintText: '11 位手机号',
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _codeController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      labelText: '短信验证码',
                      hintText: '6 位数字',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: (_busy || _cooldownSeconds > 0) ? null : _sendSms,
                  child: Text(
                    _cooldownSeconds > 0 ? '$_cooldownSeconds 秒后重发' : '获取验证码',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(_status),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: (_busy || !_smsSent) ? null : _login,
          child: const Text('登录'),
        ),
      ],
    );
  }
}

/// 115 电视端登录码弹窗：服务端下发登录码时显示号码（手机 App
/// 「生活 → 设备管理 → 登录码」里输入），未下发时改显示 TV 二维
/// 码图（同一会话，扫码一样能确认），绝不编造号码。
class Pan115TvCodeLoginDialog extends StatefulWidget {
  const Pan115TvCodeLoginDialog({
    super.key,
    required this.provider,
    required this.client,
  });

  final Pan115Provider provider;
  final http.Client client;

  @override
  State<Pan115TvCodeLoginDialog> createState() =>
      _Pan115TvCodeLoginDialogState();
}

class _Pan115TvCodeLoginDialogState extends State<Pan115TvCodeLoginDialog> {
  /// 连续瞬时网络失败达到这么多次才判失败（与扫码弹窗同口径）。
  static const _maxConsecutivePollFailures = 5;

  Timer? _timer;
  String _status = '正在获取登录码…';
  String _code = '';
  String _qrImageUrl = '';
  bool _failed = false;
  bool _expired = false;
  QrLoginSession? _session;
  int _consecutivePollFailures = 0;
  bool _pollInFlight = false;

  @override
  void initState() {
    super.initState();
    unawaited(_startSession());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _startSession() async {
    try {
      final tv = await widget.provider.startTvCodeLogin(widget.client);
      if (!mounted) return;
      setState(() {
        _code = tv.code;
        _qrImageUrl = tv.qrImageUrl;
        _session = QrLoginSession(
          qrContent: tv.code,
          qrImageUrl: tv.qrImageUrl,
          message: tv.code.isEmpty
              ? '请用 115 App 扫码确认'
              : '请在手机 115 App「生活 → 设备管理 → 登录码」里输入以下号码',
          state: {'uid': tv.uid, 'time': tv.time, 'sign': tv.sign},
          expiresAt: tv.expiresAt,
        );
        _status = tv.code.isEmpty
            ? '服务端本次未下发登录码，请用 115 App 扫码确认'
            : '请在手机 115 App「生活 → 设备管理 → 登录码」里输入以下号码';
        _failed = false;
        _expired = false;
      });
      _startPolling();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _failed = true;
        _status = cloudDriveErrorMessage(e, '获取登录码失败，请检查网络后重试');
      });
    }
  }

  void _startPolling() {
    _timer?.cancel();
    _consecutivePollFailures = 0;
    _pollInFlight = false;
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _pollOnce());
  }

  Future<void> _pollOnce() async {
    final session = _session;
    if (session == null || _pollInFlight) return;
    if (DateTime.now().isAfter(session.expiresAt)) {
      _timer?.cancel();
      if (mounted) {
        setState(() {
          _expired = true;
          _status = '登录码已过期，请重新获取';
        });
      }
      return;
    }
    _pollInFlight = true;
    QrPollResult result;
    try {
      result = await widget.provider.pollTvCodeLogin(widget.client, session);
    } catch (e) {
      if (!mounted) return;
      if (isTransientCloudPollError(e)) {
        _consecutivePollFailures++;
        if (_consecutivePollFailures >= _maxConsecutivePollFailures) {
          _timer?.cancel();
          setState(() {
            _failed = true;
            _status = '网络不稳定，获取登录状态失败，请重新获取';
          });
        } else {
          setState(() => _status = '网络波动，正在重试…');
        }
        return;
      }
      _timer?.cancel();
      setState(() {
        _failed = true;
        _status = cloudDriveErrorMessage(e, '获取登录状态失败，请重新获取');
      });
      return;
    } finally {
      _pollInFlight = false;
    }
    if (!mounted) return;
    _consecutivePollFailures = 0;
    switch (result.status) {
      case QrPollStatus.success:
        _timer?.cancel();
        Navigator.of(context).pop(result.credentials);
      case QrPollStatus.expired:
        _timer?.cancel();
        setState(() {
          _expired = true;
          _status = result.message;
        });
      case QrPollStatus.failed:
        _timer?.cancel();
        setState(() {
          _failed = true;
          _status = result.message;
        });
      case QrPollStatus.scanned:
        setState(() => _status = '已扫码，请在 115 App 内确认登录');
      case QrPollStatus.waiting:
        setState(() => _status = result.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final codeWidget = _code.isNotEmpty
        ? Text(
            _code,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 32,
              fontWeight: FontWeight.bold,
              letterSpacing: 8,
            ),
          )
        : _qrImageUrl.isNotEmpty
            ? Image.network(
                _qrImageUrl,
                width: 220,
                height: 220,
                errorBuilder: (_, _, _) => const SizedBox(
                  width: 220,
                  height: 220,
                  child: Center(child: Text('二维码图片加载失败')),
                ),
              )
            : const SizedBox(
                width: 220,
                height: 220,
                child: Center(child: CircularProgressIndicator()),
              );
    return XpDialog(
      title: '115 电视端登录码',
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            codeWidget,
            const SizedBox(height: 12),
            Text(_status, textAlign: TextAlign.center),
          ],
        ),
      ),
      actions: [
        if (_expired || _failed)
          TextButton(
            onPressed: () {
              setState(() {
                _expired = false;
                _failed = false;
                _status = '正在获取登录码…';
              });
              unawaited(_startSession());
            },
            child: const Text('重新获取'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
      ],
    );
  }
}

/// 115 官方开放平台 OAuth 弹窗：扫码授权（设备码流）与粘贴
/// refresh_token 两路；令牌是开放令牌（access_token +
/// refresh_token），与 Cookie 凭证走两条引擎分支。
class Pan115OpenLoginDialog extends StatefulWidget {
  const Pan115OpenLoginDialog({
    super.key,
    required this.provider,
    required this.client,
  });

  final Pan115Provider provider;
  final http.Client client;

  @override
  State<Pan115OpenLoginDialog> createState() => _Pan115OpenLoginDialogState();
}

class _Pan115OpenLoginDialogState extends State<Pan115OpenLoginDialog> {
  static const _maxConsecutivePollFailures = 5;

  final _tokenController = TextEditingController();
  Timer? _timer;
  bool _pasteMode = false;
  bool _busy = false;
  bool _failed = false;
  bool _expired = false;
  String _status = '点「开始授权」，用 115 App 扫码确认；或切到粘贴 refresh_token。';
  String _qrcode = '';
  String _verifier = '';
  String _uid = '';
  QrLoginSession? _session;
  int _consecutivePollFailures = 0;
  bool _pollInFlight = false;

  @override
  void dispose() {
    _timer?.cancel();
    _tokenController.dispose();
    super.dispose();
  }

  Future<void> _startDeviceCode() async {
    setState(() {
      _busy = true;
      _failed = false;
      _expired = false;
      _status = '正在获取授权码…';
    });
    try {
      final auth = await widget.provider.startOpenDeviceCode(
        widget.client,
        Pan115Provider.openAppIdDefault,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _qrcode = auth.qrcode;
        _verifier = auth.verifier;
        _uid = auth.uid;
        _session = QrLoginSession(
          qrContent: auth.qrcode,
          qrImageUrl: '',
          message: '请用 115 App 扫码确认授权',
          state: {
            'uid': auth.uid,
            'time': auth.time,
            'sign': auth.sign,
          },
          expiresAt: auth.expiresAt,
        );
        _status = '请用 115 App 扫码确认授权';
      });
      _startPolling();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _failed = true;
        _status = cloudDriveErrorMessage(e, '获取授权码失败，请检查网络后重试');
      });
    }
  }

  void _startPolling() {
    _timer?.cancel();
    _consecutivePollFailures = 0;
    _pollInFlight = false;
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _pollOnce());
  }

  Future<void> _pollOnce() async {
    final session = _session;
    if (session == null || _pollInFlight) return;
    if (DateTime.now().isAfter(session.expiresAt)) {
      _timer?.cancel();
      if (mounted) {
        setState(() {
          _expired = true;
          _status = '授权码已过期，请重新获取';
        });
      }
      return;
    }
    _pollInFlight = true;
    QrPollResult result;
    try {
      result = await widget.provider.pollOpenDeviceCode(widget.client, session);
    } catch (e) {
      if (!mounted) return;
      if (isTransientCloudPollError(e)) {
        _consecutivePollFailures++;
        if (_consecutivePollFailures >= _maxConsecutivePollFailures) {
          _timer?.cancel();
          setState(() {
            _failed = true;
            _status = '网络不稳定，获取授权状态失败，请重新获取';
          });
        } else {
          setState(() => _status = '网络波动，正在重试…');
        }
        return;
      }
      _timer?.cancel();
      setState(() {
        _failed = true;
        _status = cloudDriveErrorMessage(e, '获取授权状态失败，请重新获取');
      });
      return;
    } finally {
      _pollInFlight = false;
    }
    if (!mounted) return;
    _consecutivePollFailures = 0;
    switch (result.status) {
      case QrPollStatus.success:
        _timer?.cancel();
        await _exchange();
      case QrPollStatus.expired:
        _timer?.cancel();
        setState(() {
          _expired = true;
          _status = result.message;
        });
      case QrPollStatus.failed:
        _timer?.cancel();
        setState(() {
          _failed = true;
          _status = result.message;
        });
      case QrPollStatus.scanned:
        setState(() => _status = '已扫码，请在 115 App 内确认授权');
      case QrPollStatus.waiting:
        setState(() => _status = result.message);
    }
  }

  Future<void> _exchange() async {
    setState(() => _status = '已确认，正在换取令牌…');
    try {
      final credentials = await widget.provider.exchangeOpenDeviceCode(
        widget.client,
        _uid,
        _verifier,
        clientId: Pan115Provider.openAppIdDefault,
      );
      if (!mounted) return;
      Navigator.of(context).pop(credentials);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _failed = true;
        _status = cloudDriveErrorMessage(e, '换取令牌失败，请重新授权');
      });
    }
  }

  Future<void> _loginWithPastedToken() async {
    final token = _tokenController.text.trim();
    if (token.isEmpty) {
      setState(() => _status = '请先粘贴 refresh_token');
      return;
    }
    setState(() {
      _busy = true;
      _status = '正在校验令牌…';
    });
    try {
      final credentials = await widget.provider.credentialsFromOpenRefreshToken(
        widget.client,
        token,
      );
      if (!mounted) return;
      Navigator.of(context).pop(credentials);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = cloudDriveErrorMessage(e, '令牌校验失败，请重新授权');
      });
    }
  }

  Widget _qrWidget() {
    if (_qrcode.isEmpty) return const SizedBox.shrink();
    if (_qrcode.contains('/scan/')) {
      return QrCodeWidget(
        content: _qrcode,
        size: 220,
        fallback: const SizedBox(
          width: 220,
          height: 220,
          child: Center(child: Text('二维码内容过长，无法生成图片，请复制链接')),
        ),
      );
    }
    return Image.network(
      _qrcode,
      width: 220,
      height: 220,
      errorBuilder: (_, _, _) => const SizedBox(
        width: 220,
        height: 220,
        child: Center(child: Text('二维码图片加载失败')),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return XpDialog(
      title: '115 开放平台 OAuth',
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() => _pasteMode = false),
                    child: Text(
                      '扫码授权',
                      style: TextStyle(
                        fontWeight:
                            _pasteMode ? FontWeight.normal : FontWeight.bold,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() => _pasteMode = true),
                    child: Text(
                      '粘贴 refresh_token',
                      style: TextStyle(
                        fontWeight:
                            _pasteMode ? FontWeight.bold : FontWeight.normal,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (!_pasteMode) ...[
              if (_qrcode.isEmpty)
                const Center(
                  child: Text('点下方「开始授权」，用 115 App 扫码确认。'),
                )
              else
                Center(child: _qrWidget()),
              const SizedBox(height: 12),
              Text(_status),
            ] else ...[
              const Text('从 115 开放平台授权后得到的 refresh_token 粘贴到这里。'),
              const SizedBox(height: 12),
              TextField(
                controller: _tokenController,
                maxLines: 3,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  hintText: '粘贴 refresh_token',
                ),
              ),
              const SizedBox(height: 12),
              Text(_status),
            ],
          ],
        ),
      ),
      actions: [
        if (!_pasteMode && (_failed || _expired || _qrcode.isEmpty))
          TextButton(
            onPressed: _busy ? null : _startDeviceCode,
            child: Text(_qrcode.isEmpty ? '开始授权' : '重新获取'),
          ),
        if (_pasteMode)
          FilledButton(
            onPressed: _busy ? null : _loginWithPastedToken,
            child: const Text('校验并登录'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
      ],
    );
  }
}

/// 移动云盘短信登录弹窗：手机号 + 获取验证码 + 验证码 + 登录。
///
/// 触发风控时打开内嵌滑块页（[CloudCaptchaWebViewPage]），用户在页内完成
/// 滑块后返回本弹窗等短信、输验证码登录；登录时带上发短信时返回的
/// 滑块头。发短信后 60 秒内不重复发送，避免连点刷接口。
class CloudSmsLoginDialog extends StatefulWidget {
  const CloudSmsLoginDialog({super.key, required this.provider, required this.client});

  final Yun139Provider provider;
  final http.Client client;

  @override
  State<CloudSmsLoginDialog> createState() => CloudSmsLoginDialogState();
}

class CloudSmsLoginDialogState extends State<CloudSmsLoginDialog> {
  final _phoneController = TextEditingController();
  final _codeController = TextEditingController();
  Timer? _cooldownTimer;
  int _cooldownSeconds = 0;
  bool _busy = false;
  bool _smsSent = false;
  String _status = '输入手机号获取验证码，触发验证时会打开滑块页。';
  Map<String, String> _sliderHeaders = const {};

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _phoneController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  void _startCooldown() {
    _cooldownTimer?.cancel();
    setState(() => _cooldownSeconds = 60);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_cooldownSeconds <= 1) {
        timer.cancel();
        setState(() => _cooldownSeconds = 0);
      } else {
        setState(() => _cooldownSeconds--);
      }
    });
  }

  Future<void> _sendSms() async {
    final phone = _phoneController.text.trim();
    if (phone.isEmpty) {
      setState(() => _status = '请先输入手机号');
      return;
    }
    setState(() {
      _busy = true;
      _status = '正在发送验证码…';
    });
    Yun139SmsResult result;
    try {
      result = await widget.provider.sendSms(widget.client, phone);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = '发送失败：$e';
      });
      return;
    }
    if (!mounted) return;
    if (result.requiresCaptcha) {
      setState(() {
        _busy = false;
        _status = '需要完成滑块验证，正在打开验证页…';
      });
      final completed = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => CloudCaptchaWebViewPage(url: result.captchaUrl),
        ),
      );
      if (!mounted) return;
      if (completed == true) {
        setState(() {
          _sliderHeaders = result.sliderHeaders;
          _smsSent = true;
          _status = '滑块已完成，请查收短信验证码并输入，60 秒后可重发。';
        });
        _startCooldown();
      } else {
        setState(() => _status = '滑块验证未完成，请重新获取验证码。');
      }
      return;
    }
    setState(() {
      _busy = false;
      _smsSent = true;
      _status = result.message;
    });
    _startCooldown();
  }

  Future<void> _login() async {
    setState(() {
      _busy = true;
      _status = '正在登录…';
    });
    try {
      final credentials = await widget.provider.loginWithSms(
        widget.client,
        _phoneController.text,
        _codeController.text,
        sliderHeaders: _sliderHeaders,
      );
      if (!mounted) return;
      Navigator.of(context).pop(credentials);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = '登录失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return XpDialog(
      title: '移动云盘短信登录',
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _phoneController,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                labelText: '手机号',
                hintText: '11 位移动手机号',
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _codeController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      labelText: '短信验证码',
                      hintText: '6 位数字',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: (_busy || _cooldownSeconds > 0) ? null : _sendSms,
                  child: Text(
                    _cooldownSeconds > 0 ? '$_cooldownSeconds 秒后重发' : '获取验证码',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(_status),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: (_busy || !_smsSent) ? null : _login,
          child: const Text('登录'),
        ),
      ],
    );
  }
}

/// 滑块验证内嵌页：最小 WebView（多源合映换 DS 的 flutter_inappwebview，
/// 不复用清关页——那页绑的是 cf_clearance 回填逻辑，与滑块无关）。
///
/// 滑块完成没有可监听的可靠信号（源头前端也是 iframe + 用户自行返回
/// 等短信），所以这里不猜“完成了”：用户在页内完成滑块后自己点
/// “我已完成验证”返回；点返回不代表服务端已通过，短信没来就重发。
class CloudCaptchaWebViewPage extends StatefulWidget {
  const CloudCaptchaWebViewPage({super.key, required this.url});

  final String url;

  @override
  State<CloudCaptchaWebViewPage> createState() => CloudCaptchaWebViewPageState();
}

class CloudCaptchaWebViewPageState extends State<CloudCaptchaWebViewPage> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('滑块验证')),
      body: Column(
        children: [
          Expanded(
            child: InAppWebView(
              initialUrlRequest: URLRequest(url: WebUri(widget.url)),
              initialSettings: InAppWebViewSettings(
                javaScriptEnabled: true,
                domStorageEnabled: true,
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('请在上方页面内完成滑块验证，完成后点下面按钮返回，等待短信验证码。'),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.of(context).pop(false),
                          child: const Text('取消'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton(
                          onPressed: () => Navigator.of(context).pop(true),
                          child: const Text('我已完成验证'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 登入中心的网盘账号区：五家各一行（显示名 + 状态 + 登录/退出钮）。
///
/// 状态现读凭证存储：未登录 / 已登录（凭证带 label 昵称时显示
/// 昵称）。登录走 [startCloudDriveLogin] 共享入口，退出走
/// [logoutCloudDrive]（清凭证 + 刷新站表）；动作后重读状态自刷新。
/// 存储与 provider 列表可注入（单测用假存储渲染未登录态）。
class CloudDriveAccountSection extends StatefulWidget {
  const CloudDriveAccountSection({
    super.key,
    this.store,
    this.providers,
    this.titleStyle,
    this.textColor,
    this.subTextColor,
  });

  /// 注入凭证存储（单测用）；为空时走 [CloudDriveFactory] 单例。
  final CloudCredentialStore? store;

  /// 注入网盘列表（单测用）；为空时用五家真实 provider。
  final List<CloudDriveProvider>? providers;

  final TextStyle? titleStyle;
  final Color? textColor;
  final Color? subTextColor;

  @override
  State<CloudDriveAccountSection> createState() =>
      _CloudDriveAccountSectionState();
}

class _CloudDriveAccountSectionState extends State<CloudDriveAccountSection> {
  final _client = http.Client();
  late final List<CloudDriveProvider> _providers =
      widget.providers ?? createCloudDriveProviders();
  CloudCredentialStore? _store;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_init());
  }

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }

  Future<void> _init() async {
    final store = widget.store ?? await CloudDriveFactory.credentialStore();
    if (!mounted) return;
    setState(() {
      _store = store;
      _loading = false;
    });
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _login(CloudDriveProvider provider) async {
    final store = _store;
    if (store == null) return;
    final ok = await startCloudDriveLogin(
      context,
      provider: provider,
      client: _client,
      store: store,
      onError: _snack,
    );
    if (!mounted) return;
    if (ok) _snack('${provider.displayName}登录成功，已加入站源列表');
    setState(() {});
  }

  Future<void> _logout(CloudDriveProvider provider) async {
    final store = _store;
    if (store == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => XpDialog(
        title: '退出${provider.displayName}？',
        content: const Text('退出后该网盘会从站源列表里消失，文件本身不受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('退出'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await logoutCloudDrive(store, provider.id);
    if (!mounted) return;
    _snack('已退出${provider.displayName}');
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final store = _store;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 8),
          child: Text(
            '网盘账号',
            style:
                widget.titleStyle ??
                const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
          ),
        ),
        if (_loading || store == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Center(child: CircularProgressIndicator()),
          )
        else
          for (final provider in _providers)
            _row(provider, store.load(provider.id)),
      ],
    );
  }

  Widget _row(CloudDriveProvider provider, CloudCredentials? credentials) {
    final loggedIn = credentials != null;
    final label = credentials?.label ?? '';
    final textColor = widget.textColor ?? Colors.white;
    final subColor = widget.subTextColor ?? Colors.white70;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  provider.displayName,
                  style: TextStyle(color: textColor, fontSize: 15),
                ),
                const SizedBox(height: 2),
                Text(
                  loggedIn
                      ? (label.isNotEmpty ? '已登录 · $label' : '已登录')
                      : '未登录',
                  style: TextStyle(color: subColor, fontSize: 13),
                ),
              ],
            ),
          ),
          if (loggedIn)
            OutlinedButton(
              onPressed: () => _logout(provider),
              child: const Text('退出'),
            )
          else
            FilledButton(
              onPressed: () => _login(provider),
              child: const Text('登录'),
            ),
        ],
      ),
    );
  }
}
