import 'dart:convert' show base64Encode, utf8;

import 'package:crypto/crypto.dart';

import 'package:ds_player/utils/json_utils.dart';

/// idj 插件的 manifest 模型与包解析（鸿蒙 idj 批·件2）：校验口径
/// 与凡人/魔蚁现行实现逐条一致（同一个 .idjplugin 三端通用，
/// 校验不一致就会出现一端装得上、一端装不上）。与凡人的差异
/// 只有落账载体：凡人用 SharedPreferences，DS 照 legado/fxp
/// 先例落文件账（见 idj_store.dart）；模型与校验零改动。
/// JSON 解析走 [JsonUtils]（仓库规矩，禁直用 jsonDecode）。

/// 宿主实现的 idj1 规格水平：minAppVersion 只认这个规格版本
/// 比对，不用 App 版本号。
const String idjHostSpecVersion = '1.5.2';

/// 内置远程插件索引（地址绑定在程序里、界面不显示）。打开 idj
/// 区段自动拉取，插件本身不预装、逐个点安装。索引格式：
/// `{"name", "plugins": [...], "cms": []}`，条目的 `manifest`
/// 是相对索引地址的包路径。
const String idjBuiltInSubscriptionUrl =
    'https://raw.githubusercontent.com/hoyittvggfh45/moytv/plugins/index.json';

/// 内置订阅不可删：removeSubscription 遇到它直接返回。
bool idjIsBuiltInSubscription(String url) =>
    url.trim() == idjBuiltInSubscriptionUrl;

/// 内置订阅在界面上的显示名（只给名、不给地址）。
const String idjBuiltInSubscriptionLabel = '官方插件源';

/// 插件链路的失败：带一句人话原因，界面原样展示，不吞。
class IdjPluginFailure implements Exception {
  IdjPluginFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 界面错误文案口径：IdjPluginFailure 的 message 本就是写给用户
/// 看的中文，可直接用；其它异常一律换成调用方给的中文兜底。
String idjPluginUserErrorText(Object error, String fallback) =>
    error is IdjPluginFailure ? error.message : fallback;

/// probe 试加载的回调：把包里的脚本与 manifest 传给运行时，
/// 运行时加载入口脚本、检查 `export default` 是否齐 manifest
/// 声明的能力函数；失败抛 [IdjPluginFailure] 写明原因。
typedef IdjProbeFn = Future<void> Function({
  required String pluginId,
  required String script,
  required Map<String, dynamic> manifest,
});

/// idj 内容类型 → DS 站行 category（显式映射，禁止留空——DS 空
/// category 默认补「影视」会混进视频名单）。live 型不建站行：
/// DS 直播是独立体系（liveProfiles），凡人同样只登记
/// video/shortdrama 站（DS 多登记 comic：有漫画区 + pics://
/// 消费链，按任务口径 category 按内容显式写、服从 site_zone）。
String? idjCategoryForType(String type) => switch (type) {
      'video' => '影视',
      'shortdrama' => '短剧',
      'comic' => '漫画',
      _ => null,
    };

/// manifest 校验（与凡人 IdjPluginManifest 同口径）：解析 + 逐条
/// 问题清单。域名清单在 fromJson 先归一化（剥协议头/端口/路径、
/// 转小写）再验形态——校验、落盘登记、运行时三处用同一份清单。
class IdjPluginManifest {
  IdjPluginManifest({
    required this.id,
    required this.name,
    required this.version,
    required this.entry,
    required this.type,
    required this.adult,
    required this.author,
    required this.description,
    required this.capabilities,
    required this.httpDomains,
    required this.mediaDomains,
    required this.cloudflare,
    required this.storagePermission,
    required this.loginPermission,
    required this.minAppVersion,
    required this.updateUrl,
    required this.raw,
  });

  factory IdjPluginManifest.fromJson(Map<String, dynamic> json) {
    final permissions = json['permissions'] is Map
        ? Map<String, dynamic>.from(json['permissions'] as Map)
        : const <String, dynamic>{};
    final update = json['update'] is Map
        ? Map<String, dynamic>.from(json['update'] as Map)
        : const <String, dynamic>{};
    final httpDomains = normalizeDomainList(permissions['http']);
    final mediaDomains = normalizeDomainList(permissions['media']);
    // author 在仓库形态里是对象 {name, contact}，旧形态是字符串；
    // 两种都收，展示时取名字。
    var author = '';
    final rawAuthor = json['author'];
    if (rawAuthor is Map) {
      author = (rawAuthor['name'] as Object?)?.toString() ?? '';
    } else if (rawAuthor != null) {
      author = rawAuthor.toString();
    }
    final raw = Map<String, dynamic>.from(json);
    if (raw['permissions'] is Map) {
      final rawPermissions = Map<String, dynamic>.from(
        raw['permissions'] as Map,
      );
      if (rawPermissions.containsKey('http')) {
        rawPermissions['http'] = httpDomains;
      }
      if (rawPermissions.containsKey('media')) {
        rawPermissions['media'] = mediaDomains;
      }
      raw['permissions'] = rawPermissions;
    }
    return IdjPluginManifest(
      id: (json['id'] as Object?)?.toString() ?? '',
      name: (json['name'] as Object?)?.toString() ?? '',
      version: (json['version'] as Object?)?.toString() ?? '',
      entry: (json['entry'] as Object?)?.toString() ?? '',
      type: (json['type'] as Object?)?.toString() ?? '',
      adult: json['adult'] == true,
      author: author,
      description: (json['description'] as Object?)?.toString() ?? '',
      capabilities: [
        for (final row in json['capabilities'] as List? ?? const [])
          if (row != null && row.toString().isNotEmpty) row.toString(),
      ],
      httpDomains: httpDomains,
      mediaDomains: mediaDomains,
      cloudflare: permissions['cloudflare'] == true,
      storagePermission: permissions['storage'] == true,
      loginPermission: permissions['login'] == true,
      minAppVersion: (json['minAppVersion'] as Object?)?.toString() ?? '',
      updateUrl: (update['url'] as Object?)?.toString() ?? '',
      raw: raw,
    );
  }

  /// 域名清单归一化（只做减法，不扩大主机集合）：逐条剥协议头、
  /// 剥路径/查询/片段、剥端口、转小写。归一化后仍须过
  /// [_domainPattern] 才合法，见 [problems]。
  static String normalizeDomain(String value) {
    var v = value.trim().toLowerCase();
    final schemeEnd = v.indexOf('://');
    if (schemeEnd >= 0) v = v.substring(schemeEnd + 3);
    for (final sep in const ['/', '?', '#']) {
      final idx = v.indexOf(sep);
      if (idx >= 0) v = v.substring(0, idx);
    }
    final portStart = v.indexOf(':');
    if (portStart >= 0) v = v.substring(0, portStart);
    return v;
  }

  static List<String> normalizeDomainList(Object? rows) => [
        for (final row in rows as List? ?? const [])
          if (row != null && row.toString().isNotEmpty)
            normalizeDomain(row.toString()),
      ];

  final String id;
  final String name;
  final String version;
  final String entry;
  final String type;
  final bool adult;
  final String author;
  final String description;
  final List<String> capabilities;
  final List<String> httpDomains;
  final List<String> mediaDomains;
  final bool cloudflare;
  final bool storagePermission;
  final bool loginPermission;
  final String minAppVersion;
  final String updateUrl;

  /// manifest JSON（运行时白名单用；域名清单已归一化，其余原样）。
  final Map<String, dynamic> raw;

  /// manifest.id 的末段（`com.idj.ext.chengguo` → `chengguo`）。
  String get shortName => id.split('.').last;

  /// integrity 取值：扁平字符串形态直接取整个字符串；对象形态取
  /// `integrity.files[entry]`；都没有时回 null（不校验）。
  String? integrityValue() {
    final integrity = raw['integrity'];
    if (integrity is String) return integrity;
    if (integrity is Map) {
      final files = Map<String, dynamic>.from(integrity)['files'];
      if (files is Map) {
        final value = files[entry];
        if (value is String) return value;
      }
    }
    return null;
  }

  /// `x.y.z` 三段 semver 比对：a < b 回负数，相等回 0，a > b 回正数。
  static int compareVersions(String a, String b) {
    final pa = _versionParts(a);
    final pb = _versionParts(b);
    for (var i = 0; i < 3; i++) {
      if (pa[i] != pb[i]) return pa[i].compareTo(pb[i]);
    }
    return 0;
  }

  static List<int> _versionParts(String value) {
    final parts = value.trim().split('.');
    final numbers = <int>[];
    for (var i = 0; i < 3; i++) {
      numbers.add(i < parts.length ? int.tryParse(parts[i].trim()) ?? 0 : 0);
    }
    return numbers;
  }

  static final _idPattern = RegExp(r'^[a-z0-9]+(\.[a-z0-9-]+){2,}$');
  static final _versionPattern = RegExp(r'^\d+\.\d+\.\d+$');
  static final _entryPattern = RegExp(r'^[A-Za-z0-9_-]+\.js$');
  static final _domainPattern = RegExp(r'^(\*\.)?[a-z0-9-]+(\.[a-z0-9-]+)+$');
  static final _ipv4Pattern = RegExp(r'^\d{1,3}(\.\d{1,3}){3}$');

  /// 逐条校验，失败指明是哪一条。
  List<String> problems() {
    final found = <String>[];
    if (!_idPattern.hasMatch(id)) {
      found.add('插件 id 不是合法的反向域名');
    }
    if (name.trim().isEmpty) {
      found.add('插件缺少名称');
    }
    if (!_versionPattern.hasMatch(version)) {
      found.add('插件版本不是合法的三段版本号');
    }
    if (!_entryPattern.hasMatch(entry)) {
      found.add('插件入口不是合法的 .js 文件名');
    }
    const knownTypes = {'video', 'shortdrama', 'comic', 'live'};
    if (!knownTypes.contains(type)) {
      found.add('插件类型未知（只支持 video / shortdrama / comic / live）');
    } else {
      final required = switch (type) {
        'video' || 'shortdrama' => const ['detail', 'play'],
        'comic' => const ['detail', 'pages'],
        'live' => const ['play'],
        _ => const <String>[],
      };
      for (final capability in required) {
        if (!capabilities.contains(capability)) {
          found.add('缺少 $capability 能力');
        }
      }
    }
    for (final domain in [...httpDomains, ...mediaDomains]) {
      // 合法形态：域名或公网 IP 字面量（真实插件有把接口挂在公网
      // IP 上的）；回环（127.*、0.0.0.0）仍拒——本机跑着本地媒体
      // 代理，不许插件借域名清单把请求打回本机回环。
      final isIp = _ipv4Pattern.hasMatch(domain);
      final isDomain = !isIp && _domainPattern.hasMatch(domain);
      final isUsableIp =
          isIp && !domain.startsWith('127.') && domain != '0.0.0.0';
      if (!isDomain && !isUsableIp) {
        found.add('域名不合法：$domain（只支持 example.com、*.example.com 或公网 IP 形态）');
      }
    }
    if (updateUrl.isNotEmpty) {
      final uri = Uri.tryParse(updateUrl);
      if (uri == null || uri.scheme != 'https') {
        found.add('update.url 必须是 https 地址');
      }
    }
    if (minAppVersion.isNotEmpty &&
        compareVersions(minAppVersion, idjHostSpecVersion) > 0) {
      found.add('minAppVersion $minAppVersion 高于本机支持的 $idjHostSpecVersion');
    }
    return found;
  }
}

/// 索引里的一条插件记录（轻量登记；manifest 本体不进账，
/// 用时读包文件——包文件是唯一事实来源）。
class IdjPluginIndexEntry {
  IdjPluginIndexEntry({
    required this.pluginId,
    required this.name,
    required this.version,
    required this.type,
    required this.adult,
    required this.enabled,
    required this.origin,
    required this.fileHash,
    required this.siteKey,
    required this.installedAt,
    this.failures = 0,
    this.lastCountedFailureAt = 0,
  });

  factory IdjPluginIndexEntry.fromJson(
    String pluginId,
    Map<String, dynamic> json,
  ) =>
      IdjPluginIndexEntry(
        pluginId: pluginId,
        name: (json['name'] as Object?)?.toString() ?? '',
        version: (json['version'] as Object?)?.toString() ?? '',
        type: (json['type'] as Object?)?.toString() ?? '',
        adult: json['adult'] == true,
        enabled: json['enabled'] != false,
        origin: (json['origin'] as Object?)?.toString() ?? 'import',
        fileHash: (json['fileHash'] as Object?)?.toString() ?? '',
        siteKey: (json['siteKey'] as Object?)?.toString() ?? '',
        installedAt:
            json['installedAt'] is num ? (json['installedAt'] as num).toInt() : 0,
        failures: json['failures'] is num ? (json['failures'] as num).toInt() : 0,
        lastCountedFailureAt: json['lastCountedFailureAt'] is num
            ? (json['lastCountedFailureAt'] as num).toInt()
            : 0,
      );

  final String pluginId;
  final String name;
  final String version;
  final String type;
  final bool adult;
  final bool enabled;
  final String origin;
  final String fileHash;
  final String siteKey;
  final int installedAt;
  final int failures;

  /// 看门狗最近一次「计入」的失败时刻（毫秒）：冷却窗内的连环
  /// 失败不重复计数，见 idj_store 的 recordFailure。
  final int lastCountedFailureAt;

  Map<String, dynamic> toJson() => {
        'name': name,
        'version': version,
        'type': type,
        'adult': adult,
        'enabled': enabled,
        'origin': origin,
        'fileHash': fileHash,
        'siteKey': siteKey,
        'installedAt': installedAt,
        'failures': failures,
        'lastCountedFailureAt': lastCountedFailureAt,
      };

  IdjPluginIndexEntry copyWith({
    bool? enabled,
    int? failures,
    int? lastCountedFailureAt,
  }) =>
      IdjPluginIndexEntry(
        pluginId: pluginId,
        name: name,
        version: version,
        type: type,
        adult: adult,
        enabled: enabled ?? this.enabled,
        origin: origin,
        fileHash: fileHash,
        siteKey: siteKey,
        installedAt: installedAt,
        failures: failures ?? this.failures,
        lastCountedFailureAt: lastCountedFailureAt ?? this.lastCountedFailureAt,
      );
}

/// 解析好的一个 `.idjplugin` 包（内存形态，写盘用原文）。
class IdjPluginBundle {
  IdjPluginBundle({
    required this.manifest,
    required this.script,
    required this.fileHash,
    required this.rawText,
  });

  final IdjPluginManifest manifest;
  final String script;
  final String fileHash;
  final String rawText;

  /// 入口脚本按 UTF-8 算 SHA-256 再 base64（打包脚本同款算法）。
  static String hashScript(String script) =>
      base64Encode(sha256.convert(utf8.encode(script)).bytes);

  /// 解析 `.idjplugin` 包文本：JSON 结构 → manifest 校验 →
  /// 入口脚本存在 → integrity 核对。失败抛中文 [IdjPluginFailure]。
  static IdjPluginBundle parseText(String text) {
    final decoded = JsonUtils.parse(text);
    if (decoded is! Map<String, dynamic>) {
      throw IdjPluginFailure('不是合法的 .idjplugin（缺少 manifest 或入口脚本）');
    }
    final manifestJson = decoded['manifest'];
    final filesJson = decoded['files'];
    if (manifestJson is! Map || filesJson is! Map) {
      throw IdjPluginFailure('不是合法的 .idjplugin（缺少 manifest 或入口脚本）');
    }
    final manifest = IdjPluginManifest.fromJson(
      Map<String, dynamic>.from(manifestJson),
    );
    final problems = manifest.problems();
    if (problems.isNotEmpty) {
      throw IdjPluginFailure('manifest 校验失败：${problems.join('；')}');
    }
    final files = Map<String, dynamic>.from(filesJson);
    final script = files[manifest.entry];
    if (script is! String || script.isEmpty) {
      throw IdjPluginFailure('不是合法的 .idjplugin（缺少 manifest 或入口脚本）');
    }
    final fileHash = hashScript(script);
    verifyIntegrity(manifest, fileHash);
    return IdjPluginBundle(
      manifest: manifest,
      script: script,
      fileHash: fileHash,
      rawText: text,
    );
  }

  /// integrity 核对：去掉 `sha256-` 前缀后逐字节比对；不符拒装。
  /// 签名口径（与凡人/魔蚁一致）：只认包不认签名——
  /// `integrity.signature` 当它不存在，不验、不拒、不提示。
  static void verifyIntegrity(IdjPluginManifest manifest, String fileHash) {
    final expected = manifest.integrityValue();
    if (expected == null || expected.isEmpty) return;
    final stripped = expected.startsWith('sha256-')
        ? expected.substring('sha256-'.length)
        : expected;
    if (stripped != fileHash) {
      throw IdjPluginFailure(
        '完整性校验失败：文件哈希与 manifest 不一致，已拒绝安装（插件 ${manifest.id}）',
      );
    }
  }
}

/// 已安装插件的列表视图（含包文件校验结果）。
class IdjInstalledPlugin {
  IdjInstalledPlugin({
    required this.entry,
    required this.manifest,
    required this.damaged,
    this.damageReason = '',
  });

  final IdjPluginIndexEntry entry;
  final IdjPluginManifest? manifest;
  final bool damaged;
  final String damageReason;
}

/// 更新时的权限差异：装更新免确认（用户口径），差异只作装完后的
/// 提示文案来源，不拦安装。
class IdjPermissionDiff {
  IdjPermissionDiff({
    required this.addedDomains,
    required this.addedCapabilities,
    required this.cloudflareEnabled,
    required this.loginEnabled,
    required this.storageEnabled,
    required this.adultBecameTrue,
    required this.minAppVersionRaised,
    required this.newMinAppVersion,
  });

  final List<String> addedDomains;
  final List<String> addedCapabilities;
  final bool cloudflareEnabled;
  final bool loginEnabled;
  final bool storageEnabled;
  final bool adultBecameTrue;
  final bool minAppVersionRaised;
  final String newMinAppVersion;

  bool get hasExpansion =>
      addedDomains.isNotEmpty ||
      cloudflareEnabled ||
      loginEnabled ||
      storageEnabled ||
      adultBecameTrue;

  bool get isEmpty =>
      !hasExpansion && addedCapabilities.isEmpty && !minAppVersionRaised;

  /// 差异项中文列表（给装后提示展示）。
  List<String> describe() => [
        if (addedDomains.isNotEmpty)
          '新版本多申请了 ${addedDomains.length} 个域名：${addedDomains.join('、')}',
        if (cloudflareEnabled) '新版本开启了 Cloudflare 验证',
        if (loginEnabled) '新版本开启了登录',
        if (storageEnabled) '新版本开启了存储',
        if (adultBecameTrue) '成人标记由否变是',
        if (addedCapabilities.isNotEmpty) '新增能力：${addedCapabilities.join('、')}',
        if (minAppVersionRaised) '最低宿主版本提高到 $newMinAppVersion',
      ];

  /// 更新时算 PermissionDiff（凡人口径逐项对齐）。
  static IdjPermissionDiff between(
    IdjPluginManifest oldManifest,
    IdjPluginManifest newManifest,
  ) {
    final oldDomains = {
      ...oldManifest.httpDomains,
      ...oldManifest.mediaDomains,
    };
    final newDomains = {
      ...newManifest.httpDomains,
      ...newManifest.mediaDomains,
    };
    final addedDomains = newDomains.difference(oldDomains).toList()..sort();
    final addedCapabilities = newManifest.capabilities
        .where((capability) => !oldManifest.capabilities.contains(capability))
        .toList();
    return IdjPermissionDiff(
      addedDomains: addedDomains,
      addedCapabilities: addedCapabilities,
      cloudflareEnabled: !oldManifest.cloudflare && newManifest.cloudflare,
      loginEnabled:
          !oldManifest.loginPermission && newManifest.loginPermission,
      storageEnabled:
          !oldManifest.storagePermission && newManifest.storagePermission,
      adultBecameTrue: !oldManifest.adult && newManifest.adult,
      minAppVersionRaised: IdjPluginManifest.compareVersions(
            newManifest.minAppVersion,
            oldManifest.minAppVersion,
          ) >
          0,
      newMinAppVersion: newManifest.minAppVersion,
    );
  }
}

/// 订阅里的一个插件条目：`manifest` 是相对订阅地址的包路径或
/// 内联 manifest（内联形态没有脚本地址，装不了、明确报错）。
class IdjSubscriptionPlugin {
  IdjSubscriptionPlugin({
    required this.id,
    required this.name,
    required this.version,
    required this.type,
    required this.adult,
    required this.description,
    required this.manifestUrl,
    this.manifest,
  });

  final String id;
  final String name;
  final String version;
  final String type;
  final bool adult;
  final String description;
  final String manifestUrl;
  final Map<String, dynamic>? manifest;
}

/// 订阅里的一个 CMS 采集站条目：只展示（名 + adult 标记），不接
/// 线；api 地址不在界面显示（与远程地址不显示口径一致）。
class IdjSubscriptionCms {
  IdjSubscriptionCms({required this.name, required this.api, required this.adult});

  final String name;
  final String api;
  final bool adult;
}

class IdjSubscription {
  IdjSubscription({
    required this.url,
    required this.name,
    required this.plugins,
    required this.cms,
    this.error = '',
  });

  final String url;
  final String name;
  final List<IdjSubscriptionPlugin> plugins;
  final List<IdjSubscriptionCms> cms;
  final String error;

  bool get isBuiltIn => idjIsBuiltInSubscription(url);

  /// 界面显示名：内置订阅只给固定名；用户订阅给订阅自带名，
  /// 都不露地址原文。
  String get displayName {
    if (isBuiltIn) return idjBuiltInSubscriptionLabel;
    return name.isEmpty ? '远程插件源' : name;
  }

  IdjSubscription withError(String value) => IdjSubscription(
        url: url,
        name: name,
        plugins: plugins,
        cms: cms,
        error: value,
      );

  /// 解析订阅 JSON：`{"name", "plugins": [...], "cms": [...]}`。
  static IdjSubscription parseJson(Map<String, dynamic> json, Uri baseUri) {
    final plugins = <IdjSubscriptionPlugin>[];
    for (final row in json['plugins'] as List? ?? const []) {
      if (row is! Map) continue;
      final parsed = Map<String, dynamic>.from(row);
      final manifestRaw = parsed['manifest'];
      var manifestUrl = '';
      Map<String, dynamic>? manifest;
      if (manifestRaw is String && manifestRaw.isNotEmpty) {
        try {
          manifestUrl = baseUri.resolve(manifestRaw).toString();
        } catch (_) {
          continue;
        }
      } else if (manifestRaw is Map) {
        manifest = Map<String, dynamic>.from(manifestRaw);
      }
      plugins.add(
        IdjSubscriptionPlugin(
          id: (parsed['id'] as Object?)?.toString() ?? '',
          name: (parsed['name'] as Object?)?.toString() ?? '',
          version: (parsed['version'] as Object?)?.toString() ?? '',
          type: (parsed['type'] as Object?)?.toString() ?? '',
          adult: parsed['adult'] == true,
          description: (parsed['description'] as Object?)?.toString() ?? '',
          manifestUrl: manifestUrl,
          manifest: manifest,
        ),
      );
    }
    final cms = <IdjSubscriptionCms>[
      for (final row in json['cms'] as List? ?? const [])
        if (row is Map)
          IdjSubscriptionCms(
            name: (Map<String, dynamic>.from(row)['name'] as Object?)
                    ?.toString() ??
                '',
            api: (Map<String, dynamic>.from(row)['api'] as Object?)
                    ?.toString() ??
                '',
            adult: Map<String, dynamic>.from(row)['adult'] == true,
          ),
    ];
    return IdjSubscription(
      url: baseUri.toString(),
      name: (json['name'] as Object?)?.toString() ?? '',
      plugins: plugins,
      cms: cms,
    );
  }
}

/// 有 update.url 且拉到新版的插件。
class IdjUpdateCandidate {
  IdjUpdateCandidate({
    required this.pluginId,
    required this.currentVersion,
    required this.latestVersion,
    required this.manifest,
  });

  final String pluginId;
  final String currentVersion;
  final String latestVersion;
  final IdjPluginManifest manifest;
}

enum IdjInterpretKind { bundle, subscription, m3u, tvbox, unsupported }

/// interpret 的分流结果：粘贴文本或链接统一分流后的安装动作。
class IdjInterpretResult {
  IdjInterpretResult({
    required this.kind,
    required this.message,
    this.bundleText,
    this.subscription,
  });

  final IdjInterpretKind kind;
  final String message;
  final String? bundleText;
  final IdjSubscription? subscription;
}
