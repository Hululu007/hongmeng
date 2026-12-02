import 'dart:async' show unawaited;
import 'dart:convert' show utf8;
import 'dart:typed_data';

import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/services/hiker_plugin/hiker_rule.dart';
import 'package:ds_player/services/hiker_plugin/hiker_store.dart';
import 'package:ds_player/services/idj_plugin/idj_store.dart';
import 'package:ds_player/services/legado/legado_store.dart';
import 'package:ds_player/services/plugin_market/fxp_market.dart';
import 'package:ds_player/utils/json_utils.dart';

import 'fxp_loader.dart';
import 'fxp_package.dart';
import 'idj_pending_store.dart';

/// 泛化 intake 服务（鸿蒙规格单第七节，地基批件4 的 Dart 消费端）：
/// 原生 ImportGate 内容嗅探命中 .exe/.idjplugin 后转发主任务，字节经
/// com.hongmeng/py_plugin 通道到达 PyIncomingService——它在原有 .py
/// 路之前先问本服务：命中插件包由本服务消费，未命中回落 DS 原有
/// 导入路（py/js/json 等行为不回归）。
///
/// 分发口径（按内容嗅探不信后缀，与原生 pluginKindOf 同规则）：
/// - FXPK 魔数 → .exe 站点包：确认框 → [FxpLoader] 安装链；
/// - .idjplugin 后缀 + JSON 骨架（{ 开头且含 "manifest"/"files"）→
///   只登记入 [IdjPendingStore] 待装账，正式安装在插件中心 idj
///   区段消费（鸿蒙 idj 批，2026-12-01），回执告知用户已收下；
/// - JSON 文本含 "bookSourceName" 与 "bookSourceUrl" 双键 →
///   legado 阅读书源：交 [LegadoStore] 导入（鸿蒙 legado 批，
///   2026-12-01；TVBox 配置 JSON 无此双键，不误吞原配置导入路）；
/// - JSON 单对象命中海阔规则骨架（title + find_rule/searchFind/
///   detail_find_rule 任一，见 isHikerRuleMap）→ 海阔规则：交
///   [HikerStore] 直导进引擎账（鸿蒙海阔批，2026-12-01；与
///   legado/idj/TVBox 配置骨架互斥，不误吞）；
/// - 其余 → 返回 false，调用方走原路。
///
/// 本服务同时是装载器的启动对账触发点：onInit 微任务跑一次
/// [FxpLoader.syncIntoSites]（落盘账为准重建/清理插件站行），并
/// 跑 [LegadoStore.syncIntoSites] 对账书源站行、跑
/// [IdjPluginStore.syncIntoSites] 对账 idj 插件站行；市场批起
/// 同点位再挂 [FxpMarket.autoUpdateInstalled] 静默对账新版
/// （已装包在仓库有更高版时静默覆盖装，全程无界面文案、不
/// 新造轮询）。
class PluginIntakeService extends GetxService {
  @override
  void onInit() {
    super.onInit();
    unawaited(
      FxpLoader.instance
          .syncIntoSites()
          .catchError((_) {})
          // 海阔对账恒在 fxp 对账之后：fxp 的透视锁定集是全量
          // 替换口径，海阔走合并法，串行保证海阔成人键不被冲掉；
          // fxpAlive 验 fxp 来源规则的包还在不在（外部删包目录
          // 时引擎账连带摘除）。
          .then((_) => HikerStore.instance.syncIntoSites(
                fxpAlive: (pluginId) async =>
                    await FxpLoader.instance.readAccount(pluginId) != null,
              ).catchError((_) {})),
    );
    unawaited(
      LegadoStore.instance.syncIntoSites().catchError((_) {}),
    );
    unawaited(
      IdjPluginStore.instance.syncIntoSites().catchError((_) {}),
    );
    unawaited(
      FxpMarket.instance
          .autoUpdateInstalled()
          .then((_) {})
          .catchError((_) {}),
    );
  }

  /// 内容嗅探（纯函数，可单测）：命中返回 'exe' / 'idj' /
  /// 'legado' / 'hiker'，否则 null。
  static String? sniff(String name, List<int> bytes) {
    if (bytes.length >= 4 &&
        bytes[0] == fxpMagic[0] &&
        bytes[1] == fxpMagic[1] &&
        bytes[2] == fxpMagic[2] &&
        bytes[3] == fxpMagic[3]) {
      return 'exe';
    }
    if (name.toLowerCase().endsWith('.idjplugin') && bytes.isNotEmpty) {
      final head = utf8
          .decode(bytes.sublist(0, bytes.length > 4096 ? 4096 : bytes.length),
              allowMalformed: true)
          .trimLeft();
      if (head.startsWith('{') &&
          head.contains('"manifest"') &&
          head.contains('"files"')) {
        return 'idj';
      }
    }
    // legado 书源：JSON 对象/数组且含书源双键（全文解码——字节已
    // 由传入链整载入内存，不额外落盘）。
    if (bytes.isNotEmpty) {
      final head = utf8.decode(bytes, allowMalformed: true).trimLeft();
      if ((head.startsWith('{') || head.startsWith('[')) &&
          head.contains('"bookSourceName"') &&
          head.contains('"bookSourceUrl"')) {
        return 'legado';
      }
      // 海阔规则：JSON 单对象 + 骨架判定（全文解析——isHikerRuleMap
      // 已排除 legado/idj/TVBox 配置骨架，数组形态不收）。
      if (head.startsWith('{')) {
        try {
          final decoded = JsonUtils.parse(head);
          if (decoded is Map && isHikerRuleMap(decoded)) return 'hiker';
        } catch (_) {
          // 解析失败不是海阔规则，回落原路。
        }
      }
    }
    return null;
  }

  // 安装确认/执行守卫（同 PyIncomingService 口径，防重复弹框）
  static bool _inFlight = false;

  /// 消费一个外部传入文件：是插件包则处理并返回 true；不是则返回
  /// false（调用方回落原有导入路）。
  static Future<bool> handleIncoming(String name, Uint8List bytes) async {
    final kind = sniff(name, bytes);
    if (kind == null) return false;
    if (kind == 'idj') {
      try {
        final entry = await IdjPendingStore.register(name, bytes);
        SmartDialog.showToast('已收下 JS 插件「${entry.name}」，将在后续版本启用');
      } catch (_) {
        SmartDialog.showToast('JS 插件「$name」登记失败，请稍后重试');
      }
      return true;
    }
    if (kind == 'legado') {
      try {
        final outcome = await LegadoStore.instance.importFromJsonText(
          utf8.decode(bytes, allowMalformed: true),
        );
        final parts = <String>[
          '已导入书源 ${outcome.usable} 个',
          if (outcome.updated.isNotEmpty) '更新 ${outcome.updated.length} 个',
          if (outcome.skipped.isNotEmpty) '跳过 ${outcome.skipped.length} 个',
        ];
        SmartDialog.showToast(parts.join('，'));
      } on StateError catch (e) {
        SmartDialog.showToast(e.message);
      } catch (_) {
        SmartDialog.showToast('书源「$name」导入失败，请稍后重试');
      }
      return true;
    }
    if (kind == 'hiker') {
      try {
        final row = await HikerStore.instance.importFromJsonText(
          utf8.decode(bytes, allowMalformed: true),
        );
        SmartDialog.showToast('已导入海阔规则「${row.title}」');
      } on StateError catch (e) {
        SmartDialog.showToast(e.message);
      } catch (_) {
        SmartDialog.showToast('海阔规则「$name」导入失败，请稍后重试');
      }
      return true;
    }
    // exe：确认 → 安装
    if (_inFlight) return true;
    _inFlight = true;
    try {
      await _confirmAndInstallExe(name, bytes);
    } finally {
      _inFlight = false;
    }
    return true;
  }

  static Future<void> _confirmAndInstallExe(
    String name,
    Uint8List bytes,
  ) async {
    // 只读头拿展示信息（失败不拦：安装链会给正式中文原因）
    FxpManifest? peeked;
    try {
      peeked = peekFxpManifest(bytes);
    } catch (_) {
      peeked = null;
    }
    final sizeText = _humanSize(bytes.length);
    final isModule = (peeked?.moduleId.isNotEmpty ?? false);
    // 模块包确认文案按模块分：演员库入口在导航、海阔入口在插件
    // 中心模块区，文案必须指对地方（不能把海阔也说成导航）。
    final moduleSentence = peeked == null || !isModule
        ? ''
        : peeked.moduleId == 'actress'
            ? '包含演员库模块${peeked.stations.isNotEmpty ? '与 ${peeked.stations.length} 个站' : ''}，装上后入口会出现在导航里'
            : '包含模块「${peeked.name}」${peeked.stations.isNotEmpty ? '与 ${peeked.stations.length} 个站' : ''}，装上后入口会出现在插件中心';
    final desc = peeked != null
        ? '「${peeked.name}」v${peeked.version}（$sizeText）\n'
            '${isModule ? moduleSentence : peeked.hikerFile.isNotEmpty ? '包含 1 个海阔规则${peeked.stations.isNotEmpty ? '与 ${peeked.stations.length} 个站' : ''}' : '包含 ${peeked.stations.length} 个站'}，是否安装？'
        : '「$name」（$sizeText）\n是否按站点插件包安装？';
    final ok = await SmartDialog.show<bool>(
      builder: (ctx) => AlertDialog(
        title: Text(isModule ? '检测到模块插件包' : '检测到站点插件包',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        content: Text(desc, style: const TextStyle(fontSize: 13, height: 1.5)),
        actions: [
          TextButton(
            onPressed: () =>
                SmartDialog.dismiss(status: SmartStatus.dialog, result: false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () =>
                SmartDialog.dismiss(status: SmartStatus.dialog, result: true),
            child: const Text('安装'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final result = await FxpLoader.instance.installFromBytes(bytes);
      if (result.modules.isNotEmpty) {
        final m = result.modules.first;
        SmartDialog.showToast(
          m.moduleId == 'actress'
              ? '已安装模块「${m.name}」，入口已出现在导航里'
              : '已安装模块「${m.name}」，入口已出现在插件中心',
        );
      } else if (result.account.stationCount == 0 &&
          result.hikers.isNotEmpty) {
        SmartDialog.showToast(
          '已安装海阔规则「${result.hikers.first.title}」',
        );
      } else {
        SmartDialog.showToast(
          '已安装插件「${result.account.name}」，共 ${result.account.stationCount} 个站',
        );
      }
    } on FormatException catch (e) {
      SmartDialog.showToast(e.message);
    } catch (_) {
      SmartDialog.showToast('插件包安装失败，请稍后重试');
    }
  }

  static String _humanSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}
