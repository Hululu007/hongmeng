import '../hiker_plugin/hiker_consumption.dart';
import '../hiker_plugin/hiker_store.dart';
import '../miniapp/mini_app_host.dart';
import '../miniapp/mini_app_pack_account.dart';
import 'transform_pack.dart';
import 'transform_sub_ecosystem.dart';

/// miniapp 子生态消费件（J8 宿主 S4）：把宿主露出面对齐到
/// 生效包的分账。
///
/// - 包声明带 miniapp（或就是内置包）→ 露出面启用、分账
///   切到该包：该包名下装的应用可见可开，别账的只隔离
///   （不显示、运行时拒启），一概不删；
/// - 包没声明 → 露出面收起：列表页给收起态、运行时一律
///   拒启，账与数据原样躺着，切回带 miniapp 的包即恢复；
/// - 换账先停旧账在跑实例：旧形态的应用不许在新形态下
///   继续跑（实例是进程内服务，停掉不伤任何盘上状态）。
class MiniAppSubEcosystemConsumer implements TransformSubEcosystemConsumer {
  MiniAppSubEcosystemConsumer({MiniAppHost? host, this.stopAllOverride})
    : _host = host ?? MiniAppHost.shared;

  final MiniAppHost _host;

  /// 测试注入口：替换「停掉全部在跑实例」动作（默认走宿主
  /// 运行时的 stopAll）。
  final Future<void> Function()? stopAllOverride;

  @override
  String get ecosystemId => 'miniapp';

  @override
  Future<void> applyForPack(TransformPackManifest pack) async {
    final carried = pack.isBuiltin || pack.subEcosystems.contains(ecosystemId);
    final prevPackId = MiniAppPackAccountRuntime.activePackId.value;
    final prevCarried = MiniAppPackAccountRuntime.ecosystemCarried.value;
    if (prevPackId == pack.id && prevCarried == carried) return;
    if (prevPackId != pack.id) {
      final stopAll = stopAllOverride;
      if (stopAll != null) {
        await stopAll();
      } else {
        await _host.runtime.stopAll();
      }
    }
    MiniAppPackAccountRuntime.activePackId.value = pack.id;
    MiniAppPackAccountRuntime.ecosystemCarried.value = carried;
  }

  @override
  String describeState() {
    final packId = MiniAppPackAccountRuntime.activePackId.value;
    final carried = MiniAppPackAccountRuntime.ecosystemCarried.value;
    return carried
        ? '小程序：已启用，当前分账＝「$packId」（别账应用隔离中）'
        : '小程序：当前包未带此子生态，露出面已收起（应用与数据保留）';
  }
}

/// hiker 子生态消费件：把海阔规则消费形态对齐到生效包。
///
/// 跨线共同下限（见 hiker_consumption.dart）：包声明带
/// hiker → runner 基线形态（规则只在运行面内跑、不建站）；
/// 包没声明（含恢复内置）→ 回壳默认（建站）。形态落定后
/// 按现账重同步一次站行：runner 下残留站行摘除、建站下
/// 按账重建——规则账与文件全程不动。
class HikerSubEcosystemConsumer implements TransformSubEcosystemConsumer {
  HikerSubEcosystemConsumer({this.resyncSitesOverride});

  /// 测试注入口：替换「按现账重同步站行」动作（默认走
  /// HikerStore.instance.syncIntoSites）。
  final Future<void> Function()? resyncSitesOverride;

  @override
  String get ecosystemId => 'hiker';

  @override
  Future<void> applyForPack(TransformPackManifest pack) async {
    final target = pack.subEcosystems.contains(ecosystemId)
        ? HikerConsumptionForm.runner
        : HikerConsumption.shellDefault;
    if (HikerConsumption.form.value == target) return;
    HikerConsumption.form.value = target;
    final resync = resyncSitesOverride;
    if (resync != null) {
      await resync();
    } else {
      await HikerStore.instance.syncIntoSites();
    }
  }

  @override
  String describeState() {
    return HikerConsumption.form.value == HikerConsumptionForm.runner
        ? '海阔：runner 内运行（规则不进片库站点列表）'
        : '海阔：建站（规则在片库站点列表建站，壳默认形态）';
  }
}
