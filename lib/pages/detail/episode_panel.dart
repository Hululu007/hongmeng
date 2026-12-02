import 'package:ds_player/pages/common/focus/tv_slider.dart';
import 'package:ds_player/common/t4_image.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/common/focus/ds_focusable.dart';
import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/common/widgets/pill_button.dart';
import 'package:ds_player/pages/detail/binge_mode.dart' show bingeSubtitle;
import 'package:ds_player/utils/app_background.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/utils/vod_name_text.dart';
import 'package:ds_player/utils/wide_layout.dart';
import 'package:ds_player/pages/detail/detail_controller.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/services/history_service.dart';
import 'package:ds_player/utils/platform_utils.dart';
import 'package:ds_player/utils/storage_pref.dart';
// material_ui fork 的 Theme 是独立 InheritedWidget：这里若 import
// flutter/material，Theme.of 拿不到主题 → 回落 M3 默认紫（选集格紫色的根因）
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

/// 选集面板（docs/ui/UI-DESIGN.md §一.4）：
/// 线路胶囊 + 长剧集 50/组分页 + 正/倒序 + 定位当前集。
class EpisodeGrid extends StatefulWidget {
  const EpisodeGrid({
    super.key,
    required this.episodes,
    required this.currentIndex,
    required this.onSelected,
    this.lines,
    this.currentLine,
    this.onLineChanged,
    this.orderReversed = false,
    this.onToggleOrder,
    this.historyEpisode = -1,
    this.historyHasPosition = false,
  });

  final List<T4Episode> episodes;
  final int currentIndex;
  final ValueChanged<int> onSelected;
  final List<T4PlayLine>? lines;
  final int? currentLine;
  final ValueChanged<int>? onLineChanged;

  /// 已看灰显基线（点播对齐凡人批笔5）：历史线路的记录集下标
  /// 与其是否有进度，宿主从 HistoryService 读后传入；-1 不灰显
  final int historyEpisode;
  final bool historyHasPosition;

  /// 播放顺序（宿主 controller 持有）：翻的是整个播放序列，
  /// playPrev/playNext/自动连播同步方向——仅翻本列表显示会导致
  /// 「列表倒了、播放还是原顺序」
  final bool orderReversed;
  final VoidCallback? onToggleOrder;

  @override
  State<EpisodeGrid> createState() => _EpisodeGridState();
}

/// 选集分页大小（弹层/详情两形态共用，P3-3 上提）
const int kEpisodePageSize = 50;

/// 长段先行显示集数（点播对齐凡人批笔5，照凡人 _epVisibleCount
/// =24）：分组内先出 24 集，余下点「展开全部」才铺开——长组
/// 首屏布局成本与滚动定位都更稳；≤24 集的组不出现展开行。
const int kEpisodePreviewCount = 24;

/// 已看判定（点播对齐凡人批笔5）：历史记录集之前的集 = 已看
/// （灰显）；记录集本身有进度 = 已开始看（同样灰显）。
/// [historyEpisode] 为历史线路上的记录集下标，-1 = 无记录或
/// 当前查看的不是历史线路（整表不灰）。纯函数，单测锚定。
bool episodeWatched(
  int index,
  int historyEpisode,
  bool historyHasPosition,
) =>
    historyEpisode >= 0 &&
    (index < historyEpisode ||
        (index == historyEpisode && historyHasPosition));

/// 已看基线读取（点播对齐凡人批笔5）：历史记录属于播放线路——
/// 当前查看线路与播放线路一致、且历史存档的线路相符才有基线；
/// 预览其它线路/无历史一律 -1（整表不灰）。详情板/弹层/刷剧
/// 三处共用同一口径。
({int episode, bool hasPosition}) episodeHistoryBaseline(DetailController c) {
  const none = (episode: -1, hasPosition: false);
  final hist = HistoryService.to.get(c.site.key, c.vod.vodId);
  if (hist == null) return none;
  if (c.displayLine != c.lineIndex.value) return none;
  if ((hist['lineIndex'] as int? ?? -1) != c.lineIndex.value) return none;
  final ep = hist['episodeIndex'] as int? ?? -1;
  return (
    episode: ep,
    hasPosition: ep >= 0 && ((hist['position'] as int? ?? 0) > 0),
  );
}

/// 长段展开/收起行（点播对齐凡人批笔5）：分组集数超过
/// [kEpisodePreviewCount] 时出现在网格下方（两形态共用）
Widget episodeExpandToggle(
  BuildContext context, {
  required int total,
  required bool expanded,
  required VoidCallback onToggle,
}) {
  return InkWell(
    onTap: onToggle,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            expanded ? '收起' : '展开全部 $total 集',
            style: TextStyle(fontSize: 12, color: AppColors.text2),
          ),
          Icon(
            expanded ? Icons.expand_less : Icons.expand_more,
            size: 16,
            color: AppColors.text2,
          ),
        ],
      ),
    ),
  );
}

/// 选集工具行（弹层 EpisodeGrid / 详情 EpisodeBoard 两形态共用，P3-3 上提）：
/// 分页 chips + 正/倒序 + 布局设置入口。差异由参数注入——弹层 chips 高 32、
/// 按钮默认规格；详情 chips 高 28、按钮 zero-padding 紧凑规格（紧凑态还原
/// Board 原视觉，非紧凑态还原 Grid 原视觉）。
Widget episodeToolbar(
  BuildContext context, {
  required int groupCount,
  required int pageGroup,
  required int total,
  required ValueChanged<int> onPageChanged,
  required bool orderReversed,
  required VoidCallback? onToggleOrder,
  required int columns,
  required double chipsHeight,
  bool compactButtons = false,
}) {
  final groups = List<int>.generate(groupCount, (i) => i);
  final btnPadding = compactButtons ? EdgeInsets.zero : null;
  final btnConstraints = compactButtons
      ? const BoxConstraints(minWidth: 36, minHeight: 32)
      : null;
  return Row(
    children: [
      if (groupCount > 1)
        Expanded(
          child: SizedBox(
            height: chipsHeight,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: groups.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (context, i) => Center(
                child: PillButton(
                  '${i * kEpisodePageSize + 1}-'
                  '${((i + 1) * kEpisodePageSize).clamp(0, total)}',
                  selected: pageGroup == i,
                  onTap: () => onPageChanged(i),
                ),
              ),
            ),
          ),
        )
      else
        const Spacer(),
      IconButton(
        tooltip: orderReversed ? '切回正序' : '切为倒序',
        padding: btnPadding,
        constraints: btnConstraints,
        icon: Icon(
          orderReversed ? Icons.arrow_downward : Icons.arrow_upward,
          size: 18,
        ),
        onPressed: onToggleOrder,
      ),
      // 布局设置弹窗入口（列数档位 + 按钮高度滑块，2026-09-17 需求）
      IconButton(
        tooltip: '布局：每行 $columns 个（点击设置）',
        padding: btnPadding,
        constraints: btnConstraints,
        icon: Icon(
          columns == 1 ? Icons.view_list_outlined : Icons.grid_view_outlined,
          size: 18,
        ),
        onPressed: () => showEpisodeLayoutPicker(context),
      ),
    ],
  );
}

/// 当前分页组内的集索引切片（正/倒序）
List<int> episodeSliceIndices(
  int total,
  int pageGroup,
  int pageSize,
  bool reversed,
) {
  final start = pageGroup * pageSize;
  var slice = List<int>.generate(
    (start + pageSize).clamp(0, total) - start,
    (i) => start + i,
  );
  if (reversed) {
    slice = slice.reversed.toList();
  }
  return slice;
}

/// 选集格（EpisodeGrid/EpisodeSliverView 共用）
Widget buildEpisodeTile(
  BuildContext context,
  ColorScheme cs, {
  required String name,
  required bool selected,
  required VoidCallback onTap,
  bool autofocus = false,
  // 已看灰显（点播对齐凡人批笔5）：已看集文字转三级灰，
  // 选中态（主色底白字）优先不灰
  bool watched = false,
}) {
  // TV 焦点接入（详情/弹层两形态共用此函数，一处覆盖）：焦点视觉 + OK
  // 选集；触摸形态无键盘源零影响
  return DsFocusable(
    onActivate: onTap,
    autofocus: autofocus,
    borderRadius: 7,
    child: Material(
      color: selected ? cs.primary : Colors.grey.withValues(alpha: 0.18),
      borderRadius: BorderRadius.circular(7),
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: onTap,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5),
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                color: selected
                    ? cs.onPrimary
                    : (watched ? AppColors.text3 : AppColors.text2),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// 选集布局控制器（详情面板 EpisodeBoard 与播放器弹层 EpisodeGrid 共用，
/// 2026-09-17 需求）：列数 + 按钮高度，写值即持久化并通知所有消费视图
class EpisodeLayoutController extends GetxController {
  static EpisodeLayoutController get to =>
      Get.isRegistered<EpisodeLayoutController>()
          ? Get.find()
          : Get.put(EpisodeLayoutController());

  /// 每行列数（1=单列列表形态）
  final columns = Pref.episodeColumns.obs;

  /// 选集按钮高度（逻辑像素 28-72）
  final tileHeight = Pref.episodeTileHeight.obs;

  void setColumns(int v) {
    // TV/横屏档放宽 12 列（原型 03 epgrid 12 列；宽屏选集格多列一屏多行）
    columns.value = v.clamp(1, isLandscapeUiForm ? 12 : 6);
    Pref.setEpisodeColumns(v);
  }

  void setTileHeight(double v) {
    tileHeight.value = v.clamp(28.0, 72.0);
    Pref.setEpisodeTileHeight(v);
  }
}

/// 选集布局设置弹窗（交互对齐点播/搜索的布局底部面板）：布局档单选 +
/// 按钮高度连续滑块，两处选集面板共用同一设置，改动即时生效
Future<void> showEpisodeLayoutPicker(BuildContext context) {
  final cs = Theme.of(context).colorScheme;
  return showAppSheetBox<void>(
    context,
    backgroundColor: AppBackground.sheetColor(cs.brightness),
    // 横屏档多一列「每行 12 个」+ 滑块，默认半高弹窗装不下（tv34 溢出 80px）
    builder: (context) => AppBackground.glassSheet(
      context,
      const _EpisodeLayoutSheet(),
    ),
  );
}

/// 弹窗主体（State 化为了注册 UiActions：layout.1~6 档位自动化直驱）
class _EpisodeLayoutSheet extends StatefulWidget {
  const _EpisodeLayoutSheet();

  @override
  State<_EpisodeLayoutSheet> createState() => _EpisodeLayoutSheetState();
}

class _EpisodeLayoutSheetState extends State<_EpisodeLayoutSheet> {
  static List<(int, String)> get _entries => [
    const (1, '列表布局'),
    const (2, '每行 2 个'),
    const (3, '每行 3 个'),
    const (4, '每行 4 个'),
    const (5, '每行 5 个'),
    const (6, '每行 6 个'),
    // TV/横屏档（原型 03 epgrid 12 列）——竖屏不出现此档
    if (isLandscapeUiForm) const (12, '每行 12 个'),
  ];

  @override
  void initState() {
    super.initState();
    UiActions.bindScope('episode_layout', {
      for (final (value, _) in _entries)
        'layout.$value': () => _pick(value),
      // 按钮高度步进（±4px，clamp 28~72）：与滑块 onChanged 同一条
      // setTileHeight 通路，自动化验证「改高度实时生效」用
      'height.up': () => EpisodeLayoutController.to
          .setTileHeight(EpisodeLayoutController.to.tileHeight.value + 4),
      'height.down': () => EpisodeLayoutController.to
          .setTileHeight(EpisodeLayoutController.to.tileHeight.value - 4),
    });
  }

  @override
  void dispose() {
    UiActions.unbindOwner('episode_layout');
    super.dispose();
  }

  void _pick(int value) {
    EpisodeLayoutController.to.setColumns(value);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final ctl = EpisodeLayoutController.to;
    final cs = Theme.of(context).colorScheme;
    Widget? check(bool selected) =>
        selected ? Icon(Icons.check, size: 18, color: cs.primary) : null;
    Color iconColor(bool selected) => selected ? cs.primary : AppColors.text2;
    return SafeArea(
      // 限高滚动壳：档位行数随形态增长，矮视口不溢出
      child: sheetScrollBody(
        context,
        Obx(
          () => Column(
            mainAxisSize: MainAxisSize.min,
          children: [
            for (final (value, label) in _entries)
              ListTile(
                leading: Icon(
                  value == 1
                      ? Icons.view_list_outlined
                      : Icons.grid_view_outlined,
                  size: 22,
                  color: iconColor(value == ctl.columns.value),
                ),
                title: Text(label, style: const TextStyle(fontSize: 14)),
                trailing: check(value == ctl.columns.value),
                onTap: () => _pick(value),
              ),
            // 按钮高度连续滑块（28-72，实时生效不关弹窗）
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  Text('按钮高度',
                      style:
                          TextStyle(fontSize: 14, color: AppColors.text1)),
                  Expanded(
                    child: TvSlider(
                      value: ctl.tileHeight.value,
                      min: 28,
                      max: 72,
                      divisions: 22,
                      label: '${ctl.tileHeight.value.round()}',
                      onChanged: ctl.setTileHeight,
                    ),
                  ),
                  SizedBox(
                    width: 32,
                    child: Text('${ctl.tileHeight.value.round()}',
                        textAlign: TextAlign.end,
                        style: TextStyle(
                            fontSize: 13, color: AppColors.text2)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}

class _EpisodeGridState extends State<EpisodeGrid> {
  int _pageGroup = 0;

  /// 长段展开态（点播对齐凡人批笔5）：切组/换列表即收起
  bool _epsExpanded = false;

  int get _groupCount => (widget.episodes.length / kEpisodePageSize).ceil();

  @override
  void didUpdateWidget(EpisodeGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 当前集变化时自动定位到所在分组（并收起展开态）；当前集
    // 没变时不动——宿主 Obx 的无关重建不许把用户手动翻到的组
    // 打回去（原实现无条件重置，靠宿主重建稀少才没暴露）
    if (widget.currentIndex != oldWidget.currentIndex) {
      _pageGroup = widget.currentIndex ~/ kEpisodePageSize;
      _epsExpanded = false;
    } else if (!identical(oldWidget.episodes, widget.episodes)) {
      _epsExpanded = false;
    }
  }

  @override
  void initState() {
    super.initState();
    _pageGroup = widget.currentIndex ~/ kEpisodePageSize;
    UiActions.bindScope('episode_grid', {
      'episode.layout': () => showEpisodeLayoutPicker(context),
    });
  }

  @override
  void dispose() {
    UiActions.unbindOwner('episode_grid');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ctl = EpisodeLayoutController.to;

    // 当前组内的索引
    final slice = episodeSliceIndices(
      widget.episodes.length,
      _pageGroup,
      kEpisodePageSize,
      widget.orderReversed,
    );
    // 长段先行 24 集（点播对齐凡人批笔5）：展开态才铺全组
    final visible = _epsExpanded
        ? slice
        : slice.take(kEpisodePreviewCount).toList();

    // 防御性 Material：选集可能出现在无 Material 祖先的上下文。
    // Obx 内同步读布局控制器（列数/按钮高度，布局弹窗改动实时刷新）——
    // 高度值必须在此同步段读出（LayoutBuilder builder 在布局阶段执行，
    // 其内读 Rx 不注册 Obx 依赖，滑块改动就不会实时重建，实锤）
    return Material(
      type: MaterialType.transparency,
      child: Obx(() {
      // 渲染侧按当前形态收紧（横屏设过 12 后切回竖屏，Pref 里仍是 12，
      // 竖屏网格会被挤爆——set 时 clamp 不够，取值时再夹一道）
      final columns = ctl.columns.value.clamp(1, isLandscapeUiForm ? 12 : 6);
      final tileHeight = ctl.tileHeight.value;
      return Column(
      // 线路 Wrap 是 shrink-wrap 的，Column 默认 center 会把它整体居中
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 线路胶囊（多线路时）
        if (widget.lines != null && widget.lines!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.start,
              children: [
                for (var i = 0; i < widget.lines!.length; i++)
                  PillButton(
                    widget.lines![i].name,
                    selected: widget.currentLine == i,
                    onTap: () => widget.onLineChanged?.call(i),
                  ),
              ],
            ),
          ),
        // 工具行：分页 chips + 正/倒序 + 布局（两形态共用，P3-3 上提）
        episodeToolbar(
          context,
          groupCount: _groupCount,
          pageGroup: _pageGroup,
          total: widget.episodes.length,
          onPageChanged: (i) => setState(() {
            _pageGroup = i;
            _epsExpanded = false;
          }),
          orderReversed: widget.orderReversed,
          onToggleOrder: widget.onToggleOrder,
          columns: columns,
          chipsHeight: 32,
        ),
        const SizedBox(height: 6),
        // 选集网格（按钮高度由布局弹窗滑块控制，按实际宽度换算宽高比）
        LayoutBuilder(builder: (context, cons) {
          final cellW = (cons.maxWidth - 24 - 5 * (columns - 1)) / columns;
          return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 5,
            crossAxisSpacing: 5,
            childAspectRatio: cellW / tileHeight,
          ),
          itemCount: visible.length,
          itemBuilder: (context, i) => buildEpisodeTile(
            context,
            cs,
            name: widget.episodes[visible[i]].name,
            selected: visible[i] == widget.currentIndex,
            onTap: () => widget.onSelected(visible[i]),
            // 横屏详情进页焦点落选集首格（评估拍板：消除「第一下方向键
            // 盲走」）；数据到达首格 mount 时触发，element 复用不重复抢
            autofocus: i == 0 && isLandscapeUiForm,
            watched: episodeWatched(
              visible[i],
              widget.historyEpisode,
              widget.historyHasPosition,
            ),
          ),
        );
        }),
        // 长段展开行（点播对齐凡人批笔5）
        if (slice.length > kEpisodePreviewCount)
          episodeExpandToggle(
            context,
            total: slice.length,
            expanded: _epsExpanded,
            onToggle: () => setState(() => _epsExpanded = !_epsExpanded),
          ),
      ],
      );
      }),
    );
  }
}

/// 详情页主体（需求澄清版）：**详情页滚动区域仅限选集列表**——简介头部/
/// 线路行/工具行全部固定不滚，仅 [GridView] 可滚。组件本身不含 header，
/// 详情页组 Column[header(固定), 本组件放 Expanded]。
class EpisodeBoard extends StatefulWidget {
  const EpisodeBoard({
    super.key,
    required this.episodes,
    required this.currentIndex,
    required this.onSelected,
    this.lines,
    this.currentLine,
    this.onLineChanged,
    this.orderReversed = false,
    this.onToggleOrder,
    this.historyEpisode = -1,
    this.historyHasPosition = false,
  });

  final List<T4Episode> episodes;
  final int currentIndex;
  final ValueChanged<int> onSelected;
  final List<T4PlayLine>? lines;
  final int? currentLine;
  final ValueChanged<int>? onLineChanged;
  final bool orderReversed;
  final VoidCallback? onToggleOrder;

  /// 已看灰显基线（点播对齐凡人批笔5，同 EpisodeGrid 口径）
  final int historyEpisode;
  final bool historyHasPosition;

  @override
  State<EpisodeBoard> createState() => _EpisodeBoardState();
}

class _EpisodeBoardState extends State<EpisodeBoard> {
  int _pageGroup = 0;

  /// 长段展开态（点播对齐凡人批笔5）：切组/换列表即收起
  bool _epsExpanded = false;

  /// 有线路就显示线路行（单线路也显示名字，用户可感知当前线路来源）
  bool get _hasMultiLines => widget.lines != null && widget.lines!.isNotEmpty;

  int get _groupCount => (widget.episodes.length / kEpisodePageSize).ceil();

  @override
  void didUpdateWidget(EpisodeBoard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 当前集变化才重定位并收起展开态（同 EpisodeGrid 口径：
    // 无关重建不打回用户手动翻到的组）
    if (widget.currentIndex != oldWidget.currentIndex) {
      _pageGroup = widget.currentIndex ~/ kEpisodePageSize;
      _epsExpanded = false;
    } else if (!identical(oldWidget.episodes, widget.episodes)) {
      _epsExpanded = false;
    }
  }

  @override
  void initState() {
    super.initState();
    _pageGroup = widget.currentIndex ~/ kEpisodePageSize;
    UiActions.bindScope('episode_board', {
      'episode.layout': () => showEpisodeLayoutPicker(context),
    });
  }

  @override
  void dispose() {
    UiActions.unbindOwner('episode_board');
    super.dispose();
  }

  /// 线路行尾集数标签：当前集/总集数（1 起），随切集/切线路刷新
  Widget _epCountBadge(ColorScheme cs) {
    final total = widget.episodes.length;
    final cur = total == 0 ? 0 : widget.currentIndex.clamp(0, total - 1) + 1;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        '$cur/$total',
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: AppColors.text2,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ctl = EpisodeLayoutController.to;
    final slice = episodeSliceIndices(
      widget.episodes.length,
      _pageGroup,
      kEpisodePageSize,
      widget.orderReversed,
    );
    // 长段先行 24 集（点播对齐凡人批笔5）：展开态才铺全组
    final visible = _epsExpanded
        ? slice
        : slice.take(kEpisodePreviewCount).toList();
    // Obx 包整体：布局弹窗改列数/按钮高度后实时刷新（Obx 内同步读 .value；
    // 高度值必须在同步段读出，LayoutBuilder builder 内读 Rx 不注册依赖）
    return Obx(() {
    // 渲染侧按当前形态收紧（同 EpisodeGrid：横屏设 12 切回竖屏防挤爆）
    final columns = ctl.columns.value.clamp(1, isLandscapeUiForm ? 12 : 6);
    final tileHeight = ctl.tileHeight.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 固定区：线路行 + 工具行（不随选集滚动）
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(
            children: [
              if (_hasMultiLines)
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 28,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: widget.lines!.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 8),
                          itemBuilder: (context, i) => Center(
                            child: PillButton(
                              widget.lines![i].name,
                              selected: widget.currentLine == i,
                              onTap: () => widget.onLineChanged?.call(i),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    // 行尾固定标签：当前集数/该线路总集数（如 1/2000），
                    // 随切集/切线路动态刷新（宿主 Obx 重建驱动）
                    _epCountBadge(cs),
                  ],
                ),
              if (_hasMultiLines) const SizedBox(height: 8),
              episodeToolbar(
                context,
                groupCount: _groupCount,
                pageGroup: _pageGroup,
                total: widget.episodes.length,
                onPageChanged: (i) => setState(() {
                  _pageGroup = i;
                  _epsExpanded = false;
                }),
                orderReversed: widget.orderReversed,
                onToggleOrder: widget.onToggleOrder,
                columns: columns,
                chipsHeight: 28,
                compactButtons: true,
              ),
            ],
          ),
        ),
        // 唯一滚动区：选集网格（按钮高度由布局弹窗滑块控制，按实际宽度换算宽高比）
        Expanded(
          child: LayoutBuilder(builder: (context, cons) {
            final cellW =
                (cons.maxWidth - 24 - 4 * (columns - 1)) / columns;
            return GridView.builder(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: 4,
              crossAxisSpacing: 4,
              childAspectRatio: cellW / tileHeight,
            ),
            itemCount: visible.length,
            itemBuilder: (context, i) => buildEpisodeTile(
              context,
              cs,
              name: widget.episodes[visible[i]].name,
              selected: visible[i] == widget.currentIndex,
              onTap: () => widget.onSelected(visible[i]),
              watched: episodeWatched(
                visible[i],
                widget.historyEpisode,
                widget.historyHasPosition,
              ),
            ),
          );
          }),
        ),
        // 长段展开行（点播对齐凡人批笔5）：固定在滚动区下方常驻
        if (slice.length > kEpisodePreviewCount)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: episodeExpandToggle(
              context,
              total: slice.length,
              expanded: _epsExpanded,
              onToggle: () => setState(() => _epsExpanded = !_epsExpanded),
            ),
          ),
      ],
      );
    });
  }
}

/// 播放器页底部弹层选集面板
///
/// [binge] 刷剧形态（docs/ui/BINGE-WATCH-DESIGN.md §4.6）：插入顶部信息条
/// （封面/片名/集数/线路）与底部常驻收藏按钮。**只加头尾，不动网格**——
/// 分页大小/列数/定位逻辑与标准入口完全一致；默认 false 零变化
Future<void> showEpisodePanel(
  BuildContext context,
  DetailController c, {
  bool binge = false,
}) async {
  await showAppSheetBox<void>(
    context,
    // 刷剧面板自绘「可拖动改高度」把手，关掉基座拖柄避免双柄重叠
    showDragHandle: !binge,
    builder: (context) {
      // 刷剧形态独立成组件并自带单一 Obx（2026-10-18 红屏实锤）：
      // 不能再被外层 Obx 包着——State.initState 里的 setState/bindScope
      // 在父 Obx build 期间执行会触发「setState during build」红屏。
      // 高度也由它自管（默认半屏，拖动把手可拉到近全屏）
      if (binge) return _BingeEpisodeSheet(controller: c);
      final height = MediaQuery.sizeOf(context).height;
      return SizedBox(
        height: height * (PlatformUtils.isMobile ? 0.75 : 0.65),
        child: Obx(() {
          if (c.lines.isEmpty) {
            return const Center(child: Text('暂无选集'));
          }
          // displayLine：查看态优先——切线路胶囊只换列表不播放不关面板
          // （2026-10-07 用户反馈实锤：此前切线路即播第 0 集，播放被打断）
          final line = c.lines[c.displayLine];
          if (line.episodes.isEmpty) {
            return const Center(child: Text('暂无选集'));
          }
          // 已看基线（点播对齐凡人批笔5）
          final histBase = episodeHistoryBaseline(c);
          return ListView(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            children: [
              Text(
                '${stripNameHtml(c.vod.vodName)} · ${line.name}',
                style:
                    const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              EpisodeGrid(
                episodes: line.episodes,
                // 预览非播放线路时不高亮错位的「当前集」（-1 安全）
                currentIndex: c.displayLine == c.lineIndex.value
                    ? c.episodeIndex.value
                        .clamp(0, line.episodes.length - 1)
                    : -1,
                historyEpisode: histBase.episode,
                historyHasPosition: histBase.hasPosition,
                onSelected: (i) {
                  Navigator.of(context).pop();
                  c.playEpisode(c.displayLine, i);
                },
                lines: c.lines,
                currentLine: c.displayLine,
                onLineChanged: c.switchPreviewLine,
                orderReversed: c.orderReversed.value,
                onToggleOrder: c.toggleOrder,
              ),
            ],
          );
        }),
      );
    },
  );
}

/// 刷剧选集面板（2026-10-18 按红果实截重定，docs/ui/BINGE-WATCH-DESIGN.md
/// §4.6）：顶部信息条（封面 + 片名 + 集数）+「简介 / 选集」双 tab +
/// 底部常驻收藏。**只加头尾与简介 tab，选集网格本身零改动**——分页/列数/
/// 定位/线路胶囊全部复用既有 EpisodeGrid，与标准入口同一套逻辑
class _BingeEpisodeSheet extends StatefulWidget {
  const _BingeEpisodeSheet({required this.controller});

  final DetailController controller;

  @override
  State<_BingeEpisodeSheet> createState() => _BingeEpisodeSheetState();
}

class _BingeEpisodeSheetState extends State<_BingeEpisodeSheet> {
  /// 0=简介（红果默认落在简介）、1=选集
  int _tab = 0;

  /// 面板高度占比（红果同构：默认半屏，拖动顶部把手可拉到近全屏）。
  /// 只在本次面板生命周期内有效，不落盘、不跨会话
  double _fraction = 0.55;
  static const _minFraction = 0.35;
  static const _maxFraction = 0.95;

  /// 拖动期屏幕高（onVerticalDragUpdate 里换算增量用）
  double _viewportH = 1;

  @override
  void initState() {
    super.initState();
    UiActions.bindScope('binge_panel', {
      'episode_board.fav': widget.controller.toggleFavorite,
      'binge_panel.intro': () => setState(() => _tab = 0),
      'binge_panel.episodes': () => setState(() => _tab = 1),
      // 高度拖动自动化通道（无坐标语义）：拉高/拉低一档
      'binge_panel.taller': () => setState(() {
        _fraction = (_fraction + 0.15).clamp(_minFraction, _maxFraction);
      }),
      'binge_panel.shorter': () => setState(() {
        _fraction = (_fraction - 0.15).clamp(_minFraction, _maxFraction);
      }),
    });
  }

  @override
  void dispose() {
    UiActions.unbindOwner('binge_panel');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    _viewportH = MediaQuery.sizeOf(context).height;
    // 单一 Obx：整面板的线/集/收藏态都在这一个同步段读取（内层不再套 Obx，
    // 避免「父 build 期间子 State 触发重建」那类红屏）
    return Obx(() {
      if (c.lines.isEmpty) {
        return const Center(child: Text('暂无选集'));
      }
      final line = c.lines[c.displayLine];
      if (line.episodes.isEmpty) {
        return const Center(child: Text('暂无选集'));
      }
      // 已看基线（点播对齐凡人批笔5）
      final histBase = episodeHistoryBaseline(c);
      return SizedBox(
        height: _viewportH * _fraction,
        child: Column(
          children: [
            _dragHandle(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: _header(context, c, line),
            ),
            _tabBar(context),
            const SizedBox(height: 4),
            Expanded(
              child: _tab == 0
                  ? _introBody(context, c)
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                      children: [
                        EpisodeGrid(
                          episodes: line.episodes,
                          // 预览非播放线路时不高亮错位的「当前集」（-1 安全）
                          currentIndex: c.displayLine == c.lineIndex.value
                              ? c.episodeIndex.value
                                  .clamp(0, line.episodes.length - 1)
                              : -1,
                          // 已看基线（点播对齐凡人批笔5）
                          historyEpisode: histBase.episode,
                          historyHasPosition: histBase.hasPosition,
                          onSelected: (i) {
                            Navigator.of(context).pop();
                            c.playEpisode(c.displayLine, i);
                          },
                          lines: c.lines,
                          currentLine: c.displayLine,
                          onLineChanged: c.switchPreviewLine,
                          orderReversed: c.orderReversed.value,
                          onToggleOrder: c.toggleOrder,
                        ),
                      ],
                    ),
            ),
            // 底部常驻收藏（不随 tab/列表滚动）
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: _BingeEpisodeFav(controller: c),
              ),
            ),
          ],
        ),
      );
    });
  }

  /// 顶部把手 + 上下拖动改高度（红果同构：默认半屏，往上拖近全屏）：
  /// 把手独占 28 高命中区，竖向拖拽只改高度、不滚动内容，也不会误触
  /// 面板自带的「下拉关闭」手势（基座 drag handle 已关）
  Widget _dragHandle() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragUpdate: (d) {
        final next = _fraction - d.delta.dy / _viewportH;
        final clamped = next.clamp(_minFraction, _maxFraction);
        if (clamped != _fraction) setState(() => _fraction = clamped);
      },
      child: SizedBox(
        height: 28,
        child: Center(
          child: Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.onSurfaceVariant
                  .withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
      ),
    );
  }

  /// 顶部信息条（红果同构）：封面 + 片名 + 集数副行 + 线路名
  Widget _header(BuildContext context, DetailController c, T4PlayLine line) {
    final cs = Theme.of(context).colorScheme;
    final total = line.episodes.length;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: c.vod.vodPic.isEmpty
              ? Container(
                  width: 56,
                  height: 76,
                  color: cs.surfaceContainerHighest,
                  child: const Icon(Icons.movie_outlined, size: 22),
                )
              : T4Image(c.vod.vodPic, width: 56, height: 76),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                stripNameHtml(c.vod.vodName),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 16,
                  height: 1.25,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                bingeSubtitle(
                  episodeNumber: c.episodeIndex.value + 1,
                  total: total,
                  lineName: line.name,
                  lineCount: c.lines.length,
                  vodRemarks: c.vod.vodRemarks,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: AppColors.text2),
              ),
              const SizedBox(height: 4),
              Text(
                c.site.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: cs.outline),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 「简介 / 选集」tab 行（红果同款：选中加粗 + 主色下划线）
  Widget _tabBar(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget tab(int index, String label) {
      final active = _tab == index;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _tab = index),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w400,
                  color: active ? AppColors.text1 : AppColors.text2,
                ),
              ),
              const SizedBox(height: 4),
              Container(
                width: 18,
                height: 3,
                decoration: BoxDecoration(
                  color: active ? cs.primary : Colors.transparent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(children: [tab(0, '简介'), const SizedBox(width: 8), tab(1, '选集')]),
    );
  }

  /// 简介 tab：正文 + 类型标签（源未给正文时明确空态，不留白）
  Widget _introBody(BuildContext context, DetailController c) {
    final content = stripNameHtml(c.vod.content).trim();
    final tags = _introTagsOf(c);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
      children: [
        Text(
          content.isEmpty ? '暂无简介' : content,
          style: TextStyle(
            fontSize: 13,
            height: 1.65,
            color: content.isEmpty ? AppColors.text2 : AppColors.text1,
          ),
        ),
        if (tags.isNotEmpty) ...[
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final t in tags)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    t,
                    style: TextStyle(fontSize: 12, color: AppColors.text2),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// 简介 tab 的标签集合：类型（逗号/斜杠分隔）+ 年份 + 地区，去重保序。
/// 纯函数（单测锚定）：空项丢弃、重复项只留第一次
List<String> bingeIntroTags({
  required String vodClass,
  required String year,
  required String area,
}) {
  final out = <String>[];
  void add(String v) {
    final s = v.trim();
    if (s.isNotEmpty && !out.contains(s)) out.add(s);
  }

  for (final part in vodClass.split(RegExp(r'[,，/、]'))) {
    add(part);
  }
  add(year);
  add(area);
  return out;
}

List<String> _introTagsOf(DetailController c) => bingeIntroTags(
      vodClass: stripNameHtml(c.vod.vodClass),
      year: c.vod.year,
      area: c.vod.area,
    );

/// 刷剧选集面板底部常驻收藏（§4.6）：与详情页/动作列共用同一收藏态 Rx。
/// 红果同构 = 全宽实心主色按钮；注册 `episode_board.fav`（独立 owner
/// `binge_panel`，不覆盖详情页 EpisodeBoard 的注册表）
class _BingeEpisodeFav extends StatelessWidget {
  const _BingeEpisodeFav({required this.controller});

  final DetailController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return Obx(() {
      final fav = c.isFavorite.value;
      return SizedBox(
        width: double.infinity,
        height: 44,
        child: FilledButton.icon(
          onPressed: c.toggleFavorite,
          icon: Icon(
            fav ? Icons.favorite : Icons.favorite_border,
            size: 18,
          ),
          label: Text(
            fav ? '已收藏' : '收藏',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
        ),
      );
    });
  }
}
