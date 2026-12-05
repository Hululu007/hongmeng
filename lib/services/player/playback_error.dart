/// 播放报错分层（纯函数、无 IO，可单测）。
///
/// 口径对齐火蚁（2026-12-02 用户令）：错误先按五类定性——网络/站源/
/// 解码/权限/其他——每类带中文标题与处置建议；分类依据优先结构化
/// 上游 HTTP 状态码（事实），无状态时回落错误文本关键词匹配。
/// 站点链的异常原文（蜘蛛/引擎/内核抛出的英文 toString）一律先经
/// [siteUserFacingError] 收口才许上屏，不许 `$e` 直出（火蚁自身有
/// 此病点，对齐时只取其分类、不取其外露）。
library;

import 'dart:async' show TimeoutException;

/// 播放错误五类。
enum PlaybackErrorKind { network, source, decode, permission, other }

extension PlaybackErrorKindText on PlaybackErrorKind {
  /// 中文标题（错误呈现主文案）。
  String get label => switch (this) {
        PlaybackErrorKind.network => '网络问题',
        PlaybackErrorKind.source => '站源问题',
        PlaybackErrorKind.decode => '解码问题',
        PlaybackErrorKind.permission => '权限问题',
        PlaybackErrorKind.other => '播放失败',
      };

  /// 中文处置建议（错误呈现副文案）。
  String get suggestion => switch (this) {
        PlaybackErrorKind.network => '请检查网络后重试',
        PlaybackErrorKind.source => '可换一集、换线路或换源试试',
        PlaybackErrorKind.decode => '可换清晰度、换线路或换一集试试',
        PlaybackErrorKind.permission => '可能需要登录或开通权限，可换线路试试',
        PlaybackErrorKind.other => '可重试或换一集试试',
      };

  /// 该类错误是否建议给用户「换线路」动作（站源/解码/权限类换线有意义）。
  bool get suggestRoute => switch (this) {
        PlaybackErrorKind.source ||
        PlaybackErrorKind.decode ||
        PlaybackErrorKind.permission =>
          true,
        _ => false,
      };
}

/// 结构化 HTTP 状态 → 错误分类。状态码是事实，比内核错误文本可靠：
/// 文本里有没有「404」取决于内核文案，状态码不会撒谎。
/// 返回 null 表示这个状态不单独定性（2xx/3xx/未知），回落文本匹配。
PlaybackErrorKind? playbackErrorKindForHttpStatus(int status) {
  if (status <= 0) return null;
  if (status == 401 || status == 402 || status == 403) {
    return PlaybackErrorKind.permission;
  }
  if (status == 404 || status == 410) return PlaybackErrorKind.source;
  if (status == 408 || status == 429 || status >= 500) {
    return PlaybackErrorKind.network;
  }
  if (status >= 400) return PlaybackErrorKind.source;
  return null;
}

/// 错误分类：带结构化上游状态时以状态为准，文本匹配作回落。
PlaybackErrorKind classifyPlaybackError(String message, {int httpStatus = 0}) {
  final structured = playbackErrorKindForHttpStatus(httpStatus);
  if (structured != null) return structured;
  final text = message.toLowerCase();
  if (_matches(text, const [
    '权限',
    '无权',
    '未登录',
    '登录',
    '授权',
    'vip',
    '会员',
    '试看结束',
    '401',
    '403',
    'forbidden',
    'unauthorized',
  ])) {
    return PlaybackErrorKind.permission;
  }
  if (_matches(text, const [
    '网络',
    '连接',
    '超时',
    'timeout',
    'dns',
    '无法连接',
    '断网',
    'failed host lookup',
    'socket',
    'connection refused',
    'reset by peer',
    '502',
    '503',
    '504',
  ])) {
    return PlaybackErrorKind.network;
  }
  if (_matches(text, const ['解码', '格式不支持', 'codec', '解码器', '无法解码', '渲染'])) {
    return PlaybackErrorKind.decode;
  }
  if (_matches(text, const [
    '站源',
    '未返回播放地址',
    '解析失败',
    '取流失败',
    '源站',
    '空地址',
    '无播放地址',
    '暂无播放源',
    '404',
  ])) {
    return PlaybackErrorKind.source;
  }
  return PlaybackErrorKind.other;
}

bool _matches(String text, List<String> needles) => needles.any(text.contains);

final _cjkText = RegExp(r'[一-鿿　-〿＀-￯]');

/// 已知异常类名前缀（JS Error 家族与各引擎异常的 toString 形态）：
/// 这类前缀是运行时外壳、不是给用户看的文案，展示前一律剥离，
/// 只留规则/源自身的消息本体（SOURCE-COMPAT #39：海阔规则
/// setError 的中文文案曾带「Error: 」前缀整页上屏）。
const _rawErrorPrefixes = [
  'Bad state',
  'Error',
  'Exception',
  'StateError',
  'TypeError',
  'ReferenceError',
  'RangeError',
  'SyntaxError',
  'EvalError',
  'URIError',
  'QjsException',
  'ApiException',
  'FormatException',
  'TimeoutException',
  'SocketException',
  'HttpException',
  'PlatformException',
  'MissingPluginException',
  'DioException',
];

/// 逐层剥异常类名前缀（具名表 + 任意 *Exception 形态），最多 3 层。
String _stripRawErrorPrefixes(String text) {
  var out = text;
  for (var i = 0; i < 3; i++) {
    var hit = false;
    for (final p in _rawErrorPrefixes) {
      if (out.startsWith('$p: ')) {
        out = out.substring(p.length + 2).trim();
        hit = true;
        break;
      }
    }
    if (!hit) {
      final m = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*Exception: ').firstMatch(out);
      if (m == null) break;
      out = out.substring(m.end).trim();
    }
  }
  return out;
}

/// 站点链用户可见错误收口（与番茄链 userFacingError 同规则、站点版）：
/// 异常原文可能带签名地址/英文栈，一律不直接上屏——
/// - 本仓自产的中文文案（蜘蛛/解析层定版中文）剥掉异常类型前缀后透传；
/// - 其余按 [classifyPlaybackError] 分类出「标题，建议」中文；
/// - 分不出类回 [fallback]。
/// 含 http(s) 地址的文本一律不透传（防签名地址外泄到界面/截图）。
String siteUserFacingError(
  Object error, {
  String fallback = '播放失败，请稍后重试',
}) {
  if (error is TimeoutException) return '加载超时，请检查网络后重试';
  final text = _stripRawErrorPrefixes(error.toString().trim());
  if (text.isNotEmpty &&
      text.length <= 120 &&
      _cjkText.hasMatch(text) &&
      !text.contains('http://') &&
      !text.contains('https://')) {
    return text;
  }
  final kind = classifyPlaybackError(text);
  if (kind != PlaybackErrorKind.other) {
    return '${kind.label}，${kind.suggestion}';
  }
  return fallback;
}
