# 自定义底部导航标签页设计（CUSTOM-NAV-TAB-DESIGN）

> 状态：已实施（真机验收待做） ｜ 最后更新：2026-10-03 ｜ 关联版本：v0.8.0 ｜ 关联代码：lib/models/common/custom_tab.dart、lib/pages/shell/shell_page.dart、lib/pages/settings/custom_tabs_page.dart、lib/pages/common/scope_args.dart
> 原型：[prototype/24-custom-nav-tab.html](prototype/24-custom-nav-tab.html)（外观分组 / 管理页 / 编辑弹层 / tab 生效态 / 换源过滤态 / 收藏过滤态 / 横屏 Rail，共七屏）

一句话：**把底部导航从「固定几种开关」升级为可自定义特化 tab**——用户自己创建 tab（名称 / 图标 / 源过滤条件全自定义），tab 内容是点播页的镜像，但换源、收藏、历史全部被该 tab 的源过滤条件收敛。典型用法：建一个「小说」tab（换源只见小说源）、「音乐」tab、「漫画」tab、「短剧」tab……**框架不穷举任何预设**，类别取值域跟随源生态动态生成。

## §〇、原型的使用口径（实施 agent 必读，防照抄）

**原型 24 只表达「信息架构 + 交互关系」，不是视觉/像素规格，禁止照抄原型样式**。实施第一步是读壳子现有代码，全部改动以现有结构与样式体系为准：

| 原型画的内容 | 实施的真实口径 |
|---|---|
| 屏① 外观「底部导航」分组卡片 | 分组结构与现有 4 个 SwitchListTile **零改动**，仅追加一个「自定义标签页」入口行（与外观页现有入口行同款组件：标题 + 右侧值文本 + chevron） |
| 屏② 管理页卡片、屏③ 编辑弹层 | 新页面/新弹层，但样式一律复用壳子现有卡片（`AppColors.cardShadow/cardBorder`）、`app_sheet.dart` 的 sheet 骨架与 `ClearableTextField` 等既有组件，不搬原型 CSS |
| 屏④ 点播镜像内容 | **VodPage 原样复用**（参数化注入，见 §四）——壳子不新建任何点播页组件；顶栏按钮、分类 chips、卡片墙全部是现有实现 |
| 屏⑤ 换源弹层 | `site_picker_sheet.dart` 原样复用，仅新增 `filter` 参数与标题徽标，布局/搜索/tag 体系零改动 |
| 屏⑥ 收藏过滤提示条 | `FavoritePage` 现有布局上加一条提示行，卡片/网格零改动 |
| 底栏/Rail 自定义项样式 | 现有 `NavigationDestination`/`_tvRailItems` 组件体系内加项，图标二态（预设 IconData / emoji Text）见 §六 |

**判据**：实施 diff 里若出现「新建点播页/换源弹层副本/原型同款样式」，即为跑偏。

## §一、需求与现状

### 需求（用户 2026-10-02 原话归纳）

1. 外观-底部导航现有 4 个固定开关，用户后续需要**任意特化 tab**：照搬点播页，只是换源里只能选某类源（小说/音乐/漫画/短剧……），tab 名字自己起；
2. **不应穷举**——tab 的名字、图标、过滤源的条件都可能千变万化，必须是通用机制；
3. 特化 tab 点开的**收藏、历史也要条件性过滤**：沿用已有收藏/历史页面，传入站源过滤（用户已拍板，不另建页面）。

### 现状盘点（2026-10-02 代码核实）

| 组件 | 现状 | 结论 |
|---|---|---|
| tab 组装 | `shell_page.dart` L53-104：`showHomeTab/showSearchTab/showShelfTab/showAgentTab` 四 Rx，`navCount` L59-64，`bottomNavIds` L96-104 single source（已 id 化）；页面列表 `_pages` L334-342 与底栏 destinations L569-609、TV Rail `_tvRailItems` L624-641、桌面 Rail `desktopRailIds` L109-119 平行声明 | 插入点集中在 ShellController，四处平行声明需同步 |
| 源类别字段 | `T4Site.category`（t4.dart L51-54，drpyS 中文键「类型」）取值域：影视/小说/漫画/短剧/音乐/听书/动漫/图片/搜索，引擎源导入缺省补「影视」（site_service.dart L952-966） | 过滤维度的数据基础已存在 |
| 类别消费先例 | `resolveSourceKind`（source_kind.dart L8-30：category 字面 + `[书][画][漫]` 标签兜底，仅 video/novel/comic 三分）；`_isMusicSite`（detail_controller.dart L1645-1647：「音乐/听/听书」类别 + `[听]` 标签） | 归一化逻辑已有雏形，需一个单点全类别归一化函数 |
| 换源弹层 | `site_picker_sheet.dart` L77-94 入口，`_filtered()` L223-241 仅 tag（源名 `[xx]` + 家族 tag）与关键词过滤；`applyCurrent`/`currentSiteKey` 参数已有（首页在用） | **无 category 过滤参数**，需加 `filter`；独立作用域用法有现成范式 |
| 当前源状态 | `SiteController.current` 全局单例（site_service.dart L95-100），`setCurrent` 持久化 `lastSiteKey`（L975-987）；首页例外用独立 `homeSiteKey` + `applyCurrent:false`（home_page.dart L344-350）；`VodController` 单例 `ever(current)` 重载（vod_controller.dart L27-39） | 特化 tab 必须有独立源作用域，否则互相污染 |
| 收藏/历史页 | `FavoritePage`/`HistoryPage` 均无参无过滤（favorite_page.dart L17-18、history_page.dart L19-20）；条目为裸 Map，含 `entry['site']['key']`（history_service.dart L53-60/170-194） | 按 siteKey 过滤可行，加可选参数即可 |
| LazyIndexedStack | 按 **runtimeType 键控**冻结缓存（lazy_indexed_stack.dart L22-67） | 同类型多实例会撞缓存键——特化页接入要点，见 §四 |
| 底栏容量 | M3 NavigationBar 每项最小 ~80dp，全开 7 项在 360dp 已必挤（AGENT-TAB-DESIGN §五） | 自定义 tab 守门按**总项数 ≤7** 设计 |

## §二、信息架构与数据模型

### 2.1 核心概念：CustomTabConfig

```dart
/// lib/models/common/custom_tab.dart（新文件）
class CustomTabConfig {
  final String id;               // 稳定 id（创建时时间戳+随机串），作用域/持久化锚点
  final String label;            // tab 名（用户任意输入，建议 ≤4 字）
  final String? emoji;           // emoji 图标（非空优先渲染）
  final String iconKey;          // 预设图标 key（emoji 空时兜底，单点映射表 → IconData）
  final List<String> categories; // 类别过滤（空 = 不限）
  final List<String> siteKeys;   // 源白名单（空 = 不限）
  final bool enabled;            // 是否显示在底栏（停用保留配置，默认 true）
}
```

- **持久化**：setting box 新 key `customTabs`（JSON 数组，`JsonUtils.encode/parseList`）；`storage_key.dart` + `storage_pref.dart` 加读写封装。
- **匹配语义（单点函数，全 app 唯一判定入口）**：

```dart
bool matchCustomTab(CustomTabConfig cfg, T4Site site) {
  final catOk = cfg.categories.isEmpty ||
      cfg.categories.contains(siteCategoryOf(site));
  final keyOk = cfg.siteKeys.isEmpty || cfg.siteKeys.contains(site.key);
  return catOk && keyOk;
}
```

**维度间 AND、维度内 OR**；两维全空 = 匹配全部源（与点播 tab 等价，允许创建，编辑页提示「未设条件，行为同点播」）。这就是「不穷举」的落点：类别多选 ∩ 源白名单的组合表达力足够覆盖「小说 / 音乐+听书 / 我勾的 5 个源」等一切玩法，且完全可解释。

### 2.2 类别归一化：SiteCategory.of（单点）

扩展 `lib/utils/source_kind.dart`（就近收敛，勿另开文件）：

```dart
/// 全类别归一化（比 resolveSourceKind 的三分粒度细，供自定义 tab 过滤用）
String siteCategoryOf(T4Site site) {
  final c = site.category.trim();
  if (c.isNotEmpty) return c;                    // ① category 字面优先
  if (site.name.contains('[书]')) return '小说';  // ② 标签兜底：[书][画][漫] 与 guessSourceKind 同口径
  if (site.name.contains('[画]') || site.name.contains('[漫]')) return '漫画';
  if (site.name.contains('[听]')) return '听书';   // [听] 为本设计扩展兜底（guessSourceKind 无此分支）
  return '影视';                                  // ③ 缺省与导入补齐口径一致
}
```

- **不做语义合并**：「听书」不并入「音乐」（用户可能单独建听书 tab）、`[听]` 兜底归「听书」而非音乐系——类别过滤是**列表可见性**问题，与 `_isMusicSite` 的**播放接管**判定（音乐+听书都接管）互不影响，两套口径各自独立、都保持简单可预期。
- **类别 chips 动态生成**：编辑页的类别选项 = 全部源归一化去重 + 每类计数徽标（如「小说 12」），**不写死枚举**——drpyS 生态出现新类别值自动浮出，无需发版。

### 2.3 命中源集合

```dart
/// 纯函数放模型层（custom_tab.dart 不 import SiteController——SiteController
/// 的作用域自愈要用 matchCustomTab，模型反向 import 会循环依赖；调用方传源列表）
List<T4Site> matchSites(List<T4Site> all, CustomTabConfig cfg) =>
    all.where((s) => matchCustomTab(cfg, s)).toList();

Set<String> matchSiteKeys(List<T4Site> all, CustomTabConfig cfg) =>
    matchSites(all, cfg).map((s) => s.key).toSet();  // 收藏/历史过滤用
```

调用方一律 `matchSites(SiteController.to.sites, cfg)` 现算——`sites` 是合成视图 RxList，实时反映源增删，**勿缓存结果**。

## §三、源作用域（核心架构：tab 互不污染）

特化 tab 的当前源**独立于全局 `SiteController.current`**——「小说」tab 选了源 A 不影响「点播」tab 的当前源，各 tab 各自记忆。照抄首页 `homeSiteKey` 的既有范式，泛化为按 tabId 的作用域表：

```dart
// SiteController 扩展
final _scopedSites = <String, Rxn<T4Site>>{};   // tabId → 当前源（内存 Rx，供 ever 监听）

T4Site? scopedSite(String tabId, {CustomTabConfig? cfg});  // 读：无记忆时懒初始化
void setScopedSite(String tabId, T4Site site);             // 写 + 持久化
```

- **持久化 key**：site box `lastSiteKey:tab:<id>`（与 `lastSiteKey` 同款机制）；
- **懒初始化**：首次进入无记忆 → 取过滤器命中的**第一个源**；命中为空（源全被删）→ 空，页面走「无可用源」空态（复用现有空态组件）；
- **作用域自愈（revalidate）**：记忆的源已不存在、**或过滤器收窄后不再命中** → 回退首个命中源（与全局 lastSiteKey 校正 L533-535 同款）。自愈入口统一为 `revalidateScopedSites(List<CustomTabConfig>)`（配置列表作参数注入——SiteController 不反向依赖配置持有方），**由持有配置的 ShellController 在两个时机驱动**：① 源列表变化（`ever(SiteController.sites)`）② 配置编辑保存 / 启停后。

### VodPage / VodController 参数化（不复制页面）

| 层 | 改造 |
|---|---|
| `VodPage` | 加可选参数 `CustomTabConfig? scope`——**null = 现状全局行为，零改动**；非 null：顶栏换源按钮走 `showSitePicker(filter: (s) => matchCustomTab(scope, s), currentSiteKey: scopedSite(scope.id)?.key, applyCurrent: false)`，选中回调 `setScopedSite`（首页同款姿势）；顶栏「收藏/历史」跳转带 `arguments: {'siteKeys': matchedSiteKeys(scope)}`（§五） |
| `VodController` | 构造加可选 `scope`（CustomTabConfig——与 VodPage 同参统一，勿一处传 cfg 一处传 tabId）；默认实例保持 `Get.put(VodController())` 全局单例不动；特化实例 `Get.put(VodController(scope: cfg), tag: 'custom-tab:<cfg.id>')` 按需创建、tab 删除或停用时 `Get.delete(tag:)`。内部站点解析（`client` 构造 L27-29 / precheck）与 `ever` 监听按 scope 分叉：`scope == null` → `SiteController.current`（现状）/ 非 null → `scopedSite(scope.id)` 对应的 Rx |
| `DetailArgs` | 加可选 `tabId` 透传：特化 tab 内点卡片进详情时携带；详情页换源按钮（detail_controller.dart L2188 `switchSitePrompt`）在 tabId 非空时同样走 `filter + applyCurrent:false + setScopedSite`——**从特化 tab 进详情，换源也收敛在过滤域内**，且不再误改全局当前源。从搜索/收藏/历史等入口进详情不带 tabId，保持全局行为。详情侧用 tabId 反查配置（ShellController 持有 customTabs）；查无（tab 已删/停用）→ 退化全局换源行为，天然兜底 |
| 阅读器/音乐链路 | **零改动**——novel/pics 分流（detail_controller L694-728）与音乐接管（L1649-1694）按 PlayType 协议前缀判定，与 tab 过滤正交，自动正确 |

### LazyIndexedStack 缓存键要点（实施必读）

`lazy_indexed_stack.dart` 的冻结缓存按 **runtimeType** 键控——两个特化 tab 若都直接用 `VodPage` 会互撞缓存键（冻结实例串台）。处置：每个特化 tab 用薄壳 `ScopedVodPage(config)`（独立 widget 类型）包 `VodPage(scope: config)`。**两个 ScopedVodPage 仍同类型**，所以缓存键需扩展为 `runtimeType + widget key`：给 `LazyIndexedStack` 的冻结键计算加「子项带 key 时拼 key」的优先分支（`ValueKey(tabId)`），无 key 走 runtimeType 兜底——既有页面全部无 key，行为零变化。

## §四、tab 组装与守门

### 插入位置与顺序

固定插在 **「电视」之后、「书架」之前**（语义：内容区段内，点播系 tab 相邻）。列表顺序 = 配置数组顺序，管理页提供**上移/下移**（不做拖拽——两个 IconButton 成本远低于拖拽排序实现，收益相同）。

`ShellController` 持有 `customTabs = <CustomTabConfig>[].obs`（启动读 Pref；管理页增删改 / 启停后写回并通知——底栏 / Rail 的 Obx 即时重建），`navCount` getter（L59-64）改为再叠加 `customTabs.where((c) => c.enabled).length`。

```
竖屏底栏（示例，全开 + 2 自定义）：首页 · 点播 · 电视 · 📖小说 · 🎵音乐 · 书架 · 搜索 · AI · 我的
```

### 守门（总项数，不是自定义数）

- 自定义 tab **上限 3 个**（`navCount` 最多 3+4+3=10 项的硬边界收敛）；
- **启用/新建时校验 `navCount ≤ 7`**：超过则提示「底栏项已达上限，请先关闭不常用标签页」（toast + 编辑页禁用启用开关的说明文案）——与 AGENT-TAB-DESIGN §五 的 7 项挤压预案（360dp label 裁切时 icon-only 兜底）同一水位，不引入新溢出形态。

### 四处平行声明同步

| 声明处 | 动作 |
|---|---|
| `bottomNavIds`（L96-104） | `enabled` 的自定义项按序插 `nav.custom.<tabId>` |
| `_pages`（L334-342） | 同位置插 `ScopedVodPage(config: cfg)` |
| 底栏 destinations（L569-609） | 同位置插项；icon 二态：emoji 非空 → `Text(emoji)`，否则 `Icon(映射表[iconKey])`；label = `cfg.label` |
| `_tvRailItems`（L624-641）+ 桌面 `desktopRailIds` | 同位置插入（Rail 是 record 表，emoji tab 的图标列退化用预设 iconKey 兜底，label 恒显示） |

`_currentNavId` 高亮映射按 id 前缀 `nav.custom.` 通配反解（不需要逐 tab 分支）。

## §五、收藏 / 历史的条件过滤

沿用现有两页（用户拍板），加可选参数 + 一条提示行，**不新建页面**：

| 项 | 设计 |
|---|---|
| 参数 | 走 **`Get.arguments`** 而非构造参数——两页路由是 `page: () => const FavoritePage()`（const 无参构造），改构造参即破坏 const 且要动路由表；页面 `initState` 解 `Get.arguments`：`{'siteKeys': Set<String>, 'label': String}`，null = 现状全量（构造零改动，最小侵入） |
| 过滤 | 数据层 `entries.where((e) => scopeSiteKeys.contains(e['site']?['key']))`，`site` 缺失/源已删的条目在过滤模式下不显示 |
| 提示条 | 过滤模式下 AppBar 标题下（或列表顶）一条浅色提示行：`已按「小说」过滤 · 12 个源`，右侧「查看全部」一键跳无参全量页（用户偶尔想跨域找，不用退回设置）——跳转必须用 **`Get.offNamed`（替换式）**：GetX 同名路由 `toNamed` 会 push 新页但不更新 arguments（todo9 实锤），参数会读到旧值 |
| 空态 | 过滤模式空态文案换为「该范围内暂无收藏/历史」；小说源在线收藏本就走书架体系（`addOnlineEntry`）、音乐收藏走我的音乐——FavoritePage 过滤为空属**预期行为**，空态文案追加引导「小说收藏在书架查看」仅当**命中源的归一化类别**含小说/漫画（白名单模式没有显式类别，按 `siteCategoryOf` 判命中源得出） |
| 路由 | 现有路由复用，特化入口 `Get.toNamed(Routes.favorite, arguments: {'siteKeys': matchSiteKeys(SiteController.to.sites, cfg), 'label': cfg.label})`；既有全部入口（我的页 / 点播页 / Rail / 自动化）不带参，行为零变化 |
| 历史覆盖面 | history box 同时含影视播放历史与阅读进度（`readerScrollRatio/readerPage` 字段实锤）——小说 tab 的历史过滤天然包含阅读进度，是加分项 |

## §六、管理与编辑 UI（外观页入口）

### 入口（屏①）

外观 tab「底部导航」分组（appearance_tab.dart L483）内、4 个开关行**之后**追加入口行：`自定义标签页 | 右值「2 个」| chevron` → `Routes.customTabs`（新路由）。UiActions id：`nav.custom_tabs`。开关行零改动。

### 管理页 CustomTabsPage（屏②，新页面）

- 顶部一句说明：`每个标签页是独立的点播页，仅在设定的源范围内换源，收藏/历史自动按范围过滤`；
- 配置卡列表：`图标 + 名称 + 条件摘要行（类别：小说 · 12 个源 / 指定 5 个源）+ 启用开关 + 上移/下移/编辑/删除`；条件摘要单点函数生成（勿散拼字符串）；
- 删除：确认弹窗（配置含白名单时成本高，防误删）；
- 底部「+ 添加标签页」按钮，达上限置灰并显示 `2/3`。

### 编辑弹层 showCustomTabSheet（屏③，新 sheet）

自下而上弹层（`app_sheet.dart` 骨架），编辑与新建共用：

1. **名称**：`ClearableTextField`，默认空；单选某类别时 placeholder 给建议名（选「小说」→ placeholder「小说」）；
2. **图标**：横滑预设图标集（12 个内：小说📖/音乐🎵/听书🎧/漫画🖼/短剧🎬/动漫/电视/星/心/收藏夹/播放/文件夹——单点映射表 `iconKey → IconData`）+ emoji 快捷行（📚🎵🎧🖼🎬📺⭐🚀 + 自定义 emoji 输入框）；**默认图标随首个选中类别自动预选**（小说→book、音乐→music_note、漫画→image、短剧→movie、听书→headphones、其余→play）；
3. **过滤条件**：
   - 类别 chips 多选（§2.2 动态生成 + 计数徽标）；
   - 「指定源」行：`不限（按类别） / 已选 5 个` + chevron → 源多选弹层（**复用 site_picker_sheet 的行渲染与搜索**，单选改多选——sheet 内提取行组件共用，不复制样式）；
4. **实时命中预览**（保存前必看）：`当前条件命中 12 个源`，展开显示前 3 个源名 + `等 12 个`；命中 0 → 预览条转警示色，保存禁用；
5. **保存校验**：名称非空（trim）∧ 命中 ≥1 源 ∧ navCount 守门（§四）——任一不满足按钮禁用 + 就地文案说明，不弹 toast 轰炸。

保存即写 Pref + `ShellController.customTabs.refresh()`——底栏 Obx 即时增删项；新增页首次激活才 build（LazyIndexedStack 惰性），无启动耗时回退。

## §七、三端与自动化

- **三端同步**：手机底栏 / TV Rail（`_compactRail` 手机横屏同走它）/ 桌面 Rail 三处渲染同消费 id 列表，自定义项三端一致；挖孔、compactRail 收紧等既有适配自动受益，零额外处理。
- **UiActions**（新增自绘控件同步注册纪律，均为 tap 通道）：
  - `nav.custom_tabs`：外观入口行；
  - `nav.custom.<tabId>`：切到指定特化 tab（`switchTab` 分发）。
- **DebugAutomation**：现有 `action dump` 转储**新增自定义 tab 段**（id / label / 条件摘要 / 命中数 / 各作用域当前源）——不新增独立 action，扩展现有输出即自动化验收主通道；`action tab` 现为纯数字下标（0-5），自定义 tab 让下标空间动态化，**automation 文档同步标注「含自定义项时下标含特化 tab，以 dump 输出为准」**，并加 `action tab --es arg 小说`（label contains 唯一命中才切）低成本增强。
- **单测**（非平凡逻辑留最小检查纪律）：`custom_tab_test.dart`——匹配函数（维度 AND/OR/全空）、`siteCategoryOf` 归一化（字面/三类标签兜底/缺省）、JSON round-trip、navCount 守门边界、收藏历史 siteKeys 过滤。

## §八、实施清单与验收

| # | 任务 | 验收 |
|---|---|---|
| 1 | `CustomTabConfig` 模型 + Pref 读写 + `matchCustomTab`/`siteCategoryOf`/`matchedSites` 单点函数 | 单测绿；空配置 = 行为与现状逐字节一致 |
| 2 | `SiteController` 源作用域（scopedSite/setScopedSite/懒初始化/revalidate 自愈——源删除与过滤器收窄两触发，ShellController 驱动） | 双特化 tab 换源互不影响；点播 tab 当前源不受特化影响；重启恢复记忆；编辑收窄条件后记忆源不再命中时自动回退首个命中源 |
| 3 | `showSitePicker` 加 `filter` 参数（`_filtered()` 链最前） | 特化 tab 换源只见命中源；计数徽标正确；tag/关键词在其内叠加；点播页行为零变化 |
| 4 | `VodPage(scope)`/`VodController(tabId, tag)`/`ScopedVodPage` + LazyIndexedStack 键扩展 | 特化 tab 完整点播能力（分类/筛选/卡片/详情）；两个特化 tab 并存无缓存串台；删 tab 后 `Get.delete` |
| 5 | `DetailArgs.tabId` 透传 + 详情换源分叉 | 特化 tab 进详情换源收敛过滤域、applyCurrent:false 不污染全局；搜索/收藏入口进详情保持全局 |
| 6 | 收藏/历史 `scopeSiteKeys` 参数 + 提示条 + 空态 | 特化 tab 收藏/历史只见范围内条目；「查看全部」跳全量；阅读进度出现在小说 tab 历史中 |
| 7 | ShellController 组装 + 四处渲染 + 守门 + 上移下移 | 底栏/Rail 三端同步增删；navCount>7 拦截；启用开关即时生效 |
| 8 | 外观入口行 + 管理页 + 编辑弹层 | §六全流程可走通；0 命中禁存；emoji/预设图标二态渲染；改名后底栏 label 即时更新 |
| 9 | UiActions 三 id + `tab` label 增强 + automation catalog | `customtabs.dump` 出全量；`tap nav.custom.<id>` 切换 |
| 10 | analyze 0 error + 新单测 + 既有 shell/nav 相关测试回归 | `tools/dev.ps1 verify` 改动面命中集绿 |

真机验收要点（小米，UiActions 驱动）：建「小说」tab → `tap nav.custom.<id>` → `action dump` 核源 → 换源弹层截图核过滤 → 收藏/历史过滤态 → 删 tab 恢复。

## §九、风险与红线

1. **runtimeType 缓存键冲突**（§三）是本设计最大隐性坑——两个特化 tab 同类型必串台，键扩展必须与 ScopedVodPage 同批落地，且改 `lazy_indexed_stack.dart` 前先跑既有测试（它是 ANR 防护件，冻结/短路语义不得破坏）。
2. **`Get.put` tag 实例泄漏**：tab 删除/停用时必须 `Get.delete(tag: 'custom-tab:<id>')`，否则 VodController 的 `ever` worker 与 client 残留（GetX worker 生命周期坑，CLAUDE.md 已有先例）。
3. **不穷举红线**：任何「预设小说 tab/音乐 tab」硬编码都算跑偏——预设只允许出现在**图标默认值/placeholder 建议名**这类可覆盖的锦上添花处，数据模型与匹配函数对类别值零假设。
4. **类别口径双轨**：`siteCategoryOf`（列表可见性）与 `_isMusicSite`/`resolveSourceKind`（播放行为）是两套口径，**禁止互相收编合并**——合并会让「听书 tab」看不到听书源或音乐源播放行为漂移。
5. **桌面冻结条款**：自定义 tab 三端渲染是导航体系一致性（非桌面新功能），desktopRailIds 插项属跟随；不为桌面做任何额外适配工作。
6. **外观页零重排**：入口行是「分组内追加一行」，外观页其余结构/顺序零改动（AGENT-TAB 同款红线）。

## §十、不做与扩展路径

**一期不做**（防蔓延，勿顺手实现）：tab 拖拽排序（上移/下移足够）、嵌套过滤表达式/正则 DSL、搜索页过滤（搜索恒全局）、首页 tab 特化、`kind` 字段预留（挂任意页面的通用 tab——需要时再加字段，数据模型是 JSON 列表天然向前兼容）。

**扩展路径**（数据模型已留口）：过滤条件加「源名关键词」= `CustomTabConfig` 加一个 `List<String>` 维度，匹配函数加一行 AND 分支；挂任意页面 = 加 `target` 字段分叉 `_pages` 工厂。均为加法，不动存量。

## §十一、关联

- 同主题先例：[AGENT-TAB-DESIGN](AGENT-TAB-DESIGN.md)（底栏 id 化 / 开关范式 / 溢出预案 / single source 化）
- 换源弹层：[SITE-PICKER-UPGRADE-DESIGN](SITE-PICKER-UPGRADE-DESIGN.md)（本设计的 filter 参数在其布局体系内叠加）
- 书架（小说特化的另一形态，与本设计互补不合并）：[READER-DESIGN](../reader/READER-DESIGN.md)
- 原型基建：[prototype/tokens.css](prototype/tokens.css) / [prototype/proto.js](prototype/proto.js)
- 原型：[prototype/24-custom-nav-tab.html](prototype/24-custom-nav-tab.html)

## §十二、落地记录（2026-10-03 无人值守实施）

### 实施要点（与设计的差异与落实形态）

- **批次 T0~T10 全部完成**（10 笔提交 `de90f81..T9修复`，每笔可独立编译）；实施按交接单 `CUSTOM-NAV-TAB-IMPLEMENTATION-PROMPT.md`（已删除）执行。
- **作用域 Rx 单点**：SiteController 的 `scopedRx(tabId, {cfg})` 懒建（恢复持久化记忆 → 首个命中源），VodController 的 `_siteRx` getter 按 scope 分叉（null=全局 current 现状）；revalidate 由 ShellController 在「ever(sites) + saveCustomTabs」两时机驱动，配置删除的作用域整档清理（内存 Rx + 持久化 key）。
- **LazyIndexedStack 冻结键**：`runtimeType + key`（子项带 key 时），无 key 走 runtimeType 兜底——存量页面零变化；新增 `test/lazy_indexed_stack_test.dart` 用 identical 探针锁死「冻结短路/切回重建/带 key 不串台」三语义（它是 ANR 防护件，此前无专属测试）。
- **navCountExceeds 守门**：target 不在现有列表（新增场景）时按 enabled 追加计数——单测抓出的真 bug（原实现新增第 3 个 tab 从未被拦截），已在 T9 修复。
- **壳下标**：customTabBaseIndex = 首页开关后 +2（电视后）；shelfTabIndex/_fixedTailIndex 同步叠加 enabledCustomTabs.length；`_currentNavId`/`_railTabTarget` 按 `nav.custom.` 前缀通配，不逐 tab 分支。
- **管理页/编辑弹层**：`lib/pages/settings/custom_tabs_page.dart` 单文件（CustomTabsPage + showCustomTabSheet）；类别 chips 动态生成（siteCategoryOf 全源去重+计数）；图标 emoji 二态（Rail record 装不下 Text，emoji tab 退化预设 iconKey）；指定源多选弹层视觉对齐 site_picker 行要素（SourceIcon+名称+勾选）未提取其私有行组件——多选是新交互，见「裁决」。
- **收藏/历史**：`ScopeArgsMixin`（lib/pages/common/scope_args.dart）单点承载解析/过滤/提示条/空态引导，两页接入各 ~10 行；「查看全部」`Get.offNamed`（R7）。
- **自动化**：dump 新增 customtab 段（id/label/summary/hit/scoped）；`action tab <label>` label contains 唯一命中才切（纯数字仍为下标）；UiActions `nav.custom_tabs`（外观入口）+ `nav.custom.<tabId>`（壳 nav scope，配置变化 ever 重绑，worker 随 dispose 取消）。

### 实锤坑（勿重踩）

1. **get fork 的 `Get.delete` 是同步 `bool`**（非标准 getx 的 `Future<bool>`）——`unawaited(Get.delete())` 编译错，直接调用即可。
2. **AppColors 令牌形态**：`cardBorder` 是 `Border?`、`cardShadow` 是 `List<BoxShadow>?`——decoration 直接赋值，勿再手写 `Border.all`/自构 BoxShadow。
3. **shell_nav_ids_test 的 Pref 残留**：openAgentTab 等用例会把开关写进 Pref，后续 `make()` 读到污染态——新用例必须显式赋全部四开关。
4. **VM 测试无 SiteController**：ShellController.onInit/saveCustomTabs 链路对 `SiteController.to` 需 `Get.isRegistered` 守卫（生产环境 main 全局先注册恒真）。
5. **`BoxDecoration` 参数名是 `boxShadow`** 非 `shadows`（一度写错）。

### 裁决记录（歧义按「最 lazy 且不破坏现状」）

- T0 时暂存区实际是 2 个 docs 文件（设计稿/原型已在 `ad24f7a` 提交），提交交接单+地图登记一行即达成 T0 意图（干净提交、工作区只剩本任务增量）。
- 换源弹层多选 sheet 未提取 site_picker 私有行组件（「复用行渲染」的最小代价解读：视觉要素对齐而非重构其内部）——提取涉及重构 _xItem 方法链，收益不抵风险；后续如多选入口增多再收敛。
- 收藏/历史过滤态下隐藏「清空」按钮（语义歧义防误删范围外条目——设计稿未定义该态清空行为）。
- `R6 外观页零重排`：入口行放 4 开关之后，分组结构/开关顺序零改动 ✓。

### 验收证据

- `flutter analyze --no-pub`：0 error 0 warning（No issues found）。
- 新单测 4 文件 45 用例全绿（custom_tab / custom_tab_scope / lazy_indexed_stack / shell_nav_ids 扩展）。
- 全量 `flutter test --no-pub --exclude-tags=live`：见交付报告（T9 会话输出）。
- 真机验收待做（设备离线）：建「小说」tab → `action dump` 核 customtab 段 → `tap nav.custom.<id>` → 换源弹层过滤截图 → 收藏/历史过滤态 → 删 tab 恢复。

——完——
