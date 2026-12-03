import 'dart:convert' show utf8;
import 'dart:io';

import 'package:archive/archive.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/fxp_plugin/fxp_package.dart';
import 'package:ds_player/services/hiker_plugin/hiker_rule.dart';
import 'package:ds_player/services/py_plugin/py_file_header.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/site_zone.dart';

/// 站点爬虫智能识别器（用户 2026-12-02 18:52 令「要智能识别站点是什么
/// 爬虫」＋18:53 定版分道纪律）：给一个源文件/包、网址或已装站条目，
/// 自动认出它是什么爬虫——**源种 × 内容区双维**（影视 py / 影视 jar /
/// 影视 JS / 听书 / 小说 / 漫画 / 海阔规则 / legado 这一级），下游写源/
/// 修源按识别结果分道：影视站按影视爬虫写、听书是听书、海阔是海阔。
///
/// 信号分层（强→弱）：
/// ① 内容嗅探——py 的 Spider 类与核心方法、jar/dex 结构、JS 导出面
/// （defineSource=drpy3 / var rule=dr2 / __jsEvalReturn=qjs）、JSON
/// 规则形态（legado 双键 / 海阔骨架 / XBPQ 字段 / idj 清单骨架）；
/// ② 声明互验——FXPK 清单 zone/kind、TVBox type、py @header 的类型与
/// lang、站行 sourceType：声明只作强信号，**与内容不符必报冲突**，
/// 不许声明说什么就是什么；
/// ③ 目标站实探指纹——[SiteSystemProbe] 认站点系统（MacCMS JSON/XML
/// 接口形态），给写源/修源选路。
///
/// 纪律：低置信不许装确定——认不出给 unknown 并列出已排除项；海阔
/// 规则是**独立源种**，不许归进 JS 或 py（其 find_rule 里含 JS 片段
/// 只是规则内容，容器形态是海阔 JSON）。
///
/// 本文件只做识别，不落账不改站行；接线（intake 判区优先级、AI 工具、
/// 识别结果落账）在调用方。

/// 源种（引擎/规则形态维）。
enum SpiderEngineKind {
  py('py', 'py 蜘蛛'),
  jar('jar', 'jar 蜘蛛'),
  drpy3('drpy3', 'drpy3(JS)'),
  dr2('dr2', 'drpy2(JS)'),
  qjs('qjs', 'QuickJS 蜘蛛'),
  hiker('hiker', '海阔规则'),
  legado('legado', 'legado 书源'),
  xbpq('xbpq', 'XBPQ 规则'),
  idj('idj', 'idj 插件'),
  cms('cms', 'CMS 采集接口'),
  web('web', 'Web 源'),
  t4('t4', 'T4/HTTP 源'),
  config('config', 'TVBox 配置（多站）'),
  unknown('unknown', '未识别');

  const SpiderEngineKind(this.key, this.label);

  /// 稳定键（落账/工具输出用，不随文案变）
  final String key;

  /// 中文名
  final String label;
}

/// 配置档 kind 归一值（官方 ds.profiles 的 kind 字段口径，档案§1.1）：
/// 刷新拉到配置后按配置形态归一落 SourceProfile.kind，桥面 list 据此
/// 回 catpaw 布尔。空串 = 未归一（旧账/纯手动档/形态不明，不装确定）。
abstract final class ProfileKind {
  static const String catpaw = 'catpaw';
  static const String tvbox = 'tvbox';
  static const String unknown = '';
}

/// 内容区 token → SiteZone（drama 折回影视、live 独立不折）。
SiteZone? siteZoneOfToken(String? token) => switch (token) {
  'video' || 'drama' => SiteZone.video,
  'novel' => SiteZone.novel,
  'audio' => SiteZone.audio,
  'comic' => SiteZone.comic,
  _ => null,
};

/// category 字面（影视/小说/听书/漫画/音乐/图片/短剧）→ 内容区 token。
String? zoneTokenOfCategory(String category) => switch (category.trim()) {
  '影视' || '短剧' || '动漫' => 'video',
  '小说' => 'novel',
  '听书' || '音乐' || '听' => 'audio',
  '漫画' || '图片' => 'comic',
  _ => null,
};

/// 识别结果（双维 + 置信 + 证据/冲突/排除三清单）。
class SourceKindDetection {
  const SourceKindDetection({
    required this.engine,
    this.zone,
    this.siteSystem,
    required this.confidence,
    this.evidence = const [],
    this.conflicts = const [],
    this.excluded = const [],
  });

  /// 源种
  final SpiderEngineKind engine;

  /// 内容区 token：video/drama/novel/audio/comic/live；null = 未判出
  final String? zone;

  /// 站点系统（如 MacCMS）；null = 未实探或未认出
  final String? siteSystem;

  /// 置信度 0..1（<0.6 视为低置信，下游不许当定论）
  final double confidence;

  /// 证据清单（中文，人话说明每条信号是什么）
  final List<String> evidence;

  /// 声明与内容冲突（非空 = 必须人工/下游裁决，不许静默取一）
  final List<String> conflicts;

  /// 已排除项（未识别时说明排除了什么、为什么）
  final List<String> excluded;

  bool get isKnown => engine != SpiderEngineKind.unknown;

  /// 低置信（认出形态但证据不足，下游只能当线索）
  bool get isLowConfidence => confidence < 0.6;

  /// 双维标签（如「影视·py 蜘蛛」「小说·legado 书源」「海阔规则」）。
  /// 海阔/legado/xbpq/idj 本身即分道单位，标签不再拼区前缀。
  String get label {
    final zoneLabel = switch (zone) {
      'video' => '影视',
      'drama' => '短剧',
      'novel' => '小说',
      'audio' => '听书',
      'comic' => '漫画',
      'live' => '直播',
      _ => '',
    };
    return switch (engine) {
      SpiderEngineKind.hiker => '海阔规则',
      SpiderEngineKind.legado =>
        zoneLabel.isEmpty ? 'legado 书源' : '$zoneLabel·legado 书源',
      SpiderEngineKind.xbpq => 'XBPQ 规则',
      SpiderEngineKind.idj => 'idj 插件',
      SpiderEngineKind.config => 'TVBox 配置（多站）',
      SpiderEngineKind.unknown => '未识别',
      _ => zoneLabel.isEmpty ? engine.label : '$zoneLabel·${engine.label}',
    };
  }

  Map<String, dynamic> toJson() => {
    'engine': engine.key,
    'engineLabel': engine.label,
    'zone': zone,
    if (siteSystem != null) 'siteSystem': siteSystem,
    'confidence': double.parse(confidence.toStringAsFixed(2)),
    'label': label,
    'evidence': evidence,
    'conflicts': conflicts,
    'excluded': excluded,
  };

  SourceKindDetection copyWith({
    String? siteSystem,
    double? confidence,
    List<String>? evidence,
  }) => SourceKindDetection(
    engine: engine,
    zone: zone,
    siteSystem: siteSystem ?? this.siteSystem,
    confidence: confidence ?? this.confidence,
    evidence: evidence ?? this.evidence,
    conflicts: conflicts,
    excluded: excluded,
  );
}

abstract final class SourceKindDetector {
  /// py 蜘蛛核心方法（BaseSpider 十四法中的识别子集）。
  static const _pyCoreMethods = [
    'init',
    'homeContent',
    'homeVideoContent',
    'categoryContent',
    'detailContent',
    'searchContent',
    'playerContent',
    'localProxy',
    'isVideoFormat',
    'manualVideoCheck',
  ];

  /// XBPQ 声明式规则的标志字段（字段表口径：分类url 为锚，其余为佐证）。
  static const _xbpqAnchorKey = '分类url';
  static const _xbpqSupportKeys = [
    '分类',
    '分类值',
    '二级',
    '二级url',
    '搜索url',
    '搜索',
    '筛选',
    '详情',
    '播放列表',
  ];

  // ============ 入口一：字节（文件/包） ============

  /// 按字节识别：FXPK 包走清单+载荷互验、ZIP 走 jar 结构、其余解码
  /// 文本走 [detectFromText]。[declaredZone]/[declaredEngine] 是外部
  /// 已知声明（如文件名/调用方上下文），只参与互验、不作判据本身。
  static SourceKindDetection detectFromBytes({
    String name = '',
    required List<int> bytes,
    String? declaredZone,
    SpiderEngineKind? declaredEngine,
  }) {
    if (bytes.isEmpty) {
      return const SourceKindDetection(
        engine: SpiderEngineKind.unknown,
        confidence: 0,
        evidence: ['内容为空'],
        excluded: ['全部源种：无内容可嗅探'],
      );
    }
    // FXPK 魔数 → 包级识别（清单声明 × 载荷内容互验）
    if (bytes.length >= 4 &&
        bytes[0] == fxpMagic[0] &&
        bytes[1] == fxpMagic[1] &&
        bytes[2] == fxpMagic[2] &&
        bytes[3] == fxpMagic[3]) {
      return _detectFxpPackage(bytes);
    }
    // ZIP 魔数 → jar（dex/class 结构）或其它压缩包
    if (bytes.length >= 4 &&
        bytes[0] == 0x50 && // 'P'
        bytes[1] == 0x4B && // 'K'
        bytes[2] == 0x03 &&
        bytes[3] == 0x04) {
      return _detectZip(bytes, name);
    }
    final text = utf8.decode(
      bytes.length > 512 * 1024 ? bytes.sublist(0, 512 * 1024) : bytes,
      allowMalformed: true,
    );
    return detectFromText(
      text,
      name: name,
      declaredZone: declaredZone,
      declaredEngine: declaredEngine,
    );
  }

  /// FXPK 包内逐站识别（一包多站时给全量；包级摘要走
  /// [detectFromBytes]）。
  static List<SourceKindDetection> detectFxpStations(List<int> bytes) {
    try {
      final parsed = parseFxpPackage(bytes);
      return _fxpStationDetections(parsed.manifest, parsed.files);
    } catch (e) {
      return [
        SourceKindDetection(
          engine: SpiderEngineKind.unknown,
          confidence: 0,
          evidence: ['FXPK 魔数命中但包解析失败：$e'],
          excluded: ['包内站行：清单不可读'],
        ),
      ];
    }
  }

  static SourceKindDetection _detectFxpPackage(List<int> bytes) {
    try {
      final parsed = parseFxpPackage(bytes);
      final stations = _fxpStationDetections(parsed.manifest, parsed.files);
      final manifest = parsed.manifest;
      if (manifest.hikerFile.isNotEmpty && stations.isEmpty) {
        return const SourceKindDetection(
          engine: SpiderEngineKind.hiker,
          confidence: 0.95,
          evidence: ['FXPK 包：清单登记海阔规则载荷（非站行包）'],
        );
      }
      if (stations.isEmpty) {
        return const SourceKindDetection(
          engine: SpiderEngineKind.unknown,
          confidence: 0.2,
          evidence: ['FXPK 包：清单无站行、无海阔载荷'],
          excluded: ['py/jar 站行：清单 stations 为空'],
        );
      }
      final first = stations.first;
      final conflicts = [for (final s in stations) ...s.conflicts];
      return SourceKindDetection(
        engine: first.engine,
        zone: first.zone,
        confidence: stations.length == 1
            ? first.confidence
            : (first.confidence - 0.05).clamp(0.0, 1.0),
        evidence: [
          'FXPK 站点包：清单 ${stations.length} 站'
              '（${stations.map((s) => s.label).join('、')}）',
          ...first.evidence,
        ],
        conflicts: conflicts,
        excluded: first.excluded,
      );
    } catch (e) {
      return SourceKindDetection(
        engine: SpiderEngineKind.unknown,
        confidence: 0.1,
        evidence: ['FXPK 魔数命中但包解析失败：$e'],
        excluded: ['包内站行：清单不可读'],
      );
    }
  }

  /// 逐站：清单声明（kind/zone）为强信号，载荷内容嗅探互验——
  /// py 载荷必须嗅出 py 蜘蛛形态、声明区与内容区信号不符必报冲突。
  static List<SourceKindDetection> _fxpStationDetections(
    FxpManifest manifest,
    Map<String, List<int>> files,
  ) {
    final out = <SourceKindDetection>[];
    for (final row in manifest.stations) {
      final declaredZone = row.zone;
      if (row.kind == 'liveM3u' || row.kind == 'livePlatform') {
        out.add(
          SourceKindDetection(
            engine: SpiderEngineKind.t4,
            zone: 'live',
            confidence: 0.9,
            evidence: ['清单声明直播行（kind=${row.kind}），只认地址形态'],
          ),
        );
        continue;
      }
      if (row.kind == 'jarImport') {
        // jar 载荷互验：zip 内应有 dex
        var jarOk = false;
        final jarBytes = files['$fxpJarDir/${row.jarFile}'];
        if (jarBytes != null) {
          jarOk = _zipHasDex(jarBytes);
        }
        out.add(
          SourceKindDetection(
            engine: SpiderEngineKind.jar,
            zone: declaredZone,
            confidence: jarOk ? 0.95 : 0.75,
            evidence: [
              '清单声明 jar 站（className=${row.className}）',
              if (jarOk)
                '载荷互验：jar 内含 dex 结构'
              else
                '载荷互验：未验出 dex（缺载荷或非 dex jar）',
            ],
          ),
        );
        continue;
      }
      // pyImport（及其余点播行）：载荷内容嗅探互验
      final pyBytes = files['$fxpPyDir/${row.file}'];
      if (pyBytes == null) {
        out.add(
          SourceKindDetection(
            engine: SpiderEngineKind.py,
            zone: declaredZone,
            confidence: 0.6,
            evidence: ['清单声明 py 站（kind=${row.kind}），载荷缺失未互验'],
          ),
        );
        continue;
      }
      final content = detectFromText(
        utf8.decode(pyBytes, allowMalformed: true),
        name: row.file,
      );
      final conflicts = <String>[...content.conflicts];
      if (content.engine != SpiderEngineKind.py) {
        conflicts.add('清单声明 py 站，但载荷内容嗅探为「${content.engine.label}」');
      }
      final contentZone = content.zone;
      if (contentZone != null &&
          declaredZone.isNotEmpty &&
          contentZone != declaredZone &&
          !(contentZone == 'video' && declaredZone == 'drama')) {
        conflicts.add('清单声明分区 $declaredZone，但载荷内容信号为 $contentZone 区');
      }
      out.add(
        SourceKindDetection(
          engine: content.engine,
          zone: declaredZone.isNotEmpty ? declaredZone : contentZone,
          confidence: conflicts.isEmpty ? 0.95 : 0.65,
          evidence: ['清单声明 py 站（zone=$declaredZone）', ...content.evidence],
          conflicts: conflicts,
          excluded: content.excluded,
        ),
      );
    }
    if (manifest.hikerFile.isNotEmpty) {
      out.add(
        const SourceKindDetection(
          engine: SpiderEngineKind.hiker,
          confidence: 0.95,
          evidence: ['清单登记海阔规则载荷'],
        ),
      );
    }
    return out;
  }

  static bool _zipHasDex(List<int> bytes) {
    try {
      final archive = ZipDecoder().decodeBytes(bytes);
      return archive.files.any(
        (f) => f.name == 'classes.dex' || f.name.endsWith('.dex'),
      );
    } catch (_) {
      return false;
    }
  }

  static SourceKindDetection _detectZip(List<int> bytes, String name) {
    try {
      final archive = ZipDecoder().decodeBytes(bytes);
      final names = archive.files.map((f) => f.name).toList();
      final hasDex = names.any((n) => n == 'classes.dex' || n.endsWith('.dex'));
      final hasClass = names.any((n) => n.endsWith('.class'));
      if (hasDex || hasClass) {
        return SourceKindDetection(
          engine: SpiderEngineKind.jar,
          confidence: hasDex ? 0.95 : 0.85,
          evidence: [
            'ZIP 结构：含 ${hasDex ? 'classes.dex（安卓 jar 蜘蛛）' : '.class 条目（Java jar）'}',
          ],
          excluded: const ['py/JS/规则形态：二进制包非文本源'],
        );
      }
      return SourceKindDetection(
        engine: SpiderEngineKind.unknown,
        confidence: 0.15,
        evidence: ['ZIP 压缩包：无 dex/class 条目（条目 ${names.length} 个）'],
        excluded: const ['jar：无 dex/class', '单文件源：压缩包需解包逐个识别'],
      );
    } catch (e) {
      return SourceKindDetection(
        engine: SpiderEngineKind.unknown,
        confidence: 0.1,
        evidence: ['ZIP 魔数命中但解包失败：$e'],
        excluded: const ['jar：结构不可读'],
      );
    }
  }

  // ============ 入口二：文本（源代码/规则 JSON） ============

  /// 文本形态识别（纯函数）：JSON 规则形态 → py 蜘蛛 → JS 三族 →
  /// HTML，互斥顺序与 intake 嗅探同口径（海阔/legado 先于一切 JS 判，
  /// 防规则内 JS 片段误判源种）。
  static SourceKindDetection detectFromText(
    String text, {
    String name = '',
    String? declaredZone,
    SpiderEngineKind? declaredEngine,
  }) {
    final trimmed = text.trimLeft();
    if (trimmed.isEmpty) {
      return const SourceKindDetection(
        engine: SpiderEngineKind.unknown,
        confidence: 0,
        evidence: ['内容为空'],
        excluded: ['全部源种：无内容可嗅探'],
      );
    }
    SourceKindDetection result;
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      result =
          _detectJsonForm(trimmed) ??
          const SourceKindDetection(
            engine: SpiderEngineKind.unknown,
            confidence: 0.1,
            evidence: ['JSON 形态但未命中任何规则骨架'],
            excluded: [
              'legado：无 bookSourceName/bookSourceUrl 双键',
              '海阔：无 title+find_rule 骨架',
              'XBPQ：无「分类url」锚字段',
              'idj：无 manifest/files 骨架',
              'TVBox 配置：无 sites 数组',
            ],
          );
    } else if (trimmed.startsWith('<!DOCTYPE') ||
        trimmed.toLowerCase().startsWith('<html')) {
      result = const SourceKindDetection(
        engine: SpiderEngineKind.web,
        confidence: 0.85,
        evidence: ['内容为 HTML 文档（Web 源形态）'],
      );
    } else {
      result = _detectScriptForm(text);
    }
    // 声明互验：调用方给了声明且与内容结论相左 → 记冲突（不改结论）
    final conflicts = <String>[...result.conflicts];
    if (declaredEngine != null &&
        result.isKnown &&
        declaredEngine != result.engine) {
      conflicts.add(
        '外部声明源种为「${declaredEngine.label}」，内容嗅探为「${result.engine.label}」',
      );
    }
    if (declaredZone != null &&
        result.zone != null &&
        declaredZone != result.zone &&
        !(result.zone == 'video' && declaredZone == 'drama')) {
      conflicts.add('外部声明分区 $declaredZone，内容信号为 ${result.zone} 区');
    }
    if (conflicts.length == result.conflicts.length) return result;
    return SourceKindDetection(
      engine: result.engine,
      zone: result.zone,
      siteSystem: result.siteSystem,
      confidence: (result.confidence - 0.2).clamp(0.0, 1.0),
      evidence: result.evidence,
      conflicts: conflicts,
      excluded: result.excluded,
    );
  }

  /// JSON 规则形态（互斥顺序：legado → 海阔 → idj → XBPQ → 配置）。
  static SourceKindDetection? _detectJsonForm(String text) {
    final decoded = JsonUtils.parse(text);
    // 解析失败时退文本键嗅探（legado 双键是强特征，容忍坏 JSON 降档认）
    if (decoded == null) {
      if (text.contains('"bookSourceName"') &&
          text.contains('"bookSourceUrl"')) {
        return const SourceKindDetection(
          engine: SpiderEngineKind.legado,
          zone: 'novel',
          confidence: 0.75,
          evidence: ['文本含 legado 书源双键（JSON 解析失败，降档认定）'],
        );
      }
      return null;
    }
    if (decoded is List) {
      final first = decoded.isEmpty ? null : decoded.first;
      if (first is Map &&
          first.containsKey('bookSourceName') &&
          first.containsKey('bookSourceUrl')) {
        return _legadoDetection(first);
      }
      return null;
    }
    if (decoded is! Map) return null;
    final map = Map<String, dynamic>.from(decoded);
    // legado（单对象形态）
    if (map.containsKey('bookSourceName') && map.containsKey('bookSourceUrl')) {
      return _legadoDetection(map);
    }
    // 海阔（独立源种：骨架判定复用引擎侧 isHikerRuleMap 单点口径）
    if (isHikerRuleMap(map)) {
      final zone = _zoneFromKeywords(
        '${map['title'] ?? ''} ${map['group'] ?? ''} ${map['type'] ?? ''}',
      );
      return SourceKindDetection(
        engine: SpiderEngineKind.hiker,
        zone: zone,
        confidence: 0.95,
        evidence: const ['海阔规则骨架：title + find_rule/searchFind 命中'],
        excluded: const ['JS 源种：规则内 JS 片段是规则内容，不是源种'],
      );
    }
    // idj 插件包骨架
    if (map.containsKey('manifest') && map.containsKey('files')) {
      return const SourceKindDetection(
        engine: SpiderEngineKind.idj,
        confidence: 0.9,
        evidence: ['idj 插件骨架：manifest + files 双键'],
      );
    }
    // XBPQ 声明式规则
    if (map.containsKey(_xbpqAnchorKey)) {
      final supports = _xbpqSupportKeys.where(map.containsKey).length;
      if (supports >= 1) {
        return SourceKindDetection(
          engine: SpiderEngineKind.xbpq,
          zone: 'video',
          confidence: supports >= 3 ? 0.95 : 0.85,
          evidence: ['XBPQ 字段：命中「$_xbpqAnchorKey」锚 + $supports 个佐证字段'],
          excluded: const [
            '壳内 XBPQ 原生引擎已就位（清单 J6）：标准构造直接执行；'
                '带「页面解密」扩展的规则为壳子私有构造，标准引擎不覆盖',
          ],
        );
      }
    }
    // TVBox 配置（多站）
    if (map['sites'] is List) {
      return SourceKindDetection(
        engine: SpiderEngineKind.config,
        confidence: 0.95,
        evidence: [
          'TVBox 配置形态：顶层 sites 数组（${(map['sites'] as List).length} 站）',
        ],
      );
    }
    return null;
  }

  static SourceKindDetection _legadoDetection(Map<dynamic, dynamic> map) {
    final typeRaw = map['bookSourceType'];
    final type = typeRaw is num ? typeRaw.toInt() : 0;
    final zone = switch (type) {
      1 => 'audio',
      2 => 'comic',
      _ => 'novel',
    };
    return SourceKindDetection(
      engine: SpiderEngineKind.legado,
      zone: zone,
      confidence: 0.97,
      evidence: [
        'legado 书源双键：bookSourceName + bookSourceUrl',
        'bookSourceType=$type → ${zone == 'audio'
            ? '听书'
            : zone == 'comic'
            ? '漫画'
            : '小说'}区（legadoCategoryFor 同口径）',
      ],
    );
  }

  /// 脚本形态：py 蜘蛛 → JS 三族（drpy3/dr2/qjs）。
  static SourceKindDetection _detectScriptForm(String text) {
    // ---- py 蜘蛛 ----
    final methodHits = _pyCoreMethods
        .where((m) => RegExp('def\\s+$m\\s*\\(').hasMatch(text))
        .length;
    final hasSpiderClass = text.contains('class Spider');
    final hasBaseImport =
        text.contains('base.spider') || text.contains('BaseSpider');
    if ((hasSpiderClass && methodHits >= 2) || methodHits >= 5) {
      return SourceKindDetection(
        engine: SpiderEngineKind.py,
        zone: _pyZoneOf(text),
        confidence: hasSpiderClass && hasBaseImport ? 0.97 : 0.9,
        evidence: [
          'py 蜘蛛形态：${hasSpiderClass ? 'Spider 类' : '无类名'}'
              '${hasBaseImport ? ' + BaseSpider 继承' : ''}'
              ' + $methodHits 个核心方法',
          ..._pyZoneEvidence(text),
        ],
      );
    }
    // ---- JS 三族 ----
    final headerLang = _jsHeaderLang(text);
    final hasDefineSource = text.contains('defineSource(');
    final hasVarRule =
        text.contains('var rule =') || text.contains('var rule=');
    final hasEvalReturn = text.contains('__jsEvalReturn');
    if (hasDefineSource && !hasVarRule && headerLang != 'dr2') {
      return const SourceKindDetection(
        engine: SpiderEngineKind.drpy3,
        zone: 'video',
        confidence: 0.95,
        evidence: ['drpy3 独有特征：defineSource( 定义源'],
      );
    }
    if (headerLang == 'dr2' || hasVarRule) {
      return SourceKindDetection(
        engine: SpiderEngineKind.dr2,
        zone: 'video',
        confidence: headerLang == 'dr2' ? 0.95 : 0.88,
        evidence: [
          if (headerLang == 'dr2') '@header 声明 lang=dr2',
          if (hasVarRule) 'drpy2 形态：var rule = {...} 声明式规则对象',
        ],
        excluded: const ['drpy3：无 defineSource( 或被 dr2 特征排除'],
      );
    }
    if (hasEvalReturn) {
      return const SourceKindDetection(
        engine: SpiderEngineKind.qjs,
        zone: 'video',
        confidence: 0.95,
        evidence: ['QuickJS/CatVod 蜘蛛特征：export __jsEvalReturn'],
      );
    }
    if (headerLang == 'dr3') {
      return const SourceKindDetection(
        engine: SpiderEngineKind.drpy3,
        zone: 'video',
        confidence: 0.8,
        evidence: ['@header 声明 lang=dr3（无 defineSource，降档认定）'],
      );
    }
    final excluded = <String>[
      if (methodHits > 0 || hasSpiderClass)
        'py：仅 $methodHits 个核心方法/类标记不全，不成蜘蛛形态',
      'drpy3：无 defineSource(',
      'drpy2：无 var rule 声明与 lang=dr2',
      'qjs：无 __jsEvalReturn 导出',
    ];
    return SourceKindDetection(
      engine: SpiderEngineKind.unknown,
      confidence: 0.1,
      evidence: const ['脚本文本未命中任何蜘蛛导出面特征'],
      excluded: excluded,
    );
  }

  /// py 内容区静态信号（强→弱）：@header 类型声明 > 协议头字面量
  /// （novel:// / pics:// 与探活判区同口径）> 听书关键词。无信号 = null。
  static String? _pyZoneOf(String text) {
    final header = PyFileHeader.parse(text);
    final byHeader = header == null
        ? null
        : zoneTokenOfCategory(header.category);
    if (byHeader != null) return byHeader;
    if (text.contains('novel://')) return 'novel';
    if (text.contains('pics://')) return 'comic';
    if (_audioHint.hasMatch(text)) return 'audio';
    return null;
  }

  static List<String> _pyZoneEvidence(String text) {
    final header = PyFileHeader.parse(text);
    return [
      if (header != null && header.category.isNotEmpty)
        '分区信号：@header 声明类型「${header.category}」',
      if (text.contains('novel://')) '分区信号：代码含 novel:// 协议头字面量',
      if (text.contains('pics://')) '分区信号：代码含 pics:// 协议头字面量',
    ];
  }

  static final _audioHint = RegExp(r'有声小说|有声书|听书|评书|广播剧');

  /// 名称/分组关键词 → 内容区（海阔规则等弱信号场景）。
  static String? _zoneFromKeywords(String text) {
    if (text.contains('小说')) return 'novel';
    if (text.contains('听书') || text.contains('有声')) return 'audio';
    if (text.contains('漫画')) return 'comic';
    return null;
  }

  /// JS @header 的 lang 声明（dr2/dr3/hipy）。
  static String? _jsHeaderLang(String text) {
    final head = text.length > 4096 ? text.substring(0, 4096) : text;
    final m = RegExp(r"""lang\s*:\s*['"](dr2|dr3|hipy)['"]""").firstMatch(head);
    return m?.group(1);
  }

  // ============ 入口三：已装站条目 ============

  /// 已装站条目识别：站行 sourceType 是壳内登记声明（强信号），
  /// 给了源文件内容时再互验（声明与内容不符报冲突——如站行写 qjs
  /// 但内容是 defineSource 的 drpy3）。
  static SourceKindDetection detectForSite(T4Site site, {String? fileContent}) {
    final declared = switch (site.sourceType) {
      'py-online' || 'py-local' => SpiderEngineKind.py,
      'jar-local' => SpiderEngineKind.jar,
      'drpy3-online' || 'drpy3-local' => SpiderEngineKind.drpy3,
      'qjs-online' || 'qjs-local' => SpiderEngineKind.qjs,
      'hiker' => SpiderEngineKind.hiker,
      'legado' => SpiderEngineKind.legado,
      'idj' => SpiderEngineKind.idj,
      'cms0' || 'cms1' => SpiderEngineKind.cms,
      'web' => SpiderEngineKind.web,
      't4' => SpiderEngineKind.t4,
      _ => SpiderEngineKind.unknown,
    };
    final zoneToken =
        zoneTokenOfCategory(site.category) ??
        (site.category.trim() == '短剧' ? 'drama' : null);
    final evidence = <String>[
      '站行登记：sourceType=${site.sourceType}',
      if (site.category.isNotEmpty) '站行登记：category「${site.category}」',
    ];
    if (fileContent == null || fileContent.isEmpty) {
      return SourceKindDetection(
        engine: declared,
        zone: zoneToken,
        siteSystem: declared == SpiderEngineKind.cms ? 'MacCMS' : null,
        confidence: declared == SpiderEngineKind.unknown ? 0.1 : 0.8,
        evidence: evidence,
        excluded: declared == SpiderEngineKind.unknown
            ? ['源种：sourceType「${site.sourceType}」不在已知词表']
            : const [],
      );
    }
    final content = detectFromText(fileContent, name: site.name);
    final conflicts = <String>[...content.conflicts];
    if (content.isKnown &&
        declared != SpiderEngineKind.unknown &&
        content.engine != declared) {
      conflicts.add(
        '站行登记为「${declared.label}」，源文件内容嗅探为「${content.engine.label}」',
      );
    }
    return SourceKindDetection(
      engine: content.isKnown ? content.engine : declared,
      zone: content.zone ?? zoneToken,
      siteSystem: declared == SpiderEngineKind.cms ? 'MacCMS' : null,
      confidence: conflicts.isEmpty ? 0.95 : 0.6,
      evidence: [...evidence, ...content.evidence],
      conflicts: conflicts,
      excluded: content.excluded,
    );
  }

  // ============ 入口四：配置档 kind 归一（profile） ============

  /// 配置档 kind 归一（纯函数）：官方口径「URL 后缀推断已在刷新时归一
  /// 成 kind」（档案§1.1）——判据与本识别器内容优先纪律同源，不另立
  /// 第二套：① 配置形态（内容，强信号）：CatPaw 分节形态（顶层无
  /// sites 数组、分节对象内含 sites 数组，CatPawOpen /config 协议
  /// 形态）→ catpaw；平铺形态看顶层 spider 的 URL 后缀——`.js`
  /// （CatVod/CatPaw 的 node 蜘蛛）→ catpaw、`.jar` → tvbox；
  /// ② 配置 URL 后缀（弱信号，仅形态信号缺位时定）：路径以 `/config`
  /// 结尾（CatPawOpen 服务的配置端点）→ catpaw。
  /// 形态与后缀都无信号 → [ProfileKind.unknown]，不装确定。
  static String profileKindOfConfig(
    Map<String, dynamic> config, {
    String url = '',
  }) {
    final byUrl = _catpawUrlSuffix(url) ? ProfileKind.catpaw : null;
    if (config['sites'] is List) {
      // 平铺形态：spider URL 后缀是官方命名的推断信号（内容压声明：
      // spider 明确 js/jar 时 URL 后缀不覆写）
      final suffix = _spiderSuffixOf(config['spider']?.toString() ?? '');
      if (suffix == 'js') return ProfileKind.catpaw;
      if (suffix == 'jar') return ProfileKind.tvbox;
      return byUrl ?? ProfileKind.tvbox;
    }
    // 分节形态：任一顶层分节对象内含 sites 数组（video/read 等分节
    // 各带 sites）
    for (final v in config.values) {
      if (v is Map && v['sites'] is List) return ProfileKind.catpaw;
    }
    return byUrl ?? ProfileKind.unknown;
  }

  /// spider 字段 → 文件后缀（js/jar）：TVBox spider 常带 `;md5;<hex>`
  /// 尾巴，先剥尾与 query 再取后缀；无后缀返回空串。
  static String _spiderSuffixOf(String spider) {
    var s = spider.trim();
    if (s.isEmpty) return '';
    final semi = s.indexOf(';');
    if (semi >= 0) s = s.substring(0, semi).trim();
    final q = s.indexOf('?');
    if (q >= 0) s = s.substring(0, q);
    final dot = s.lastIndexOf('.');
    if (dot < 0) return '';
    return s.substring(dot + 1).toLowerCase();
  }

  /// 配置 URL 是否带 CatPawOpen 配置端点后缀（路径以 /config 结尾，
  /// 忽略 query 与尾斜杠、大小写不敏感）。
  static bool _catpawUrlSuffix(String url) {
    var u = url.trim();
    if (u.isEmpty) return false;
    final q = u.indexOf('?');
    if (q >= 0) u = u.substring(0, q);
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    return u.toLowerCase().endsWith('/config');
  }
}

/// 站点系统实探结果（MacCMS 等接口形态指纹）。
class SiteSystemResult {
  const SiteSystemResult({
    this.system,
    this.format,
    required this.confidence,
    this.evidence = const [],
  });

  /// 站点系统名（如 MacCMS）；null = 未认出
  final String? system;

  /// 接口形态：json / xml / html
  final String? format;

  final double confidence;
  final List<String> evidence;

  Map<String, dynamic> toJson() => {
    if (system != null) 'system': system,
    if (format != null) 'format': format,
    'confidence': double.parse(confidence.toStringAsFixed(2)),
    'evidence': evidence,
  };
}

/// 实探取回器（测试注入假取回；生产走默认 HTTP 实现）。
typedef SiteSystemFetcher = Future<({int status, String body})?> Function(
  Uri uri,
);

abstract final class SiteSystemProbe {
  /// 默认取回：HttpClient 直连、10 秒超时、只取前 256KB 文本。
  /// 壳内 HTTP 层固定 IO 口径，与此同源。
  static Future<({int status, String body})?> defaultFetch(Uri uri) async {
    final client = HttpClient();
    try {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 10));
      req.headers.set('User-Agent', 'Mozilla/5.0 (Linux; Android 13)');
      final resp = await req.close().timeout(const Duration(seconds: 10));
      final bytes = <int>[];
      await for (final chunk in resp) {
        bytes.addAll(chunk);
        if (bytes.length > 256 * 1024) break;
      }
      return (
        status: resp.statusCode,
        body: utf8.decode(bytes, allowMalformed: true),
      );
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// 探一个站点基址的系统指纹：MacCMS JSON 接口（/api.php/provide/vod
  /// at/json 形态：顶层 code+class+list）与 XML 接口（rss/list/video
  /// 骨架）两路，命中即定；都不中回未认出（附已探路径证据）。
  static Future<SiteSystemResult> probe(
    String baseUrl, {
    SiteSystemFetcher? fetcher,
  }) async {
    final fetch = fetcher ?? defaultFetch;
    final base = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (base.isEmpty || !base.startsWith('http')) {
      return const SiteSystemResult(
        confidence: 0,
        evidence: ['基址为空或非 http 地址，未实探'],
      );
    }
    final tried = <String>[];
    // 基址已是接口地址时直接用，否则拼 provide 路径
    final candidates = base.contains('/api.php')
        ? [base]
        : ['$base/api.php/provide/vod/at/json', '$base/api.php/provide/vod/'];
    for (final u in candidates) {
      tried.add(u);
      final r = await fetch(Uri.parse(u));
      if (r == null || r.status != 200) continue;
      final hit = _maccmsJsonOf(r.body) ?? _maccmsXmlOf(r.body);
      if (hit != null) return hit;
    }
    return SiteSystemResult(
      confidence: 0.1,
      evidence: ['已实探 ${tried.length} 条 MacCMS 接口路径，未命中其形态'],
    );
  }

  /// MacCMS JSON 形态：顶层含 list 数组 + class 数组（或 total/pagecount
  /// 计数键），是苹果 CMS 采集接口的定式回包。
  static SiteSystemResult? _maccmsJsonOf(String body) {
    final decoded = JsonUtils.parse(body.trim());
    if (decoded is! Map) return null;
    final hasList = decoded['list'] is List;
    final hasClass = decoded['class'] is List;
    final hasCounts =
        decoded.containsKey('total') || decoded.containsKey('pagecount');
    if (hasList && (hasClass || hasCounts)) {
      return const SiteSystemResult(
        system: 'MacCMS',
        format: 'json',
        confidence: 0.95,
        evidence: ['实探回包：JSON 顶层 list+class 骨架（MacCMS 采集接口）'],
      );
    }
    return null;
  }

  /// MacCMS XML 形态：rss 根 + list/video 骨架。
  static SiteSystemResult? _maccmsXmlOf(String body) {
    final head = body.trimLeft();
    if (head.startsWith('<?xml') &&
        head.contains('<rss') &&
        (head.contains('<list') || head.contains('<video'))) {
      return const SiteSystemResult(
        system: 'MacCMS',
        format: 'xml',
        confidence: 0.95,
        evidence: ['实探回包：XML rss/list 骨架（MacCMS 采集接口）'],
      );
    }
    return null;
  }

  /// 把实探结果并入一份识别结论（系统名 + 证据 + 置信微调）。
  static SourceKindDetection mergeSystem(
    SourceKindDetection detection,
    SiteSystemResult probe,
  ) {
    if (probe.system == null) return detection;
    return detection.copyWith(
      siteSystem: probe.system,
      confidence: (detection.confidence + 0.03).clamp(0.0, 1.0),
      evidence: [...detection.evidence, ...probe.evidence],
    );
  }
}
