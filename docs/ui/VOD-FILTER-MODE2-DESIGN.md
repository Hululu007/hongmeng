# docs/ui/VOD-FILTER-MODE2-DESIGN.md — 点播/首页筛选机制 · 方案 2「常驻筛选行」

> 状态：已实施（小米 K60U 真机验收过 2026-10-16；含整块折叠 P1；单测 8 例 + analyze 零问题；实施实锤两坑见 §8.5） ｜ 最后更新：2026-10-16 ｜ 关联代码：lib/pages/common/filter_bar.dart ・ lib/pages/common/filter_panel.dart ・ lib/pages/common/pill_button.dart ・ lib/pages/common/category_chips_bar.dart ・ lib/pages/common/app_sheet.dart ・ lib/pages/home/home_page.dart ・ lib/pages/vod/vod_page.dart ・ lib/pages/settings/tabs/appearance_tab.dart ・ lib/models/common/filter_display.dart ・ lib/main.dart
> 原型：`docs/ui/VOD-FILTER-MODE2-PROTOTYPE.html`（自包含可交互，日/夜可切。**口径铁律：原型只参考布局与信息层级，样式实现一律取 AppColors / Ds 令牌**，见 §九）
> 起因：用户诉求（2026-10-16）——筛选不想每次弹面板，常用条件应常驻可见：
> 「**每一种筛选条件都要在分类下方占一行**，比如语种单独一行、年份单独一行；内容较多的可以横向滚动与右侧下拉按钮展开，**展开界面只看它这一种筛选条件的全部项目**；内容较少的自然没有横向滚动与右边的下拉按钮。」（参考 5sing 音乐截图：行内横滑选项 + 右侧 ⌄；展开面板 = 单组标题「语种 · 共 10 个 · ✕」+ 全部选项）
> 作为第 2 套方案放进设置-外观切换，**默认保持当前方案（方案 1 弹层）**。
> 修订记录：v1（2026-10-16 初稿：全部组选项平铺串联成一行）经用户评审否决，改为 v2「每组一行 + 溢出才收 ⌄ + 单组展开面板」——即本文。

---

## 一、现状（方案 1「弹层」= 默认，零改动基数）

筛选数据来自 T4 `home()`/`category()` 返回的 `filters`（`List<T4FilterGroup>`，组 = {key, name, options[]}，组内单选、跨组独立、同项再点取消）。状态机在 `CategoryFilter` 基座（`category_filter.dart`）：`filters` / `filterSelection` / `setFilter` / `resetFilters`，首页与点播页逐字共用。

现有呈现按形态分叉（**本次设计最关键的事实**）：

| 形态 | 判定（两页同款） | 筛选呈现 | 入口 |
|---|---|---|---|
| 竖屏手机 / 窄窗 | 未命中下述宽屏条件 | **底部弹层** `showFilterSheet`（FilterPanel 全组面板，65% 高） | ① 点播顶栏「筛选」按钮 ② 已选分类 chip 内嵌漏斗 ③ 点已选分类 chip |
| 桌面宽屏（≥ `Bp.desktop`） | `constraints.maxWidth >= Bp.desktop` | **左侧常驻栏**（220dp，`FilterPanel(isSidebar: true)`） | 常驻，无按钮 |
| TV / 横屏模式 | `isLandscapeUiForm` | **左侧常驻栏**（168dp） | 常驻，无按钮（遥控在弹层里选 chip 效率低，2026-09-25 拍板） |

```
方案 1 · 竖屏（现状）                      方案 1 · 宽屏/TV（现状，本次不动）
┌──────────────────────────┐            ┌────────┬────────────────────────┐
│ [源名 ▾]    [🔍筛选][布局]… │            │ 筛选    │ [源名 ▾]      [布局]…   │
│ [推荐][电影][电视剧]…        │            │ 类型    │ [推荐][电影][电视剧]…   │
│            ↑点已选chip弹层  │            │ 全部 动作 │                        │
│ ────────── 网格 ────────── │            │ 喜剧 爱情 │ ──────── 网格 ──────── │
│  ╔══ 筛选（底部弹层 65%）══╗ │            │ 地区 …   │                        │
│  ║ 类型/地区/年份…（全组）  ║ │            └────────┴────────────────────────┘
│  ╚══════════════════════╝ │
└──────────────────────────┘
```

问题（用户视角）：竖屏下筛选两次交互才可用（开弹层→选），选完弹层还遮着画面；「我选了什么」在弹层关闭后不可见（只剩漏斗图标的小暗示）。

## 二、目标与非目标

**目标**

1. 竖屏（非宽屏/非横屏）形态下提供第 2 套呈现：**每个筛选组各占一行**，常驻在分类行正下方，行内直接点选、单击即生效，不弹层；
2. 行内容超出可用宽度时，该行**横向滚动 + 行尾 ⌄**；⌄ 展开**该组专属面板**（只看这一组的全部项目，标题带组名与「共 N 个」+ 关闭钮）；
3. 内容少的组**不溢出就不显示 ⌄、不滚动**（整组平铺，纯静态）；
4. 方案 1 / 方案 2 在**设置 → 外观**里切换，**默认方案 1（弹层）**，方案 1 一切行为零变化（零回归铁律）；
5. 首页与点播页同构落地（两页共用基座 + 同款插入位）。

**非目标**

- 不动桌面宽屏 / TV / 横屏的左侧常驻栏（已是"常驻"形态，方案 2 无增量价值）；
- 不改 `CategoryFilter` 状态机与 T4 协议（纯呈现层）；
- 不做筛选记忆/多选（组内单选为源侧语义，单点不可改）；
- 方案 2 下不再提供「全部组聚合面板」（每组各自可展开，聚合入口失去意义；`showFilterSheet` 仅方案 1 使用）。

## 三、信息架构与视觉规格

### 3.1 插入位（两页同构）

```
┌────────────────────────────────────────┐
│ 源信息头（源名 ▾ / 计数 / 顶栏按钮行）        │  点播页专有；首页为「分类」SectionHeader
│ [推荐][电影][电视剧][综艺][动漫]…  [⌄全部分类]│  ← CategoryChipsBar（不动）
│ 类型 全部 动作片 喜剧片 爱情片 科幻片 …  ⌄ │  ← ★ 组行 1（溢出：横滚 + ⌄）
│ 地区 全部 大陆 香港 台湾 美国 韩国 日本  ⌄ │  ← ★ 组行 2（溢出：横滚 + ⌄）
│ 年份 全部 2025 2024 2023 2022            │  ← ★ 组行 3（不溢出：平铺，无 ⌄）
│ 排序 按最新 按最热 按评分                  │  ← ★ 组行 4（不溢出：平铺，无 ⌄）
│ ▁▁▁▁▁▁▁（切分类细进度条 2dp）              │  ← 不动
│ ────────── 网格 / 列表 ──────────           │
└────────────────────────────────────────┘
```

- **位置**：`_categoryTabs(...)`（分类 chips 行）之后、细进度条之前，固定头区域内（不随网格滚动，与分类行同层）；
- **显示条件**：`filters.isNotEmpty`（无筛选的源/分类整块不渲染，零高度）；
- **适用形态**：仅非左栏形态（`!isLandscapeUiForm && constraints.maxWidth < Bp.desktop`），见 §六；
- 组行数 N = 该分类的筛选组数（2~4 组常见；块高 = N × 行高，见 3.2）。

### 3.2 组行构成

```
[类型] 全部 动作片 喜剧片 爱情片 科幻片 恐怖片 剧情片 …  ⌄
  ↑        └──────── 超出则横向滚动；未超出则整组平铺（无 ⌄）────────┘  ↑
组名标签                                                    溢出才显示（可点开单组面板）
```

| 部件 | 规格 |
|---|---|
| 组行容器 | 高 `Ds.chipRowHeight`（28）；行间 0 间距（紧凑列表形态）；整块水平 padding 左 12（首页横屏同 `_hPad` 口径）；透明底（透出页面背景，同分类行） |
| 组名标签 | `Ds.fsBadge`(10) ・ `AppColors.text3` ・ 右侧 4dp ・ 不可点。（**多组辨识设计**：参考图源只有一组故无标签；DsPlayer 组数 2~4，标签回答「这行是什么」。若评审偏好无标签形态，删掉即单点改动） |
| 选项 chip | 尺寸/圆角复用 `PillButton`，**新增轻量变体 `subtle`**（见 3.3）；chips 间距 4 |
| 滚动区 | 仅溢出时滚动：`SingleChildScrollView(scrollDirection: horizontal)`；不溢出时为纯静态 Row |
| 行尾 ⌄ | 28×28（`Ds.iconButtonSize`）、`Icons.expand_more` 16（与「全部分类 ⌄」同款同尺寸）；**仅当该行溢出（`maxScrollExtent > 0`）时显示**——溢出判定见 §8.3 坑② |
| 行尾 ⌄ 角标 | 该组已选值非「全部」时右上角标数字（10px，主色底白字）——横滚后已选项不可见时的唯一指示 |

### 3.3 层级与选中态（轻量变体）

分类行 chips 是「实心主色选中」的重态；组行筛选 chips 必须低一档，避免两处抢视觉。新增 `PillButton(subtle: true)` 变体（默认 `false` 零回归）：

| 状态 | 分类行 chips（现状，不动） | 组行筛选 chips（subtle） |
|---|---|---|
| 未选 | 透明底 + `AppColors.border` 描边 + `text2` 文字 | 透明底 + **无描边**（border 透明）+ `text2` 文字 |
| 已选 | **实心 `cs.primary` 底** + `onPrimary` 白字 | **主色 12% 淡底 + 主色 35% 描边 + 主色 600 文字** |

- 主色取 `Theme.of(context).colorScheme.primary`（动态取色兼容，对齐 PillButton 现有注释）；
- 夜场无影改描边纪律：组行不加任何阴影，只描边/淡底。

### 3.4 单组展开面板（⌄ 打开，复刻参考图形态）

```
┌─────────────────────────────┐
│ ▁▁（拖柄）                    │
│ 类型                 共 10 个  ✕ │  ← 标题行：组名（15px 600）+ 计数（11px text3）+ 关闭
│                              │
│ ┌──────────┐  ┌──────────┐  │
│ │   全部    │  │  动作片   │  │  ← 两列等宽网格；选项块高 42、居中文字
│ └──────────┘  └──────────┘  │
│ ┌──────────┐  ┌──────────┐  │
│ │  喜剧片   │  │  爱情片   │  │     选中 = 主色淡底 + 主色描边 + 主色 600 文字
│ └──────────┘  └──────────┘  │     未选 = 纯文字（text2）、无框
│          …（可滚动）          │
└─────────────────────────────┘
```

| 部件 | 规格 |
|---|---|
| 面板基座 | `showAppSheetBox`（自定义头弹层，统一 `Ds.r4` 圆角 + 拖柄 + DsFocusScope 焦点陷阱）；高度自适应（内容驱动）+ `sheetScrollBody` 限高滚动 |
| 标题行 | 左：组名（`Ds.fsHead` 15 ・ w600）｜右：「共 N 个」（`Ds.fsCaption` 11 ・ text3）+ ✕ 关闭钮（28×28，`Ds.iconSize` ic2 16） |
| 网格 | 两列等宽（`GridView` / `Wrap` 计算半宽）、块高 42、块圆角 `Ds.r3`(8)、选项文字居中（`Ds.fsTitle` 13） |
| 选中态 | 与组行 subtle 变体同色系（主色 12% 淡底 + 35% 描边 + 主色 600），尺寸放大为块状 |
| 交互 | **点击选项 = 立即生效（`setFilter`），面板保持打开**（便于连续对比切换）；✕ / 遮罩 / 返回键关闭 |
| 计数文案 | 「共 N 个」N = 该组 `options.length`（含「全部」项，对齐参考图语义） |

> 与方案 1 的 FilterPanel 面（多组、纵向组标题 + Wrap chips、无关闭钮/无计数）为两种不同面板：方案 2 的单组面板是**该组专属**的放大浏览态，样式向参考图对齐。

### 3.5 整块折叠（点击已选分类 chip 切换显示/隐藏，P1 已实施）

**折叠 = 隐藏**（无细条形态；2026-10-16 用户拍板——首版"右侧 ⌃ + 摘要细条"被否决为交互耦合、观感差）：**再点一下当前已选中的分类 chip**，常驻筛选块整块隐藏；再点恢复。入口沿用分类 chip 内嵌的漏斗图标（方案 1/2 共用同一视觉符号：方案 1 点击弹面板，方案 2 点击切换常驻块的显示/隐藏）。

```
显示态                              隐藏态（再点已选分类 chip）
[推荐][原创音乐][翻唱音乐▽]          [推荐][原创音乐][翻唱音乐▽]
[排序] 推荐 最新 候选                 ────────── 网格 ──────────（整块零高度）
[语种] 全部 华语 欧美 日语 …  ⌄
────────── 网格 ──────────
```

| 部件 | 规格 |
|---|---|
| 切换入口 | 点**已选分类 chip**（两页 `onSelect`/`_onChipTap` 的 `已选` 分支）：方案 2 → `filterCollapsedNotifier.value = !value`；方案 1 → 弹面板（现状不变）；chip 内嵌漏斗图标为共用视觉指示（两模式均显示） |
| 隐藏态 | **整块不渲染**（零高度，无细条、无占位） |
| 恢复 | 再点已选分类 chip；自动化 `action tap vod_cats.cat.<i>` / `home.cat.<i>`（注意推荐 chip 隐藏时索引整体左移 1，先 `list` 确认） |
| 状态记忆 | 落 `SettingBoxKey.filterCollapsed`（默认 false=显示），重启保持。切换经 `filterCollapsedNotifier`：**FilterBar 内 VLB 局部订阅；组件只写 notifier，落盘在 main 全局订阅单点收口**（组件层零存储依赖，单测免 Hive） |
| 边界 | filters 为空整块不渲染；切分类不自动复位（全局偏好跨分类一致）；本机制的替代方案（分类行尾部加独立折叠钮）用户已提及但未采用——chip 入口与既有筛选语义同源 |

### 3.6 重置筛选入口与「切分类清已选」（方案 2 补充，2026-10-16）

方案 1 的重置仅在桌面/TV 左侧栏（「重置筛选(N)」），移动弹层本就无重置——方案 2 下补分类行入口：

| 部件 | 规格 |
|---|---|
| 位置 | 分类 chips 行右侧、`全部分类 ⌄` **之前**（`CategoryChipsBar` 新增 `preExpand` 动作槽；用户提议过的位置，`Icons.restart_alt`，与展开钮同尺寸 28/16） |
| 显隐 | 仅方案 2 + 竖屏/窄窗 + **有已选筛选**时出现（无筛选不占位；筛选块隐藏态下也可见可操作——这是它放分类行而非筛选块内的原因） |
| 行为 | `controller.resetFilters()`（基座既有：清空 + toast「已重置筛选」+ 回顶 + reload） |
| 自动化 id | `vod.reset_filter` / `home.reset_filter` |

**配套根修（同批，共享层单点）**：`CategoryFilter.applyFiltersFor` 增加 `filterSelection.clear()`——切分类/回推荐时同步清空已选（筛选选择属于分类语境：组 key/选项语义随分类不同，旧参数不应带给新分类请求，`fetchPage` 的 `ext=filterSelection`）。**修前现象**：换分类后常驻行高亮残留 + 列表被旧条件过滤（方案 1 下藏在弹层里不易察觉，方案 2 常驻可见即暴露；2026-10-16 真机实锤）。

### 3.7 「全部」默认选中语义（2026-10-16 用户实锤）

**未筛选态（该组无值）时，空值项（「全部」）显示为选中**。选中判定统一走 `filterOptionSelected(selection, group, option)`（顶层函数，`category_filter.dart`；FilterBar 行内、单组面板、FilterPanel 三处共用）：

- **语义**：`value` 为空串 = 无筛选 = 「全部」（与 setFilter/resetFilters 的空值语义一致）；
- **未筛态**：`current` 为空 → 选中条件 = `option.value.isEmpty` → 「全部」默认高亮；首次进入/重置/换分类后同样成立（三者都清空 selection）；
- **修前现象**：严格匹配（`selection[key] == option.value`）下未筛态**所有项都不高亮**，「全部」看起来「没被选中」（用户："展开后能看到该筛选行的全部按钮是被选中的，重置结果也一样"）；
- **配套**：`setFilter(key, '')`（点「全部」）**不落空串值**——直接 `remove(key)`，否则 `encodeExt` 会把 `{"key":""}` 空参数编码带给源；
- 排序类**无「全部」项**的组：未筛态无任何项选中（源未给默认项语义，保持现状）。

## 四、内容规则（裁决点）

**R1 · 一组一行**：`filters` 的每个组渲染为一行（组名标签 + 选项流），行间无分隔线（28dp 行高自带呼吸感）。

**R2 · 溢出才滚动、才出 ⌄**：组内容总宽 ≤ 行可用宽 → 纯平铺（无滚动、无 ⌄）；> 可用宽 → 可横滚 + 行尾 ⌄。判定见 §8.3 坑②。

**R3 · 点击选项 = 立即生效**：调用现有 `setFilter(key, value)`（同项再点取消、`filters.refresh()`、列表清空重载、回顶），行不关闭、不弹层、不显示确认。

**R4 · 行内 / 单组面板同源**：二者读写同一 `filterSelection`（RxMap），任一侧改动另一侧即时同步（天然成立，无需额外桥接）。

**R5 · `filters.isEmpty` → 整块不渲染**（源未提供筛选 / 推荐模式 / 无筛选分类）。

**R6 · 裁决记录（备选方案与否决理由）**：

| 备选 | 内容 | 裁决 |
|---|---|---|
| A（v1 初稿，已否决） | 全部组选项平铺串联成一行（组名标签分段） | ❌ 用户评审否决：多组混流可读性差、无法「只看一种条件的全部项目」 |
| B（采用，v2） | 每组一行 + 溢出才 ⌄ + 单组展开面板 | ✅ 常用条件常驻可见、按行归属清晰；溢出组保留完整浏览通道 |
| C | 每组一行 + **总是**显示 ⌄ | ❌ 否决：内容少的组（年份/排序）条目已全部可见，⌄ 无意义且增加噪音（用户明确「内容较少的自然没有」） |

## 五、状态与边界

| 场景 | 行为 |
|---|---|
| 切分类（chip / 全部分类面板） | `applyFiltersFor(tid)` 换内容；新分类无筛选 → 整块消失（高度变化一次，与现状漏斗显隐同级，可接受）；有筛选 → 各行的溢出状态重新判定（组内容与屏宽都参与） |
| 换源 / 清场 | `resetCategoryContext` 清 filters → 整块消失；新源返回后再出现 |
| 筛选生效中（选值非「全部」） | 对应选项高亮；该行 ⌄（若有）显示角标数字 |
| 推荐模式（首页未选分类 / 点播「推荐」tab） | `filters` 为空 → 整块不显示（现状口径） |
| Web 源 | 内容区整体让位 WebPane，无分类行 → 无组行（现状口径） |
| 文件浏览器式源 | 分类行仍在，filters 通常为空 → 整块自然不出现（无需特判） |
| 特化 tab 镜像（`vod.custom.*`） | 与 vod 同构生效；UiActions id 带 scope 后缀（`vod.custom.<id>.filter.*`） |
| 加载中（切分类/筛选） | 组行保留可交互（与分类行一致），细进度条在块下方指示 |
| 屏宽变化（旋转/分屏/竖窗拉伸） | 溢出判定随 `ScrollMetricsNotification` 自动重判（§8.3 坑②），行布局跟随 |
| 横屏 / TV / 桌面宽屏 | 组行**不显示**，恒左侧常驻栏（§六） |

## 六、形态适用面与入口互斥（关键）

| 形态 | 方案 1（默认） | 方案 2 |
|---|---|---|
| 竖屏手机 / 窄窗 | 现状：顶栏「筛选」钮 + chip 漏斗 → 全组弹层 | ★ 组行常驻（每组一行）+ 溢出组 ⌄ 单组面板 |
| 桌面宽屏（≥ `Bp.desktop`） | 左侧常驻栏 | 同左（**不变**，设置不生效） |
| TV / 横屏模式 | 左侧常驻栏 | 同左（**不变**，设置不生效） |

**方案 2 生效形态下的入口互斥**（避免双入口/弹层残留）：

1. 点播顶栏「筛选」图标按钮**隐藏**（组行常驻在分类下方，聚合面板入口不需要；自动化 `home.filter`/`_openFilterPanel` 在方案 2 下语义 = 确保常驻块显示）；
2. 分类 chip 内嵌漏斗图标**保留显示**（两方案共用视觉符号：方案 1 = 弹层入口，方案 2 = 常驻块显示/隐藏指示，点击已选 chip 切换——2026-10-16 用户拍板，勿再隐藏）；
3. 点已选分类 chip 的行为：方案 1 = 弹面板（现状）；方案 2 = **显示⇄隐藏常驻筛选块**（§3.5）；
4. `showFilterSheet`（全组聚合面板）在方案 2 下不再有入口——每组各自的 ⌄ 面板承接「完整浏览」（§二 非目标）。

**零回归铁律**：方案 1 下上述四条均按现状执行（顶栏按钮在、漏斗在、点 chip 弹全组面板、无组行）。

## 七、设置项（设置 → 外观）

- **位置**：外观 tab「界面密度」行之后、「剧名跑马灯滚动」之前（同属界面配置域）；
- **形态**：`ListTile(dense)` + `SegmentedButton<FilterDisplay>`（与「界面模式」行同构）：

| 字段 | 文案 |
|---|---|
| 标题 | `筛选显示方式` |
| 选项 1 | `弹层（默认）` |
| 选项 2 | `常驻筛选行` |
| 副标题 | `常驻筛选行：每个筛选条件各占一行排在分类下方，超出可横向滑动，⌄ 展开该条件的全部项目。横屏 / TV / 桌面宽屏恒为左侧常驻栏，不受此项影响。` |

- 恒显示（不做平台隐藏；桌面/TV 下由副标题说明不生效的原因）；
- 切换即时生效：`Pref.filterDisplay` 为普通偏好，设置页切换后 `setState` 重建自身；首页/点播页在下次 build 读取即可（两页常驻 IndexedStack，切 tab 回来自动重建）。

### 7.1 键与枚举（实现契约）

```dart
// lib/utils/storage_key.dart（SettingBoxKey）
static const String filterDisplay = 'filterDisplay';   // 0=sheet（默认）1=inline

// lib/models/common/filter_display.dart（新文件，形态对齐 ui_form.dart）
/// 筛选区显示方式（docs/ui/VOD-FILTER-MODE2-DESIGN.md）：
/// 方案 1 弹层（默认，现状）↔ 方案 2 常驻筛选行（每组一行）。
enum FilterDisplay {
  /// 弹层：顶栏「筛选」按钮 / 分类 chip 漏斗 → 全组底部面板。
  sheet,

  /// 常驻筛选行：分类下方每组一行，溢出组行尾 ⌄ 展开单组面板。
  inline,
}

// lib/utils/storage_pref.dart（Pref，形态对齐 uiForm getter/setter）
static FilterDisplay get filterDisplay =>
    FilterDisplay.values.elementAtOrNull(
      _setting.get(SettingBoxKey.filterDisplay, defaultValue: 0),
    ) ?? FilterDisplay.sheet;
static set filterDisplay(FilterDisplay v) =>
    _setting.put(SettingBoxKey.filterDisplay, v.index);
```

## 八、实现落点

### 8.1 新增组件 `lib/pages/common/filter_bar.dart`（两个件）

```dart
/// 常驻筛选行块（方案 2，docs/ui/VOD-FILTER-MODE2-DESIGN.md §三）：
/// 分类行下方「每组一行」的筛选区；溢出组行尾 ⌄ 打开单组面板。
/// 首页/点播共用；数据与回调同 FilterPanel（groups/selection/onSelect）。
class FilterBar extends StatelessWidget {
  const FilterBar({
    super.key,
    required this.groups,          // RxList<T4FilterGroup>（filters）
    required this.selection,       // RxMap<String, String>（filterSelection）
    required this.onSelect,        // 复用 controller.setFilter
    required this.actionsScope,    // 'home' / _scopeId：注册自动化 id
  });
}

/// 单组展开面板（⌄ 打开）：标题（组名 / 共 N 个 / ✕）+ 两列选项网格。
Future<void> showFilterGroupSheet(
  BuildContext context, {
  required T4FilterGroup group,
  required RxMap<String, String> selection,
  required void Function(String key, String value) onSelect,
});
```

内部要点：

1. **按组逐行构建**：`Column(children: [for (final g in groups) _FilterGroupRow(...)])`；
2. `_FilterGroupRow`（`StatefulWidget`）：
   - 组名标签 + `SingleChildScrollView(horizontal)`（内含选项 Row）+ 条件渲染的 ⌄；
   - **溢出判定 = `NotificationListener<ScrollMetricsNotification>`**：`metrics.maxScrollExtent > 0` → `setState` 显 ⌄（§8.3 坑②）；
   - 选项 chip = `PillButton(label, subtle: true, selected: selection[g.key] == opt.value, onTap: () => onSelect(g.key, opt.value))`；
   - ⌄ 点击 → `showFilterGroupSheet(...)`；`activeCount > 0` 时角标（该组已选值 ≠「全部」项的值——实现按「selection 中该 key 有值」判定即可）；
3. `groups.isEmpty` 时返回 `SizedBox.shrink()`（双保险，调用点也会判）；
4. UiActions 注册（build 内幂等覆盖，模式对齐 `CategoryChipsBar.bindScope`）：
   `<scope>.filter.<gi>.<oi>`（gi=组下标 oi=选项下标 → onSelect）、`<scope>.filter.more.<gi>`（⌄ → 打开该组面板）。
   owner 由页面用独立后缀 `unbind`：`'${_scopeId}_filter'` / `'home_filter'`（对齐 chips 的 `_cats` 模式）。

### 8.2 改动点清单

| 文件 | 改动 |
|---|---|
| `lib/pages/common/filter_bar.dart` | **新增**（§8.1：FilterBar + showFilterGroupSheet） |
| `lib/models/common/filter_display.dart` | **新增**（§7.1 枚举） |
| `lib/utils/storage_key.dart` | + `filterDisplay` 键 |
| `lib/utils/storage_pref.dart` | + `Pref.filterDisplay`（默认 `sheet`） |
| `lib/pages/common/pill_button.dart` | + `subtle` 变体（默认 false 零回归，§3.3） |
| `lib/pages/vod/vod_page.dart` | ① `_content` 的 `_categoryTabs` 后插 `FilterBar`（条件：`Pref.filterDisplay == inline && filters.isNotEmpty && !isLandscapeUiForm && maxWidth < Bp.desktop`）② 顶栏「筛选」按钮条件 + `&& Pref.filterDisplay == sheet` ③ `funnel:` 条件 + 同款 ④ `onSelect` 里 `_openFilterPanel()` 调用点加模式判断 ⑤ dispose `unbindOwner('${_scopeId}_filter')` |
| `lib/pages/home/home_page.dart` | 同构：`_content` 插入位（分类 chips 行 Obx 之后）、`funnel:` 条件、`_onChipTap` 的 `_openFilterPanel()` 判断、`unbindOwner('home_filter')` |
| `lib/pages/settings/tabs/appearance_tab.dart` | 「界面密度」行后新增设置行（§七） |

### 8.3 实现坑位（写代码前必读）

1. **Obx 惰性依赖坑**：`ListView.builder` 的 itemBuilder 在布局阶段惰性调用，其中读 Rx **不注册依赖**（AGENTS 既有条款）。本设计的行内容为少量固定 widget（每行 ≤ 30 chips、轻量），统一用**同步段构建的 `Column` / `Row`**（非 builder），天然注册依赖并规避该坑；若未来单组选项达到数百项再考虑 builder + 同步段快照（`Map.from(selection)`）方案；
2. **溢出判定（⌄ 显隐）**：首选 `NotificationListener<ScrollMetricsNotification>`——它在**内容或视口尺寸变化后**都会发出（区别于 `ScrollNotification` 只在用户滚动时发），`metrics.maxScrollExtent > 0` 即溢出。首次布局前初始态为「不显示 ⌄」也正确（单帧后通知即修正）；切分类/切源后 metrics 变化自动重判。备选（更简单但欠精确）：估算选项总宽 vs `LayoutBuilder` 宽度；**不要**用「选项数 > N」的魔法阈值（文本长度不一，必错）；
3. **选中态刷新**：`setFilter` 内已有 `filters.refresh()` 强制通知（RxMap 同实例赋值不通知的补偿），FilterBar 内**不要**再补额外刷新；
4. **宽度条件复用同一表达式**：组行显隐的宽屏判定必须与 `showSidebar` 完全一致（`constraints.maxWidth >= Bp.desktop || isLandscapeUiForm`），不得散写第二种口径（HOME/VOD 两页各一处，均在既有 `LayoutBuilder` 内可取值）；
5. **特化 tab 域**：vod 的 `actionsScope` 传 `_scopeId`（`vod` / `vod.custom.<id>`），与特化域隔离；home 传 `'home'`；
6. **单组面板入口统一**：`showFilterGroupSheet` 走 `showAppSheetBox`（不新开 showModalBottomSheet 旁路，G1 闸门）；面板内选项块用 `PillButton` 的放大变体或独立块组件，两列布局用 `Wrap` + 半宽计算（固定 `childAspectRatio` 的 GridView 在文字长短不一时观感差）。

### 8.4 最小验证（非平凡逻辑留检查）

- 新增 `test/filter_bar_test.dart`：①多组渲染为多行（行数 = 组数）；②空组零高度；③点选项回调携带 (key, value)；④已选高亮 + ⌄ 角标数字；⑤subtle 变体选中色非实心主色；⑥溢出判定纯逻辑（给定 maxScrollExtent 值 → ⌄ 显隐）。
- 现有测试回归：`flutter test --no-pub`（filter_panel/category 相关用例不受影响，FilterBar 为新增件）。

### 8.5 实施记录（2026-10-16，小米真机验收过；两条真机实锤坑，勿回退）

**坑① GetX Obx 依赖注册窗口**：`RxInterface.proxy` 只在 Obx **builder 同步执行期**有效（fork 源码 `RxInterface.notifyChildren` 的 try/finally 出栈即恢复）——**子组件的 build 里读 Rx 不注册依赖**；且若 Obx builder 内没读任何 Rx value（如只做非 Rx 的 Pref 判断），GetX 直接抛「improper use」**红屏**（首版在调用点用 Obx 包壳即踩此雷，真机整页红屏 + BOTTOM OVERFLOWED）。**定局**：FilterBar **自带 Obx + 同步段快照**（`List.of(groups)` / `Map.from(selection)` 走 mixin 方法必经 value getter 注册），调用点只做普通条件判断、**禁止**再包壳。回归闸 = `filter_bar_test.dart` 的「响应式自持」用例。

**坑② 普通 Pref 不触发常驻缓存页重建**：`Pref.filterDisplay` 是普通值，壳内 IndexedStack 常驻 tab 页在设置切换后不重建——真机实锤「切回弹层后筛选行残留，切 tab 才消失」。**定局**：`FilterDisplay` 配全局 `filterDisplayNotifier`（ValueNotifier，机制同 ThemeUtils.revision）：main 启动时从 Pref 初始化、设置页双写、两页 initState 订阅（`_onFilterDisplayChanged` → setState 整页重建，入口互斥/筛选行显隐同帧对齐）。**新增同类「设置影响常驻页」的开关一律照此办理，勿直读 Pref 判显隐。**

**真机验收结论（小米 K60U，2026-10-16）**：设置-外观切换即时生效（不切 tab）；5sing 源点播页「排序/语种」每组一行；排序行不溢出无 ⌄、语种行溢出有 ⌄ + 已选角标；点「华语」列表刷新 + 轻量高亮；⌄ 面板 = 「语种 / 共 10 个 / ✕」+ 两列网格（与参考图形态一致）；切回弹层零回归（顶栏按钮/chip 漏斗/弹层全恢复）；restart 后 improper use 计数 0。首页筛选行未实测（当前首页源无 filters 数据；组件与插入位已达真机级验证）。

## 九、原型口径（铁律）

- 原型 `VOD-FILTER-MODE2-PROTOTYPE.html` **只参考布局与信息层级**；一切样式实现取 `lib/utils/app_colors.dart` 与 `lib/common/density.dart` 令牌，禁止从原型抄颜色/圆角/字号硬编码；
- 原型中筛选组数据为示意（「类型 / 地区 / 年份 / 排序」为常见源形态），真实数据由源 `filters` 动态返回；
- 选中即生效、无「确认」按钮——原型点击仅作层次演示。

## 十、验收清单

| # | 项 | 判据 |
|---|---|---|
| 1 | 设置切换 | 外观 →「筛选显示方式」切「常驻筛选行」→ 回点播页：分类下方按组逐行出现筛选行 |
| 2 | 一组一行 | 组数 = 行数；每行含该组全部选项（组名标签 + 选项流） |
| 3 | 溢出形态 | 超出屏宽的行：可横滚 + 行尾 ⌄；**未溢出的行：整组平铺、无 ⌄ 无滚动**（年份/排序这类短组） |
| 4 | 点击生效 | 点选项 → 列表刷新、选项高亮、**不弹层**；同项再点取消 |
| 5 | ⌄ 单组面板 | 标题 = 组名 + 「共 N 个」+ ✕；两列网格全部项目；点选项即生效且面板不关闭；✕/遮罩/返回关闭 |
| 6 | 面板 ↔ 行内同步 | 面板内选择与对应行高亮双向同步；只影响该组（他组不变） |
| 7 | 入口互斥 | 方案 2 下：顶栏「筛选」钮不可见、分类 chip 无漏斗、点已选 chip 无弹层 |
| 8 | 形态互斥 | 桌面宽窗 / 手机切横屏模式：恒左侧栏，无组行（两种模式同） |
| 9 | 方案 1 零回归 | 切回「弹层」：现状按钮/漏斗/全组弹层/点 chip 全部行为与今日逐字一致 |
| 10 | 边界 | 推荐模式/无筛选源/Web 源/文件源：无组行；换源/切分类内容跟随、溢出状态重判；旋转屏后重判 |
| 11 | 自动化 | `action tap vod.filter.0.1` 选中第 1 组第 2 项；`action tap vod.filter.more.0` 开第 1 组面板；`action tap vod_cats.cat.<i>`（已选分类）切换常驻块显示/隐藏；`action dump` 后 logcat 可确认 selection |
| 12 | 静态门禁 | `flutter analyze --no-pub` 零问题；新增单测绿 |
| 13 | 显示/隐藏切换（§3.5） | 点已选分类 chip → 整块隐藏（网格上移、无细条）；再点恢复；重启保持隐藏态；chip 漏斗图标两模式均显示 |
| 14 | 重置与清残留（§3.6） | 有已选时分类行出现 ↺ → 点击清空（toast + 各组回默认 + 按钮隐去）；换分类后筛选自动清空（无高亮残留、请求不带旧参数） |
| 15 | 「全部」默认选中（§3.7） | 首次进入/重置/换分类后，带「全部」项的组显示「全部」选中；点「全部」清除该组筛选且请求不带空参数（`encodeExt` 无 `{"k":""}`） |

## 十一、分期与可选增强

**P0（本次实施范围）**：组行块（每组一行）+ 溢出判定与 ⌄ + 单组面板 + 设置项 + 入口互斥 + 单测。

**P1（2026-10-16 用户确认需要，已实施）**：整块折叠/隐藏——规格与形态见 §3.5（展开态右侧 ⌃ 收起为细条：筛选 + 已选摘要 + ⌄ 展开；状态落盘重启保持）。原型屏 6 为形态依据。

**P2（观察项）**：单组面板的「已选置顶」或「重置本组」；多组源的组顺序/显隐定制（源未给语义前不做）。

## 附 · 决策记录（2026-10-16）

| # | 决策 | 依据 |
|---|---|---|
| 1 | 第 2 套方案仅在非左栏形态生效；宽屏/TV/横屏恒左栏 | 左栏已是"常驻"形态，再做行形态无增量；避免两套常驻并存 |
| 2 | **一组一行**（v2 主结构） | 用户评审原话：「每一种筛选条件都要在分类下方占一行，比如语种单独一行，年份单独一行」 |
| 3 | 溢出才滚动/才出头 ⌄；不溢出整组平铺 | 用户原话：「内容较多的可以横向滚动与右侧下拉按钮展开」「内容较少的自然没有横向滚动与右边的下拉按钮」 |
| 4 | ⌄ 展开 = **单组面板**（组名 + 共 N 个 + ✕ + 两列网格） | 用户原话：「展开界面只看它这一种筛选条件的全部项目」+ 参考图形态 |
| 5 | 方案 2 取消全组聚合面板入口 | 每组各自可展开后聚合面板失去意义（§二 非目标） |
| 6 | 默认方案 1，设置-外观切换 | 用户明确要求（"默认当前方案"） |
| 7 | 组行 chips 采用轻量变体（非实心主色） | 与分类行形成视觉层级，避免两处同权重相争 |
| 8 | 面板内点选不自动关闭 | 便于连续对比切换；✕/遮罩/返回关闭（参考图有显式 ✕，暗示面板常驻） |
| 9 | 组名标签保留（参考图无） | 参考图只有一组故无标签；DsPlayer 2~4 组需要"这行是什么"的答案；评审如不要则单点删除 |
