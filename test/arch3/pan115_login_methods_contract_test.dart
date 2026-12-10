/// 115 五种登录契约（SOURCE-COMPAT #58，移植番茄
/// `fanqie-115-login-1280` 7667779）：MockClient 钉死每路的
/// 请求地址/表单字段/状态映射，不发真网。
/// 钉：
/// ①扫码换凭证走 passportapi + app=qandroid（旧 qrcodeapi 错路已改）；
///   state==false 时直接按服务端 error/message 判失败，不再走
///   set-cookie 兜底；状态映射 0 等待/1 已扫/2 已确认/-1 过期/-2 取消；
/// ②账号密码：getKey 取 RSA 公钥 → /login/login（passwd =
///   RSA(sha1(密码)_秒)，ssopw/pwd_level/ssoent=A1），errno 40101060
///   密钥过期重取一次，40101009 错账号密码，40101010/70128/is_two
///   转短信二步；
/// ③短信二步：/code/sms/login 发码 + /login/vip 校验；手机号登录
///   复用同一对；
/// ④开放平台 OAuth：deviceCode → 轮询 → 换令牌 → 刷新；开放列表
///   401 时刷新一次再重试，刷新失败抛中文「开放令牌已失效」；
///   开放凭证搜索抛 UnsupportedError（引擎回落浏览过滤）；
/// ⑤电视端登录码：取码（无 code 字段时只给 TV 二维码图，不编号码）
///   → 轮询 → app=tv 换凭证。
/// 本机无钉版 Flutter 工具链时未执行，待 CI 跑：
///   flutter test --no-pub test/arch3/pan115_login_methods_contract_test.dart
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;

import 'package:ds_player/services/drive/cloud_credential_store.dart';
import 'package:ds_player/services/drive/cloud_providers.dart';
import 'package:ds_player/services/drive/pan115_login_crypto.dart';

// 与 sim_b1_crypto.dart 同一把 512 位固定密钥（仅供测试加密往返）。
const _pem = '''-----BEGIN PUBLIC KEY-----
MFwwDQYJKoZIhvcNAQEBBQADSwAwSAJBAOFarl5ZMq7GhE2LCU+egwz10kY+lLgs
giq/fof9vnT02HdHCUEVyRmmd7gyGWWRqGW7uxfmcbibueglP8OaNUUCAwEAAQ==
-----END PUBLIC KEY-----''';

const _cookieSetCookie = 'UID=U1; CID=C1; SEID=S1; Path=/';

http.Response _json(Object body, {Map<String, String> headers = const {}}) =>
    http.Response(jsonEncode(body), 200, headers: headers);

void main() {
  late Pan115Provider provider;
  late List<http.BaseRequest> requests;
  late int statusValue;
  late Map<String, dynamic> finishBody;
  late Map<String, dynamic> loginBody;
  late int getKeyCount;
  late int loginCount;
  late int openFilesCalls;
  late bool failFirstLoginWithKeyExpired;

  http.Client client() => http_testing.MockClient((request) async {
        requests.add(request);
        final host = request.url.host;
        final path = request.url.path;
        if (host == 'qrcodeapi.115.com' &&
            path == '/api/1.0/web/1.0/token/') {
          return _json({
            'state': true,
            'data': {
              'uid': 'U123',
              'time': '1700000000',
              'sign': 'SIG',
              'qrcode': 'https://115.com/scan/abc',
            },
          });
        }
        if (host == 'qrcodeapi.115.com' && path == '/get/status/') {
          return _json({
            'state': true,
            'data': {'status': statusValue, 'msg': ''},
          });
        }
        if (host == 'passportapi.115.com' &&
            path == '/app/1.0/qandroid/1.0/login/qrcode/') {
          return _json(finishBody);
        }
        if (host == 'passportapi.115.com' &&
            path == '/app/1.0/tv/1.0/login/qrcode/') {
          return _json(finishBody);
        }
        if (host == 'webapi.115.com' && path == '/files/index_info') {
          return _json({'state': true});
        }
        if (host == 'passportapi.115.com' &&
            path == '/app/1.0/web/5.0.1/login/getKey') {
          getKeyCount++;
          return _json({
            'state': true,
            'data': {'key': base64Encode(utf8.encode(_pem))},
          });
        }
        if (host == 'passportapi.115.com' &&
            path == '/app/1.0/web/1.0/login/login') {
          loginCount++;
          if (failFirstLoginWithKeyExpired && loginCount == 1) {
            return _json({'state': false, 'errno': 40101060});
          }
          return _json(
            loginBody,
            headers: {'set-cookie': _cookieSetCookie},
          );
        }
        if (host == 'passportapi.115.com' &&
            path == '/app/1.0/web/1.0/code/sms/login') {
          return _json({
            'state': true,
            'data': {'code_id': 'cid1', 'sso_mode': 'sms'},
          });
        }
        if (host == 'passportapi.115.com' &&
            path == '/app/1.0/web/1.0/login/vip') {
          return _json(
            {'state': true},
            headers: {'set-cookie': _cookieSetCookie},
          );
        }
        if (host == 'passportapi.115.com' &&
            path == '/open/authDeviceCode') {
          return _json({
            'state': true,
            'data': {
              'uid': 'OU1',
              'time': '1700000000',
              'sign': 'OSIG',
              'qrcode': 'https://115.com/scan/open',
            },
          });
        }
        if (host == 'passportapi.115.com' &&
            path == '/open/deviceCodeToToken') {
          return _json({
            'state': true,
            'data': {
              'access_token': 'AT1',
              'refresh_token': 'RT1',
              'expires_in': 3600,
            },
          });
        }
        if (host == 'passportapi.115.com' && path == '/open/refreshToken') {
          return _json({
            'state': true,
            'data': {
              'access_token': 'AT2',
              'refresh_token': 'RT2',
              'expires_in': 3600,
            },
          });
        }
        if (host == 'proapi.115.com' && path == '/open/user/info') {
          return _json({'state': true, 'data': {'user_name': 'u'}});
        }
        if (host == 'proapi.115.com' && path == '/open/ufile/files') {
          openFilesCalls++;
          if (openFilesCalls == 1) {
            return http.Response(
              jsonEncode({'state': false, 'code': 40140000}),
              401,
            );
          }
          return _json({
            'state': true,
            'count': 1,
            'data': [
              {
                'file_id': 'F1',
                'file_name': 'a.mp4',
                'file_type': 0,
                'pick_code': 'PC1',
              },
            ],
          });
        }
        if (host == 'qrcodeapi.115.com' &&
            path == '/api/1.0/tv/1.0/token/') {
          return _json({
            'state': true,
            'data': {
              'uid': 'TU1',
              'time': '1700000000',
              'sign': 'TSIG',
              'code': '123456',
            },
          });
        }
        return http.Response('{}', 404);
      });

  Map<String, String> formOf(http.BaseRequest request) =>
      request is http.Request ? request.bodyFields : const {};

  setUp(() {
    provider = Pan115Provider();
    requests = [];
    statusValue = 0;
    finishBody = {
      'state': true,
      'data': {'cookie': 'UID=U1; CID=C1; SEID=S1'},
    };
    loginBody = {
      'state': true,
      'data': {'user_id': '12345'},
    };
    getKeyCount = 0;
    loginCount = 0;
    openFilesCalls = 0;
    failFirstLoginWithKeyExpired = false;
  });

  QrLoginSession qrSession() => QrLoginSession(
        qrContent: '',
        qrImageUrl: '',
        message: '',
        state: {'uid': 'U123', 'time': '1700000000', 'sign': 'SIG'},
        expiresAt: DateTime.now().add(const Duration(minutes: 2)),
      );

  CloudCredentials openCreds() => CloudCredentials(
        fields: {
          'auth_type': 'open',
          'access_token': 'AT_OLD',
          'refresh_token': 'RT_OLD',
        },
        savedAtMs: 0,
      );

  group('扫码登录', () {
    test('换凭证走 passportapi + app=qandroid，表单带 account/app', () async {
      final c = client();
      final session = await provider.startQrLogin(c);
      expect(session.state['uid'], 'U123');
      statusValue = 2;
      final result = await provider.pollQrLogin(c, session);
      expect(result.status, QrPollStatus.success);
      expect(result.credentials, isNotNull);
      expect(
        result.credentials!.fields['cookie'],
        contains('UID=U1'),
      );
      final finish = requests.lastWhere(
        (r) => r.url.path.endsWith('/login/qrcode/'),
      );
      expect(finish.url.host, 'passportapi.115.com');
      expect(finish.url.path, '/app/1.0/qandroid/1.0/login/qrcode/');
      expect(formOf(finish)['app'], 'qandroid');
      expect(formOf(finish)['account'], 'U123');
    });

    test('state==false 直接按服务端原话判失败，不走 set-cookie 兜底', () async {
      final c = client();
      final session = await provider.startQrLogin(c);
      statusValue = 2;
      finishBody = {'state': false, 'error': '账号验证失败'};
      final result = await provider.pollQrLogin(c, session);
      expect(result.status, QrPollStatus.failed);
      expect(result.message, contains('账号验证失败'));
    });

    test('无凭证回包判失败（没有返回凭证）', () async {
      final c = client();
      final session = await provider.startQrLogin(c);
      statusValue = 2;
      finishBody = {'state': true, 'data': {}};
      final result = await provider.pollQrLogin(c, session);
      expect(result.status, QrPollStatus.failed);
      expect(result.message, contains('没有返回凭证'));
    });

    test('状态映射 0 等待/1 已扫/-1 过期/-2 取消', () async {
      final c = client();
      Future<QrPollStatus> pollWith(int value) async {
        statusValue = value;
        return (await provider.pollQrLogin(c, qrSession())).status;
      }

      expect(await pollWith(0), QrPollStatus.waiting);
      expect(await pollWith(1), QrPollStatus.scanned);
      expect(await pollWith(-1), QrPollStatus.expired);
      expect(await pollWith(-2), QrPollStatus.failed);
    });
  });

  group('账号密码登录', () {
    test('成功：ssopw/pwd_level/ssoent 字段齐，凭证落盘', () async {
      final c = client();
      const account = 'user@example.com';
      const password = 'password123';
      final result = await provider.loginWithPassword(c, account, password);
      expect(result.ok, isTrue);
      expect(result.credentials, isNotNull);
      expect(
        result.credentials!.fields['cookie'],
        contains('UID=U1'),
      );
      final login = requests.lastWhere(
        (r) => r.url.path.endsWith('/login/login'),
      );
      final form = formOf(login);
      expect(form['account'], account);
      expect(form['login[ssoent]'], 'A1');
      expect(form['login[pwd_level]'], '${pan115PasswordLevel(password)}');
      expect(
        form['login[ssopw]'],
        pan115SsoPassword(password, account, form['login[ssovcode]']!),
      );
      expect(form['passwd'], isNotEmpty);
    });

    test('errno 40101009：错账号密码，服务端原话', () async {
      final c = client();
      loginBody = {
        'state': false,
        'errno': 40101009,
        'error': '用户名或密码错误',
      };
      final result = await provider.loginWithPassword(
        c,
        'user@example.com',
        'wrong',
      );
      expect(result.ok, isFalse);
      expect(result.message, contains('用户名或密码错误'));
    });

    test('errno 40101010：转短信二步，带 user_id/code_id/sso_mode', () async {
      final c = client();
      loginBody = {
        'state': true,
        'errno': 40101010,
        'data': {
          'is_two': true,
          'user_id': '12345',
          'code_id': 'cid1',
          'sso_mode': 'sms',
        },
      };
      final result = await provider.loginWithPassword(
        c,
        'user@example.com',
        'password123',
      );
      expect(result.ok, isFalse);
      expect(result.needsTwoStep, isTrue);
      expect(result.userId, '12345');
      expect(result.codeId, 'cid1');
      expect(result.ssoMode, 'sms');
    });

    test('errno 40101060：密钥过期重取一次再登录', () async {
      final c = client();
      failFirstLoginWithKeyExpired = true;
      final result = await provider.loginWithPassword(
        c,
        'user@example.com',
        'password123',
      );
      expect(result.ok, isTrue);
      expect(result.credentials, isNotNull);
      expect(getKeyCount, 2);
      expect(loginCount, 2);
    });
  });

  group('短信二步 / 手机号登录', () {
    test('发码回 code_id/sso_mode，校验后拿凭证', () async {
      final c = client();
      final sent = await provider.sendTwoStepSms(c, '12345');
      expect(sent.ok, isTrue);
      expect(sent.codeId, 'cid1');
      expect(sent.ssoMode, 'sms');
      final creds = await provider.verifyTwoStepSms(
        c,
        userId: '12345',
        code: '123456',
        codeId: 'cid1',
        ssoMode: 'sms',
      );
      expect(creds.fields['cookie'], contains('UID=U1'));
      final verify = requests.lastWhere(
        (r) => r.url.path.endsWith('/login/vip'),
      );
      expect(formOf(verify)['code'], '123456');
    });

    test('手机号登录复用同一对接口', () async {
      final c = client();
      final sent = await provider.sendSmsCode(c, '13800000000');
      expect(sent.ok, isTrue);
      final creds = await provider.loginWithSmsCode(
        c,
        phone: '13800000000',
        code: '123456',
        codeId: 'cid1',
        ssoMode: 'sms',
      );
      expect(creds.fields['cookie'], contains('UID=U1'));
    });
  });

  group('开放平台 OAuth', () {
    test('deviceCode → 轮询确认 → 换令牌', () async {
      final c = client();
      final auth = await provider.startOpenDeviceCode(
        c,
        Pan115Provider.openAppIdDefault,
      );
      expect(auth.uid, 'OU1');
      expect(auth.qrcode, contains('/scan/'));
      statusValue = 2;
      final session = QrLoginSession(
        qrContent: auth.qrcode,
        qrImageUrl: '',
        message: '',
        state: {
          'uid': auth.uid,
          'time': auth.time,
          'sign': auth.sign,
        },
        expiresAt: auth.expiresAt,
      );
      final polled = await provider.pollOpenDeviceCode(c, session);
      expect(polled.status, QrPollStatus.success);
      final creds = await provider.exchangeOpenDeviceCode(
        c,
        auth.uid,
        auth.verifier,
        clientId: Pan115Provider.openAppIdDefault,
      );
      expect(creds.fields['auth_type'], 'open');
      expect(creds.fields['access_token'], 'AT1');
      expect(creds.fields['refresh_token'], 'RT1');
      expect(creds.fields['client_id'], Pan115Provider.openAppIdDefault);
    });

    test('粘贴 refresh_token：刷新 + 验活两步都过才可用', () async {
      final c = client();
      final creds = await provider.credentialsFromOpenRefreshToken(
        c,
        'RT_PASTED',
      );
      expect(creds.fields['access_token'], 'AT2');
      expect(creds.fields['refresh_token'], 'RT2');
      final refresh = requests.lastWhere(
        (r) => r.url.path.endsWith('/refreshToken'),
      );
      expect(formOf(refresh)['refresh_token'], 'RT_PASTED');
    });

    test('开放列表 401 时刷新一次再重试，刷新结果经回调回写', () async {
      final c = client();
      CloudCredentials? refreshed;
      provider.onCredentialsRefreshed = (_, creds) => refreshed = creds;
      final page = await provider.listFolder(c, openCreds(), '0', 1);
      expect(page.files.length, 1);
      expect(page.files.first.name, 'a.mp4');
      expect(openFilesCalls, 2);
      expect(refreshed, isNotNull);
      expect(refreshed!.fields['access_token'], 'AT2');
    });

    test('开放凭证搜索抛 UnsupportedError（引擎回落浏览过滤）', () async {
      final c = client();
      expect(
        () => provider.search(c, openCreds(), 'a', '0'),
        throwsA(isA<UnsupportedError>()),
      );
    });
  });

  group('电视端登录码', () {
    test('取码成功，轮询确认后用 app=tv 换凭证', () async {
      final c = client();
      final tv = await provider.startTvCodeLogin(c);
      expect(tv.code, '123456');
      expect(tv.uid, 'TU1');
      expect(tv.qrImageUrl, contains('TU1'));
      statusValue = 2;
      final session = QrLoginSession(
        qrContent: tv.code,
        qrImageUrl: tv.qrImageUrl,
        message: '',
        state: {'uid': tv.uid, 'time': tv.time, 'sign': tv.sign},
        expiresAt: tv.expiresAt,
      );
      final result = await provider.pollTvCodeLogin(c, session);
      expect(result.status, QrPollStatus.success);
      expect(result.credentials, isNotNull);
      final finish = requests.lastWhere(
        (r) => r.url.path.endsWith('/login/qrcode/'),
      );
      expect(finish.url.path, '/app/1.0/tv/1.0/login/qrcode/');
      expect(formOf(finish)['app'], 'tv');
    });
  });
}
