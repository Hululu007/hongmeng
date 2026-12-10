import 'package:ds_player/common/density.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/pages/shared/site_actions_sheet.dart';
import 'package:ds_player/pages/common/focus/ds_focus_scope.dart';
import 'package:ds_player/pages/common/focus/ds_focusable.dart';
import 'package:ds_player/common/widgets/pill_button.dart';
import 'package:ds_player/pages/shared/site_import_panel.dart';
import 'package:ds_player/pages/shared/site_layout_sheet.dart';
import 'package:ds_player/pages/shared/site_picker_list_area.dart';
import 'package:ds_player/pages/shared/site_repair_chip.dart';
import 'package:ds_player/services/site/site_health_store.dart';
import 'package:ds_player/pages/shared/site_picker_zones.dart';
import 'package:ds_player/common/widgets/source_icon.dart';
import 'package:ds_player/services/fxp_plugin/fxp_loader.dart';
import 'package:ds_player/services/hiker_plugin/hiker_clipboard.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/app_background.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/utils/site_family.dart';
import 'package:ds_player/utils/storage_pref.dart';
// material_ui fork 的 Theme 是独立 InheritedWidget：flutter/material 的
// Theme.of 拿不到主题会回落 M3 默认紫，主题相关组件必须走 material_ui
import 'package:material_ui/material_ui.dart';
// ScrollCacheExtent（3.47 新 cache API）经 rendering 层导出，widgets 未转发
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:ds_player/common/widgets/clearable_text_field.dart';

/// 布局族（右上按钮循环切换，持久化为该字符串）：
/// list=列表行 / grid=3列网格 / compact=4列紧凑 / icons=5列纯图标
const List<String> kSitePickerLayouts = ['list', 'grid', 'compact', 'icons'];

/// 打开弹层自动定位当前源（2026-10-04 用户反馈：选中的源排得靠后时每次
/// 都要手动滚动找）：布局 → 单项主轴步长（px）。与 build 中各布局的
/// delegate 常量一一对应——list 行高 44 + 分隔 4；grid 3列/间距8/比例0.98、
/// compact 4列/间距8/比例1.1、icons 5列/间距6/比例1.0（单元宽 = 内容宽
/// 反推，内容宽 = 屏宽 - 弹层左右各 16 边距）。改 delegate 必须同步这里。
double sitePickerItemStride(String layout, double contentWidth) =>
    switch (layout) {
      'grid' => (contentWidth - 16) / 3 / 0.98 + 8,
      'compact' => (contentWidth - 24) / 4 / 1.1 + 8,
      'icons' => (contentWidth - 24) / 5 / 1.0 + 6,
      _ => 48.0,
    };

/// 布局每行项数（网格族 = crossAxisCount；列表 = 1）：定位偏移 = 行号 ×
/// 行步长——2026-10-17 根修（用户实锤「只有列表布局定位稳」：原实现
/// `idx * stride` 把网格列当成长列表，偏移过冲列数倍）。改 delegate
/// 的 crossAxisCount 必须同步这里（site_picker_tag_test 对账）。
int sitePickerPerRowOf(String layout) => switch (layout) {
      'grid' => 3,
      'compact' => 4,
      'icons' => 5,
      _ => 1,
    };

/// 站源选择弹层（docs/ui/UI-DESIGN.md §一.2）：
/// 搜索框 + 名称 tag 过滤（自动提取源名中的 [xx] 标签）+ 当前源高亮
/// + 源 logo（无则首字母彩色圆）+ 列表/网格布局切换。
/// 点播页顶栏「片源」与详情页站源 chip 共用；
/// [applyCurrent] = false 时只返回选择不切换全局当前源（如「首页源」设置）；
/// [currentSiteKey] 显式指定「当前使用」高亮归属——不传时默认取点播当前源。
/// 首页源选择必须传首页源 key，否则徽标标到点播源上（2026-09-26 用户实锤：
/// 首页换源面板与点播串台）。
/// [filter] 作用域过滤（自定义标签页专用，docs/ui/CUSTOM-NAV-TAB-DESIGN.md
/// §四）：叠在 tag/关键词过滤之前（红线 R9，不动既有 tag/关键词/布局体系）；
/// [scopeLabel] 标题旁徽标文本（如「小说」）。
Future<T4Site?> showSitePicker(
  BuildContext context, {
  bool applyCurrent = true,
  String title = '选择片源',
  String? currentSiteKey,
  bool Function(T4Site)? filter,
  String? scopeLabel,
}) {
  final brightness = Theme.of(context).colorScheme.brightness;
  // 居中对话框骨架（点播对齐凡人批笔1，用户 2026-12-02 令）：凡人
  // 「切换站点」是居中 Dialog——主切换面照此改骨架，标题/搜索/tag/
  // 列表四段与全部接线不变；宽度走 dialogTheme.constraints（固定
  // 420），小屏动作行纪律不涉及（本面无动作行）。玻璃化沿用
  // glassSheet（背景启用时半透明底 + 毛玻璃），底色走 sheetColor。
  return showDialog<T4Site>(
    context: context,
    builder: (_) => Dialog(
      backgroundColor: AppBackground.sheetColor(brightness),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: DsFocusScope(
        autofocus: true,
        child: AppBackground.glassSheet(
          context,
          _SitePickerSheet(
            applyCurrent: applyCurrent,
            title: title,
            currentSiteKey: currentSiteKey,
            filter: filter,
            scopeLabel: scopeLabel,
          ),
        ),
      ),
    ),
  );
}

class _SitePickerSheet extends StatefulWidget {
  const _SitePickerSheet({
    this.applyCurrent = true,
    this.title = '选择片源',
    this.currentSiteKey,
    this.filter,
    this.scopeLabel,
  });

  final bool applyCurrent;
  final String title;

  /// 「当前使用」高亮归属；null = 跟随点播当前源（原行为）
  final String? currentSiteKey;

  /// 作用域过滤（叠在 _filtered() 链最前，null = 现状全量）
  final bool Function(T4Site)? filter;

  /// 标题旁作用域徽标（filter 非空时的语义提示）
  final String? scopeLabel;

  @override
  State<_SitePickerSheet> createState() => _SitePickerSheetState();
}

class _SitePickerSheetState extends State<_SitePickerSheet>
    with SingleTickerProviderStateMixin {
  String _keyword = '';
  String _tag = '';
  String _layout = 'list';
  bool _refreshing = false;
  // 刷新按钮旋转动画（docs/ui/SITE-PICKER-UPGRADE-DESIGN.md §2.5：800ms/圈）
  late final AnimationController _refreshSpin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 800),
  );
  final ScrollController _tagChipsController = ScrollController();
  /// tag chip 的 GlobalKey 缓存（tag → 稳定 key 实例）：GlobalObjectKey
  /// 的相等性走 `identical(value)`——「site_tag_$tag」两次运行时插值是
  /// 两个 String 对象永远匹配不上（chips 行定位恒静默失败实锤，
  /// 2026-10-17 修）；同实例 key 让渲染端与定位端互认。
  final Map<String, GlobalKey> _tagKeys = {};
  GlobalKey _tagKeyOf(String tag) =>
      _tagKeys.putIfAbsent(tag, GlobalKey.new);
  // 源列表滚动：打开首帧自动定位当前源（_locateCurrent），布局切换从顶部
  // 重新开始（不同布局步长不同，恢复旧偏移无意义）
  final ScrollController _listCtrl = ScrollController();
  bool _locatedCurrent = false;
  // 分区（多源合映第三批，规格单第四节）：扩展区/导入区翻页状态。
  // _zoneIndex 当前区；_zoneInitDone 打开后按当前源所在区定初始区
  // （只定一次，之后用户翻页为准）；两区各自独立滚动控制器
  // （定位/滚动互不串）。分区不成立时这些都不参与渲染。
  int _zoneIndex = kSitePickerZonePlugin;
  bool _zoneInitDone = false;
  final PageController _pageCtrl = PageController();
  final ScrollController _pluginListCtrl = ScrollController();
  final ScrollController _importListCtrl = ScrollController();

  /// 分区判据：扩展区 = .exe 插件站 ∪ 海阔规则站（海阔对齐批，
  /// 番茄一期口径③共用扩展区；判据单点在 SiteController
  /// .isPluginZoneSite，分区/计数/定位三处同源跟随）。
  bool _isPlugin(T4Site s) => SiteController.to.isPluginZoneSite(s.key);

  /// 分区成立判据（点播对齐凡人批笔1）：主切换面（无作用域过滤）
  /// 区签常驻——作用域内有源即分区（多源合映无内置集，分区只有插件/
  /// 导入两区，凡人三区签里的「内置」不出现）；带 filter 的作用域
  /// 面沿用旧判据（命中源里有插件站才分区），避免特化 tab 的列表
  /// 形态被无插件站作用域强行换掉。
  bool _zonesActive(List<T4Site> scoped) => widget.filter == null
      ? scoped.isNotEmpty
      : pickerZonesActive(scoped, _isPlugin);

  /// 对话框内容宽（定位前经根 GlobalKey 实测回填）：居中对话框
  /// 宽 420 与屏宽脱钩，定位步长必须按实测内容宽推算，不能再拿
  /// 屏宽估（宽屏上会过冲到列表底）。0 = 未测得，回落屏宽口径。
  final GlobalKey _rootKey = GlobalKey();
  double _sheetWidth = 0;
  double get _contentWidth => _sheetWidth > 0
      ? _sheetWidth - 32
      : MediaQuery.sizeOf(context).width - 32;
  late final TextEditingController _searchCtrl;

  @override
  void initState() {
    super.initState();
    // 状态持久化：布局/tag/搜索词跨次打开恢复（全部入口共享一份记忆）
    _layout = Pref.sitePickerLayout;
    _tag = Pref.sitePickerTag;
    _keyword = Pref.sitePickerKeyword;
    _searchCtrl = TextEditingController(text: _keyword);
    // 打开即定位：首帧后当前源滚进视口 + 当前 tag chip 滚进可视区
    //（记忆的 tag 排得靠后时——如 WEB——tag 条不再显示在开头段）
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _locateCurrent();
      _scrollTagToSelected();
      // 海阔口令剪切板顺手查（海阔对齐批）：与冷启/回前台同一
      // 服务同一去重账，不另成一路（选站场景是口令导入的高频
      // 落点，补上这一查可少等一次回前台）。
      HikerClipboardService.instance.checkNow();
    });
    // 真机自动化：弹层内部控件按 id 注册（布局循环/打开面板/刷新/全部标签/固定家族 tag）
    // + 全量源条目 site.pick.<key>（tap 语义与搜索/tag 过滤无关，全量注册）
    UiActions.bindScope('site_picker', {
      'site.layout_toggle': _cycleLayout,
      'site.layout_open': _openLayoutPicker,
      'site.refresh': _doRefresh,
      'site.tag_all': _showTagSheet,
      'site.zone_plugin': () => _goZone(kSitePickerZonePlugin),
      'site.zone_import': () => _goZone(kSitePickerZoneImport),
      'site.tag_favorite': () => _selectTag(kSitePickerFavoriteTag),
      'site.import_open': _openImportPanel,
      for (final t in kSitePickerFixedTags) 'site.tag.$t': () => _selectTag(t),
      for (final s in SiteController.to.activeSites)
        'site.pick.${s.key}': () => _pick(s),
    });
  }

  @override
  void dispose() {
    UiActions.unbindOwner('site_picker');
    _refreshSpin.dispose();
    _tagChipsController.dispose();
    _listCtrl.dispose();
    _pageCtrl.dispose();
    _pluginListCtrl.dispose();
    _importListCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  /// 打开共用导入面板（用户 2026-12-02 令）：标题行导入钮与导入
  /// 区「+」瓦片共用同一入口，面板聚合各条导入路
  /// （site_import_panel 的注册表）。导入成功后站点账是 Rx，
  /// 本弹层 Obx 自动带出新站，不必手动刷新。
  Future<void> _openImportPanel() => showSiteImportPanel(context);

  /// 自动化切区（site.zone_plugin / site.zone_import）：与指示条
  /// 点按、手势滑动同路（PageView.animateToPage 280ms 横滑）；
  /// 已在目标区或翻页器未挂载时不动。
  void _goZone(int zone) {
    if (!mounted || zone == _zoneIndex || !_pageCtrl.hasClients) return;
    _pageCtrl.animateToPage(
      zone,
      duration: kSitePickerZoneFlipDuration,
      curve: Curves.easeInOut,
    );
  }

  /// PageView 切页回调（手势与动画共用）：记当前区并整表重建
  /// （计数口径按当前区、区位指示条高亮跟随）。
  void _onZoneChanged(int zone) {
    if (zone == _zoneIndex || !mounted) return;
    setState(() => _zoneIndex = zone);
  }

  /// 某 key 所在区：不在作用域内/无当前源时回扩展区（默认首区）。
  int _zoneOfKey(String? key, List<T4Site> scoped) {
    if (key == null) return kSitePickerZonePlugin;
    for (final s in scoped) {
      if (s.key == key) {
        return _isPlugin(s) ? kSitePickerZonePlugin : kSitePickerZoneImport;
      }
    }
    return kSitePickerZonePlugin;
  }

  /// 分区首次成立时定初始区：当前源在哪区就停在哪区（避免打开
  /// 看不到当前源）；只定一次。PageController 跳页排到首帧后
  /// （挂载完成才有 clients）。在列表区 Obx 构建内同步调用，
  /// _zoneIndex 赋值后同一帧构建即按新区渲染。
  void _initZoneIfNeeded(List<T4Site> scoped, String? currentKey) {
    if (_zoneInitDone) return;
    _zoneInitDone = true;
    _zoneIndex = _zoneOfKey(currentKey, scoped);
    if (_zoneIndex != kSitePickerZonePlugin) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pageCtrl.hasClients) {
          _pageCtrl.jumpToPage(_zoneIndex);
          // 目标区网格在跳页后才构建：首帧 _locateCurrent 扑空
          // （控制器未挂载）时靠这一帧补定位（幂等，定位过即跳过）
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => _locateCurrent(),
          );
        }
      });
    }
  }

  /// 把当前源滚进视口（居中略偏上）：按布局行步长与行号推算目标偏移。
  /// 当前源被作用域/搜索/tag 滤掉时不动；刷新补出源列表后同样生效
  /// （_doRefresh 收尾再调一次）。幂等，一次打开只定位一次。
  /// 2026-10-17 根修：网格族偏移 = **行号** × 行步长（idx ~/ 列数）——
  /// 原 `idx * stride` 只对单列列表成立，网格下过冲列数倍定位失效
  void _locateCurrent() {
    if (_locatedCurrent || !mounted) return;
    // 首帧布局已完成（本方法恒在 postFrame 后调用）：先实测根宽，
    // 步长按对话框内容宽算（见 _sheetWidth 注释）
    final rootW = _rootKey.currentContext?.size?.width;
    if (rootW != null && rootW > 0) _sheetWidth = rootW;
    final currentKey =
        widget.currentSiteKey ?? SiteController.to.current.value?.key;
    if (currentKey == null) return;
    // 分区模式：定位到当前源所在区的透视网格（步长 = 透视卡步长，
    // 行号 = 区内序号 ~/ 每行三张；控制器用该区自己的）
    final scoped = _scopedSites();
    if (_zonesActive(scoped)) {
      final zone = _zoneOfKey(currentKey, scoped);
      final zones = partitionPickerZones(_filtered(scoped), _isPlugin);
      final zoneSites =
          zone == kSitePickerZonePlugin ? zones.plugin : zones.imported;
      final idx = zoneSites.indexWhere((s) => s.key == currentKey);
      if (idx < 0) return;
      final ctrl =
          zone == kSitePickerZonePlugin ? _pluginListCtrl : _importListCtrl;
      if (!ctrl.hasClients) return;
      _locatedCurrent = true;
      final pos = ctrl.position;
      final stride = sitePickerPerspectiveStride(_contentWidth);
      // 导入区首格是「+」瓦片：行号按网格下标推（区内序号 + 1），
      // 与列表区渲染同口径（pickerZoneGridIndexOf），否则当前源
      // 在导入区时定位偏一行
      final gridIdx = pickerZoneGridIndexOf(
        zone: zone,
        siteIndex: idx,
        hasImportAction: true,
      );
      final row = gridIdx ~/ kSitePickerPerspectivePerRow;
      ctrl.jumpTo(
        (row * stride - (pos.viewportDimension - stride) / 2).clamp(
          0.0,
          pos.maxScrollExtent,
        ),
      );
      return;
    }
    if (!_listCtrl.hasClients) return;
    final idx =
        _filtered(scoped).indexWhere((s) => s.key == currentKey);
    if (idx < 0) return;
    _locatedCurrent = true;
    final pos = _listCtrl.position;
    final stride = sitePickerItemStride(_layout, _contentWidth);
    final row = idx ~/ sitePickerPerRowOf(_layout);
    _listCtrl.jumpTo(
      (row * stride - (pos.viewportDimension - stride) / 2).clamp(
        0.0,
        pos.maxScrollExtent,
      ),
    );
  }

  /// 打开首帧把记忆的当前 tag chip 滚进视口（用户诉求：至少可视区域
  /// 有当前选中的那个 tag；chips 行 cacheExtent 已放大全量构建，key ctx
  /// 恒可用）——与面板选后定位共用同一 key 缓存
  void _scrollTagToSelected() {
    if (!mounted) return;
    final tag = _tag.isEmpty ? '全部' : _tag;
    final ctx = _tagKeyOf(tag).currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      duration: const Duration(milliseconds: 200),
      alignment: 0.3,
    );
  }

  /// 静默循环切下一档布局（UI 按钮已改开面板；此函数保留给真机自动化
  /// site.layout_toggle——循环语义无面板等待成本，验收清单要求保留）
  void _cycleLayout() {
    final i = kSitePickerLayouts.indexOf(_layout);
    _layout = kSitePickerLayouts[(i + 1) % kSitePickerLayouts.length];
    Pref.setSitePickerLayout(_layout);
    setState(() {});
    _relayoutToCurrent();
  }

  /// 布局切换后按新布局步长重新定位当前源（2026-10-17 用户实锤：原
  /// 「切布局回顶部」在其他布局上等于丢失定位，长列表要手动找）——
  /// 面板选与自动化循环两条切换路径共用
  void _relayoutToCurrent() {
    _locatedCurrent = false;
    WidgetsBinding.instance.addPostFrameCallback((_) => _locateCurrent());
  }

  /// 布局盒子：打开底部面板一次选中（docs/ui/SITE-PICKER-UPGRADE-DESIGN.md §2.2）
  Future<void> _openLayoutPicker() async {
    final picked = await showSiteLayoutPicker(context, current: _layout);
    if (picked == null || picked == _layout || !mounted) return;
    setState(() => _layout = picked);
    Pref.setSitePickerLayout(_layout);
    _relayoutToCurrent();
  }

  /// 刷新源列表（docs/ui/SITE-PICKER-UPGRADE-DESIGN.md §2.3）：
  /// 按钮转圈禁点、列表可正常浏览；完成后按数量增减/不变/失败三态 toast
  Future<void> _doRefresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    _refreshSpin.repeat();
    // 分区模式且停在扩展区：刷新 = 装载器按落盘账对账（插件站不走
    // profile/本地扫描路），delta 与总数都按插件站口径算；其余情况
    // 沿原路（重拉 profile＋重扫本地源），语义不变
    final scopedBefore = _scopedSites();
    final inPluginZone =
        _zonesActive(scopedBefore) && _zoneIndex == kSitePickerZonePlugin;
    final int delta;
    final int totalAfter;
    if (inPluginZone) {
      final before = scopedBefore.where(_isPlugin).length;
      await FxpLoader.instance.syncIntoSites();
      totalAfter = _scopedSites().where(_isPlugin).length;
      delta = totalAfter - before;
    } else {
      delta = await SiteController.to.refreshActiveWithLocal();
      totalAfter = SiteController.to.sites.length;
    }
    if (mounted) {
      setState(() => _refreshing = false);
      _refreshSpin
        ..stop()
        ..value = 0;
      // 空态进来的（打开时无源）：列表首帧挂载后再定位
      WidgetsBinding.instance.addPostFrameCallback((_) => _locateCurrent());
    }
    // -1 在原路是「刷新失败」哨兵；扩展区对账无失败哨兵，delta=-1
    // 是真减少 1 个，须落 default 分支（when 守卫区分）
    final refreshFailed = !inPluginZone && delta == -1;
    switch (delta) {
      case -1 when refreshFailed:
        SmartDialog.showToast('刷新失败，请检查网络或接口配置');
      case 0:
        SmartDialog.showToast('已刷新，共 $totalAfter 个源');
      case > 0:
        SmartDialog.showToast('已刷新，新增 $delta 个源');
      default:
        SmartDialog.showToast('已刷新，减少 ${-delta} 个源');
    }
  }

  /// 作用域内的源（自定义标签页 filter 非空时 = 命中源；null = 全量）——
  /// tag 行与计数联动收窄（2026-10-03 用户实锤：换源弹层 tag 未联动，
  /// 全量 tag 点了无命中源）。基集 = activeSites（禁用源全入口不可见，
  /// SOURCE-CHECK-DESIGN §五消费点 1/6）
  List<T4Site> _scopedSites() {
    final all = SiteController.to.activeSites.toList();
    return widget.filter == null ? all : all.where(widget.filter!).toList();
  }

  void _pick(T4Site s) {
    if (widget.applyCurrent) {
      SiteController.to.setCurrent(s);
    }
    Navigator.of(context).pop(s);
  }

  void _selectTag(String tag) {
    setState(() => _tag = tag);
    Pref.setSitePickerTag(tag);
  }

  List<String> get _tags {
    final set = <String>{};
    for (final s in _scopedSites()) {
      final m = RegExp(r'\[[^\]]+\]').firstMatch(s.name);
      if (m != null) set.add(m.group(0)!);
    }
    // 固定家族 tag 排在动态 [xx] tag 之后（全部 → 动态 → 固定）；
    // 无命中源的固定 tag 隐藏（2026-10-03 用户拍板：点了只会出空态的
    // tag 没有存在价值）
    final tags = set.toList()..sort();
    final scoped = _scopedSites();
    return [
      '全部',
      // 收藏伪 tag（站点收藏批）：作用域内有收藏站才出现——无命中
      // 隐藏，同固定家族 tag 口径（点了只会出空态的 tag 不存在）
      if (scoped.any((s) => SiteController.to.isSiteFavorite(s.key)))
        kSitePickerFavoriteTag,
      ...tags,
      ...kSitePickerFixedTags.where(
        (t) => scoped.any((s) => matchSiteFamilyTag(s, t)),
      ),
    ];
  }

  List<T4Site> _filtered(List<T4Site> sites) {
    // 作用域过滤（自定义标签页）置链最前——tag/关键词在其结果内叠加
    var result = widget.filter == null
        ? sites
        : sites.where(widget.filter!).toList();
    final tag = _tag;
    // tag 已不在当前 tag 表（源增删/作用域收窄后残留的旧记忆）→ 视同
    // 「全部」不过滤
    if (tag.isNotEmpty && tag != '全部' && _tags.contains(tag)) {
      result = tag == kSitePickerFavoriteTag
          ? favoritePickerSites(result, SiteController.to.favoriteSiteKeys)
          : kSitePickerFixedTags.contains(tag)
              ? result.where((s) => matchSiteFamilyTag(s, tag)).toList()
              : result.where((s) => s.name.contains(tag)).toList();
    }
    if (_keyword.isNotEmpty) {
      final kw = _keyword.toLowerCase();
      result = result
          .where(
            (s) =>
                s.name.toLowerCase().contains(kw) ||
                s.key.toLowerCase().contains(kw),
          )
          .toList();
    }
    return result;
  }

  /// 标题行右侧源数量统计（§2.4）：matched == total 即视为未筛选；
  /// tag 残留旧记忆等「过滤实际无效」的形态自动归入未筛选，避免
  /// 「共 81 个源 · 匹配 81」的怪文案。sites 是 RxList，刷新增删即时联动。
  /// 作用域模式（自定义标签页）total = 命中源总数
  Widget _countText(ColorScheme cs) {
    return Obx(() {
      final scoped = _scopedSites();
      // 计数口径（多源合映第三批）：分区成立且 kSitePickerCountByZone
      // 开时，total/matched 收窄到当前区子集（暂按「当前区数量」
      // 实现，用户未定版——切换只改 site_picker_zones 的常量）；
      // 否则沿 DS 原全量口径。_zoneIndex 是 State 字段，切区
      // setState 会连带本 Obx 重建，数字随区走。
      final base = (kSitePickerCountByZone && _zonesActive(scoped))
          ? partitionPickerZones(scoped, _isPlugin)
          : null;
      final effective = base == null
          ? scoped
          : (_zoneIndex == kSitePickerZonePlugin
              ? base.plugin
              : base.imported);
      final total = effective.length;
      final matched = _filtered(effective).length;
      return Text(
        matched == total ? '共 $total 个源' : '共 $total 个源 · 匹配 $matched',
        style: TextStyle(fontSize: Ds.fsCaption, color: cs.outline),
      );
    });
  }

  /// 全部标签底部面板（容器结构同点播分类面板）：选完关面板并让 chips 行定位。
  /// 背景启用时玻璃化（半透明底 + 毛玻璃），与主弹层一致
  Future<void> _showTagSheet() async {
    final picked = await showAppSheetBox<String>(
      context,
      backgroundColor: AppBackground.sheetColor(
        Theme.of(context).colorScheme.brightness,
      ),
      builder: (context) => AppBackground.glassSheet(
        context,
        SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.5,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 6, 16, 8),
                  child: Text(
                    '全部标签',
                    style: TextStyle(
                      fontSize: Ds.fsHead,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final tag in _tags)
                            PillButton(
                              tag,
                              selected:
                                  _tag == tag || (tag == '全部' && _tag.isEmpty),
                              onTap: () => Navigator.pop(context, tag),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    _selectTag(picked);
    // ctx 来自 _tagKeyOf（State 持有的稳定 key 实例，与 chips 渲染端
    // 同一对象）；mounted 守卫已确保 State 存活，无跨 gap 风险
    final ctx = _tagKeyOf(picked).currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        // ignore: use_build_context_synchronously
        ctx,
        duration: const Duration(milliseconds: 200),
        alignment: 0.3,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final height = MediaQuery.sizeOf(context).height;
    return Padding(
      key: _rootKey,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: SizedBox(
        // 居中对话框上下各留 24 inset：内容高 0.8→0.78 防溢出
        height: height * 0.78,
        child: Column(
          children: [
            // 标题行：左侧标题，右侧源数量统计（筛选后追加「· 匹配 M」，
            // docs/ui/SITE-PICKER-UPGRADE-DESIGN.md §2.4）
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Text(
                    widget.title,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  // 作用域徽标（自定义标签页换源时的语义提示）
                  if (widget.scopeLabel != null) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: cs.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        widget.scopeLabel!,
                        style: TextStyle(
                          fontSize: Ds.fsCaption,
                          color: cs.primary,
                        ),
                      ),
                    ),
                  ],
                  const Spacer(),
                  _countText(cs),
                ],
              ),
            ),
            // 搜索框（背景启用时玻璃填充，与搜索页同款胶囊语言）
            Row(
              children: [
                Expanded(
                  child: ClearableTextField(
                    controller: _searchCtrl,
                    onChanged: (v) {
                      _keyword = v.trim();
                      Pref.setSitePickerKeyword(_keyword);
                      setState(() {});
                    },
                    style: const TextStyle(fontSize: Ds.fsTitle),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: '搜索源...',
                      hintStyle: TextStyle(
                        fontSize: Ds.fsTitle,
                        color: cs.outline.withValues(alpha: 0.9),
                      ),
                      prefixIcon: const Icon(
                        Icons.search_rounded,
                        size: Ds.ic3,
                      ),
                      prefixIconColor: cs.outline,
                      filled: true,
                      fillColor:
                          AppBackground.glassSurface(cs.brightness) ??
                          cs.surfaceContainerHigh,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(Ds.r3),
                        borderSide: BorderSide.none,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(Ds.r3),
                        borderSide: BorderSide(
                          color: cs.outline.withValues(alpha: 0.28),
                          width: 0.8,
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(Ds.r3),
                        borderSide: BorderSide(
                          color: cs.primary.withValues(alpha: 0.55),
                          width: 1.1,
                        ),
                      ),
                    ),
                  ),
                ),
                // 导入 + 刷新 + 布局盒子三个按钮（导入在最前：没源时
                // 先导入再谈刷新/形态；刷新次之、布局最后，
                // docs/ui/SITE-PICKER-UPGRADE-DESIGN.md §2.3；40×40 规格见 §2.5）
                const SizedBox(width: 4),
                IconButton(
                  tooltip: '导入源',
                  constraints: const BoxConstraints(
                    minWidth: 40,
                    minHeight: 40,
                  ),
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.add, size: 22),
                  onPressed: _openImportPanel,
                ),
                IconButton(
                  tooltip: '刷新源列表',
                  onPressed: _refreshing ? null : _doRefresh,
                  constraints: const BoxConstraints(
                    minWidth: 40,
                    minHeight: 40,
                  ),
                  padding: EdgeInsets.zero,
                  icon: RotationTransition(
                    turns: _refreshSpin,
                    child: const Icon(Icons.refresh_rounded, size: 22),
                  ),
                ),
                IconButton(
                  tooltip: '布局',
                  // 固定「格子」隐喻图标，不随当前布局变化（同点播页布局按钮语义）
                  constraints: const BoxConstraints(
                    minWidth: 40,
                    minHeight: 40,
                  ),
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.grid_view_outlined, size: 22),
                  onPressed: _openLayoutPicker,
                ),
              ],
            ),
            const SizedBox(height: 10),
            // tag 过滤：横向 chips + 右侧固定展开按钮（同点播分类栏，全量 tag 走底部面板）
            SizedBox(
              height: Ds.chipRowHeight,
              child: Row(
                children: [
                  Expanded(
                    child: ListView.separated(
                      controller: _tagChipsController,
                      scrollDirection: Axis.horizontal,
                      // 尾部长 tag（如 WEB）默认在构建窗口外：放大缓存窗
                      // 让全量 chip 常驻构建（tag 数有限），选中定位的
                      // key ctx 恒可用（2026-10-17 与 key 缓存配对修）
                      scrollCacheExtent: const ScrollCacheExtent.pixels(4000),
                      itemCount: _tags.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 6),
                      itemBuilder: (context, i) {
                        final tag = _tags[i];
                        final selected =
                            _tag == tag || (tag == '全部' && _tag.isEmpty);
                        // Center：横向 ListView 垂直约束 tight，转松约束按内容高
                        return Center(
                          child: PillButton(
                            tag,
                            key: _tagKeyOf(tag),
                            selected: selected,
                            onTap: () => _selectTag(tag),
                          ),
                        );
                      },
                    ),
                  ),
                  SizedBox(
                    width: 28,
                    child: IconButton(
                      tooltip: '全部标签',
                      iconSize: 15,
                      color: cs.onSurfaceVariant,
                      constraints: const BoxConstraints(
                        minWidth: 28,
                        minHeight: 28,
                      ),
                      padding: EdgeInsets.zero,
                      icon: const Icon(Icons.expand_more),
                      onPressed: _showTagSheet,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            // 源列表（响应式：站点增删/切换即时刷新）
            Expanded(
              child: Obx(() {
                final all = _scopedSites();
                // 收藏表同步段快照：注册 Obx 依赖（收藏态变更即重建）
                // + 给惰性 itemBuilder 提供普通 List 读（布局阶段读
                // Rx 不注册依赖，见 AGENTS.md 响应式纪律）
                final favKeys = SiteController.to.favoriteSiteKeys.toList();
                // AI 修复置顶（2026-12-02 用户令）：已修复生效版居首，
                // 分区与四布局同吃这份顺序（健康账针序＝修复新→旧）
                final sites = applyRepairPinOrder(
                  _filtered(all),
                  (s) => s.key,
                  SiteHealthStore.instance.pinnedEffectiveKeys,
                );
                final currentKey =
                    widget.currentSiteKey ??
                    SiteController.to.current.value?.key;
                // 分区模式（多源合映第三批，规格单第四节）：分区成立
                // 且过滤后仍有站 → 列表区换「两区翻页＋三列透视卡」
                // （固定头三行不动）。成立判据见 _zonesActive：主面
                // 区签常驻（点播对齐凡人批笔1），作用域面沿旧判据；
                // 分区不成立走下方原四布局。全空（sites 为空）先落
                // 下方原空态三分，不进分区。
                if (sites.isNotEmpty && _zonesActive(all)) {
                  _initZoneIfNeeded(all, currentKey);
                  final zones = partitionPickerZones(sites, _isPlugin);
                  return SitePickerListArea(
                    pluginSites: zones.plugin,
                    importSites: zones.imported,
                    zoneIndex: _zoneIndex,
                    onZoneChanged: _onZoneChanged,
                    pageController: _pageCtrl,
                    pluginListController: _pluginListCtrl,
                    importListController: _importListCtrl,
                    currentKey: currentKey,
                    favoriteKeys: favKeys,
                    onPick: _pick,
                    onShowActions: (s) => showSiteActionsSheet(context, s),
                    onImportTap: _openImportPanel,
                    emptyText:
                        (_keyword.isNotEmpty ||
                            (_tag.isNotEmpty && _tag != '全部'))
                        ? '没有匹配的源'
                        : '暂无片源',
                  );
                }
                if (sites.isEmpty) {
                  // 空态三分：全局源空 → 引导刷新；作用域内空 → 范围文案；
                  // 筛选无结果 → 现状文案
                  if (SiteController.to.sites.isEmpty) {
                    return Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '暂无片源',
                            style: TextStyle(
                              fontSize: Ds.fsBody,
                              color: cs.outline,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '点右上角刷新试试',
                            style: TextStyle(
                              fontSize: Ds.fsCaption,
                              color: cs.outline.withValues(alpha: 0.8),
                            ),
                          ),
                        ],
                      ),
                    );
                  }
                  return Center(
                    child: Text(
                      widget.filter != null ? '该范围暂无源' : '没有匹配的源',
                      style: TextStyle(fontSize: Ds.fsBody, color: cs.outline),
                    ),
                  );
                }
                return switch (_layout) {
                  'grid' => GridView.builder(
                    controller: _listCtrl,
                    padding: const EdgeInsets.only(top: 4, bottom: 4),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                          childAspectRatio: 0.98,
                        ),
                    itemCount: sites.length,
                    itemBuilder: (context, i) => _gridItem(
                      context,
                      sites[i],
                      currentKey == sites[i].key,
                      favKeys.contains(sites[i].key),
                    ),
                  ),
                  'compact' => GridView.builder(
                    controller: _listCtrl,
                    padding: const EdgeInsets.only(top: 4, bottom: 4),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 4,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                          childAspectRatio: 1.1,
                        ),
                    itemCount: sites.length,
                    itemBuilder: (context, i) => _compactItem(
                      context,
                      sites[i],
                      currentKey == sites[i].key,
                      favKeys.contains(sites[i].key),
                    ),
                  ),
                  'icons' => GridView.builder(
                    controller: _listCtrl,
                    padding: const EdgeInsets.only(top: 4, bottom: 4),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 5,
                          mainAxisSpacing: 6,
                          crossAxisSpacing: 6,
                          childAspectRatio: 1.0,
                        ),
                    itemCount: sites.length,
                    itemBuilder: (context, i) => _iconItem(
                      context,
                      sites[i],
                      currentKey == sites[i].key,
                      favKeys.contains(sites[i].key),
                    ),
                  ),
                  _ => ListView.separated(
                    controller: _listCtrl,
                    itemCount: sites.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 4),
                    itemBuilder: (context, i) {
                      final s = sites[i];
                      final isCurrent = currentKey == s.key;
                      // TV：列表项（DsFocusable 焦点视觉 + OK 换源，二期）
                      return DsFocusable(
                        showBadge: false,
                        borderRadius: 12,
                        onActivate: () => _pick(s),
                        onMenu: () => showSiteActionsSheet(context, s),
                        onLongPressActivate: () =>
                            showSiteActionsSheet(context, s),
                        child: Material(
                          color: isCurrent
                              ? cs.primary.withValues(alpha: 0.10)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(12),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () => _pick(s),
                            onLongPress: () => showSiteActionsSheet(context, s),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(12),
                                border: isCurrent
                                    ? Border.all(color: cs.primary, width: 1.2)
                                    : null,
                              ),
                              height: 44,
                              child: Row(
                                children: [
                                  SourceIcon(s),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          s.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: Ds.fsTitle,
                                            color: isCurrent
                                                ? cs.primary
                                                : cs.onSurface,
                                            fontWeight: isCurrent
                                                ? FontWeight.w600
                                                : FontWeight.w400,
                                          ),
                                        ),
                                        SiteRepairReasonLine(site: s),
                                      ],
                                    ),
                                  ),
                                  if (favKeys.contains(s.key))
                                    Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: Icon(
                                        Icons.star_rounded,
                                        size: 16,
                                        color: AppColors.warning,
                                      ),
                                    ),
                                  SiteRepairChip(site: s),
                                  if (isCurrent)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: cs.primary.withValues(
                                          alpha: 0.12,
                                        ),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        '当前使用',
                                        style: TextStyle(
                                          fontSize: Ds.fsCaption,
                                          color: cs.primary,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                };
              }),
            ),
          ],
        ),
      ),
    );
  }

  Widget _gridItem(
    BuildContext context,
    T4Site s,
    bool isCurrent,
    bool isFavorite,
  ) {
    final cs = Theme.of(context).colorScheme;
    // TV：网格项（DsFocusable 焦点视觉 + OK 换源）
    return DsFocusable(
      showBadge: false,
      borderRadius: 12,
      onActivate: () => _pick(s),
      onMenu: () => showSiteActionsSheet(context, s),
      onLongPressActivate: () => showSiteActionsSheet(context, s),
      child: Material(
        color: isCurrent ? cs.primary.withValues(alpha: 0.08) : cs.surface,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _pick(s),
          onLongPress: () => showSiteActionsSheet(context, s),
          child: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isCurrent
                    ? cs.primary
                    : cs.outline.withValues(alpha: 0.2),
                width: isCurrent ? 1.2 : 1,
              ),
            ),
            child: Stack(
              children: [
                // 图标固定 44×44 且严格居中：SourceIcon 外再包一层同尺寸
                // SizedBox+Center，防不同 logo 源图比例/加载态导致视觉大小不一
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 44,
                        height: 44,
                        child: Center(
                          child: SourceIcon(s, size: 44, radius: 10),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        s.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.2,
                          color: isCurrent ? cs.primary : cs.onSurface,
                          fontWeight: isCurrent
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
                if (isCurrent)
                  Positioned(
                    right: 0,
                    top: 0,
                    child: Icon(
                      Icons.check_circle,
                      size: 16,
                      color: cs.primary,
                    ),
                  ),
                if (isFavorite)
                  Positioned(
                    left: 0,
                    top: 0,
                    child: Icon(
                      Icons.star_rounded,
                      size: 16,
                      color: AppColors.warning,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 紧凑 4 列：34 方形圆角小图标 + 单行小字名（当前源描边 + 角标同网格）
  Widget _compactItem(
    BuildContext context,
    T4Site s,
    bool isCurrent,
    bool isFavorite,
  ) {
    final cs = Theme.of(context).colorScheme;
    // TV：紧凑项（DsFocusable 焦点视觉 + OK 换源）
    return DsFocusable(
      showBadge: false,
      borderRadius: 10,
      onActivate: () => _pick(s),
      onMenu: () => showSiteActionsSheet(context, s),
      onLongPressActivate: () => showSiteActionsSheet(context, s),
      child: Material(
        color: isCurrent ? cs.primary.withValues(alpha: 0.08) : cs.surface,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => _pick(s),
          onLongPress: () => showSiteActionsSheet(context, s),
          child: Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isCurrent
                    ? cs.primary
                    : cs.outline.withValues(alpha: 0.2),
                width: isCurrent ? 1.2 : 1,
              ),
            ),
            child: Stack(
              children: [
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 34,
                        height: 34,
                        child: Center(
                          child: SourceIcon(s, size: 34, radius: 8),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        s.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11,
                          height: 1.15,
                          color: isCurrent ? cs.primary : cs.onSurface,
                          fontWeight: isCurrent
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
                if (isCurrent)
                  Positioned(
                    right: 0,
                    top: 0,
                    child: Icon(
                      Icons.check_circle,
                      size: 14,
                      color: cs.primary,
                    ),
                  ),
                if (isFavorite)
                  Positioned(
                    left: 0,
                    top: 0,
                    child: Icon(
                      Icons.star_rounded,
                      size: 14,
                      color: AppColors.warning,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 纯图标 5 列：42 圆形图标无文字（最快视觉扫描），长按 Tooltip 显名；
  /// 当前源右上角标
  Widget _iconItem(
    BuildContext context,
    T4Site s,
    bool isCurrent,
    bool isFavorite,
  ) {
    final cs = Theme.of(context).colorScheme;
    // TV：图标项（DsFocusable 焦点视觉 + OK 换源）
    return DsFocusable(
      showBadge: false,
      borderRadius: 21,
      onActivate: () => _pick(s),
      onMenu: () => showSiteActionsSheet(context, s),
      onLongPressActivate: () => showSiteActionsSheet(context, s),
      child: Tooltip(
        message: s.name,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => _pick(s),
            onLongPress: () => showSiteActionsSheet(context, s),
            child: SizedBox(
              width: double.infinity,
              height: double.infinity,
              child: Stack(
                children: [
                  Center(
                    child: isCurrent
                        ? Container(
                            padding: const EdgeInsets.all(2),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: cs.primary, width: 1.6),
                            ),
                            child: SourceIcon(s, size: 38, radius: 19),
                          )
                        : SourceIcon(s, size: 42, radius: 21),
                  ),
                  if (isCurrent)
                    Positioned(
                      right: 2,
                      top: 2,
                      child: Icon(
                        Icons.check_circle,
                        size: 15,
                        color: cs.primary,
                      ),
                    ),
                  if (isFavorite)
                    Positioned(
                      left: 2,
                      top: 2,
                      child: Icon(
                        Icons.star_rounded,
                        size: 13,
                        color: AppColors.warning,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
