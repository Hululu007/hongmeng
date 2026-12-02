/// 网盘管理（ds.netdisks）账号存储——实验室「网盘管理」页与配置助手
/// 网盘区（ds.netdisks 桥）读写同一份数据的单一事实源。
///
/// 存储分工：
/// - 非敏感元数据（id/name/type/url/user/root/开关项）以 JSON 存
///   SharedPreferences（键 [_accountsKey]）；
/// - 密码 / 令牌经五家网盘同一份 CloudCredentialStore 混淆存储
///   （providerId = `netdisk_<账号id>`，fields = {pass, token}），
///   只写不读：本 store 对外只提供 hasPass 事实与 passMasked 投影，
///   明文只在连通性测试与成站 ext 组装时按需取出（见 secretsOf）。
///
/// 账号增删改 / 启停后统一触发成站对账（NetdiskStationSync）。
library;

import 'dart:async';

import 'package:collection/collection.dart';
import 'package:ds_player/services/drive/cloud_credential_store.dart';
import 'package:ds_player/services/drive/cloud_drive_factory.dart';
import 'package:ds_player/utils/json_utils.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'netdisk_account.dart';
import 'netdisk_tester.dart';

class NetdiskStore extends GetxService {
  static NetdiskStore get instance => Get.find<NetdiskStore>();

  /// 全部账号（元数据；密码不在其中）。
  final accounts = <NetdiskAccount>[].obs;

  /// 有密码的账号 id 集（passMasked 投影依据；凭据只写不读，此集是
  /// 加载时逐个探 CloudCredentialStore 得到的唯一「有无」事实）。
  final _passIds = <String>{};

  /// 连通性测试器（单测可替换为假实现，见 web_netdisks_bridge_test）。
  NetdiskTester tester = NetdiskTester();

  /// 成站对账钩子（端口）：由 NetdiskStationSync.bind() 在 main 装配段
  /// 绑定——store 在领域层不反向依赖成站实现（成站要摸站点表/py 装载，
  /// 依赖方向由装配点收口，与仓库分层端口规矩一致）。未绑定时账号
  /// 增删改只落数据、不动站表（单测/无壳环境即此形态）。
  static Future<void> Function(NetdiskStore store)? stationSyncHook;

  static const _accountsKey = 'netdisks_accounts_v1';
  static String _credId(String accountId) => 'netdisk_$accountId';

  final _ready = Completer<void>();
  bool _seeded = false;

  /// 首载完成（桥/页面可 await，避免载入前读到空表）。
  Future<void> get ready => _ready.future;

  @override
  void onInit() {
    super.onInit();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_seeded) return;
      final raw = prefs.getString(_accountsKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = JsonUtils.parse(raw);
        if (decoded is List) {
          accounts.assignAll([
            for (final e in decoded)
              if (e is Map)
                NetdiskAccount.fromJson(Map<String, dynamic>.from(e)),
          ]);
        }
      }
      final cred = await CloudDriveFactory.credentialStore();
      if (_seeded) return;
      for (final a in accounts) {
        final c = cred.load(_credId(a.id));
        if (c != null && (c.fields['pass']?.isNotEmpty ?? false)) {
          _passIds.add(a.id);
        }
      }
    } catch (e) {
      debugPrint('[netdisks] load failed: $e');
    } finally {
      if (!_ready.isCompleted) _ready.complete();
    }
    _syncStations();
  }

  Future<void> _persistMetadata() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _accountsKey,
      JsonUtils.encode([for (final a in accounts) a.toJson()]),
    );
  }

  /// 取账号凭据明文（仅测试连接与成站 ext 组装两个消费点；不进日志、
  /// 不回桥面）。无凭据回空串对。
  Future<({String pass, String token})> secretsOf(String id) async {
    final cred = await CloudDriveFactory.credentialStore();
    final c = cred.load(_credId(id));
    return (
      pass: c?.fields['pass'] ?? '',
      token: c?.fields['token'] ?? '',
    );
  }

  bool hasPass(String id) => _passIds.contains(id);

  /// 有密码的账号 id 集只读视图（桥 list 组装 passMasked 投影用）。
  Set<String> get passIds => Set.unmodifiable(_passIds);

  NetdiskAccount? byId(String id) =>
      accounts.firstWhereOrNull((a) => a.id == id);

  /// 新增账号：凭据非空才落凭据存储（都空则清掉同 id 残留）。
  Future<NetdiskAccount> add({
    required String type,
    required String name,
    required String url,
    String user = '',
    String pass = '',
    String token = '',
    String root = '/',
    bool insecure = true,
    int timeoutSec = 30,
    bool showAll = false,
  }) async {
    final account = NetdiskAccount(
      id: 'nd${DateTime.now().millisecondsSinceEpoch}',
      name: name,
      type: type,
      url: url,
      user: user,
      root: root.isEmpty ? '/' : root,
      insecure: insecure,
      timeoutSec: timeoutSec,
      showAll: showAll,
    );
    accounts.add(account);
    await _saveSecrets(account.id, pass: pass, token: token);
    await _persistMetadata();
    _syncStations();
    return account;
  }

  /// 编辑账号元数据；pass/token 传 null = 保持原凭据不动（凭据只写
  /// 不读，编辑表单留空即不改），传非空 = 覆盖对应字段。
  Future<void> update(
    String id, {
    String? name,
    String? type,
    String? url,
    String? user,
    String? root,
    bool? insecure,
    int? timeoutSec,
    bool? showAll,
    String? pass,
    String? token,
  }) async {
    final a = byId(id);
    if (a == null) return;
    if (name != null) a.name = name;
    if (type != null && NetdiskAccount.types.contains(type)) a.type = type;
    if (url != null) a.url = url;
    if (user != null) a.user = user;
    if (root != null) a.root = root.isEmpty ? '/' : root;
    if (insecure != null) a.insecure = insecure;
    if (timeoutSec != null) a.timeoutSec = timeoutSec;
    if (showAll != null) a.showAll = showAll;
    if (pass != null || token != null) {
      final cur = await secretsOf(id);
      await _saveSecrets(
        id,
        pass: pass ?? cur.pass,
        token: token ?? cur.token,
      );
    }
    await _persistMetadata();
    accounts.refresh();
    _syncStations();
  }

  Future<void> _saveSecrets(
    String id, {
    required String pass,
    required String token,
  }) async {
    final cred = await CloudDriveFactory.credentialStore();
    if (pass.isEmpty && token.isEmpty) {
      await cred.clear(_credId(id));
      _passIds.remove(id);
      return;
    }
    await cred.save(
      _credId(id),
      CloudCredentials(
        fields: {'pass': pass, 'token': token},
        savedAtMs: DateTime.now().millisecondsSinceEpoch(),
      ),
    );
    if (pass.isNotEmpty) {
      _passIds.add(id);
    } else {
      _passIds.remove(id);
    }
  }

  /// 启停账号（桥 toggle 与管理页开关共用）；停用即下线其站点。
  Future<void> setEnabled(String id, bool want) async {
    final a = byId(id);
    if (a == null || a.enabled == want) return;
    a.enabled = want;
    await _persistMetadata();
    accounts.refresh();
    _syncStations();
  }

  /// 删账号：凭据一并清除，其站点由成站对账连带移除（与官方配置
  /// 助手删除确认文案一致——「会一并移除对应的网盘站点」）。
  Future<void> remove(String id) async {
    accounts.removeWhere((a) => a.id == id);
    _passIds.remove(id);
    final cred = await CloudDriveFactory.credentialStore();
    await cred.clear(_credId(id));
    await _persistMetadata();
    _syncStations();
  }

  /// 单账号连通性重测（桥 test 与管理页共用）。
  Future<NetdiskTestResult> test(String id) async {
    final a = byId(id);
    if (a == null) {
      return const NetdiskTestResult(
        ok: false,
        message: '网盘账号不存在',
        count: 0,
        ms: 0,
      );
    }
    final s = await secretsOf(id);
    return tester.test(a, pass: s.pass, token: s.token);
  }

  /// 成站对账外触发点（外观 showNetdiskTab 开关变更时调）。
  void resyncStations() => _syncStations();

  void _syncStations() {
    final hook = stationSyncHook;
    if (hook != null) unawaited(hook(this));
  }

  /// 单测播种：直接置入账号表，跳过磁盘加载（onInit 的 _load 见
  /// _seeded 即让路）。
  @visibleForTesting
  void seedForTest(List<NetdiskAccount> seed, {Set<String> passIds = const {}}) {
    _seeded = true;
    accounts.assignAll(seed);
    _passIds
      ..clear()
      ..addAll(passIds);
    if (!_ready.isCompleted) _ready.complete();
  }
}
