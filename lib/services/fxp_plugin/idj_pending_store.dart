import 'dart:convert' show utf8;
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'package:ds_player/utils/json_utils.dart';

/// .idjplugin 待装账（多源合映规格单第六/七节）：「打开方式」收到的
/// .idjplugin 本批**只登记不安装**——idj 引擎（QuickJS shim + eval
/// 端口）在后续 idj 批落地，本批把包原样落盘 + 记账，保证文件不丢、
/// 不被 DS 原 .json 导入路吞成普通配置。idj 批开工时消费本账：
/// [list] 取全部待装条目、装完调 [remove] 摘账。
///
/// 落盘形态：`<appSupport>/idj_pending/<条目 id>.idjplugin` + 同目录
/// index.json（条目数组）。条目 id 优先取包内 manifest.id（只读头
/// 解析，解析失败不拦登记），取不到时用内容哈希兜底
/// `pending_<sha256 前 12 位>`——同包重复登记按 id 覆盖、天然去重。

/// 待装账一条。
class IdjPendingEntry {
  const IdjPendingEntry({
    required this.id,
    required this.name,
    required this.version,
    required this.fileName,
    required this.sha256,
    required this.size,
    required this.receivedAt,
  });

  /// manifest.id（取不到时为 pending_<哈希前缀>）。
  final String id;

  /// manifest.name（取不到时为文件名）。
  final String name;
  final String version;

  /// 落盘文件名（idj_pending 目录内）。
  final String fileName;

  /// 包全字节 sha256。
  final String sha256;
  final int size;

  /// 登记时间 ISO 文本。
  final String receivedAt;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'version': version,
        'fileName': fileName,
        'sha256': sha256,
        'size': size,
        'receivedAt': receivedAt,
      };

  static IdjPendingEntry? fromJson(Map<String, dynamic> v) {
    final id = v['id']?.toString() ?? '';
    final fileName = v['fileName']?.toString() ?? '';
    if (id.isEmpty || fileName.isEmpty) return null;
    return IdjPendingEntry(
      id: id,
      name: v['name']?.toString() ?? id,
      version: v['version']?.toString() ?? '',
      fileName: fileName,
      sha256: v['sha256']?.toString() ?? '',
      size: (v['size'] as num?)?.toInt() ?? 0,
      receivedAt: v['receivedAt']?.toString() ?? '',
    );
  }
}

class IdjPendingStore {
  IdjPendingStore._();

  /// 测试接缝：非 null 时用注入的目录代替 path_provider 支持目录。
  static Future<Directory> Function()? debugSupportDirectoryProvider;

  static Future<Directory> _pendingDir() async {
    final provider = debugSupportDirectoryProvider;
    final support =
        provider != null ? await provider() : await getApplicationSupportDirectory();
    return Directory('${support.path}/idj_pending');
  }

  static File _indexFile(Directory dir) => File('${dir.path}/index.json');

  /// 只读头解析 manifest 身份（纯函数，可单测）：.idjplugin 是单文件
  /// JSON（{manifest:{id,name,version,...}, files:{...}}）；骨架不合
  /// 或字段缺失返回 null（登记走哈希兜底，不拒收）。
  static ({String id, String name, String version})? peekManifest(
    List<int> bytes,
  ) {
    try {
      final decoded = JsonUtils.parseMap(utf8.decode(bytes));
      if (decoded == null) return null;
      final manifest = decoded['manifest'];
      if (manifest is! Map) return null;
      final m = Map<String, dynamic>.from(manifest);
      final id = m['id']?.toString().trim() ?? '';
      if (id.isEmpty) return null;
      return (
        id: id,
        name: m['name']?.toString() ?? id,
        version: m['version']?.toString() ?? '',
      );
    } catch (_) {
      return null;
    }
  }

  /// 登记一个 .idjplugin 包：原样落盘 + 写账（同 id 覆盖）。
  static Future<IdjPendingEntry> register(
    String sourceName,
    List<int> bytes,
  ) async {
    final dir = await _pendingDir();
    await dir.create(recursive: true);
    final sha = sha256.convert(bytes).toString();
    final peeked = peekManifest(bytes);
    final id = peeked?.id ?? 'pending_${sha.substring(0, 12)}';
    final safeId = id.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');
    final fileName = '$safeId.idjplugin';
    await File('${dir.path}/$fileName').writeAsBytes(bytes, flush: true);
    final entry = IdjPendingEntry(
      id: id,
      name: peeked?.name ?? sourceName,
      version: peeked?.version ?? '',
      fileName: fileName,
      sha256: sha,
      size: bytes.length,
      receivedAt: DateTime.now().toIso8601String(),
    );
    final entries = await list();
    entries.removeWhere((e) => e.id == id);
    entries.add(entry);
    await _writeIndex(dir, entries);
    return entry;
  }

  /// 全部待装条目（登记序）。
  static Future<List<IdjPendingEntry>> list() async {
    try {
      final dir = await _pendingDir();
      final file = _indexFile(dir);
      if (!await file.exists()) return [];
      final decoded = JsonUtils.parse(await file.readAsString());
      if (decoded is! List) return [];
      final out = <IdjPendingEntry>[];
      for (final raw in decoded) {
        if (raw is Map) {
          final e =
              IdjPendingEntry.fromJson(Map<String, dynamic>.from(raw));
          if (e != null) out.add(e);
        }
      }
      return out;
    } catch (_) {
      return [];
    }
  }

  /// 摘账并删落盘文件（idj 批装完后调用；不存在幂等返回 false）。
  static Future<bool> remove(String id) async {
    final entries = await list();
    final hit = entries.where((e) => e.id == id).firstOrNull;
    if (hit == null) return false;
    final dir = await _pendingDir();
    final file = File('${dir.path}/${hit.fileName}');
    if (await file.exists()) await file.delete();
    entries.removeWhere((e) => e.id == id);
    await _writeIndex(dir, entries);
    return true;
  }

  /// 待装包落盘文件（idj 批安装时读取）。
  static Future<File?> fileOf(IdjPendingEntry entry) async {
    final dir = await _pendingDir();
    final file = File('${dir.path}/${entry.fileName}');
    return await file.exists() ? file : null;
  }

  static Future<void> _writeIndex(
    Directory dir,
    List<IdjPendingEntry> entries,
  ) async {
    await dir.create(recursive: true);
    await _indexFile(dir).writeAsString(
      JsonUtils.encode([for (final e in entries) e.toJson()]),
      flush: true,
    );
  }
}
