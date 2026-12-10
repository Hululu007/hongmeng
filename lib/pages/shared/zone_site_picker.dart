import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/shared/site_picker_sheet.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/utils/site_zone.dart';

/// 按区域打开选站弹层（多源合映「源按区分显示」批，规格单第三之二节）：
/// 在 [showSitePicker] 之上收口两条定版口径，各选源入口共用，不许
/// 入口自拼过滤——
/// 1. **按区过滤**：弹层只出 [zone] 区域的源（判据 site_zone 单点），
///    [also] 是额外作用域（自定义 tab 等），与区域过滤叠加（交集）；
/// 2. **空区不弹**：区域（∩作用域）内无可切源时不弹列表，只给一句
///    轻提示——与 DS 现行「动作无结果给 toast」的交互惯例一致（如
///    换源未找到同名时的 toast），不静默吞掉点击。
///
/// 基集与弹层同口径：SiteController.activeSites（禁用源全入口不可见）。
/// 返回 null 涵盖「空区未弹」与「用户取消」，调用方按未选处理即可。
Future<T4Site?> showZoneSitePicker(
  BuildContext context, {
  required SiteZone zone,
  bool applyCurrent = true,
  String title = '选择片源',
  String? currentSiteKey,
  bool Function(T4Site)? also,
  String? scopeLabel,
}) async {
  final candidates = sitesInZone(
    SiteController.to.activeSites,
    zone,
    also: also,
  );
  if (candidates.isEmpty) {
    SmartDialog.showToast('该区域暂无可用源');
    return null;
  }
  return showSitePicker(
    context,
    applyCurrent: applyCurrent,
    title: title,
    currentSiteKey: currentSiteKey,
    filter: (s) => siteInZone(s, zone) && (also == null || also(s)),
    scopeLabel: scopeLabel ?? siteZoneLabel(zone),
  );
}
