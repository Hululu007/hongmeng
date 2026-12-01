import 'dart:convert' show utf8;
import 'dart:io' show Directory, File, Platform;

import 'package:archive/archive.dart' show ZipDecoder;

import 'package:ds_player/http/app_http_client.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/path_utils.dart';
import 'package:ds_player/utils/storage_pref.dart';

/// assrt.net（射手字幕）在线搜索服务（docs/player/SUBTITLE-DESIGN.md §7.4，
/// FongMi SubtitleApi 同构三步）：
/// search(q/cnt/pos/filelist=1) → detail(id) → 下载（zip 自动解压为候选）。
/// token 从设置项读取（Pref.subtitleSearchToken），服务层无 UI 依赖。
abstract final class SubSearchService {
  static const _searchUrl = 'https://api.assrt.net/v1/sub/search';
  static const _detailUrl = 'https://api.assrt.net/v1/sub/detail';
  static const pageSize = 15;

  /// 可下载/可挂载的字幕扩展（含 zip 压缩包；FongMi SubtitleArchive 同集）
  static bool isSupportedName(String name) {
    final lower = name.toLowerCase();
    const exts = ['.srt', '.ass', '.ssa', '.vtt', '.zip'];
    return exts.any(lower.endsWith);
  }

  static bool get hasToken => Pref.subtitleSearchToken.isNotEmpty;

  /// search：关键词 + 偏移分页。返回 (条目, 是否可能有更多)。
  /// 条目 id>0 且带可用文件（filelist 命中或直链 url）才收
  static Future<SubSearchPage> search({
    required String token,
    required String keyword,
    int pos = 0,
  }) async {
    final uri = Uri.parse(_searchUrl).replace(queryParameters: {
      'token': token,
      'q': keyword,
      'cnt': '$pageSize',
      'pos': '$pos',
      'filelist': '1',
    });
    final json = await _getJson(uri);
    final subs = _subtitlesOf(json);
    final items = <SubSearchItem>[
      for (final s in subs)
        if ((s['id'] is int || int.tryParse('${s['id']}') != null) &&
            _hasSearchFiles(s))
          SubSearchItem(
            id: int.parse('${s['id']}'),
            name: _firstOf(s, const ['native_name', 'title', 'filename',
                  'videoname']),
            lang: _langOf(s['lang']),
            fileCount: _searchFileCount(s),
          ),
    ];
    return SubSearchPage(items: items);
  }

  /// detail：拉条目文件列表 → 文件级候选（zip/srt 直链）
  static Future<List<SubSearchItem>> detail({
    required String token,
    required int id,
  }) async {
    final uri = Uri.parse(_detailUrl).replace(queryParameters: {
      'token': token,
      'id': '$id',
    });
    final json = await _getJson(uri);
    final subs = _subtitlesOf(json);
    final items = <SubSearchItem>[];
    for (final s in subs) {
      final fallbackName = _firstOf(s, const ['filename', 'native_name',
            'title', 'videoname']);
      final lang = _langOf(s['lang']);
      final files = s['filelist'];
      if (files is List) {
        for (final f in files) {
          if (f is! Map) continue;
          final url = f['url']?.toString() ?? '';
          final name = (f['f'] ?? f['filename'] ?? f['name'])
                  ?.toString() ??
              '';
          if (url.isEmpty || !isSupportedName(name.isEmpty ? url : name)) {
            continue;
          }
          items.add(SubSearchItem(
            id: id,
            name: name.isEmpty ? fallbackName : name,
            lang: lang,
            url: url,
          ));
        }
      }
      // 无 filelist 时回退条目直链
      final direct = s['url']?.toString() ?? '';
      if (items.isEmpty && direct.isNotEmpty && isSupportedName(direct)) {
        items.add(SubSearchItem(
          id: id,
          name: fallbackName,
          lang: lang,
          url: direct,
        ));
      }
    }
    if (items.isEmpty) {
      throw const SubSearchException('该条目没有可下载的字幕文件');
    }
    return items;
  }

  /// 下载字幕文件到 temp 缓存，返回本地路径；zip 自动解压为候选列表
  /// （多文件列出单选）。非 zip 原样返回单候选
  static Future<List<String>> download(String url, String name) async {
    final bytes = await _getBytes(url);
    final lower = name.toLowerCase();
    if (!lower.endsWith('.zip')) {
      final file = await _cacheFile(name);
      await file.writeAsBytes(bytes, flush: true);
      return [file.path];
    }
    // zip 解压：提取全部支持的字幕文件（保留内部目录名防重名）
    final archive = ZipDecoder().decodeBytes(bytes);
    final extracted = <String>[];
    final dir = await _cacheDir();
    for (final entry in archive) {
      if (entry.isFile) {
        final base = entry.name.split(Platform.pathSeparator).last;
        final slash = entry.name.lastIndexOf('/');
        final subDir = slash > 0 ? entry.name.substring(0, slash) : '';
        if (!isSupportedName(base)) continue;
        final target = File(
            '${dir.path}${Platform.pathSeparator}'
            '${subDir.isEmpty ? '' : '${_sanitize(subDir)}_'}${_sanitize(base)}');
        await target.writeAsBytes(entry.content as List<int>, flush: true);
        extracted.add(target.path);
      }
    }
    if (extracted.isEmpty) {
      throw const SubSearchException('压缩包内没有字幕文件');
    }
    extracted.sort();
    return extracted;
  }

  // ===== 内部 =====

  static Future<Map<String, dynamic>> _getJson(Uri uri) async {
    final client = AppHttpClient.create();
    try {
      final req = await client.getUrl(uri);
      final resp = await req.close().timeout(const Duration(seconds: 20));
      final builder = <int>[];
      await for (final chunk in resp) {
        builder.addAll(chunk);
      }
      final body = utf8.decode(builder);
      if (resp.statusCode >= 400) {
        throw SubSearchException('assrt 请求失败 HTTP ${resp.statusCode}');
      }
      final json = JsonUtils.parseMap(body);
      if (json == null) {
        throw const SubSearchException('assrt 响应解析失败');
      }
      // 协议错误：status != 0 → errmsg/message（FongMi 同口径）
      final status = json['status'];
      final statusOk = status is int ? status == 0 : true;
      if (!statusOk) {
        final err = (json['errmsg'] ?? json['message'])?.toString() ?? '$status';
        throw SubSearchException(err.contains('token') || err.contains('Token')
            ? 'token 无效或未授权（$err）'
            : err);
      }
      return json;
    } finally {
      client.close();
    }
  }

  static List<Map<String, dynamic>> _subtitlesOf(Map<String, dynamic> json) {
    final sub = json['sub'];
    // subs 键可可为 List 或单对象（assrt 老形态）
    final dynamic subs = sub is Map ? sub['subs'] : null;
    if (subs is List) {
      return [for (final s in subs) if (s is Map) Map<String, dynamic>.from(s)];
    }
    if (subs is Map) return [Map<String, dynamic>.from(subs)];
    return const [];
  }

  /// 搜索结果过滤（FongMi hasSearchFiles）：无 filelist 键 = 未知（收）；
  /// 有则要求至少一个支持扩展名的文件名
  static bool _hasSearchFiles(Map<String, dynamic> s) {
    final files = s['filelist'];
    if (files == null) return true;
    if (files is! List) return true;
    return files.any((f) {
      if (f is! Map) return false;
      final name = (f['f'] ?? f['filename'] ?? f['name'])?.toString() ?? '';
      return isSupportedName(name);
    });
  }

  static int _searchFileCount(Map<String, dynamic> s) {
    final files = s['filelist'];
    return files is List ? files.length : 0;
  }

  static String _firstOf(Map<String, dynamic> s, List<String> keys) {
    for (final k in keys) {
      final v = s[k]?.toString();
      if (v != null && v.trim().isNotEmpty) return v.trim();
    }
    return '';
  }

  /// lang 字段容错：{"desc":"简英"} / "chs" / null
  static String _langOf(dynamic lang) {
    if (lang is Map) return lang['desc']?.toString() ?? '';
    return lang?.toString() ?? '';
  }

  static Future<List<int>> _getBytes(String url) async {
    final client = AppHttpClient.create();
    try {
      final req = await client.openUrl('GET', Uri.parse(url));
      final resp = await req.close().timeout(const Duration(seconds: 30));
      if (resp.statusCode >= 400) {
        throw SubSearchException('字幕下载失败 HTTP ${resp.statusCode}');
      }
      final builder = <int>[];
      await for (final chunk in resp) {
        builder.addAll(chunk);
      }
      return builder;
    } finally {
      client.close();
    }
  }

  static Future<Directory> _cacheDir() async {
    final dir =
        Directory('$tmpDirPath${Platform.pathSeparator}sub_cache');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  static Future<File> _cacheFile(String name) async {
    final dir = await _cacheDir();
    return File(
        '${dir.path}${Platform.pathSeparator}${_sanitize(name)}');
  }

  /// 文件名消毒（路径分隔/非法字符；GBK 源可能给全角名）
  static String _sanitize(String name) =>
      name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
}

class SubSearchItem {
  final int id;
  final String name;
  final String lang;
  final String url;
  final int fileCount;

  const SubSearchItem({
    required this.id,
    required this.name,
    this.lang = '',
    this.url = '',
    this.fileCount = 0,
  });

  bool get hasDirectUrl => url.isNotEmpty;
}

class SubSearchPage {
  final List<SubSearchItem> items;
  const SubSearchPage({required this.items});
}

class SubSearchException implements Exception {
  final String message;
  const SubSearchException(this.message);
  @override
  String toString() => message;
}
