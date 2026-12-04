// 小程序清单模型＋校验（J8 宿主 S1 骨架）。
//
// 底本：魔蚁现行实现 lib/miniapp/mini_app_manifest.dart（用户自家树，
// 跨线移植），按立项书（REPORT_MINIAPP_HOST_PROPOSAL）§1.1/§五.5 的
// S1 定版口径校准，逐项差异登记在 docs/miniapp/MINIAPP-FORMAT.md：
// - id 字段三名宽容：appId（正名）/ id / app_id，落盘统一 appId；
// - allowlist 双读合并：上游嵌套 network.allowlist ＋ 魔蚁扁平
//   networkAllowlist，任一写了都算数（魔蚁只读嵌套、技能档案记的
//   扁平口径与底本实物不一，双读最稳）；
// - 权限词归一：清单 navigate → 内部 navigation；已知词 10 个
//   （上游 9 ＋ 魔蚁扩展 python）；service/node/miniapp 声明只记
//   「限功能」标记不拒装（本宿主无对应运行时）；未知词记警告不拒装；
// - versionCode 缺省按 1，写了必须是正整数（更新判定只看它）；
// - entry 在 S1 只收包内相对路径；S3 起 http(s) 在线站型
//   放行（须带合法 host），其余 scheme（file:/data:/
//   javascript:/协议相对）仍拒。
//
// JSON 一律走 JsonUtils（全仓纪律，勿直连 jsonDecode）。
import 'package:ds_player/utils/json_utils.dart';
import 'package:path/path.dart' as p;

/// 宿主 SDK 版本（ant.version 与 env.getSystemInfo 的 sdkVersion）。
/// 沿魔蚁口径报 4：source.* + player.open 的解析线路按此放行；
/// 本壳 S1 覆盖面小于魔蚁全量，未接的面一律显式 NOT_IMPLEMENTED
/// 拒绝（包靠 catch 降级），不靠版本号假装。
const int kMiniAppHostSdkVersion = 4;

/// appId 形态（魔蚁实物口径）：小写字母起头的段，至少两段，
/// 段内字母/数字/下划线。
final RegExp kMiniAppIdPattern = RegExp(
  r'^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$',
);

/// 已知权限词（归一后）：上游 9 词（navigate 归一为 navigation）
/// ＋ 魔蚁扩展 python。
const Set<String> kMiniAppKnownPermissions = {
  'ui',
  'storage',
  'network',
  'navigation',
  'miniapp',
  'player',
  'source',
  'service',
  'node',
  'python',
};

/// 声明了也用不了的权限（本宿主无服务/Node/跨应用运行时）：
/// 装包不拒，清单记限功能标记，调用时桥回 NOT_IMPLEMENTED。
const Set<String> kMiniAppLimitedPermissions = {'service', 'node', 'miniapp'};

/// 权限词归一：navigate → navigation，其余原样（去空白）。
String normalizeMiniAppPermission(String raw) {
  final word = raw.trim();
  return word == 'navigate' ? 'navigation' : word;
}

class MiniAppManifest {
  const MiniAppManifest({
    required this.appId,
    required this.name,
    this.version = '',
    this.versionCode = 1,
    this.entry = 'index.html',
    this.renderer = 'webview',
    this.description = '',
    this.icon = '',
    this.minHostVersion,
    this.permissions = const <String>[],
    this.networkAllowlist = const <String>[],
    this.limitedPermissions = const <String>[],
    this.unknownPermissions = const <String>[],
    this.pythonEntry,
  });

  factory MiniAppManifest.fromJson(Map<String, dynamic> json) {
    final rawId = json['appId'] ?? json['id'] ?? json['app_id'];
    final permissions = <String>[];
    final limited = <String>[];
    final unknown = <String>[];
    final rawPermissions = json['permissions'];
    if (rawPermissions is List) {
      for (final item in rawPermissions) {
        final word = normalizeMiniAppPermission(item.toString());
        if (word.isEmpty) continue;
        if (!permissions.contains(word)) permissions.add(word);
        if (kMiniAppLimitedPermissions.contains(word) &&
            !limited.contains(word)) {
          limited.add(word);
        }
        if (!kMiniAppKnownPermissions.contains(word) &&
            !unknown.contains(word)) {
          unknown.add(word);
        }
      }
    }
    final allowlist = <String>[];
    void collectAllowlist(dynamic raw) {
      if (raw is List) {
        for (final item in raw) {
          final host = item.toString().trim();
          if (host.isNotEmpty && !allowlist.contains(host)) {
            allowlist.add(host);
          }
        }
      }
    }

    final network = json['network'];
    if (network is Map) collectAllowlist(network['allowlist']);
    collectAllowlist(json['networkAllowlist']);
    String? pythonEntry;
    final python = json['python'];
    if (python is Map && python['entry'] is String) {
      pythonEntry = python['entry'] as String;
    }
    final rawVersionCode = json['versionCode'];
    return MiniAppManifest(
      appId: (rawId ?? '').toString().trim(),
      name: (json['name'] ?? '').toString().trim(),
      version: (json['version'] ?? '').toString(),
      versionCode: rawVersionCode is num
          ? rawVersionCode.toInt()
          : int.tryParse('${rawVersionCode ?? ''}') ?? 1,
      entry: (json['entry'] ?? 'index.html').toString().trim(),
      renderer: (json['renderer'] ?? 'webview').toString().trim(),
      description: (json['description'] ?? '').toString(),
      icon: (json['icon'] ?? '').toString().trim(),
      minHostVersion: (json['minHostVersion'] as num?)?.toInt(),
      permissions: permissions,
      networkAllowlist: allowlist,
      limitedPermissions: limited,
      unknownPermissions: unknown,
      pythonEntry: pythonEntry,
    );
  }

  /// 解析清单文本；坏 JSON / 非对象返回 null（不抛）。
  static MiniAppManifest? tryParse(String raw) {
    final decoded = JsonUtils.parseMap(raw);
    if (decoded == null) return null;
    return MiniAppManifest.fromJson(decoded);
  }

  final String appId;
  final String name;
  final String version;
  final int versionCode;
  final String entry;
  final String renderer;
  final String description;

  /// 清单 icon 原值：只有 http(s) 地址可用，其余回落名称首字。
  final String icon;
  final int? minHostVersion;

  /// 归一后的权限词表（声明序）。
  final List<String> permissions;

  /// 导航/请求域名白名单（嵌套＋扁平双读合并）。
  final List<String> networkAllowlist;

  /// 声明了但本宿主无运行时的权限（service/node/miniapp）。
  final List<String> limitedPermissions;

  /// 不认识的权限词（记警告，不拒装）。
  final List<String> unknownPermissions;

  /// 魔蚁扩展：python 服务入口（S1 只登记，python.call 未接）。
  final String? pythonEntry;

  /// 图标可用地址（http/https 才算数）。
  String? get iconUrl =>
      (icon.startsWith('http://') || icon.startsWith('https://')) ? icon : null;

  /// entry 是否为在线站型（http/https 地址）。
  bool get entryIsRemote =>
      entry.startsWith('http://') || entry.startsWith('https://');

  bool hasPermission(String permission) => permissions.contains(permission);

  /// 形式校验：返回中文拒因列表，空 = 合法。装包前的判定源，
  /// 拒因原样进用户可见的安装失败提示，不许吞。
  List<String> validate() {
    final errors = <String>[];
    if (!kMiniAppIdPattern.hasMatch(appId)) {
      errors.add('appId 不合法：须为反域名形态（小写字母开头的至少两段，如 com.example.hello）');
    }
    if (name.isEmpty) errors.add('name 不能为空');
    if (versionCode < 1) errors.add('versionCode 必须是正整数');
    if (renderer != 'webview') {
      errors.add('renderer 只支持 webview，清单写的是 $renderer');
    }
    if (entry.isEmpty) {
      errors.add('entry 不能为空');
    } else if (entryIsRemote) {
      // 在线站型（S3 放行）：网址须可解析且带 host，其余
      // 形态在相对路径分支里拒（协议相对以 / 起头、带
      // scheme 的非 http(s) 含冒号）。
      final uri = Uri.tryParse(entry);
      if (uri == null || uri.host.isEmpty) {
        errors.add('entry 网址不合法：$entry');
      }
    } else if (entry.startsWith('/') ||
        entry.contains(':') ||
        entry.split('/').contains('..')) {
      errors.add('entry 必须是包内相对路径：$entry');
    }
    final minHost = minHostVersion;
    if (minHost != null && minHost > kMiniAppHostSdkVersion) {
      errors.add('小程序要求宿主版本 ≥ $minHost，本宿主为 $kMiniAppHostSdkVersion');
    }
    return errors;
  }

  bool get isValid => validate().isEmpty;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'appId': appId,
    'name': name,
    'version': version,
    'versionCode': versionCode,
    'entry': entry,
    'renderer': renderer,
    'description': description,
    if (icon.isNotEmpty) 'icon': icon,
    if (minHostVersion != null) 'minHostVersion': minHostVersion,
    'permissions': permissions,
    'network': <String, dynamic>{'allowlist': networkAllowlist},
    if (pythonEntry != null) 'python': <String, dynamic>{'entry': pythonEntry},
  };
}

/// 包内路径安全拼接（魔蚁实物同款）：relative 越出 base 返回 null。
String? safeJoinPath(String base, String relative) {
  final normalized = p.normalize(p.join(base, relative));
  final baseNormalized = p.normalize(base);
  if (normalized == baseNormalized) return normalized;
  if (!p.isWithin(baseNormalized, normalized)) return null;
  return normalized;
}

/// zip 条目名安全判定（魔蚁实物同款）：绝对路径/盘符/.. 一律非法。
bool isSafeZipEntryName(String name) {
  if (name.isEmpty) return false;
  if (name.startsWith('/') || name.startsWith('\\')) return false;
  if (name.contains(':')) return false;
  final parts = name.replaceAll('\\', '/').split('/');
  for (final part in parts) {
    if (part == '..') return false;
  }
  return true;
}
