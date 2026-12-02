import 'dart:async';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/services/agent/agent_runtime.dart';
import 'package:ds_player/services/agent/llm_client.dart';
import 'package:ds_player/services/agent/sse_parser.dart';
import 'package:ds_player/services/drpy3/drpy3_source_store.dart';
import 'package:ds_player/services/hiker_plugin/hiker_store.dart';
import 'package:ds_player/services/legado/legado_store.dart';
import 'package:ds_player/services/py_plugin/py_source_store.dart';
import 'package:ds_player/services/qjs_plugin/qjs_engine_ipc.dart';
import 'package:ds_player/services/qjs_plugin/qjs_runner_pool.dart';
import 'package:ds_player/services/qjs_plugin/qjs_source_store.dart';
import 'package:ds_player/services/site/site_checker.dart';
import 'package:ds_player/services/site/site_health_store.dart';
import 'package:ds_player/services/site/site_repair_verify.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:ds_player/utils/path_utils.dart' show appSupportDirPath;
import 'package:ds_player/utils/site_trash.dart' show siteCheckSafeKeyOf;
import 'package:ds_player/utils/site_zone.dart';
import 'package:ds_player/utils/storage_pref.dart';

/// 一次修复的结局（UI/账本之外的调用方判读用）。
enum SiteRepairOutcomeKind {
  /// 修复成功＋复验通过，修复版已置顶。
  repaired,

  /// 未动代码，复诊全过（站点自己恢复）。
  recovered,

  /// 源站已失效（不假修）。
  dead,

  /// 修复失败（原件完好），原因见 message（中文）。
  failed,

  /// 同站已有修复在跑（单飞合并）。
  busy,
}

class SiteRepairOutcome {
  final SiteRepairOutcomeKind kind;
  final String message;

  const SiteRepairOutcome(this.kind, this.message);
}

/// 修复任务快照（服务层持有，列表面只是消费者——切页/退后台
/// 任务照跑，快照续接当前阶段）。
class SiteRepairTaskSnapshot {
  final String siteKey;
  final String phase;
  final String message;
  final int startedAt;

  const SiteRepairTaskSnapshot({
    required this.siteKey,
    required this.phase,
    this.message = '',
    required this.startedAt,
  });
}

/// 修复执行器签名（生产走内置闭环，测试注入假实现）。
typedef SiteRepairRunner = Future<SiteRepairOutcome> Function(
  T4Site site,
  void Function(String phase, String message) onPhase,
);

/// 站点 AI 一键修复的后台服务（用户 2026-12-02 18:50 令）。
///
/// 所有权在服务层：不绑聊天页、不绑列表页生命周期。闭环＝
/// 诊断（checkOne 复诊＋判死）→ 备份原件 → AI 会话修复（蜘蛛道
/// 走 sitecraft 工具口径；规则道由模型产出完整规则、服务安装）
/// → 按源种独立复验（site_repair_verify）→ 成功置顶/失败回滚。
/// 同站单飞、全站串行（引擎类源共用运行时，串行最稳）。
class SiteRepairTask {
  SiteRepairTask({SiteRepairRunner? runner}) : _runner = runner;

  static final SiteRepairTask instance = SiteRepairTask();

  final SiteRepairRunner? _runner;

  final ValueNotifier<Map<String, SiteRepairTaskSnapshot>> tasks =
      ValueNotifier(const {});

  final Map<String, Future<SiteRepairOutcome>> _inflight = {};
  Future<void> _tail = Future.value();

  bool isRepairing(String siteKey) => _inflight.containsKey(siteKey);

  SiteRepairTaskSnapshot? snapshotOf(String siteKey) => tasks.value[siteKey];

  /// 发起修复。同站已在跑 → 返回在跑那轮；不同站排队串行。
  Future<SiteRepairOutcome> repair(T4Site site) {
    final running = _inflight[site.key];
    if (running != null) return running;
    final completer = Completer<SiteRepairOutcome>();
    _inflight[site.key] = completer.future;
    _tail = _tail.then((_) async {
      try {
        final outcome = await _runGuarded(site);
        completer.complete(outcome);
      } catch (e) {
        completer.complete(
          SiteRepairOutcome(SiteRepairOutcomeKind.failed, '修复异常：$e'),
        );
      } finally {
        _inflight.remove(site.key);
        _setSnapshot(site.key, null);
      }
    });
    return completer.future;
  }

  void _setSnapshot(String siteKey, SiteRepairTaskSnapshot? snap) {
    final next = Map<String, SiteRepairTaskSnapshot>.of(tasks.value);
    if (snap == null) {
      next.remove(siteKey);
    } else {
      next[siteKey] = snap;
    }
    tasks.value = next;
  }

  Future<SiteRepairOutcome> _runGuarded(T4Site site) async {
    final startedAt = DateTime.now().millisecondsSinceEpoch;
    void onPhase(String phase, String message) {
      _setSnapshot(
        site.key,
        SiteRepairTaskSnapshot(
          siteKey: site.key,
          phase: phase,
          message: message,
          startedAt: startedAt,
        ),
      );
    }

    final runner = _runner ?? _defaultRunner;
    final outcome = await runner(site, onPhase);
    // 完成提示只走服务层一处：修好给一次中文提示（用户令）
    switch (outcome.kind) {
      case SiteRepairOutcomeKind.repaired:
        SmartDialog.showToast('「${site.name}」已修复，已置顶到列表最前');
      case SiteRepairOutcomeKind.recovered:
        SmartDialog.showToast('「${site.name}」已恢复正常');
      case SiteRepairOutcomeKind.dead:
        SmartDialog.showToast('「${site.name}」源站已失效，无法修复');
      case SiteRepairOutcomeKind.failed:
        SmartDialog.showToast('「${site.name}」修复失败：${outcome.message}');
      case SiteRepairOutcomeKind.busy:
        break;
    }
    return outcome;
  }

  // ── 默认闭环 ─────────────────────────────────────────────────

  Future<SiteRepairOutcome> _defaultRunner(
    T4Site site,
    void Function(String phase, String message) onPhase,
  ) async {
    final store = SiteHealthStore.instance;
    final zone = siteZoneOf(site);
    final substrate = repairSubstrateOf(
      site,
      isPlugin: Get.isRegistered<SiteController>()
          ? SiteController.to.isPluginSite(site.key)
          : false,
    );
    final track = repairTrackOf(zone, substrate);

    if (substrate == RepairSubstrate.none) {
      return const SiteRepairOutcome(
        SiteRepairOutcomeKind.failed,
        '这个站没有本地可修复的代码',
      );
    }
    // 凭据前置：AI 未配置就停下说明，不静默失败（用户令边界）
    if (Pref.agentBaseUrl.trim().isEmpty || Pref.agentModel.trim().isEmpty) {
      return const SiteRepairOutcome(
        SiteRepairOutcomeKind.failed,
        'AI 助手还没配置：请先到设置 → AI 助手填好接口地址与模型，再点一键修复',
      );
    }

    store.markRepairing(site, track: track, substrate: substrate.name);
    try {
      // 1) 诊断复诊：判死不假修；全过＝自己恢复
      onPhase('诊断中', '正在复查这个站的每个环节');
      final diag = await checkOne(
        site,
        const SiteCheckOptions(
          mode: SiteCheckMode.full,
          playCheck: true,
        ),
      );
      if (diag.verdict == SiteVerdict.notSupported) {
        store.markRepairFailed(site, reason: '运行引擎未安装，先到插件中心装好引擎再修复');
        return const SiteRepairOutcome(
          SiteRepairOutcomeKind.failed,
          '运行引擎未安装，先到插件中心装好引擎再修复',
        );
      }
      if (diag.verdict == SiteVerdict.healthy) {
        store.markRecovered(site.key);
        return const SiteRepairOutcome(
          SiteRepairOutcomeKind.recovered,
          '复查全部通过，站点已恢复',
        );
      }
      final homeStep = diag.steps.where((s) => s.step == 'home').firstOrNull;
      if (classifyOriginDead(
        homeFailed: homeStep != null && !homeStep.ok,
        homeError: homeStep?.error,
      )) {
        store.markDead(site, reason: '源站已失效：首页都连不上，不是代码问题');
        return const SiteRepairOutcome(
          SiteRepairOutcomeKind.dead,
          '源站已失效：首页都连不上，不是代码问题',
        );
      }

      // 2) 备份原件（回滚凭据）；备份不了就停，绝不裸改
      onPhase('备份原件中', '正在保存修复前的版本');
      final backup = await _backupOriginal(site, substrate);
      if (backup.error != null) {
        store.markRepairFailed(site, reason: backup.error!);
        return SiteRepairOutcome(SiteRepairOutcomeKind.failed, backup.error!);
      }

      // 3) AI 修复（按道分流）
      onPhase('AI 修复中', '正在按${_trackLabel(track)}修复');
      final session = substrate == RepairSubstrate.hikerRule ||
              substrate == RepairSubstrate.legadoRule
          ? await _runRuleRepair(site, diag, backup, zone, track, onPhase)
          : await _runSpiderRepair(site, diag, backup, zone, track);

      if (!session.changed) {
        await _rollbackWithBackup(site, substrate, backup, store);
        final reason =
            session.message.isEmpty ? 'AI 没能改好这个站' : session.message;
        store.markRepairFailed(site, reason: reason);
        return SiteRepairOutcome(SiteRepairOutcomeKind.failed, reason);
      }

      // 4) 独立复验（不信会话自报，按源种验真链）
      onPhase('复验中', '正在实拉验证修复结果');
      final effective = await _effectiveSite(site, substrate, backup);
      if (effective == null) {
        await _rollbackWithBackup(site, substrate, backup, store);
        const reason = '修复版没有登记进站点列表';
        store.markRepairFailed(site, reason: reason);
        return const SiteRepairOutcome(SiteRepairOutcomeKind.failed, reason);
      }
      final verify = await verifySiteChain(effective, zone: zone);
      if (!verify.ok) {
        await _rollbackWithBackup(site, substrate, backup, store);
        final reason = _needsCredential(session.message)
            ? '修复需要这个站的登录凭据（令牌/Cookie），已停下：${session.message}'
            : '复验没通过：${verify.message}';
        store.markRepairFailed(site, reason: reason);
        return SiteRepairOutcome(SiteRepairOutcomeKind.failed, reason);
      }

      // 5) 落账置顶（修复版生效、原件退居其后作回滚）
      store.markRepaired(
        site,
        effectiveKey: effective.key,
        shadowKey: substrate == RepairSubstrate.shadow ? effective.key : '',
        backupPath: backup.backupPath,
      );
      return SiteRepairOutcome(
        SiteRepairOutcomeKind.repaired,
        '已按${_trackLabel(track)}修复并通过复验',
      );
    } catch (e) {
      store.markRepairFailed(site, reason: '修复过程出错：$e');
      return SiteRepairOutcome(
        SiteRepairOutcomeKind.failed,
        '修复过程出错：$e',
      );
    }
  }

  static String _trackLabel(String track) => switch (track) {
        'video-spider' => '影视蜘蛛修法',
        'audio-spider' => '听书修法',
        'novel-spider' => '小说修法',
        'comic-spider' => '漫画修法',
        'hiker-rule' => '海阔规则修法',
        'legado-rule' => 'legado 规则修法',
        _ => '对应修法',
      };

  static bool _needsCredential(String text) {
    final t = text.toLowerCase();
    return t.contains('令牌') ||
        t.contains('cookie') ||
        t.contains('登录') ||
        t.contains('凭据') ||
        t.contains('token');
  }

  // ── 备份 ─────────────────────────────────────────────────────

  Future<Directory> _backupRoot() async {
    final dir = Directory('${appSupportDirPath}/site_repair_backups');
    await dir.create(recursive: true);
    return dir;
  }

  /// 备份结果：filePath＝原件文件（file 基底）；ruleText＝规则原文
  /// （规则基底，同时落 backupPath 文件）；shadow 基底原件是包行
  /// 本身、无需备份（backupPath 为空即「原件在包里」）。
  Future<
      ({
        String backupPath,
        String filePath,
        String ruleText,
        String shadowStem,
        String? error,
      })> _backupOriginal(T4Site site, RepairSubstrate substrate) async {
    try {
      final root = await _backupRoot();
      final safe = siteCheckSafeKeyOf(site.key);
      switch (substrate) {
        case RepairSubstrate.file:
          final file = await resolveLocalSourceFile(site);
          if (file == null) {
            return (
              backupPath: '',
              filePath: '',
              ruleText: '',
              shadowStem: '',
              error: '找不到这个站的源文件，已停下（没有备份不裸改）',
            );
          }
          final dest =
              File('${root.path}/${safe}_original${p.extension(file.path)}');
          await file.copy(dest.path);
          return (
            backupPath: dest.path,
            filePath: file.path,
            ruleText: '',
            shadowStem: '',
            error: null,
          );
        case RepairSubstrate.shadow:
          return (
            backupPath: '',
            filePath: '',
            ruleText: '',
            shadowStem: 'aifix_$safe',
            error: null,
          );
        case RepairSubstrate.hikerRule:
        case RepairSubstrate.legadoRule:
          final text = await readRuleText(site, substrate);
          if (text == null || text.trim().isEmpty) {
            return (
              backupPath: '',
              filePath: '',
              ruleText: '',
              shadowStem: '',
              error: '读不到这个站的规则原文，已停下（没有备份不裸改）',
            );
          }
          final dest = File('${root.path}/${safe}_rule_original.json');
          await dest.writeAsString(text);
          return (
            backupPath: dest.path,
            filePath: '',
            ruleText: text,
            shadowStem: '',
            error: null,
          );
        case RepairSubstrate.none:
          return (
            backupPath: '',
            filePath: '',
            ruleText: '',
            shadowStem: '',
            error: '这个站没有本地可修复的代码',
          );
      }
    } catch (e) {
      return (
        backupPath: '',
        filePath: '',
        ruleText: '',
        shadowStem: '',
        error: '备份原件失败：$e',
      );
    }
  }

// ── 蜘蛛道会话（file 原地改 / shadow 影子源） ─────────────────

Future<({bool changed, String message})> _runSpiderRepair(
T4Site site,
SiteCheckResult diag,
({
String backupPath,
String filePath,
String ruleText,
String shadowStem,
String? error,
}) backup,
SiteZone zone,
String track,
) async {
final isShadow = backup.shadowStem.isNotEmpty;
final relPath = isShadow
? 'hipy/${backup.shadowStem}.py'
: spiderRelativePath(backup.filePath);
final brief = StringBuffer()
..writeln('站点「${site.name}」（key=${site.key}）打不开，'
'请按修源标准工作流修复它。')
..writeln('源种：${siteZoneLabel(zone)}；修法：${_trackLabel(track)}。'
'只许按这个源种的契约修，禁止套用其他源种的形态。')
..writeln('诊断失败环节：${_diagSummary(diag)}')
..writeln(isShadow
? '原站是包站，代码改不了：请按原站行为把修复版写成 py 蜘蛛，'
'用 write_source 落到 $relPath（写后自动入库，站名保持'
'「${site.name}」）。原站行不要动、不要删。'
: '源文件是 $relPath（原件已由系统备份）：先 read_source 读原文，'
'定点改坏掉的环节，再 write_source 写回原路径（写后自动热生效）。')
..writeln('修完用 site_play 对修复后的站实拉验证（必须出真链）。'
'最后一句话总结改了什么；没修好就直说没修好，不要假装成功。');

final allowed = <String>{
'list_sites',
'site_home',
'site_category',
'site_detail',
'site_search',
'site_play',
'site_ping',
'site_check',
'site_check_report',
'read_source',
'write_source',
'local_sources_sync',
'logs_read',
'dr3_run',
'sniff_url',
};
final text = await _runAgentSession(
brief: brief.toString(),
gate: (name, args) {
if (!allowed.contains(name)) return false;
if (name == 'write_source') {
final path = (args['path']?.toString()?? '').replaceAll('\\', '/');
return path == relPath;
}
return true;
},
);
// 是否真改了：file 看文件内容变化；shadow 看影子行是否出现
var changed = false;
if (isShadow) {
changed = Get.isRegistered<SiteController>() &&
SiteController.to.sites
.any((s) => s.key == 'local_py_${backup.shadowStem}');
} else {
try {
final now = await File(backup.filePath).readAsString();
final before = backup.backupPath.isEmpty
? null
: await File(backup.backupPath).readAsString();
changed = before!= null && now!= before;
} catch (_) {}
}
return (changed: changed, message: _lastSentence(text));
}

// ── 规则道会话（模型产出完整规则 → 服务安装 → 复验回路） ──────

Future<({bool changed, String message})> _runRuleRepair(
T4Site site,
SiteCheckResult diag,
({
String backupPath,
String filePath,
String ruleText,
String shadowStem,
String? error,
}) backup,
SiteZone zone,
String track,
void Function(String phase, String message) onPhase,
) async {
var currentText = backup.ruleText;
var lastMessage = '';
for (var round = 1; round <= 2; round++) {
final brief = StringBuffer()
..writeln('「${site.name}」（key=${site.key}）打不开，'
'请按${_trackLabel(track)}修复它的规则。')
..writeln('这是${track == 'hiker-rule'? '海阔': 'legado'}规则，'
'只能改规则本身（字段、规则串、根址），禁止改写成蜘蛛代码。')
..writeln('诊断失败环节：${_diagSummary(diag)}')
..writeln('保持规则的结构与字段名不变，不要改标题与根址定版字段'
'（除非坏的正是根址且你能确认新址）。')
..writeln('最后只输出修复后的完整规则 JSON，放在 ```json 代码块里，'
'不要输出其他任何内容。')
..writeln('规则原文：')
..writeln(currentText);
if (round > 1) {
brief.writeln('上一轮规则装上后复验仍失败：$lastMessage。'
'请针对这个失败环节再改。');
}
final text = await _runAgentSession(
brief: brief.toString(),
// 规则道不给写工具：产物由服务校验后安装
gate: (name, args) => const {
'list_sites',
'site_home',
'site_category',
'site_detail',
'site_search',
'site_play',
'site_ping',
'logs_read',
'sniff_url',
}.contains(name),
);
final candidate = extractRuleJson(text);
if (candidate == null) {
return (changed: false, message: 'AI 没有给出可用的规则');
}
if (candidate == backup.ruleText) {
return (changed: false, message: 'AI 给出的规则与原件相同，没修');
}
onPhase('AI 修复中', '正在装入第 $round 轮修复的规则');
final installed =
await installRuleText(site, _substrateOf(site), candidate);
if (!installed) {
return (changed: false, message: '修复规则装不回去，已保留原件');
}
currentText = candidate;
// 装完即验：过了就交主流程落账；不过且还有轮次则带失败再修
final effective = await _effectiveSite(site, _substrateOf(site), backup);
if (effective == null) {
return (changed: false, message: '修复规则没有登记进站点列表');
}
final verify = await verifySiteChain(effective, zone: zone);
if (verify.ok) {
return (changed: true, message: '规则已修复并通过复验');
}
lastMessage = verify.message;
if (round == 2) {
// 主流程会再复验一次并回滚，这里如实回失败原因
return (changed: true, message: lastMessage);
}
}
return (changed: false, message: lastMessage);
}

RepairSubstrate _substrateOf(T4Site site) => repairSubstrateOf(
site,
isPlugin: Get.isRegistered<SiteController>()
? SiteController.to.isPluginSite(site.key)
: false,
);

// ── 会话驱动 ─────────────────────────────────────────────────

/// 无头跑一轮 AgentRuntime：收集助手正文返回。审批门由 [gate]
/// 按工具名（＋参数）裁决——修复会话是用户点了一键修复换来的
/// 授权，只在简报圈定的范围内放行。
Future<String> _runAgentSession({
required String brief,
required bool Function(String name, Map<String, dynamic> args) gate,
}) async {
final buf = StringBuffer();
final runtime = AgentRuntime(
client: LlmClient(
baseUrl: Pref.agentBaseUrl,
apiKey: Pref.agentApiKey,
model: Pref.agentModel,
),
maxLoops: Pref.agentMaxLoops,
wireNotes: false,
approvalGate: (name, args) async => gate(name, args),
);
await runtime.run(
messages: [
{'role': 'user', 'content': brief},
],
emit: (wire) {
final payload =
wire.startsWith('data: ')? wire.substring(6).trim(): wire.trim();
final ev = parseSseLine(payload);
if (ev is SseContentDelta) buf.write(ev.text);
},
);
return buf.toString().trim();
}

String _diagSummary(SiteCheckResult diag) {
final bad = diag.steps.where((s) =>!s.ok).toList();
if (bad.isEmpty) return '（检测判定 ${diag.verdict}，无单步明细）';
return bad.map((s) => '${s.step} 失败：${s.error?? '未知原因'}').join('；');
}

String _lastSentence(String text) {
final t = text.trim();
if (t.isEmpty) return '';
final parts = t.split(RegExp(r'[。\n]')).where((s) => s.trim().isNotEmpty);
var last = parts.isEmpty? t: parts.last.trim();
if (last.length > 120) last = '${last.substring(0, 120)}…';
return last;
}

// ── 生效版定位 / 回滚 ────────────────────────────────────────

Future<T4Site?> _effectiveSite(
T4Site site,
RepairSubstrate substrate,
({
String backupPath,
String filePath,
String ruleText,
String shadowStem,
String? error,
}) backup,
) async {
if (!Get.isRegistered<SiteController>()) return null;
final c = SiteController.to;
switch (substrate) {
case RepairSubstrate.file:
await resyncLocalKind(site);
return c.sites.firstWhereOrNull((s) => s.key == site.key);
case RepairSubstrate.shadow:
await c.syncPyLocalSources(force: true);
return c.sites
.firstWhereOrNull((s) => s.key == 'local_py_${backup.shadowStem}');
case RepairSubstrate.hikerRule:
case RepairSubstrate.legadoRule:
case RepairSubstrate.none:
return c.sites.firstWhereOrNull((s) => s.key == site.key);
}
}

/// 修复失败/回滚共用：按基底把原件装回去。
Future<void> _rollbackWithBackup(
T4Site site,
RepairSubstrate substrate,
({
String backupPath,
String filePath,
String ruleText,
String shadowStem,
String? error,
}) backup,
SiteHealthStore store,
) async {
try {
switch (substrate) {
case RepairSubstrate.file:
if (backup.backupPath.isNotEmpty && backup.filePath.isNotEmpty) {
await File(backup.backupPath).copy(backup.filePath);
await resyncLocalKind(site);
}
case RepairSubstrate.shadow:
await removeShadowSite(backup.shadowStem);
case RepairSubstrate.hikerRule:
case RepairSubstrate.legadoRule:
if (backup.ruleText.isNotEmpty) {
await installRuleText(site, substrate, backup.ruleText);
}
case RepairSubstrate.none:
break;
}
} catch (_) {
// 回滚尽力而为：失败不掩盖主结局，账面原因已先行落好
}
}

/// 用户手动回滚（列表面入口）：撤销置顶、恢复原件。
Future<bool> rollback(String siteKey) async {
final store = SiteHealthStore.instance;
final entry = store.entryOf(siteKey);
if (entry == null || entry.state!= SiteRepairState.repairedPinned) {
return false;
}
if (!Get.isRegistered<SiteController>()) return false;
final site =
SiteController.to.sites.firstWhereOrNull((s) => s.key == siteKey);
if (site == null) return false;
final substrate = RepairSubstrate.values.firstWhere(
(e) => e.name == entry.substrate,
orElse: () => RepairSubstrate.none,
);
try {
switch (substrate) {
case RepairSubstrate.file:
if (entry.backupPath.isEmpty) return false;
final target = await resolveLocalSourceFile(site);
if (target == null) return false;
await File(entry.backupPath).copy(target.path);
await resyncLocalKind(site);
case RepairSubstrate.shadow:
await removeShadowSite(
entry.shadowKey.replaceFirst('local_py_', ''),
);
case RepairSubstrate.hikerRule:
case RepairSubstrate.legadoRule:
if (entry.backupPath.isEmpty) return false;
final text = await File(entry.backupPath).readAsString();
await installRuleText(site, substrate, text);
case RepairSubstrate.none:
return false;
}
} catch (_) {
return false;
}
store.markRolledBack(siteKey);
SmartDialog.showToast('「${site.name}」已回滚到修复前的版本');
return true;
}
}

/// 本地文件源的源文件定位（备份/回滚共用）：py 走 PySourceStore
/// 的已解析路径；其余按种类目录＋key stem 扫描（深度不限递归，
/// 与扫描入库同口径）。目录包形态返回 null＝不裸改。
Future<File?> resolveLocalSourceFile(T4Site site) async {
  try {
    if (site.key.startsWith(PySourceStore.localKeyPrefix)) {
      final path = PySourceStore.localSourcePath(site.key);
      final f = File(path);
      return await f.exists() ? f : null;
    }
    final spiderRoot = p.dirname(PySourceStore.localDirPath);
    String? sub;
    String? stem;
    String? ext;
    if (site.key.startsWith(QjsSourceStore.localKeyPrefix)) {
      sub = 'js';
      stem = site.key.substring(QjsSourceStore.localKeyPrefix.length);
      ext = '.js';
    } else if (site.key.startsWith(Drpy3SourceStore.localKeyPrefix)) {
      sub = 'dr3';
      stem = site.key.substring(Drpy3SourceStore.localKeyPrefix.length);
      ext = '.js';
    } else if (site.key.startsWith('dr2local_')) {
      sub = 'dr2';
      stem = site.key.substring('dr2local_'.length);
      ext = '.js';
    } else if (site.key.startsWith('local_web_')) {
      sub = 'html';
      stem = site.key.substring('local_web_'.length);
    }
    if (sub == null || stem == null) return null;
    final dir = Directory('$spiderRoot/$sub');
    if (!await dir.exists()) return null;
    await for (final e in dir.list(recursive: true, followLinks: false)) {
      if (e is File) {
        final name = p.basename(e.path);
        final fileStem = name.contains('.')
            ? name.substring(0, name.lastIndexOf('.'))
            : name;
        if (fileStem == stem && (ext == null || name.endsWith(ext))) {
          return e;
        }
      }
    }
    return null;
  } catch (_) {
    return null;
  }
}

/// 绝对路径 → spider 相对路径（write_source 的 path 口径）。
String spiderRelativePath(String absolutePath) {
  final spiderRoot = p.dirname(PySourceStore.localDirPath);
  final norm = p.normalize(absolutePath);
  if (norm.startsWith('$spiderRoot/')) {
    return norm.substring(spiderRoot.length + 1);
  }
  return norm;
}

/// 按源种重扫本地源（写回/回滚后让新码生效；qjs 另逐出 worker，
/// 与 sitecraft 写后口径一致）。
Future<void> resyncLocalKind(T4Site site) async {
  if (!Get.isRegistered<SiteController>()) return;
  final c = SiteController.to;
  if (site.key.startsWith(PySourceStore.localKeyPrefix) || site.isPy) {
    await c.syncPyLocalSources(force: true);
  } else if (site.key.startsWith(QjsSourceStore.localKeyPrefix) ||
      site.isQjs) {
    await c.syncQjsLocalSources();
    try {
      if (QjsBackend.useIpc && !QjsBackend.ipcUnavailable) {
        QjsIpcSession.instance.unload(site.key);
      } else {
        QjsRunnerPool.instance.unload(site.key);
      }
    } catch (_) {}
  } else if (site.key.startsWith(Drpy3SourceStore.localKeyPrefix) ||
      site.isDrpy3) {
    await c.syncDrpy3LocalSources();
  } else if (site.key.startsWith('dr2local_')) {
    await c.syncDr2LocalSources();
  } else if (site.key.startsWith('local_web_')) {
    await c.syncWebLocalSources();
  }
}

/// 删影子源（文件＋站行）：回滚/修复失败清理共用。
Future<void> removeShadowSite(String shadowStem) async {
  if (shadowStem.isEmpty) return;
  try {
    final spiderRoot = p.dirname(PySourceStore.localDirPath);
    final f = File('$spiderRoot/hipy/$shadowStem.py');
    if (await f.exists()) await f.delete();
  } catch (_) {}
  if (Get.isRegistered<SiteController>()) {
    final c = SiteController.to;
    await c.syncPyLocalSources(force: true);
    final key = 'local_py_$shadowStem';
    if (c.sites.any((s) => s.key == key)) c.removeSite(key);
  }
}

/// 读规则原文（备份/简报共用）：按账行 file 字段读存储目录文件。
/// 模块/包带入的海阔规则归模块账管，逐条覆盖会打乱模块对账，
/// 不在一键修复面内（返回 null 让上层如实停下）。
Future<String?> readRuleText(T4Site site, RepairSubstrate substrate) async {
  try {
    if (substrate == RepairSubstrate.hikerRule) {
      final store = HikerStore.instance;
      final rows = await store.readAccount();
      final row = rows.where((r) => r.siteKey == site.key).firstOrNull;
      if (row == null) return null;
      if (row.origin != 'import') return null;
      final f = File('${await store.filesRootPath()}/${row.file}');
      return await f.exists() ? f.readAsString() : null;
    }
    if (substrate == RepairSubstrate.legadoRule) {
      final store = LegadoStore.instance;
      final rows = await store.readAccount();
      final row = rows.where((r) => r.siteKey == site.key).firstOrNull;
      if (row == null) return null;
      final f = File('${appSupportDirPath}/imported_legado/${row.file}');
      return await f.exists() ? f.readAsString() : null;
    }
    return null;
  } catch (_) {
    return null;
  }
}

/// 装入规则文本（修复版/回滚版共用）：走各自 Store 的覆盖导入，
/// 装完站行即重建。返回是否登记成功（key 必须与原站一致——
/// 标题/根址定版字段被改掉导致换 key 视为装失败）。
Future<bool> installRuleText(
  T4Site site,
  RepairSubstrate substrate,
  String text,
) async {
  try {
    if (substrate == RepairSubstrate.hikerRule) {
      final row = await HikerStore.instance.installRule(text, origin: 'import');
      return row.siteKey == site.key;
    }
    if (substrate == RepairSubstrate.legadoRule) {
      final outcome = await LegadoStore.instance.importFromJsonText(text);
      return outcome.added.any((r) => r.siteKey == site.key) ||
          outcome.updated.any((r) => r.siteKey == site.key);
    }
    return false;
  } catch (_) {
    return false;
  }
}

/// 从会话正文里抽完整规则 JSON：优先 ```json 代码块，其次首个
/// { 到末个 }。抽出后必须能解析成 Map，否则返回 null。
String? extractRuleJson(String text) {
  String? candidate;
  final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```').firstMatch(text);
  if (fence != null) {
    candidate = fence.group(1)?.trim();
  } else {
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start >= 0 && end > start) candidate = text.substring(start, end + 1);
  }
  if (candidate == null || candidate.isEmpty) return null;
  final parsed = JsonUtils.parse(candidate);
  return parsed is Map ? candidate : null;
}
