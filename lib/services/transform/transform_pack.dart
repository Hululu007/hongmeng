import 'package:ds_player/utils/json_utils.dart';

/// 变身包（transform pack）格式定义。
///
/// 用户定版口径（2026-12-03）：变身包＝内核＋界面＋自带市场＋设置＋图标
/// ＋子生态整套，换上全变、恢复内置变回原样；外壳身份只剩包名不变。
/// 一份变身包由一份清单（manifest）描述六段构成，本文件是这份清单
/// 在本壳的唯一格式权威：解析、校验、序列化都在这里，市场侧显示的
/// 「核心名称」取清单的 [TransformPackManifest.name]，不许另起名字来源。
///
/// **跨线格式对齐（鸿蒙影视线 S1 定版，HUOYI_TRANSFORM_S1）**：段名、
/// 字段名、必填口径与 S1 的 TransformPackManifest 逐项同——顶层
/// id/name/version ＋ kernel/ui/market/settings/icon/subEcosystems
/// 六段同名，段内字段同名同义，JSON 线格式互通（同一份清单文本两边
/// 都能解）。差异只有内核段的协议种一处，见 [TransformKernelProtocol]
/// 的 dsNative 说明：那是 DS 底座形态决定的，不是口径分家。
///
/// 内核段协议种：
/// - [TransformKernelProtocol.frb]：flutter_rust_bridge 芯，靠 FRB
///   内容指纹对号（鸿蒙影视线自研芯/什锦芯；本壳只作格式识别，
///   不具备加载能力，切换引擎会如实拒绝）；
/// - [TransformKernelProtocol.moyiFfi]：火蚁系 Go 芯
///   （libmoyi_core.so），靠 C 符号＋握手动作对号（同上，本壳不加载）；
/// - [TransformKernelProtocol.dsNative]：**本壳形态**——DS 底座的内核
///   不是一颗可换装的 .so，而是壳内桥（引擎桥/播放内核桥/ds.* 平台
///   桥）＋引擎插件 APK 集，靠「桥 API 级别」对号：包声明它需要的
///   桥级别，宿主级别 ≥ 声明才可变身。
enum TransformKernelProtocol { frb, moyiFfi, dsNative }

extension TransformKernelProtocolWire on TransformKernelProtocol {
  String get wireName => switch (this) {
        TransformKernelProtocol.frb => 'frb',
        TransformKernelProtocol.moyiFfi => 'moyi_ffi',
        TransformKernelProtocol.dsNative => 'ds_native',
      };

  static TransformKernelProtocol fromWire(String value) => switch (value) {
        'frb' => TransformKernelProtocol.frb,
        'moyi_ffi' => TransformKernelProtocol.moyiFfi,
        'ds_native' => TransformKernelProtocol.dsNative,
        _ => throw FormatException('未知内核协议种：$value'),
      };
}

/// 本壳桥 API 级别：1 ＝ DS 内核对齐第二段后的桥形态（含内核桥
/// 预加载三法、py stats()、catpaw kind 归一）。桥面再做不兼容
/// 变更时升此值，旧包按级别门自然拦下。
const int kDsBridgeApiLevel = 1;

/// 内核段：变身包带的芯怎么接进宿主。
class TransformKernelSpec {
  const TransformKernelSpec({
    required this.protocol,
    this.libraryFileName = '',
    this.frbContentHash,
    this.requiredSymbols = const [],
    this.handshakeAction,
    this.bridgeApi,
  });

  final TransformKernelProtocol protocol;

  /// 动态库文件名（如 libfqapi_core.so / libmoyi_core.so）；
  /// dsNative 无单一库文件，留空。
  final String libraryFileName;

  /// FRB 芯的内容指纹；仅 [TransformKernelProtocol.frb] 有。
  final int? frbContentHash;

  /// FFI 芯必须导出的 C 符号（火蚁芯：MoyiRequest / MoyiFree）。
  final List<String> requiredSymbols;

  /// FFI 芯的握手动作名（可选）：加载后先发一记该动作验证协议活着。
  final String? handshakeAction;

  /// DS 桥 API 级别；仅 [TransformKernelProtocol.dsNative] 有。
  final int? bridgeApi;

  Map<String, dynamic> toJson() => {
        'protocol': protocol.wireName,
        'library': libraryFileName,
        if (frbContentHash != null) 'frbContentHash': frbContentHash,
        if (requiredSymbols.isNotEmpty) 'requiredSymbols': requiredSymbols,
        if (handshakeAction != null) 'handshakeAction': handshakeAction,
        if (bridgeApi != null) 'bridgeApi': bridgeApi,
      };

  factory TransformKernelSpec.fromJson(Map<String, dynamic> json) {
    final protocol = TransformKernelProtocolWire.fromWire(
      json['protocol'] as String? ?? '',
    );
    return TransformKernelSpec(
      protocol: protocol,
      libraryFileName: json['library'] as String? ?? '',
      frbContentHash: (json['frbContentHash'] as num?)?.toInt(),
      requiredSymbols:
          (json['requiredSymbols'] as List?)?.cast<String>() ?? const [],
      handshakeAction: json['handshakeAction'] as String?,
      bridgeApi: (json['bridgeApi'] as num?)?.toInt(),
    );
  }
}

/// 界面段：变身后整套界面切到包的布局/主题键。
///
/// 本段只落切换骨架：宿主按 [homeLayoutKey]/[themeKey] 选面，
/// 各包的全套界面复刻按清单 I 域分段后续落，不在本段假装已全变。
class TransformUiSpec {
  const TransformUiSpec({required this.homeLayoutKey, required this.themeKey});

  /// 首页布局键（builtin＝番茄首页 / ds＝DS 形态首页；第四段
  /// 接通运行时消费，登记表见 TransformUiRuntime）。
  final String homeLayoutKey;

  /// 主题键（builtin＝不带包驱动皮肤 / skin:<皮肤id>＝应用该
  /// .dsskin 皮肤，第四段 I19；用户手动选的皮肤不归包管）。
  final String themeKey;

  Map<String, dynamic> toJson() => {
        'homeLayoutKey': homeLayoutKey,
        'themeKey': themeKey,
      };

  factory TransformUiSpec.fromJson(Map<String, dynamic> json) =>
      TransformUiSpec(
        homeLayoutKey: json['homeLayoutKey'] as String? ?? '',
        themeKey: json['themeKey'] as String? ?? '',
      );
}

/// 市场段：变身后市场随包绑定到该包自己的货架（替换非并存，用户定版）。
class TransformMarketSpec {
  const TransformMarketSpec({
    required this.indexUrl,
    required this.section,
    this.displayName = '',
  });

  /// 货架索引地址（三线现行同为 fanren-apk-plugins 索引）。
  final String indexUrl;

  /// 归属段标识。鸿蒙影视线索引里是物理段；本壳索引无物理段，
  /// 此值在本壳映射为市场兼容判定的归属族口径（见
  /// transform_market_binding.dart 的 familyScopeOf）：'ds'＝本家
  /// （DS 系）＋通用，即 marketCompatOf 不判 familyBlock 的全集。
  /// 字段名/位置/必填口径与 S1 一致，值域解释按本壳索引形态，
  /// 差异已在变身包地基报告里登记。
  final String section;

  /// 市场页展示的市场名（空则用核心名称）。
  final String displayName;

  Map<String, dynamic> toJson() => {
        'indexUrl': indexUrl,
        'section': section,
        if (displayName.isNotEmpty) 'displayName': displayName,
      };

  factory TransformMarketSpec.fromJson(Map<String, dynamic> json) =>
      TransformMarketSpec(
        indexUrl: json['indexUrl'] as String? ?? '',
        section: json['section'] as String? ?? '',
        displayName: json['displayName'] as String? ?? '',
      );
}

/// 设置段：每包一套设置账，命名空间隔离、互不覆盖（用户定版双账）。
class TransformSettingsSpec {
  const TransformSettingsSpec({
    required this.namespace,
    this.defaults = const {},
  });

  /// 设置命名空间＝设置账的键（一般等于包 id）。
  final String namespace;

  /// 该包设置的出厂默认值（首次变身时种入其设置账）。
  final Map<String, dynamic> defaults;

  Map<String, dynamic> toJson() => {
        'namespace': namespace,
        if (defaults.isNotEmpty) 'defaults': defaults,
      };

  factory TransformSettingsSpec.fromJson(Map<String, dynamic> json) =>
      TransformSettingsSpec(
        namespace: json['namespace'] as String? ?? '',
        defaults:
            (json['defaults'] as Map?)?.cast<String, dynamic>() ?? const {},
      );
}

/// 图标段：桌面图标走 activity-alias（本树 Manifest 别名与此一一对应）。
class TransformIconSpec {
  const TransformIconSpec({
    required this.aliasSuffix,
    required this.launcherLabel,
  });

  /// 别名类名后缀（见 transform_icon_switcher.dart 的登记表
  /// knownIconAliases；内置包走默认别名 IconDefaultAlias）。
  final String aliasSuffix;

  /// 桌面图标下显示的名字（变身连图标带名字一起变）。
  final String launcherLabel;

  Map<String, dynamic> toJson() => {
        'aliasSuffix': aliasSuffix,
        'launcherLabel': launcherLabel,
      };

  factory TransformIconSpec.fromJson(Map<String, dynamic> json) =>
      TransformIconSpec(
        aliasSuffix: json['aliasSuffix'] as String? ?? '',
        launcherLabel: json['launcherLabel'] as String? ?? '',
      );
}

/// 一份变身包清单。
class TransformPackManifest {
  const TransformPackManifest({
    required this.id,
    required this.name,
    required this.version,
    required this.kernel,
    required this.ui,
    required this.market,
    required this.settings,
    required this.icon,
    this.subEcosystems = const [],
  });

  /// 包 id（ascii 小写，作命名空间与账本键）。
  final String id;

  /// 核心名称：市场条目与变身页显示的名字（如「多源合映」），必填。
  final String name;

  /// 包版本（展示与比对用）。
  final String version;

  final TransformKernelSpec kernel;
  final TransformUiSpec ui;
  final TransformMarketSpec market;
  final TransformSettingsSpec settings;
  final TransformIconSpec icon;

  /// 子生态位：该包自带的子生态能力 id 清单。清单只声明
  /// 构成，消费在变身编排的子生态步（S4 接通，见
  /// transform_sub_ecosystem.dart）：声明了本壳没消费件的
  /// id → 变身中文拒绝整单回滚，不假装。
  final List<String> subEcosystems;

  bool get isBuiltin => id == builtinPackId;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'version': version,
        'kernel': kernel.toJson(),
        'ui': ui.toJson(),
        'market': market.toJson(),
        'settings': settings.toJson(),
        'icon': icon.toJson(),
        if (subEcosystems.isNotEmpty) 'subEcosystems': subEcosystems,
      };

  String encode() => JsonUtils.encode(toJson());

  factory TransformPackManifest.fromJson(Map<String, dynamic> json) {
    return TransformPackManifest(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      version: json['version'] as String? ?? '',
      kernel: TransformKernelSpec.fromJson(
        (json['kernel'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
      ui: TransformUiSpec.fromJson(
        (json['ui'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
      market: TransformMarketSpec.fromJson(
        (json['market'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
      settings: TransformSettingsSpec.fromJson(
        (json['settings'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
      icon: TransformIconSpec.fromJson(
        (json['icon'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
      subEcosystems:
          (json['subEcosystems'] as List?)?.cast<String>() ?? const [],
    );
  }

  factory TransformPackManifest.decode(String source) {
    final map = JsonUtils.parseMap(source);
    if (map == null) {
      throw const FormatException('变身包清单不是合法的 JSON 对象');
    }
    return TransformPackManifest.fromJson(map);
  }

  /// 格式校验：返回中文问题清单，空＝合格。变身入口与市场侧共用。
  List<String> validate() {
    final problems = <String>[];
    if (!RegExp(r'^[a-z0-9][a-z0-9_-]*$').hasMatch(id)) {
      problems.add('包 id 不合法：$id');
    }
    if (name.trim().isEmpty) problems.add('核心名称不能为空');
    if (version.trim().isEmpty) problems.add('包版本不能为空');
    switch (kernel.protocol) {
      case TransformKernelProtocol.frb:
        if (kernel.libraryFileName.trim().isEmpty) {
          problems.add('内核库文件名不能为空');
        }
        if (kernel.frbContentHash == null) {
          problems.add('FRB 内核必须带内容指纹');
        }
      case TransformKernelProtocol.moyiFfi:
        if (kernel.libraryFileName.trim().isEmpty) {
          problems.add('内核库文件名不能为空');
        }
        if (kernel.requiredSymbols.isEmpty) {
          problems.add('FFI 内核必须声明必需导出符号');
        }
      case TransformKernelProtocol.dsNative:
        // DS 底座无单一内核库文件（壳内桥＋引擎插件集），不查库名，
        // 改查桥 API 级别——与 S1 的「按协议种查各自凭据」同构。
        if (kernel.bridgeApi == null || kernel.bridgeApi! < 1) {
          problems.add('DS 内核必须声明桥 API 级别');
        }
    }
    if (ui.homeLayoutKey.trim().isEmpty) problems.add('界面布局键不能为空');
    if (market.indexUrl.trim().isEmpty) problems.add('市场索引地址不能为空');
    if (market.section.trim().isEmpty) problems.add('市场归属段不能为空');
    if (settings.namespace.trim().isEmpty) {
      problems.add('设置命名空间不能为空');
    }
    if (icon.launcherLabel.trim().isEmpty) problems.add('图标名称不能为空');
    return problems;
  }
}

/// 本壳内置包 id：不变身时的原样形态，恢复内置即回到它。
const String builtinPackId = 'builtin';

/// 本壳内置包清单（宿主原样：DS 壳内桥、现行市场、现行图标）。
///
/// 市场索引地址与 plugin_market 的 fxpRepoIndexUrl 逐字一致
/// （格式文件不反向依赖市场域，照 S1 同法以字面量登记，
/// 两处变更时须同步——契约测试钉住逐字相等）。
final TransformPackManifest builtinPackManifest = TransformPackManifest(
  id: builtinPackId,
  name: '多源合映',
  version: 'builtin',
  kernel: const TransformKernelSpec(
    protocol: TransformKernelProtocol.dsNative,
    bridgeApi: kDsBridgeApiLevel,
  ),
  ui: const TransformUiSpec(homeLayoutKey: 'builtin', themeKey: 'builtin'),
  market: const TransformMarketSpec(
    indexUrl:
        'https://raw.githubusercontent.com/hoyittvggfh45/fanren-apk-plugins/main/index.json',
    section: 'ds',
  ),
  settings: const TransformSettingsSpec(namespace: builtinPackId),
  icon: const TransformIconSpec(
    aliasSuffix: 'IconDefaultAlias',
    launcherLabel: '多源合映',
  ),
);

/// 空包（地基验收包）：六段齐备、内容全指向现行形态——同桥级别、
/// 同索引、界面键仍 builtin，只换设置命名空间与图标别名。
/// 用途＝变身地基的自切换闭环验收（内置 ↔ 空包来回切，四段真切、
/// 零假内容）；不是给用户用的功能包，不进市场货架。
final TransformPackManifest emptyPackManifest = TransformPackManifest(
  id: 'sample',
  name: '空包',
  version: '0.1.0',
  kernel: const TransformKernelSpec(
    protocol: TransformKernelProtocol.dsNative,
    bridgeApi: kDsBridgeApiLevel,
  ),
  ui: const TransformUiSpec(homeLayoutKey: 'builtin', themeKey: 'builtin'),
  market: const TransformMarketSpec(
    indexUrl:
        'https://raw.githubusercontent.com/hoyittvggfh45/fanren-apk-plugins/main/index.json',
    section: 'ds',
    displayName: '空包市场',
  ),
  settings: const TransformSettingsSpec(namespace: 'sample'),
  icon: const TransformIconSpec(
    aliasSuffix: 'IconPackAlias',
    launcherLabel: '多源合映',
  ),
);

/// DS 包（第四段）：变身目标＝DS 官方形态整套。界面段带 DS
/// 形态首页脸（homeLayoutKey='ds'，构成对官方 1.2.7 档案自写），
/// 主题键 builtin——不强带皮肤：皮肤由用户导入 .dsskin 后手动
/// 应用，或由后续包以 skin:<id> 引用。内核仍走本壳 DS 桥
/// （ds_native、桥级与内置同）：本壳的「DS 形态」是按官方
/// 协议/构成自写的实现，不含官方包本体。设置独立命名空间
/// 'ds'、市场自带「DS 市场」源集、图标走 IconDsAlias
/// （桌面名「DS」），与内置/空包各账并存互不覆盖。
final TransformPackManifest dsPackManifest = TransformPackManifest(
  id: 'ds',
  name: 'DS',
  version: '1.2.7',
  kernel: const TransformKernelSpec(
    protocol: TransformKernelProtocol.dsNative,
    bridgeApi: kDsBridgeApiLevel,
  ),
  ui: const TransformUiSpec(homeLayoutKey: 'ds', themeKey: 'builtin'),
  market: const TransformMarketSpec(
    indexUrl:
        'https://raw.githubusercontent.com/hoyittvggfh45/fanren-apk-plugins/main/index.json',
    section: 'ds',
    displayName: 'DS 市场',
  ),
  settings: const TransformSettingsSpec(namespace: 'ds'),
  icon: const TransformIconSpec(
    aliasSuffix: 'IconDsAlias',
    launcherLabel: 'DS',
  ),
);
