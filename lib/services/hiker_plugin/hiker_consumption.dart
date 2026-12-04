import 'package:flutter/foundation.dart';

/// 海阔规则消费形态（跨线对齐口径，2026-12-04 游戏版线回函）。
///
/// 规则消费形态（runner 内运行 / 装规则后在片库站点列表
/// 建站 / 两者并行）是产品决策，用户未裁；两边先按共同
/// 下限对齐：
/// - **runner 内运行**是变身包携带的基线形态：包声明带
///   hiker 子生态时，其规则只在海阔运行面内跑，不进片库
///   站点列表；
/// - 本壳现行的**建站**形态保留，但必须可摘除地分层：
///   建站与否只由本文件的形态门在 HikerStore 的唯一收口点
///   （_applyRowsToSites）决定，与宿主本体、与变身挂接层
///   解耦——摘掉那一行门，行为回到全量建站；形态切换只
///   影响站行建/摘，规则账与规则文件一概不动（只隔离
///   不删除），切回来按账重建站行。
enum HikerConsumptionForm {
  /// 只在海阔运行面内运行，不建站。
  runner,

  /// 登记后在片库站点列表建站（本壳现行形态）。
  siteBuilding,
}

/// 消费形态的进程内状态。壳默认＝建站（现行行为逐字不变）；
/// 变身语境下由子生态消费件按生效包推进：包声明 hiker →
/// runner 基线；包没声明（含恢复内置）→ 回壳默认。
abstract final class HikerConsumption {
  /// 壳默认形态（无变身包声明介入时的形态）。
  static const HikerConsumptionForm shellDefault =
      HikerConsumptionForm.siteBuilding;

  static final ValueNotifier<HikerConsumptionForm> form =
      ValueNotifier<HikerConsumptionForm>(shellDefault);

  /// 建站层开关：HikerStore 的唯一收口点只问这一处。
  static bool get buildSitesEnabled =>
      form.value == HikerConsumptionForm.siteBuilding;
}
