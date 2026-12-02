import 'dart:convert' show utf8;
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/actress/actress_module_manager.dart';
import 'package:ds_player/services/hiker_plugin/hiker_module_manager.dart';
import 'package:ds_player/services/hiker_plugin/hiker_rule.dart';
import 'package:ds_player/services/hiker_plugin/hiker_store.dart';
import 'package:ds_player/services/jar_plugin/jar_bridge.dart';
import 'package:ds_player/services/jar_plugin/jar_source_store.dart';
import 'package:ds_player/services/log/audit_log.dart';
import 'package:ds_player/services/py_plugin/py_source_store.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/site/site_thumb_service.dart';
import 'package:ds_player/services/t4/live_profiles.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/site_backup.dart';
import 'package:ds_player/utils/storage.dart';

import 'fxp_package.dart';

/// .exe 装载器（鸿蒙规格单第三节）：自凡人 ApkPluginStations 的安装
/// 链移植，接缝按 DS 落——
/// - 登记表：凡人 SourceRegistry → DS SiteController 站点表，装载器
///   **直建站行**（不走 sdcard spider 扫描目录，与 DS 自带导入同形
///   不可分辨是明令禁止的混法）；
/// - 站行形态：sourceType='py-local'（`isManualOrLocalSite` 的
///   `-local` 认领口径保证 _rebuildSites 播种不丢行）＋ key 前缀
///   `fxp_`＋ pluginSiteKeys 独立键集双保险标记来源；
/// - py 落盘：`<appSupport>/fxp_plugins/<pluginId>/py/`，路径经
///   PySourceStore.registerExternalLocalPaths 登记给 py 引擎按 key
///   取文件（不进扫描目录、不被扫描刷新覆盖）；
/// - jar 分发（jar 蜘蛛运行时在 jar_plugin 域）：jarImport 行建
///   sourceType='jar-local'、api='csp_<className>' 的站行，jar 落
///   `<appSupport>/fxp_plugins/<pluginId>/jars/`，规格经
///   JarSourceStore.registerJarSpecs 登记给 jar 运行时按 key 取
///   （configId='fxp_<pluginId>'）；卸载/覆盖装按 key 注销；
/// - zone 分发：video→影视 / drama→短剧 / novel→小说 / audio→听书 /
///   comic→漫画，category 显式必填（见 fxpCategoryFor）；小说/听书/
///   漫画与 DS 自带同类同表合并消费（用户 13:58 口径），视频插件站
///   的分区展示在选站弹层（下一批）按 pluginSiteKeys 切分；
/// - 直播分发（规格单第五节）：zone=live 的行不建站行、不进
///   pluginSiteKeys——直写 liveProfiles 条目 {name,url,ua,epg,
///   pluginId,pluginVer}（凭据键照市场 live 包 marketId 先例），与
///   点播站点表两条路、账内分开记（stations/lives 两段）；只入名单
///   不自动抢当前源；卸载/对账按 pluginId 摘条目，正启用条目被摘
///   同步清 customLiveUrl；
/// - 对账纪律：只动 pluginSiteKeys 标记内的行；同 pluginId 覆盖装
///   按新清单重算行集，DS 的禁用集（disabledSiteKeys）不经手、天然
///   保留。
///
/// 落盘账：每包目录内 installed.json（pluginId/name/version/站行
/// 全规格/packageSha256），跨重启靠扫目录重建账（凡人同范式）。

/// 已装插件包账目（installed.json 的内存形态）。
class FxpPluginAccount {
  const FxpPluginAccount({
    required this.pluginId,
    required this.name,
    required this.version,
    required this.stations,
    this.lives = const [],
    this.hikers = const [],
    this.modules = const [],
    this.packageSha256 = '',
    this.installedAt = '',
  });

  final String pluginId;
  final String name;
  final String version;
  final List<FxpInstalledStation> stations;

  /// 本包的直播行账（与 stations 分开记：点播进站点表、直播进
  /// liveProfiles；pluginId 同属一包、全局唯一不撞）。旧账（直播批
  /// 之前落的）无 lives 段 → 读回空表。
  final List<FxpInstalledLive> lives;

  /// 本包的海阔规则账（与 stations/lives 分开记：海阔不建普通
  /// 站行，规则登记进 HikerStore 引擎账、由引擎账对账建站；
  /// 本段只记 ruleId/标题/文件名供市场判安装态与卸载连带）。
  /// 旧账（海阔批之前落的）无 hikers 段 → 读回空表。
  final List<FxpInstalledHiker> hikers;

  /// 本包的模块账（与 stations/lives/hikers 分开记：模块不建
  /// 站行，文件落 module/ 子目录，激活/显隐由模块管理器按全量
  /// 账折算——actress 见 ActressModuleManager.applyRecords、
  /// hiker 见 HikerModuleManager.applyRecords）。旧账（演员库
  /// 模块批之前落的）无 modules 段 → 读回空表。
  final List<FxpInstalledModule> modules;

  /// 源包文件全字节 sha256（对账/防重复装用）。
  final String packageSha256;
  final String installedAt;

  List<String> get siteKeys => [for (final s in stations) s.siteKey];
  int get stationCount => stations.length;
  int get liveCount => lives.length;
  int get hikerCount => hikers.length;
  int get moduleCount => modules.length;
}

/// 账内一行（模块）：模块在管理器里的激活凭据。moduleId 决定
/// 壳内哪套预埋页面被激活；files 是载荷文件名表（相对包目录
/// module/ 子目录），描述细节（源表/数据文件）在 module.json 里，
/// 由管理器读盘解析——账只记激活所需的最小集。
class FxpInstalledModule {
  const FxpInstalledModule({
    required this.moduleId,
    required this.name,
    required this.files,
  });

  /// 模块 id（格式层白名单已校验：actress / hiker）。
  final String moduleId;

  /// 模块展示名（module.json 的 name，确认框/市场展示用）。
  final String name;

  /// 模块载荷文件名表（相对包目录 module/ 子目录）。
  final List<String> files;

  Map<String, dynamic> toJson() => {
        'moduleId': moduleId,
        'name': name,
        'files': files,
      };

  static FxpInstalledModule? fromJson(Map<String, dynamic> v) {
    final moduleId = v['moduleId']?.toString() ?? '';
    if (moduleId.isEmpty) return null;
    final rawFiles = v['files'];
    return FxpInstalledModule(
      moduleId: moduleId,
      name: v['name']?.toString() ?? moduleId,
      files: [
        if (rawFiles is List)
          for (final f in rawFiles)
            if ('$f'.isNotEmpty) '$f',
      ],
    );
  }
}

/// 账内一行（海阔）：规则在引擎账（HikerStore）里的登记凭据。
/// ruleId 落盘前定版（HikerStore.ruleIdForPlugin 按 pluginId
/// 确定性推导），装载器与引擎账据此对上号。
class FxpInstalledHiker {
  const FxpInstalledHiker({
    required this.ruleId,
    required this.title,
    required this.file,
  });

  /// HikerStore 账内规则 id。
  final String ruleId;

  /// 规则标题（确认框/市场展示用，安装时从规则 JSON 实读）。
  final String title;

  /// 包内规则载荷文件名（相对包目录 hiker/ 子目录）。
  final String file;

  Map<String, dynamic> toJson() => {
        'ruleId': ruleId,
        'title': title,
        'file': file,
      };

  static FxpInstalledHiker? fromJson(Map<String, dynamic> v) {
    final ruleId = v['ruleId']?.toString() ?? '';
    final file = v['file']?.toString() ?? '';
    if (ruleId.isEmpty || file.isEmpty) return null;
    return FxpInstalledHiker(
      ruleId: ruleId,
      title: v['title']?.toString() ?? ruleId,
      file: file,
    );
  }
}

/// 账内一行：建行所需的站行全规格（重启对账据此重建 T4Site）。
class FxpInstalledStation {
  const FxpInstalledStation({
    required this.rowId,
    required this.siteKey,
    required this.name,
    required this.zone,
    required this.contentType,
    required this.ext,
    required this.file,
    this.adult = false,
    this.kind = 'pyImport',
    this.jarFile = '',
    this.className = '',
    this.jarMd5 = '',
  });

  final String rowId;
  final String siteKey;
  final String name;
  final String zone;
  final String contentType;
  final String ext;

  /// py 文件名（相对包目录 py/ 子目录）；jar 行为空。
  final String file;

  /// 站行 kind：pyImport（默认）/ jarImport。旧账（jar 批之前落的）
  /// 无此键 → 读回 'pyImport'，向后兼容。
  final String kind;

  /// jar 文件名（相对包目录 jars/ 子目录）；py 行为空。
  final String jarFile;

  /// jar 蜘蛛类简单名；py 行为空。
  final String className;

  /// jar 文件 md5（账内登记，登记 JarSiteSpec 时透传）；py 行为空。
  final String jarMd5;

  /// 包内站行 adult 标记（第三批补落账：第二批只在格式层校验、
  /// 账里没存，选站透视的「成人锁定站不取不露」没有信号源）。
  /// DS 本体无成人门禁状态，本标记即锁定信号：命中站的封面由
  /// SiteThumbService 锁定集拦截（见 _syncThumbLockedKeys）。
  /// 旧账（第二批落的）无此键 → 读回 false，覆盖装后自然补齐。
  final bool adult;

  Map<String, dynamic> toJson() => {
        'id': rowId,
        'siteKey': siteKey,
        'name': name,
        'zone': zone,
        'contentType': contentType,
        'ext': ext,
        'file': file,
        'adult': adult,
        'kind': kind,
        'jarFile': jarFile,
        'className': className,
        'jarMd5': jarMd5,
      };

  static FxpInstalledStation? fromJson(Map<String, dynamic> v) {
    final siteKey = v['siteKey']?.toString() ?? '';
    final file = v['file']?.toString() ?? '';
    // 旧账无 kind 键 → pyImport；有效性按 kind 分：py 行要求 file
    // 非空、jar 行 file 恒空改要求 jarFile 非空（否则 jar 行会被
    // 旧的 file 非空判据误杀）。
    final kind = v['kind']?.toString() ?? 'pyImport';
    final jarFile = v['jarFile']?.toString() ?? '';
    if (siteKey.isEmpty) return null;
    if (kind == 'jarImport' ? jarFile.isEmpty : file.isEmpty) return null;
    final adultRaw = v['adult'];
    return FxpInstalledStation(
      rowId: v['id']?.toString() ?? '',
      siteKey: siteKey,
      name: v['name']?.toString() ?? siteKey,
      zone: v['zone']?.toString() ?? 'video',
      contentType: v['contentType']?.toString() ?? '',
      ext: v['ext']?.toString() ?? '',
      file: file,
      adult: adultRaw == true || adultRaw == 1 || adultRaw == '1',
      kind: kind,
      jarFile: jarFile,
      className: v['className']?.toString() ?? '',
      jarMd5: v['jarMd5']?.toString() ?? '',
    );
  }

  /// 本行 → DS 站行（与装载器建行同一口径，对账重建共用）：
  /// pyImport 走 py-local 形态；jarImport 走 jar-local 形态、
  /// api='csp_<className>'（jar 运行时按 api 前缀分发）。
  T4Site toSite() {
    final category = fxpCategoryFor(
      FxpStationRow(
        id: rowId,
        name: name,
        zone: zone,
        contentType: contentType,
        adult: adult,
        sort: 0,
        kind: kind,
        file: file,
        ext: ext,
        jarFile: jarFile,
        className: className,
        jarMd5: jarMd5,
      ),
    );
    if (kind == 'jarImport') {
      return T4Site(
        key: siteKey,
        name: name,
        api: 'csp_$className',
        ext: ext,
        category: category,
        sourceType: 'jar-local',
      );
    }
    return T4Site(
      key: siteKey,
      name: name,
      api: '',
      ext: ext,
      category: category,
      sourceType: 'py-local',
    );
  }
}

/// 账内一行（直播）：建 liveProfiles 条目所需的全规格（重启对账据此
/// 重建条目）。直播不建 T4Site 行、不进 pluginSiteKeys——来源凭据
/// 就是条目内的 pluginId/pluginVer 额外键（市场 live 包 marketId/
/// marketVer 是逐字先例，LiveProfiles.save 按 url 回填额外键、条目
/// 存活于源管理整表编辑）。
class FxpInstalledLive {
  const FxpInstalledLive({
    required this.rowId,
    required this.name,
    required this.kind,
    required this.url,
    this.ua = '',
    this.epg = '',
    this.file = '',
  });

  final String rowId;
  final String name;

  /// liveM3u / livePlatform（格式层词表 fxpLiveKinds）。
  final String kind;

  /// 条目地址：远程地址行 = homeUrl 原样；包内 m3u 行 = 落盘文件的
  /// file:// URI（T4Request.get 有 file:// 读盘短路、LiveService.fetch
  /// 原生可消费，不新开通道）。
  final String url;
  final String ua;
  final String epg;

  /// 包内 m3u 载荷文件名（相对包目录 live/ 子目录）；远程地址行为空。
  final String file;

  Map<String, dynamic> toJson() => {
        'id': rowId,
        'name': name,
        'kind': kind,
        'url': url,
        'ua': ua,
        'epg': epg,
        'file': file,
      };

  static FxpInstalledLive? fromJson(Map<String, dynamic> v) {
    final url = v['url']?.toString() ?? '';
    if (url.isEmpty) return null;
    return FxpInstalledLive(
      rowId: v['id']?.toString() ?? '',
      name: v['name']?.toString() ?? '',
      kind: v['kind']?.toString() ?? 'liveM3u',
      url: url,
      ua: v['ua']?.toString() ?? '',
      epg: v['epg']?.toString() ?? '',
      file: v['file']?.toString() ?? '',
    );
  }

  /// 本行 → liveProfiles 条目（市场 live 包条目四字段 + 插件凭据键）。
  Map<String, dynamic> toProfileEntry(String pluginId, String pluginVer) => {
        'name': name,
        'url': url,
        'ua': ua,
        'epg': epg,
        'pluginId': pluginId,
        'pluginVer': pluginVer,
      };
}

/// 一次安装的结果。
class FxpInstallResult {
  const FxpInstallResult({
    required this.account,
    required this.sites,
    this.lives = const [],
    this.hikers = const [],
    this.modules = const [],
  });

  final FxpPluginAccount account;

  /// 本次建/更新的站行（点播路）。
  final List<T4Site> sites;

  /// 本次写入 liveProfiles 的直播行（纯点播包为空）。
  final List<FxpInstalledLive> lives;

  /// 本次登记进海阔引擎账的规则（非海阔包为空）。
  final List<FxpInstalledHiker> hikers;

  /// 本次激活的模块（非模块包为空）。
  final List<FxpInstalledModule> modules;
}

class FxpLoader {
  FxpLoader._();

  static final FxpLoader instance = FxpLoader._();

  /// 测试接缝：非 null 时用注入的支持目录代替 path_provider。
  static Future<Directory> Function()? debugSupportDirectoryProvider;

  Future<Directory> _supportDir() {
    final provider = debugSupportDirectoryProvider;
    if (provider != null) return provider();
    return getApplicationSupportDirectory();
  }

  Future<Directory> _pluginsRoot() async {
    final support = await _supportDir();
    return Directory('${support.path}/fxp_plugins');
  }

  /// 单包落盘目录：<fxp_plugins>/<净化后的 pluginId>/。
  Future<Directory> pluginDir(String pluginId) async {
    final root = await _pluginsRoot();
    final safe = pluginId.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');
    return Directory('${root.path}/$safe');
  }

  // ---------- 安装 ----------

  /// 文件入口（本地选文件/投放夹/仓库下载汇合点）。
  Future<FxpInstallResult> installFromFile(File file) async {
    final bytes = await file.readAsBytes();
    return installFromBytes(bytes);
  }

  /// 字节入口（intake 通道字节直装）：全校验解析 → 完整性交叉核对
  /// → staging 落盘 → 换名就位 → 建行登记。任一步失败抛
  /// FormatException（中文原因），不留半成品（staging 自清、旧版
  /// 目录与旧行不动）。
  Future<FxpInstallResult> installFromBytes(Uint8List bytes) async {
    final parsed = parseFxpPackage(bytes);
    final manifest = parsed.manifest;
    if (manifest.stations.isEmpty &&
        manifest.hikerFile.isEmpty &&
        manifest.moduleId.isEmpty) {
      throw const FormatException('插件清单没有任何可装的站、海阔规则或模块');
    }
    // 分发点（落盘/建行之前唯一）：zone=live 走直播路、其余走点播
    // 路，两条路在本函数之后不再交叉（规格单第五节）。
    final vodRows = [
      for (final r in manifest.stations)
        if (r.zone != 'live') r,
    ];
    final pyRows = [
      for (final r in vodRows)
        if (r.kind != 'jarImport') r,
    ];
    final jarRows = [
      for (final r in vodRows)
        if (r.kind == 'jarImport') r,
    ];
    final liveRows = [
      for (final r in manifest.stations)
        if (r.zone == 'live') r,
    ];
    // 完整性交叉核对：站行引用的文件必须真在包内（parse 已验
    // 「在包内的载荷哈希对得上」并已做同一核对，此处纵深防御；
    // 行引用落空是打包方漏登记）。
    for (final row in pyRows) {
      if (!parsed.files.containsKey('$fxpPyDir/${row.file}')) {
        throw FormatException('插件包缺少文件：${row.file}');
      }
    }
    for (final row in jarRows) {
      if (!parsed.files.containsKey('$fxpJarDir/${row.jarFile}')) {
        throw FormatException('插件包缺少文件：${row.jarFile}');
      }
    }
    for (final row in liveRows) {
      if (row.file.isNotEmpty &&
          !parsed.files.containsKey('$fxpLiveDir/${row.file}')) {
        throw FormatException('插件包缺少文件：${row.file}');
      }
    }
    final packageSha256 = sha256.convert(bytes).toString();
    final oldAccount = await readAccount(manifest.pluginId);
    final dir = await pluginDir(manifest.pluginId);
    final staging = Directory('${dir.path}.staging');
    if (await staging.exists()) await staging.delete(recursive: true);
    await staging.create(recursive: true);
    final stations = <FxpInstalledStation>[];
    final lives = <FxpInstalledLive>[];
    final hikers = <FxpInstalledHiker>[];
    final modules = <FxpInstalledModule>[];
    try {
      for (final row in pyRows) {
        final target = File('${staging.path}/py/${row.file}');
        await target.parent.create(recursive: true);
        await target.writeAsBytes(
          parsed.files['$fxpPyDir/${row.file}']!,
          flush: true,
        );
        stations.add(
          FxpInstalledStation(
            rowId: row.id,
            siteKey: fxpSiteKeyOf(row),
            name: row.name,
            zone: row.zone,
            contentType: row.contentType,
            ext: row.ext,
            file: row.file,
            adult: row.adult,
          ),
        );
      }
      // jar 行：jar 载荷落 jars/ 子目录（同一 jar 多行共用一份、
      // 只写一次）；账内行 file=''、kind/jar 三键填行内原值。
      final writtenJars = <String>{};
      for (final row in jarRows) {
        if (writtenJars.add(row.jarFile)) {
          final target = File('${staging.path}/jars/${row.jarFile}');
          await target.parent.create(recursive: true);
          await target.writeAsBytes(
            parsed.files['$fxpJarDir/${row.jarFile}']!,
            flush: true,
          );
        }
        stations.add(
          FxpInstalledStation(
            rowId: row.id,
            siteKey: fxpSiteKeyOf(row),
            name: row.name,
            zone: row.zone,
            contentType: row.contentType,
            ext: row.ext,
            file: '',
            adult: row.adult,
            kind: 'jarImport',
            jarFile: row.jarFile,
            className: row.className,
            jarMd5: row.jarMd5,
          ),
        );
      }
      for (final row in liveRows) {
        // 包内 m3u 载荷落 live/ 子目录；条目地址用最终目录的
        // file:// URI（staging 换名后路径与 dir 一致，先算先记账）。
        var url = row.homeUrl.trim();
        if (row.file.isNotEmpty) {
          final target = File('${staging.path}/live/${row.file}');
          await target.parent.create(recursive: true);
          await target.writeAsBytes(
            parsed.files['$fxpLiveDir/${row.file}']!,
            flush: true,
          );
          url = Uri.file('${dir.path}/live/${row.file}').toString();
        }
        final uaEpg = fxpLiveUaEpgOf(row);
        lives.add(
          FxpInstalledLive(
            rowId: row.id,
            name: row.name,
            kind: row.kind,
            url: url,
            ua: uaEpg.ua,
            epg: uaEpg.epg,
            file: row.file,
          ),
        );
      }
      if (manifest.hikerFile.isNotEmpty) {
        // 海阔段：载荷落 hiker/ 子目录；规则骨架在落盘前验明
        // （HikerRule.parse 抛中文原因），坏规则整包拒装——不留
        // 装完假活的海阔行；登记进引擎账在换名后由登记段做。
        final payload = parsed.files['$fxpHikerDir/${manifest.hikerFile}']!;
        final target = File('${staging.path}/hiker/${manifest.hikerFile}');
        await target.parent.create(recursive: true);
        await target.writeAsBytes(payload, flush: true);
        final rule = HikerRule.parse(utf8.decode(payload));
        hikers.add(
          FxpInstalledHiker(
            ruleId: HikerStore.ruleIdForPlugin(manifest.pluginId),
            title: rule.title,
            file: manifest.hikerFile,
          ),
        );
      }
      if (manifest.moduleId.isNotEmpty) {
        // 模块段：全部 module 载荷落 module/ 子目录（文件名可带
        // 子路径，格式层已拦 '..' 穿越）；module.json 清单在落盘
        // 前验明（描述解析不出/ id 与头部声明对不上 → 整包拒装，
        // 与海阔坏规则同纪律：不留装完假活的模块）。清单名/源表
        // 细节由模块管理器在激活时读盘解析。
        for (final name in manifest.moduleFiles) {
          final target = File('${staging.path}/module/$name');
          await target.parent.create(recursive: true);
          await target.writeAsBytes(
            parsed.files['$fxpModuleDir/$name']!,
            flush: true,
          );
        }
        final moduleJsonText = utf8.decode(
          parsed.files['$fxpModuleDir/module.json']!,
        );
        // 清单验明按 moduleId 分流：两模块清单格式不同（演员库
        // sources 源表 / 海阔 rules 规则表），各走各的解析器。
        final moduleName = manifest.moduleId == HikerModuleManager.moduleId
            ? _validateHikerModule(moduleJsonText, manifest, parsed.files)
            : _validateActressModule(moduleJsonText, manifest);
        modules.add(
          FxpInstalledModule(
            moduleId: manifest.moduleId,
            name: moduleName,
            files: manifest.moduleFiles,
          ),
        );
      }
      final account = FxpPluginAccount(
        pluginId: manifest.pluginId,
        name: manifest.name,
        version: manifest.version,
        stations: stations,
        lives: lives,
        hikers: hikers,
        modules: modules,
        packageSha256: packageSha256,
        installedAt: DateTime.now().toIso8601String(),
      );
      await File('${staging.path}/installed.json').writeAsString(
        JsonUtils.encode(_accountToJson(account)),
        flush: true,
      );
      if (await dir.exists()) await dir.delete(recursive: true);
      await staging.rename(dir.path);
      return await _registerInstalled(account, oldAccount: oldAccount);
    } catch (_) {
      if (await staging.exists()) {
        await staging.delete(recursive: true).catchError((_) => staging);
      }
      rethrow;
    }
  }

  /// 落盘就位后的登记段：建行 + 路径登记 + 键集标记 + 旧行集清理。
  Future<FxpInstallResult> _registerInstalled(
    FxpPluginAccount account, {
    FxpPluginAccount? oldAccount,
  }) async {
    final dir = await pluginDir(account.pluginId);
    PySourceStore.registerExternalLocalPaths({
      for (final s in account.stations)
        if (s.kind != 'jarImport') s.siteKey: '${dir.path}/py/${s.file}',
    });
    // jar 行登记给 jar 运行时（jar_plugin 域 JarSourceStore 按
    // siteKey 取规格）；configId 口径 'fxp_<pluginId>'。
    final jarSpecs = <String, JarSiteSpec>{
      for (final s in account.stations)
        if (s.kind == 'jarImport')
          s.siteKey: JarSiteSpec(
            siteId: s.siteKey,
            configId: 'fxp_${account.pluginId}',
            name: s.name,
            className: s.className,
            jarUrl: '${dir.path}/jars/${s.jarFile}',
            jarMd5: s.jarMd5,
            ext: s.ext,
          ),
    };
    if (jarSpecs.isNotEmpty) {
      JarSourceStore.registerJarSpecs(jarSpecs);
    }
    final sites = [for (final s in account.stations) s.toSite()];
    final newKeys = account.siteKeys.toSet();
    final staleKeys = <String>{
      if (oldAccount != null)
        for (final k in oldAccount.siteKeys)
          if (!newKeys.contains(k)) k,
    };
    if (Get.isRegistered<SiteController>()) {
      final c = SiteController.to;
      await c.suspendPersistDuring(() async {
        for (final k in staleKeys) {
          c.removeSite(k);
        }
        for (final site in sites) {
          c.addSite(site);
        }
      });
      c.markPluginSites(newKeys);
      if (staleKeys.isNotEmpty) c.unmarkPluginSites(staleKeys);
    }
    if (staleKeys.isNotEmpty) {
      PySourceStore.unregisterExternalLocalPaths(staleKeys);
      // jar 与 py 同 key 空间：覆盖装消失的旧行按 key 一并注销
      // jar 规格（非 jar 行注销无副作用）。
      JarSourceStore.unregisterJarSpecs(staleKeys);
    }
    Audit.log(
      'fxp.install',
      after: {
        'pluginId': account.pluginId,
        'version': account.version,
        'stations': '${account.stationCount}',
        'lives': '${account.liveCount}',
        'hikers': '${account.hikerCount}',
        'modules': '${account.moduleCount}',
      },
    );
    // 直播段：本包有直播行、或旧版有而新版删了（覆盖装收尾）才动
    // liveProfiles——纯点播包对直播表零写入（契约测试钉死）。
    if (account.lives.isNotEmpty || (oldAccount?.lives.isNotEmpty ?? false)) {
      _writeLiveEntries(account);
    }
    // 锁定集先同步：fxp 口径是全量替换（只认 fxp 账内 adult），
    // 海阔登记走合并法（保留他家键 + 加自家成人键），顺序反了
    // 海阔成人键会被替换冲掉——故海阔段恒在本行之后。
    await _syncThumbLockedKeys();
    // 海阔段：规则登记进引擎账（HikerStore），由引擎账对账建站；
    // 覆盖装改版把海阔载荷删了的，旧登记一并清掉（installRule
    // 本身会按 pluginId 摘旧行，此处只管「新版无海阔」一路）。
    if (account.hikers.isNotEmpty) {
      for (final h in account.hikers) {
        final ruleFile = File('${dir.path}/hiker/${h.file}');
        await HikerStore.instance.installRule(
          await ruleFile.readAsString(),
          origin: 'fxp',
          pluginId: account.pluginId,
          ruleId: h.ruleId,
        );
      }
    } else if (oldAccount != null && oldAccount.hikers.isNotEmpty) {
      await HikerStore.instance.removeByPluginId(account.pluginId);
    }
    // 模块段：账已落盘，以全量账折算模块运行态（激活/换代）。
    await _syncModuleManager();
    await _syncHikerModuleManager();
    return FxpInstallResult(
      account: account,
      sites: sites,
      lives: account.lives,
      hikers: account.hikers,
      modules: account.modules,
    );
  }

  /// 演员库模块清单落盘前验明：描述可解析且 id 与包头声明一致，
  /// 返回展示名（module.json 的 name）。
  String _validateActressModule(String moduleJsonText, FxpManifest manifest) {
    final descriptor = parseActressModuleDescriptor(moduleJsonText);
    if (descriptor == null) {
      throw const FormatException('模块包的 module.json 清单读不出来');
    }
    if (descriptor.id != manifest.moduleId) {
      throw FormatException(
          '模块清单 id（${descriptor.id}）与包头声明（${manifest.moduleId}）对不上');
    }
    return descriptor.name;
  }

  /// 海阔模块清单落盘前验明：描述可解析、id 对得上、规则表非空、
  /// 每条规则文件真在包内且规则骨架可解析（坏规则整包拒装，与
  /// 海阔载荷段同纪律：不留装完假活的模块），返回展示名。
  String _validateHikerModule(
    String moduleJsonText,
    FxpManifest manifest,
    Map<String, List<int>> files,
  ) {
    final descriptor = parseHikerModuleDescriptor(moduleJsonText);
    if (descriptor == null) {
      throw const FormatException('模块包的 module.json 清单读不出来');
    }
    if (descriptor.id != manifest.moduleId) {
      throw FormatException(
          '模块清单 id（${descriptor.id}）与包头声明（${manifest.moduleId}）对不上');
    }
    if (descriptor.rules.isEmpty) {
      throw const FormatException('海阔模块包没有带任何规则');
    }
    for (final rule in descriptor.rules) {
      final payload = files['$fxpModuleDir/${rule.file}'];
      if (payload == null) {
        throw FormatException('模块包缺少规则文件：${rule.file}');
      }
      try {
        HikerRule.parse(utf8.decode(payload));
      } on StateError catch (e) {
        throw FormatException('模块规则「${rule.file}」不可用：${e.message}');
      }
    }
    return descriptor.name;
  }

  /// 模块管理器同步（装/卸/启动对账三处共用）：把全量账里的
  /// 模块记录折算成 ActressModuleRecord 推给管理器——管理器不
  /// 自建账，账变它就变（卸载后记录消失即注销激活与导航槽）。
  /// 管理器未注册（纯测试环境）或折算失败都不拦装卸主链。
  Future<void> _syncModuleManager() async {
    if (!ActressModuleManager.isRegistered) return;
    try {
      final accounts = await listInstalled();
      final records = <ActressModuleRecord>[];
      for (final a in accounts) {
        if (a.modules.isEmpty) continue;
        final dir = await pluginDir(a.pluginId);
        for (final m in a.modules) {
          records.add(
            ActressModuleRecord(
              pluginId: a.pluginId,
              moduleId: m.moduleId,
              name: m.name,
              version: a.version,
              dirPath: dir.path,
              files: m.files,
            ),
          );
        }
      }
      await ActressModuleManager.instance.applyRecords(records);
    } catch (_) {
      // 模块激活失败不回滚已装好的包：页面侧会按未装降级提示。
    }
  }

  /// 海阔模块管理器同步（与 _syncModuleManager 并行，装/卸/启动
  /// 对账三处共用）：只把 hiker 模块记录折算成 HikerModuleRecord
  /// 推给 HikerModuleManager——两管理器各认各的 moduleId、互不
  /// 串账（演员库记录不经此路，海阔记录不进演员库管理器）。
  Future<void> _syncHikerModuleManager() async {
    if (!HikerModuleManager.isRegistered) return;
    try {
      final accounts = await listInstalled();
      final records = <HikerModuleRecord>[];
      for (final a in accounts) {
        for (final m in a.modules) {
          if (m.moduleId != HikerModuleManager.moduleId) continue;
          final dir = await pluginDir(a.pluginId);
          records.add(
            HikerModuleRecord(
              pluginId: a.pluginId,
              moduleId: m.moduleId,
              name: m.name,
              version: a.version,
              dirPath: dir.path,
              files: m.files,
            ),
          );
        }
      }
      await HikerModuleManager.instance.applyRecords(records);
    } catch (_) {
      // 模块激活失败不回滚已装好的包：页面侧会按未装降级提示。
    }
  }

  // ---------- 直播登记（liveProfiles，与点播站点表两条路） ----------

  /// liveProfiles 原始条目（全键读回）：LiveProfiles.list() 只读四
  /// 字段，插件凭据 pluginId 在原始 Map 里——照市场
  /// liveInstalledVersion 的读法。
  List<Map<String, dynamic>> _rawLiveProfiles() {
    final raw = GStorage.site.get('liveProfiles');
    if (raw is! List) return [];
    return [
      for (final e in raw)
        if (e is Map) Map<String, dynamic>.from(e),
    ];
  }

  void _storeLiveProfiles(List<Map<String, dynamic>> entries) {
    GStorage.site.put('liveProfiles', entries);
    SiteBackup.save(); // site box 直写点进 JSON 快照（市场链同口径）
  }

  /// 以本包账为准重写本包的直播条目：双维度去重（照市场
  /// liveKeepExisting 先例）——同 pluginId 整包替换＋同 url 剔旧
  /// （防源管理整表编辑剥离凭据后重装无限叠加）；只入名单、不写
  /// customLiveUrl 抢当前源（规格单第五节，与市场包的装完即启用
  /// 不同）；被顶替/摘除的地址若正启用且新表里不再有，回落处理
  /// 见 _clearActiveLiveIfGone。
  void _writeLiveEntries(FxpPluginAccount account) {
    final incomingUrls = {for (final l in account.lives) l.url};
    final existing = _rawLiveProfiles();
    final kept = [
      for (final m in existing)
        if (m['pluginId']?.toString() != account.pluginId &&
            !incomingUrls.contains(m['url']?.toString() ?? ''))
          m,
    ];
    final next = [
      ...kept,
      for (final l in account.lives)
        l.toProfileEntry(account.pluginId, account.version),
    ];
    _storeLiveProfiles(next);
    _clearActiveLiveIfGone(next);
  }

  /// 摘除某 pluginId 的全部直播条目（卸载/对账共用段）：表无变化
  /// 不写盘；正启用的条目被摘走时同步清 customLiveUrl。
  void _removeLiveEntriesOf(String pluginId) {
    final existing = _rawLiveProfiles();
    final next = [
      for (final m in existing)
        if (m['pluginId']?.toString() != pluginId) m,
    ];
    if (next.length == existing.length) return;
    _storeLiveProfiles(next);
    _clearActiveLiveIfGone(next);
  }

  /// 当前启用地址已不在表中 → 清 customLiveUrl（回落接口默认）。
  void _clearActiveLiveIfGone(List<Map<String, dynamic>> entries) {
    final active = LiveProfiles.activeUrl;
    if (active.isEmpty) return;
    if (entries.any((m) => m['url']?.toString() == active)) return;
    LiveProfiles.activate('');
  }

  /// 两份条目表逐条对账（对账段「无变化不写盘」的判据）：只比条目
  /// 语义键（四字段＋两家凭据键），顺序敏感——插件条目在对账重建
  /// 后恒居表尾，排一次序后即稳定。
  bool _liveEntriesEqual(
    List<Map<String, dynamic>> a,
    List<Map<String, dynamic>> b,
  ) {
    if (a.length != b.length) return false;
    const keys = [
      'name',
      'url',
      'ua',
      'epg',
      'pluginId',
      'pluginVer',
      'marketId',
      'marketVer',
    ];
    for (var i = 0; i < a.length; i++) {
      for (final k in keys) {
        if ((a[i][k]?.toString() ?? '') != (b[i][k]?.toString() ?? '')) {
          return false;
        }
      }
    }
    return true;
  }

  /// 启动对账的直播段：以落盘账为准重建全部插件直播条目——账内
  /// 条目缺失/漂移按账重写、无账 pluginId 的条目（包目录被外部
  /// 删除）摘除、手填/市场条目（无 pluginId）一律不碰；重建沿安装
  /// 口径按 url 顶替同址非插件条目（防双份同址）。两边都无直播账
  /// 且表中无插件条目时整段跳过、零写盘——点播对账不因此多动
  /// 直播表（契约测试钉死）。
  void _syncLiveProfiles(List<FxpPluginAccount> accounts) {
    final existing = _rawLiveProfiles();
    final hasPluginEntries = existing.any(
      (m) => (m['pluginId']?.toString() ?? '').isNotEmpty,
    );
    final anyAccountLives = accounts.any((a) => a.lives.isNotEmpty);
    if (!hasPluginEntries && !anyAccountLives) return;
    final pluginUrls = {
      for (final a in accounts)
        for (final l in a.lives) l.url,
    };
    final next = <Map<String, dynamic>>[
      for (final m in existing)
        if ((m['pluginId']?.toString() ?? '').isEmpty &&
            !pluginUrls.contains(m['url']?.toString() ?? ''))
          m,
      for (final a in accounts)
        for (final l in a.lives) l.toProfileEntry(a.pluginId, a.version),
    ];
    if (!_liveEntriesEqual(existing, next)) {
      _storeLiveProfiles(next);
    }
    _clearActiveLiveIfGone(next);
  }

  /// 透视锁定集同步：全账里 adult 标记的站 key → SiteThumbService
  /// 锁定集（选站弹层透视卡对这些站不取封面、不露封面）。安装/
  /// 卸载/启动对账后各调一次，以落盘账为准全量重算。
  Future<void> _syncThumbLockedKeys() async {
    final accounts = await listInstalled();
    SiteThumbService.instance.setLockedKeys([
      for (final a in accounts)
        for (final s in a.stations)
          if (s.adult) s.siteKey,
    ]);
  }

  // ---------- 卸载 ----------

  /// 按 pluginId 卸载：摘行、摘键集标记、注销路径登记、摘本包直播
  /// 条目、删落盘目录。未装返回 false（幂等，不抛）。
  Future<bool> uninstall(String pluginId) async {
    final account = await readAccount(pluginId);
    if (account == null) return false;
    if (Get.isRegistered<SiteController>()) {
      final c = SiteController.to;
      await c.suspendPersistDuring(() async {
        for (final k in account.siteKeys) {
          c.removeSite(k);
        }
      });
      c.unmarkPluginSites(account.siteKeys);
    }
    PySourceStore.unregisterExternalLocalPaths(account.siteKeys);
    // jar 规格注销（与 py 路径注销并列、同 key 空间；纯 py 包的
    // key 注销无副作用）。
    JarSourceStore.unregisterJarSpecs(account.siteKeys);
    // 直播段：只摘本 pluginId 的条目（市场侧无此先例，本项目新写；
    // 手填/市场/其它插件条目不动，正启用被摘同步清 customLiveUrl）。
    _removeLiveEntriesOf(pluginId);
    final dir = await pluginDir(pluginId);
    if (await dir.exists()) await dir.delete(recursive: true);
    Audit.log(
      'fxp.uninstall',
      after: {
        'pluginId': pluginId,
        'version': account.version,
        'lives': '${account.liveCount}',
        'hikers': '${account.hikerCount}',
        'modules': '${account.moduleCount}',
      },
    );
    await _syncThumbLockedKeys();
    // 海阔段收尾（恒在锁定集全量替换之后，理由同安装段）：按
    // pluginId 连引擎账与站行一并清（无海阔段时 removeByPluginId
    // 返回 false、无副作用）。
    await HikerStore.instance.removeByPluginId(pluginId);
    // 模块段收尾：包目录已删、账已摘，全量账重推管理器（模块
    // 记录消失 → 注销 py 路径、导航槽随之消失；海阔模块同理摘
    // 其 module 来源规则）。
    await _syncModuleManager();
    await _syncHikerModuleManager();
    return true;
  }

  // ---------- 安装账（跨重启恢复） ----------

  Map<String, dynamic> _accountToJson(FxpPluginAccount a) => {
        'pluginId': a.pluginId,
        'name': a.name,
        'version': a.version,
        'installedAt': a.installedAt,
        'packageSha256': a.packageSha256,
        'stations': [for (final s in a.stations) s.toJson()],
        'lives': [for (final l in a.lives) l.toJson()],
        'hikers': [for (final h in a.hikers) h.toJson()],
        'modules': [for (final m in a.modules) m.toJson()],
      };

  FxpPluginAccount? _accountFromJson(Map<String, dynamic> v) {
    final pluginId = v['pluginId']?.toString() ?? '';
    if (pluginId.isEmpty) return null;
    final stations = <FxpInstalledStation>[];
    final rawStations = v['stations'];
    if (rawStations is List) {
      for (final raw in rawStations) {
        if (raw is Map) {
          final s =
              FxpInstalledStation.fromJson(Map<String, dynamic>.from(raw));
          if (s != null) stations.add(s);
        }
      }
    }
    final lives = <FxpInstalledLive>[];
    final rawLives = v['lives'];
    if (rawLives is List) {
      for (final raw in rawLives) {
        if (raw is Map) {
          final l = FxpInstalledLive.fromJson(Map<String, dynamic>.from(raw));
          if (l != null) lives.add(l);
        }
      }
    }
    final hikers = <FxpInstalledHiker>[];
    final rawHikers = v['hikers'];
    if (rawHikers is List) {
      for (final raw in rawHikers) {
        if (raw is Map) {
          final h = FxpInstalledHiker.fromJson(Map<String, dynamic>.from(raw));
          if (h != null) hikers.add(h);
        }
      }
    }
    final modules = <FxpInstalledModule>[];
    final rawModules = v['modules'];
    if (rawModules is List) {
      for (final raw in rawModules) {
        if (raw is Map) {
          final m =
              FxpInstalledModule.fromJson(Map<String, dynamic>.from(raw));
          if (m != null) modules.add(m);
        }
      }
    }
    return FxpPluginAccount(
      pluginId: pluginId,
      name: v['name']?.toString() ?? pluginId,
      version: v['version']?.toString() ?? '',
      stations: stations,
      lives: lives,
      hikers: hikers,
      modules: modules,
      packageSha256: v['packageSha256']?.toString() ?? '',
      installedAt: v['installedAt']?.toString() ?? '',
    );
  }

  /// 读单个已装包的账（无账返回 null）。
  Future<FxpPluginAccount?> readAccount(String pluginId) async {
    try {
      final dir = await pluginDir(pluginId);
      final file = File('${dir.path}/installed.json');
      if (!await file.exists()) return null;
      final decoded = JsonUtils.parseMap(await file.readAsString());
      if (decoded == null) return null;
      return _accountFromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  /// 已装插件包列表（扫落盘目录重建账，按 pluginId 排序）。
  Future<List<FxpPluginAccount>> listInstalled() async {
    final out = <FxpPluginAccount>[];
    try {
      final root = await _pluginsRoot();
      if (!await root.exists()) return out;
      await for (final entity in root.list()) {
        if (entity is! Directory) continue;
        if (entity.path.endsWith('.staging')) continue;
        final file = File('${entity.path}/installed.json');
        if (!await file.exists()) continue;
        final decoded = JsonUtils.parseMap(await file.readAsString());
        if (decoded == null) continue;
        final account = _accountFromJson(decoded);
        if (account != null) out.add(account);
      }
    } catch (_) {
      // 账目读失败不拦对账：站行快照本身仍是事实来源之一。
    }
    out.sort((a, b) => a.pluginId.compareTo(b.pluginId));
    return out;
  }

  // ---------- 启动对账 ----------

  /// 启动对账（intake 服务 onInit 触发）：以落盘账为准——
  /// ①账内站行缺失/漂移 → 按账重建并补路径登记与键集标记；
  /// ②键集里有、账内没有的 key（包目录被外部删除）→ 摘行摘标记。
  /// 只动 pluginSiteKeys 标记内的行，其它来源的站行一律不碰。
  /// 直播段同口径（见 _syncLiveProfiles）：按账重建插件条目、无账
  /// 条目摘除、手填/市场条目不碰；不依赖 SiteController，先行执行。
  Future<void> syncIntoSites() async {
    final accounts = await listInstalled();
    _syncLiveProfiles(accounts);
    // 模块段对账不依赖 SiteController（模块不建站行），恒执行：
    // 包目录被外部删除 → 账里没了 → 管理器注销激活与导航槽
    // （海阔模块同理：记录消失即摘其 module 来源规则）。
    await _syncModuleManager();
    await _syncHikerModuleManager();
    if (!Get.isRegistered<SiteController>()) return;
    final c = SiteController.to;
    final accountKeys = <String>{};
    final paths = <String, String>{};
    final jarSpecs = <String, JarSiteSpec>{};
    await c.suspendPersistDuring(() async {
      for (final account in accounts) {
        final dir = await pluginDir(account.pluginId);
        for (final s in account.stations) {
          accountKeys.add(s.siteKey);
          if (s.kind == 'jarImport') {
            jarSpecs[s.siteKey] = JarSiteSpec(
              siteId: s.siteKey,
              configId: 'fxp_${account.pluginId}',
              name: s.name,
              className: s.className,
              jarUrl: '${dir.path}/jars/${s.jarFile}',
              jarMd5: s.jarMd5,
              ext: s.ext,
            );
          } else {
            paths[s.siteKey] = '${dir.path}/py/${s.file}';
          }
          final existing = c.byKey(s.siteKey);
          final want = s.toSite();
          if (existing == null ||
              existing.name != want.name ||
              existing.category != want.category ||
              existing.ext != want.ext ||
              existing.sourceType != want.sourceType) {
            c.addSite(want);
          }
        }
      }
      final stale = c.pluginSiteKeys
          .where((k) => !accountKeys.contains(k))
          .toList();
      for (final k in stale) {
        c.removeSite(k);
      }
      if (stale.isNotEmpty) {
        c.unmarkPluginSites(stale);
        PySourceStore.unregisterExternalLocalPaths(stale);
        JarSourceStore.unregisterJarSpecs(stale);
      }
    });
    PySourceStore.registerExternalLocalPaths(paths);
    // jar 规格按全部账一次重登记（jar 行重建站行在上方 toSite
    // 分支已生效，本段补运行时规格）。
    if (jarSpecs.isNotEmpty) {
      JarSourceStore.registerJarSpecs(jarSpecs);
    }
    c.markPluginSites(accountKeys);
    await _syncThumbLockedKeys();
  }
}
