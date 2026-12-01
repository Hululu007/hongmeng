/// 移动云盘（139 云盘）的短信登录 + 文件列表 + 直链客户端。
///
/// 协议来源：TVBox_Web 的 index.js 里 new139 实现的协议事实（接口地址、
/// 请求字段、请求头、AES 信封格式、滑块页地址），本文件按协议自己实现，
/// 不抄它的代码。登录走手机号 + 短信验证码，没有扫码登录，所以
/// [CloudDriveProvider] 的扫码方法抛 [UnsupportedError]，登录中心改走
/// 本文件的短信方法（与阿里手动粘贴凭证走具体类方法的口径一致）。
///
/// 登录有两条通道，与源头一致：先走免滑块通道（AES 加密信封 + 拼图
/// 校验），触发风控/协议对不上时落到普通通道（明文 JSON，风控时弹
/// 滑块页，滑块在内嵌页里完成）。两条通道的登录响应都是 AES-128-ECB
/// 加密的十六进制字符串，各用各的密钥与格式，见信封函数注释。
///
/// 设备信息：登录时随机一台国产安卓机型（品牌/型号/系统/分辨率取自
/// 源头同一张设备表），登录成功后把设备信息随凭证一起存进
/// [CloudCredentialStore]，列表/直链/刷新都用凭证里的同一套设备信息，
/// 不每次重随机。设备信息只在登录前存在实例内存里，登录中心一次登录
/// 流程内复用同一个 provider 实例，设备不会中途换。
///
/// 未实测：短信、滑块、列表、直链、刷新五步都需真账号，均未实测，
/// 列为手机待验。列表里的缩略图与时长字段源头映射里没取（它只取了
/// id/名/大小/时间/类型），这里按它请求的 fields（thumbnailUrls、
/// mediaMetaInfo）尽力解析，形状对不上时按“没有”处理，不猜。
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'package:ds_player/utils/json_utils.dart';

import 'cloud_aes.dart';
import 'cloud_credential_store.dart';
import 'cloud_drive_types.dart';
import 'cloud_providers.dart';

part 'cloud_provider_139_provider.dart';

// ---------------------------------------------------------------------------
// 常量：接口地址与协议参数（源头 new139 配置的事实值）
// ---------------------------------------------------------------------------

const _appVersion = '13.1.0';
const _loginVersion = '30131040';
const _appChannel = '10000023';
const _smsUrl = 'https://user-njs.yun.139.com/user/sms/getSmsCode';
const _verifyUrl = 'https://user-njs.yun.139.com/user/verfycode';
const _loginUrl = 'https://user-njs.yun.139.com/user/thirdlogin';
const _refreshUrl = 'https://user-njs.yun.139.com/user/auth/refreshToken';
const _mineListUrl = 'https://personal-kd-njs.yun.139.com/hcy/file/list';
const _mineDownloadUrl =
    'https://personal-kd-njs.yun.139.com/hcy/file/getDownloadUrl';
const _mineCreateUrl = 'https://personal-kd-njs.yun.139.com/hcy/file/create';
const _mineMoveUrl =
    'https://personal-kd-njs.yun.139.com/hcy/file/batchMove';
const _captchaPageBase = 'https://yun.139.com/fe/captcha/?data=';
const _mineListFields =
    'thumbnailUrls,addressDetail,mediaMetaInfo,metadataAuditInfo,userTags,'
    'contentAuditInfo,starredAt,starred,localCreatedAt,localUpdatedAt';
const _minePageSize = 100;

/// 滑块通道登录响应的解密密钥（AES-128-ECB，十六进制密文，无旋转）。
const _sliderLoginKey = 'qPqDw263XgFgL3u8';

/// 免滑块通道接口信封的密钥（24 字节，走 AES-192-CBC，IV 前置）。
const _apiEnvelopeKey = '2olBaQGYnEKoStYomsd1n7ax';

/// 免滑块拼图校验数据的密钥（AES-128-CBC，IV 前置）。
const _puzzleKey = 'CREATPUZZLE03F9A';

/// 免滑块通道登录请求/响应的密钥（AES-128-ECB，密文旋转 5 字节后转 hex）。
const _noSliderLoginKey = 'gB^gGdQHX1l+XteY';

const _playUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/111.0.0.0 Safari/537.36 115Browser/26.0.7.2';
const _playReferer = 'https://yun.139.com/';

const _authTimeout = Duration(seconds: 25);
const _dataTimeout = Duration(seconds: 15);

/// 短信通道记忆的有效期（源头 login_attempt 30 分钟过期）。
const _smsModeTtl = Duration(minutes: 30);

/// token 提前多久刷新（源头 5 分钟窗口）。
const _refreshEarlyWindow = Duration(minutes: 5);

// ---------------------------------------------------------------------------
// 设备信息
// ---------------------------------------------------------------------------

/// 一台虚拟安卓设备（品牌/型号/系统/分辨率 + 派生的两个请求头值）。
class Yun139DeviceInfo {
  const Yun139DeviceInfo({
    required this.brand,
    required this.model,
    required this.os,
    required this.screen,
    required this.deviceId,
    required this.deviceInfo,
    required this.userAgent,
  });

  final String brand;
  final String model;
  final String os;
  final String screen;
  final String deviceId;

  /// `x-DeviceInfo` / `x-yun-client-info` 头的值（`|` 分隔的设备串）。
  final String deviceInfo;

  /// `x-yun-user-agent` 头的值。
  final String userAgent;

  /// 从已存凭证里还原（只认两个头值，其余字段为空，不影响请求）。
  factory Yun139DeviceInfo.fromStored({
    required String deviceInfo,
    required String userAgent,
  }) =>
      Yun139DeviceInfo(
        brand: '',
        model: '',
        os: '',
        screen: '',
        deviceId: '',
        deviceInfo: deviceInfo,
        userAgent: userAgent,
      );

  /// 随机一台设备（源头同一张设备表 + 16 字节随机设备 id）。
  factory Yun139DeviceInfo.generate([Random? random]) {
    final rng = random ?? Random.secure();
    final entry = _deviceTable[rng.nextInt(_deviceTable.length)];
    final deviceId = [
      for (var i = 0; i < 16; i++) rng.nextInt(256),
    ].map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase();
    final deviceInfo = [
      '1',
      '127.0.0.1',
      '1',
      _appVersion,
      entry.$1,
      entry.$2,
      deviceId,
      '02-00-00-00-00-00',
      entry.$3,
      entry.$4,
      'zh',
      '',
      '',
      '',
      '000',
      '0',
      '',
    ].join('|');
    return Yun139DeviceInfo(
      brand: entry.$1,
      model: entry.$2,
      os: entry.$3,
      screen: entry.$4,
      deviceId: deviceId,
      deviceInfo: deviceInfo,
      userAgent: 'android|${entry.$2}|${entry.$3}|mCloud$_appVersion-000',
    );
  }
}

/// 设备表：（品牌，型号，系统，分辨率），与源头 new139 的表一致。
const _deviceTable = <(String, String, String, String)>[
  ('OPPO', 'PMT110', 'android 16', '1080X2252'),
  ('OPPO', 'PKH110', 'android 15', '1240X2772'),
  ('OPPO', 'PHZ110', 'android 14', '1080X2412'),
  ('OPPO', 'PGEM10', 'android 13', '1440X3216'),
  ('OPPO', 'CPH2521', 'android 14', '1080X2400'),
  ('vivo', 'V2303A', 'android 15', '1260X2800'),
  ('vivo', 'V2324A', 'android 14', '1260X2800'),
  ('vivo', 'V2241A', 'android 13', '1080X2400'),
  ('vivo', 'V2405A', 'android 15', '1260X2800'),
  ('vivo', 'V2338A', 'android 14', '1080X2400'),
  ('iQOO', 'V2304A', 'android 14', '1260X2800'),
  ('iQOO', 'V2329A', 'android 15', '1440X3200'),
  ('iQOO', 'V2232A', 'android 13', '1080X2400'),
  ('Xiaomi', '2211133C', 'android 14', '1220X2712'),
  ('Xiaomi', '23116PN5BC', 'android 15', '1440X3200'),
  ('Xiaomi', '24031PN0DC', 'android 14', '1200X2670'),
  ('Xiaomi', '2304FPN6DC', 'android 13', '1080X2400'),
  ('Xiaomi', '2210132C', 'android 13', '1080X2400'),
  ('Redmi', '23078RKD5C', 'android 14', '1220X2712'),
  ('Redmi', '2311DRK48C', 'android 14', '1080X2400'),
  ('Redmi', '22041216C', 'android 13', '1080X2400'),
  ('Redmi', '24069RA21C', 'android 15', '1220X2712'),
  ('HONOR', 'PGT-AN10', 'android 14', '1312X2848'),
  ('HONOR', 'BVL-AN16', 'android 15', '1280X2800'),
  ('HONOR', 'MAG-AN00', 'android 13', '1200X2664'),
  ('HONOR', 'REA-AN00', 'android 14', '1224X2700'),
  ('HONOR', 'CLK-AN00', 'android 13', '1080X2400'),
  ('HUAWEI', 'BRA-AL00', 'android 12', '1260X2800'),
  ('HUAWEI', 'ALN-AL00', 'android 12', '1212X2616'),
  ('HUAWEI', 'ADY-AL00', 'android 12', '1080X2388'),
  ('HUAWEI', 'MNA-AL00', 'android 12', '1200X2652'),
  ('OnePlus', 'PJD110', 'android 15', '1240X2772'),
  ('OnePlus', 'PHB110', 'android 14', '1240X2772'),
  ('OnePlus', 'CPH2449', 'android 13', '1440X3216'),
  ('realme', 'RMX3708', 'android 14', '1240X2772'),
  ('realme', 'RMX3820', 'android 13', '1080X2412'),
  ('realme', 'RMX3852', 'android 14', '1080X2400'),
  ('Meizu', 'M2392', 'android 14', '1080X2400'),
  ('Meizu', 'M381Q', 'android 13', '1080X2400'),
  ('ZTE', 'A2024P', 'android 13', '1116X2480'),
];

// ---------------------------------------------------------------------------
// 线上格式：AES 信封（源头 pa0/ma0/oRt/sRt/gRt 的行为，代码自己写）
// ---------------------------------------------------------------------------

/// 接口信封加密：AES-CBC（密钥长度定 128/192/256），随机 IV 前置，整体
/// base64。免滑块短信/验证接口与拼图校验数据都用这个格式。
String yun139ApiEnvelopeEncrypt(
  String plaintext,
  String key, {
  Uint8List? ivBytes,
}) {
  final iv = ivBytes ??
      Uint8List.fromList(
        List<int>.generate(16, (_) => Random.secure().nextInt(256)),
      );
  final cipher = aesCbcEncrypt(
    Uint8List.fromList(utf8.encode(key)),
    iv,
    Uint8List.fromList(utf8.encode(plaintext)),
  );
  final combined = Uint8List(iv.length + cipher.length)
    ..setAll(0, iv)
    ..setAll(iv.length, cipher);
  return base64Encode(combined);
}

/// 接口信封解密：去引号/空白后 base64 解码，前 16 字节是 IV，余下解密。
/// 密文过短或填充不对抛 [FormatException]。
String yun139ApiEnvelopeDecrypt(String envelope, String key) {
  final cleaned = envelope.trim().replaceAll('"', '');
  final bytes = base64Decode(_padBase64(cleaned));
  if (bytes.length <= 16) {
    throw const FormatException('移动云盘信封密文长度无效');
  }
  final plain = aesCbcDecrypt(
    Uint8List.fromList(utf8.encode(key)),
    Uint8List.sublistView(bytes, 0, 16),
    Uint8List.sublistView(bytes, 16),
  );
  return utf8.decode(plain);
}

/// 免滑块登录载荷加密：AES-128-ECB 加密后，把最后 5 个字节挪到最前面，
/// 再转十六进制。请求体与响应里的 `data` 字段都用这个格式。
String yun139LoginPayloadEncrypt(String plaintext, String key) {
  final cipher = aesEcbEncrypt(
    Uint8List.fromList(utf8.encode(key)),
    Uint8List.fromList(utf8.encode(plaintext)),
  );
  return _bytesToHex(_rotateTailToFront(cipher));
}

/// 免滑块登录载荷解密：十六进制解码后，把最前 5 个字节挪回最后，再
/// AES-128-ECB 解密。
String yun139LoginPayloadDecrypt(String hexText, String key) {
  final plain = aesEcbDecrypt(
    Uint8List.fromList(utf8.encode(key)),
    _rotateFrontToTail(_hexToBytes(hexText.trim())),
  );
  return utf8.decode(plain);
}

/// 滑块通道登录响应解密：十六进制解码后直接 AES-128-ECB 解密（不旋转）。
String yun139SliderLoginDecrypt(String hexText, String key) {
  final plain = aesEcbDecrypt(
    Uint8List.fromList(utf8.encode(key)),
    _hexToBytes(hexText.trim()),
  );
  return utf8.decode(plain);
}

Uint8List _rotateTailToFront(Uint8List bytes) {
  if (bytes.length < 5) return bytes;
  final out = Uint8List(bytes.length)
    ..setAll(0, bytes.sublist(bytes.length - 5))
    ..setAll(5, bytes.sublist(0, bytes.length - 5));
  return out;
}

Uint8List _rotateFrontToTail(Uint8List bytes) {
  if (bytes.length < 5) return bytes;
  final out = Uint8List(bytes.length)
    ..setAll(0, bytes.sublist(5))
    ..setAll(bytes.length - 5, bytes.sublist(0, 5));
  return out;
}

String _bytesToHex(Uint8List bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

Uint8List _hexToBytes(String hex) {
  final cleaned = hex.replaceAll(RegExp(r'\s'), '');
  if (cleaned.length.isOdd) {
    throw const FormatException('十六进制字符串长度必须是偶数');
  }
  final out = Uint8List(cleaned.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(cleaned.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

String _padBase64(String value) {
  final stripped = value.replaceAll(RegExp(r'\s'), '');
  return stripped + '=' * (-stripped.length % 4);
}

// ---------------------------------------------------------------------------
// 滑块页地址与滑块登录头（源头 ta0/ra0 的行为）
// ---------------------------------------------------------------------------

/// 滑块验证页地址：`data` 参数是标准 base64 的 JSON（captchaType 2 +
/// 手机号参数 + 渠道/设备头），与源头 iframe 用的地址一致。
String yun139CaptchaUrl(String phone, Yun139DeviceInfo device) {
  final payload = {
    'captchaType': 2,
    'params': {
      'clientType': '414',
      'nationCode': '+86',
      'phoneNumber': phone,
      'reqType': '3',
    },
    'headers': {
      'x-yun-app-channel': _appChannel,
      'x-yun-client-info': device.deviceInfo,
    },
  };
  final encoded = base64Encode(utf8.encode(JsonUtils.encode(payload)));
  return '$_captchaPageBase$encoded';
}

/// 滑块通道登录时附带的 H5 设备头（源头按固定桌面 UA 派生，与设备表
/// 无关）：`x-DeviceInfo` / `x-yun-client-info` / `x-NationCode`。
Map<String, String> yun139SliderLoginHeaders() {
  const userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';
  const platform = 'Win32';
  const screen = '1920X1080';
  final digest = md5.convert(utf8.encode('$userAgent|$platform|$screen|mcloud-h5')).toString();
  final encodedPlatform = base64Encode(utf8.encode(platform));
  final deviceInfo = [
    '',
    '',
    '3',
    '7.17.7',
    platform,
    platform,
    digest,
    '',
    'Chrome 126.0.0.0',
    screen,
    '',
    '',
    '',
    encodedPlatform,
    '',
  ].join('|');
  return {
    'x-DeviceInfo': deviceInfo,
    'x-yun-client-info': deviceInfo,
    'x-NationCode': '+86',
  };
}

// ---------------------------------------------------------------------------
// 短信发送结果
// ---------------------------------------------------------------------------

/// 短信走的通道（登录时按同一通道提交验证码，源头 login_attempt 语义）。
enum Yun139SmsMode {
  /// 免滑块通道（加密信封）。
  noSlider,

  /// 普通通道（明文 JSON，风控时走滑块）。
  slider,
}

/// 发短信的结果：已发送 / 需要滑块验证（二选一）。
class Yun139SmsResult {
  const Yun139SmsResult({
    required this.phone,
    required this.mode,
    required this.message,
    this.requiresCaptcha = false,
    this.captchaUrl = '',
    this.sliderHeaders = const {},
  });

  final String phone;
  final Yun139SmsMode mode;
  final String message;

  /// 需要滑块验证时为真：界面打开 [captchaUrl] 内嵌页，用户完成滑块
  /// 后等短信，登录时带上 [sliderHeaders]。
  final bool requiresCaptcha;
  final String captchaUrl;
  final Map<String, String> sliderHeaders;
}

// ---------------------------------------------------------------------------
// 内部控制流异常
// ---------------------------------------------------------------------------

/// 风控信号：免滑块通道被要求滑块验证，调用方落到普通通道。
class _NeedsSlider implements Exception {
  const _NeedsSlider();
}

/// 协议对不上（信封解不开、字段缺失）：短信流程里落到普通通道重试；
/// 登录流程里直接作为失败报给用户。
class _ProtocolError extends CloudDriveException {
  _ProtocolError(super.message);
}

// ---------------------------------------------------------------------------
// 小工具（本文件自带，与 cloud_providers.dart 里的同名私有函数同行为）
// ---------------------------------------------------------------------------

String _asString(Object? value, [String fallback = '']) {
  if (value == null) return fallback;
  return value.toString();
}

int _asInt(Object? value, [int fallback = 0]) {
  if (value is int) return value;
  if (value is double) return value.toInt();
  if (value is String) return int.tryParse(value) ?? fallback;
  return fallback;
}

Map<String, dynamic> _jsonObject(String body, String what) {
  final decoded = JsonUtils.parse(body);
  if (decoded is Map<String, dynamic>) return decoded;
  throw CloudDriveException('$what：返回的不是 JSON 对象');
}

String _randomLetters(int length, [Random? random]) {
  final rng = random ?? Random.secure();
  const letters = 'abcdefghijklmnopqrstuvwxyz';
  return String.fromCharCodes(
    List<int>.generate(length, (_) => letters.codeUnitAt(rng.nextInt(26))),
  );
}

/// 加密通道的成功判定：success 为真，或 code/resultCode 为 '0'。
bool _isSuccess(Map<String, dynamic> json) =>
    json['success'] == true ||
    json['code']?.toString() == '0' ||
    json['resultCode']?.toString() == '0';

String _messageOf(Map<String, dynamic> json, String fallback) {
  final message = json['message'] ?? json['desc'];
  if (message is String && message.isNotEmpty) return message;
  final code = json['code'];
  return code == null ? fallback : '$fallback：$code';
}

bool _hasMessage(Map<String, dynamic> json) =>
    json['message'] != null || json['desc'] != null || json['code'] != null;

/// 风控判定：错误码 200059554、captchaType 2、或文案含滑块/验证/风控词。
bool _isRisk(Map<String, dynamic> json) {
  if (json['code']?.toString() == '200059554') return true;
  final data = json['data'];
  if (data is Map && _asInt(data['captchaType']) == 2) return true;
  final message = _messageOf(json, '');
  return message.contains('滑块') ||
      message.contains('图形验证') ||
      message.contains('安全验证') ||
      message.contains('风控');
}

// ---------------------------------------------------------------------------
// Provider
// ---------------------------------------------------------------------------

