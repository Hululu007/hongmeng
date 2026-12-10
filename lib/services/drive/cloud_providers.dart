/// 五家网盘的登录 + 文件列表 + 直链客户端。
///
/// 协议来源：115/夸克/百度三家的 QR 流程与接口地址是从 TVBox_Web
/// 的 index.js 混淆包里抽出的协议事实（本文件按协议自己实现，不抄
/// 它的代码）；阿里云盘在 TVBox_Web 里没有扫码登录，按公开的阿里云盘
/// OpenAPI 协议实现；移动云盘（139 云盘）走手机号 + 短信验证码登录，
/// 实现在 cloud_provider_139.dart 里（同源头的 new139 协议）。2026-11-14 已实测四家的二维码参数接口均可匿名
/// 调通（见 ~/workspace/moyi_tvboxweb_port/DESIGN.md）；轮询、登录、
/// 列表、直链四步需真账号，均未实测，列为手机待验。
///
/// 所有请求都走注入的 [http.Client]，便于单测用假客户端替换。
/// 凭证只存在 [CloudCredentialStore] 里，不进日志、不出本机。
///
/// 115 登录（2026-12-10 补五种登入，见 [Pan115Provider] 内各方法注释，
/// SOURCE-COMPAT #58）：扫码（QR token + 轮询 + 换凭证）、账号密码
/// （115 官网 login-api.js 的 getKey RSA + /login/login）、手机号
/// 验证码（/code/sms/login 发码 + /login/vip 校验）、开放平台 OAuth
/// （PKCE 设备码 + refresh_token 粘贴）、电视端登录码（tv token +
/// 轮询 + tv 换凭证）。协议出处：115 官网 login-api.js
/// （cdnassets.115.com）、p115client（ChenyangGao）、115-sdk-go
/// （xhofe）。密码/短信/登录码/开放令牌的真账号全链仍待真机验。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'package:ds_player/utils/json_utils.dart';

import 'cloud_115_upload.dart';
import 'cloud_credential_store.dart';
import 'cloud_drive_types.dart';
import 'cloud_m115_crypto.dart';
import 'cloud_provider_139.dart';
import 'pan115_login_crypto.dart';

part 'cloud_provider_115.dart';
part 'cloud_provider_115_upload.dart';
part 'cloud_provider_quark.dart';
part 'cloud_provider_baidu.dart';
part 'cloud_provider_aliyun.dart';

/// 网盘侧的错误（面向用户的中文消息，由引擎转成 AppFailure）。
class CloudDriveException implements Exception {
  CloudDriveException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 二维码登录会话（一次扫码流程的状态）。
class QrLoginSession {
  const QrLoginSession({
    required this.qrContent,
    required this.qrImageUrl,
    required this.message,
    required this.state,
    required this.expiresAt,
  });

  /// 二维码内容（URL 字符串，应用内用二维码编码器画成图）。
  /// 走图片地址的网盘（百度）这里为空。
  final String qrContent;

  /// 二维码图片地址（百度直接给图）；不用图片的网盘这里为空。
  final String qrImageUrl;

  /// 提示文案（“请用 XX App 扫码确认”）。
  final String message;

  /// 轮询用的不透明状态（各家自己解释，引擎不解析）。
  final Map<String, String> state;

  /// 会话过期时间（界面据此停轮询、显示“二维码已过期”）。
  final DateTime expiresAt;
}

enum QrPollStatus {
  /// 等待扫码。
  waiting,

  /// 已扫码、等待在 App 内确认。
  scanned,

  /// 登录成功（带凭证）。
  success,

  /// 二维码已过期。
  expired,

  /// 流程失败（带原因）。
  failed,
}

class QrPollResult {
  const QrPollResult({
    required this.status,
    this.credentials,
    this.message = '',
  });

  final QrPollStatus status;
  final CloudCredentials? credentials;
  final String message;
}

/// 文件夹一页的列表结果。
class CloudFolderPage {
  const CloudFolderPage({
    required this.files,
    required this.hasMore,
    this.total = -1,
  });

  final List<CloudDriveFile> files;
  final bool hasMore;

  /// 总数；网盘没给时为 -1（未知）。
  final int total;
}

/// 直链结果：播放器直接用的地址 + 请求头。
class CloudDirectLink {
  const CloudDirectLink({
    required this.url,
    this.headers = const {},
    this.isTranscoded = false,
    this.downloadCookie,
    this.expiresAtMs = 0,
    this.linkF,
    this.fetchUserAgent,
  });

  final String url;
  final Map<String, String> headers;

  /// 是否转码流（夸克 v2/play 兜底）；仍是直链数据，不嵌网页播放器。
  final bool isTranscoded;

  /// 115：取链响应 Set-Cookie 里那对下载会话 Cookie（单对
  /// `32 位 hex=32 位 hex`），直链 f=3 时取文件必须带它。
  /// 不是账号 Cookie，账号 Cookie 绝不发给 CDN。
  final String? downloadCookie;

  /// 115：直链过期时间（URL 里 `t` 参数换算的毫秒时间戳）；0 = 未知。
  final int expiresAtMs;

  /// 115：直链 URL 里 `f` 参数（取文件时的请求头要求）：null = 没给，
  /// 0 = 无要求，1 = UA 必须与取链时一致，3 = UA 一致 + 带
  /// [downloadCookie]。[headers] 已按这个契约组装好，这里留作记录。
  final int? linkF;

  /// 取链时用的 UA；null = 不适用。115 取链 UA 置空，所以这里的
  /// 空串是有效值：播放器侧必须同样发空 UA（发不出空 UA 的播放器核
  /// 需要各自的字面量兜底，见 REPORT 的问题 6 清单）。
  final String? fetchUserAgent;
}

/// 115 账号信息（provider 层读取；网盘页账号信息位展示）。
class Pan115AccountInfo {
  const Pan115AccountInfo({
    required this.userId,
    this.nickname = '',
    this.avatarUrl = '',
    this.vipExpireSeconds = 0,
    this.vipForever = false,
  });

  /// 账号数字 id（转码安卓路的请求体必须带它）。
  final String userId;
  final String nickname;
  final String avatarUrl;

  /// VIP 到期时间（epoch 秒）；0 = 没拿到/不是 VIP。
  final int vipExpireSeconds;

  /// 是否永久 VIP。
  final bool vipForever;
}

/// 是不是在期会员（纯判定，夹具可测）：永久 VIP 恒真；
/// 否则看到期时间——到期为 0 是「没拿到/不是 VIP」的
/// 口径（见 [Pan115AccountInfo.vipExpireSeconds]），算非
/// 会员，不臆造。会员权益（下载速度/离线秒下）是 115 服
/// 务端按账号执行的，取链请求本身没有会员分流（见
/// [Pan115Provider.directLink]，全账号同一条），本判定
/// 只用于如实展示，不驱动任何假开关。
bool pan115IsVip(Pan115AccountInfo info, {int? nowSeconds}) {
  if (info.vipForever) return true;
  final now = nowSeconds ?? DateTime.now().millisecondsSinceEpoch ~/ 1000;
  return info.vipExpireSeconds > now;
}

/// 115 容量信息（字节）。
class Pan115SpaceInfo {
  const Pan115SpaceInfo({
    required this.totalBytes,
    required this.usedBytes,
    required this.remainBytes,
  });

  final int totalBytes;
  final int usedBytes;
  final int remainBytes;
}

/// 115 上传信息（files/uploadinfo）：userkey 是 initupload 签名的
/// 必需品；sizeLimit 是单文件上限（字节），0 = 接口没给。
class Pan115UploadInfo {
  const Pan115UploadInfo({
    required this.userId,
    required this.userKey,
    this.sizeLimit = 0,
    this.uploadAllowed = true,
    this.uploadAllowedMsg = '',
  });

  final String userId;
  final String userKey;
  final int sizeLimit;
  final bool uploadAllowed;
  final String uploadAllowedMsg;
}

/// initupload 的结果（响应是扁平 JSON，没有 data 包裹）。
/// status：1 需要上传（走 OSS），2 秒传成功，7 需要二次校验
/// （带 signKey/signCheck 再 init 一次）。
class Pan115UploadInit {
  const Pan115UploadInit({
    required this.status,
    this.signKey = '',
    this.signCheck = '',
    this.bucket = '',
    this.objectKey = '',
    this.callback = '',
    this.callbackVar = '',
  });

  final int status;
  final String signKey;
  final String signCheck;
  final String bucket;
  final String objectKey;
  final String callback;
  final String callbackVar;
}

/// 转码安卓路取地址与播放共用的 UA：m3u8 里的链接绑取它时的 UA，
/// 两边不一致会被拒（f=1/3 校验）。
const pan115TranscodeUserAgent = 'Mozilla/5.0';

/// 转码响应 data 解密后的明文 → 直链（纯函数，单测直接覆盖：
/// RSA 剥壳的正确性由 cloud_m115_crypto 的交叉向量背书，服务端
/// 密文要私钥才能造、单测里造不出来）。video_url 按 height 取
/// 最高档，拼 &id={fid}；没有可用地址时按 queue_url 区分
/// 「正在转码 / 没有转码版本」如实报错。
CloudDirectLink buildPan115TranscodeLink(
  Map<String, dynamic> dataObj, {
  required String fileId,
  String? downloadCookie,
}) {
  String? bestUrl;
  var bestHeight = -1;
  final variants = dataObj['video_url'];
  if (variants is List) {
    for (final variant in variants) {
      if (variant is! Map<String, dynamic>) continue;
      final url = _asString(variant['url']);
      final height = _asInt(variant['height']);
      if (url.isNotEmpty && height > bestHeight) {
        bestHeight = height;
        bestUrl = url;
      }
    }
  }
  if (bestUrl == null) {
    if (_asString(dataObj['queue_url']).isNotEmpty) {
      throw CloudDriveException('视频正在转码，请稍后再试');
    }
    throw CloudDriveException('这个视频没有转码版本');
  }
  var url = bestUrl;
  if (fileId.isNotEmpty) {
    url = url.contains('?') ? '$url&id=$fileId' : '$url?id=$fileId';
  }
  final query = Uri.tryParse(url)?.queryParameters ?? const {};
  final linkF = int.tryParse(query['f'] ?? '');
  final expiresAtMs = (int.tryParse(query['t'] ?? '') ?? 0) * 1000;
  final headers = <String, String>{'User-Agent': pan115TranscodeUserAgent};
  if ((linkF == null || linkF == 3) && downloadCookie != null) {
    headers['Cookie'] = downloadCookie;
  }
  return CloudDirectLink(
    url: url,
    headers: headers,
    isTranscoded: true,
    downloadCookie: downloadCookie,
    expiresAtMs: expiresAtMs,
    linkF: linkF,
    fetchUserAgent: pan115TranscodeUserAgent,
  );
}

/// 网盘客户端的统一接口。
abstract class CloudDriveProvider {
  /// 网盘 id：pan115 / quark / aliyun / baidu / yun139。
  String get id;

  /// 显示名：115网盘 / 夸克网盘 / 阿里云盘 / 百度网盘 / 移动云盘。
  String get displayName;

  /// 扫码用的 App 名（提示文案用）。
  String get appName;

  /// 根文件夹 id（115/夸克=0，阿里=root，百度=/）。
  String get rootFolderId;

  /// 开始扫码登录：取二维码参数。
  Future<QrLoginSession> startQrLogin(http.Client client);

  /// 轮询一次扫码状态。
  Future<QrPollResult> pollQrLogin(http.Client client, QrLoginSession session);

  /// 列文件夹一页（page 从 1 起）。
  Future<CloudFolderPage> listFolder(
    http.Client client,
    CloudCredentials credentials,
    String folderId,
    int page,
  );

  /// 在指定文件夹内搜索。没有站方搜索接口的网盘抛
  /// [UnsupportedError]，引擎改用“取列表后按名过滤”兜底。
  Future<List<CloudDriveFile>> search(
    http.Client client,
    CloudCredentials credentials,
    String keyword,
    String folderId,
  );

  /// 取文件的直链（视频/音频/图片都走直链，不嵌网页播放器）。
  Future<CloudDirectLink> directLink(
    http.Client client,
    CloudCredentials credentials,
    CloudDriveFile file,
  );

  /// 在 [parentId] 文件夹下新建名为 [name] 的文件夹，返回新建
  /// 文件夹条目（2026-11-28 网盘刮削归档补移动批：五家逐家按
  /// 各自已在用的鉴权/域名体系补上，接口出处见各家实现注释）。
  Future<CloudDriveFile> createFolder(
    http.Client client,
    CloudCredentials credentials,
    String parentId,
    String name,
  );

  /// 把 [file] 移进 [targetFolderId] 文件夹（只移动，不改名、
  /// 不删除）。[targetFolderPath] 仅百度用：它的文件管理按
  /// 完整路径寻址，目标文件夹的路径由调用方（引擎）从建夹/
  /// 列表返回的 extra['path'] 传入；其余四家忽略此参数。
  Future<void> moveFile(
    http.Client client,
    CloudCredentials credentials,
    CloudDriveFile file,
    String targetFolderId, {
    String? targetFolderPath,
  });

  /// 凭证被刷新时的回调（阿里 access_token 续期用，引擎负责落盘）。
  void Function(String providerId, CloudCredentials credentials)?
  get onCredentialsRefreshed;
  set onCredentialsRefreshed(
    void Function(String providerId, CloudCredentials credentials)? value,
  );

  /// 凭证被判定过期失效时的回调（115 用，引擎负责清掉存下的凭证）。
  /// 带上失效时用的 cookie：引擎只在存着的 cookie 与它一致时才清，
  /// 防止在途旧请求的过期报错清掉刚重新登录的新凭证（世代保护在
  /// provider 内部另有一层，见 Pan115Provider._sessionGeneration）。
  void Function(String providerId, String expiredCookie)?
  get onSessionExpired;
  set onSessionExpired(
    void Function(String providerId, String expiredCookie)? value,
  );
}

// ---------------------------------------------------------------------------
// 通用小工具
// ---------------------------------------------------------------------------

const _requestTimeout = Duration(seconds: 20);

String _uuidV4() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0F) | 0x40;
  bytes[8] = (bytes[8] & 0x3F) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

Map<String, dynamic> _jsonObject(String body, String what) {
  final decoded = JsonUtils.parse(body);
  if (decoded is Map<String, dynamic>) return decoded;
  throw CloudDriveException('$what：返回的不是 JSON 对象');
}

int _asInt(Object? value, [int fallback = 0]) {
  if (value is int) return value;
  if (value is double) return value.toInt();
  if (value is String) return int.tryParse(value) ?? fallback;
  return fallback;
}

String _asString(Object? value, [String fallback = '']) {
  if (value == null) return fallback;
  return value.toString();
}

/// 从 set-cookie 头里抽 name=value（跳过 Expires 里的逗号干扰）。
Map<String, String> parseSetCookies(String? setCookieHeader) {
  final result = <String, String>{};
  if (setCookieHeader == null || setCookieHeader.isEmpty) return result;
  // 按“逗号 + 名字=”切分（Expires=Wed, 21 Oct ... 里的逗号后跟的不是 名字=）。
  final parts = setCookieHeader.split(
    RegExp(r",\s*(?=[A-Za-z0-9_!#\$%&'*+\-.^`|~]+=[^;,]*)"),
  );
  for (final part in parts) {
    final first = part.split(';').first.trim();
    final eq = first.indexOf('=');
    if (eq <= 0) continue;
    final name = first.substring(0, eq).trim();
    final value = first.substring(eq + 1).trim();
    if (name.isEmpty || name.toLowerCase() == 'expires') continue;
    result[name] = value;
  }
  return result;
}

/// 把 set-cookie 合并进已有的 Cookie 头（同名覆盖）。
String mergeCookieHeader(String existing, String? setCookieHeader) {
  final jar = <String, String>{};
  for (final part in existing.split(';')) {
    final trimmed = part.trim();
    final eq = trimmed.indexOf('=');
    if (eq > 0) jar[trimmed.substring(0, eq).trim()] = trimmed.substring(eq + 1).trim();
  }
  jar.addAll(parseSetCookies(setCookieHeader));
  return jar.entries.map((e) => '${e.key}=${e.value}').join('; ');
}

/// 手动跟随重定向（不下载正文），返回最终地址与沿途 set-cookie。
/// [maxHops] 跳后仍是重定向则返回最后一次的 Location（调用方决定）。
Future<({String url, String setCookie})> resolveRedirects(
  http.Client client,
  http.Request request, {
  int maxHops = 5,
}) async {
  var current = request;
  var cookies = '';
  for (var hop = 0; hop <= maxHops; hop++) {
    current.followRedirects = false;
    final response = await client.send(current).timeout(_requestTimeout);
    final location = response.headers['location'];
    final setCookie = response.headers['set-cookie'];
    if (setCookie != null && setCookie.isNotEmpty) {
      cookies = mergeCookieHeader(cookies, setCookie);
    }
    final status = response.statusCode;
    if (status >= 300 && status < 400 && location != null && location.isNotEmpty) {
      // 302 正文极小，直接取消流，不下载。
      await response.stream.listen(null).cancel().catchError((_) {});
      final next = current.url.resolve(location);
      final follow = http.Request('GET', next);
      follow.headers.addAll(current.headers);
      current = follow;
      continue;
    }
    await response.stream.listen(null).cancel().catchError((_) {});
    return (url: current.url.toString(), setCookie: cookies);
  }
  return (url: current.url.toString(), setCookie: cookies);
}

Future<http.Response> _get(
  http.Client client,
  Uri uri, {
  Map<String, String> headers = const {},
}) async {
  final response = await client.get(uri, headers: headers).timeout(_requestTimeout);
  return response;
}

Future<http.Response> _postJson(
  http.Client client,
  Uri uri,
  Map<String, dynamic> body, {
  Map<String, String> headers = const {},
}) async {
  return client
      .post(
        uri,
        headers: {'Content-Type': 'application/json', ...headers},
        body: JsonUtils.encode(body),
      )
      .timeout(_requestTimeout);
}

Future<http.Response> _postForm(
  http.Client client,
  Uri uri,
  Map<String, String> fields, {
  Map<String, String> headers = const {},
}) async {
  return client
      .post(
        uri,
        headers: {
          'Content-Type': 'application/x-www-form-urlencoded',
          ...headers,
        },
        body: fields.entries
            .map(
              (e) =>
                  '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
            )
            .join('&'),
      )
      .timeout(_requestTimeout);
}

// ---------------------------------------------------------------------------
// 115 网盘
// ---------------------------------------------------------------------------

/// 115 Cookie 验活结论。
enum Pan115CookieVerdict {
  /// 凭证有效。
  valid,

  /// 凭证失效（过期三码或服务端明确拒绝）。
  expired,

  /// 网络/限频/服务端问题，Cookie 可能没事。
  networkError,
}

/// 开放接口 401/令牌过期信号（内部用，开放调用模板捕获后刷新重试）。
class _OpenUnauthorized implements Exception {
  const _OpenUnauthorized();
}

/// 解析 "a=1; b=2" 形式的 Cookie 文本（键名统一大写；浏览器复制时
/// 常带整行 "Cookie: " 前缀，先去掉）。
Map<String, String> parsePan115CookieString(String raw) {
  final result = <String, String>{};
  var text = raw.trim();
  if (text.toLowerCase().startsWith('cookie:')) {
    text = text.substring('cookie:'.length).trim();
  }
  for (final part in text.split(';')) {
    final trimmed = part.trim();
    final eq = trimmed.indexOf('=');
    if (eq <= 0) continue;
    final key = trimmed.substring(0, eq).trim().toUpperCase();
    final value = trimmed.substring(eq + 1).trim();
    if (key.isNotEmpty && value.isNotEmpty) result[key] = value;
  }
  return result;
}

/// 115 登录三件套里缺的键（UID/CID/SEID）；齐全时为空列表。
List<String> missingPan115CookieKeys(String cookie) {
  final parsed = parsePan115CookieString(cookie);
  return [
    for (final key in ['UID', 'CID', 'SEID'])
      if ((parsed[key] ?? '').isEmpty) key,
  ];
}

/// 规范化 115 Cookie：UID/CID/SEID 缺一返回 null；齐全时只保留
/// UID/CID/SEID/KID 并按固定键序拼回。
String? normalizePan115Cookie(String cookie) {
  final parsed = parsePan115CookieString(cookie);
  if (missingPan115CookieKeys(cookie).isNotEmpty) return null;
  return [
    for (final key in ['UID', 'CID', 'SEID', 'KID'])
      if ((parsed[key] ?? '').isNotEmpty) '$key=${parsed[key]}',
  ].join('; ');
}

