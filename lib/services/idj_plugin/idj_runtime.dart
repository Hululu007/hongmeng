import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'package:ds_player/services/qjs_plugin/idj_eval.dart';
import 'package:ds_player/services/qjs_plugin/qjs_runner_pool.dart'
    show QjsException;
import 'package:ds_player/utils/json_utils.dart';

import 'idj_manifest.dart';
import 'idj_prelude.dart';
import 'idj_store.dart';

/// idj 插件运行时（多源合映 idj 批·件1/2）：一次调用 = 读 storage →
/// 组装脚本（注入变量 + host 垫片 + 插件脚本 + 驱动）→ 经 DS 的
/// idj eval 端口（qjs_plugin/idj_eval）求值 → 解析 setResult
/// 信封 → 回写 storage。每次调用全新引擎（与规格一致）。
///
/// 与凡人运行时的差异只有评估通道：凡人走原生 JsBridge.evalRaw，
/// DS 走自有 QuickJS eval 端口（每 eval 现建引擎、装 JsHostApi
/// 与原生全局垫片、setResult 捕获信封）；驱动模板、信封口径、
/// 错误码映射逐字同凡人，保证同一插件三端行为一致。

/// 一次插件调用的失败（带 idj1 错误码）。界面口径见
/// [idjGenericCallFailureMessage] 与引擎客户端的按 op 文案。
class IdjCallException implements Exception {
  IdjCallException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

/// 归一化后的通用失败文案：插件自抛的错误与引擎异常多为英文
/// 原文，只进日志，异常里带给上层的只剩这句；内容客户端再按
/// op 换成「哪一步失败＋怎么办」的具体文案。
const String idjGenericCallFailureMessage = '插件执行失败';

/// 驱动/垫片自产错误码：message 是驱动模板与 host 垫片里写死的
/// 中文（缺能力、域名白名单、网络、权限、未实现、加解密参数
/// 等），可以原样给用户看。E_ENGINE 是 DS eval 端口自产的中文
/// （引擎不可用/已停用/超时）。其余码的 message 来自插件脚本
/// 自抛，内容不可控，一律换通用文案。
const Set<String> _idjDriverErrorCodes = {
  'E_PROBE',
  'E_NO_CAPABILITY',
  'E_DOMAIN',
  'E_NET',
  'E_UNSUPPORTED',
  'E_CRYPTO',
  'E_PERMISSION',
  'E_ENGINE',
};

/// 评估注入点：生产走 [IdjQjsEval]，测试可换假实现。
typedef IdjEvalFn = Future<String> Function(
  String script, {
  required Duration timeout,
});

/// 组装一次插件调用的完整脚本：注入变量 + host 垫片 + 插件脚本
/// （`export default` 改写为赋值）+ 驱动。
String buildIdjDriverScript({
  required String pluginScript,
  required IdjPluginManifest manifest,
  required String op,
  required Map<String, dynamic> args,
  required Map<String, dynamic> storage,
}) {
  final transformed = pluginScript.replaceFirst(
    RegExp(r'export\s+default'),
    'var __idj_plugin =',
  );
  final domains = [
    ...manifest.httpDomains,
    for (final domain in manifest.mediaDomains)
      if (!manifest.httpDomains.contains(domain)) domain,
  ];
  // 注入变量必须排在垫片之前：垫片在加载期就读 __idjStorageAllowed
  // 决定 host.storage 装真实现还是降级实现，而 var 只有声明被
  // 提升、赋值不提升——变量排垫片后面时垫片读到的恒是 undefined，
  // 声明了 storage 的插件也会被装上拒绝分支（凡人 MissAV 实测
  // 真根因）。其余变量只在调用期被读，一并前置保持口径统一。
  return [
    'var __idjDomains = ${JsonUtils.encode(domains)};',
    'var __idjStorageAllowed = ${manifest.storagePermission};',
    'var __idjStorage = ${JsonUtils.encode(storage)};',
    'var __idjCaps = ${JsonUtils.encode(manifest.capabilities)};',
    idjHostPrelude,
    transformed,
    idjDriverTemplate
        .replaceAll('__IDJ_OP__', op)
        .replaceAll('__IDJ_ARGS__', JsonUtils.encode(args)),
  ].join('\n');
}

/// 驱动模板：占位符 __IDJ_OP__ / __IDJ_ARGS__ 由组装方替换。
/// probe 形态（op == '__probe__'）额外调 init 并核对能力函数齐全。
const String idjDriverTemplate = r'''
;(async function () {
  try {
    if (typeof __idj_plugin === 'undefined' || !__idj_plugin) {
      throw { code: 'E_PLUGIN', message: '入口脚本没有 export default' };
    }
    if ('__IDJ_OP__' === '__probe__') {
      var missing = __idjCaps.filter(function (c) {
        return typeof __idj_plugin[c] !== 'function';
      });
      if (missing.length) {
        throw {
          code: 'E_PROBE',
          message: '插件缺少 manifest 声明的能力函数：' + missing.join(', '),
        };
      }
      if (typeof __idj_plugin.init === 'function') {
        await __idj_plugin.init(__IDJ_ARGS__);
      }
      setResult(JSON.stringify({ ok: true, result: null, storage: __idjStorage }));
      return;
    }
    var fn = __idj_plugin['__IDJ_OP__'];
    if (typeof fn !== 'function') {
      throw { code: 'E_NO_CAPABILITY', message: '插件没有实现 __IDJ_OP__ 能力' };
    }
    var r = await fn(__IDJ_ARGS__);
    setResult(JSON.stringify({
      ok: true,
      result: r === undefined ? null : r,
      storage: __idjStorage,
    }));
  } catch (e) {
    setResult(JSON.stringify({
      ok: false,
      code: (e && e.code) || 'E_PLUGIN',
      message: String((e && e.message) || e),
    }));
  }
})();
''';

class IdjRuntime {
  IdjRuntime({required this.store, IdjEvalFn? evalFn})
      : _evalFn = evalFn ??
            ((script, {required timeout}) =>
                IdjQjsEval.instance.eval(script, timeout: timeout));

  final IdjPluginStore store;
  final IdjEvalFn _evalFn;

  /// probe 试加载（装包前）：引擎不可用时如实失败，不假装能装。
  Future<void> probe({
    required String pluginId,
    required String script,
    required Map<String, dynamic> manifest,
  }) async {
    final parsedManifest = IdjPluginManifest.fromJson(manifest);
    try {
      await _invoke(
        pluginId: pluginId,
        manifest: parsedManifest,
        script: script,
        op: '__probe__',
        args: {
          'id': parsedManifest.id,
          'name': parsedManifest.name,
          'version': parsedManifest.version,
        },
      );
    } on IdjCallException catch (error) {
      // 只有驱动自产的中文消息（E_PROBE 缺能力点名、E_ENGINE
      // 引擎状态）透传；插件自抛与引擎异常原文只进日志。
      if (error.code == 'E_PROBE' || error.code == 'E_ENGINE') {
        throw IdjPluginFailure('试加载失败：${error.message}');
      }
      debugPrint('idj probe 失败（$pluginId）：${error.code} ${error.message}');
      throw IdjPluginFailure(
        '试加载失败：插件初始化没能完成，请稍后重试；若反复失败，可能是这个插件与当前版本不兼容',
      );
    }
  }

  /// 一次能力调用。失败抛 [IdjCallException]（带错误码）。
  Future<dynamic> call({
    required String pluginId,
    required IdjPluginManifest manifest,
    required String script,
    required String op,
    Map<String, dynamic> args = const {},
  }) =>
      _invoke(
        pluginId: pluginId,
        manifest: manifest,
        script: script,
        op: op,
        args: args,
      );

  Future<dynamic> _invoke({
    required String pluginId,
    required IdjPluginManifest manifest,
    required String script,
    required String op,
    required Map<String, dynamic> args,
  }) async {
    final storage = manifest.storagePermission
        ? await _loadStorage(pluginId)
        : <String, dynamic>{};
    final fullScript = buildIdjDriverScript(
      pluginScript: script,
      manifest: manifest,
      op: op,
      args: args,
      storage: storage,
    );
    // 播放调用放宽到 90 秒（与凡人口径一致），其余 30 秒。
    final timeout = Duration(seconds: op == 'play' ? 90 : 30);
    String raw;
    try {
      raw = await _evalFn(fullScript, timeout: timeout);
    } on QjsException catch (error) {
      // DS eval 端口自产中文（引擎不可用/已停用/超时/无结果）。
      throw IdjCallException('E_ENGINE', error.message);
    } catch (error) {
      debugPrint('idj 调用失败（$pluginId/$op）：$error');
      throw IdjCallException('E_PLUGIN', idjGenericCallFailureMessage);
    }
    final envelope = _parseEnvelope(raw);
    if (envelope == null) {
      throw IdjCallException('E_PLUGIN', '插件没有返回结果');
    }
    if (envelope['ok'] != true) {
      final code = (envelope['code'] as Object?)?.toString() ?? 'E_PLUGIN';
      final message =
          (envelope['message'] as Object?)?.toString() ?? '插件调用失败';
      if (_idjDriverErrorCodes.contains(code) ||
          message == '入口脚本没有 export default') {
        throw IdjCallException(code, message);
      }
      debugPrint('idj 插件报错（$pluginId/$op）：$code $message');
      throw IdjCallException(code, idjGenericCallFailureMessage);
    }
    if (manifest.storagePermission && envelope['storage'] is Map) {
      await _saveStorage(
        pluginId,
        Map<String, dynamic>.from(envelope['storage'] as Map),
      );
    }
    return envelope['result'];
  }

  /// 信封解析：eval 端口回的是 setResult 的 JSON 原文。
  Map<String, dynamic>? _parseEnvelope(String raw) {
    final decoded = JsonUtils.parse(raw);
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    return null;
  }

  Future<Map<String, dynamic>> _loadStorage(String pluginId) async {
    try {
      final dir = await store.runtimeDir(pluginId);
      final file = File(p.join(dir.path, 'storage.json'));
      if (!await file.exists()) return {};
      final decoded = JsonUtils.parse(await file.readAsString());
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {
      // storage 读坏不拦调用，按空存储继续。
    }
    return {};
  }

  Future<void> _saveStorage(
    String pluginId,
    Map<String, dynamic> storage,
  ) async {
    try {
      final encoded = JsonUtils.encode(storage);
      // 规格上限 1MB：超了不落盘（插件侧无感知，不拦播放）。
      if (encoded.length > 1024 * 1024) return;
      final dir = await store.runtimeDir(pluginId);
      if (!await dir.exists()) await dir.create(recursive: true);
      await File(
        p.join(dir.path, 'storage.json'),
      ).writeAsString(encoded, flush: true);
    } catch (_) {
      // 落盘失败不拦调用结果。
    }
  }
}

// ---------- 契约转换（与凡人口径一致，输出 DS 中立形状） ----------

String _idjText(Object? value) => value?.toString() ?? '';

String _idjTruncate(String value, int maxRunes) {
  final runes = value.runes;
  if (runes.length <= maxRunes) return value;
  return String.fromCharCodes(runes.take(maxRunes));
}

Map<String, dynamic> _idjMap(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

List<dynamic> _idjList(Object? value) => value is List ? value : const [];

/// 多个别名里取第一个非空文本（插件生态字段名不统一时兜底）。
String _idjFirstText(Map<String, dynamic> map, List<String> keys) {
  for (final key in keys) {
    final value = _idjText(map[key]);
    if (value.isNotEmpty) return value;
  }
  return '';
}

/// idj 契约分类（id + name）。
class IdjCategory {
  const IdjCategory(this.id, this.name);
  final String id;
  final String name;
}

/// idj 契约条目。
class IdjItem {
  const IdjItem({
    required this.id,
    required this.title,
    required this.cover,
    required this.remark,
  });
  final String id;
  final String title;
  final String cover;
  final String remark;
}

/// idj 契约分集（线路名 + 集 id + 集标题）。
class IdjEpisode {
  const IdjEpisode({
    required this.flag,
    required this.episodeId,
    required this.title,
  });
  final String flag;
  final String episodeId;
  final String title;
}

/// idj 契约详情。
class IdjDetail {
  const IdjDetail({
    required this.id,
    required this.title,
    required this.cover,
    required this.synopsis,
    required this.extra,
    required this.stills,
    required this.episodes,
  });
  final String id;
  final String title;
  final String cover;
  final String synopsis;
  final Map<String, String> extra;
  final List<String> stills;
  final List<IdjEpisode> episodes;
}

/// idj 契约播放源。
class IdjPlayResult {
  const IdjPlayResult({required this.url, required this.headers});
  final String url;
  final Map<String, String> headers;
}

/// home 结果 → 分类（前置「全部」id=''）+ 首页条目。分类名读
/// name，title/label/type_name 作别名兜底。
({List<IdjCategory> categories, List<IdjItem> items}) parseIdjHome(
  Object? raw,
) {
  final json = _idjMap(raw);
  final categories = <IdjCategory>[const IdjCategory('', '全部')];
  for (final row in _idjList(json['categories'])) {
    final map = _idjMap(row);
    final id = _idjFirstText(map, const ['id', 'value', 'type_id']);
    if (id.isEmpty) continue;
    final name = _idjFirstText(map, const [
      'name',
      'title',
      'label',
      'type_name',
    ]);
    categories.add(IdjCategory(id, name.isEmpty ? id : name));
  }
  return (categories: categories, items: parseIdjItems(json['items']));
}

/// 条目列表 → 契约条目（标题截 200、单页上限 500 条）。
List<IdjItem> parseIdjItems(Object? raw) {
  final items = <IdjItem>[];
  for (final row in _idjList(raw)) {
    final item = _idjMap(row);
    final id = _idjText(item['id']);
    final title = _idjText(item['title']);
    if (id.isEmpty || title.isEmpty) continue;
    items.add(
      IdjItem(
        id: id,
        title: _idjTruncate(title, 200),
        cover: _idjText(item['poster']).isNotEmpty
            ? _idjText(item['poster'])
            : _idjText(item['cover']),
        remark: _idjText(item['subtitle']).isNotEmpty
            ? _idjText(item['subtitle'])
            : _idjText(item['remark']),
      ),
    );
    if (items.length >= 500) break;
  }
  return items;
}

/// 剧照列表归一：字符串直取，Map 取 url/src/pic 别名。
List<String> parseIdjStills(Object? raw) {
  final stills = <String>[];
  for (final row in _idjList(raw)) {
    if (row is String) {
      if (row.isNotEmpty) stills.add(row);
    } else if (row is Map) {
      final url = _idjFirstText(
        Map<String, dynamic>.from(row),
        const ['url', 'src', 'pic', 'poster'],
      );
      if (url.isNotEmpty) stills.add(url);
    }
    if (stills.length >= 100) break;
  }
  return stills;
}

/// detail 结果 → 详情：标准 lines/分集优先；lines 为空时按
/// MacCMS 播放拼串（vod_play_url/vod_play_from）拆集（这类插件
/// 的 play 入参正是集地址，与 MacCMS 惯例一致）。
IdjDetail parseIdjDetail(Object? raw, String requestedId) {
  final json = _idjMap(raw);
  final id = _idjFirstText(json, const ['id', 'vod_id']).isEmpty
      ? requestedId
      : _idjFirstText(json, const ['id', 'vod_id']);
  final episodes = <IdjEpisode>[];
  for (final lineRow in _idjList(json['lines'])) {
    final line = _idjMap(lineRow);
    final flag = _idjText(line['name']);
    for (final episodeRow in _idjList(line['episodes'])) {
      final episode = _idjMap(episodeRow);
      final episodeId = _idjText(episode['id']);
      if (episodeId.isEmpty) continue;
      episodes.add(
        IdjEpisode(
          flag: flag,
          episodeId: episodeId,
          title: _idjText(episode['title']).isEmpty
              ? episodeId
              : _idjText(episode['title']),
        ),
      );
      if (episodes.length >= 5000) break;
    }
    if (episodes.length >= 5000) break;
  }
  if (episodes.isEmpty) {
    episodes.addAll(_idjEpisodesFromPlayString(json));
  }
  final extra = <String, String>{};
  const extraAliases = <String, List<String>>{
    'year': ['year', 'vod_year'],
    'region': ['region', 'vod_area'],
    'language': ['language', 'vod_lang'],
    'director': ['director', 'vod_director'],
    'actors': ['actors', 'vod_actor'],
    'status': ['status', 'vod_remarks'],
  };
  for (final entry in extraAliases.entries) {
    final value = _idjFirstText(json, entry.value);
    if (value.isNotEmpty) extra[entry.key] = value;
  }
  return IdjDetail(
    id: id,
    title: _idjTruncate(
      _idjFirstText(json, const ['title', 'vod_name']),
      200,
    ),
    cover: _idjFirstText(json, const ['poster', 'cover', 'vod_pic']),
    synopsis: _idjTruncate(
      _idjFirstText(json, const [
        'description',
        'synopsis',
        'vod_content',
        'vod_blurb',
      ]),
      4000,
    ),
    extra: extra,
    stills: parseIdjStills(json['stills'] ?? json['vod_stills']),
    episodes: episodes,
  );
}

/// MacCMS 播放拼串 → 分集：vod_play_url 按 `$$$` 分线路、按 `#`
/// 分集、每集 `名$址`；线路名取 vod_play_from 的同位段。
List<IdjEpisode> _idjEpisodesFromPlayString(Map<String, dynamic> json) {
  final playUrl = _idjText(json['vod_play_url']);
  if (playUrl.isEmpty) return const [];
  final fromList = _idjText(json['vod_play_from']).split('\$\$\$');
  final groups = playUrl.split('\$\$\$');
  final episodes = <IdjEpisode>[];
  for (var g = 0; g < groups.length; g++) {
    final flag = g < fromList.length && fromList[g].trim().isNotEmpty
        ? fromList[g].trim()
        : '线路${g + 1}';
    for (final part in groups[g].split('#')) {
      final segment = part.trim();
      if (segment.isEmpty) continue;
      final split = segment.indexOf('\$');
      final name = split >= 0 ? segment.substring(0, split).trim() : '';
      final url = split >= 0 ? segment.substring(split + 1).trim() : segment;
      if (url.isEmpty) continue;
      episodes.add(
        IdjEpisode(
          flag: flag,
          episodeId: url,
          title: name.isEmpty ? url : name,
        ),
      );
      if (episodes.length >= 5000) break;
    }
    if (episodes.length >= 5000) break;
  }
  return episodes;
}

/// play 结果 → 播放源：只取第一条合规流（https、无 userinfo、
/// 端口不写或 443、主机非 IP 字面量），headers 透传。带 DRM 的
/// 结果如实报错——当前播放链不支持，不硬塞、不假装能播。
IdjPlayResult parseIdjPlay(Object? raw) {
  final json = _idjMap(raw);
  if (json['drm'] != null) {
    throw StateError('该插件返回了 DRM 加密播放地址，当前播放链暂不支持');
  }
  final streams = _idjList(json['streams']);
  var checked = 0;
  for (final row in streams) {
    if (checked >= 12) break;
    checked++;
    final stream = _idjMap(row);
    if (stream['drm'] != null) {
      throw StateError('该插件返回了 DRM 加密播放地址，当前播放链暂不支持');
    }
    final url = _idjText(stream['url']);
    if (!_idjIsPlayableStreamUrl(url)) continue;
    final headers = <String, String>{};
    final rawHeaders = stream['headers'];
    if (rawHeaders is Map) {
      for (final entry in rawHeaders.entries) {
        headers[entry.key.toString()] = entry.value.toString();
      }
    }
    return IdjPlayResult(url: url, headers: headers);
  }
  throw StateError('插件没有返回可播放地址');
}

bool _idjIsPlayableStreamUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.scheme != 'https') return false;
  if (uri.userInfo.isNotEmpty) return false;
  if (uri.hasPort && uri.port != 443) return false;
  final host = uri.host.toLowerCase();
  if (host.isEmpty) return false;
  if (RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(host)) return false;
  return true;
}

/// pages 结果（comic）→ 图片地址列表：接受 {images:[...]} /
/// {pages:[...]} / 直接数组三种形态，元素可为字符串或 {url}。
List<String> parseIdjPages(Object? raw) {
  final Object? listRaw;
  if (raw is List) {
    listRaw = raw;
  } else {
    final json = _idjMap(raw);
    listRaw = json['images'] ?? json['pages'] ?? json['list'];
  }
  final urls = <String>[];
  for (final row in _idjList(listRaw)) {
    if (row is String) {
      if (row.isNotEmpty) urls.add(row);
    } else if (row is Map) {
      final url = _idjFirstText(
        Map<String, dynamic>.from(row),
        const ['url', 'src', 'pic'],
      );
      if (url.isNotEmpty) urls.add(url);
    }
    if (urls.length >= 2000) break;
  }
  return urls;
}
