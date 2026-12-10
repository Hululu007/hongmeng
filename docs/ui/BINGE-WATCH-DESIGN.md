# 刷剧模式（Binge Watch）设计稿 — 对标红果短剧的竖屏连续观看形态

> 状态：已实施（三内核真机验收过） ｜ 最后更新：2026-10-18 ｜ 关联代码：lib/pages/detail/binge_mode.dart・lib/plugin/player_kernel/widgets/binge_chrome_layer.dart・lib/plugin/player_kernel/widgets/delayed_show.dart ｜ 原型：[prototype/27-binge-watch.html](prototype/27-binge-watch.html)
> 输入：用户提供红果短剧播放页 5 张实截（沉浸播放 / 设置面板 / 选集面板 ×2 / 简介页）+ 公开资料对标
> 关联基线：[UI-REDESIGN.md](UI-REDESIGN.md)（放映手册令牌）・[UI-COMPACT-REDESIGN.md](UI-COMPACT-REDESIGN.md)（Ds 密度档）・[../player/CONTROL-BAR-UNIFY-DESIGN.md](../player/CONTROL-BAR-UNIFY-DESIGN.md)（控制层统一）・[TV-FOCUS-NAV-DESIGN.md](TV-FOCUS-NAV-DESIGN.md)（形态边界）
> **P0 已按 §九 分批实施（T0–T6）并在 Redmi K60 Ultra 短剧源上完成真机验收**（入口/沉浸/chrome 布局/切集/面板/三退出路径/长按 OSD/暂停态/进出五次状态保持/标准全屏未受影响）；后续按用户真机反馈迭代了控制栏常显、面板可拖动、横屏剧竖屏锁死 + 全屏观看分流、系统状态栏常显等形态。三内核（Exo/IJK/MPV）与 TV 形态的完整矩阵验收仍以各自设备为准。
> 实施口径差异与默认裁决记录见 ~~BINGE-WATCH-IMPLEMENTATION-PROMPT.md~~（已删除）§十一。

---

## 〇、一句话结论

在现有详情页之上，加一个**竖屏沉浸播放形态**「刷剧模式」：**同一内核实例、同一全屏路由、同一套源/解析/弹幕/字幕/连播能力，只换一套为连续刷短剧优化的 chrome**（顶栏集数 + 右侧动作列 + 底部片名/进度/选集胶囊 + 中区上滑切集）。

- 默认**不改任何现有形态**：不进刷剧模式，详情页/标准全屏/电视/阅读逐帧不变；
- **复用 `KernelFullscreenPage`**，只换 chrome 渲染层（不新增播放器、不新增路由、不新增手势）；
- 入口一处可进（详情页操作行一颗胶囊），退出处处同源（返回 / 面板 / 边界自动），**退出播放不中断**（回详情页内嵌继续播）；
- **不学红果的商业位与假数据**：不做点赞/评论/热度，不搬橙色主题；视觉仍归「放映手册」+ 播放器既有黑色 chrome。

---

## 一、对标拆解：红果刷剧页到底在做什么

### 1.1 用户给的 5 张图逐区拆解

| # | 区域 | 红果的做法 | DsPlayer 现状 | 本设计处置 |
|---|---|---|---|---|
| 1 | 顶栏 | 返回 ‹ + 「第52集」+ 倍速 2.0x + ⋮，透明浮在画面上，无 AppBar | 标准全屏层有顶栏（返回/标题/时钟/弹幕三钮/PiP/三点） | **改造**：刷剧皮肤顶栏只留「返回 / 集数 / 倍速 / ⋮」 |
| 2 | 画面 | 9:16 竖屏满宽，上下黑底，字幕贴画面底 | 竖屏视频在全屏内同样 9:16 居中，但控制层是横屏形态 | **保留**：`buildKernelView` 零改动 |
| 3 | 右侧动作列 | 竖排：收藏 36.1万 / 评论 59 / 点赞 4886 / 分享 | 无点赞评论体系；收藏/弹幕/分享能力有 | **改造**：竖排 4 钮 = 收藏 / 弹幕 / 分享 / 更多；**不显示任何计数** |
| 4 | 片名与副行 | 片名 + 「第52集｜一句简介… 展开」+ 作者声明 | 片名在详情页头部；播放器顶栏只有标题 | **改造**：底部信息区 = 片名 1 行 + 「第N集 · 全M集 · [已完结] · 线路」 |
| 5 | 进度条 | 细线 + 圆点，无时间 | 共享 `KernelProgressBar`（含片头片尾区段/时间） | **复用**：控件不改，只换外边距 |
| 6 | 底部胶囊 | 「选集 · 已完结 · 全228集」+ 右侧全屏钮 | 底栏按钮行（播放/时间/上下集/倍速/选集/画质/循环/内核/全屏） | **改造**：一颗全宽选集胶囊（**不加全屏钮**——刷剧已满屏，要看标准控制栏退出即可） |
| 7 | 设置面板 | 倍速 / 清晰度 / 不感兴趣 / 清屏 / 弹幕 / 弹幕设置 / 下载 / 字体 / 投屏 / 定时 / 识图 / 小窗 | `showPlayerSettingsSheet` 已有 90% 对应能力 | **复用**：不新做面板，只加一行「进入刷剧模式」 |
| 8 | 选集面板 | 封面 + 片名 + 季/集 + 原著小说 + 简介/选集/系列剧 tab + 30 组/页 + 6 列 + 底部收藏 | `showEpisodePanel` + `EpisodeGrid`（50 组/页，列数跟 `Pref.episodeColumns`） | **复用 + 轻改**：加顶部信息条与底部收藏；**不抄 30/页、不抄三个 tab、不抄原著小说** |
| 9 | 简介 tab | 简介 + 标签 + 「更多好剧推荐」 | 详情页头部已有完整简介/标签；来源列表续播已有 | **不做**：同一个信息不在两处重复呈现 |

### 1.2 红果真正值得抄的三件事（不是视觉）

1. **退出成本极低**：顶栏只有返回，没有二级导航；返回即回详情，播放不断。
2. **切集零操作**：中区上滑下一集，不需要打开选集面板。
3. **信息只留「看到哪」**：当前集 / 总集数 / 片名 / 进度，其余全部让位给画面。

DsPlayer 已经具备第 2、3 项的全部底层能力（`swipeSwitchEpisode`、`_onEpisodeEnd` 连播、`_prefetchNext` 预取、`KernelProgressBar`）。本设计的主要工作是把它们**收进一个合适的壳**，而不是重写播放链路。

### 1.3 明确不抄的部分

| 红果元素 | 不做的理由 |
|---|---|
| 点赞 / 评论 / 热度数字 | DsPlayer 无社区体系，捏造计数是欺骗；动作列只放真实存在的动作 |
| 橙色品牌主色 | 与「放映手册」朱红主色 + 播放器黑色 chrome 两套既有语言冲突，割裂 |
| 「不感兴趣」 | 需要推荐系统，T4 源只有列表/分类，没有个性化推荐可训练 |
| 「识图找同款」 | 依赖平台商品库，DsPlayer 无此能力 |
| 原著小说入口 | T4 协议没有「改编关系」字段，硬猜会错 |
| 作者声明（内容由 AI 生成） | 平台合规声明，壳子不掌握内容生成方式，无法负责 |
| 活动浮层（立即领取） | 商业运营位，与播放器无关 |

---

## 二、定位与设计原则

### 2.1 它是什么

- **全屏路由的一种 chrome**（皮肤），不是新播放器：内核、解析、弹幕、字幕、画质、倍速、投屏、PiP、定时关闭全部沿用；
- **复用 `KernelFullscreenPage`**：同一个全屏路由、同一套返回防抖/锁定/方向/系统栏续体，只按 `chrome == binge` 换渲染层；
- **不写任何会话/持久化状态**：连播语义完全沿用用户既有设置（见 §六 的设计决策）。

### 2.2 五条红线

1. **零回归**：不进入刷剧模式时，现有详情页/全屏/电视/阅读音乐/投屏代码路径逐字节不变；所有新增都是**分支外的可选参数**（默认值 = 现状）。
2. **单一活层**：`KernelControlLayer` 与刷剧 chrome **永不共存**；弹幕层继续遵守「内嵌实例全屏中卸载 / 全屏页实例恒挂」的既有裁定（CLAUDE.md 已记实锤）。
3. **不新增播放状态机**：连播只走 `_onEpisodeEnd`；不引入第二套 completed 监听、不引入集末倒计时（既有文档已记「迟到 completed / 隔集跳过」两类竞态，倒计时层会再造一个竞态源）。
4. **不造假数据**：动作列不显示点赞/评论/热度；完结标签只在可判定时显示。
5. **形态边界**：TV / 横屏 UI / 桌面不提供入口（刷剧=竖屏形态；横屏设备进入会与方向机、Rail 布局、遥控焦点三套机制打架）。

### 2.3 与现有「全屏」的关系

```
                     ┌──────────────────────────────────────┐
详情页（内嵌播放） ──►│ KernelFullscreenPage                 │
        │             │   chrome = standard  → 现有控制层      │
        │             │   chrome = binge     → 刷剧 chrome    │
        └────────────►└──────────────────────────────────────┘
```

- 刷剧 = **同一个全屏路由的另一种 chrome**（不是第二个路由、不是第二个播放器）；
- 两者互斥：同一次全屏只会挂载一种 chrome；
- 刷剧 chrome 内**不提供**「切标准全屏」钮——刷剧本身就是沉浸满屏，需求重合；要看标准控制栏就退出刷剧回详情，
  用原有的全屏钮（这条路零改动、零新增）。
- 面板里「进入刷剧模式」条目也只在**非全屏**时显示（全屏内不叠加二级形态）。

---

## 三、入口、切换与退出

### 3.1 四个入口（全部受总开关控制）

| 入口 | 位置 | 显示条件 | 说明 |
|---|---|---|---|
| A 详情页胶囊 | 竖屏详情页头部「操作行」右侧空位（**已核对：竖屏 `_header` 视频源分支此位置为空**，图标钮只在横屏 `_tvMetaColumn`） | `Pref.bingeEnabled && 视频源 && lines 非空 && 竖屏形态` | 26dp `PillButton`，文案「刷剧」，trailing 播放图标 |
| B 播放器面板条目 | 三点面板「播放器」节底部 | `Pref.bingeEnabled && 视频源 && lines 非空`，且按当前形态三态 | 内嵌态显示「进入刷剧模式」；**标准全屏内不显示**（全屏里再叠一层刷剧=两级形态，拒绝）；刷剧中显示「退出刷剧模式」——判定不引入全局状态：`showPlayerSettingsSheet` 增加 `bool binge = false` 入参，由刷剧 chrome 传 true |
| C 自动化通道 | DebugAutomation `action binge` | 同上 | 供真机脚本验收，不面向用户 |
| D 短剧/漫剧详情页按钮（2026-12-10 刷剧批） | 短剧/漫剧详情页头部按钮行，播放按钮右侧 | `Pref.bingeEnabled && 有集数 && 竖屏形态`（非 TV；纯函数 `dramaBingeEntryVisible`，`lib/pages/fanqie/drama_binge.dart`） | 棕色 FilledButton「刷剧 ▶」（`0xFF9C4A2F`，与视界同色同文案），与播放按钮同 padding、同高；未起播点入走 pending（先按续播集起播，再 200ms 轮询入口注册、15s 超时，见下方注）；chrome 复用 `BingeChromeLayer`，动作列只留分享（收藏/弹幕/更多无路可接，传 null 隐藏）；切集经 `dramaSwipeTarget`（边界 toast）；倍速面板走会话内核 `speedList`；分享只发「《剧名》 第N集」文本；自动化 `drama.binge`。短剧/漫剧同页（`FanqieDramaDetailPage`，kind=video/manju）同一份接线；成人档不进流；首页/短剧区/漫剧区零改动 |

> 入口只做「进入」一件事；进入动作统一收口到 `BingeMode.enter(context, c)`（§八）。
> **未起播时**（内核视图还没挂、`onEnterBingeRequest` 为 null）：点胶囊先 `playEpisode(当前集)`，并用一次性 pending 标记在视图注册入口后的下一帧自动进入（15s 超时/页面 dispose 清理）；实现成本高则可退化为 toast「请先选集起播」，但**不得**凭空 `triggerFullScreen` 绕过内核视图（会丢掉 chrome 与方向续体绑定）。

### 3.2 进入时序（复用内核视图已有的「进全屏续体」，不另造一套）

现状：`ExoVideoView._enterFullScreen` / MPV `_enterFullScreenRoute` / IJK 同构，已经完整实现了
「方向快照 → hideSystemBar → changeOrientation → push `KernelFullscreenPage` → await →
restoreOrientationAfterFs → showSystemBar」这条**不可拆的续体**（CLAUDE.md 记录过拆开就踩「状态栏黑」）。

刷剧模式**不复制**这条链，只给它加一个 `binge` 语义：

```
BingeMode.enter(context, c)          ← 唯一入口：守卫（视频源/lines/形态/开关）
   │
   └─ c.player.onEnterBingeRequest?.call()
          │
          └─ 内核视图 _enterFullScreen(binge: true)
                · 与标准全屏完全相同的系统栏/方向/路由/恢复续体
                · push 的 KernelFullscreenPage 带上 chrome: binge
```

- `onEnterBingeRequest` 与既有 `onEnterFullScreenRequest` 同款注册方式（内嵌视图 initState 注册、
  dispose 按 `identical` 守卫清理），全屏页实例不覆盖；
- 退出时同一条续体自动复位方向/系统栏/全屏标志；
- 因此**没有第二套 push/pop 时序**，也就没有「两套退出代码各自漏一步」的风险；
- chrome 是**页面级参数**：全屏中自动降级（Exo→MPV）或任何内核重建只会换视图，chrome 不消失；
  但 chrome 内部对内核的引用**必须取 `kernelHolder` 当前值**（同 `KernelFullscreenPage` 现有 Obx），
  不得在 State 里缓存内核——这是「全屏原位换面后 MPV 字幕永不渲染」那条实锤的同型坑。

### 3.3 退出（用户看到的三条路，最终都走同一个 pop）

| 用户操作 | 什么时候可用 | 实际执行 |
|---|---|---|
| 左上角 ‹ | chrome 显示时 | 页面注入的 `onExit` → `KernelFullscreenPage._exitFullScreen()`（300ms 防抖 + 锁定态语义，与原全屏完全一致） |
| 系统返回键 / 侧滑返回 | **任何时刻**，chrome 隐藏也有效 | `KernelFullscreenPage` 的 `PopScope(canPop: false)` → 同一个 `_exitFullScreen()` |
| 右上 ⋮ → 面板底部「退出刷剧模式」 | chrome 显示时 | 同上（chrome 拿到的是页面注入的 `onExit`，**不自己 pop**） |
| 边界自动退出 | 播放类型变 novel/pics、音乐接管、投屏接管 | 同上 + toast 说明原因 |

> **chrome 隐藏时怎么退？** 两条路都行：① 点一下画面唤回 chrome，再点左上 ‹；② 直接系统返回 / 侧滑返回——`PopScope` 挂在页面上，不属于 chrome，所以 chrome 透明时依然有效。

- chrome 的显隐直接读 `kernel.showControls`（与标准层同源，单击/自动隐藏/锁定语义零改动）；
- `BingeChromeLayer` 只含布局与回调，**不持有导航栈、不持有路由**；
- **播放不中断**：内核是同一个实例，pop 后详情页内嵌视图继续渲染当前进度；
- **状态复位不依赖 State 存活**：全部在既有全屏续体里（其复位代码本就写在 `mounted` 判断之前）。

### 3.4 进出时序图解：为什么是「无缝」的

**关键事实：进出刷剧模式，播放内核一次都没有被重建或重新起播。**
整条链里没有 `setDataSource`、没有重新解析、没有换 URL——进入只是**盖一层壳**，退出只是**收掉这层壳**。

```
【进入前】只有详情页这一层路由
┌─ Route: /detail（DetailPage）────────────────────────────────┐
│  内嵌播放区  ← 渲染「内核实例 K」：第 52 集 / 12:03 / 2.0x      │
│  内嵌控制层（底栏按钮行、进度条、顶栏…）                        │
└──────────────────────────────────────────────────────────────┘
        │ 点「刷剧」胶囊（或播放器面板条目）
        │ push 一层新路由；K 原地不动，继续播
        ▼
【进入后】详情页仍在栈底，刷剧页盖在上面
┌─ Route: /detail（仍在树里，被全屏页盖住；Exo/IJK 内嵌画面置空防重复渲染）
│   内核实例 K 继续在播（12:04 → 12:05 …）
├─ Route: KernelFullscreenPage（chrome = binge）───────────────┐
│    渲染同一个内核实例 K（满屏）                                │
│    BingeChromeLayer：‹ 第52集 2.0x ⋮ / 右侧动作列 / 底部信息    │
└──────────────────────────────────────────────────────────────┘
        │ ‹ 或 系统返回 或 ⋮→退出刷剧
        │ pop 掉上面这一层；K 依然不动
        ▼
【退出后】又只剩详情页
┌─ Route: /detail──────────────────────────────────────────────┐
│  内嵌播放区  ← 恢复渲染同一个内核实例 K（还是那条流，位置没变）  │
│  内嵌控制层重新显示（续体末尾 `ctr.controls = true`）           │
└──────────────────────────────────────────────────────────────┘
```

**与「标准全屏」的唯一区别**

| 入口 | push 的路由 | chrome 参数 | 退出后的落点 |
|---|---|---|---|
| 播放器底栏「全屏」钮 | `KernelFullscreenPage` | `standard` | 详情页内嵌播放区（同一内核） |
| 详情页「刷剧」胶囊 | `KernelFullscreenPage` | `binge` | 详情页内嵌播放区（同一内核） |
| 选集面板 / 中区上滑切集 | **不换路由** | — | 留在当前形态 |

也就是说：**刷剧模式和正常点播详情页播放模式之间，切的是「一层路由 + 一个 chrome 参数」，不是播放器、不是数据源、不是进度。**

**四个常见误解（评审时如果还有疑虑，先看这四条）**

| 误解 | 实际情况 |
|---|---|
| 「刷剧是另一个播放页/另一个播放器」 | 是同一个 `KernelFullscreenPage`，只是 `chrome = binge` |
| 「退出刷剧会停播，回详情要从头再来」 | 不停、不重播、不重解析；pop 后同一内核继续渲染当前进度 |
| 「chrome 隐藏后就退不出去了」 | 系统返回/侧滑任何时刻都能退；点一下画面就能唤回左上 ‹ |
| 「刷剧和全屏是两个功能，可能叠在一起」 | 同一路由的两种 chrome，互斥；标准全屏里不显示「进入刷剧」入口 |

### 3.5 持久化：只加一个键

| 键 | 类型 | 默认 | 语义 |
|---|---|---|---|
| `SettingBoxKey.bingeEnabled` (`'bingeEnabled'`) | bool | `true` | 刷剧模式总开关。关 = 三个入口全部隐藏（对不需要的用户零打扰），已进入的会话不受影响 |

- **不记住「上次是否在刷剧模式」**：避免用户偶然进入一次后，下次播放被强制换形态。
- **不引入任何会话态**：连播语义完全沿用用户既有「自动连播」设置（见 §六），进出无状态可恢复。
- 设置页位置：设置 → 播放器 → 播放行为分组，文案「刷剧模式（竖屏连续观看入口）」。

---

## 四、页面信息架构与视觉规格

### 4.1 整页结构

```
┌──────────────────────────────────────┐  ← 画面满屏，无 AppBar；系统栏已隐藏
│ ‹   第 52 集              2.0x   ⋮   │  ← 顶栏（chrome 唤出时）
│                                      │
│                                      │
│                                      │
│            9:16 视频画面               │  ← 黑底 contain；横屏视频上下留黑
│          （字幕在画面内）                │
│                                      │
│                                      │
│                              ♥       │  ← 右侧动作列
│                              ◉       │
│                              ⤴       │
│                              ⋯       │
│  学渣染上读瘾，清北抢疯了                │  ← 片名 1 行
│  第 52 集 · 全 228 集 · 已完结          │  ← 副行
│  ━━━━━━━━━━━━━●────────────          │  ← 进度条
│  ┌────────────────────────────────┐  │  ← 选集胶囊（全宽；刷剧已满屏，无全屏钮）
│  │ 选集 · 已完结 · 全228集        ⌃ │  │
│  └────────────────────────────────┘  │
└──────────────────────────────────────┘
```

- 竖向安全区：顶栏吃 `MediaQuery.padding.top`（沉浸下常为 0，仍显式加）；底部吃 `padding.bottom` + 12；
- 横屏手机 / 平板竖屏：chrome 左右留白 24，内容区仍居中，不拉伸；
- 画面区始终 `Center + AspectRatio`（由内核视图自带），刷剧 page 只负责叠 chrome。

### 4.2 顶栏

| 部件 | 规格 | 行为 |
|---|---|---|
| 返回 | 36×36 触摸区，图标 22 白 | 页面注入的 `onExit`（= `KernelFullscreenPage._exitFullScreen`，含防抖/锁定语义） |
| 集数标题 | `Ds.fsHead`(15) / w600 / 白 / 1 行省略；最大宽 `屏宽 - 148` | 文案规则见 §4.7；点按 toast 全名 |
| 倍速胶囊 | 高 28 / 圆角 `Ds.r3` / 黑 42% / 文案 `1.0x` | 点按弹倍速面板（复用底栏同款档位）；显示**用户设定值**：`Obx(() { final s = kernel.playbackSpeed; /* 无条件读 Rx 注册依赖 */ return Text('${kernel.basePlaybackSpeed}X'); })`——长按加压中不显示临时 3x，且避免 Obx 在加压期读到零依赖（既有 improper use 红屏范式） |
| 更多 | 36×36，图标 `more_vert` 22 白 | `showPlayerSettingsSheet`（含退出刷剧条目） |

- 渐变：顶部 `linear 0 → 26%`，`rgba(0,0,0,.62) → transparent`；
- 整体随 `kernel.showControls` 以 160ms 淡入淡出。

### 4.3 右侧动作列（竖排，距底 `底部信息区高 + 12`）

| 序 | 动作 | 图标 | 显示条件 | 回调 |
|---|---|---|---|---|
| 1 | 收藏 | `favorite_border` / 选中 `favorite`（白实心） | 恒显示 | `c.toggleFavorite()`，`Obx(c.isFavorite)` |
| 2 | 弹幕 | `subtitles` / 开=主色圆点 | `danmakuHasItems` 为真 | `toggleDanmakuOf(kernel)`（复用顶栏同款收口） |
| 3 | 分享 | `share` | `currentPlayResult.url` 是 http 且有值 | 分享文本 = `片名 第N集\n<直链>`；无直链 toast「当前集地址不可分享」 |
| 4 | 更多 | `more_horiz` | 恒显示 | 同顶栏 ⋮ |

- 按钮壳 44×44 / 圆角 12 / 黑 38%；图标 22；按钮间 14；
- **不显示任何数字**（无点赞/评论/热度）；
- 字号：无文字标签（红果亦只有图标 + 数字；我们没有数字，纯图标更干净）。

### 4.4 底部信息区

| 行 | 规格 | 内容规则 |
|---|---|---|
| 片名 | `Ds.fsHead`(15) w700 白 1 行省略 | `stripNameHtml(vod.vodName)` |
| 副行 | `Ds.fsCaption`(11) 白 72% 1 行 | `第N集 · 全M集` +（可判定完结时 ` · 已完结`）+（多线路时 ` · 线路名`） |
| 进度条 | 直接复用 `KernelProgressBar`（14 高，含时间/片头片尾区段） | 不改控件；外层只加 `padding: 0 6` |
| 选集胶囊 | 全宽 × 34 / 圆角 `Ds.rCapsule` / 黑 42% + 白 12% 描边 / 文案左对齐、右侧 ⌃ | 点按 `showEpisodePanel(c, binge: true)` |
| 收起控制栏钮 | 44×34 / 圆角 `Ds.r3` / 黑 38% / `visibility_off` 图标，紧贴选集胶囊右侧 | **控制栏隐藏的唯一出口**（2026-10-18 用户拍板：刷剧模式控制栏常显、不自动隐藏，红果等主流短剧形态） |
| 全屏钮 | **不设**——刷剧本身已满屏；要标准控制栏就退出刷剧回详情用原全屏钮（零新增路径） | — |

> **控制栏常显（2026-10-18 真机反馈后定稿，覆盖 §4.2 的「随 showControls 160ms 淡入淡出」自动隐藏部分）**：
> 进刷剧即 `PlayerKernel.pinControls = true`——`hideTaskControls()` 全链短路不排定时器，
> 单击只唤出不隐藏，隐藏只由底部「收起控制栏钮」触发（再点画面任意处唤回）。
> `pinControls` 默认 false，**标准全屏/内嵌/电视逐帧不变**；只在刷剧 chrome 挂载期置位、
> 卸载即复位，不持久化、不跨会话。MPV 的 `hideTaskControls` 覆盖版同样短路（两处必须一致）。

底部渐变：`linear 52% → 100%`，`transparent → rgba(0,0,0,.78)`。

### 4.5 中央状态（刷剧皮肤必须自带的三个，因为标准控制层被隐藏）

| 状态 | 表现 | 来源 |
|---|---|---|
| 暂停 | 64 圆 / 黑 36% + 白描边 / 中央播放三角；点击恢复播放 | `kernel.playerStatus == paused && !showControls` |
| 长按 3 倍速 | 中央胶囊「3.0X 倍速播放」（与标准层同款规格） | `kernel.longPressStatus` + `kernel.playbackSpeed` |
| 缓冲 | 共享内核视图已有缓冲圈，**不重复画** | 视图层自带 |

> 标准层的暂停指示是「仅 TV」；刷剧模式是触摸形态的沉浸页，红果也给中央播放态，故此处**触摸也显示**（与标准层规则不同，写进验收）。

### 4.6 选集面板（刷剧形态 = 既有网格 + 头/尾/简介 tab）

> **2026-10-18 用户按红果实截改定**：刷剧面板要有「简介 / 选集」双 tab 与底部收藏
> （原稿「不抄 tab」裁决作废——用户明确要求对着红果主流形态做）。

```
┌────────────────────────────┐
│            ▁▁              │ ← 拖柄（既有 showDragHandle）
│ ┌────┐ 片名                │ ← 头部：封面 56×76 + 片名 2 行
│ │ 封 │ 第52集 · 全228集 · 已完结 · 线路
│ └────┘ 源名                │
│ 简介  选集                 │ ← 双 tab（选中加粗 + 主色下划线），默认「简介」
│ ─────────────────────────  │
│ 简介正文……                 │ ← tab=简介：vod.content 正文 + 类型/年份/地区标签
│ [类型][类型][年份][地区]    │
│                            │
│ ┌────────────────────────┐ │ ← 底部常驻（不随 tab/列表滚动）
│ │      ♥ 收藏 / 已收藏      │ │   红果同构 = 全宽实心主色 44 高
│ └────────────────────────┘ │
└────────────────────────────┘
（tab=选集时，中间区域换成既有 EpisodeGrid：线路胶囊/分页 chips/网格）
```

- **tab 只做两个**：`简介` / `选集`。不抄红果的「系列剧」第三 tab、原著小说入口
  （T4 协议无改编关系字段，硬猜会错）、不抄「更多好剧推荐」；
- **不抄 30 组/页**：沿用 `kEpisodePageSize = 50`（单点常量，双标准会让「当前集定位」和分页逻辑分叉）；
- **不抄 6 列**：列数继续跟 `Pref.episodeColumns`（默认 4，用户可调 1–6/12），尊重既有偏好；
- 头部/双 tab/底部收藏只在 `binge: true` 时出现；标准入口（播放器选集面板）零变化；
- 简介标签是纯函数 `bingeIntroTags`（类型按 `,，/、` 拆分 + 年份 + 地区，去重保序），单测锚定。

### 4.7 文案规则（可测试的纯函数）

| 文本 | 规则 |
|---|---|
| 顶栏集数 | 若 `stripNameHtml(episode.name)` 匹配 `第\s*\d+\s*[集话]` → 直接用该名；否则 `第${episodeIndex + 1}集` |
| 总集数 M | `lines[lineIndex].episodes.length`（播放线路，不是查看线路） |
| 完结判定 | `vodRemarks` 归一化（去空白/全角）后匹配 `已?完结`、或匹配 `全\s*\d+\s*集` 且数字 ≥ M → 显示「已完结」；否则不显示（**不猜**） |
| 播放进度 | 沿用 `KernelProgressBar` 的时间格式，不另写 |

### 4.8 令牌与视觉纪律

| 维度 | 取值 |
|---|---|
| 播放器 chrome 底色 | 纯黑场景（与现有全屏一致），控件底 = `Color(0x6B000000)`（42%） |
| 强调色 | **沿用播放器既有 mockup 蓝 `#1677FF`**（顶栏弹幕开态同款），**不用** AppColors.primary——播放器层与页面层两套语言本来就分开，混用才是割裂 |
| 收藏选中 | 白色实心（与红果一致，不引入第三种语义色） |
| 文本 | 白 / 白 72%；字号只取 `Ds.fsHead / fsTitle / fsCaption / fsBadge` |
| 圆角 | `Ds.r3`（按钮）/ `Ds.rCapsule`（选集胶囊）/ 12（动作列壳） |
| 动效 | chrome 160ms fade；面板沿用 `showAppSheet` 既有转场 |

---

## 五、交互规格与手势冲突表

| 手势 | 现有行为（三内核） | 刷剧模式 | 说明 |
|---|---|---|---|
| 单击 | toggle `showControls`（3s/8s/30s 自动隐藏） | 同左，驱动刷剧 chrome | 零改动，复用 `PlayerKernel.controls` |
| 双击左/中/右 | 退 10s / 暂停 / 进 10s | 同左 | 零改动 |
| 左 1/3 竖滑 | 亮度 | 同左 | 零改动（受 `enableSlideVolumeBrightness`） |
| 右 1/3 竖滑 | 音量 | 同左 | 零改动 |
| 横滑 | seek | 同左 | 零改动 |
| **中 1/3 竖滑** | 竖屏全屏切集（上滑下一集） | **核心保留，且 chrome 显示时也生效** | 标准全屏守卫 `fullScreen && onSwipeEpisode != null && isVertical && !showControls`；**刷剧模式（customChrome 非空）既不判 `!showControls` 也不判 `isVertical`**——真机反馈「必须等 chrome 3s 自动隐藏才能刷」与「横屏剧刷不动」都不可接受，红果式连刷要求随时可滑（2026-10-18） |
| 长按 | 临时 3x | 同左 | OSD 由刷剧 chrome 画（§4.5） |
| 四边 24 | 禁区 | 同左 | 零改动 |
| BACK | 退全屏 / 退详情 | **退刷剧 → 回详情** | `fsRouteTransition` 防 pop 穿透 |

**手势冲突结论**：刷剧模式**不新增手势**，只让既有手势的反馈落在新 chrome 上。这既是「不割裂」的核心，也是本次改动风险可控的原因。

> 上滑切集在标准全屏里只在 `isVertical == true`（竖屏视频）时生效；**刷剧模式不看视频比例**——横屏剧同样是竖屏页面播放，中区竖滑照样切集（2026-10-18 真机实锤「横屏剧刷不动」根修）。**横屏视频不另给上/下一集小钮**（2026-10-18 用户拍板删除）：切集已有中区上滑 + 选集胶囊两条路，动作列只留真实动作；且 `isVertical` 在部分竖屏源会被误判为 false，兜底钮反而在竖屏短剧上多冒出两个无意义按钮。
>
> **横屏视频的方向边界（2026-10-18 用户实截定稿，覆盖此前"随内容转横屏"）**：刷剧模式**恒锁竖屏**——横屏内容也在竖屏里居中 letterbox 播放，chrome 形态完全不变；进度条下方出现「⛶ 全屏观看」（仅 `!isVertical` 时渲染），点它退刷剧并接上**标准全屏**（横屏 + `KernelControlLayer` 全套控制）。刷剧 chrome 绝不出现在横屏全屏页上（此前实现错误）。接续靠一次性回调 `PlayerKernel.onFullscreenExitCompleted`：退全屏续体（方向/系统栏/`_fullscreenRouteOpen`）全部走完才发起第二次进屏，否则被内嵌视图的防重入守卫挡掉。

---

## 六、播放连续性：连播 / 预取 / 剧终

| 能力 | 现有实现 | 刷剧模式如何消费 |
|---|---|---|
| 自动下一集 | `_onStatusChanged(completed)` → `_onEpisodeEnd` → `repeatMode` | **完全不改**。刷剧只是换 chrome：用户开着自动连播（默认开）就是红果那种连刷；显式关掉就停在集末，靠上滑切集 |
| 预取下一集 | `_prefetchNext()` + `Pref.preloadNextEpisode` | 零改动，命中即秒切 |
| 跳片尾 | `_tailSkip` + `_shouldAutoNext` | 零改动 |
| 跳片头 | `_headSkip` | 零改动 |
| 单集循环/列表循环 | `PlayRepeatMode` | 零改动，控制栏模式入口仍在三点面板/循环设置里可用 |
| 剧终 | 最后一集播完 → `_onEpisodeEnd` → toast「播放完毕」 | **P0 沿用**；**P1 加剧终卡**（§九） |

> **设计决策（与最初草案不同）**：不在刷剧会话里偷偷把 `stop` 改成 `sequence`。
> 原因：`stop` 只可能是用户**显式关掉**「自动连播」的结果，替用户改写就是在推翻他的选择；
> 而默认值是 `sequence`，绝大多数用户进刷剧天然就是连刷。
> 结论：**零会话状态、零 Pref 写入、零恢复失败面**——这是本稿比初稿更小的一处改动。

### 6.1 为什么不做「下一集 3 秒倒计时」

1. 现有 `completed` 到达即连播，已经做到「零等待」；倒计时反而把体验做慢；
2. 既有文档记录了两类竞态（迟到 `completed`、跳片尾与 completed 双触发），再加一层定时器 = 第三个触发源；
3. 红果实截也没有倒计时，直接进下一集。

### 6.2 剧终卡（P1，非本期）

最后一集播完且不循环时，在刷剧页上覆盖一张静态卡：片名 + 「全 N 集已播完」+ [重看第一集] [返回详情]（+ 续播开关开启且来源列表有下一部时显示「下一部」）。复用 `_maybeAutoNextVod` 的既有链路，不新增跨片逻辑。放 P1 是为了先验证 P0 的形态与退出链。

---

## 七、兼容与降级矩阵

| 场景 | 行为 |
|---|---|
| 视频源（正片） | 正常进入 |
| 小说/漫画源 | 入口不显示（`resolveSourceKind != video`） |
| 进刷剧后解析结果变 novel/pics | **自动退出** + toast「当前内容为阅读形态，已退出刷剧」；监听 `currentPlayResult.type`，避免刷剧页渲染黑屏 |
| 音乐接管（`audioTakeover`） | 自动退出（播放区应由详情页显示封面/进音乐页） |
| 投屏接管（`castTakeover`） | 自动退出（本地已停播） |
| 电视 | 入口不显示（scene 不同，电视没有集的概念） |
| TV / 横屏 UI / 桌面 | 入口不显示；自动化 `action binge` 返回「当前形态不支持」 |
| 平板/折叠屏竖屏 | 可用，chrome 左右留白 24 |
| 竖屏视频 | 9:16 满宽；上滑切集 |
| 横屏视频 | **手机仍是竖屏**（刷剧恒竖屏锁定，不随内容转横）；视频在竖屏容器内 contain 居中（上下留黑），下方「⛶ 全屏观看」入口；点它 = 退刷剧 → 标准全屏（横屏 + 标准控制栏）。动作列不给上/下一集小钮（2026-10-18 删除），切集走中区上滑 + 底部选集胶囊 |
| PiP | 刷剧中进 PiP：系统小窗覆盖，退出 PiP 仍在刷剧页（与全屏一致） |
| 后台播放 | 沿用 `Pref.backgroundPlay`，锁屏不断（`video_player` 的 lifecycle 坑已由 `allowBackgroundPlayback` 处理，勿动） |
| 后台音视频切换 | 不处理，沿用现有 `pauseForVideo` |
| 投屏中切集 | 既有 `CastService` 接管逻辑不变 |
| 长按 3x 中退出刷剧 | `cancelLongPressBoost()` 由内核 `isFullScreen=false` 的 `ever` 兜底（v0.9.13 已根修），无需刷剧层额外处理 |

---

## 八、代码落点与改动清单

### 8.1 新增文件

| 文件 | 行数（估） | 职责 |
|---|---|---|
| `lib/pages/detail/binge_mode.dart` | ~100 | `BingeMode.canEnter / enter` 守卫与入口收口（形态/源类型/集数/开关判定 + 调内核 `onEnterBingeRequest`）；**未起播时的 pending 进入**（一次性标记 + 15s 超时 + dispose 清理）；纯判定部分抽 static 函数供测试 |
| `lib/plugin/player_kernel/widgets/binge_chrome_layer.dart` | ~330 | 刷剧 chrome 纯布局组件：顶栏/动作列/底部信息/暂停态/长按 OSD；动作全部经构造参数注入，不 import 宿主 |
| `test/binge_mode_test.dart` | ~80 | 纯函数测试：集数标题、完结判定、`!isVertical` 切集钮显隐、入口守卫（形态/源类型/集数） |

### 8.2 改动文件（每处都标明「默认值 = 现状」）

| 文件 | 改动 | 风险 |
|---|---|---|
| `lib/plugin/player_kernel/kernel_view_config.dart` | 新增 `Widget? customChrome`（**非空即 binge**，概念上的 `chrome=binge` 就落在这一字段，不另加枚举）+ `Widget Function(BuildContext, PlayerKernel)? customChromeBuilder`（仅全屏页实例消费） | 零回归：默认 null |
| `lib/plugin/player_kernel/player_kernel.dart` | 新增 `VoidCallback? onEnterBingeRequest`（与 `onEnterFullScreenRequest` 同族字段，不加状态机） | 1 字段 |
| `lib/plugin/player_kernel/exo_video_view.dart` | ① initState/dispose 注册清理 `onEnterBingeRequest`（identical 守卫，同现款）；② `_enterFullScreen({bool binge = false})` 在 push 的 config 上挂 `customChrome: binge ? builder(context, kernel) : null`；③ 控制层分支：`customChrome != null` 时不挂 `KernelControlLayer` | ~15 行 |
| `lib/plugin/player_kernel/ijk_video_view.dart` | 同上 | ~15 行 |
| `lib/plugin/mpv_kernel/mpv_video_view.dart` | 同上 | ~15 行 |
| `lib/plugin/player_kernel/widgets/kernel_fullscreen_page.dart` | 新增 `customChromeBuilder` 参数并在 `_buildView(kernel)` 内调用（内核换面自动重建 chrome）；BACK/防抖/锁定语义不动 | 默认 null 零变化 |
| `lib/pages/detail/detail_page.dart` | ① 操作行加「刷剧」胶囊（竖屏视频源分支）；② `UiActions` 注册 `detail.binge`；③ 构造 `customChromeBuilder`（返回 `BingeChromeLayer`，接入 controller 的真实数据/回调） | 竖屏视频源才显示 |
| `lib/pages/detail/episode_panel.dart` | `showEpisodePanel({bool binge = false})`：binge 时插入顶部信息条 + 底部收藏 | 默认 false 零变化 |
| `lib/pages/detail/widgets/player_settings_sheet.dart` | 新增 `{bool binge = false}` 入参 + 「播放器」节底部条目（内嵌=进入 / 刷剧=退出 / 标准全屏=不显示）；`sheet.binge` automation id | 默认 false 零变化 |
| `lib/plugin/player_kernel/player_sheet_callbacks.dart` | 新增可空 `enterBinge` / `exitBinge` | 可空，电视等零改动 |
| `lib/utils/storage_key.dart` / `storage_pref.dart` | `bingeEnabled` 键 + Pref getter/setter | 新键，无迁移 |
| `lib/pages/settings/tabs/player_tab.dart` | 播放行为分组加「刷剧模式入口」开关 | 一行 |
| `lib/pages/detail/detail_controller.dart` | `shareCurrentEpisode()`（约 15 行）；**播放状态机零改动** | 新方法，不碰既有分支 |
| `lib/services/debug_automation.dart` | `action binge` 分派 | 仅调试通道 |

> **为什么用 `customChrome` 而不是给 `KernelFullscreenPage` 加十几个数据参数**：chrome 需要的
> 集数/收藏态/分享/选集回调全在宿主 `DetailController`，内核层不该 import 宿主。宿主通过
> `customChromeBuilder` 注入一个自带 Obx 的 Widget，内核层只负责「有就用、没有就挂标准层」。

### 8.3 明确「不改」的地方（评审重点）

- `PlayerKernel` 的播放状态机、`setDataSource`、`_onStatusChanged`、`_onEpisodeEnd`、`_shouldAutoNext`、`_prefetchNext`、`swipeSwitchEpisode` —— **全部零改动**；
- `KernelControlLayer`（988 行）—— **一行不改**，刷剧时整层不挂载（与它二选一）；
- `KernelProgressBar` / `EpisodeGrid` / `showPlayerSettingsSheet` 的既有条目 —— 复用；
- 路由表 `app_pages.dart` —— 不加路由（沿用 `KernelFullscreenPage` 的 `PageRouteBuilder`）；
- 进/退全屏的方向、系统栏、`fsRouteTransition`、300ms 防抖 —— **全部沿用既有续体**；
- 电视页 / 阅读器 / 音乐播放器 —— 零改动。

### 8.4 UiActions id（自动化验收用；按 CLAUDE.md 铁律先注册再驱动）

`binge.back` / `binge.title` / `binge.speed` / `binge.fav` / `binge.danmaku` / `binge.share` / `binge.more` / `binge.episodes` / `binge.hide_chrome` / `binge.fullscreen` / `binge.progress` / `binge.prev` / `binge.next`（`prev`/`next` 仅供自动化与手势链路，chrome 无对应按钮；`fullscreen` 仅在横屏视频时有可见入口）；面板侧 `sheet.binge`、`episode_board.fav`、`binge_panel.intro`、`binge_panel.episodes`、`binge_panel.taller`、`binge_panel.shorter`。

---

## 九、分期实施

### P0（形态 MVP，评审通过后第一批）

1. `bingeEnabled` 键 + 设置页开关 + 详情页胶囊入口；
2. 内核 `onEnterBingeRequest` 注册/清理 + `chrome` 透传（沿用既有全屏续体，不新写方向/系统栏代码）；
3. `BingeChromeLayer`（顶栏/动作列/底部信息/暂停态/长按 OSD）+ 标准控制层二选一（`chrome == binge`）；
4. 选集面板 binge 头尾（顶部信息条 + 底部收藏）；
5. 播放器面板「进入刷剧模式」条目；
6. 三内核真机验收（Exo 必测、MPV/IJK 抽查）+ `analyze`/`test` + 自动化 id。

### P1

- 剧终卡（重看/返回/下一部）；
- 分享落点优化（嗅探源无直链时的文案与禁用态）；
- ~~横屏视频的上一集/下一集小钮视觉打磨~~（2026-10-18 已删除该对按钮）；
- 断点续看：从历史进详情直接进刷剧（需用户明确要求，避免「一进来就满屏」的惊吓）。

### P2（观望）

- 连续刷多部（来源列表续播）；
- 刷剧手势可选（上滑切集方向可反转）；
- 横屏刷剧布局（仅在用户明确要求时立项，涉及方向机）。

---

## 十、验收清单（DoD）

### 10.1 功能

- [ ] 小米真机竖屏视频源：详情页出现「刷剧」胶囊，点入后画面满屏、系统栏隐藏、竖屏锁定；
- [ ] 单击唤出 chrome，3s 自动隐藏；再单击隐藏；
- [ ] 中区上滑切下一集、下滑切上一集；控制层显示时上滑**不**误切；
- [ ] 长按出现「3.0X 倍速播放」胶囊，松手回 1x（含退刷剧瞬间松手的场景）；
- [ ] 播放中退出刷剧 → 回详情页，进度/弹幕/字幕延续，无黑帧、无方向跳变；
- [ ] 连续播完 3 集自动连播，无隔集跳过、无「播完卡最后一帧」；
- [ ] 选集面板改集后刷剧页标题/副行/进度即时刷新；
- [ ] 收藏按钮与详情页收藏态双向一致；
- [ ] 分享有直链时可拉起系统分享，无直链时 toast 不崩；
- [ ] 小说/漫画源无入口；解析后变阅读形态自动退出；
- [ ] 「自动连播」关掉时，刷剧模式**不**自己连播（尊重显式关闭）；重新打开后即时生效。

### 10.1b 退出与无缝切换（本次重点验收）

- [ ] **chrome 显示时**：点左上 ‹ 退回详情页，同一个内核继续播（位置连续，无黑帧、无重解析）；
- [ ] **chrome 隐藏时**：① 点一下画面唤回 chrome 再点 ‹；② 直接系统返回 / 侧滑——两条都能退；
- [ ] 右上 ⋮ → 面板底部「退出刷剧模式」可退；
- [ ] 退出后**详情页内嵌控制层立即恢复**（底栏按钮行可见、可点），不出现「内嵌控制层消失」；
- [ ] 连续进出 5 次，进度/倍速/弹幕开关/字幕状态每次都保持（验证没有重建内核）；
- [ ] 退出后立刻点原「全屏」钮 → 进的是**标准** chrome（不是刷剧）；
- [ ] 标准全屏中打开三点面板 → **看不到**「进入刷剧模式」条目（不可叠两层）；
- [ ] 播放中连按两次返回：只退一次，不会穿透退掉详情页（沿用 300ms 防抖）。

### 10.2 回归（不进刷剧模式逐项对照）

- [ ] 详情页布局/操作行与改动前逐像素一致（除新增胶囊）；
- [ ] 标准全屏三内核控制层、选集面板、设置面板零变化；
- [ ] 电视换台/全屏、阅读器、音乐播放器、投屏、PiP 零变化；
- [ ] TV/横屏形态无入口、无布局变化；
- [ ] `flutter analyze` 零问题；`test/binge_mode_test.dart` 绿；改动面 `dev.ps1 verify` 绿。

### 10.3 自动化脚本（真机）

```
action binge            # 进刷剧（内嵌态）
action dump             # 确认 route 未变（仍是 detail）/ fs=true / ep
tap binge.back          # 退出刷剧（回内嵌）
tap binge.episodes      # 选集面板（刷剧形态）
tap binge.fav           # 收藏
tap binge.danmaku       # 弹幕开关
action fs               # 标准全屏（退出刷剧后走原路径，验证未受影响）
```

---

## 十一、风险与回滚

| 风险 | 规避 |
|---|---|
| 全屏标志残留导致内嵌控制层消失（既有实锤） | 完全不新写复位：进出全屏复用内核视图既有续体（其复位写在 `mounted` 判断之前）；验收含「播放中退出」 |
| 双控制层抢焦点/抢 showControls | `chrome == binge` 时标准层**不挂载**（不是 Visibility 隐藏），物理单层 |
| 弹幕 attach 到看不见的层 | 沿用现有「全屏页实例恒挂、内嵌实例全屏时卸」裁定，刷剧页就是全屏页实例 |
| 连播语义被污染 | 本稿**不引入任何会话覆盖**：连播完全沿用用户既有「自动连播」设置（默认开），无状态可污染 |
| 方向/状态栏恢复漏掉 | 不新增退出路径：顶栏/面板/自动退出全走 `_exitFullScreen()` |
| 用户不想要 | 设置开关一键隐藏全部入口；代码可整文件回滚（新增文件为主） |

---

## 十二、评审待定（请拍板）

1. **右侧动作列**：分享钮是否保留？（部分嗅探源拿不到可分享直链，会经常 toast「不可分享」）
2. **完结标签**：只在备注明确「完结/全N集」时显示，还是从 `episodes.length >= 60` 推测？（建议前者，不猜）
3. **入口命名**：「刷剧」还是「短剧模式」？（建议「刷剧」，动作导向，不绑定内容类型）
4. **是否要剧终卡**：P1 实现，还是本期一起做？
5. **横屏视频**：允许在刷剧模式内看横屏内容（上下黑边），还是入口只对 `isVertical` 视频显示？（建议允许，形态统一、少一个判定）
6. **入口是否默认开**：`bingeEnabled` 默认 `true`（新功能可见），还是默认 `false`（老用户零打扰、想用去设置开）？（建议默认 `true`——胶囊只占操作行一个空位，不影响既有动线；但请你拍板）

---

## 附：与现有文档的关系

- 本设计**不修改**任何既有播放器机制文档的结论；`KernelControlLayer` 仍是标准形态的唯一控制层实现；
- 刷剧 chrome 是**第二种页面级 chrome**，只在 `chrome == binge` 时挂载，不与 `CONTROL-BAR-UNIFY-DESIGN` 的「统一控制层」冲突——统一的是能力来源，不是排版必须唯一；
- 若将来引入「第三种 chrome」（如车载/横向刷剧），应把 `chrome` 扩为枚举并复用 `BingeChromeLayer` 的组件粒度，不要再抄一份。
