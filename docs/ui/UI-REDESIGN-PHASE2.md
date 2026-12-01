# UI 重设计阶段 2–5 实施细化

> 状态：已实施 ｜ 最后更新：2026-09-20
> 注：阶段 5 的「详情页 Tab 化」后被单页详情体需求覆盖（其余组件/页面规格均已落地）。
> 依据 [UI-REDESIGN.md](UI-REDESIGN.md)「放映手册」设计语言（阶段 1 令牌/亮色默认已落地）、
> [UI-DESIGN.md](UI-DESIGN.md) 成品交互拆解。本文档把阶段 2–5 拆到组件/文件级，
> 供按目标模式直接实施。**每个阶段独立可交付、可验收**，做完一阶段即可出包回归。

## 环境与风格硬约束（先读）

- 每次命令前 `unset PUB_HOSTED_URL FLUTTER_STORAGE_BASE_URL`（镜像已失效，不 unset 必挂）。
- 新页面/组件 **import `package:material_ui/material_ui.dart`**，不要 flutter/material 的
  ThemeData/ColorScheme/ThemeMode（fork 类型，混用编译错）。已混用文件沿用其现有 import 风格。
- UI 文案中文；禁新增转圈 CircularProgressIndicator（首屏加载一律骨架屏）。
- 设计令牌只从 `lib/utils/app_colors.dart` 取（bgApp/bgSurface/primary/gold/text1/2/3/border…）。
- 质量门：`flutter analyze` 0 error；每阶段完成跑 `flutter test`。

---

## 阶段 2：基础组件库（`lib/pages/common/`）

| 组件 | 文件 | 规格 |
|---|---|---|
| SectionHeader | `section_header.dart` **已有** | 核对：6×22 朱红竖标 + 22px 墨黑加粗标题 + 尾部动作槽（Widget? trailing）。不足则补 |
| VodCard 改造 | `vod_card.dart` | 纸白底 + 单层柔影 `BoxShadow(color: 0x0F16161A, blur 24, offset(0,8))`、圆角 14；remarks 移到封面右上角标胶囊（半透明墨黑底白字 10px）；标题单行 13px text1 + 副标题 11px text3；按压 scale 0.98（AnimatedScale + Listener） |
| SkeletonGrid | `skeleton_grid.dart` 新建 | 输入 columns/childAspectRatio；卡片形骨架（封面块 4:3 圆角 14 + 两行文字条）；shimmer 用 `AnimationController` + `LinearGradient` 平移（0.03 白 ↔ bgHover），亮色可见；无第三方依赖 |
| RatingBadge | `rating_badge.dart` 新建 | 暗金 `gold` 胶囊：`★ 8.5`，无分/0 分返回 SizedBox.shrink |
| FilterPanel | `filter_panel.dart` 新建（从 vod_page._filterPanel 抽出） | 双形态见阶段 3；输入 `List<T4FilterGroup> groups`、`RxMap<String,String> selection`、`onSelect(key,value)`、`onReset()` |
| ScrollTopButton | `scroll_top_button.dart` 新建 | 监听传入 ScrollController，`pixels > 2×viewport` 淡入；FloatingActionButton.small 白底朱红 Icon ↑；点击 animateTo(0) |

验收：组件独立 demo 可看（临时路由或 debug 入口均可，交付前删）；analyze 0 error。

## 阶段 3：点播页重做（`lib/pages/vod/vod_page.dart` + FilterPanel）

布局改造（controller `VodController` **不动**，只动视图层）：

```
AppBar：标题 = [源名 ▾]（点开 showSitePicker）＋ 片内搜索框 + 筛选按钮(仅移动) + ⟳
body: LayoutBuilder
  ≥1100（桌面）：Row [ 左栏 220px FilterPanel(可滚动, 底部重置按钮) | 竖分隔线 | 网格 ]
  <1100（移动）：网格 + 顶栏「筛选(n)」按钮 → showModalBottomSheet(FilterPanel + 重置)
网格：SliverGrid.builder 不变；loading 态换 SkeletonGrid；hasNext 底部小圈保留
筛选徽标 n = filterSelection 中 value 非空条目数
滚动回顶：ScrollTopButton 挂现有 _scrollController
搜索态：AppBar 搜索框已有；确认 isSearchMode 时移动端筛选按钮隐藏（已有逻辑沿用）
```

要点：
- 源下拉按钮显示 `源控件.to.current.value?.name ?? '选择源'`，样式：13px 加粗 + Icon(expand_more, 18)。
- 桌面侧栏筛选时网格Sliver 需包 `Expanded`（Shell IndexedStack 无界高度坑，缺 Expanded 必崩）。
- FilterPanel chips：选中 = primary 底白字；未选 = 描边胶囊；每组名 12px text2。

验收：桌面侧栏常驻筛选 + 一键重置；移动 sheet 筛选；首屏骨架屏；换源下拉可用；真机回归「分类切换/筛选/搜索/换源」四链路。

## 阶段 4：首页板块化（`lib/pages/home/home_page.dart` 重写视图）

数据：仍用 home 接口（`T4Client.home()`），不新增请求。

```
▎为你推荐        SectionHeader
轮播 Banner：home.list 前 6 部有图者，PageView(16:6, 圆角14, viewportFraction .92)，
            5s Timer 自动轮播（交互时重置计时），底部渐隐标题+remarks，圆点指示器
▎分类  [全部 ›]  SectionHeader(trailing: 跳点播页)
横向描边胶囊 chips = classes；点击 → VodPageHolder.pendingCategory = c; Get.toNamed(Routes.vod)
▎正在热播 [换一批 ↻]
横向 ListView(高 ~240) 海报卡（复用 VodCard 紧凑版）；「换一批」= 打乱顺序（本地洗牌）
以下：推荐网格（现有 _homeList 网格保留，接 SkeletonGrid + 无限滚动如源支持）
```

要点：
- 自动轮播 Timer 在 dispose 取消；页面不可见时暂停（RouteAware 可选，ponytail：仅 dispose 即可）。
- 「全部 ›」直接 `Get.toNamed(Routes.vod)`（点播页默认推荐 tab）。

验收：轮播自动播+可手动滑；分类 chips 跳点播页定位正确（pendingCategory 链路已有）；换一批生效。

## 阶段 5：详情页 Tab 化 + 控制条视觉（`lib/pages/detail/detail_page.dart`、`episode_panel.dart`、`pl_video_player.dart`）

详情页下半部改 TabBar（**信息与选集不再同屏堆叠**）：

```
Tab：简介 | 选集            右侧常驻：收藏心按钮
简介 tab：封面(96px 圆角10) + 片名 20px 粗 + [站源chip(朱红描边,点击换源)] + 年份/地区/★分(RatingBadge)
        + 简介两行展开（ExpandableText 自写：maxLines 2 + 展开/收起）
        + 线路胶囊行（带集数 badge）
选集 tab：episode_panel 内容迁入（分页 chips 1-50 / 正倒序 / 定位当前集 已有，保留）
```

控制条视觉（MPV 视图 `pl_video_player.dart` + Exo 视图 `exo_video_view.dart` 同步改）：
- 进度条 4px 圆条、朱红进度、12px 拖点（`progress_bar` 组件参数 thumbColor 已支持）；
- 控制面板渐隐背景透明度 0.72 → 0.60；缓冲圈改 2px 细线；
- 顶部栏：返回 + 片名（单行省略）+ 内核名徽标（Exo/MPV）。

验收：简介/选集 Tab 切换；收藏按钮两 tab 可见；换源 chip 可用；两内核控制条视觉一致；播完自动下一集链路回归。

## 双端重编回归（收尾）

1. `flutter analyze` 0 error、`flutter test` 全绿。
2. Windows：`flutter build windows` → Inno Setup 出 setup（见 [RELEASE.md](../RELEASE.md)）。
3. Android：`flutter build apk --release --split-per-abi --obfuscate --split-debug-info=...`。
4. 手测回归：首页轮播/分类跳转 → 点播筛选/重置/搜索/换源 → 详情选集/换源 → 播放（Exo+MPV）→ 自动下一集。
5. 更新 `pack/dist/` 产物与 README 截图说明（如有）。
