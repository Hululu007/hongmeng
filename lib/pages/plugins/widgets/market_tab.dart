import 'dart:async' show unawaited;
import 'dart:io' show Platform;

import 'package:collection/collection.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:ds_player/common/constants.dart';
import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/common/t4_image.dart';
import 'package:ds_player/common/widgets/clearable_text_field.dart';
import 'package:ds_player/common/widgets/confirm.dart';
import 'package:ds_player/pages/common/focus/ds_focus_box.dart';
import 'package:ds_player/pages/common/focus/ds_focusable.dart';
import 'package:ds_player/pages/actress/actress_db_intake_flow.dart';
import 'package:ds_player/pages/actress/actress_import_presenter.dart';
import 'package:ds_player/pages/live/live_page.dart';
import 'package:ds_player/pages/plugins/widgets/plugin_search_bar.dart';
import 'package:ds_player/pages/plugins/widgets/xp_download_dialog.dart';
import 'package:ds_player/services/fanqie/core_swap_service.dart';
import 'package:ds_player/services/fxp_plugin/fxp_loader.dart';
import 'package:ds_player/services/player/kernel_plugin.dart';
import 'package:ds_player/services/binary_plugin/service_manager.dart';
import 'package:ds_player/services/plugin_market/download_progress.dart';
import 'package:ds_player/services/plugin_market/fxp_market.dart';
import 'package:ds_player/services/plugin_market/market_manager.dart';
import 'package:ds_player/services/plugin_market/market_model.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 插件中心「市场」Tab（docs/plugin/PLUGIN-MARKET-DESIGN.md §七）：
/// 摘要条（N 市场 · M 插件 · K 可更新 + 管理）+ 过滤 chips + 归并条目卡 +
/// 详情/添加/管理三弹层。安装走 MarketManager（import 静默 / apk 系统安装）。
class MarketTab extends StatefulWidget {
  const MarketTab({super.key});

  @override
  State<MarketTab> createState() => _MarketTabState();
}

class _MarketTabState extends State<MarketTab> {
  bool _loading = true;
  String _filter = 'all'; // all / update / installed / notinst
  // 类别默认选中：DS 原口径是「环境」（2026-09-20 拍板，其官方市场
  // 主体是引擎/运行时）；多源合映预置市场已换我们仓库（主体是四档 .exe
  // 条目），默认落「全部」，避免首开市场停在空的环境档（2026-12-01
  // 市场接线批）
  String _category = 'all'; // all / env（环境）/ app（应用）/ site（站点插件）/ book（小说源）/ audio（听书源）/ comic（漫画源）/ live（直播）/ hiker（海阔规则）/ core（核心）

  /// 搜索词（2026-10-13 三 tab 统一搜索；与类别/安装态 chips 叠加过滤）。
  /// 搜索框默认收起（横幅放大镜按钮唤出，2026-10-13 用户拍板）
  String _kw = '';
  bool _searchOpen = false;

  /// 「只看能装」开关（2026-12-03 兼容标记口径）：默认关 = 全部条目
  /// 可浏览、靠圆点区分；开 = 只留绿点条目（已装豁免）。
  bool _onlyUsable = false;

  @override
  void initState() {
    super.initState();
    _refresh(initial: true);
    MarketManager.installedSignal.addListener(_onInstalled);
    // 索引/来源变化（AppBar 刷新直调 refreshAll、添加/编辑市场后）自动重建，
    // 不依赖本 Tab 的 scope（UiActions 供自动化，直调走服务层+本监听）
    MarketManager.cacheSignal.addListener(_onInstalled);
  }

  @override
  void dispose() {
    MarketManager.installedSignal.removeListener(_onInstalled);
    MarketManager.cacheSignal.removeListener(_onInstalled);
    UiActions.unbindOwner('market');
    super.dispose();
  }

  void _onInstalled() {
    if (mounted) setState(() {});
  }

  Future<void> _refresh({bool initial = false, bool silent = false}) async {
    // 进 Tab（initial）只展示缓存索引（ensureLoaded 本地回填 + probeLocal
    // 本地探测，零网络）——重拉仅由手动触发（AppBar 刷新按钮 / 下拉刷新），
    // 否则每次进页都等全市场网络拉取，巨慢（用户拍板 2026-09-16）。
    // 例外（2026-09-19 拍板）：缓存为空时自动拉一次——首次安装缓存为空
    // 进市场显示空列表酷似 bug；有缓存仍走零网络快速路径不受影响。
    if (!initial && !silent) setState(() => _loading = true);
    await MarketManager.ensureLoaded();
    if (mounted) setState(() {});
    if (!initial) {
      final fails = await MarketManager.refreshAll();
      if (fails > 0 && mounted) {
        SmartDialog.showToast('$fails 个市场拉取失败，已展示缓存索引');
      }
    } else if (MarketManager.sources.isNotEmpty &&
        MarketManager.merged().isEmpty) {
      setState(() => _loading = true);
      final fails = await MarketManager.refreshAll();
      if (mounted) setState(() {});
      if (fails > 0 && mounted) {
        SmartDialog.showToast('$fails 个市场拉取失败，可下拉刷新重试');
      }
    }
    await MarketManager.probeLocal();
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final merged = MarketManager.merged();
    final sources = MarketManager.sources;
    final byId = {for (final m in merged) m.id: m};
    // 核心段（市场核心段）：与插件段分开归并/分开列表，类别切到
    // 「核心」时整表换核心卡（摘要条/搜索/安装态过滤/只看能装复用）
    final cores = MarketManager.mergedCores();
    final coreMode = _category == 'core';
    final shownCores = cores.where((c) {
      final rec = MarketManager.coreRecordOf(c.id);
      final installed = rec != null;
      if (_onlyUsable &&
          !installed &&
          !MarketManager.coreCompatOf(c.best.entry).usable) {
        return false;
      }
      if (_kw.isNotEmpty) {
        final kw = _kw.toLowerCase();
        final hit = c.name.toLowerCase().contains(kw) ||
            c.id.toLowerCase().contains(kw);
        if (!hit) return false;
      }
      final up = installed && c.hasUpdate(rec?.version ?? '');
      return switch (_filter) {
        'update' => up,
        'installed' => installed,
        'notinst' => !installed,
        _ => true,
      };
    }).toList();
    // 可见性（2026-12-03 兼容标记口径，用户定版「区分＋标记、不是
    // 下架」）：不适配条目不再默认隐藏——全部条目可浏览，靠卡片圆点
    // 区分（能用绿 / 不能用红 + 原因），装时拦截说明。原「全部架构」
    // 平台+架构预过滤（MARKET-PLATFORM-ADAPT-DESIGN §4.1）与此口径
    // 冲突，废止（Pref 键保留兼容、UI 摘除）；「只看能装」打开时才
    // 过滤红点条目，已装条目豁免（防卸载入口不可达）。
    final visible = _onlyUsable
        ? merged
            .where((m) =>
                _localState(m.id, byId).$2 || _compatOf(m.best.entry).usable)
            .toList()
        : merged;
    final upCount = visible.where((m) => _localState(m.id, byId).$3).length;
    UiActions.bindScope('market', {
      'market.add': () => showMarketAddSheet(context),
      'market.manage': () => _manageSheet(context),
      'market.refresh': _refresh,
      // 取消进行中的市场下载（与 XP 弹窗「取消」键同一动作）
      'market.installCancel': () => _activeDownloadCancel?.call(),
      'market.tab': () {},
      'market.filter.all': () => setState(() => _filter = 'all'),
      'market.filter.update': () => setState(() => _filter = 'update'),
      'market.filter.installed': () => setState(() => _filter = 'installed'),
      'market.filter.notinst': () => setState(() => _filter = 'notinst'),
      'market.filter.catAll': () => setState(() => _category = 'all'),
      'market.filter.catEnv': () => setState(() => _category = 'env'),
      'market.filter.catApp': () => setState(() => _category = 'app'),
      'market.filter.catSite': () => setState(() => _category = 'site'),
      'market.filter.catBook': () => setState(() => _category = 'book'),
      'market.filter.catAudio': () => setState(() => _category = 'audio'),
      'market.filter.catComic': () => setState(() => _category = 'comic'),
      'market.filter.catLive': () => setState(() => _category = 'live'),
      'market.filter.catHiker': () => setState(() => _category = 'hiker'),
      'market.filter.catCore': () => setState(() => _category = 'core'),
      // 只看能装开关（自动化 toggle；_installOffer 兜底拒直驱不适配条目）
      'market.filter.usableOnly': () =>
          setState(() => _onlyUsable = !_onlyUsable),
      for (final m in merged) ...{
        'market.detail.${m.id}': () => _detailSheet(context, m),
        'market.install.${m.id}': () => _installBest(m),
      },
      for (final c in cores) ...{
        'market.core.detail.${c.id}': () => _coreDetailSheet(context, c),
        'market.core.install.${c.id}': () => _installCoreBest(c),
      },
    });
    if (sources.isEmpty) return _emptyState(context, cs);
    final shown = visible.where((m) {
      final (_, installed, up, _) = _localState(m.id, byId);
      // 类别维度（todo4#9）：env=环境（默认归类）/ app=应用（整合包、电视源包）；
      // 多源合映四档（2026-12-01）：site=站点插件 / book=小说源 / audio=听书源 / comic=漫画源
      final byCategory = switch (_category) {
        'env' => m.best.entry.isEnvCategory,
        'app' => m.best.entry.isAppCategory,
        'site' => m.best.entry.isSiteCategory,
        'book' => m.best.entry.isBookCategory,
        'audio' => m.best.entry.isAudioCategory,
        'comic' => m.best.entry.isComicCategory,
        'live' => m.best.entry.isLiveCategory,
        'hiker' => m.best.entry.isHikerCategory,
        _ => true,
      };
      if (!byCategory) return false;
      // 搜索过滤（2026-10-13 三 tab 统一搜索）：命中条目名/描述/id
      if (_kw.isNotEmpty) {
        final kw = _kw.toLowerCase();
        final hit = m.best.entry.name.toLowerCase().contains(kw) ||
            m.best.entry.desc.toLowerCase().contains(kw) ||
            m.id.toLowerCase().contains(kw);
        if (!hit) return false;
      }
      return switch (_filter) {
        'update' => up,
        'installed' => installed,
        'notinst' => !installed,
        _ => true,
      };
    }).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _summaryBar(context, cs, sources.length, visible.length, upCount),
        if (_searchOpen)
          PluginSearchBar(
            onChanged: (v) => setState(() => _kw = v),
            hint: '搜索市场插件…',
          ),
        _filterChips(cs, visible, byId, upCount),
        if (coreMode)
          Expanded(child: _coreListView(context, cs, shownCores))
        else
          Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
              : RefreshIndicator(
                  // 下拉刷新：silent 不切全页 loading（指示器自带转圈）
                  onRefresh: () => _refresh(silent: true),
                  child: shown.isEmpty
                      ? ListView(
                          // 底部 96 预留（右下 FAB）+ 系统导航栏 inset
                          //（三大金刚虚拟键机型，2026-10-17 全仓排查）
                          padding: EdgeInsets.fromLTRB(12, 0, 12,
                              96 + MediaQuery.paddingOf(context).bottom),
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 120),
                              child: Center(
                                child: Text(
                                  '该筛选下暂无插件',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        )
                      : ListView(
                          // 底部 96 预留（右下 FAB）+ 系统导航栏 inset
                          //（三大金刚虚拟键机型，2026-10-17 全仓排查）
                          padding: EdgeInsets.fromLTRB(12, 0, 12,
                              96 + MediaQuery.paddingOf(context).bottom),
                          children: [
                            for (final m in shown) ...[
                              _entryCard(context, cs, m, byId),
                              const SizedBox(height: 8),
                            ],
                          ],
                        ),
                ),
        ),
      ],
    );
  }

  /// 条目兼容判定（圆点 / 过滤 / 置灰共用；判定唯一出口在 model 层
  /// marketCompatOf，本处只喂设备侧参数）
  MarketCompatVerdict _compatOf(MarketEntry e) => marketCompatOf(
        e,
        abiBlocked: MarketManager.abiBlockedFor(e),
        appVersion: Constants.appVersion,
      );

  /// 兼容圆点（绿 = 本机能用、红 = 不能用；日夜双主题走 AppColors
  /// 令牌 success/danger，不硬编码色值）
  Widget _compatDot(MarketCompatVerdict v) => Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: v.usable ? AppColors.success : AppColors.danger,
        ),
      );

  /// (本地版本, 已安装, 有更新, 置灰原因)
  (String, bool, bool, String?) _localState(
    String id,
    Map<String, MergedMarketEntry> byId,
  ) {
    final m0 = byId[id];
    // live 电视源包特判（todo4#19）：无本地插件实体，安装态查 liveProfiles
    // 的 marketId/marketVer；abi/minApp 门控不适用
    if (m0?.best.entry.isLive ?? false) {
      final ver = MarketManager.liveInstalledVersion(id);
      final up = ver != null && (m0?.hasUpdate(ver) ?? false);
      return (ver ?? '', ver != null, up, null);
    }
    // server 服务包特判：安装态 = 自动创建的服务配置存在（更新=重装覆盖）
    if (m0?.best.entry.isServerApp ?? false) {
      final installed =
          ServiceManager.byId(MarketManager.serverServiceId(id)) != null;
      return (m0?.best.entry.version ?? '', installed, false, null);
    }
    // source 源码包特判（2026-09-28）：无本地实体可探测，安装态查
    // setting 安装记录；更新 = 市场版本 > 已装记录
    if (m0?.best.entry.isSourceApp ?? false) {
      final ver = MarketManager.sourceInstalledVersion(id);
      final up = ver != null && (m0?.hasUpdate(ver) ?? false);
      return (ver ?? '', ver != null, up, null);
    }
    // .exe 站点插件特判（多源合映市场批）：安装态 = 装载器账（probeLocal
    // 已回填 local）；新版由启动静默对账处理，市场面对这类条目不
    // 显示任何「更新」字样（up 恒 false、不进可更新计数）；idj 分流
    // 条目恒未装，点装在安装链给中文原因，此处不置灰
    if (m0?.best.entry.isFxp ?? false) {
      final st = MarketManager.local[id];
      // 归属红点（2026-12-03 兼容标记批）：判定 familyBlock 的包
      // （白名单外模块 / 待修 data 包）未装时置灰 + 中文原因，
      // 按钮文案走既有「不支持」口径；已装豁免。女优库数据库包
      // 2026-12-04 起改道判绿、不经此置灰，安装态走导入记录。
      if (st == null) {
        final compat = _compatOf(m0!.best.entry);
        if (compat.familyBlock) return ('', false, false, compat.reason);
      }
      return (st?.$2 ?? '', st != null, false, null);
    }
    // 架构门（MARKET-ABI-ADAPT-DESIGN §四）：内置矩阵（descriptor 的
    // supportedAbis）与条目 abis 声明（缺省 arm64）合一判定
    final abiEntry = byId[id]?.best.entry;
    final abi = abiEntry != null
        ? MarketManager.abiBlockedFor(abiEntry)
        : MarketManager.abiBlocked.contains(id);
    final st = MarketManager.local[id];
    final installed = st != null;
    final localVer = st?.$2 ?? '';
    if (abi) return (localVer, installed, false, '当前设备架构不支持该插件');
    final m = byId[id];
    // 条目平台门（MARKET-PLATFORM-ADAPT-DESIGN §三）：对称判定——桌面 apk
    // / Android win32 条目均置灰，原因文案按声明词表（仅移动端/仅 Windows）
    final entry = m?.best.entry;
    if (entry != null && !entry.adaptsToCurrentPlatform()) {
      return (localVer, installed, false,
          entry.platformMismatchLabel() ?? '当前平台不支持');
    }
    // minApp 门控（§三）：宿主版本低于条目声明 → 置灰并提示升级 App
    if (m != null && m.best.entry.minAppBlocked(Constants.appVersion)) {
      return (localVer, installed, false, '需升级 App 至 v${m.best.entry.minApp}');
    }
    final up = m?.hasUpdate(localVer) ?? false;
    return (localVer, installed, up, null);
  }

  // ======== 摘要条（对齐服务页 primaryContainer 形态）========

  Widget _summaryBar(
    BuildContext context,
    ColorScheme cs,
    int nSrc,
    int nPlugin,
    int up,
  ) => Container(
    margin: const EdgeInsets.fromLTRB(12, 12, 12, 8),
    padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
    decoration: BoxDecoration(
      color: cs.primaryContainer,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Row(
      children: [
        Flexible(
          child: Text.rich(
            TextSpan(
              text: '$nSrc 个市场 · ',
              children: [
                TextSpan(
                  text: '$nPlugin',
                  style: TextStyle(
                    color: cs.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const TextSpan(text: ' 个插件 · '),
                TextSpan(
                  text: '$up',
                  style: TextStyle(
                    color: cs.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const TextSpan(text: ' 个可更新'),
              ],
            ),
            style: TextStyle(fontSize: 13, color: cs.onPrimaryContainer),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        TextButton.icon(
          onPressed: () => _manageSheet(context),
          style: TextButton.styleFrom(foregroundColor: cs.onPrimaryContainer),
          icon: const Icon(Icons.tune, size: 16),
          label: const Text('管理', style: TextStyle(fontSize: 13)),
        ),
        IconButton(
          tooltip: _searchOpen ? '收起搜索' : '搜索市场插件',
          visualDensity: VisualDensity.compact,
          onPressed: () => setState(() {
            _searchOpen = !_searchOpen;
            if (!_searchOpen) _kw = '';
          }),
          icon: Icon(
            _searchOpen ? Icons.search_off : Icons.search,
            size: 18,
            color: cs.onPrimaryContainer,
          ),
        ),
      ],
    ),
  );

  /// 过滤/代理 chips 的统一样式（CODE-REFACTOR-PLAN P1-5：三份逐字重复归一）
  Widget _choiceChip(
    ColorScheme cs,
    String label, {
    required bool selected,
    required VoidCallback onSelected,
    EdgeInsetsGeometry padding = const EdgeInsets.only(right: 8),
  }) {
    return Padding(
      padding: padding,
      child: ChoiceChip(
        label: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: selected ? FontWeight.w600 : null,
            color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant,
          ),
        ),
        selected: selected,
        showCheckmark: false,
        visualDensity: VisualDensity.compact,
        side: BorderSide(
          color: selected ? Colors.transparent : cs.outlineVariant,
        ),
        onSelected: (_) => onSelected(),
      ),
    );
  }

  Widget _filterChips(
    ColorScheme cs,
    List<MergedMarketEntry> merged,
    Map<String, MergedMarketEntry> byId,
    int up,
  ) {
    Widget chip(String key, String label, {int? count}) => _choiceChip(
      cs,
      count == null ? label : '$label $count',
      selected: _filter == key,
      onSelected: () => setState(() => _filter = key),
    );

    final installedCount = merged
        .where((m) => _localState(m.id, byId).$2)
        .length;
    // 类别 chip：与安装态 chips 并列的第二维度（todo4#9）
    Widget catChip(String key, String label) => _choiceChip(
      cs,
      label,
      selected: _category == key,
      onSelected: () => setState(() => _category = key),
    );

    // 固定两行（用户拍板）：安装态 chips 一行、类别 chips 一行——单一 Wrap
    // 在窄屏会把「全类别/环境/应用」挤进第一行尾巴，分组不稳定
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            children: [
              chip('all', '全部'),
              chip('update', '可更新', count: up),
              chip('installed', '已安装', count: installedCount),
              chip('notinst', '未安装'),
              // 「只看能装」开关（2026-12-03 兼容标记口径）：默认关 =
              // 全部条目可浏览、红点区分；开 = 只留绿点（已装豁免）。
              // 原「全部架构」预过滤开关与标记口径冲突，随之摘除。
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: FilterChip(
                  label: Text(
                    '只看能装',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: _onlyUsable ? FontWeight.w600 : null,
                      color: _onlyUsable
                          ? cs.onPrimaryContainer
                          : cs.onSurfaceVariant,
                    ),
                  ),
                  selected: _onlyUsable,
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  side: BorderSide(
                    color: _onlyUsable
                        ? Colors.transparent
                        : cs.outlineVariant,
                  ),
                  onSelected: (v) => setState(() => _onlyUsable = v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            children: [
              catChip('all', '全类别'),
              catChip('env', '环境'),
              catChip('app', '应用'),
              catChip('site', '站点插件'),
              catChip('book', '小说源'),
              catChip('audio', '听书源'),
              catChip('comic', '漫画源'),
              catChip('live', '直播'),
              catChip('hiker', '海阔规则'),
              catChip('core', '核心'),
            ],
          ),
        ],
      ),
    );
  }

  // ======== 条目卡 ========

  Widget _entryCard(
    BuildContext context,
    ColorScheme cs,
    MergedMarketEntry m,
    Map<String, MergedMarketEntry> byId,
  ) {
    final (localVer, installed, up, blockReason) = _localState(m.id, byId);
    final e = m.best.entry;
    final compat = _compatOf(e);
    final installing = MarketManager.isInstalling(m.id);
    final mismatch = e.platformMismatchLabel();
    final meta = [
      if (e.author.isNotEmpty) e.author,
      'v${m.version}',
      if (e.sizeText.isNotEmpty) e.sizeText,
      m.best.sourceName,
    ].join(' · ');
    return Card(
      margin: EdgeInsets.zero,
      // TV：市场卡是插件市场主路径目标（DsFocusable 带徽章，卡片级大目标）
      child: DsFocusable(
        onActivate: () => _detailSheet(context, m),
        borderRadius: 12,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _detailSheet(context, m),
          // .exe 已装条目长按卸载（多源合映市场批，凡人口径老规矩②）；
          // 女优库数据库包/索引数据包没有装载器安装记录可卸，
          // 长按改给说明（数据已进演员库，删除/更换走演员库侧）；
          // 其余条目无长按动作
          onLongPress: e.isFxp && installed
              ? () => fxpIsActressDbDataEntry(e)
                  ? _dataDbInfo(context, m, localVer)
                  : fxpIsActressIndexDataEntry(e)
                      ? _dataIndexInfo(context, m, localVer)
                      : _uninstallFxp(context, m, localVer)
              : null,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    // 图标：市场声明 icon（已解析为最终 URL，含代理重写）时
                    // 走 T4Image 磁盘缓存加载；未声明或加载失败回落首字母占位
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: m.iconUrl.isEmpty
                          ? _initialBadge(cs, e.name)
                          : T4Image(
                              m.iconUrl,
                              width: 42,
                              height: 42,
                              cacheWidth: 84,
                              fit: BoxFit.cover,
                              placeholder: _initialBadge(cs, e.name),
                            ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              // 兼容圆点（2026-12-03 用户定版）：绿 =
                              // 本机能用（本家/通用），红 = 不能用；
                              // 归属见卡片底行、原因见下方原因行/详情页
                              _compatDot(compat),
                              const SizedBox(width: 7),
                              Flexible(
                                child: Text(
                                  e.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              // 平台徽标（MARKET-PLATFORM-ADAPT-DESIGN §4.2）：
                              // 不适配条目 warn 徽标（仅 Windows/仅移动端），
                              // Android/桌面双方向对称；适配态维持原形
                              // （apk「需系统安装」/ zip 词表徽标）
                              if (mismatch != null) ...[
                                const SizedBox(width: 6),
                                _badge(cs, mismatch, warn: true),
                              ] else if (e.isApk) ...[
                                const SizedBox(width: 6),
                                _badge(cs, '需系统安装', warn: true),
                              ] else if (e.platforms.isNotEmpty) ...[
                                // zip 类平台徽标（词表对齐 binary 平台键）
                                const SizedBox(width: 6),
                                _badge(
                                  cs,
                                  e.platforms.map(marketPlatformLabel).join(' / '),
                                ),
                              ],
                              if (m.offers.length > 1) ...[
                                const SizedBox(width: 6),
                                _badge(cs, '${m.offers.length} 源'),
                              ],
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            meta,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (e.desc.isNotEmpty) ...[
                  const SizedBox(height: 7),
                  Text(
                    e.desc,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.6,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
                if (up && localVer.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Icon(Icons.upgrade, size: 14, color: cs.primary),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          '已安装 v$localVer，市场有更新 v${m.version}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: cs.primary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ] else if (blockReason != null) ...[
                  // 不能用的原因行（2026-12-03 起未装条目同显：红点
                  // 条目可浏览、原因当场可见，不必点进详情才知道）
                  const SizedBox(height: 6),
                  Text(
                    blockReason,
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                ],
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        [
                          e.type,
                          // 类别徽标（todo4#9 + 多源合映四档）：文案走 model 层
                          // 单一来源 marketCategoryLabel（环境/应用/站点插件/
                          // 小说源/听书源/漫画源）
                          marketCategoryLabel(e.category),
                          // 归属（2026-12-03）：与名称行圆点成对——绿点
                          // 分本家（鸿蒙 DS 系）与通用，红点是凡人系
                          marketFamilyLabel(compat.family),
                          if (e.tags.isNotEmpty) e.tags.join('/'),
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => _detailSheet(context, m),
                      child: const Text('详情', style: TextStyle(fontSize: 13)),
                    ),
                    const SizedBox(width: 4),
                    if (installing)
                      const SizedBox(
                        width: 76,
                        child: FilledButton.tonal(
                          onPressed: null,
                          child: SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                      )
                    else if (blockReason != null)
                      OutlinedButton(
                        onPressed: null,
                        // 平台不适配原因即按钮文案（仅 Windows/仅移动端）；
                        // abi 置灰回落「不支持」
                        child: Text(
                          blockReason.startsWith('需升级')
                              ? '需升级'
                              : blockReason.startsWith('仅')
                                  ? blockReason
                                  : '不支持',
                        ),
                      )
                    else if (up)
                      FilledButton(
                        onPressed: () => _installOffer(m.best),
                        child: const Text('更新'),
                      )
                    else if (installed)
                      const OutlinedButton(onPressed: null, child: Text('已安装'))
                    else
                      FilledButton.tonal(
                        onPressed: () => _installOffer(m.best),
                        child: const Text('安装'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 市场行头像（§十三，原型 mk-ava 38dp）：索引顶层 `logo` 经代理重写
  /// 现算 → T4Image；未声明或加载失败回落首字符占位
  Widget _sourceAvatar(BuildContext context, MarketSource s) {
    final logoUrl = MarketManager.sourceLogoUrl(s);
    final fallback = Container(
      width: 38,
      height: 38,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        (s.name.isNotEmpty ? s.name : s.url).characters.first,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w700,
          color: Theme.of(context).colorScheme.onPrimaryContainer,
        ),
      ),
    );
    if (logoUrl.isEmpty) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: T4Image(
        logoUrl,
        width: 38,
        height: 38,
        cacheWidth: 76,
        fit: BoxFit.cover,
        placeholder: fallback,
      ),
    );
  }

  /// 首字母占位图标（market icon 未声明 / T4Image 加载失败兜底）
  Widget _initialBadge(ColorScheme cs, String name) => Container(
    width: 42,
    height: 42,
    alignment: Alignment.center,
    color: cs.primary,
    child: Text(
      name.isEmpty ? '?' : name.characters.first,
      style: const TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w700,
        color: Colors.white,
      ),
    ),
  );

  Widget _badge(ColorScheme cs, String text, {bool warn = false}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(
      color: warn
          ? AppColors.warning.withValues(alpha: 0.16)
          : cs.primaryContainer,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 10,
        fontWeight: FontWeight.w600,
        color: warn ? AppColors.warning : cs.onPrimaryContainer,
      ),
    ),
  );

  // ======== 空态 ========

  Widget _emptyState(BuildContext context, ColorScheme cs) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.storefront_outlined, size: 48, color: cs.outline),
        const SizedBox(height: 12),
        const Text(
          '还没有添加市场',
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        Text(
          '市场 = 一个插件索引 JSON（https 直链或本地文件），\n添加后即可在线浏览并安装插件',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: () => showMarketAddSheet(context),
          icon: const Icon(Icons.add, size: 18),
          label: const Text('添加市场'),
        ),
        const SizedBox(height: 4),
        TextButton.icon(
          onPressed: () async {
            SmartDialog.showLoading(msg: '正在添加官方市场…');
            final err = await MarketManager.addSource(
              MarketManager.officialMarketUrl,
            );
            SmartDialog.dismiss(status: SmartStatus.loading);
            SmartDialog.showToast(err ?? '已添加官方市场');
            if (mounted) _refresh();
          },
          icon: const Icon(Icons.verified_outlined, size: 16),
          label: const Text('一键添加官方市场', style: TextStyle(fontSize: 12.5)),
        ),
      ],
    ),
  );

  // ======== 安装流（§六）========

  void _installBest(MergedMarketEntry m) => _installOffer(m.best);

  Future<void> _installOffer(MarketOffer offer) async {
    final e = offer.entry;
    // 条目平台兜底（§五 安装拦截链第三层：UiActions 直驱不经过置灰按钮，
    // toast 拒绝且不进下载——流量不发生）
    final mismatch = e.platformMismatchLabel();
    if (mismatch != null) {
      SmartDialog.showToast('「${e.name}」$mismatch，当前设备不支持安装');
      return;
    }
    // 归属兜底（2026-12-03 兼容标记批）：凡人系包（红点）点装给中文
    // 原因、不进下载（与 install() 入口守卫同口径，此处先行给干净
    // 提示，防直驱路径落进下载弹窗再报失败）
    final compat = _compatOf(e);
    if (compat.familyBlock) {
      SmartDialog.showToast('「${e.name}」${compat.reason}');
      return;
    }
    // 架构守卫（与平台守卫同层，MARKET-ABI-ADAPT-DESIGN §四）：UiActions
    // 直驱不经过置灰卡片，toast 拒绝且不进下载
    if (MarketManager.abiBlockedFor(e)) {
      SmartDialog.showToast('「${e.name}」当前设备架构不支持该插件');
      return;
    }
    // minApp 门控（UiActions 直驱不经过置灰按钮，此处兜底）
    if (e.minAppBlocked(Constants.appVersion)) {
      SmartDialog.showToast('需升级 App 至 v${e.minApp} 后再安装');
      return;
    }
    // APK 直装：确认说明 + 未知应用授权引导（§6.2）
    if (e.isApk && Platform.isAndroid) {
      final ok = await confirmAction(
        context,
        content:
            '「${e.name}」为 APK 直装型：下载完成后将跳转系统安装器，'
            '首次使用需授予「安装未知应用」权限，安装完成返回本页自动刷新。',
        confirmText: '继续',
      );
      if (!ok) return;
      if (!await KernelPluginManager.canInstallUnknownApps()) {
        final opened = await KernelPluginManager.openUnknownAppSettings();
        if (opened) {
          SmartDialog.showToast('请在接下来的系统页开启「允许安装未知应用」，返回后重试');
          return;
        }
        // TV 盒子普遍裁掉「未知来源」设置页（当贝 DBBOX5C 实测）：跳转失败
        // 不阻断——此类 ROM 安装器只查 REQUEST_INSTALL_PACKAGES 权限声明，
        // 未授权也照常弹确认页（真机全链验证过），放行直装
      }
    }
    // 女优库数据库包/索引数据包（2026-12-04 改道）：下载前先过
    // 模块未装引导（与设置→数据「导入数据库」同一句口径、同一
    // 个引导实现）：模块没装时数据导入了也看不到，先说清；用户
    // 选去装模块或取消就不进下载，选仍然导入才继续。
    if (fxpIsActressDbDataEntry(e) || fxpIsActressIndexDataEntry(e)) {
      if (!await ensureActressModuleForImport()) return;
    }
    await _runInstall(offer);
  }

  /// 进行中下载的取消动作（XP 弹窗「取消」/关闭键与自动化 id
  /// market.installCancel 共用）；无下载时为 null。session 对象做
  /// 归属校验，防并发安装收尾时误清别人的取消句柄。
  void Function()? _activeDownloadCancel;
  Object? _activeDownloadSession;

  Future<void> _runInstall(MarketOffer offer) async {
    final e = offer.entry;
    // XP 样式下载弹窗（2026-12-01 用户令，替代原四点 spinner＋
    // 百分比文案）：进度走 dio 真实字节、第一行实时显已下载量；
    // 弹窗「取消」/标题栏关闭键接 CancelToken 真断下载。
    final progress = ValueNotifier<DownloadProgressState>(
      DownloadProgressState(declaredSize: e.size, startedAt: DateTime.now()),
    );
    final cancelToken = CancelToken();
    var dialogOpen = true;
    void closeDialog() {
      if (!dialogOpen) return;
      dialogOpen = false;
      SmartDialog.dismiss();
    }

    void cancelDownload() {
      if (!cancelToken.isCancelled) cancelToken.cancel('用户取消下载');
      closeDialog();
    }

    final session = Object();
    _activeDownloadCancel = cancelDownload;
    _activeDownloadSession = session;
    unawaited(
      SmartDialog.show(
        builder: (_) => XpDownloadDialog(
          progress: progress,
          fileName: _downloadFileName(offer),
          onCancel: cancelDownload,
        ),
      ),
    );
    // 节流：已下载量显示行变化才换快照（dio 回调逐块触发，
    // 逐次赋值会把弹窗刷爆）
    var lastLine = '';
    try {
      await MarketManager.install(
        offer,
        cancelToken: cancelToken,
        onProgress: (received, total) {
          final next = progress.value.copyWith(
            received: received,
            rawTotal: total,
          );
          final line = DownloadProgressMath.downloadedLine(
            received,
            next.total,
          );
          if (line != lastLine) {
            lastLine = line;
            progress.value = next;
          }
        },
      );
      closeDialog();
      if (e.isLive || e.isLiveCategory) {
        // 电视源包/直播类插件包（fxp 条目 type 非 live、只有
        // isLiveCategory 为真）：写入 liveProfiles，通知电视页失效
        // 重载并告知用户源去了电视页（缺口 A1，与筛选支同口径）
        if (Get.isRegistered<LiveController>()) {
          LiveController.to.invalidateSource();
        }
        SmartDialog.showToast('已导入 ${e.name} v${e.version}，切到电视页即生效');
      } else if (e.isServerApp) {
        SmartDialog.showToast('已安装 ${e.name}，服务页已创建对应服务，启动需 nodejs 运行时插件');
      } else if (e.isSourceApp) {
        SmartDialog.showToast(
          '已导入 ${e.name} v${e.version}，进入点播页本地源（dr2/dr3/py/js）可见',
        );
      } else if (fxpIsActressDbDataEntry(e)) {
        // 女优库数据库包：下载只是前半程，导入已在服务层任务里
        // 起跑——升起 XP 导入窗接棒（进度与结果都在那儿呈现），
        // 这里只报已交棒，不冒充「已安装」。
        ActressImportPresenter.present();
        SmartDialog.showToast(
          '「${e.name}」已下载，正在导入演员库数据库，进度与结果看导入窗',
        );
      } else if (fxpIsActressIndexDataEntry(e)) {
        // 女优库索引数据包：同数据库包口径——导入已在服务层
        // 任务里起跑，升起 XP 导入窗接棒，这里只报已交棒。
        ActressImportPresenter.present();
        SmartDialog.showToast(
          '「${e.name}」已下载，正在导入女优库索引，进度与结果看导入窗',
        );
      } else if (e.isApk) {
        SmartDialog.showToast('已拉起系统安装器，请在系统页确认安装');
      } else {
        SmartDialog.showToast('已安装 ${e.name} v${e.version}');
      }
    } catch (err) {
      closeDialog();
      // 用户主动取消不是失败：单独中文提示，不报「安装失败」
      if (cancelToken.isCancelled) {
        SmartDialog.showToast('已取消下载 ${e.name}');
      } else {
        SmartDialog.showToast('安装失败：$err');
      }
    } finally {
      if (identical(_activeDownloadSession, session)) {
        _activeDownloadCancel = null;
        _activeDownloadSession = null;
      }
    }
    if (mounted) setState(() {});
  }

  // ======== 核心段（市场核心段）========

  /// 核心列表（类别 = 核心时整表替换插件列表）：复用下拉刷新与
  /// 底部预留口径，卡片走 [_coreCard]。
  Widget _coreListView(
    BuildContext context,
    ColorScheme cs,
    List<MergedMarketCore> shownCores,
  ) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    return RefreshIndicator(
      onRefresh: () => _refresh(silent: true),
      child: shownCores.isEmpty
          ? ListView(
              padding: EdgeInsets.fromLTRB(
                12,
                0,
                12,
                96 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 120),
                  child: Center(
                    child: Text(
                      '该筛选下暂无核心',
                      style: TextStyle(
                        fontSize: 13,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ],
            )
          : ListView(
              padding: EdgeInsets.fromLTRB(
                12,
                0,
                12,
                96 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                for (final c in shownCores) ...[
                  _coreCard(context, cs, c),
                  const SizedBox(height: 8),
                ],
              ],
            ),
    );
  }

  /// 核心卡：圆点（指纹门判定）＋**核心名称**标题＋使用中/已回滚
  /// 徽标＋指纹信息行＋原因行（红点当场可见），与插件卡同版式。
  Widget _coreCard(BuildContext context, ColorScheme cs, MergedMarketCore c) {
    final e = c.best.entry;
    final verdict = MarketManager.coreCompatOf(e);
    final rec = MarketManager.coreRecordOf(c.id);
    final installed = rec != null;
    final isActive = MarketManager.activeCoreId == c.id;
    final failed = rec?.state == kCoreStateFailed;
    final recVersion = rec?.version ?? '';
    final up = installed && !failed && c.hasUpdate(recVersion);
    final installing = MarketManager.isInstalling(c.id);
    final meta = [
      if (e.coreVersion.isNotEmpty) '核心 v${e.coreVersion}',
      '构建 v${c.version}',
      if (e.sizeText.isNotEmpty) e.sizeText,
      c.best.sourceName,
    ].join(' · ');
    return Card(
      margin: EdgeInsets.zero,
      child: DsFocusable(
        onActivate: () => _coreDetailSheet(context, c),
        borderRadius: 12,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _coreDetailSheet(context, c),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: _initialBadge(cs, c.name),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              _compatDot(verdict),
                              const SizedBox(width: 7),
                              Flexible(
                                child: Text(
                                  c.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (isActive) ...[
                                const SizedBox(width: 6),
                                _badge(cs, '使用中'),
                              ] else if (failed) ...[
                                const SizedBox(width: 6),
                                _badge(cs, '已回滚', warn: true),
                              ],
                              if (c.offers.length > 1) ...[
                                const SizedBox(width: 6),
                                _badge(cs, '${c.offers.length} 源'),
                              ],
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            meta,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 7),
                Text(
                  '指纹 ${e.fingerprint ?? '未声明'} · 本机桥 '
                  '${CoreSwapService.instance.bridgeHash}'
                  '${e.abi.isEmpty ? '' : ' · 架构 ${e.abi}'}'
                  '${e.platform.isEmpty ? '' : ' · 平台 ${e.platform}'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
                if (up) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Icon(Icons.upgrade, size: 14, color: cs.primary),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          '已装入 v$recVersion，市场有更新 v${c.version}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: cs.primary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ] else if (!verdict.usable) ...[
                  const SizedBox(height: 6),
                  Text(
                    verdict.reason ?? '',
                    style: TextStyle(
                      fontSize: 12,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ] else if (failed && rec != null && rec.failReason.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    '已回滚：${rec.failReason}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        [
                          '核心',
                          marketFamilyLabel(verdict.family),
                          if (e.shell.isNotEmpty) '登记方 ${e.shell}',
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => _coreDetailSheet(context, c),
                      child: const Text('详情', style: TextStyle(fontSize: 13)),
                    ),
                    const SizedBox(width: 4),
                    if (installing)
                      const SizedBox(
                        width: 76,
                        child: FilledButton.tonal(
                          onPressed: null,
                          child: SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                      )
                    else if (!verdict.usable)
                      const OutlinedButton(
                        onPressed: null,
                        child: Text('不支持'),
                      )
                    else if (isActive)
                      const OutlinedButton(
                        onPressed: null,
                        child: Text('使用中'),
                      )
                    else if (up)
                      FilledButton(
                        onPressed: () => _installCoreOffer(c.best),
                        child: const Text('更新'),
                      )
                    else if (failed)
                      FilledButton(
                        onPressed: () => _installCoreOffer(c.best),
                        child: const Text('重新安装'),
                      )
                    else if (installed)
                      FilledButton.tonal(
                        onPressed: () => _activateCore(c),
                        child: const Text('切换到此核心'),
                      )
                    else
                      FilledButton.tonal(
                        onPressed: () => _installCoreOffer(c.best),
                        child: const Text('安装'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 切换到已登记的核心（不重复下载；下次启动生效）
  Future<void> _activateCore(MergedMarketCore c) async {
    final err = CoreSwapService.instance.activateRecord(c.id);
    if (err != null) {
      SmartDialog.showToast(err);
      return;
    }
    SmartDialog.showToast('已切换到「${c.name}」，下次启动生效');
    if (mounted) setState(() {});
  }

  /// UiActions 直驱入口：已登记且无更新 → 直接切换；其余走安装。
  void _installCoreBest(MergedMarketCore c) {
    final rec = MarketManager.coreRecordOf(c.id);
    if (rec != null &&
        rec.state == kCoreStateReady &&
        !c.hasUpdate(rec.version)) {
      unawaited(_activateCore(c));
      return;
    }
    unawaited(_installCoreOffer(c.best));
  }

  Future<void> _installCoreOffer(MarketCoreOffer offer) async {
    final e = offer.entry;
    // 判定兜底（直驱不经过置灰按钮）：红点核心给中文原因、不进下载
    final verdict = MarketManager.coreCompatOf(e);
    if (!verdict.usable) {
      SmartDialog.showToast('「${e.name}」${verdict.reason}');
      return;
    }
    await _runCoreInstall(offer);
  }

  /// 核心下载装入：与插件安装同一套 XP 下载弹窗（真实字节进度＋
  /// 真取消），下载后由 MarketManager.installCore 交换核账登记。
  Future<void> _runCoreInstall(MarketCoreOffer offer) async {
    final e = offer.entry;
    final progress = ValueNotifier<DownloadProgressState>(
      DownloadProgressState(declaredSize: e.size, startedAt: DateTime.now()),
    );
    final cancelToken = CancelToken();
    var dialogOpen = true;
    void closeDialog() {
      if (!dialogOpen) return;
      dialogOpen = false;
      SmartDialog.dismiss();
    }

    void cancelDownload() {
      if (!cancelToken.isCancelled) cancelToken.cancel('用户取消下载');
      closeDialog();
    }

    final session = Object();
    _activeDownloadCancel = cancelDownload;
    _activeDownloadSession = session;
    unawaited(
      SmartDialog.show(
        builder: (_) => XpDownloadDialog(
          progress: progress,
          fileName: _coreFileName(offer),
          onCancel: cancelDownload,
        ),
      ),
    );
    var lastLine = '';
    try {
      await MarketManager.installCore(
        offer,
        cancelToken: cancelToken,
        onProgress: (received, total) {
          final next = progress.value.copyWith(
            received: received,
            rawTotal: total,
          );
          final line = DownloadProgressMath.downloadedLine(
            received,
            next.total,
          );
          if (line != lastLine) {
            lastLine = line;
            progress.value = next;
          }
        },
      );
      closeDialog();
      SmartDialog.showToast('已装入「${e.name}」并设为使用中，下次启动生效');
    } catch (err) {
      closeDialog();
      if (cancelToken.isCancelled) {
        SmartDialog.showToast('已取消下载 ${e.name}');
      } else {
        SmartDialog.showToast('安装失败：$err');
      }
    } finally {
      if (identical(_activeDownloadSession, session)) {
        _activeDownloadCancel = null;
        _activeDownloadSession = null;
      }
    }
    if (mounted) setState(() {});
  }

  /// 核心下载弹窗文件名行（与插件口径同：地址末段像文件名才用）
  String _coreFileName(MarketCoreOffer offer) {
    var seg =
        offer.resolvedUrl.split('/').last.split('?').first.split('#').first;
    if (seg.contains('.') && seg.length <= 80) {
      try {
        seg = Uri.decodeComponent(seg);
      } catch (_) {
        // 解码失败保留原串
      }
      if (seg.isNotEmpty) return seg;
    }
    return offer.entry.name;
  }

  /// 核心详情：兼容性行（指纹门结论）＋登记信息（来源市场/登记方/
  /// 版本要求口径/架构/平台/sha256）＋已装记录（状态/回滚原因）＋
  /// 来源选择＋安装/更新/切换按钮（footer 联动选中来源）。
  Future<void> _coreDetailSheet(
    BuildContext context,
    MergedMarketCore c,
  ) async {
    final cs = Theme.of(context).colorScheme;
    final selected = ValueNotifier<MarketCoreOffer>(c.best);
    final e = c.best.entry;
    final verdict = MarketManager.coreCompatOf(e);
    final rec = MarketManager.coreRecordOf(c.id);
    final isActive = MarketManager.activeCoreId == c.id;
    final failed = rec?.state == kCoreStateFailed;
    final bridge = CoreSwapService.instance.bridgeHash;
    Widget kv(String k, String v) => Padding(
          padding: const EdgeInsets.only(bottom: 3),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 76,
                child: Text(
                  k,
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ),
              Expanded(
                child: Text(
                  v,
                  style: const TextStyle(fontSize: 12.5, height: 1.5),
                ),
              ),
            ],
          ),
        );
    await showAppSheet<void>(
      context,
      title: c.name,
      heightFactor: 0.72,
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: _initialBadge(cs, c.name),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      [
                        if (e.coreVersion.isNotEmpty) '核心 v${e.coreVersion}',
                        '构建 v${c.version}',
                        if (e.sizeText.isNotEmpty) e.sizeText,
                      ].join(' · '),
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        _badge(cs, '可替换核心'),
                        if (isActive) _badge(cs, '使用中'),
                        if (failed) _badge(cs, '已回滚', warn: true),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          _sectionTitle(context, '兼容性'),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 5),
                child: _compatDot(verdict),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  verdict.usable
                      ? '本机可用 · ${marketFamilyLabel(verdict.family)}'
                          '（指纹与本机桥一致）'
                      : '本机不可用 · ${marketFamilyLabel(verdict.family)}'
                          '：${verdict.reason}',
                  style: const TextStyle(fontSize: 12.5, height: 1.6),
                ),
              ),
            ],
          ),
          _sectionTitle(context, '登记信息'),
          kv('来源市场', c.best.sourceName),
          if (e.shell.isNotEmpty) kv('登记方', e.shell),
          if (e.shellCompat.isNotEmpty)
            kv(
              '版本要求',
              '${e.shellCompat}（登记方壳自己的版本线，跨壳不可比，'
              '兼容只看指纹）',
            ),
          kv('桥指纹', '${e.fingerprint ?? '未声明'}（本机桥 $bridge）'),
          if (e.abi.isNotEmpty) kv('架构', e.abi),
          if (e.platform.isNotEmpty) kv('平台', e.platform),
          if (e.sha256 != null)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 76,
                  child: Text(
                    'SHA-256',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                ),
                Expanded(
                  child: Text(
                    e.sha256!,
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontFamily: 'monospace',
                      height: 1.5,
                    ),
                  ),
                ),
                DsFocusBox(
                  onActivate: () {
                    Clipboard.setData(ClipboardData(text: e.sha256!));
                    SmartDialog.showToast('SHA-256 已复制');
                  },
                  child: InkWell(
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: e.sha256!));
                      SmartDialog.showToast('SHA-256 已复制');
                    },
                    borderRadius: BorderRadius.circular(10),
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: Icon(Icons.copy, size: 13),
                    ),
                  ),
                ),
              ],
            ),
          if (rec != null) ...[
            _sectionTitle(context, '已装记录'),
            kv('版本', 'v${rec.version}'),
            kv('来源', rec.sourceLabel.isEmpty ? rec.source : rec.sourceLabel),
            kv('装入时间', rec.installedAt),
            kv(
              '状态',
              isActive
                  ? '使用中（下次启动按本记录定芯）'
                  : failed
                      ? '已回滚（不可用）'
                      : '已装入（未选用）',
            ),
            if (failed && rec.failReason.isNotEmpty)
              kv('回滚原因', rec.failReason),
          ],
          _sectionTitle(
            context,
            c.offers.length > 1 ? '来源（同 id 择优：默认版本最高者，可切换）' : '来源',
          ),
          StatefulBuilder(
            builder: (context, setState) => Column(
              children: [
                for (final o in c.offers)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: DsFocusBox(
                      borderRadius: 10,
                      onActivate: () {
                        selected.value = o;
                        setState(() {});
                      },
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () {
                          selected.value = o;
                          setState(() {});
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: identical(o, selected.value)
                                  ? cs.primary
                                  : cs.outlineVariant,
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Icon(
                                  identical(o, selected.value)
                                      ? Icons.radio_button_checked
                                      : Icons.radio_button_off,
                                  size: 16,
                                  color: cs.primary,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      o.sourceName,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'v${o.entry.version}'
                                      '${o.entry.sizeText.isEmpty ? '' : ' · ${o.entry.sizeText}'}',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
      footer: ValueListenableBuilder<MarketCoreOffer>(
        valueListenable: selected,
        builder: (context, sel, _) {
          final selVerdict = MarketManager.coreCompatOf(sel.entry);
          final selRec = MarketManager.coreRecordOf(c.id);
          final selActive = MarketManager.activeCoreId == c.id;
          final selFailed = selRec?.state == kCoreStateFailed;
          final selUp = selRec != null &&
              !selFailed &&
              c.hasUpdate(selRec.version);
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: SizedBox(
              width: double.infinity,
              child: !selVerdict.usable
                  ? FilledButton.icon(
                      onPressed: null,
                      icon: const Icon(Icons.block, size: 16),
                      label: const Text('本机不可用'),
                    )
                  : selActive && !selUp
                      ? FilledButton.icon(
                          onPressed: null,
                          icon: const Icon(Icons.check, size: 16),
                          label: const Text('使用中（下次启动生效）'),
                        )
                      : FilledButton.icon(
                          onPressed: MarketManager.isInstalling(c.id)
                              ? null
                              : () {
                                  Navigator.of(context).pop();
                                  if (selRec != null &&
                                      !selFailed &&
                                      !selUp &&
                                      !selActive) {
                                    _activateCore(c);
                                  } else {
                                    _installCoreOffer(sel);
                                  }
                                },
                          icon: const Icon(Icons.add, size: 16),
                          label: Text(
                            selRec == null
                                ? '安装 v${sel.entry.version}'
                                : selFailed
                                    ? '重新安装 v${sel.entry.version}'
                                    : selUp
                                        ? '更新到 v${sel.entry.version}'
                                        : '切换到此核心',
                          ),
                        ),
            ),
          );
        },
      ),
    );
    selected.dispose();
  }

  /// 弹窗文件名行：下载地址末段文件名（去 query/锚点、URL 解码）；
  /// 末段不像文件名（无扩展名/过长/解码失败）时回落条目名。
  String _downloadFileName(MarketOffer offer) {
    var seg =
        offer.resolvedUrl.split('/').last.split('?').first.split('#').first;
    if (seg.contains('.') && seg.length <= 80) {
      try {
        seg = Uri.decodeComponent(seg);
      } catch (_) {
        // 解码失败保留原串
      }
      if (seg.isNotEmpty) return seg;
    }
    return offer.entry.name;
  }

  /// 女优库数据库包长按说明（2026-12-04 改道）：这类包点装后是
  /// 把数据库导入演员库、没有装载器安装记录可「卸载」——长按只
  /// 说清数据在哪、去哪儿删/换，不假装能卸。
  Future<void> _dataDbInfo(
    BuildContext context,
    MergedMarketEntry m,
    String localVer,
  ) async {
    await showActressDbIntakeMessage(
      '数据库已导入演员库',
      '「${m.best.entry.name}」${localVer.isEmpty ? '' : ' v$localVer'}'
      '的数据已经导入演员库，在演员库里就能看。市场这边只负责'
      '下载新版数据库并导入，没有可卸载的插件记录；要删除或更换'
      '数据库，请去「演员库设置 → 数据库管理」操作。',
    );
  }

  /// 女优库索引数据包长按说明（2026-12-04 改道）：索引数据导入
  /// 的是独立累积索引库、同样没有装载器安装记录可「卸载」——
  /// 长按只说清数据在哪、怎么重装修复，不假装能卸。
  Future<void> _dataIndexInfo(
    BuildContext context,
    MergedMarketEntry m,
    String localVer,
  ) async {
    await showActressDbIntakeMessage(
      '索引数据已导入女优库',
      '「${m.best.entry.name}」${localVer.isEmpty ? '' : ' v$localVer'}'
      '的数据已经合并进女优库的累积索引（和女优库数据库分开存放），'
      '在演员库里就能用。市场这边只负责下载新版索引并合并导入，'
      '没有可卸载的插件记录；索引是累积合并的，重新安装本包即可'
      '按新版数据更新，不需要先删除。',
    );
  }

  /// .exe 条目长按卸载（多源合映市场批，凡人口径老规矩②③）：确认 → 走
  /// 装载器卸载路 → 记已卸载版本（同版本在市场隐藏、仓库出更高版
  /// 才重现，merged 单点过滤）→ 本包带直播条目时通知电视页失效
  /// （正播放的插件直播源被卸载立即失效，第四批遗留接线）→ 刷新
  /// 安装态（卸载后条目按隐藏规则即时消失）。
  Future<void> _uninstallFxp(
    BuildContext context,
    MergedMarketEntry m,
    String localVer,
  ) async {
    final e = m.best.entry;
    final ok = await confirmAction(
      context,
      content: '卸载插件「${e.name}」？\n卸载后该版本在市场隐藏，仓库出更高版本才会重新出现。',
      confirmText: '卸载',
    );
    if (!ok) return;
    final account = await FxpLoader.instance.readAccount(m.id);
    final hadLive = (account?.liveCount ?? 0) > 0;
    final uninstalledVersion = account?.version ?? localVer;
    final done = await FxpLoader.instance.uninstall(m.id);
    if (!done) {
      SmartDialog.showToast('卸载失败：未找到「${e.name}」的安装记录');
      return;
    }
    FxpMarket.recordUninstalled(m.id, uninstalledVersion);
    if (hadLive && Get.isRegistered<LiveController>()) {
      LiveController.to.invalidateSource();
    }
    await MarketManager.probeLocal();
    MarketManager.cacheSignal.value++;
    SmartDialog.showToast('已卸载 ${e.name}');
    if (mounted) setState(() {});
  }

  // ======== 弹层 ========

  /// 分区标题（UI 重构 §二.5：内容分区标题化，替代原灰底 kv 块）
  Widget _sectionTitle(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 4),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );

  /// 中性小 chip（标签用；类型 chip 走 _badge primaryContainer）
  Widget _mutedChip(BuildContext context, String text) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.06),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 10.5,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );

  /// 详情（§7.3 / UI 重构 §二.5）：头部 52dp 图标+副行+chips、分区标题化
  /// （详情 / 更新说明 / 来源+MD5 一键复制）、安装按钮固定 footer——选中
  /// 来源切换时按钮文案经 ValueNotifier 联动。名称在弹层标题行（避免双写）。
  Future<void> _detailSheet(BuildContext context, MergedMarketEntry m) async {
    final cs = Theme.of(context).colorScheme;
    final selected = ValueNotifier<MarketOffer>(m.best);
    final e = m.best.entry;
    final compat = _compatOf(e);
    await showAppSheet<void>(
      context,
      title: m.name,
      heightFactor: 0.72,
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: m.iconUrl.isEmpty
                    ? _initialBadge(cs, m.name)
                    : T4Image(
                        m.iconUrl,
                        width: 52,
                        height: 52,
                        cacheWidth: 104,
                        fit: BoxFit.cover,
                        placeholder: _initialBadge(cs, m.name),
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      [
                        if (e.author.isNotEmpty) e.author,
                        'v${e.version}',
                        if (e.sizeText.isNotEmpty) e.sizeText,
                      ].join(' · '),
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        _badge(
                          cs,
                          e.isLive
                              ? '电视源包'
                              : e.isServerApp
                              ? '服务包'
                              : e.isSourceApp
                              ? '源码包'
                              : e.isApk
                              ? 'APK 直装'
                              : '应用内导入',
                          warn: e.isApk,
                        ),
                        for (final t in e.tags) _mutedChip(context, t),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          // 兼容性行（2026-12-03）：圆点 + 归属 + 结论/原因——红点
          // 条目点开先看清为什么装不了，不许点装才报错
          _sectionTitle(context, '兼容性'),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 5),
                child: _compatDot(compat),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  compat.usable
                      ? '本机可用 · ${marketFamilyLabel(compat.family)}'
                          '${compat.actressDbRoute ? '（女优库数据库，安装时走演员库导入）' : ''}'
                          '${compat.actressIndexRoute ? '（女优库索引数据，安装时走演员库导入）' : ''}'
                      : '本机不可用 · ${marketFamilyLabel(compat.family)}'
                          '：${compat.reason}',
                  style: const TextStyle(fontSize: 12.5, height: 1.6),
                ),
              ),
            ],
          ),
          if (e.desc.isNotEmpty) ...[
            _sectionTitle(context, '详情'),
            Text(e.desc, style: const TextStyle(fontSize: 12.5, height: 1.7)),
          ],
          if (e.changelog != null) ...[
            _sectionTitle(context, '更新说明（v${e.version}）'),
            Text(
              e.changelog!,
              style: const TextStyle(fontSize: 12.5, height: 1.7),
            ),
          ],
          _sectionTitle(
            context,
            m.offers.length > 1 ? '来源（同 id 择优：默认版本最高者，可切换）' : '来源',
          ),
          StatefulBuilder(
            builder: (context, setState) => Column(
              children: [
                for (final o in m.offers)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    // TV：来源 offer 选择行（DsFocusBox 补焦点视觉）
                    child: DsFocusBox(
                      borderRadius: 10,
                      onActivate: () {
                        selected.value = o;
                        setState(() {});
                      },
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () {
                          selected.value = o;
                          setState(() {});
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: identical(o, selected.value)
                                  ? cs.primary
                                  : cs.outlineVariant,
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Icon(
                                  identical(o, selected.value)
                                      ? Icons.radio_button_checked
                                      : Icons.radio_button_off,
                                  size: 16,
                                  color: cs.primary,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      o.sourceName,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'v${o.entry.version}'
                                      '${o.entry.sizeText.isEmpty ? '' : ' · ${o.entry.sizeText}'}',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                    // MD5 防篡改校验值（§六.3）：等宽截断 + 一键复制
                                    if (o.entry.md5 != null)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                'MD5 ${o.entry.md5}',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 10,
                                                  fontFamily: 'monospace',
                                                  color: Color(0xFF8A7B7A),
                                                ),
                                              ),
                                            ),
                                            DsFocusBox(
                                              onActivate: () {
                                                Clipboard.setData(
                                                  ClipboardData(
                                                    text: o.entry.md5!,
                                                  ),
                                                );
                                                SmartDialog.showToast(
                                                  'MD5 已复制',
                                                );
                                              },
                                              child: InkWell(
                                                onTap: () {
                                                  Clipboard.setData(
                                                    ClipboardData(
                                                      text: o.entry.md5!,
                                                    ),
                                                  );
                                                  SmartDialog.showToast(
                                                    'MD5 已复制',
                                                  );
                                                },
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                                child: const Padding(
                                                  padding: EdgeInsets.all(4),
                                                  child: Icon(
                                                    Icons.copy,
                                                    size: 13,
                                                    color: Color(0xFF8A7B7A),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
      footer: ValueListenableBuilder<MarketOffer>(
        valueListenable: selected,
        builder: (context, sel, _) {
          // 不适配条目 footer 置灰（§4.2：浏览 ≠ 可装）；原因按声明词表。
          // 归属红点同口径（2026-12-03）：选中来源是凡人系包时置灰
          // 「本机不可用」，原因在上方兼容性行明示。
          final selMismatch = sel.entry.platformMismatchLabel();
          final selFamilyBlock = _compatOf(sel.entry).familyBlock;
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: SizedBox(
              width: double.infinity,
              child: selMismatch != null || selFamilyBlock
                  ? FilledButton.icon(
                      onPressed: null,
                      icon: const Icon(Icons.block, size: 16),
                      label: Text(selFamilyBlock ? '本机不可用' : selMismatch!),
                    )
                  : FilledButton.icon(
                      onPressed: MarketManager.isInstalling(m.id)
                          ? null
                          : () {
                              Navigator.of(context).pop();
                              _installOffer(sel);
                            },
                      icon: const Icon(Icons.add, size: 16),
                      label: Text(
                        '安装 v${sel.entry.version}'
                        '${identical(sel, m.best) || m.offers.length <= 1 ? '' : '（来源：${sel.sourceName}）'}',
                      ),
                    ),
            ),
          );
        },
      ),
    );
    selected.dispose();
  }

  /// 来源卡解析丢弃台账行（2026-12-05 市场统一方案本线认领件）：
  /// [MarketIndex.drops] 随索引实例携带——计数一行（0 条显
  /// 「解析丢弃：无」），非空时点开逐条列 id＋中文原因，不许解析
  /// 静默丢条目而管理面上无感。
  Widget _sourceDropLedger(
    BuildContext context,
    MarketSource s,
    Set<String> expanded,
    VoidCallback refresh,
  ) {
    final drops =
        MarketManager.indexes[s.id]?.drops ?? const <MarketIndexDrop>[];
    final theme = Theme.of(context);
    if (drops.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(left: 49, top: 2, bottom: 4),
        child: Text(
          '解析丢弃：无',
          style: TextStyle(
            fontSize: 11,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }
    final open = expanded.contains(s.id);
    return Padding(
      padding: const EdgeInsets.only(left: 49, top: 2, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () {
              if (open) {
                expanded.remove(s.id);
              } else {
                expanded.add(s.id);
              }
              refresh();
            },
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '解析丢弃：${drops.length} 条',
                  style: TextStyle(
                    fontSize: 11,
                    color: theme.colorScheme.error,
                  ),
                ),
                Icon(
                  open ? Icons.expand_less : Icons.expand_more,
                  size: 14,
                  color: theme.colorScheme.error,
                ),
              ],
            ),
          ),
          if (open)
            for (final d in drops)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  '${d.isCore ? '核心 · ' : ''}${d.id}：${d.reason}',
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.5,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
        ],
      ),
    );
  }

  /// 管理市场（§7.3 增补编辑能力）：行内 ⋮ 菜单（编辑/复制地址）+ 启停 /
  /// 删除。行内控件注册 UiActions id（scope 随弹层生命周期绑解；弹层内刷新
  /// 经 sheetSetState 桥接），全部动作可自动化直驱
  Future<void> _manageSheet(BuildContext context) async {
    StateSetter? sheetSetState;
    // 解析丢弃台账明细的展开态（按来源 id 记，弹层生命周期内有效）
    final expandedDrops = <String>{};
    Future<void> onChanged() async {
      sheetSetState?.call(() {});
    }

    UiActions.bindScope('marketmanage', {
      for (final s in MarketManager.sources) ...{
        // 实时读 enabled（闭包捕获 bind 时快照会重复取反出错）
        'market.toggle.${s.id}': () {
          final cur = MarketManager.sources.firstWhereOrNull(
            (x) => x.id == s.id,
          );
          if (cur != null) MarketManager.setEnabled(s.id, !cur.enabled);
          sheetSetState?.call(() {});
        },
        'market.edit.${s.id}': () => _editSourceSheet(context, s, onChanged),
        // 自动化直驱路径不弹确认（低危：仅移除列表项与缓存）；UI 按钮走确认
        'market.del.${s.id}': () {
          MarketManager.removeSource(s.id);
          sheetSetState?.call(() {});
        },
      },
    });
    try {
      await showAppSheet<void>(
        context,
        title: '管理市场',
        heightFactor: 0.55,
        child: StatefulBuilder(
          builder: (context, setState) {
            sheetSetState = setState;
            return ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              children: [
                for (final s in MarketManager.sources)
                  // 行卡（UI 重构 §二.1）：开关右上 / ⋮ 右下收纳（编辑/复制/
                  // 删除），margin 4 叠加弹层内缩 16 = 总视觉边距 20
                  Opacity(
                    opacity: s.enabled ? 1 : 0.55,
                    child: Container(
                      margin: const EdgeInsets.only(
                        left: 4,
                        right: 4,
                        bottom: 10,
                      ),
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: Theme.of(context).colorScheme.outlineVariant,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 头部行：logo + 名称（+已停用 tag）| 开关右上
                          Row(
                            children: [
                              _sourceAvatar(context, s),
                              const SizedBox(width: 11),
                              Expanded(
                                child: Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        s.name.isNotEmpty ? s.name : s.url,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    if (!s.enabled) ...[
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 5,
                                          vertical: 1,
                                        ),
                                        decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(
                                            4,
                                          ),
                                          border: Border.all(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .outline,
                                          ),
                                        ),
                                        child: Text(
                                          '已停用',
                                          style: TextStyle(
                                            fontSize: 10,
                                            color: Theme.of(context)
                                                .colorScheme
                                                .onSurfaceVariant,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              Switch(
                                value: s.enabled,
                                onChanged: (v) {
                                  MarketManager.setEnabled(s.id, v);
                                  setState(() {});
                                },
                              ),
                            ],
                          ),
                          // URL（2 行截断，对齐名称列缩进 49 = avatar 38 + 间距 11）
                          Padding(
                            padding: const EdgeInsets.only(left: 49, top: 5),
                            child: Text(
                              s.url,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                fontFamily: 'monospace',
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                            ),
                          ),
                          // 元信息行 | ⋮ 右下（编辑/复制地址/删除 收纳）
                          Padding(
                            padding: const EdgeInsets.only(
                              left: 49,
                              top: 6,
                              bottom: 4,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    [
                                      // 下架条目不计入（§下架机制：统计与
                                      // 列表同源排除，2026-10-17）
                                      '${MarketManager.indexes[s.id]?.visibleCount ?? 0} 个插件',
                                      if (MarketManager.fetchTimes[s.id] !=
                                          null)
                                        '缓存于 ${MarketManager.fetchTimes[s.id]!.hour}:${MarketManager.fetchTimes[s.id]!.minute.toString().padLeft(2, '0')}',
                                    ].join(' · '),
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                                    ),
                                  ),
                                ),
                                // ⋮ 菜单（对齐服务页形态）：编辑名称/地址 +
                                // 复制地址 + 删除（红字，UI 路径二次确认）
                                PopupMenuButton<String>(
                                  onSelected: (v) async {
                                    switch (v) {
                                      case 'edit':
                                        await _editSourceSheet(
                                          context,
                                          s,
                                          onChanged,
                                        );
                                      case 'copy':
                                        Clipboard.setData(
                                          ClipboardData(text: s.url),
                                        );
                                        SmartDialog.showToast('已复制市场地址');
                                      case 'delete':
                                        final ok = await confirmAction(
                                          context,
                                          content:
                                              '删除市场「${s.name.isEmpty ? s.url : s.name}」？\n已安装插件不受影响。',
                                          confirmText: '删除',
                                        );
                                        if (!ok) return;
                                        if (!context.mounted) return;
                                        MarketManager.removeSource(s.id);
                                        setState(() {});
                                    }
                                  },
                                  itemBuilder: (_) => [
                                    const PopupMenuItem(
                                      value: 'edit',
                                      child: Text('编辑名称/地址'),
                                    ),
                                    const PopupMenuItem(
                                      value: 'copy',
                                      child: Text('复制地址'),
                                    ),
                                    PopupMenuItem(
                                      value: 'delete',
                                      child: Text(
                                        '删除市场',
                                        style: TextStyle(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .error,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          // 解析丢弃台账行（解析层留账、来源管理面
                          // 可见）：索引未拉取不显；已拉取恒显一行
                          // 计数，丢弃非空可展开逐条明细
                          if (MarketManager.indexes[s.id] != null)
                            _sourceDropLedger(
                              context,
                              s,
                              expandedDrops,
                              () => sheetSetState?.call(() {}),
                            ),
                        ],
                      ),
                    ),
                  ),
                Text(
                  '停用的市场不参与拉取与归并；删除仅移除列表项与缓存。',
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.6,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                // —— GitHub 加速代理（§十二）：作用于 GitHub 域直链（索引拉取
                //    与包下载），自建直链不受影响 ——
                const SizedBox(height: 14),
                Text(
                  'GitHub 加速代理（作用于 GitHub 域直链）',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                _proxySelector(context, setState),
              ],
            );
          },
        ),
      );
    } finally {
      UiActions.unbindOwner('marketmanage');
    }
    if (mounted) setState(() {}); // 启停/删除后刷新主列表
  }

  /// 代理单选 chips：直连 / 内置两个 / 自定义（选中弹输入对话框）。
  /// 自定义值与内置相同则视为该内置项（避免两枚同义 chip）。
  Widget _proxySelector(BuildContext context, StateSetter setState) {
    final cs = Theme.of(context).colorScheme;
    final current = MarketManager.activeGithubProxy;
    final builtinValues = [
      '',
      for (final (v, _) in MarketManager.githubProxies) v,
    ];

    Future<void> pick(String value) async {
      if (value == '__custom__') {
        final ctl = TextEditingController(
          text: builtinValues.contains(current) ? '' : current,
        );
        // 实时预览：前缀拼官方市场索引地址的重写效果（市场弹层设计语言）
        var preview = ctl.text.trim();
        final ok = await showAppSheet<bool>(
          context,
          title: '自定义代理',
          heightFactor: 0.5,
          child: StatefulBuilder(
            builder: (context, sheetSetState) => ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              children: [
                Text(
                  '代理前缀',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                ClearableTextField(
                  controller: ctl,
                  style: const TextStyle(fontSize: 12.5),
                  maxLines: 2,
                  minLines: 1,
                  onChanged: (v) => sheetSetState(() => preview = v.trim()),
                  decoration: const InputDecoration(
                    isDense: true,
                    border: OutlineInputBorder(),
                    hintText: 'https://your-proxy.example.com/',
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '拼在 GitHub 直链之前，仅作用于 GitHub 域（索引拉取与包下载）；留空保存 = 恢复直连。',
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.6,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                if (preview.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    '重写预览',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: Theme.of(context).colorScheme.outlineVariant,
                      ),
                    ),
                    child: Text(
                      '$preview${MarketManager.officialMarketUrl}',
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 10.5,
                        height: 1.6,
                        fontFamily: 'monospace',
                        color: Color(0xFF8A7B7A),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          footer: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: Row(
              children: [
                const Spacer(),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('取消'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: const Text('保存'),
                ),
              ],
            ),
          ),
        );
        if (ok != true) return;
        var v = ctl.text.trim();
        if (v == 'https://' || v == 'http://') v = ''; // 占位残留视为直连
        if (v.isNotEmpty && !v.endsWith('/')) v = '$v/';
        MarketManager.activeGithubProxy = v;
      } else {
        MarketManager.activeGithubProxy = value;
      }
      final active = value == '__custom__'
          ? MarketManager.activeGithubProxy
          : value;
      SmartDialog.showToast(
        active.isEmpty ? '已切换为直连' : '已启用代理：${active.split('//').last.trim()}',
      );
      setState(() {});
    }

    Widget chip(String value, String label) => _choiceChip(
      cs,
      label,
      selected:
          current == value ||
          (value == '__custom__' && !builtinValues.contains(current)),
      onSelected: () => pick(value),
      padding: const EdgeInsets.only(right: 8, bottom: 8),
    );

    return Wrap(
      children: [
        chip('', '直连'),
        for (final (v, name) in MarketManager.githubProxies) chip(v, name),
        chip('__custom__', '自定义…'),
      ],
    );
  }

  /// 编辑市场（名称/地址原位修改，§7.3 增补）：名称留空 = 回退自动命名；
  /// 地址变更由 [MarketManager.updateSource] 清缓存重拉（失败回滚）。
  /// [onChanged] 供管理弹层列表刷新。
  Future<void> _editSourceSheet(
    BuildContext context,
    MarketSource s,
    Future<void> Function() onChanged,
  ) async {
    final nameCtl = TextEditingController(text: s.name);
    final urlCtl = TextEditingController(text: s.url);
    Future<void> doConfirm(BuildContext sheetCtx) async {
      final err = await MarketManager.updateSource(
        s.id,
        name: nameCtl.text,
        url: urlCtl.text,
      );
      if (err != null) {
        SmartDialog.showToast(err);
        return;
      }
      SmartDialog.showToast('已保存');
      if (sheetCtx.mounted) Navigator.of(sheetCtx).pop();
      await onChanged();
    }

    UiActions.bindScope('marketedit', {
      'market.edit.confirm': () => doConfirm(context),
    });
    try {
      await showAppSheet<void>(
        context,
        title: '编辑市场',
        heightFactor: 0.55,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          children: [
            Text(
              '名称（留空自动取索引名）',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            ClearableTextField(
              controller: nameCtl,
              style: const TextStyle(fontSize: 13),
              decoration: const InputDecoration(
                isDense: true,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              '市场索引地址（https 直链或本地绝对路径）',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            ClearableTextField(
              controller: urlCtl,
              style: const TextStyle(fontSize: 12.5),
              maxLines: 2,
              minLines: 1,
              decoration: const InputDecoration(
                isDense: true,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '地址变更会立即重新拉取索引并清空旧缓存；拉取失败且无可用缓存时保持原地址。',
              style: TextStyle(
                fontSize: 11,
                height: 1.6,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        footer: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          child: Row(
            children: [
              const Spacer(),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('取消'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () => doConfirm(context),
                child: const Text('保存'),
              ),
            ],
          ),
        ),
      );
    } finally {
      UiActions.unbindOwner('marketedit');
    }
  }
}

/// 添加市场（§7.3 / UI 重构 §三）：一步式——「添加」= 验证 + 入库一体
/// （busy 态转圈），失败错误内联红字展示、弹层不关、可改后重试；名称选填
/// （留空自动取索引名）。顶层函数——添加市场 FAB 在 plugins_page（统一
/// FAB），MarketTab 的 market.add id 同样调用。弹层内按钮注册 UiActions
/// id（真机自动化铁律）；成功后 addSource 内部触发 cacheSignal，市场
/// Tab/插件卡片自动重建。
Future<void> showMarketAddSheet(BuildContext context) async {
  final urlCtl = TextEditingController();
  final nameCtl = TextEditingController();
  final busy = ValueNotifier<bool>(false);
  final errText = ValueNotifier<String?>(null);

  Future<void> doSubmit(BuildContext sheetCtx) async {
    if (busy.value) return;
    if (urlCtl.text.trim().isEmpty) {
      errText.value = '请填写市场索引地址';
      return;
    }
    busy.value = true;
    errText.value = null;
    // addSource 内部含拉取验证：失败且无缓存时回滚并返回错误文案
    final err = await MarketManager.addSource(urlCtl.text, name: nameCtl.text);
    busy.value = false;
    if (err != null) {
      errText.value = err; // 内联红字，弹层不关可重试
      return;
    }
    SmartDialog.showToast('已添加市场');
    if (sheetCtx.mounted) Navigator.of(sheetCtx).pop();
  }

  UiActions.bindScope('marketadd', {
    'market.add.confirm': () => doSubmit(context),
  });
  try {
    await showAppSheet<void>(
      context,
      title: '添加市场',
      heightFactor: 0.55,
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        children: [
          Text(
            '市场地址 *',
            style: TextStyle(
              fontSize: 12,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
          ClearableTextField(
            controller: urlCtl,
            style: const TextStyle(fontSize: 12.5),
            maxLines: 2,
            minLines: 1,
            decoration: const InputDecoration(
              isDense: true,
              border: OutlineInputBorder(),
              hintText:
                  'https://…/market.json 或 /storage/emulated/0/…/market.json',
            ),
          ),
          const SizedBox(height: 12),
          Text(
            '名称（选填，留空自动取索引名）',
            style: TextStyle(
              fontSize: 12,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
          ClearableTextField(
            controller: nameCtl,
            style: const TextStyle(fontSize: 13),
            decoration: const InputDecoration(
              isDense: true,
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 6),
          // ℹ 小字：相对路径解析规则 + 直链示例
          Text(
            'GitHub 仓库文件「Copy permalink」所得直链即可；相对包路径按索引所在目录解析。',
            style: TextStyle(
              fontSize: 11,
              height: 1.6,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          ValueListenableBuilder<String?>(
            valueListenable: errText,
            builder: (context, err, _) => err == null
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.error_outline,
                          size: 15,
                          color: Theme.of(context).colorScheme.error,
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            err,
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.5,
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
      footer: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
        child: Row(
          children: [
            const Spacer(),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            const SizedBox(width: 8),
            ValueListenableBuilder<bool>(
              valueListenable: busy,
              builder: (context, b, _) => FilledButton.icon(
                onPressed: b ? null : () => doSubmit(context),
                icon: b
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.add, size: 16),
                label: const Text('添加'),
              ),
            ),
          ],
        ),
      ),
    );
  } finally {
    UiActions.unbindOwner('marketadd');
    busy.dispose();
    errText.dispose();
  }
}
