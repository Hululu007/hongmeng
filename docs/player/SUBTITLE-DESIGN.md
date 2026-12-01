# 字幕功能设计（外挂字幕 · 轨道选择 · 样式系统）

> 状态：已实施（P2 括注：drpyS 服务端下发待生态） ｜ 最后更新：2026-10-10 ｜ 关联版本：v0.9.4 ｜ 关联代码：lib/plugin/player_kernel/ · lib/plugin/mpv_kernel/ · lib/pages/detail/widgets/player_settings_sheet.dart

> 参考项目：FongMi TV（`<FongMi-TV>`，app/src/main/java/com/fongmi/android/tv/ 下 `api/SubtitleApi.java`、`setting/SubtitleSetting.java`、`ui/dialog/TrackDialog.java` 系列、`bean/Sub.java`、`bean/Result.java` 的 `subs` 字段）。
> **本文只谈字幕（对白轨），不涉弹幕**——弹幕是评论叠加层（`DANMAKU-DESIGN.md`），字幕是媒体内容的一部分，二者正交，不共用渲染、开关或触发逻辑。

---

## §一 现状盘点（适配程度结论）

对三内核逐一核查代码后的结论：**整体未适配字幕功能，仅 MPV 内核留有一段内嵌字幕渲染基座**。

| 能力 | MPV（自研） | Exo（video_player fork） | IJK（桥接插件） |
|---|---|---|---|
| 容器内嵌字幕轨渲染 | ✅ media_kit `sub-text` 事件 → `SubtitleView` Dart 文本渲染 | ❌ video_player 不渲染字幕（fork 无 TextOutput，文本轨被直接丢弃） | ❌ 无字幕接口 |
| 内嵌多轨选择 UI | ❌（media_kit 有 `state.tracks.subtitle` + `setSubtitleTrack` API，但无 UI 消费） | ❌（video_player 不透出轨道 API） | ❌ |
| 外挂字幕（本地文件/URL） | ❌ | ❌ | ❌ |
| 在线字幕搜索 | ❌ | ❌ | ❌ |
| 字幕样式设置 | ✅ 7 项 Pref（见 §六）但**无设置入口 UI**（值只能被代码消费，用户调不了） | ❌ | ❌ |
| 源侧字幕下发（协议） | ❌ T4PlayResult 无 subs 字段 | — | — |

已有资产（不重做，直接复用）：

- `lib/plugin/mpv_kernel/mpv_kernel.dart:250` 起的字幕样式字段组（字号双档/边距/背景透明度/描边宽/字重）与 `updateSubtitleStyle()` 刷新链；
- `player_kernel.dart:120` 基类已预留 `updateSubtitleStyle()` 接口（注释「mpv 内核使用」）；
- `Pref.subtitle*` 7 个持久化键（`storage_key.dart:164`）；
- `mpv_video_view.dart:964` 的 `SubtitleView` 挂载（含 `enableDragSubtitle` 拖动定位）。

---

## §二 FongMi TV 参考架构摘要

FongMi 的字幕体系完整，摘其可移植的设计要点（Android 原生实现不可直接照搬，交互与功能形态是参考基准）：

### 2.1 功能矩阵

| 功能 | FongMi 实现 | DsPlayer 取舍 |
|---|---|---|
| 轨道对话框 | `TrackDialog`：音/视/文字三轨统一，列表 + 搜索 + 选文件 + 设置四动作 | 取「文字轨」形态做成字幕面板（§七） |
| 本地字幕 | SAF `FileChooser`（srt/ssa/vtt/ttml MIME） | 复用 `PathPicker`（`lib/services/path_picker.dart`） |
| 在线搜索 | assrt.net（射手字幕）API：search(q/cnt/pos/filelist) → detail(id) → 下载 → zip 自动解压（`SubtitleArchive`） | P1 移植，token 做设置项（§8） |
| 源侧下发 | `Result.subs`（name/url/lang/format），`MediaItemFactory` 注入为外挂轨 | P2 协议扩展（§9） |
| 样式系统 | 三模式（原样/系统/自定义）+ 10 色 + 描边类型/宽 + 阴影 + 位置偏移 + 双语次字幕 + 外部字体 | 裁剪：复用现有 7 项 + 文字颜色 + 垂直位置；双语/字体不做（§六） |
| Exo 渲染 | media3 **libass 原生渲染**（ASS 特效完整） | **不可用**：video_player 无此通道，DsPlayer Exo 侧走自绘（§5.2），ASS 特效三内核统一不支持 |
| MPV 渲染 | 外挂 `addSubtitle`（MpvSubtitleOptions → mpv sub-add） | 同构：`setSubtitleTrack(SubtitleTrack.uri)`（§5.1） |
| IJK 渲染 | **无字幕**（player/ijk/ 零字幕代码） | 走自绘层后 IJK 白得外挂字幕（§5.2），优于参考 |
| 轨道选择持久化 | `Track.key().save()`（按播放键记忆） | P1 观察项，一期不做的理由见 §10 |

### 2.2 交互流（TrackDialog → 搜索 → 应用）

```
控制栏/菜单 → 轨道对话框(文字轨)
  ├─ 轨道列表（内嵌轨 + 已挂外挂轨，点击切换）
  ├─ [搜索] → SubtitleSearchDialog：关键词（默认=片名）→ 结果列表
  │     ├─ 条目带直链 → 直接应用
  │     └─ 否则 → detail 拉文件列表 → 下载（zip 自动解压为候选）→ 应用
  ├─ [选择本地文件] → SAF → player.setSub(Sub)
  └─ [设置] → SubtitleSettingDialog（样式）
```

---

## §三 三内核技术可行性矩阵（已核源码）

| 依赖事实 | 出处 |
|---|---|
| media_kit 支持外挂字幕：`setSubtitleTrack(SubtitleTrack.uri(...))` → mpv `sub-add`；轨道列表 `state.tracks.subtitle`；文本事件 `stream.subtitle` | media-kit@08b7b94 `media_kit/lib/src/player/native/player/real.dart:816/841`、`models/track.dart:247` |
| media_kit 原生字幕渲染**被禁用**：`sub-visibility: no`、`sub-ass: no`，一切字幕（含内嵌）都走 `sub-text` 属性观察 → Dart 文本渲染 | 同上 `real.dart:1697-1699` |
| video_player 的 `closedCaptionFile` 是**构造期**参数且 fork（`third_party/video_player_android`）无平台通道 | video_player-2.14.0 `lib/video_player.dart:394`；fork 目录 grep `closedCaption` 零命中 |
| IJK 桥接接口（IKernelBridge）无双份发版不新增字幕接口 | `BRIDGE-KERNEL-DESIGN.md` §9 |

**关键推论**：media_kit 关闭了原生渲染，MPV 侧字幕（内嵌+外挂）最终都是 Dart 纯文本渲染——那么 Exo/IJK 走自绘文本渲染**效果与 MPV 管线完全等价**，不存在「Exo 上效果更差」的问题；ASS 特效在三条管线上统一不可用（除非未来为 MPV 开原生渲染专项，见 §10）。

---

## §四 总体设计

### 4.1 架构总览

```
┌─ DetailController（宿主，播放逻辑归此层——既有边界不动）
│    └─ SubtitleController（新，播放会话级）
│         ├─ entries: RxList<SubEntry>     ── 轨道表（内嵌轨来自 mpv / 外挂来自加载）
│         ├─ active: Rx<SubEntry?>         ── 当前外挂字幕（null=关）
│         └─ cues / currentCue             ── 自绘层消费（仅 Exo/IJK 管线）
│
├─ 加载入口（三内核共用同一条装载链）
│    ├─ 本地文件   PathPicker（SAF）→ SubtitleLoader.read
│    ├─ 网络字幕   URL → AppHttpClient 下载（带 T4 headers/Referer）→ 缓存 → 编码归一 UTF-8
│    └─ (P2) 协议 subs → T4PlayResult.subs → 自动挂载
│
├─ 挂载分流（按内核能力，宿主只调 PlayerKernel.loadExternalSubtitle(SubEntry)）
│    ├─ MPV：归一后的本地缓存文件 → setSubtitleTrack(SubtitleTrack.uri(path))
│    │        （渲染自动走现有 sub-text → SubtitleView 管线，无需位置驱动）
│    └─ Exo/IJK：SubtitleLoader 解析 → cue 表 → positionListeners 驱动自绘层
│
└─ 渲染
     ├─ 内嵌轨（MPV 独有）：MPV SubtitleView（现状不动）
     ├─ 外挂轨（MPV）：同一 SubtitleView 管线（mpv 原生出字）
     └─ 外挂轨（Exo/IJK）：SubtitleOverlay（新，挂 kernel_view.dart 统一 Stack）
```

**三内核适配承诺**：外挂字幕三内核全支持（§5.0 矩阵）；容器内嵌字幕轨的差异（仅 MPV 可见）是内核通道能力差异，Dart 层无法抹平，如实登记为已知限制（§十）。

### 4.2 轨道模型（`lib/services/subtitle/sub_entry.dart`）

```dart
enum SubOrigin { embedded, external }

class SubEntry {
  final String id;          // 稳定键：embedded → 内核轨道 id；external → 加载序号
  final String name;        // 展示名：轨道 language/title 或文件名
  final SubOrigin origin;
  final String? lang;       // chi/eng…（可空）
  final String? source;     // external：本地路径或远程 URL；装载后统一归一为本地缓存路径（两管线同语义）
  final bool isLocal;
}
```

- `active` 与内核轨道选择的关系：**互斥语义**——选外挂轨时 MPV 内嵌轨切回 `SubtitleTrack.no()`（防同屏双字幕）；选「关闭」时两者都关。
- Exo/IJK 无内嵌轨，entries 只有外挂项；MPV 的 entries = 内嵌轨列表（`state.tracks.subtitle` 过滤掉 `no/auto` 哨兵）+ 外挂项。

### 4.3 内核接口扩展（`player_kernel.dart` 基类）

```dart
/// 外挂字幕挂载（内核按能力分流实现；基类默认 no-op）
Future<void> loadExternalSubtitle(SubEntry? sub) async {}
/// 当前内核内嵌字幕轨列表（无内嵌轨能力的内核返回 const []）
List<SubEntry> get embeddedSubtitles => const [];
```

- ExoKernel/IjkKernel：`loadExternalSubtitle` 通知 SubtitleController 走自绘管线；`setDataSource` 重建时自动失效（字幕随播放会话走，不跨集持续——换集由宿主显式重挂，见 4.5）。
- MpvKernel（mpv）：`loadExternalSubtitle` = `setSubtitleTrack(uri)`（入参已是 SubtitleLoader 归一后的本地缓存路径，§5.1）/ 关闭 = `setSubtitleTrack.no()`；`embeddedSubtitles` 从 `state.tracks.subtitle` 映射（排除已注入的外挂轨）。
- 能力位：`KernelCapabilities` 增加 `subtitle`（**三内核全 true**——MPV 原生管线 + 自绘层让 Exo/IJK 全覆盖；控制栏/面板按此显隐，无内核级差异入口）。

### 4.4 自绘渲染层（Exo/IJK 管线，`lib/plugin/player_kernel/widgets/subtitle_overlay.dart`）

- **解析器**（`lib/services/subtitle/subtitle_parser.dart`，纯函数）：SRT / WebVTT / ASS-SSA 三种。ASS 只提取 Dialogue 文本（剥 `{\...}` 标签、`\N` 换行、去重叠取并集），特效一律不做——与 MPV 管线效果对齐（§三推论）。
- **编码**：先 UTF-8 严格解码，失败落 GBK（`charset` 包已有，零新依赖）；BOM 识别。**编码归一在 SubtitleLoader 一处做，两管线共用**（MPV 挂载的缓存文件也已归一，§5.1）。
- **驱动**：挂内核基类现成的 `positionListeners` 广播链（三内核统一，弹幕逐秒 emit 同款通道；IJK 的 seek 读数守卫 `seekTickAcceptable` 已由内核层处理，字幕层 seek 后按目标位置直接重查 cue 即可），二分查当前 cue（cue 表按 start 排序），`currentCue` 为 Rx。
- **挂载**：`kernel_view.dart` 的 `buildKernelView()` 输出外包 `Stack`：内核视图在下、`SubtitleOverlay` 在上、**弹幕层在其上**（层级：视频 < 字幕 < 弹幕 < 控制层）。仅当 `active != null` 时渲染，无常驻开销。
- **下载缓存**：网络字幕经 AppHttpClient 下载到临时目录（`getTemporaryDirectory()/sub_cache/`），文件名 md5 命名防重复下载；**请求带当前播放流的 headers**（T4 直链生态 Referer/UA 防盗链常态，字幕常与视频同域）。本地文件直读。

### 4.5 生命周期与清理

- 触发点统一收敛在 DetailController 的 `playEpisode` 链路（换集/换源/换线路）：清 `active` → 内核 `loadExternalSubtitle(null)` → MPV 内嵌轨回 `auto`。
- 退出播放页：SubtitleController dispose（cue 表释放、position 订阅取消——遵守「常驻 service 订阅只建一次/随 dispose 取消」铁律）。
- 字幕文件缓存：temp 目录，系统可回收；不做 LRU（ponytail：量级小，升级路径是 10 份 LRU）。

---

## §五 挂载管线（三内核适配矩阵 + 分流详设）

### 5.0 三内核适配矩阵（本期承诺）

| 能力 | Exo（video_player fork） | MPV（自研/media_kit） | IJK（桥接插件） |
|---|---|---|---|
| 外挂字幕：本地文件 | ✅ 自绘 Overlay | ✅ 缓存文件 → `SubtitleTrack.uri` | ✅ 自绘 Overlay |
| 外挂字幕：远程 URL | ✅（Loader 下载带 headers） | ✅（同左，挂本地缓存路径） | ✅（同左） |
| 外挂格式覆盖 | srt / vtt / ass(文本) | srt / vtt / ass(文本) + ffmpeg 其余文本格式（sub/txt 等） | srt / vtt / ass(文本) |
| 编码归一（UTF-8/GBK） | ✅ SubtitleLoader | ✅ 同左（挂载前归一） | ✅ SubtitleLoader |
| 字幕样式 9 项 + 拖动 | ✅ 自绘层消费 | ✅ SubtitleView 消费（现状管线） | ✅ 自绘层消费 |
| 容器内嵌字幕轨 | ❌ 内核无通道（§十） | ✅ 渲染 + 轨道列表 | ❌ 内核无通道（§十） |
| 轨道面板 | ✅（外挂区） | ✅（内嵌 + 外挂） | ✅（外挂区） |
| 换集/换源清理 | ✅ 宿主统一链 | ✅ 同左 | ✅ 同左 |
| 内核改动量 | 零（纯 Dart） | 基类两方法透传 | **零**（桥接口不动） |

**用户可见行为三内核一致**：同一字幕文件、同一组样式配置、同一套轨道面板——差异只剩「内嵌轨仅 MPV 有」（内核通道能力，非设计取舍）。

### 5.1 MPV：mpv 原生管线（渲染侧最省，装载侧与自绘共用）

装载走与自绘层**同一条 SubtitleLoader 链**：网络字幕带 headers 下载 → 编码归一 UTF-8 → 本地缓存文件；本地文件直接复用。然后把**本地缓存路径**交给 `setSubtitleTrack(SubtitleTrack.uri(path))`（mpv sub-add），此后出字/时轴/轨道合并全由 mpv 处理，文本经现有 `sub-text → SubtitleView` 管线渲染。

为什么不直挂远程 URL：mpv sub-add 拉远程字幕走 mpv 自己的网络栈，**带不上当前播放流的 Referer/UA**——T4 直链生态字幕常与视频同域受防盗链约束，直挂 403 风险高；经 Loader 下载后挂本地路径，三内核的下载/编码/缓存行为完全一致。

- **轨道列表去重**：sub-add 注入的轨会出现在 `state.tracks.subtitle`——挂载时记录该轨的 mpv track id，`embeddedSubtitles` 映射时排除之，外挂条目统一由 SubtitleController 的挂载记录提供（防面板双计）。
- **互斥**：激活外挂时内嵌轨切 `SubtitleTrack.no()`；关闭外挂回 `auto`。

### 5.2 Exo / IJK：统一自绘管线

video_player 无字幕通道（§三），fork 增强成本高（平台通道+重建 controller）且 IJK 桥接要双份发版——**自绘层一份 Dart 代码让两内核同时获得外挂字幕，桥接口/插件零改动**。

- 时轴精度：`positionListeners` 秒级 tick（弹幕同款粒度）足够对白字幕；不做毫秒级补偿。
- 自动换行/长句：`Text` + `textAlign.center` + 最大宽（屏宽 - 左右边距），样式与 MPV 共用（§六）。

---

## §六 字幕样式系统（复用 + 两项增补）

现状 7 项 Pref 全部保留（MPV 已消费，自绘层同语义消费，两管线视觉一致）：

| Pref 键 | 现状默认 | 说明 |
|---|---|---|
| `subtitleFontScale` / `subtitleFontScaleFS` | 1.0 / 1.5 | 基准字号 16，窗口/全屏双档 |
| `subtitlePaddingH` / `subtitlePaddingB` | 24 / 24 | 水平/底部边距（px） |
| `subtitleBgOpacity` | 0.67 | 背景黑条透明度（0=无背景转描边渲染） |
| `subtitleStrokeWidth` | 2.0 | 描边宽（仅无背景时生效，现状逻辑保留） |
| `subtitleFontWeight` | 5 | FontWeight 档位 |

增补（对齐 FongMi 高频项，控制成本）：

- `subtitleTextColor`（新）：文字颜色，默认白；候选 白/黄/青/绿/橙（取 FongMi 10 色的高频 5 色）。两管线共用。
- `subtitlePosOffset`（新）：底部边距附加偏移（-100~+200，配合拖动手势写回 `subtitlePaddingB` 现有 clamp 逻辑），覆盖「字幕压画面主体」场景。

不做（明确裁剪，防蔓延）：双语次字幕轨（FongMi SECONDARY_*，media_kit 有 secondary-sub 通道但 UI/样式双份成本高，登记 P2 后备）、外部字体文件（中文字体动辄 10MB+）、描边类型枚举（现有「背景↔描边」二态够用）、系统无障碍样式跟随。

设置入口：**现状样式无 UI 入口，本期一并补上**——「字幕设置」面板（§7.3）。

---

## §七 UI 设计

### 7.0 控制栏高保真基准（原型绘制口径）

原型（`subtitle-prototype.html`）的控制层**按实装代码渲染值绘制**（kernel_top_bar / kernel_bottom_bar / kernel_progress_bar 的 P5 视觉规格，CONTROLBAR-VISUAL-REWORK §2），本功能不改控制栏既有布局，只在新面板中沿用同一规格语言：

- **控制层叠加色钉 mockup 蓝 `#1677FF`**（已播进度 / 弹幕开关激活 / 内核名文字），与字幕无耦合；
- 按钮/进度条规格：壳 36 高（顶栏 36×36）/ radius 8 / hover 白 12%；图标 18/19px 线性族（stroke 1.8 round）；icon+label 组合 11px 标签 gap 5；纯文字钮 12px；进度行时间 11px dim、轨 3.5px（底 .24 / 缓冲 .38 / 已播蓝）、thumb 白 11px + 4px 蓝光晕；底部渐变 transparent → rgba(0,0,0,.62)@38%；
- **弹出面板底色 = 应用主题 surface**（日场纸白 `#F7F6F3` 系，showAppSheetBox / showSidePanel 现状），**选中/焦点色 = 主题色**（`_primaryOf` 语义，默认「落日焰火」`#FF512F`）——**不是暗色面板**；
- 分节标题沿用 `_sectionTitle`（13px w700 + Divider）；条目沿用 ListTile 形态（leading 20px icon + 14px 标题 + 12px dim trailing）。

### 7.1 入口

- 三点设置面板（`player_settings_sheet.dart`）新增「字幕」分节，与弹幕分节对称（`_settingsList` 的 ListView 插入两行）：
  - `sheet.subtitle`（字幕轨道…）→ 字幕面板
  - `sheet.subtitle_style`（字幕样式…）→ 字幕设置面板
  - 显隐：`kernel.capabilities.subtitle`；电视源隐藏（电视无字幕场景）。
- **控制栏不新增按钮**：顶栏 8 钮 / 底栏 MPV 横屏全序 13 元素已满，FongMi 同样收在菜单里。
- 面板全部走 `showAppSheetBox`（非全屏底部弹层）/ `showSidePanel`（全屏右侧半宽面板）现有双形态，控件注册 UiActions id（`sheet.sub.*` 前缀），TV 焦点走 DsFocusable 现有体系。

### 7.2 字幕面板（`sub_sheet.dart`，亮色纸白 surface，原型 §7.2 屏）

```
┌ 字幕 ────────────────────┐
│ ○ 关闭                    │
│ ● 简体中文（内嵌）[内嵌]   │  ← MPV：state.tracks.subtitle 映射
│ ○ English (SDH)   [内嵌]  │
│ ○ 流浪地球2.srt     本地   │  ← 已加载外挂
│ ─────────────────────    │
│ [📁 加载本地字幕][🌐 在线搜索] │ ← 在线搜索 P1 前置灰
│ [字体样式…]               │
└──────────────────────────┘
```

- 单选即生效：选内嵌轨 → mpv `setSubtitleTrack`；选外挂 → `loadExternalSubtitle(entry)`；选关闭 → 双管线同关。
- 已加载的外挂条目本会话保留（换轨不丢），换集清空（§4.5）。

### 7.3 字幕设置面板（`sub_style_sheet.dart`，亮色纸白）

分组步进器/滑杆（TV 步进交互沿用设置页「图片并发/缓存」范式——整组一个焦点点，←→ 调值 ↑↓ 走行）：

- 字号（窗口/全屏双档滑杆）｜ 底部边距 ｜ 文字颜色（5 色板）｜ 背景透明度 ｜ 描边宽（无背景时）｜ 字重
- 顶部实时预览条（深色渐变底 + 假字幕文案随参数变）——面板内预览即可，不做整屏预览。
- 「恢复默认」一键复位。

### 7.4 在线搜索面板（P1，`sub_search_sheet.dart`）

- 关键词输入框（默认填当前 vodName；TV 遥控唤出自绘键盘走现有 TV 输入管线）；
- 结果列表（名称/语言/文件数），分页加载（FongMi pos 偏移同构）；
- 点条目 → 无直链先 detail 拉文件列表 → 下载（zip 用现有 `archive` 包解压，多文件列出候选单选）→ 应用为外挂轨；
- assrt token：设置项存 `Pref.subtitleSearchToken`（未配 token 时面板内置引导文案+跳转入口；**不做**源配置 assrt 字段透传——T4 协议无此字段，见 §9）。

---

## §八 协议扩展（P2，FongMi 兼容口径）—— 全源 × 全内核覆盖矩阵

`T4PlayResult` 增加可选 `subs` 字段（FongMi `Result.subs` 同名同构，生态兼容）：

```json
{ "subs": [ { "name": "简体中文", "url": "https://…/zh.srt", "lang": "chi", "format": "srt" } ] }
```

### 8.1 源类型 × 协议字幕覆盖（2026-10-09 全量审计）

全部源引擎的 play 产物**统一汇入** `t4_client.playRaw`（按 site 分流）→
`play_resolver._parseSubs`——`json['subs']` 一处解析，全引擎同享：

| 源类型 | play 链 | subs 解析 | 说明 |
|---|---|---|---|
| 在线 T4（drpyS json/js） | `t4_client._get('play')` | ✅ | 服务端 lazy 返回带 subs 即生效 |
| 在线 T4（php.js 服务端） | 同上（服务端引擎差异对壳透明） | ✅ | php 引擎 = drpyS 侧形态，同 JSON 契约 |
| DR2（qjs 本地） | `qjs.playRaw` | ✅ | play 钩子返回 TVBox JSON |
| DR3（fjs 本地） | `drpy3.playRaw` | ✅ | §十二（PPnix 案例） |
| CAT（catvod 本地） | `qjs.playRaw`（root 模板） | ✅ | 播放常为直链形态，带 subs 同样透传 |
| HIPY-PY（python 插件） | `py.playRaw`（AIDL） | ✅ | 返回 JSON 同契约 |
| CMS（t0/t1 资源站） | 集地址即播放地址 | ➖ 豁免 | 协议本身无字幕概念（无 play 步骤） |

`play_resolver` 内部全部产物分支（jx 解析 / parse=0 单链·多画质 / sniff /
非 http 兜底）均携带 `subs`；**宿主两处重建产物曾漏带、2026-10-09 补齐**：
嗅探命中重建（detail_controller `_playByDirect` 前的 sniff 分支）与 jx 手动
解析 `directResult`——只换 url 的重建一律 `subs: result.subs` 透传。

### 8.2 内核 × 字幕能力（§5.0 摘要）

| 能力 | Exo | MPV | IJK |
|---|---|---|---|
| 协议 subs 自动挂载 | ✅ 自绘管线 | ✅ sub-add | ✅ 自绘管线 |
| 手动加载本地 / 在线搜索 / 样式 | ✅ | ✅ | ✅ |
| HLS/容器内嵌轨 | 🔶 已立项（fork D5 文本轨透出，EXO-EMBEDDED-SUBTITLE-DESIGN.md） | ✅ 文本形式 | ❌（ijkplayer 无能力） |

**引擎代理 URL 的可达性前提**：DR2/DR3/CAT/HIPY 的 subs.url 常是
`js2Proxy` 本地网关地址——播放流本身经该网关注出（会话存续期间网关必然
在跑），字幕下载同源可达；换集/退出由 §4.5 清理链统一处理。

### 8.3 电视与无 subs 源

电视页无字幕入口（设计如此）；源不带 subs 时零感知（解析为空表），
手动入口（本地加载/assrt 搜索）与源类型无关、全源可用。

- DetailController 在起播成功后自动挂第一条（可关，`Pref.subtitleAutoLoadProtocol` 默认开）。
- drpyS 服务端同步支持由 T4 侧另行排期（本文档只定客户端消费契约）。
- **DR3 引擎同链可用（2026-10-09 更正）**：dr3 的 play 产物与 T4 共用
  PlayResolver，`subs` 字段同样被解析并自动挂载（§十二）——源侧无需
  等服务端排期即可用。

---

## §九 分期计划

| 期 | 内容 | 涉及 |
|---|---|---|
| **P0 外挂字幕闭环** | SubEntry/SubtitleLoader/三解析器/SubtitleController；MPV uri 管线；自绘 Overlay（Exo/IJK）；字幕面板+加载本地+关闭；样式面板（现有 7 项+2 增补入口）；换集清理链；capabilities.subtitle | `lib/services/subtitle/`（新）、`kernel_view.dart`、`player_kernel.dart`、mpv_kernel controller、`player_settings_sheet.dart`、`storage_pref.dart` |
| **P1 在线搜索+内嵌轨 UI** | assrt 搜索三步（search/detail/download/zip 解压）；token 设置项；字幕面板内嵌轨列表（MPV）；GBK 编码回落 | `sub_search_sheet.dart`、mpv_kernel `embeddedSubtitles` 透传 |
| **P2 协议+增强** | T4 `subs` 字段消费；自动挂载开关；（后备）双语次字幕、外挂字体 | `t4.dart`、`play_resolver.dart` |

## §十 风险与已知限制

1. **ASS 特效三内核统一不支持**（§三推论）。若未来要支持：仅 MPV 有可能（mpv 原生渲染需改 media_kit 配置 `sub-visibility:yes` + 关 SubtitleView，专项评估，渲染层级/样式自定义全要重谈）。
2. **内嵌轨仅 IJK 不可见**（2026-10-10 Exo fork D5 落地后收窄）：自绘层只管外挂；Exo 侧已由 fork D5 补丁透出文本轨（`docs/player/EXO-EMBEDDED-SUBTITLE-DESIGN.md`，`ds_player/exoSubs` 旁路通道喂现有自绘层，真机 K60U 验收过 HLS rendition 与 mkv 内封双形态）；IJK 为 ijkplayer 能力边界（FongMi 同样不支持），随缘。
3. **轨道选择不跨会话记忆**：FongMi 按 key 持久化，但 DsPlayer 换源/换线路 URL 语义复杂（同剧不同源轨道 id 无对应关系），一期换集即重置；观察用户反馈再定记忆键（剧集名+轨 language 粗匹配）。
4. **TV 输入面板**：在线搜索的键盘交互复用现有 TV 输入接管管线（`clearable_text_field` 教训：拦截层 `canRequestFocus:false`）。
5. **IJK position 为秒级整数**（桥接回调 `positionMs ~/ 1000`）：字幕 cue 起止按秒截断显示，与弹幕粒度一致；若真机出现首尾半秒空档感，再评估桥接回调透传毫秒（涉及双份接口，非必要不动）。

## §十一 验收清单（P0，三内核全覆盖）

- [ ] **Exo**（真机 K60U）：本地 srt/vtt/ass 各一枚挂载出字；seek 后 cue 正确；全屏/窗口样式双档生效；换集清理
- [ ] **MPV**（真机 K60U）：同上三格式；换轨/关闭；内嵌轨+外挂同容器不双显、轨道面板不双计；外挂激活时内嵌轨静音
- [ ] **IJK**（真机当贝 MAX1，桥接口零改动验证）：外挂字幕出字；position 驱动正常（含 seek）；遥控操作字幕面板全链（焦点/BACK 分层）
- [ ] **三内核一致性**：同一 srt 文件 + 同一组样式值，三内核出字视觉一致（字号/位置/背景）
- [ ] 带防盗链 headers 的远程字幕 URL（Referer 域校验）三内核均可挂载（Loader 共用链实证）
- [ ] GBK 编码 srt 三内核出字不乱码（编码归一在 Loader 层）
- [ ] 样式面板 9 项调节两管线视觉一致；「恢复默认」复位
- [ ] 电视页无字幕入口；弹幕与字幕同开层级正确（字幕在弹幕下）
- [ ] `dev.ps1 verify` 过 + analyze 零问题；原型 HTML 与面板结构对账

---

## §十二 DR3 源侧字幕下发扩展（PPnix 案例，2026-10-09 方案）

### 12.1 背景：HLS rendition 注入手法在本壳不可行

DR3 源（PPnix v4.4.3）尝试把 srt 字幕经代理转 VTT 后，用 HLS master 包装
（`#EXT-X-MEDIA:TYPE=SUBTITLES` + `SUBTITLES="subs"` group）注入播放流。
该手法在 DsPlayer 上**任何内核都出不了字**，三层原因：

1. **协议层**：`EXT-X-MEDIA` 的 `URI` 必须是 media playlist（m3u8 包着的
   WebVTT 分片列表），源指向的是**裸 VTT 文本**——Exo 与 mpv 的 HLS
   demuxer 都直接拒绝该轨；
2. **端点层**：`/info/subtitle/{vid}/{集号}/{lang}.srt` 在 4.4.1 修正中已
   确认「带 /cn/ 前缀误判失效」，4.4.3 无前缀版本从未被任何播放器渲染过，
   有效性未证实；
3. **壳层（最根本）**：Exo（video_player fork）与 IJK **不渲染任何流内
   字幕轨**（§十限制 2）；MPV 能渲内嵌轨但同样过不了第 1 条。

### 12.2 壳侧事实：subs 下发链对 DR3 已天然可用（零壳改动）

dr3 引擎的 play 产物与 T4 共用 `PlayResolver`：`drpy3_spider_client.playRaw`
的返回 JSON 中 `subs` 字段已由 `play_resolver._parseSubs` 解析（§八 P2
实现时顺带覆盖），`T4PlayResult.subs` → DetailController 起播成功后自动
挂载（`subtitleAutoLoadProtocol` 默认开）→ 三内核外挂管线（mpv
SubtitleTrack.uri / Exo·IJK 自绘 Overlay）出字。**此前「DR3 协议没有字幕
下发通道」的结论有误，更正。**

### 12.3 源改造清单（PPnix v4.4.4）

1. **play 钩子返回 `subs`**（与 T4 同构）：
   ```js
   // id 即 ROOT+'info/m3u8/'+vid+'/'+p+'.m3u8'，正则提 vid/param
   const srtUrl = HOST + '/info/subtitle/' + vid + '/' + param + '/' + lg + '.srt';
   const subProxy = this.js2Base + encodeURIComponent(srtUrl) + '&_type=srt';
   return { parse: 0, urls: ['2000Proxy', out], header: {...},
            subs: langs.map(lg => ({ name: langNames[lg]||lg, url: subProxyOf(lg), lang: lg })) };
   ```
   - **顺序即优先级**：`cn` 放数组首位（壳自动挂 subs.first）；
   - 代理 `_type=srt` 分支已产出合法 VTT（base64 flag=1 由网关解码下发），
     壳的 SubtitleLoader 直接下载解析——不走 HLS rendition，绕开 12.1 全部三层；
2. **删除 proxy 钩子 3c 段**（master 包装注入）与 play 输出的 `&sub=` 参数：
   无效 rendition 不再产生，params 链简化；
3. **保留** `_type=key` 分支（AES 密钥修正与字幕无关，正常工作）。

### 12.4 风险与验证口径

- **端点有效性**是唯一未证实项（12.1 第 2 条）：若 `/info/subtitle/` 确已
  下线，subs 挂载会明确 toast「字幕加载失败」（壳有失败反馈，非静默），
  需源作者另找真实字幕端点；链路与错误反馈路径本身是正确的；
- 验证：三内核各播一集 → 字幕轨道面板出现「PPnix 中文（外挂）」并自动
  激活 → 出字；换集自动重挂（§4.5 清理链）；mpv 内嵌轨（无）与外挂不双显。
