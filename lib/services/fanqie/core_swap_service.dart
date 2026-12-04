import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path_provider/path_provider.dart';

import '../../src/rust/frb_generated.dart';
import '../../utils/json_utils.dart';
import '../../utils/storage.dart';
import '../../utils/storage_key.dart';
import 'backend_transport.dart';

/// 可替换番茄核心的换核账与加载定芯（市场核心段，2026-12-04）：
/// 市场下载与本地导入**同一本账、同一套校验**——登记唯一入口
/// [CoreSwapService.registerCore]（sha256 实算核对 → FFI 探读自报
/// 指纹 → 与登记声明及本壳桥指纹三方对平，全过才落文件入账并设
/// 为使用中）；启动定芯 [CoreSwapService.prepareLaunch] 由
/// BackendService 启动链调用（使用中芯先复核文件，合格才把路径
/// 交给 [RustBackendTransport.externalCoreLibraryPath] 外置优先
/// 加载，内置随包芯兜底）；启动失败经
/// [CoreSwapService.noteLaunchFailure] 标坏隔离＋日记留痕——桥
/// 初始化阶段失败可同回以内置芯重试，桥已装上后失败回滚下回
/// 启动生效（进程内已 dlopen 的库不可卸载，如实分段）。账面与
/// 日记落 setting box（[SettingBoxKey.fanqieCoreLedger] /
/// [SettingBoxKey.fanqieCoreJournal]），账面任何异常都吞掉回落
/// 内置——不许因为换核账开不了机。

/// 核心来源：市场下载 / 本地导入（同一本账、同一套校验）。
const String kCoreSourceMarket = 'market';
const String kCoreSourceImport = 'import';

/// 核心记录状态：ready = 校验全过、可被选为使用中；
/// failed = 启动失败/文件损坏被回滚隔离，不再自动选中，
/// 重新安装（覆盖登记）才可复活。
const String kCoreStateReady = 'ready';
const String kCoreStateFailed = 'failed';

/// 一颗外部核心的账面记录。
class CoreRecord {
  final String id;
  final String name;
  final String version;

  /// 桥指纹（登记时以文件自报为准；探不到时为 null——这类记录
  /// 入不了账，字段仅为旧账兼容保留）。
  final int? fingerprint;
  final String sha256;
  final int size;

  /// [kCoreSourceMarket] / [kCoreSourceImport]
  final String source;

  /// 来源展示名（市场名 / 「本地导入」）
  final String sourceLabel;

  /// cores 目录内的文件名（<id>.so，id 已消毒）
  final String fileName;
  final String installedAt;
  final String state;
  final String failReason;

  const CoreRecord({
    required this.id,
    required this.name,
    this.version = '',
    this.fingerprint,
    this.sha256 = '',
    this.size = 0,
    required this.source,
    this.sourceLabel = '',
    required this.fileName,
    this.installedAt = '',
    this.state = kCoreStateReady,
    this.failReason = '',
  });

  CoreRecord copyWith({String? state, String? failReason}) => CoreRecord(
        id: id,
        name: name,
        version: version,
        fingerprint: fingerprint,
        sha256: sha256,
        size: size,
        source: source,
        sourceLabel: sourceLabel,
        fileName: fileName,
        installedAt: installedAt,
        state: state ?? this.state,
        failReason: failReason ?? this.failReason,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'version': version,
        'fingerprint': fingerprint,
        'sha256': sha256,
        'size': size,
        'source': source,
        'sourceLabel': sourceLabel,
        'fileName': fileName,
        'installedAt': installedAt,
        'state': state,
        'failReason': failReason,
      };

  static CoreRecord? fromJson(Map<String, dynamic> v) {
    final id = v['id']?.toString() ?? '';
    final name = v['name']?.toString() ?? '';
    if (id.isEmpty || name.isEmpty) return null;
    final fp = v['fingerprint'];
    return CoreRecord(
      id: id,
      name: name,
      version: v['version']?.toString() ?? '',
      fingerprint: fp == null ? null : int.tryParse(fp.toString()),
      sha256: v['sha256']?.toString() ?? '',
      size: int.tryParse(v['size']?.toString() ?? '') ?? 0,
      source: v['source']?.toString() ?? kCoreSourceImport,
      sourceLabel: v['sourceLabel']?.toString() ?? '',
      fileName: v['fileName']?.toString() ?? '',
      installedAt: v['installedAt']?.toString() ?? '',
      state: v['state']?.toString() ?? kCoreStateReady,
      failReason: v['failReason']?.toString() ?? '',
    );
  }
}

/// 启动日记一条（换核全程留痕：装入/切换/启动用芯/回滚/恢复内置）。
class CoreJournalEntry {
  final String at;

  /// install / activate / boot / rollback / restore
  final String event;
  final String coreId;
  final String name;
  final String sourceLabel;
  final String detail;

  const CoreJournalEntry({
    required this.at,
    required this.event,
    this.coreId = '',
    this.name = '',
    this.sourceLabel = '',
    this.detail = '',
  });

  Map<String, dynamic> toJson() => {
        'at': at,
        'event': event,
        'coreId': coreId,
        'name': name,
        'sourceLabel': sourceLabel,
        'detail': detail,
      };

  static CoreJournalEntry? fromJson(Map<String, dynamic> v) {
    final event = v['event']?.toString() ?? '';
    if (event.isEmpty) return null;
    return CoreJournalEntry(
      at: v['at']?.toString() ?? '',
      event: event,
      coreId: v['coreId']?.toString() ?? '',
      name: v['name']?.toString() ?? '',
      sourceLabel: v['sourceLabel']?.toString() ?? '',
      detail: v['detail']?.toString() ?? '',
    );
  }
}

/// 纯账面状态机（无 IO）：记录集 + 唯一使用中指针 + 流转规则。
/// 规则钉死（契约测试覆盖）：
/// - 激活门：记录存在、状态 ready、指纹与桥指纹一致，三者缺一
///   不可激活（返回中文原因）；
/// - 回滚：使用中的芯被标 failed 时指针自动清零（回内置）；
/// - failed 记录不作启动候选，重新登记（upsert）才复活；
/// - 恢复内置只清指针，记录保留（可再切换回来）。
class CoreSwapLedger {
  final Map<String, CoreRecord> records = {};
  String? activeId;

  CoreRecord? get active => activeId == null ? null : records[activeId];

  /// 启动候选：使用中且 ready 的记录；其余一律内置兜底。
  CoreRecord? launchCandidate() {
    final a = active;
    if (a == null || a.state != kCoreStateReady) return null;
    return a;
  }

  void upsert(CoreRecord r) {
    records[r.id] = r;
  }

  /// 设为使用中。成功返回 null，失败返回中文原因（不改账面）。
  String? activate(String id, {required int bridgeHash}) {
    final r = records[id];
    if (r == null) return '这颗核心还没有登记入账';
    if (r.state != kCoreStateReady) {
      return '这颗核心已被标记为不可用（${r.failReason}），请重新安装';
    }
    final fp = r.fingerprint;
    if (fp == null || fp != bridgeHash) {
      return '核心指纹（${fp ?? '未声明'}）与本机桥指纹（$bridgeHash）'
          '不一致，无法切换';
    }
    activeId = id;
    return null;
  }

  /// 标坏并隔离：若正是使用中，指针清零（回滚内置）。
  void markFailed(String id, String reason) {
    final r = records[id];
    if (r == null) return;
    records[id] = r.copyWith(state: kCoreStateFailed, failReason: reason);
    if (activeId == id) activeId = null;
  }

  /// 恢复内置：只清使用中指针，记录保留。
  void restoreBuiltin() {
    activeId = null;
  }

  Map<String, dynamic> toJson() => {
        'activeId': activeId,
        'records': [for (final r in records.values) r.toJson()],
      };

  static CoreSwapLedger fromJson(Map<String, dynamic> v) {
    final ledger = CoreSwapLedger();
    final list = v['records'];
    if (list is List) {
      for (final e in list) {
        if (e is Map) {
          final r = CoreRecord.fromJson(e.cast<String, dynamic>());
          if (r != null) ledger.records[r.id] = r;
        }
      }
    }
    final a = v['activeId']?.toString() ?? '';
    // 指针指向已不存在的记录 = 脏账，清零走内置（不许悬空）
    ledger.activeId =
        (a.isNotEmpty && ledger.records.containsKey(a)) ? a : null;
    return ledger;
  }
}


/// 换核账服务（IO 层）：账面状态机 [CoreSwapLedger] 的持久化、
/// 登记校验链、启动定芯与失败回滚记账。纯账面规则在
/// [CoreSwapLedger]（无 IO、可单测），本类只管文件/存储/探针。
class CoreSwapService {
  CoreSwapService._();

  static final CoreSwapService instance = CoreSwapService._();

  /// 启动日记滚动上限（条）
  static const int journalLimit = 100;

  CoreSwapLedger? _ledger;
  List<CoreJournalEntry>? _journal;

  /// 本次启动已定芯待确认的外部芯（prepareLaunch 选出、
  /// noteLaunchSuccess / noteLaunchFailure 收账后清零）
  CoreRecord? _pendingLaunch;

  /// 本壳桥指纹（FRB `rustContentHash`）：核心兼容的唯一凭据，
  /// 判定层（marketCoreCompatOf）与登记校验链共用同一数值来源。
  int get bridgeHash => RustLib.instance.rustContentHash;

  CoreSwapLedger get ledger => _ledger ??= _readLedger();

  List<CoreJournalEntry> get journal => _journal ??= _readJournal();

  /// 当前使用中的外部芯记录（null = 内置芯）
  CoreRecord? get activeRecord => ledger.active;

  CoreRecord? recordOf(String id) => ledger.records[id];

  CoreSwapLedger _readLedger() {
    try {
      final raw =
          GStorage.setting.get(SettingBoxKey.fanqieCoreLedger)?.toString() ??
              '';
      final map = raw.isEmpty ? null : JsonUtils.parseMap(raw);
      if (map != null) return CoreSwapLedger.fromJson(map);
    } catch (_) {}
    return CoreSwapLedger();
  }

  void _saveLedger() {
    try {
      GStorage.setting.put(
        SettingBoxKey.fanqieCoreLedger,
        JsonUtils.encode(ledger.toJson()),
      );
    } catch (_) {}
  }

  List<CoreJournalEntry> _readJournal() {
    try {
      final raw =
          GStorage.setting.get(SettingBoxKey.fanqieCoreJournal)?.toString() ??
              '';
      final list = raw.isEmpty ? null : JsonUtils.parseList(raw);
      if (list != null) {
        final out = <CoreJournalEntry>[];
        for (final e in list) {
          if (e is Map) {
            final entry = CoreJournalEntry.fromJson(
              e.cast<String, dynamic>(),
            );
            if (entry != null) out.add(entry);
          }
        }
        return out;
      }
    } catch (_) {}
    return [];
  }

  void _appendJournal(
    String event, {
    CoreRecord? record,
    String detail = '',
  }) {
    try {
      final j = journal;
      j.add(
        CoreJournalEntry(
          at: DateTime.now().toIso8601String(),
          event: event,
          coreId: record?.id ?? '',
          name: record?.name ?? '',
          sourceLabel: record?.sourceLabel ?? '',
          detail: detail,
        ),
      );
      while (j.length > journalLimit) {
        j.removeAt(0);
      }
      GStorage.setting.put(
        SettingBoxKey.fanqieCoreJournal,
        JsonUtils.encode([for (final e in j) e.toJson()]),
      );
    } catch (_) {}
  }

  /// 外部芯落盘目录（<support>/backend/cores，与后端运行时同根）
  Future<Directory> coresDir() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}/backend/cores');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<File> fileFor(CoreRecord r) async =>
      File('${(await coresDir()).path}/${r.fileName}');

  /// 记录 id → 落盘文件名（消毒后 + .so；同 id 恒同名，覆盖即更新）
  static String coreFileName(String id) =>
      '${id.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')}.so';

  /// 自报指纹探读：dlopen 候选 .so 直调 FRB 导出的
  /// `frb_get_rust_content_hash`（纯常量函数、不初始化桥）。
  /// 探不到（非 Android / 文件不存在 / 无此导出 / 架构不合）一律
  /// 返回 null——登记链按「不是可识别的番茄核心」拒绝。
  static int? probeCoreFingerprint(String path) {
    if (!Platform.isAndroid) return null;
    ffi.DynamicLibrary? lib;
    try {
      lib = ffi.DynamicLibrary.open(path);
      final fn = lib.lookupFunction<ffi.Int32 Function(), int Function()>(
        'frb_get_rust_content_hash',
      );
      return fn();
    } catch (_) {
      return null;
    } finally {
      try {
        lib?.close();
      } catch (_) {}
    }
  }

  /// 登记一颗外部核心（市场下载与本地导入的唯一入口、同一校验）：
  /// ① [declaredSha256] 声明了必须与文件实算 sha256 逐字合；
  /// ② 自报指纹探读，探不到拒入账；③ 自报须与 [declaredFingerprint]
  /// 声明一致、且与本壳桥指纹一致。全过才落文件（tmp + rename
  /// 原子写）入账并设为使用中（下次启动生效）。[id] 不传时由文件
  /// sha256 派生（本地导入口径：同文件重复导入 = 同记录覆盖）。
  /// 校验不过抛中文原因的 Exception，账面不落任何记录。
  Future<CoreRecord> registerCore({
    required File file,
    String? id,
    required String name,
    String version = '',
    int? declaredFingerprint,
    String? declaredSha256,
    required String source,
    String sourceLabel = '',
  }) async {
    final bytes = await file.readAsBytes();
    final sha = crypto.sha256.convert(bytes).toString();
    if (declaredSha256 != null &&
        declaredSha256.isNotEmpty &&
        declaredSha256.toLowerCase() != sha) {
      throw Exception('核心文件校验失败（sha256 不符，文件可能被篡改），已放弃装入');
    }
    final fp = probeCoreFingerprint(file.path);
    if (fp == null) {
      throw Exception('无法识别这个核心文件（探不到桥指纹），不是可用的番茄核心');
    }
    if (declaredFingerprint != null && fp != declaredFingerprint) {
      throw Exception(
        '核心自报指纹（$fp）与登记声明（$declaredFingerprint）不一致，已拒绝装入',
      );
    }
    if (fp != bridgeHash) {
      throw Exception('核心指纹（$fp）与本机桥指纹（$bridgeHash）不一致，装上也调不通，已拒绝装入');
    }
    final coreId = (id == null || id.isEmpty)
        ? 'import-${sha.substring(0, 16)}'
        : id;
    final dir = await coresDir();
    final fileName = coreFileName(coreId);
    final tmp = File('${dir.path}/$fileName.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename('${dir.path}/$fileName');
    final record = CoreRecord(
      id: coreId,
      name: name,
      version: version,
      fingerprint: fp,
      sha256: sha,
      size: bytes.length,
      source: source,
      sourceLabel: sourceLabel,
      fileName: fileName,
      installedAt: DateTime.now().toIso8601String(),
    );
    ledger.upsert(record);
    final err = ledger.activate(coreId, bridgeHash: bridgeHash);
    _saveLedger();
    _appendJournal(
      'install',
      record: record,
      detail: err == null ? '已装入并设为使用中（下次启动生效）' : '已装入；设为使用中未成：$err',
    );
    if (err != null) throw Exception(err);
    return record;
  }

  /// 启动定芯（BackendService 启动链调用）：使用中芯文件先复核
  /// （在位＋长度＋sha256），不过当场标坏＋日记 rollback＋本回走
  /// 内置；合格才把路径交给加载层。返回本次选用的外部芯记录
  /// （null = 内置）。全程吞异常回落内置——账面问题不许开不了机。
  Future<CoreRecord?> prepareLaunch() async {
    try {
      final cand = ledger.launchCandidate();
      if (cand == null) {
        RustBackendTransport.externalCoreLibraryPath = null;
        return null;
      }
      final f = await fileFor(cand);
      var ok = await f.exists() && (await f.length()) == cand.size;
      if (ok && cand.sha256.isNotEmpty) {
        final digest = crypto.sha256.convert(await f.readAsBytes()).toString();
        ok = digest == cand.sha256;
      }
      if (!ok) {
        ledger.markFailed(cand.id, '启动前复核未过（文件缺失或已损坏）');
        _saveLedger();
        _appendJournal(
          'rollback',
          record: cand,
          detail: '启动前复核未过，已回滚内置核心',
        );
        RustBackendTransport.externalCoreLibraryPath = null;
        return null;
      }
      RustBackendTransport.externalCoreLibraryPath = f.path;
      _pendingLaunch = cand;
      return cand;
    } catch (_) {
      try {
        RustBackendTransport.externalCoreLibraryPath = null;
      } catch (_) {}
      return null;
    }
  }

  /// 启动成功记账（boot 日记：用哪颗芯＋来源，或内置）
  void noteLaunchSuccess() {
    final p = _pendingLaunch;
    _pendingLaunch = null;
    _appendJournal(
      'boot',
      record: p,
      detail: p == null ? '使用内置核心启动' : '使用外部核心启动（来源：${p.sourceLabel}）',
    );
  }

  /// 启动失败记账：待确认的外部芯标坏隔离＋rollback 日记＋清
  /// 加载层路径。返回 true = 失败发生在桥初始化阶段（桥未装上、
  /// 半成品态已被 ensureRuntime 既有复位路径清掉），调用方可同回
  /// 以内置芯重试一次；false = 桥已装上（进程内不可换库），本回
  /// 抛错、回滚下回启动生效。
  bool noteLaunchFailure(Object error) {
    final p = _pendingLaunch;
    _pendingLaunch = null;
    if (p != null) {
      ledger.markFailed(p.id, '启动失败：$error');
      _saveLedger();
      _appendJournal(
        'rollback',
        record: p,
        detail: '启动失败，已标记不可用并回滚内置核心',
      );
    }
    try {
      RustBackendTransport.externalCoreLibraryPath = null;
    } catch (_) {}
    return !RustLib.instance.initialized;
  }

  /// 恢复内置核心：只清使用中指针（下次启动生效），记录保留
  /// 可再切换回来。
  void restoreBuiltin() {
    ledger.restoreBuiltin();
    _saveLedger();
    _appendJournal('restore', detail: '已恢复内置核心（下次启动生效，外部核心记录保留）');
  }

  /// 把已登记记录切换为使用中（下次启动生效）。成功返回 null，
  /// 失败返回中文原因（账面不动）。
  String? activateRecord(String id) {
    final err = ledger.activate(id, bridgeHash: bridgeHash);
    if (err == null) {
      _saveLedger();
      _appendJournal(
        'activate',
        record: ledger.records[id],
        detail: '已切换为使用中（下次启动生效）',
      );
    }
    return err;
  }
}
