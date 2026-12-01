# 控制栏统一与内核无缝切换设计（CONTROL-BAR-UNIFY）

> 状态：已实施 ｜ 最后更新：2026-09-15 ｜ 关联代码：lib/plugin/player_kernel/kernel_view.dart
> 关联文档：docs/plugin/PLUGIN-DESIGN.md（插件）、docs/t4/ACTION-DESIGN.md（UiActions 语义 id）、docs/ROADMAP.md。

## 1. 背景与决策记录

### 1.1 问题

两套内核各有一套手搓控制栏，按钮集合、图标、视觉规格、信息展示互不一致：

| 维度 | Exo（ExoVideoView 手搓） | MPV（自研 MPV 视图） |
|---|---|---|
| 底栏骨架 | FittedBox 单行塞满 | PlayerBar 左右两段（好看的核心） |
| 分辨率 + 实时网速 | 顶栏胶囊 ✅ | ❌ 缺（数据两内核都已在填） |
| 内核徽标 | ✅ | ❌ |
| 时钟 | ❌ | ✅（全屏） |
| 弹幕开关 | 底栏 `Icons.subtitles` | 顶栏 `CustomIcons.dm_on/off` |
| 弹幕列表/设置入口 | 收进三点面板 | 全屏顶栏直出 |
| 锁定钮 | 全屏常驻右上独立悬浮 | 控制层内按钮 |
| 超分辨率 / 画面比例 | ❌ | ✅ |
| 时间/倍速文字 | 11px / `1.0x` | 13px / `1.0X` |
| 进度条规格 | barHeight 4 · thumb 6-8 · FittedBox | barHeight 3.5 · thumb 7 · PlayerBar 缩放 |
| 自动隐藏 | 固定 3s | 3s / 30s（enableLongShowControl） |

另：内核切换现状 = 退出播放页重进（`DetailController.player` 创建后终身持有）。

### 1.2 决策记录（2026-09-08 与用户确认）

| # | 决策点 | 结论 |
|---|---|---|
| D1 | 「无缝切换」标准 | **状态无缝**：进度/倍速/播放状态精确续接，允许切换瞬间一次短暂黑屏重建（几百 ms）。不做帧级交叉过渡 |
| D2 | 切换持久化 | **写回默认内核**：切换成功即写 `Pref.playerKernel`（与设置页同键），下次播放直接用新内核 |
| D3 | 统一路线 | **抽共享控制层**：顶栏/底栏/进度条抽成一套共享 Widget，两内核视图瘦身为「视频 surface + 手势层 + 调用控制层」 |
| D4 | MPV 独有按钮 | **能力位驱动，严格按真实能力显隐**：Exo 不补超分、不补 fit；`KernelCapabilities` 声明能力，控制栏按能力位渲染，不按内核名 hardcode |
| D5 | 布局基座 | **MPV 现行布局为底座，Exo 只做加法**（2026-09-08 用户二次拍板，推翻初版「重新分级」方案）：左/右组顺序、溢出缩放、字号规格全部照抄 MPV；Exo 特有项（常驻锁定）作为补充插入，不动 MPV 骨架 |
| D6 | 切换入口位置 | **底部控制栏文字按钮**（显示当前内核名，如 `MPV`），点击弹底部切换面板；顶栏不放内核徽标——弹幕源存在时顶栏已有 弹幕开关/列表/设置 三钮，再加徽标过挤 |
| D7 | 竖屏布局 | 竖屏视频（isVertical 或可用宽不足）启用**紧凑布局**：底栏右组精选 **5 项**（含解析，2026-09-08 用户拍板提升），其余收进三点；顶栏因信息浮层移出（D8）不再需要收敛。详见 §2.7 |
| D8 | 分辨率·网速显示位置 | **播放器内部信息浮层**：不放顶栏，放**右上角**——紧贴顶栏下缘、右对齐（与锁定钮同侧竖向呼应），白色小字（如 `1920x1080 · 2.5 MB/s`），随控制层显隐；顶栏保持 MPV 原样零侵入 |
| D9 | 顶栏时钟按横竖屏区分 | **仅横屏（全屏）显示时钟，竖屏一律不显示**——竖屏下系统状态栏沉浸式可见、自带系统时间，播放器内再显示一遍是冗余且挤占片名宽度；竖屏顶栏因此省出一格，标题 Expanded 拿到最大可写空间 |
| D10 | 点播/电视场景区分 | 共享控制层加**显式 `scene` 参数**（`PlayerScene.vod / .live`），宿主传入（detail=vod、live=live），**废除「参数为 null 就隐藏」的副作用兜底**：scene 只裁剪**场景专属钮**（循环/选集/画质/解析/弹幕组/三点）；**seek 类控件（进度条/时间/倍速）不按 scene 裁剪**——电视源可能是假电视（m3u8/mp4 点播内容扔进电视列表），这些控件按 `duration > 0` 运行时判定，真电视（duration==0）才回落 LIVE 徽标占位；OSD 浮层/锁定/换台/PiP/内核切换/全屏照常——一套组件，两个场景只是渲染裁剪 |

## 2. 统一布局设计

### 2.1 布局继承表（MPV = 底座，Exo = 补充）

| 元素 | 处理 | 来源 |
|---|---|---|
| 底栏左右两段 + 溢出整体缩放（PlayerBar） | **MPV 原样**（底座） | MPV |
| 左组顺序：播放/暂停 → 时间 → 上一集 → 下一集 | **MPV 原样** | MPV |
| 右组顺序：超分 → 选集 → 画质 → 循环 → 解析 → 画面比例 → 倍速 → 全屏 | **MPV 原样**（超分/比例按能力位、解析按宿主条件显隐） | MPV |
| 顶栏结构：返回 → 标题 → 时钟(仅横屏全屏，D9) → 弹幕开关 → 弹幕列表/设置(全屏) → PiP → 三点 | **MPV 原样，零侵入** | MPV |
| 播放区右上信息浮层：分辨率·网速白色小字（紧贴顶栏下缘右对齐） | **新增** | 本设计（D8） |
| 全屏常驻右上锁定悬浮钮 | **Exo 补充项** | Exo |
| 底栏内核切换按钮（当前内核名文字钮） | **新增** | 本设计（D6） |
| 竖屏紧凑布局（右组精选收敛） | **新增** | 本设计（D7） |
| 时间 13px / 倍速 `1.0X` / 弹幕 dm_on/off 图标 / barHeight 3.5 · thumb 7 | **MPV 规格为准** | MPV |

### 2.2 顶栏（MPV 原样，零侵入）

> **⚠️ 2026-09-08 视觉规格返工裁定（用户拍板，防再翻车）**：本节及 §2.3/§2.5/§2.6/§2.7/§2.8 中一切视觉数值
> （字号/按钮几何/图标/间距/颜色）与 `docs/player/control-bar-mockup.html` 渲染值冲突时，**一律以 mockup 渲染值为准**。
> 返工范围与逐项规格见 `docs/player/CONTROLBAR-VISUAL-REWORK.md`。受影响的正文旧值速查：
> 按钮文字 13px→**12px**、时间胶囊 13px→**12px**（当前白 w500 / 总长 dim）、seek 行两端补 **11px** 时间、
> `.bbtn` 高 36 / min-width 36 / radius 8 / gap 2、图标 **18px（底栏）/19px（顶栏）SVG 线性族**、
> **1.0X 与全屏钮前 +6px 分组间隙**、内核切换钮 = `MPV ⌄`（带下箭头）、进度 thumb **白 11px + #1677ff 4px 光晕**、
> 已播进度主色 #1677ff、底部渐变遮罩（透明→rgba(0,0,0,.62) @38%）。

```
横屏全屏: [← 返回] [标题 ······ Expanded] ··· [21:30] [弹幕开关] [弹幕列表] [弹幕设置] [PiP] [⋯]
横屏内嵌: [← 返回] [标题 ······ Expanded] ··· [弹幕开关] [PiP] [⋯]
竖屏全屏: [← 返回] [标题 ······················· Expanded] [弹幕开关] [弹幕列表] [弹幕设置] [PiP] [⋯]
竖屏内嵌: [← 返回] [标题 ······················· Expanded] [弹幕开关] [PiP] [⋯]
          —— 无时钟（D9，仅竖屏两态）；各钮显隐条件均为 MPV 现行实现原样（kernel_view.dart headerActions）
```

- **完全照抄 MPV 现行结构**，不加任何按钮/胶囊（D8：分辨率·网速移出顶栏进信息浮层）。
- 时钟仅横屏（全屏）显示（D9）；竖屏不渲染该钮，标题 Expanded 优先吃满释放出的宽度。
- 顶栏各钮显隐条件（横竖屏一致）：**弹幕开关/列表/设置** = `danmuWidget != null && sheets != null`（无弹幕源三钮整体不渲染）；其中列表/设置额外要求 `isFullScreen`。**注意：现行 MPV 的列表/设置只看全屏、未随弹幕源门控，统一控制层补上 `danmuWidget != null` 条件——这是对现状的一处有意变更**（用户要求：无弹幕时弹幕相关按钮不出现）；**PiP** = `PlatformUtils.isMobile`（移动端，不区分内嵌/全屏）；**三点** = `sheets != null`。
- 返回键行为维持现状：全屏 = pop 回内嵌，非全屏 = 退出播放页。

### 2.3 分辨率·网速信息浮层（D8）

```
[←] [标题 ···] [时钟(横屏)] [弹幕] [列表] [设置] [PiP] [⋯]
                                  1920x1080 · 2.5 MB/s   ← 紧贴顶栏下缘，右对齐
```

- 位置：播放器内部**右上角**，紧贴顶栏下缘、右对齐（与顶栏 ⋯ 面板及全屏锁定钮同侧，不落在屏幕中部）；与锁定钮错开纵向位置（浮层在顶栏下方 ~4px 起）。
- 形态：纯白色小字（12px，带极轻文字阴影保证亮画面可读），分辨率与网速间 ` · ` 分隔；任一段为空则不渲染该段，全空不渲染。
- 显隐：跟随控制层（showControls）一起出现/消失，不常驻。
- 分辨率沿用 `resolutionTextOf` 原始 `宽x高` 格式（竖屏视频自然显示 `1080x1920`）。

### 2.4 进度条

贴底栏上方（MPV 现状原样），统一规格取 MPV：`barHeight 3.5 / thumbRadius 7 / thumbGlowRadius 25 / 缓冲 primary 0.4 / 片头片尾暗金区段`，拖动走 onDragStart/onDragUpdate 预览 + onSeek 落定。颜色取 `ColorScheme.primary`（注意 material_ui fork 主题，禁止裸 flutter/material）。

### 2.5 底栏（MPV 原序，PlayerBar 两段式）

```
左组: [播放/暂停] [12:34 / 45:00] [上一集] [下一集]
右组: [超分*] [选集] [画质] [循环] [解析**] [画面比例*] [1.0X] [MPV***] [⛶ 全屏]
      *   能力位驱动：capabilities.superResolution / capabilities.videoFit 为 false 直接不渲染（Exo 上消失）
          画面比例沿用 MPV 既有空间条件：isFullScreen || isDesktopPip || maxWidth >= 500
      **  解析按钮 = 条件渲染（非能力位）：宿主 showParserButton（当前结果 type==parse 或解析池非空）
          为 true 且 onParserTap 非空才渲染，口径见 docs/t4/PARSE-MANAGE-DESIGN.md §3.3（已实现，
          MPV 现行位置 = 循环与画面比例之间，本设计原样继承）；形态 = 文字胶囊（ComBtn，12px 白字），
          点击走宿主 onParserTap → parser_sheet（宿主 showModalBottomSheet）
      *** 内核切换按钮（D6）：文字钮显示当前内核名（MPV / Exo / 未来 ijk / vlc），
          点击弹 kernel_switch_sheet 底部面板；桌面恒 MPV → 只显示不可点
```

- 溢出策略沿用 PlayerBar 整体等比缩放（MPV 现状），不引入新的折叠机制。
- 文字规格取 MPV：时间 13px、倍速 `1.0X`、菜单项 13px；按钮 icon 20-24px。
- 选集维持 MPV 的列表图标（不换 Exo 文字胶囊）。

### 2.6 锁定

全屏态右上角常驻独立悬浮钮（Exo 式，Exo 唯一进入底座之外的补充交互），不随控制层显隐消失；锁定时控制层整体失效、手势仅留解锁。

### 2.7 竖屏紧凑布局（D7）

**触发**：`isVertical`（竖屏视频，如短剧）或可用宽 < 500 逻辑像素；内嵌态与全屏态同一规则，由 KernelControlLayer 内部按 LayoutBuilder 判定，宿主无感。

**顶栏**：结构同横屏但**不显示时钟**（D9）——竖屏沉浸式系统状态栏自带时间，播放器内时钟是冗余，去掉后标题 Expanded 拿到最大宽度，片名尽量显示全；其余按钮（弹幕三钮 + PiP + 三点）竖屏宽度足够，不收敛。

**底栏右组精选**（5 项，~235px）：

```
右组: [1.0X] [选集] [解析] [MPV] [⛶ 全屏]
     —— 超分/画质/循环/画面比例 收进 ⋯ 三点面板
```

- **解析提升进右组**（2026-09-08 用户拍板）：解析是「播放失败换线路」的救急按钮，竖屏不藏；代价是底栏触发 PlayerBar 等比缩放（约 0.85-0.9 倍），可接受。解析受 §2.5 条件渲染约束——非 jx 且池空时该钮不渲染，右组自然回落 4 项、不触发缩放。
- 收敛只是显隐裁剪，**按钮形态、顺序、规格与横屏完全一致**（同一组件按宽度裁剪渲染，不是第二套布局）。
- 竖屏全屏手势保持现状：上下滑切集（onSwipeEpisode）、双击三区。
- 溢出兜底仍走 PlayerBar 缩放。

### 2.8 电视场景（D10）

**现状问题**（live_page 只传 `player + title + 换台回调`，其余靠 null 副作用兜底）：时间胶囊显示 `00:00 / 00:00`、倍速/超分钮照常出现、进度条拿 `total=0` 硬渲染——统一控制层改为显式 `scene` 参数驱动。

**触发**：宿主 `buildKernelView(scene: PlayerScene.live)`（live_page 传入）；缺省 `vod`。KernelFactory/内核创建不变（`setDataSource(isLive: true)` 既有链路），scene 只影响控制栏渲染。

**核心原则（2026-09-08 用户补充拍板）**：seek 类控件（进度条/时间/倍速）**不按 scene 裁剪**，按 `duration > 0` 运行时判定——电视源常见「假电视」（网站把 m3u8/mp4 点播内容扔进电视列表），这类内容有真实时长，必须有 seek 条和倍速；只有真电视流（duration==0）才回落 LIVE 徽标占位。

**电视显隐矩阵**（同一条 §2.5 底栏骨架，scene 裁场景专属钮 + duration 判 seek 类）：

| 元素 | 点播 vod | 电视 live | 说明 |
|---|---|---|---|
| 左组 播放/暂停 | ✅ | ✅ | |
| 左组 时间 `12:34 / 45:00` | ✅ | ✅（duration>0）/ ❌→**● LIVE 徽标**（duration==0） | 运行时按 duration 判定，假电视照常显示时间 |
| 左组 上一集/下一集 | ✅ | ✅（换台） | 回调语义随场景：prevChannel/nextChannel |
| 右组 超分 | 能力位 | **能力位** | mpv shader 画面增强与点播/电视无关，能力位照旧 |
| 右组 选集/画质/循环/解析 | 条件渲染 | ❌ | 场景专属：电视无（解析池仅 jx 点播链路） |
| 右组 倍速 `1.0X` | ✅ | **✅** | 假电视需要倍速（VOD 内容扔进电视列表）；真电视拖不动也无害。长按倍速手势同步放开 isLive 禁用 |
| 右组 画面比例 | 能力位 | 能力位 | 与点播同条件（isFullScreen/宽阈值） |
| 右组 内核切换钮（D6） | ✅ | ✅ | 电视换内核同样有意义（延迟/兼容性取舍） |
| 右组 全屏 | ✅ | ✅ | |
| 进度条 | ✅ | ✅（duration>0，**可 seek 假电视**）/ ❌→LIVE 徽标占位（duration==0） | 修掉现状 total=0 硬渲染空条 |
| 顶栏 时钟（D9） | 横屏全屏 | 横屏全屏 | 场景无关 |
| 顶栏 弹幕三钮/三点 | hasDanmaku/sheets | ❌（电视无弹幕无 sheets） | |
| 顶栏 PiP | 移动端 | 移动端 | 电视画中画照常 |
| OSD 信息浮层（D8） | ✅ | ✅ | **电视更有价值**（网速/分辨率）；随控制层显隐 |
| 锁定悬浮钮 | 全屏 | 全屏 | 场景无关 |
| 手势 | 点播全套 | 保留亮度/音量/上下滑切台 | seek 类手势维持 isLive 禁用（假电视走进度条拖动 seek，避免滑动手势误触换台） |

- LIVE 徽标组件：`kernel_live_badge.dart`（widgets/ 第七件），仅在 `scene==live && duration==0` 时渲染（底栏左组时间位 / 进度条区域中央两种形态由 LayoutBuilder 定）；假电视 duration>0 时不出现，该位置由正常时间/进度条接管。
- 电视竖屏：同 D7 规则再裁剪，右组只剩 `MPV · ⛶`。
- scene 是渲染裁剪参数，**不是第二套布局**——按钮形态/顺序/规格与点播完全一致，未来 ijk/vlc 在两个场景下都自动获得一致控制栏。

### 2.9 自动隐藏

统一走基类 `showControlDuration`（3s / 30s 跟随 `enableLongShowControl`），废弃 Exo 视图内固定 3s。

### 2.10 UiActions 语义 id（统一在共享控制层注册）

`player.play_pause / prev / next / repeat / danmu / pip / more / parser / episodes / speed / quality / lock / fullscreen / exit_fullscreen / kernel_switch`。DebugAutomation 远程点击两内核行为完全一致。

## 3. 架构：能力位 + 共享控制层

### 3.1 KernelCapabilities（能力位）

```dart
// lib/plugin/player_kernel/kernel_capabilities.dart
class KernelCapabilities {
  const KernelCapabilities({
    this.superResolution = false,
    this.screenshot = false,
    this.videoFit = false,     // 画面比例菜单
    this.netSpeed = false,     // 本内核能产出实时网速
  });
  final bool superResolution;
  final bool screenshot;
  final bool videoFit;
  final bool netSpeed;
}

// PlayerKernel 基类（替换现有 supportsSuperResolution/supportsScreenshot 两个散 getter）：
KernelCapabilities get capabilities => const KernelCapabilities();
// ExoKernel: KernelCapabilities(netSpeed: true)   // Android TrafficStats 出网速；无超分/截图/fit
// 自研 MPV 控制器: KernelCapabilities(superResolution: true, screenshot: true, videoFit: true, netSpeed: true)
// 未来 IjkKernel/VlcKernel: 各自声明
```

### 3.2 共享控制层组件

```
lib/plugin/player_kernel/widgets/
  ├─ kernel_control_layer.dart   // 组合入口：Stack(顶栏 + 信息浮层 + 锁定悬浮 + 进度条/LIVE徽标 + 底栏)，消费 kernel.showControls + scene（D10）
  ├─ kernel_top_bar.dart         // 返回/标题/时钟(仅横屏全屏，D9)/弹幕按钮组（MPV 原样，零侵入）
  ├─ kernel_info_overlay.dart    // 分辨率·网速信息浮层（右上角白字，D8，电视同样显示）
  ├─ kernel_bottom_bar.dart      // PlayerBar 两段式 + 内核切换文字钮 + 竖屏右组精选 + scene 裁剪（D10）
  ├─ kernel_progress_bar.dart    // 统一规格进度条（headSkip/tailSkip 区段；live 不渲染）
  ├─ kernel_live_badge.dart      // ● LIVE 徽标（D10，电视时间位/进度区形态二选一）
  └─ kernel_switch_sheet.dart    // 内核切换面板（§4）
```

- 数据输入：`PlayerKernel`（统一状态 Rx）+ buildKernelView 既有回调参数（原样透传，宿主层不感知改造）+ **`scene` 场景参数（D10，宿主显式传入，缺省 vod）**。
- **解析按钮参数收敛（对齐 PARSE-MANAGE-DESIGN §3.3 已实现的三级透传链）**：
  `showParserButton` / `onParserTap`（连同既有 `sheets` 回调组）纳入共享控制层统一参数面——
  统一后三级透传链（kernel_view → 各内核视图 → 控制栏）降为一级，后续加参只改一处；
  迁移时 `player.parser` 的 UiActions 注册随按钮进共享层，四个 scope 的重复注册即废止。
- `buildKernelView` 参数集不变；ExoVideoView / MPV 视图内部删除各自控制栏实现，只保留：视频 surface（Exo 的 VideoPlayer / mpv texture）、手势层（双击三区、竖屏滑动切集、音量亮度手势）、调用 `KernelControlLayer`。
- MPV `view.dart`（1951 行）改造时保留手势/动画/弹幕联动，控制栏部分换成共享组件；`BottomControlType` 配置数组逻辑迁移进 kernel_bottom_bar 的右组分级配置。

## 4. KernelSwitcher：无缝切换

### 4.1 入口

底栏内核切换按钮（当前内核名文字钮，右组「倍速」与「全屏」之间，见 §2.5）点击 → `kernel_switch_sheet` 底部面板：

```
播放内核
  ○ ExoPlayer     轻量 · 硬解兼容性好
  ● MPV           解码全 · 当前            ← 当前项勾选
  （未来 ijk / vlc 追加条目）
  （目标内核不可用 → 灰置 + 原因副标题，如「未安装 MPV 插件」）
```

### 4.2 切换流程（DetailController.switchKernel）

```
switchKernel(target)
 1. 守卫: target == 当前内核 → no-op
          桌面端 target != MPV → toast 拒绝（桌面恒 MPV）
          Android target == MPV → KernelPluginManager.ensureMpvLoaded()，失败 toast 原因
 2. 快照: position / playbackSpeed / isPlaying / （UI 态 isFullScreen/锁定/弹幕开关在基类，
          新内核实例不继承 → 需逐项拷贝）
 3. 旧内核: pause() + releasePlayCount()（单例不销毁，只停播放，回退时可直接复活）
 4. 持久化: GStorage.setting.put(SettingBoxKey.playerKernel, target)   // D2
          （注意 Pref.playerKernel 是 getter-only 且桌面端强制返回 'mpv'，无 setter；
            写入走 GStorage.setting box，读回经 Pref.playerKernel 与设置页/KernelFactory 同源）
 5. 创建: KernelFactory.create() → 新内核实例
 6. 续播: setDataSource(同一 DataSource, seekTo: 快照 position,
          speed: 快照 playbackSpeed, autoplay: 快照 isPlaying)
 7. 视图: detail_page 播放区改 Obx(()=>buildKernelView(rxKernel.value, ...))，
          rxKernel 为 Rx<PlayerKernel>；弹幕层重挂新内核 danmakuController
 8. 失败回退: 步骤 5/6 任一失败 → toast 原因 + 复活旧内核 setDataSource 原位续播
```

### 4.3 边界与简化

- **全屏态切换**：Exo 全屏是独立路由页（`_ExoFullscreenPage` 持有旧 kernel 引用），路由内容不响应内核替换。简化方案：全屏中点击切换 → 先自动退出全屏再切换（v1），全屏中热切换留待后续。
- **电视页**：live_page 共用 KernelFactory 与 buildKernelView，控制层同构自动受益；切换入口电视页同样可用（setDataSource 的 isLive 分支照走），**切换后 scene 保持 live 不变**（scene 由宿主持有，与内核实例解耦）。
- **弹幕**：canvas_danmaku 控制器重挂；弹幕时间轴 seekTo 天然对齐新内核。
- **切集竞速**：切换流程与换集 resolving 互斥（DetailController 已有 resolving 门闩，复用）。

## 5. 分辨率 + 实时网速

- **分辨率**：`resolutionLabel`（基类 RxString，`player_kernel.dart:144`）两内核均已在填（exo_kernel / MPV 控制器），统一进**播放区右上信息浮层**显示（D8，不放顶栏），`resolutionTextOf`（`player_kernel.dart:736`）保持原始 `宽x高` 格式，未知隐藏。
- **网速现状**：`NetSpeedMonitor` 仅 Android（TrafficStats 按 uid 差分），桌面恒空。
- **桌面补齐**：MPV 内核新增 1s 轮询，读 media_kit/mpv 的 `cache-speed` 属性（纯 Dart，不加原生通道），产出并入 `NetSpeedMonitor.speed` 统一出口；读取失败保持空串静默。Exo（仅 Android）继续走 TrafficStats。

## 6. 未来内核接入清单（ijk / vlc）

> 2026-09-23：**IJK 内核已按本清单接入**（exo/mpv/ijk 三内核，桥接式插件——架构见 `docs/player/BRIDGE-KERNEL-DESIGN.md`；vlc 未做）：

1. 实现 `PlayerKernel` 子类：setDataSource/play/pause/seek/… + `capabilities` 能力位。✅ IjkKernel（能力位缺省全关）
2. `KernelFactory.create()` 注册分支 + 可用性检查（插件存在性沿用 KernelPluginManager 模式）。✅ KernelBridgeManager.ijkAvailability（桥接插件不走 KernelPluginManager，见桥接设计 §3）
3. `kernel_switch_sheet` 追加条目。✅
4. 控制栏零改动——能力位决定哪些按钮出现，按钮规格/布局/语义 id 天然一致。✅ uiScope=ijk/ijk_fs

## 7. 实施拆步

| 阶段 | 内容 | 验证 |
|---|---|---|
| P1 | KernelCapabilities + widgets/ 共享控制层七件套（§3.2 清单，含 kernel_live_badge）；先接 ExoVideoView | analyze + test + dev.ps1 reload 截图比对布局稿 |
| P2 | 自研 MPV 视图换共享控制层（MPV view.dart 控制栏段迁移）；两内核布局/规格逐项对齐 §2 清单；scene 接入 live_page（修掉 00:00/00:00 与 total=0 空进度条 → duration>0 判定，倍速钮电视保留）；live 页回归（真电视 + 假电视两种源各验一遍） | analyze + test + 真机（结构性改动 run-stop 全量，勿信热重载） |
| P3 | DetailController.switchKernel + rxKernel Obx 化 + kernel_switch_sheet + Pref 写回 + 失败回退链；切换快照逻辑补单测 | flutter test + 真机两内核互切（进度/倍速/播放状态续接） |
| P4 | 桌面网速（mpv cache-speed 轮询）+ UiActions kernel_switch 联调 + DebugAutomation 动作补齐 | 桌面 selftest + 全量 54 用例回归 |

## 8. 风险与已知坑

- **material_ui fork 主题**：共享组件统一 import material_ui；撞过 episode_panel/site_picker 两套色系静默回落（#6750A4），新组件禁裸 flutter/material ThemeData。
- **自研 MPV view.dart 大文件**：控制栏迁移分段提交，保持每步 analyze 零 error；`BottomControlType` 逻辑迁移后再删旧代码。
- **内嵌/全屏双实例**：Exo 全屏是独立路由的两份视图实例，凡「进屏快照」类状态一律 getter/Obx 实时取值（repeatIcon 既有模式），禁止静态值。
- **切换竞速**：switchKernel 与换集/换源 resolving 互斥；切换中途用户点选集 → 队列化，禁止并发 setDataSource。
- **debug 包数据隔离**：切换写回的 Pref 在 debug/release 各自独立，验收以同包名对比。

## 9. 实施与验证记录（2026-09-08）

### 9.1 交付范围（P1-P4 全部落地，提交 5a117aa / c28a7fa / 9e6b359 / a4cf369 / 7674faf）

- **P1**：KernelCapabilities 能力位（superResolution/screenshot/videoFit/netSpeed）替换基类两个散 getter；`lib/plugin/player_kernel/widgets/` 七件套（control_layer/top_bar/info_overlay/progress_bar/bottom_bar/live_badge/switch_sheet）；ExoVideoView 瘦身为 surface+手势+共享层；detail_page 弹幕门控接线（无弹幕数据 danmuWidget 传 null，顶栏弹幕三钮整体不渲染）。
- **P2**：自研 MPV 视图控制栏段（buildBottomControl/BottomControl/MpvDefaultHeader/_VideoTime/AppBarAni 动画链/旧锁定钮）迁移至共享层，视图保留手势/弹幕联动/迷你进度条/截图钮；live 页接入 `scene: PlayerScene.live`；seek 类控件（进度条/时间/倍速）按 `duration > 0` 运行时判定；超分状态上收基类（superResolutionType/setShader）。
- **P3**：`services/kernel_switcher.dart` 共享切换流程（守卫→停旧→写回 Pref.playerKernel→create→resume 快照续播→失败回滚+复活续播）；DetailController.player 代理 rxKernel（切换后播放区 Obx 重建）；LiveController.switchKernel（scene 保持 live）；kernel_switch_sheet 面板接线（D6）。
- **P4**：NetSpeedMonitor 桌面分支（1s 轮询 mpv cache-speed 并入统一出口）；UiActions 语义 id 收敛进 KernelControlLayer（§2.10 全清单，owner=exo/exo_fs/mpv/mpv_fs，四份重复 bindScope 废止）；补 KernelSwitcher 单测（4）+ LIVE 徽标/seek 类分支 widget 测试（5）。

### 9.2 真机/模拟器验证结论（DebugAutomation 语义驱动 + 截图比对 docs/player/control-bar-mockup.html）

| 比对态 | 结果 |
|---|---|
| 点播竖屏内嵌（D7） | ✅ 右组 5 项 1.0X·选集·解析·内核名·全屏；PlayerBar 等比缩放；时间 13px 单行 |
| 点播竖屏全屏（D9） | ✅ 顶栏全钮（弹幕组+PiP+三点）、无时钟、无锁定钮 |
| 点播横屏全屏（D9/§2.6） | ✅ 时钟显示、锁定钮右上常驻、底栏两段式完整（能力位驱动显隐） |
| 有弹幕源 | ✅ 顶栏弹幕三钮显示（全屏五钮形态）、无弹幕源三钮整体不渲染（双向截图） |
| 电视·假电视（D10） | ✅ 央视频回放段（duration>0）：进度条/时间/倍速照常，场景专属钮（选集/画质/循环/解析/弹幕组/三点）全裁 |
| 电视·真电视（D10） | ✅ 分支逻辑由 widget 测试覆盖（5 用例：live+duration==0 → 时间位/进度区 LIVE 徽标；实机因无稳定可达的真电视源未截图） |
| 内核切换面板（D6） | ✅ 当前项勾选跟随持久化、MPV 未装时灰置+原因（未装/停用文案） |
| 内核互切（D1/D2） | ✅ 真机 Exo→MPV→Exo 往返：进度 00:42 秒级续接、播放态保持、底栏内核名跟随、Pref 写回；切换瞬间一次黑屏重建（D1 预期内） |

- **质量门**：`flutter analyze --no-pub` 0 error；`flutter test --no-pub` 190 用例全绿（181+4 切换流程+5 徽标分支）。
- **实施中发现并修复**：Obx 内 `&&` 短路致 vod 场景首建零 Rx 依赖（GetX improper use 红屏）；MPV 视图 videoController 空断言（切换瞬间新实例 mount 早于 setDataSource）；锁定钮 isFullScreen 条件回归。
- **已知边界**：parse/嗅探型当前集不支持热切换内核（重播需完整解析编排，toast 明示）；桌面（恒 MPV）切 Exo 由守卫拒绝并 toast。
