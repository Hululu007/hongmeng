import 'dart:async';

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/pages/common/focus/ds_focusable.dart';
import 'package:ds_player/common/widgets/marquee_text.dart';
import 'package:ds_player/common/widgets/vod_card.dart';
import 'package:ds_player/common/widgets/vod_card_layout_controller.dart';
import 'package:ds_player/common/widgets/vod_grid.dart';
import 'package:ds_player/pages/shared/vod_layout_sheet.dart';
import 'package:ds_player/services/site/detail_source_queue.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/app_background.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/utils/file_icon.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

/// 文件浏览器式源呈现层（docs/ui/FOLDER-UI-REDESIGN.md）：
/// 路径层 + 工具层 + 列表/网格 sliver + 行骨架。只做呈现，不改协议与
/// 导航（行为基座 docs/t4/FOLDER-DESIGN.md 路由栈）。
///
/// 组合方式：页面用 [FileBrowserScaffold] 包住 PagedVodScrollView
/// （browserMode: true），滚动/翻页/刷新生命周期全部留在分页基座。

/// 排序（会话级，不持久化——决议修订 #1，2026-09-29 用户拍板）。
/// 时间/大小排序不做：源仅在 remarks 给展示文案，无结构化字段。
enum FileSort { source, nameAsc, nameDesc, type }

extension FileSortLabel on FileSort {
  String get label => switch (this) {
        FileSort.source => '源序（文件夹优先）',
        FileSort.nameAsc => '名称 A → Z',
        FileSort.nameDesc => '名称 Z → A',
        FileSort.type => '按类型',
      };
}

/// 浏览器视图偏好（全局单键，决议修订 #2）：list=文件行 / grid=文件九宫格 /
/// poster=海报墙（二次设计 2026-10-06：标准点播卡片形态——文件/文件夹带图时
/// 看图，跟随点播全局七档卡片布局；chrome/排序/路径全保持，一键无缝切换）
enum FileViewMode { list, grid, poster }

/// 排序 + 视图共享态：工具层与内容 sliver 消费同一实例（排序改动即时
/// 反映到列表），view 写入即持久化
class FileBrowseState {
  final Rx<FileSort> sort = Rx<FileSort>(FileSort.source);
  final Rx<FileViewMode> view = Rx<FileViewMode>(_viewFromPref());

  static FileViewMode _viewFromPref() => switch (Pref.folderViewMode) {
        'grid' => FileViewMode.grid,
        'poster' => FileViewMode.poster,
        _ => FileViewMode.list,
      };

  void setView(FileViewMode v) {
    view.value = v;
    Pref.folderViewMode = v.name;
  }

  /// 视图循环（UiActions folder.view 单钮切换）：列表→九宫格→海报墙→列表
  FileViewMode nextView() =>
      FileViewMode.values[(view.value.index + 1) % FileViewMode.values.length];
}

/// 纯函数排序（导出供单测）：文件夹恒在前；source = 源序原样（决议 #1）
List<T4Vod> sortForBrowser(List<T4Vod> items, FileSort sort) {
  final arr = items.toList();
  int folderFirst(T4Vod a) => a.isFolder ? 0 : 1;
  int byName(T4Vod a, T4Vod b) => a.vodName.compareTo(b.vodName);
  int cmp(T4Vod a, T4Vod b, int Function(T4Vod, T4Vod) next) {
    final c = folderFirst(a) - folderFirst(b);
    return c != 0 ? c : next(a, b);
  }

  switch (sort) {
    case FileSort.source:
      break;
    case FileSort.nameAsc:
      arr.sort((a, b) => cmp(a, b, byName));
    case FileSort.nameDesc:
      arr.sort((a, b) => cmp(a, b, (x, y) => byName(y, x)));
    case FileSort.type:
      arr.sort((a, b) => cmp(
          a, b, (x, y) => x.vodTag.compareTo(y.vodTag) != 0
              ? x.vodTag.compareTo(y.vodTag)
              : byName(x, y)));
  }
  return arr;
}

/// 「视图与排序」面板（工具层排序钮与 TV 行上菜单键共用入口）。
/// builder context 纪律：面板内全部走 AppColors 静态令牌，无祖先查找。
void showBrowseSortViewSheet(BuildContext context, FileBrowseState state) {
  showAppSheet(
    context,
    title: '视图与排序',
    heightFactor: 0.42,
    child: Builder(
      builder: (sheetContext) => sheetScrollBody(
        sheetContext,
        Obx(() {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sheetSection('视图', [
                _sheetOption(
                  sheetContext,
                  selected: state.view.value == FileViewMode.list,
                  icon: Icons.view_list_outlined,
                  label: '列表',
                  onTap: () => state.setView(FileViewMode.list),
                ),
                _sheetOption(
                  sheetContext,
                  selected: state.view.value == FileViewMode.grid,
                  icon: Icons.grid_view_outlined,
                  label: '网格',
                  onTap: () => state.setView(FileViewMode.grid),
                ),
                _sheetOption(
                  sheetContext,
                  selected: state.view.value == FileViewMode.poster,
                  icon: Icons.video_library_outlined,
                  label: '海报墙（点播布局）',
                  onTap: () => state.setView(FileViewMode.poster),
                ),
              ]),
              _sheetSection('排序', [
                for (final s in FileSort.values)
                  _sheetOption(
                    sheetContext,
                    selected: state.sort.value == s,
                    icon: switch (s) {
                      FileSort.source => Icons.sort_rounded,
                      FileSort.type => Icons.category_outlined,
                      _ => Icons.text_fields_rounded,
                    },
                    label: s.label,
                    onTap: () => state.sort.value = s,
                  ),
              ]),
            ],
          );
        }),
      ),
    ),
  );
}

Widget _sheetSection(String title, List<Widget> options) {
  return Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title,
            style: TextStyle(
                fontSize: 12,
                color: AppColors.text3,
                fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: options),
      ],
    ),
  );
}

Widget _sheetOption(
  BuildContext sheetContext, {
  required bool selected,
  required IconData icon,
  required String label,
  required VoidCallback onTap,
}) {
  final c = selected ? AppColors.primary : AppColors.text2;
  return _TapFocusable(
    onTap: () {
      onTap();
      if (selected) Navigator.of(sheetContext).pop();
    },
    borderRadius: 10,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(
        color: selected ? AppColors.primary.withValues(alpha: .12) : null,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 17, color: c),
          const SizedBox(width: 6),
          Text(label,
              style: TextStyle(
                  fontSize: 13,
                  color: selected ? AppColors.primary : AppColors.text1,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400)),
        ],
      ),
    ),
  );
}

/// DsFocusable + 触摸手势双层（VodCard 同款范式）：DsFocusable 只处理
/// OK/键盘激活，**没有触摸手势**——漏包 GestureDetector 手机上整页点不动
/// （2026-09-29 真机实锤）；长按 = 触摸形态的菜单入口（对齐 TV 菜单键）
class _TapFocusable extends StatelessWidget {
  const _TapFocusable({
    required this.onTap,
    required this.borderRadius,
    required this.child,
    this.onMenu,
    this.focusNode,
    this.focusScale = 1.0,
    this.focusFill = false,
  });

  final VoidCallback? onTap;
  final VoidCallback? onMenu;
  final FocusNode? focusNode;
  final double borderRadius;
  final double focusScale;
  final bool focusFill;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DsFocusable(
      onActivate: onTap,
      onMenu: onMenu,
      focusNode: focusNode,
      borderRadius: borderRadius,
      focusScale: focusScale,
      focusFill: focusFill,
      child: GestureDetector(
        onTap: onTap,
        onLongPress: onMenu,
        behavior: HitTestBehavior.opaque,
        child: child,
      ),
    );
  }
}

/// 路径层/工具层骨架：文件行形态（图标块 + 两行文字条）
class FileBrowserSkeleton extends StatelessWidget {
  const FileBrowserSkeleton({super.key, this.rows = 9});

  final int rows;

  @override
  Widget build(BuildContext context) {
    final base = AppColors.bgHover;
    Widget bar(double w, {double h = 12}) => Container(
          width: w,
          height: h,
          decoration:
              BoxDecoration(color: base, borderRadius: BorderRadius.circular(6)),
        );
    return ListView.builder(
      physics: const NeverScrollableScrollPhysics(),
      itemCount: rows,
      itemBuilder: (context, i) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                  color: base, borderRadius: BorderRadius.circular(10)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  bar(160),
                  const SizedBox(height: 8),
                  bar(96, h: 10),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 浏览器条目过滤：源注入的「⬅️ 返回 xxx」伪条目由路径条/返回手势覆盖
/// （设计 §三，呈现层过滤不改协议）
bool browserVisible(T4Vod v) => !v.vodName.startsWith('⬅️');

/// 文件浏览器源站点级记忆（跨页共享 + 跨会话持久化）：某源任一分类出现
/// 过 folder 条目，该源全部分类按浏览器渲染——纯文件目录（如「电影」根
/// 只有 mp4）不满足 per-list 判定，靠它兜住（判定在页面 Obx 内做，零协议成本）。
/// RxSet：任意页 mark 后所有判定点实时换装（页面 Obx 读 contains 注册依赖，
/// 首页/点播互相可见对方建立的记忆）；持久化：重启后直接识别，不依赖
/// 「先逛一次分类」——文件源的 home() 推荐列表恒空，推荐态判定全靠它
abstract final class FileBrowserSites {
  static final Set<String> _sites = {};

  /// 响应式版本号：判定点读它注册依赖。mark 的通知经 microtask 推迟——
  /// markIfAny 多发于页面 Obx 的 build 中，Rx 同步通知会把活跃 Obx 标脏
  /// = markNeedsBuild during build 红屏（2026-10-03 小米实锤，勿改回同步通知）
  static final Rx<int> _rev = Rx<int>(0);
  static bool _loaded = false;
  static bool _notifyQueued = false;

  static void _ensureLoaded() {
    if (_loaded) return;
    _loaded = true;
    for (final k in Pref.fileBrowserSites) {
      _sites.add(k); // 启动回填：静默写入，不通知
    }
  }

  static void markIfAny(String siteKey, List<T4Vod> items) {
    _ensureLoaded();
    // 已标记短路：页面 Obx 每帧调用，防重复 mark 无谓通知
    if (_sites.contains(siteKey)) return;
    if (items.any((v) => v.isFolder)) {
      _sites.add(siteKey);
      Pref.setFileBrowserSites(_sites.toList());
      _notify();
    }
  }

  /// 帧末 bump 版本号（合并同帧多次 mark）：scheduleMicrotask 在当前同步栈
  /// （含整帧 build/layout/paint）结束后才执行，此时标脏任何 Obx 都合法
  static void _notify() {
    if (_notifyQueued) return;
    _notifyQueued = true;
    scheduleMicrotask(() {
      _notifyQueued = false;
      _rev.value++;
    });
  }

  static bool contains(String siteKey) {
    _ensureLoaded();
    _rev.value; // 注册依赖：任一页 mark 后（帧末通知）全部判定点实时重算
    return _sites.contains(siteKey);
  }
}

/// 剥离源注入的名称前导 emoji（📁/🎬/🎵 等）——浏览器模式自带类型图标，
/// 前缀 emoji 纯冗余；仅展示层，不改 vod 数据
final RegExp _leadEmoji = RegExp(
    r'^[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{2190}-\u{21FF}\u{FE0F}\u{200D}\s]+',
    unicode: true);

String _displayName(String name) =>
    name.replaceFirstMapped(_leadEmoji, (_) => '');

/// 面包屑段（label + 点击跳级回调；null = 当前段不可点）
class FileCrumb {
  const FileCrumb(this.label, {this.onTap});
  final String label;
  final VoidCallback? onTap;
}

/// 路径层 + 工具层（固定头，不随滚动——排序/视图工具常可达），
/// [child] = PagedVodScrollView(browserMode: true)
class FileBrowserScaffold extends StatefulWidget {
  const FileBrowserScaffold({
    super.key,
    required this.state,
    required this.crumbs,
    required this.statsText,
    required this.child,
    this.showUp = false,
    this.onUp,
    this.actionIdSuffix = '',
  });

  final FileBrowseState state;

  /// 面包屑段（末段 = 当前位置，样式强调且不可点——调用方保证）
  final List<FileCrumb> crumbs;

  /// 统计文案（在 Obx 内调用，回调里读 RxList 即具响应性）
  final String Function() statsText;

  final bool showUp;
  final VoidCallback? onUp;

  /// UiActions id 后缀：folder_page 路由栈同 id 多层并存时用 `.d<depth>`
  /// 消歧（id 冲突先注册 owner 优先，后 push 的顶层会输给底层页）
  final String actionIdSuffix;

  final Widget child;

  @override
  State<FileBrowserScaffold> createState() => _FileBrowserScaffoldState();
}

class _FileBrowserScaffoldState extends State<FileBrowserScaffold> {
  String get _owner => 'folder${widget.actionIdSuffix}';

  @override
  void initState() {
    super.initState();
    _bind();
  }

  void _bind() {
    final s = widget.actionIdSuffix;
    // 自动化铁律：新增可点控件必须注册语义 id（grep 全仓查重后落，
    // 2026-09-29 folder 前缀无冲突）
    UiActions.bindScope(_owner, {
      'folder.up$s': () => widget.onUp?.call(),
      'folder.sort$s': () =>
          showBrowseSortViewSheet(context, widget.state),
      'folder.view$s': () =>
          widget.state.setView(widget.state.nextView()),
      for (var i = 0; i < widget.crumbs.length; i++)
        'folder.seg.\$i\$s': () => widget.crumbs[i].onTap?.call(),
    });
  }

  @override
  void didUpdateWidget(covariant FileBrowserScaffold old) {
    super.didUpdateWidget(old);
    // crumbs 数量随层级变化：重绑补齐新增的 seg id
    if (old.crumbs.length != widget.crumbs.length ||
        old.actionIdSuffix != widget.actionIdSuffix) {
      UiActions.unbindOwner(_owner);
      _bind();
    }
  }

  @override
  void dispose() {
    UiActions.unbindOwner(_owner);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 注册 ThemeData 依赖：主题切换经 Inherited 传染重建本组件，
    // AppColors 静态令牌才随日夜重求值（EmptyState 同款范式）
    final cs = Theme.of(context).colorScheme;
    return DecoratedBox(
      // 背景图开启 = 玻璃半透条带（与 AppBar 同款，壁纸透出）；关闭 =
      // surface 实色 + 分隔线（AppBackground 范式，docs/ui/FOLDER-UI-REDESIGN.md §九）
      decoration: BoxDecoration(
        color: AppBackground.barColor(cs.brightness) ?? cs.surface,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Column(
        children: [
          _pathRow(context),
          _toolRow(context),
          Expanded(child: widget.child),
        ],
      ),
    );
  }

  /// 路径层 40dp：面包屑段（末段当前高亮）+ ↑ 上级
  Widget _pathRow(BuildContext context) {
    final crumbs = widget.crumbs;
    return SizedBox(
      height: 40,
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 0, 8, 0),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < crumbs.length; i++) ...[
                    if (i > 0)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: Icon(Icons.chevron_right,
                            size: 15, color: AppColors.text3),
                      ),
                    _crumb(context, crumbs[i],
                        current: i == crumbs.length - 1),
                  ],
                ],
              ),
            ),
          ),
          if (widget.showUp)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _iconButton(
                context,
                icon: Icons.arrow_upward_rounded,
                tooltip: '返回上级',
                onTap: widget.onUp,
              ),
            ),
        ],
      ),
    );
  }

  Widget _crumb(BuildContext context, FileCrumb c, {required bool current}) {
    final bg =
        current ? AppColors.primary.withValues(alpha: .12) : AppColors.bgHover;
    final fg = current ? AppColors.primary : AppColors.text2;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: _TapFocusable(
        onTap: current ? null : c.onTap,
        borderRadius: 8,
        focusScale: 1.0,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration:
              BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(current ? Icons.folder_rounded : Icons.folder_outlined,
                  size: 13, color: fg),
              const SizedBox(width: 4),
              Text(c.label,
                  style: TextStyle(
                      fontSize: 13,
                      height: 1.2,
                      color: fg,
                      fontWeight:
                          current ? FontWeight.w700 : FontWeight.w400)),
            ],
          ),
        ),
      ),
    );
  }

  /// 工具层 28dp：统计 ···· 排序 · 视图切换
  Widget _toolRow(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
      child: Row(
        children: [
          Expanded(
            child: Obx(() => Text(widget.statsText(),
                style: TextStyle(fontSize: 12, color: AppColors.text3))),
          ),
          _iconButton(
            context,
            icon: Icons.sort_rounded,
            label: '排序',
            onTap: () => showBrowseSortViewSheet(context, widget.state),
          ),
          const SizedBox(width: 4),
          Obx(() {
            final view = widget.state.view.value;
            return DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: AppColors.border),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _segIcon(context, Icons.view_list_outlined,
                      selected: view == FileViewMode.list,
                      onTap: () =>
                          widget.state.setView(FileViewMode.list)),
                  _segIcon(context, Icons.grid_view_outlined,
                      selected: view == FileViewMode.grid,
                      onTap: () =>
                          widget.state.setView(FileViewMode.grid)),
                  _segIcon(context, Icons.video_library_outlined,
                      selected: view == FileViewMode.poster,
                      onTap: () =>
                          widget.state.setView(FileViewMode.poster)),
                ],
              ),
            );
          }),
          // 海报墙专属：七档点播卡片布局就地切换（写全局 vodCardLayout，
          // 与首页/点播布局面板同款面板同一条偏好键——海报墙形态随它走）
          Obx(() {
            if (widget.state.view.value != FileViewMode.poster) {
              return const SizedBox.shrink();
            }
            return _iconButton(
              context,
              icon: Icons.dashboard_outlined,
              label: '布局',
              onTap: () async {
                final picked = await showVodLayoutPicker<VodCardLayout>(
                    context,
                    current: vodCardLayout.layout.value);
                if (picked == null || picked == vodCardLayout.layout.value) {
                  return;
                }
                vodCardLayout.set(picked);
              },
            );
          }),
        ],
      ),
    );
  }

  Widget _iconButton(
    BuildContext context, {
    required IconData icon,
    required VoidCallback? onTap,
    String? label,
    String? tooltip,
  }) {
    return _TapFocusable(
      onTap: onTap,
      borderRadius: 8,
      focusScale: 1.0,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: AppColors.text2),
            if (label != null) ...[
              const SizedBox(width: 4),
              Text(label,
                  style: TextStyle(fontSize: 12, color: AppColors.text2)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _segIcon(
    BuildContext context,
    IconData icon, {
    required bool selected,
    required VoidCallback onTap,
  }) {
    return _TapFocusable(
      onTap: onTap,
      borderRadius: 7,
      focusScale: 1.0,
      child: Container(
        width: 32,
        height: 26,
        decoration: BoxDecoration(
          color: selected ? AppColors.primary.withValues(alpha: .12) : null,
          borderRadius: BorderRadius.circular(7),
        ),
        child: Icon(icon,
            size: 16, color: selected ? AppColors.primary : AppColors.text3),
      ),
    );
  }
}

/// 文件行/卡 sliver：PagedVodScrollView browserMode 分支消费
class FileBrowserSliver extends StatelessWidget {
  const FileBrowserSliver({
    super.key,
    required this.items,
    required this.state,
    required this.onTap,
    this.firstCardFocusNode,
    this.onMenu,
  });

  final List<T4Vod> items;
  final FileBrowseState state;
  final ValueChanged<T4Vod> onTap;

  /// 首行外部焦点节点（TV/横屏进目录焦点落首行，口径同 VodGridSliver）
  final FocusNode? firstCardFocusNode;

  /// 行/卡上菜单键（TV：弹「视图与排序」面板；null = 无动作）
  final VoidCallback? onMenu;

  @override
  Widget build(BuildContext context) {
    // 注册 ThemeData 依赖：主题切换经 Inherited 传染重建本 sliver，
    // 行内 AppColors 静态令牌随日夜重求值（卡片底在 _card 内自取 surface）
    final _ = Theme.of(context).colorScheme;
    // 排序/视图双依赖：任一变化只重建本 sliver
    return Obx(() {
      final sorted =
          sortForBrowser(items.where(browserVisible).toList(), state.sort.value);
      DetailSourceQueue.register(sorted);
      // 海报墙（点播布局）：标准 VodGridSliver 直出——七档卡片布局跟随点播
      // 全局偏好（其内部读 vodCardLayout Rx，布局面板切换即时生效），
      // 排序/返回行过滤/首卡焦点与文件形态全保持
      if (state.view.value == FileViewMode.poster) {
        return VodGridSliver(
          items: sorted,
          onTap: onTap,
          firstCardFocusNode: firstCardFocusNode,
        );
      }
      if (state.view.value == FileViewMode.grid) {
        return SliverPadding(
          padding: const EdgeInsets.all(10),
          sliver: SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 130,
              mainAxisExtent: 142,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
            ),
            itemCount: sorted.length,
            itemBuilder: (context, i) => _card(
              context,
              sorted[i],
              focusNode: i == 0 ? firstCardFocusNode : null,
            ),
          ),
        );
      }
      return SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        sliver: SliverList.builder(
          itemCount: sorted.length,
          itemBuilder: (context, i) => _row(
            context,
            sorted[i],
            focusNode: i == 0 ? firstCardFocusNode : null,
          ),
        ),
      );
    });
  }

  Widget _row(BuildContext context, T4Vod v, {FocusNode? focusNode}) {
    final isFolder = v.isFolder;
    final isAction =
        v.vodTag == 'video_playlist' || v.vodTag == 'audio_playlist';
    final isLive = v.vodTag == 'live_source';
    // 类型色：文件夹/动作行 = 主题色；其余按扩展名（功能性恒定色板 +
    // AppColors 令牌，见 file_icon.dart）。行图标恒用本地类型图标
    // （源的 vod_pic 多为远端小图标 URL，逐行拉网图既慢又闪）
    final color = isAction || isLive || isFolder
        ? AppColors.primary
        : fileIconColor(v.vodName);
    final icon = isAction
        ? Icons.play_circle_fill
        : isLive
            ? Icons.live_tv_rounded
            : isFolder
                ? Icons.folder_rounded
                : fileIcon(v.vodName);
    final showBadge = !isAction && v.vodRemarks.isNotEmpty;
    final sub = switch ((isAction, isLive, isFolder)) {
      (true, _, _) => '顺序播放',
      (_, true, _) => '在线电视源',
      (_, _, true) => '文件夹',
      _ => _fileSub(v),
    };
    return Column(
      children: [
        _TapFocusable(
          onTap: () => onTap(v),
          onMenu: onMenu,
          focusNode: focusNode,
          borderRadius: 10,
          focusScale: 1.0,
          focusFill: true,
          child: Container(
            // 动作行 primary 8% 整行底（设计 §4.3）
            color: isAction ? AppColors.primary.withValues(alpha: .08) : null,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: isAction
                        ? AppColors.primary
                        : color.withValues(alpha: .13),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, size: 22, color: isAction ? Colors.white : color),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      MarqueeText(
                        _displayName(v.vodName),
                        style: TextStyle(
                          fontSize: 15,
                          height: 1.3,
                          color:
                              isAction ? AppColors.primary : AppColors.text1,
                          fontWeight:
                              isAction ? FontWeight.w600 : FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            TextStyle(fontSize: 12, color: AppColors.text2),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (showBadge)
                  Container(
                    constraints: const BoxConstraints(maxWidth: 110),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColors.bgHover,
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      v.vodRemarks,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 11, color: AppColors.text2),
                    ),
                  ),
                const SizedBox(width: 2),
                Icon(Icons.chevron_right, size: 17, color: AppColors.text3),
              ],
            ),
          ),
        ),
        Divider(
            height: 0.5,
            thickness: 0.5,
            color: AppColors.border,
            indent: 60),
      ],
    );
  }

  String _fileSub(T4Vod v) {
    final sb = StringBuffer(fileTypeName(v.vodName));
    final dot = v.vodName.lastIndexOf('.');
    if (dot > 0 && dot < v.vodName.length - 1) {
      sb.write(' · ${v.vodName.substring(dot + 1).toUpperCase()}');
    }
    return sb.toString();
  }

  Widget _card(BuildContext context, T4Vod v, {FocusNode? focusNode}) {
    final cs = Theme.of(context).colorScheme;
    final isFolder = v.isFolder;
    final isAction =
        v.vodTag == 'video_playlist' || v.vodTag == 'audio_playlist';
    final color = isAction || isFolder
        ? AppColors.primary
        : fileIconColor(v.vodName);
    final icon = isAction
        ? Icons.play_circle_fill
        : isFolder
            ? Icons.folder_rounded
            : fileIcon(v.vodName);
    return _TapFocusable(
      onTap: () => onTap(v),
      onMenu: onMenu,
      focusNode: focusNode,
      borderRadius: 14,
      focusScale: 1.03,
      focusFill: true,
      child: Container(
        decoration: BoxDecoration(
          // 日/夜令牌：卡片底 surface、夜场无影改描边（设计令牌纪律）
          color: isFolder || isAction
              ? AppColors.primary.withValues(alpha: .08)
              : AppBackground.glassSurface(cs.brightness) ?? cs.surface,
          borderRadius: BorderRadius.circular(14),
          // 全类型统一描边+阴影：文件夹带 tint 底但轮廓与文件卡一致
          border: AppBackground.glassBorder(cs.brightness) ??
              AppColors.cardBorder,
          boxShadow: AppColors.cardShadow,
        ),
        padding: const EdgeInsets.fromLTRB(10, 16, 10, 12),
        child: Column(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: isAction
                    ? AppColors.primary
                    : color.withValues(alpha: .13),
                borderRadius: BorderRadius.circular(12),
              ),
              child:
                  Icon(icon, size: 26, color: isAction ? Colors.white : color),
            ),
            const SizedBox(height: 10),
            Text(
              _displayName(v.vodName),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style:
                  TextStyle(fontSize: 13, height: 1.3, color: AppColors.text1),
            ),
            const SizedBox(height: 4),
            Text(
              v.vodRemarks,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: AppColors.text3),
            ),
          ],
        ),
      ),
    );
  }
}
