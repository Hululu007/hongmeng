# AI 助手底栏 Tab 化设计（AGENT-TAB-DESIGN）

> 状态：已实施（真机验收：荣耀底栏/横屏 Rail/工具对话通过；360dp 窄屏挤压态目测待人工） ｜ 最后更新：2026-09-26 ｜ 关联代码：lib/pages/shell/shell_page.dart、lib/pages/agent/agent_pane.dart、lib/pages/settings/tabs/appearance_tab.dart
> 原型：[prototype/22-agent-tab.html](prototype/22-agent-tab.html)（底栏两态 + AI tab 对话界面 + 外观开关分组）

一句话：**把 AI 助手（NextChat 对话 + AgentRuntime 遥控）从独立路由页升级为底部导航栏常驻 tab**——点底栏即达对话，设置-外观的「底部导航」分组可开关；这是 aichat 聊天遥控（[AICHAT-REMOTE-DESIGN](../agent/AICHAT-REMOTE-DESIGN.md)）的高频入口形态化。

## §〇、原型的使用口径（实施 agent 必读，防照抄）

**原型 22 只表达「信息架构 + 交互关系」，不是视觉/像素规格，禁止照抄原型样式**。实施的第一步是读壳子现有代码，全部改动以现有结构与样式体系为准：

| 原型画的内容 | 实施的真实口径 |
|---|---|
| 屏③「设置-外观」整页卡片布局 | **不存在任何新建/重排**——外观页（`appearance_tab.dart`）的分组结构、控件顺序、界面模式/横竖屏切换（`form.*` 机制）**全部零改动**；唯一动作 = 在**现有**「底部导航」分组（`_groupHeader(context, '底部导航')`）内，按 `showShelfTab`/`showSearchTab` 现有开关行的**同款组件与样式**（SwitchListTile + dense）追加一行。原型里卡片式设置行、分组徽标、开关样式均为示意，勿搬 |
| 屏①② 的对话气泡 / 输入框 / 会话列表 | 这些是 **WebView 里的 NextChat 插件内容示意**（Android 上真机长什么样由插件决定）——壳子不实现其中任何一个元素，实施产物只有「一个装 WebView 的 Pane」 |
| 底栏/Rail 项的间距、圆角、配色 | 壳子现有 `NavigationBar`/`NavigationRail`/`_buildTvRail` 组件自动继承主题，**不写任何新样式**；唯一视觉决策 = 图标（`Icons.auto_awesome_outlined/auto_awesome`）+ `_navIcon` dy 真机实测 |
| 横竖屏切换的呈现 | 壳子既有「界面模式」（`form.auto/portrait/landscape` + `resolveUiForm()`）零改动——本设计不触碰方向机制 |

**判据**：实施 diff 里若出现「新建设置页/设置卡片样式/聊天 UI 元素/原型同款 CSS 风格」，即为跑偏。视觉验收看的是「与壳子现有页面风格无差异」，不是「与原型无差异」。

## §一、目标与现状

**目标**：手机竖屏底栏新增「AI」项；外观-底部导航分组提供开关（默认**开**）；切 tab 对话状态保持（WebView 不销毁不重载）；自动化通道 id 化适配。

**现状盘点**（2026-09-25 代码核实）：

| 组件 | 现状 |
|---|---|
| 底栏 | `shell_page.dart` `_bottomNavIds()` 已全面 **id 化**（`nav.home/vod/live/shelf/search/profile`），序号分发作废——插入新 tab 的导航兼容成本低 |
| 可关 tab 先例 | 首页/书架/搜索三开关：`Pref.showXxxTab` + `ShellController` 的 Rx（`showHomeTab.obs` 等，改动即时刷新底栏）+ 外观「底部导航」分组 SwitchListTile |
| 内容容器 | 手机与宽屏共用 `IndexedStack(index, _pages)`——children 全量保活 |
| AgentPage | 路由页（`Routes.agent`）：Scaffold + AppBar（打断按钮）+ InAppWebView；引用面 = plugins_page 2 处、settings/agent_tab 2 处、debug_automation `agent_open` |
| 插件依赖 | `AgentUiManager.isAvailable()`（APK 直装/固化 files 两态）已有判定；网关未装回兜底页 |

## §二、信息架构

**核心原则（用户拍板 2026-09-25）：tab 内容区 = AI 助手插件页（NextChat WebView）原样嵌入**——会话切换、历史记录、面具/发现等全部是插件自带能力，**壳子零自绘聊天 UI**；壳子只贡献底栏/Rail 导航项与内容区容器。设计稿里的对话气泡仅为原型示意 WebView 内的插件内容，非壳子组件。

**插入位置**：`nav.profile` 之前（`nav.search` 之后）——语义分组「内容（首页/点播/电视/书架）→ 工具（搜索/AI）→ 个人（我的）」，且不破坏「我的恒末位」心智与 `profileTabIndex = navCount-1` 恒等式。

```
竖屏底栏（全开 7 项）：首页 · 点播 · 电视 · 书架 · 搜索 · ✦AI · 我的
手机横屏 Rail：首页 · 点播 · 电视 · 书架 · 搜索 · ✦AI · 收藏 · 历史 · 设置 · 我的
（横屏适配为用户拍板必做；NextChat 自带宽屏两栏响应式布局，WebView 自适应零壳子工作）
```

**范围矩阵**：

| 形态 | AI 入口 | 说明 |
|---|---|---|
| 手机竖屏底栏 | **做（主体）** | 用户主诉求场景 |
| **手机横屏（Rail 形态）** | **做（用户拍板必做）** | `_desktopRailIds()` 追加 `nav.agent`；内容区 NextChat 自动切宽屏两栏布局（插件自带响应式） |
| TV 形态（`_buildTvRail`） | 一期不做 | 遥控器打字体验差；TV 的 AI 交互等语音遥控（VOICE-REMOTE）接上后随形态另议 |
| 桌面（Windows） | 不做 | 桌面冻结条款（只修不新增）；桌面保留既有外部浏览器入口；Rail id 列表按 `PlatformUtils.isAndroid` 分叉（裁剪桌面非兼容层） |

## §三、设置-外观开关

外观页「底部导航」分组（现有首页/搜索/书架三开关之后）追加：

- **「底部导航常驻 AI 助手」**（`Pref.showAgentTab`，**默认开**）——副文案：「对话式遥控：换源 / 搜索 / 播放控制」。
- 默认开的意义：本 tab 就是功能主入口；改默认仅影响全新安装（Hive 已存值优先，同 `customColor` 先例）。
- 未装 plugin_agent 时**开关不隐藏**：tab 照常渲染、内容区出兜底引导（§四.4）——保发现性，与网关兜底页语义一致。

## §四、结构改造（实施要点）

### 4.1 AgentPane 抽取：tab 宿主与路由退役

- 现有 AgentPage 的 WebView 宿主逻辑抽为 **`AgentPane`**（`lib/pages/agent/agent_pane.dart`）：InAppWebView + agent_send/interrupt 的 `activeWebView` 静态槽迁入。
- **AgentPage 路由页退役**：`Routes.agent` 保留但不再是页面路由——三处引用与 `agent_open` 统一改走新帮手 `ShellController.openAgentTab()`：`showAgentTab=false` 时**自动开启（写 Pref）+ 切换 + toast「已为你开启 AI 助手」**（处处可达，且用户可再去设置关）。防止「tab + 路由」双 WebView 实例（内存 ×2 + activeWebView 单槽互踩）。
- 宿主 AppBar（打断按钮）随路由退役删除：对话进行中的停止由 **NextChat 自带停止按钮**承担；`agent_interrupt` 自动化通道保留（AgentRuntime.current 单槽不变）。

### 4.2 WebView 懒建（IndexedStack 全量 build 的对策）

IndexedStack 会 build 全部 children——AgentPane **不能**在首帧就初始化 WebView（拖慢启动 + 未配插件时空耗）。做法：

- AgentPane 内持 `bool _everActivated`，Obx 监听 `ShellController.index == agentTabIndex` 首次命中时置 true 并建 InAppWebView；未激活前渲染轻量占位（图标 + 「AI 助手」字样）。
- 激活后**常驻不销毁**：切走 tab（IndexedStack offstage）对话状态、滚动位置、NextChat 会话全部保持——这是「每次去对话才方便」的体验根基。
- 网关未启动/插件未装：AgentPane 内部判定（`LocalGateway.instance.port == null` / `AgentUiManager.isAvailable()`）渲染兜底引导卡（Flutter 版 fallbackPage 文案 + 「去插件中心」按钮 `nav plugins`）。

### 4.3 横屏适配（用户拍板必做）

- **Rail 入口**：`_desktopRailIds()` 追加 `if (showAgentTab && PlatformUtils.isAndroid) 'nav.agent'`——手机横屏（`isWideLayoutOf` 命中横屏界面模式）Rail 出现 AI 项；桌面 Windows 被同一分叉裁掉（冻结条款，裁剪非兼容层）；`_currentNavId()`/高亮映射同步补 `nav.agent` 分支。
- **内容区**：IndexedStack 横竖屏**共用同一 AgentPane**（不再按宽屏排除）——WebView 自适应容器尺寸，NextChat 插件自带响应式布局（窄屏单栏 ⇄ 宽屏两栏会话列表+聊天区），**壳子零适配工作**。§四.2 的懒建语义不变（首次切到才建，横竖屏切换不销毁——`_everActivated` 挂实例上，IndexedStack 在横竖屏分叉间共享实例的前提是两分支引用同一 widget 树；实施时以 widget identity 保持为准，若重建则重走懒建，对话历史在 NextChat localStorage 不丢）。
- **挖孔/视口**：手机横屏 NavigationRail 形态不受 TV 挖孔分支影响（`_buildTvRail` 仅 TV 形态走）；WebView 在内容区 SafeArea 内正常铺满（横屏视口高 ~390dp，NextChat 自身可滚动）。

### 4.4 导航 id 与自动化适配

- UiActions `nav` scope 注册 **`nav.agent`**（`nav` 域新 id，先 grep 全仓查重——`nav.*` 现有 9 个无冲突）。
- `_bottomNavIds()` 在 `showSearchTab` 之后插 `if (_shell.showAgentTab.value) 'nav.agent'`；`_currentNavId()`/`agentTabIndex = searchTabIndex + 1`（带开关守卫）同步。
- **`tab <序号>` 序号表漂移提示**：DebugAutomation 的 `action tab` 按动态下标解析（profileTabIndex 等已恒等式化，无需改码），但**自动化脚本里的硬序号会漂移**（agent 开启时「我的」从 5 → 6）——`automation_catalog` 与 CLAUDE.md 的自动化速查表须补注「优先用 `tap nav.agent`（id 化）替代裸序号」。
- `agent_open` / `settings.ai.open` / plugins_page 两处入口 → `openAgentTab()`。

### 4.5 图标

`Icons.auto_awesome_outlined` / `auto_awesome`（选中态），线性风格与全栏一致；`_navIcon` 的 dy 视觉补偿按既有流程实测（auto_awesome 字形 ink 居中偏上，预计 dy ≈ +0.5，以真机截图像素测量为准—— home/live_tv 先例）。

## §五、底栏溢出工程点（必须处理）

M3 NavigationBar 每项最小 ~80dp：**全开 7 项在 360dp 窄屏必挤**（560dp 需求 > 360dp 视口），label 裁切/不可点。对策（两层）：

1. **开关副文案提示**：开启第 4 个可选 tab 时 toast 一次「底栏项较多，可在下方关闭不常用项」（每会话一次，不烦人）；
2. **文档明示推荐组合**：AI 常用用户建议关首页或搜索（搜索入口本就在点播区右上角，默认关即此逻辑）；不做「自动挤掉别的 tab」的魔法（反直觉，违背显式开关心智）。

验收时用最小目标屏（360dp，如 Redmi 的小屏档）截图核验 7 项态的 label 是否可读；若不可读，兜底方案 = 开启 agent 时底栏 label 自动隐藏（icon-only，`NavigationDestination` 的 label 仍供无障碍）——实施时按真机实测决定是否启用，文档先记录预案。

## §六、交互细节（原型 22 对应）

- **tab 内容 = 插件页原样**：内容区 100% 交给 NextChat WebView——会话切换/历史/面具/发现/新建会话全部是插件自带能力（Agent UI 1.1.0 = NextChat v2.15.8），**壳子零自绘聊天组件**；宿主 AppBar 不存在，NextChat 自带头部与壳子内容区无缝衔接（无宿主顶栏叠加）。
- **对话进行中切走 tab**：IndexedStack offstage 不中断 SSE 流——回复继续生成，切回即见全文（`clientGone` 只由 WebView 销毁触发，offstage 不触发）。
- **横屏**：Rail 高亮 `nav.agent` + NextChat 自动两栏宽屏布局（原型屏②）；竖⇄横切换 WebView 不重载（同实例自适应）。
- **深色主题**：底栏玻璃条（`AppBackground.glassBar`）自动适配；WebView 夜色由 NextChat 自身暗色 + 既有透明背景配置承担。
- **不做**（防误解，原稿的「快捷指令 chips」仅为远期增强构想，一期明确不实现）：壳子侧不画任何对话气泡/输入框/会话列表——那是插件的事。

## §七、实施清单与验收

| # | 任务 | 验收 |
|---|---|---|
| 1 | `Pref.showAgentTab`（默认 true）+ 外观**现有**「底部导航」分组内追加开关行（同款 SwitchListTile） | 开关即时增减底栏项；「我的」恒末位；重启保持；**外观页既有分组/控件/顺序零改动**（仅多一行，diff 可查） |
| 2 | `AgentPane` 抽取 + 懒建 + IndexedStack 接入 | 首次切到 AI tab 才初始化 WebView（启动耗时无回退）；切 tab 对话保持；返回键不销毁 |
| 3 | `nav.agent` 注册 + `_bottomNavIds`/`_currentNavId`/`agentTabIndex` | `tap nav.agent` 切换；`tab` 序号表更新注释 |
| 4 | 三处入口改 `openAgentTab()`；AgentPage 路由退役 | 关开关后点「我的→AI」自动开启并切换 + toast |
| 5 | 兜底引导（未装插件/网关未启） | 未装 Agent UI 时 tab 内容为引导卡，按钮跳插件中心 |
| 6 | 360dp 窄屏 7 项态截图核验 | label 可读；不可读则启用 icon-only 预案 |
| 7 | 自动化回归：`agent_open/agent_send/agent_interrupt` + `tab` 序号 | DebugAutomation 全链通过；catalog 测试绿 |
| 8 | 横屏适配：Rail `nav.agent` 入口 + 高亮 + NextChat 两栏自适应 | 手机横屏切 AI tab 正常对话；竖⇄横切换 WebView 不重载（同实例）；桌面 Rail 无此项 |

单测：`shell_nav_ids_test`（id 列表随三开关 + isWideLayout 的组合枚举快照——含 agent 四态组合）、外观开关的 Pref 读写。

## §八、风险与红线

1. **WebView 内存**：IndexedStack 常驻 + InAppWebView 是 app 内最重组件——懒建 + 单实例（路由退役）是硬红线，禁止「tab + 路由」双挂载。
2. **`tab` 序号漂移**：对外自动化文档/速查表必须同步更新（CLAUDE.md 自动化速查 + automation_catalog）。
3. **`_currentNavId` 判定漏分支**：高亮映射错会「选中态停旧 tab」——照 `showShelfTab` 的判定模式逐项补，配 id 枚举单测。
4. **桌面冻结**：桌面 Rail 不加项（`PlatformUtils.isAndroid` 分叉裁剪——裁掉桌面新功能是冻结本意，非救 Android 的兼容层）；桌面外部浏览器入口保留。
5. **悬浮层纪律**：AgentPane 属 IndexedStack 内容区（非 builder 层），无悬浮件几何问题；但 WebView 之上的 Dialog（确认类）一律用 builder 自己的 context（播放器 modal 红屏先例）。

## §九、关联

- 功能底座：[AICHAT-REMOTE-DESIGN](../agent/AICHAT-REMOTE-DESIGN.md)（/agent-llm 与工具面）、[AGENT-DESIGN](../agent/AGENT-DESIGN.md)（/agent-ui 托管与 injectCompat）
- 壳导航：[TV-FOCUS-NAV-DESIGN](TV-FOCUS-NAV-DESIGN.md)（Rail/id 化导航）、[UI-REDESIGN](UI-REDESIGN.md)（放映手册令牌）
- 原型：[prototype/22-agent-tab.html](prototype/22-agent-tab.html)

——完——

---

## §十、落地记录（2026-09-26 实施完成）

- **实施内容**：`Pref.showAgentTab`（默认开）；`ShellController` 增 `showAgentTab` Rx / `agentTabIndex`（_fixedTailIndex 统一算书架/搜索/AI 尾段）/ **`bottomNavIds`·`desktopRailIds` single source 化**（底栏/Rail/单测同消费）/ `openAgentTab()` 咽喉（关闭态自动开启 + toast 容错——自动化通道可能早于 SmartDialog 初始化）；`AgentPane`（懒建 ever+initState 双闸 / 插件未装兜底卡 / activeWebView 槽迁入）；AgentPage 路由退役（Routes.agent 删除，设置-AI 分组/插件卡/agent_open 三处入口改 openAgentTab）；底栏 destinations、`_tvRailItems`（手机横屏走 TV 式 Rail——`_compactRail=isMobile&&isWide`，与桌面 NavigationRail 分叉）、桌面 desktopRailIds 三处渲染按 `showAgentTab`/`isAndroid` 分叉；外观页「底部导航」分组追加开关行（`nav.agent_tab` id + `_setAgentTab` 三件套，同款 SwitchListTile）。
- **真机验收（荣耀 AMG-AN00，v0.5.11+ 底座）**：竖屏底栏 7 项（首页·点播·电视·书架·搜索·AI·我的）渲染正确、AI tab 选中态正常；WebView 懒建加载 NextChat、历史会话保留（localStorage）；`tap nav.agent` 自动化通过；横屏 Rail AI 项 + 高亮 + NextChat 自带两栏自适应布局，竖⇄横切换正常；AI 对话工具调用（list_sites → 央视源表格）端到端工作。
- **实锤两则**：①手机横屏 Rail 实际渲染的是 **`_buildTvRail`（TV 式两行 Rail，`_compactRail=isMobile&&isWide`）**，横屏适配加项必须改 `_tvRailItems()`（桌面 NavigationRail 的 desktopRailIds 分叉单独存在）——首版只改 NavigationRail 漏了它，真机截图当场暴露；②横竖屏 forceAppUpdate 重建 AgentPane 后 `_everActivated` 重置而 index 已停在 AI tab，ever 不再触发 → 恒占位——**initState 必须同步判当前 index**（worker 只管后续变化）。
- **遗留**：360dp 窄屏 7 项 label 可读性目测待小屏真机；设置-外观开关的真机目测（`nav.agent_tab` id 随外观页挂载，未开页时 tap 提示未找到属预期）。
