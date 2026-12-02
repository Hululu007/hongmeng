import 'dart:async';

import 'package:get/get.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/site/site_checker.dart';
import 'package:ds_player/services/t4/t4_client.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/site_zone.dart';
import 'package:ds_player/utils/storage.dart';

/// 站点健康账＋AI 修复状态机（用户 2026-12-02 18:50 令：站点打不开
/// 要在视频列表里显示「AI 一键修复」并自动后台修复；18:50 追加：
/// 修复成功并复验通过后，生效的修复版置顶列表、回滚撤销置顶；
/// 18:53 定版：修复按源种分道，状态机记源种与所走的道）。
///
/// 账本只记「有事」的站：某站在真实使用（T4Client 全链收口）或整站
/// 检测里失败 → 落账 broken/dead；同环节成功即清该环节，全清回 ok
/// 并删账。修复全程的状态（repairing/repairedPinned/repairFailed）
/// 也记在这里——置顶判据就是 repairedPinned 态的 effectiveKey，
/// 账落 site box，重启不丢。
enum SiteRepairState {
  /// 无账（健康）。
  ok,

  /// 有失败环节（源站可达、代码/规则层面坏）。
  broken,

  /// 源站已失效（home 网络层不可达，不许假修）。
  dead,

  /// AI 修复进行中。
  repairing,

  /// 已修复置顶：修复版已生效且复验通过，列表置顶。
  repairedPinned,

  /// 上次修复失败（原件完好），可重试。
  repairFailed,
}

/// 修复基底（决定「原件」在哪、怎么改、怎么回滚）。
enum RepairSubstrate {
  /// 本地文件源（py/dr3/dr2/qjs/web）：改文件＋指纹重载，原件备份后原地改。
  file,

  /// 包站/jar：原件（包行）不动，修复版以本地影子源顶上生效。
  shadow,

  /// 海阔规则：改规则本身（HikerStore 覆盖导入），不转蜘蛛。
  hikerRule,

  /// legado 书源：改规则本身（LegadoStore 覆盖导入）。
  legadoRule,

  /// 无本地可改之物（远程配置/手动 URL/番茄虚拟站）：不出一键修复。
  none,
}

/// 一条失败环节记录。
class SiteFailStep {
  final String step;
  final String error;
  final int at;

  const SiteFailStep({required this.step, required this.error, required this.at});

  Map<String, Object?> toJson() => {'step': step, 'error': error, 'at': at};

  static SiteFailStep? fromJson(Map<dynamic, dynamic> m) {
    final step = m['step']?.toString() ?? '';
    if (step.isEmpty) return null;
    return SiteFailStep(
      step: step,
      error: m['error']?.toString() ?? '',
      at: (m['at'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 逐站健康/修复账（不可变，替换式更新——RxMap 同实例赋值会被
/// 相等判断短路，必须换新实例才通知）。
class SiteHealthEntry {
  final String siteKey;
  final SiteRepairState state;

  /// 失败环节（step → 记录）；state=broken/dead 时非空。
  final Map<String, SiteFailStep> failSteps;

  /// 最近一次失败时刻（epoch ms）。
  final int lastFailAt;

  /// 源种（SiteZone.name：video/novel/audio/comic）——修复分道判据。
  final String zone;

  /// 本次修复走的道（如 video-spider / hiker-rule），未修为空。
  final String track;

  /// 修复基底（RepairSubstrate.name），未修为空。
  final String substrate;

  /// 生效中的修复版 key（file 基底＝本站 key；shadow 基底＝影子源 key）。
  final String effectiveKey;

  /// 影子源 key（shadow 基底回滚/清理用），其余为空。
  final String shadowKey;

  /// 原件备份文件路径（file 基底），其余为空。
  final String backupPath;

  /// 修复成功时刻（置顶排序键，越大越靠前）。
  final int repairedAt;

  /// 累计修复次数。
  final int repairCount;

  /// 最近一次修复失败的中文原因（repairFailed 态展示）。
  final String lastRepairError;

  /// 最近一次修复结束时刻。
  final int lastRepairAt;

  final int updatedAt;

  const SiteHealthEntry({
    required this.siteKey,
    this.state = SiteRepairState.ok,
    this.failSteps = const {},
    this.lastFailAt = 0,
    this.zone = '',
    this.track = '',
    this.substrate = '',
    this.effectiveKey = '',
    this.shadowKey = '',
    this.backupPath = '',
    this.repairedAt = 0,
    this.repairCount = 0,
    this.lastRepairError = '',
    this.lastRepairAt = 0,
    this.updatedAt = 0,
  });

  bool get isBroken =>
      state == SiteRepairState.broken || state == SiteRepairState.dead;

  /// 一键修复入口是否应出现（坏＋有可修基底）。
  bool get showRepairEntry =>
      (state == SiteRepairState.broken ||
          state == SiteRepairState.repairFailed) &&
      substrate != RepairSubstrate.none.name &&
      substrate.isNotEmpty;

  SiteHealthEntry copyWith({
    SiteRepairState? state,
    Map<String, SiteFailStep>? failSteps,
    int? lastFailAt,
    String? zone,
    String? track,
    String? substrate,
    String? effectiveKey,
    String? shadowKey,
    String? backupPath,
    int? repairedAt,
    int? repairCount,
    String? lastRepairError,
    int? lastRepairAt,
    int? updatedAt,
  }) =>
      SiteHealthEntry(
        siteKey: siteKey,
        state: state ?? this.state,
        failSteps: failSteps ?? this.failSteps,
        lastFailAt: lastFailAt ?? this.lastFailAt,
        zone: zone ?? this.zone,
        track: track ?? this.track,
        substrate: substrate ?? this.substrate,
        effectiveKey: effectiveKey ?? this.effectiveKey,
        shadowKey: shadowKey ?? this.shadowKey,
        backupPath: backupPath ?? this.backupPath,
        repairedAt: repairedAt ?? this.repairedAt,
        repairCount: repairCount ?? this.repairCount,
        lastRepairError: lastRepairError ?? this.lastRepairError,
        lastRepairAt: lastRepairAt ?? this.lastRepairAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  Map<String, Object?> toJson() => {
        'siteKey': siteKey,
        'state': state.name,
        'failSteps': [for (final s in failSteps.values) s.toJson()],
        'lastFailAt': lastFailAt,
        'zone': zone,
        'track': track,
        'substrate': substrate,
        'effectiveKey': effectiveKey,
        'shadowKey': shadowKey,
        'backupPath': backupPath,
        'repairedAt': repairedAt,
        'repairCount': repairCount,
        'lastRepairError': lastRepairError,
        'lastRepairAt': lastRepairAt,
        'updatedAt': updatedAt,
      };

  static SiteHealthEntry? fromJson(Map<dynamic, dynamic> m) {
    final key = m['siteKey']?.toString() ?? '';
    if (key.isEmpty) return null;
    final steps = <String, SiteFailStep>{};
    final rawSteps = m['failSteps'];
    if (rawSteps is List) {
      for (final r in rawSteps) {
        if (r is Map) {
          final s = SiteFailStep.fromJson(r);
          if (s != null) steps[s.step] = s;
        }
      }
    }
    return SiteHealthEntry(
      siteKey: key,
      state: SiteRepairState.values.firstWhere(
        (e) => e.name == m['state']?.toString(),
        orElse: () => SiteRepairState.ok,
      ),
      failSteps: steps,
      lastFailAt: (m['lastFailAt'] as num?)?.toInt() ?? 0,
      zone: m['zone']?.toString() ?? '',
      track: m['track']?.toString() ?? '',
      substrate: m['substrate']?.toString() ?? '',
      effectiveKey: m['effectiveKey']?.toString() ?? '',
      shadowKey: m['shadowKey']?.toString() ?? '',
      backupPath: m['backupPath']?.toString() ?? '',
      repairedAt: (m['repairedAt'] as num?)?.toInt() ?? 0,
      repairCount: (m['repairCount'] as num?)?.toInt() ?? 0,
      lastRepairError: m['lastRepairError']?.toString() ?? '',
      lastRepairAt: (m['lastRepairAt'] as num?)?.toInt() ?? 0,
      updatedAt: (m['updatedAt'] as num?)?.toInt() ?? 0,
    );
  }
}

/// T4Client 的 api 名（'category(推荐)(pg:1)'/'action:xxx' 等）归一
/// 到健康账环节名；非五环节（action/custom）返回 null 不记账。
String? normalizeHealthStep(String api) {
  for (final step in const ['home', 'category', 'detail', 'search', 'play']) {
    if (api == step || api.startsWith('$step(') || api.startsWith('$step:')) {
      return step;
    }
  }
  return null;
}

/// 错误文本是否属「源站网络层不可达」（连接/解析/超时/网关类）。
/// 判死只认这一类＋home 的 404/410——代码异常、空数据、解析失败
/// 都是「可修」的坏，不判死。
bool isOriginUnreachableError(String error) {
  final e = error.toLowerCase();
  return e.contains('超时') ||
      e.contains('timeout') ||
      e.contains('socketexception') ||
      e.contains('connection refused') ||
      e.contains('connection closed') ||
      e.contains('connection reset') ||
      e.contains('failed host lookup') ||
      e.contains('unknownhost') ||
      e.contains('no address associated') ||
      e.contains('network is unreachable') ||
      e.contains('连接失败') ||
      e.contains('无法连接');
}

/// home 环节失败是否判「源站已失效」：网络不可达，或端点明确
/// 404/410（地址已不存在）。
bool classifyOriginDead({required bool homeFailed, String? homeError}) {
  if (!homeFailed) return false;
  final e = (homeError ?? '').toLowerCase();
  if (isOriginUnreachableError(e)) return true;
  return e.contains('404') || e.contains('410');
}

/// 修复基底判定（纯函数，isPlugin 由调用方按 pluginSiteKeys 给）：
/// 海阔/legado 先认（规则形态优先于一切）；本地文件源走 file；
/// 插件包站与 jar 走 shadow（原件不动、影子顶上）；其余 none。
RepairSubstrate repairSubstrateOf(T4Site site, {required bool isPlugin}) {
  if (site.isHiker) return RepairSubstrate.hikerRule;
  if (site.isLegado) return RepairSubstrate.legadoRule;
  // web 源无协议层真链可复验（检测口径亦是配置即健康），不进修复面
  if (site.isWeb) return RepairSubstrate.none;
  if (site.isJar || isPlugin) return RepairSubstrate.shadow;
  final localFile = site.key.startsWith('local_py_') ||
      site.key.startsWith('local_js_') ||
      site.key.startsWith('local_drpy3_') ||
      site.key.startsWith('local_web_') ||
      site.key.startsWith('dr2local_') ||
      (site.sourceType.endsWith('-local') && !site.isJar);
  if (localFile) return RepairSubstrate.file;
  return RepairSubstrate.none;
}

/// 本次修复走的道（18:53 分道纪律）：规则基底按规则道走（跨区
/// 同道——海阔就是海阔）；蜘蛛基底按源种分道。跨种套用视为修错，
/// 修复简报与复验都按这个道走。
String repairTrackOf(SiteZone zone, RepairSubstrate substrate) {
  switch (substrate) {
    case RepairSubstrate.hikerRule:
      return 'hiker-rule';
    case RepairSubstrate.legadoRule:
      return 'legado-rule';
    case RepairSubstrate.file:
    case RepairSubstrate.shadow:
      return switch (zone) {
        SiteZone.video => 'video-spider',
        SiteZone.audio => 'audio-spider',
        SiteZone.novel => 'novel-spider',
        SiteZone.comic => 'comic-spider',
      };
    case RepairSubstrate.none:
      return '';
  }
}

/// 置顶重排（纯函数）：pinnedKeys（新修在前）命中的行按针序提到
/// 列表最前，其余行保原序。两处列表面（选源面/源管理）同口径。
List<T> applyRepairPinOrder<T>(
  List<T> items,
  String Function(T) keyOf,
  List<String> pinnedKeys,
) {
  if (pinnedKeys.isEmpty || items.isEmpty) return items;
  final pinIndex = <String, int>{
    for (var i = 0; i < pinnedKeys.length; i++) pinnedKeys[i]: i,
  };
  final pinned = <T>[];
  final rest = <T>[];
  for (final item in items) {
    (pinIndex.containsKey(keyOf(item)) ? pinned : rest).add(item);
  }
  if (pinned.isEmpty) return items;
  pinned.sort((a, b) => pinIndex[keyOf(a)]!.compareTo(pinIndex[keyOf(b)]!));
  return [...pinned, ...rest];
}

/// 健康账存储（单例，site box 落盘）。
class SiteHealthStore {
  SiteHealthStore._();

  static final SiteHealthStore instance = SiteHealthStore._();

  static const _boxKey = 'siteHealthLedger';

  /// 账本上限（只记有事的站，超限淘汰最旧的普通账）。
  static const _maxEntries = 200;

  final RxMap<String, SiteHealthEntry> entries =
      <String, SiteHealthEntry>{}.obs;

  bool _loaded = false;
  bool _attached = false;

  SiteHealthEntry? entryOf(String siteKey) => entries[siteKey];

  /// 置顶针序：repairedPinned 态按 repairedAt 新→旧取 effectiveKey。
  List<String> get pinnedEffectiveKeys {
    final pinned = entries.values
        .where((e) => e.state == SiteRepairState.repairedPinned)
        .toList()
      ..sort((a, b) => b.repairedAt.compareTo(a.repairedAt));
    return [
      for (final e in pinned)
        if (e.effectiveKey.isNotEmpty) e.effectiveKey,
    ];
  }

  /// 装载＋挂 T4Client 钩子＋折算已有检测报告（SiteController
  /// onInit 调一次，幂等）。
  void attach() {
    load();
    if (_attached) return;
    _attached = true;
    T4Client.stepResultHook = _onStepResult;
    final report = SiteCheckReport.load();
    if (report != null) foldCheckReport(report);
  }

  void load() {
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = GStorage.site.get(_boxKey);
      final decoded = raw is String ? JsonUtils.parse(raw) : raw;
      if (decoded is Map) {
        final out = <String, SiteHealthEntry>{};
        for (final v in decoded.values) {
          if (v is Map) {
            final e = SiteHealthEntry.fromJson(v);
            if (e != null && e.state != SiteRepairState.ok) {
              out[e.siteKey] = e;
            }
          }
        }
        entries.assignAll(out);
      }
    } catch (_) {
      // 账本读坏不挡启动：从空账开始（hive 自愈口径一致）
    }
  }

  void _persist() {
    try {
      final map = <String, Object?>{
        for (final e in entries.values) e.siteKey: e.toJson(),
      };
      GStorage.site.put(_boxKey, JsonUtils.encode(map));
    } catch (_) {}
  }

  void _put(SiteHealthEntry entry) {
    if (entry.state == SiteRepairState.ok && entry.failSteps.isEmpty) {
      if (entries.remove(entry.siteKey) != null) _persist();
      return;
    }
    entries[entry.siteKey] = entry;
    if (entries.length > _maxEntries) {
      final sorted = entries.values.toList()
        ..sort((a, b) => a.updatedAt.compareTo(b.updatedAt));
      for (final e in sorted) {
        if (entries.length <= _maxEntries) break;
        if (e.state == SiteRepairState.repairedPinned ||
            e.state == SiteRepairState.repairing) {
          continue;
        }
        entries.remove(e.siteKey);
      }
    }
    _persist();
  }

  int _now() => DateTime.now().millisecondsSinceEpoch;

  // ── 信号 1：真实使用（T4Client 收口钩子） ─────────────────────

  void _onStepResult(T4Site site, String step, Object? error) {
    // 番茄虚拟站/web 源不入账：前者不在站点表、后者无协议层环节
    if (site.isFanqie || site.isWeb) return;
    // T4Client 传的是原始 api 名（'category(推荐)(pg:1)' 等），
    // 在账内归一；五环节之外（action/custom）不记账
    final normalized = normalizeHealthStep(step);
    if (normalized == null) return;
    step = normalized;
    final key = site.key;
    final current = entries[key];
    // 修复态由修复流独占：修复中的诊断流量、置顶后的账面
    // 都不许被使用流量冲回 broken
    if (current != null &&
        (current.state == SiteRepairState.repairing ||
            current.state == SiteRepairState.repairedPinned)) {
      return;
    }
    final now = _now();
    if (error != null) {
      final steps = Map<String, SiteFailStep>.of(current?.failSteps ?? {});
      steps[step] = SiteFailStep(step: step, error: '$error', at: now);
      final homeDead = step == 'home' &&
          classifyOriginDead(homeFailed: true, homeError: '$error');
      _put((current ?? SiteHealthEntry(siteKey: key)).copyWith(
        state: homeDead ? SiteRepairState.dead : SiteRepairState.broken,
        failSteps: steps,
        lastFailAt: now,
        zone: siteZoneOf(site).name,
        updatedAt: now,
      ));
    } else {
      if (current == null || !current.failSteps.containsKey(step)) return;
      final steps = Map<String, SiteFailStep>.of(current.failSteps)
        ..remove(step);
      if (steps.isEmpty) {
        // 成功即清：该站全环节已清 → 删账回 ok（repairFailed 一并清，
        // 站自己好了就不必再修）
        entries.remove(key);
        _persist();
      } else {
        _put(current.copyWith(
          failSteps: steps,
          state: current.state == SiteRepairState.dead
              ? SiteRepairState.broken
              : current.state,
          updatedAt: now,
        ));
      }
    }
  }

  // ── 信号 2：整站检测报告折算 ─────────────────────────────────

  /// 把一份检测报告折进账本（检测页存报告后调；attach 时也折一次
  /// 存量报告）。healthy 清账；partial/dead 按失败环节落 broken，
  /// home 网络判死落 dead；not_supported（引擎未装）不入账。
  void foldCheckReport(SiteCheckReport report) {
    load();
    for (final r in report.results) {
      final key = r.siteKey;
      final current = entries[key];
      if (current != null &&
          (current.state == SiteRepairState.repairing ||
              current.state == SiteRepairState.repairedPinned)) {
        continue;
      }
      final now = _now();
      switch (r.verdict) {
        case SiteVerdict.healthy:
          if (current != null) {
            entries.remove(key);
            _persist();
          }
        case SiteVerdict.partial:
        case SiteVerdict.dead:
          final steps = <String, SiteFailStep>{};
          for (final s in r.steps) {
            if (!s.ok && (s.skipped == null || s.skipped!.isEmpty)) {
              steps[s.step] = SiteFailStep(
                step: s.step,
                error: s.error ?? '失败',
                at: r.checkedAt,
              );
            }
          }
          final home = r.steps.where((s) => s.step == 'home').firstOrNull;
          final dead = r.verdict == SiteVerdict.dead &&
              classifyOriginDead(
                homeFailed: home != null && !home.ok,
                homeError: home?.error,
              );
          _put((current ?? SiteHealthEntry(siteKey: key)).copyWith(
            state: dead ? SiteRepairState.dead : SiteRepairState.broken,
            failSteps: steps.isEmpty ? (current?.failSteps ?? const {}) : steps,
            lastFailAt: r.checkedAt,
            updatedAt: now,
          ));
        default:
          break;
      }
    }
  }

  // ── 修复流状态机（SiteRepairTask 独占调用） ───────────────────

  void markRepairing(
    T4Site site, {
    required String track,
    required String substrate,
  }) {
    final key = site.key;
    final current = entries[key] ?? SiteHealthEntry(siteKey: key);
    _put(current.copyWith(
      state: SiteRepairState.repairing,
      zone: siteZoneOf(site).name,
      track: track,
      substrate: substrate,
      updatedAt: _now(),
    ));
  }

  /// 修复成功＋复验通过：修复版生效并置顶（追加口径的核心态）。
  void markRepaired(
    T4Site site, {
    required String effectiveKey,
    required String shadowKey,
    required String backupPath,
  }) {
    final key = site.key;
    final current = entries[key] ?? SiteHealthEntry(siteKey: key);
    final now = _now();
    _put(current.copyWith(
      state: SiteRepairState.repairedPinned,
      failSteps: const {},
      effectiveKey: effectiveKey,
      shadowKey: shadowKey,
      backupPath: backupPath,
      repairedAt: now,
      repairCount: current.repairCount + 1,
      lastRepairError: '',
      lastRepairAt: now,
      updatedAt: now,
    ));
  }

  void markRepairFailed(T4Site site, {required String reason}) {
    final key = site.key;
    final current = entries[key] ?? SiteHealthEntry(siteKey: key);
    final now = _now();
    _put(current.copyWith(
      state: SiteRepairState.repairFailed,
      lastRepairError: reason,
      lastRepairAt: now,
      repairCount: current.repairCount + 1,
      updatedAt: now,
    ));
  }

  void markDead(T4Site site, {required String reason}) {
    final key = site.key;
    final current = entries[key] ?? SiteHealthEntry(siteKey: key);
    final now = _now();
    _put(current.copyWith(
      state: SiteRepairState.dead,
      lastRepairError: reason,
      lastRepairAt: now,
      updatedAt: now,
    ));
  }

  /// 修复未动代码但复诊全过（站点自己恢复）：清账回 ok，不置顶
  /// （没产生修复版，置顶无对象）。
  void markRecovered(String siteKey) {
    if (entries.remove(siteKey) != null) _persist();
  }

  /// 用户手动回滚：撤销置顶、回 broken 态（原件已恢复，即修复前
  /// 的坏状态——后续使用信号会自然刷新这条账）。
  void markRolledBack(String siteKey) {
    final current = entries[siteKey];
    if (current == null) return;
    _put(current.copyWith(
      state: SiteRepairState.broken,
      effectiveKey: '',
      shadowKey: '',
      backupPath: '',
      repairedAt: 0,
      lastRepairError: '已回滚到修复前的版本',
      updatedAt: _now(),
    ));
  }

  /// 站被删/卸载时清账（站点表维护点调；死账不许残留）。
  void forget(String siteKey) {
    if (entries.remove(siteKey) != null) _persist();
  }
}
