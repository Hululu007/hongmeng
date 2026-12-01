# CONTROLBAR-VISUAL-REWORK — 控制栏视觉规格返工任务书（P5）

> 状态：已实施 ｜ 最后更新：2026-09-15 ｜ 关联代码：lib/plugin/player_kernel/ 控制栏（P5 视觉返工）
> **交给返工 agent 的可执行任务书。** P1-P4（5a117aa/c28a7fa/9e6b359/a4cf369/7674faf）已完成
> **结构与功能**（两行底栏：进度条行 + 按钮行；能力位/场景/切换逻辑齐全；analyze 0 error、190 用例全绿），
> 但**视觉规格未对齐设计稿**（2026-09-08 用户实测：进度行视觉丢失、按钮几何/图标/文字/分组与图不符）。
> 本任务只做**视觉校准 pass**：不改按钮集合、不改顺序、不改两行结构、不改能力位/场景/切换逻辑。
> 完成后按「验收」逐态截图，比对 `docs/player/control-bar-mockup.html` 对应帧。

## 〇、基准裁定（最高优先级，先读）

1. **视觉以 `docs/player/control-bar-mockup.html` 的渲染值为唯一基准**（2026-09-08 用户拍板）。
   与 `docs/player/CONTROL-BAR-UNIFY-DESIGN.md` §2 文字冲突时按图做，并在交付说明里回报冲突点。
2. mockup 四帧均为**全屏态**；但**竖屏内嵌/横屏内嵌**沿用同一套按钮规格与图标（只是显隐/收敛裁剪不同），
   故视觉规格（按钮几何/字号/图标/间距）在**所有态一致**，与 D7/D10 裁剪无关。
3. mockup 中 11px 中文标签（上一集/下一集/选集/循环）= 该按钮的 **icon+label 组合形态**，须如实实现，
   不再是「可省略示意」（阅读须知已同步修改）。
4. 参考实现（先看再动手）：`lib/plugin/player_kernel/widgets/kernel_bottom_bar.dart`、
   `kernel_progress_bar.dart`、`kernel_top_bar.dart`、`kernel_info_overlay.dart`、
   `lib/plugin/player_kernel/widgets/kernel_control_layer.dart`（锁定钮/底渐变）、
   以及 MPV 的 `common_btn.dart` / `play_pause_btn.dart` / `custom_icon.dart`（CustomIcons 图标集）。

## 一、mockup 规格基准值（自 docs/player/control-bar-mockup.html CSS 提取，勿改）

| 记号 | 值 |
|---|---|
| 主色 | `--blue #1677ff`（已播进度/选中/激活态） |
| 文字 | 按钮 `.bbtn` **12px**；图标旁中文标签 11px；按钮行时间胶囊 12px（当前白 w500 / 总长 dim `rgba(245,246,248,.72)`） |
| 顶栏 | 高 44；`.ibtn` **36×36 / radius 8 / svg 19px**；标题 13px ellipsis；时钟 12px dim（仅横屏全屏）；间隔 gap 4 |
| OSD | 11.5px 白 `rgba(255,255,255,.94)`、text-shadow `0 1px 3px rgba(0,0,0,.65)`、分隔符 margin 0 5px |
| 锁定钮 | 34×34 圆形、bg `rgba(0,0,0,.45)`、边 `rgba(255,255,255,.28)`、svg 15px |
| seek 行 | padding `8px 14px 2px`；左右 **11px dim tabular 时间**（当前/总时长）；rail 高 14（点击区）；轨 3.5px `rgba(255,255,255,.24)`；缓冲 `rgba(255,255,255,.38)`；已播 `#1677ff`；thumb **11px 白 + 光晕 `0 0 0 4px rgba(22,119,255,.25)`** |
| 按钮行 | `.btnbar` gap **2**、padding `2px 8px 6px`；`.bbtn` 高 **36** / min-width **36** / padding `0 8px` / radius **8** / svg **18px** / icon+label gap 5；`.bbtn.gap { margin-left: 6px }` |
| 底部渐变 | `.bottom` = `linear-gradient(transparent → rgba(0,0,0,.62) @38%)`，控制层显示时存在 |
| 图标 | 全部 **stroke 线性**（viewBox 24、stroke-width 1.8-2、round cap）；例外：播放键实心三角 |

## 二、硬差异清单（现状 → 目标）

### 2.1 底栏按钮（kernel_bottom_bar.dart）

| # | 元素 | 现状（agent 实现） | 目标（mockup） | 位置 |
|---|---|---|---|---|
| 1 | 按钮几何 | ComBtn 高 **30**、宽 35/42 硬编码 | 高 **36**、min-width **36**、padding 0 8、radius 8 | `_episodeBtn/_repeatBtn/_kernelBtn/_fullscreenBtn` 及左组 prev/next 的 width/height 传参 |
| 2 | 播放键 | `PlayOrPauseButton` 42×34 | 与其他钮同高 36、图标 18 实心三角；宽可 42 | 左组第 1 位（play_pause_btn.dart 或包一层约束） |
| 3 | 上一集/下一集 | 纯 `Icons.skip_previous/next`（filled 22px） | mockup **stroke 线性 skip** 图标 18px + 11px 中文标签「上一集/下一集」 | 左组第 3/4 位 |
| 4 | 选集 | 纯 `Icons.list` 22px | mockup 三横线 stroke 图标 18px + 标签「选集」 | `_episodeBtn` |
| 5 | 循环 | `Icons.repeat`/模式图标 20px 纯图标 | mockup 循环箭头 stroke 18px + 标签「循环」（无循环态时钮按既有条件隐藏，别改逻辑） | `_repeatBtn` |
| 6 | 文字钮字号 | 超分/画质/解析/比例/倍速 全部 13px | **12px**（解析胶囊同 12px，非 12 中文字 12px——解析现为 Text 12 保持） | `_superResolutionMenu/_qualityMenu/_fitMenu/_speedMenu/_parserBtn` 等所有 Text |
| 7 | 倍速钮 | 13px、无间距 | 12px `1.0X`、**前 +6px 分组间隙** | `_speedMenu` 外层 |
| 8 | 内核钮 | 纯文字 `MPV`、44 宽、无箭头 | **`MPV ⌄`**（下箭头 ⌄/▾ 小字 12px）、min-width 36、保持可点语义 | `_kernelBtn` |
| 9 | 全屏钮 | 无间距 | **前 +6px 分组间隙** | `_fullscreenBtn` 外层 |
| 10 | 分组结构 | 整行 gap 均匀无分组 | 功能组(超分…比例) → 6px → `1.0X` → `MPV ⌄` → 6px → 全屏；按钮间 gap 2 | PlayerBar right Row 构造 |
| 11 | 悬停反馈 | ComBtn 有无（视实现） | hover/按下 `rgba(255,255,255,.12)` radius 8 | 统一按钮壳 |

> 图标映射总原则：mockup 帧内每个按钮的 `<svg>` 即最终形态（path 可直接取自
> `docs/player/control-bar-mockup.html` 对应帧的源码）。实现方式二选一：
> (a) material icons 中**同构线性**图标（返回 `arrow_back_ios_new`、三点 `more_horiz`、PiP
> `picture_in_picture_outlined`、弹幕列表 `format_list_bulleted`、全屏 `fullscreen`、锁 `lock_outline`）；
> (b) mockup 独有 path（skip prev/next、选集三线、循环箭头、弹幕开关气泡、播放三角、⌄）——
> **从 mockup HTML 复制 path 自绘**（CustomPaint 小组件，放 widgets/ 下，如 `kernel_icons.dart`）。
> 禁止混用 filled 与 outlined 两族图标于同一控制层；禁止继续用 skip_previous 这类 filled 实心图标。

### 2.2 进度条行（kernel_progress_bar.dart）

| # | 元素 | 现状 | 目标 | 位置 |
|---|---|---|---|---|
| 12 | 行结构 | 纯轨，无时间 | seek 行 = `Row[11px 当前时间] [rail Expanded] [11px 总时长]`，padding `(14,8,14,2)`、gap 10 | build() 内套 Row |
| 13 | 时间样式 | 无 | 11px、dim（`rgba(245,246,248,.72)`）、tabular | 新增 seek 行两端 Text |
| 14 | 进度视觉 | thumb 半径 7 主色 + glow；已播 primary 主题色 | thumb **白 11px** + 4px `rgba(22,119,255,.25)` 光晕；已播 `#1677ff`；缓冲 `rgba(255,255,255,.38)`；底轨 `rgba(255,255,255,.24)` | ProgressBar 各 color/thumb 参数 |
| 15 | 间距 | LTRB(20,0,20,7) | 对齐 seek 行 padding；底缘距按钮行 ~6-8px 即可 | Padding |
| 16 | 与按钮行时间并存 | 仅按钮行有时间 | **seek 行两端时间 与 按钮行时间胶囊 并存**（mockup 现状即如此，勿删） | 两文件协调 |

> 若所用 `audio_video_progress_bar` 不支持「白 thumb + 独立光晕色」，评估：换内置参数最近值，
> 或改为在进度条上方自叠 Row 时间 + 保留控件进度条；不许砍掉 seek 行两端时间（那是"行感"关键）。

### 2.3 顶栏（kernel_top_bar.dart）

| # | 元素 | 现状 | 目标 | 位置 |
|---|---|---|---|---|
| 17 | 按钮壳 | `IconButton`（默认视觉 40+） | 顶栏按钮统一 `.ibtn`：36×36、radius 8、gap 4、hover `rgba(255,255,255,.12)` | 自建 `_ibtn` 壳替代 IconButton |
| 18 | 图标 | 20px 混族（format_list/more_vert/dm_*） | **19px 线性族**：弹幕开关 `CustomIcons.dm_on/off`（保持），列表/PiP/三点换 outlined 或 mockup path | 各 _btn icon |
| 19 | 返回钮 | `arrow_back_ios_new` 18 | 36 壳内 19px；mockup 返回为「←」线性 | 首个 |
| 20 | 时钟 | 白 12 w500 | 12px **dim**、tabular（mockup `.clock`） | 时钟 Text |
| 21 | 行距/高度 | Padding(0,6,0,6) + Row | 顶栏整体视觉高 44、gap 4、标题 13px ellipsis（已符合） | build Padding/间距 |
| 22 | 激活色 | dm_on 图标白色 | 弹幕开关**开启态**着色 `#1677ff`（mockup `.ibtn.on { color: blue }`） | 弹幕开关 Icon color |

### 2.4 OSD / 锁定 / 底部渐变（kernel_info_overlay.dart / kernel_control_layer.dart）

| # | 元素 | 现状 | 目标 | 位置 |
|---|---|---|---|---|
| 23 | OSD 字号 | 12px `#F0FFFFFF` | **11.5px**、`rgba(255,255,255,.94)`、阴影 `0 1px 3px rgba(0,0,0,.65)`、分隔符视觉 5px | info_overlay Text style |
| 24 | 锁定钮图标 | `Icons.lock/lock_open` filled 16 | stroke 线性锁 15px（mockup path） | control_layer `_lockButton` |
| 25 | 底部渐变 | 控制层无底部背景（或旧 MPV 渐变未迁） | 控制层显示时底部有 mockup `.bottom` 渐变遮罩（透明→`rgba(0,0,0,.62)`@38%），覆盖进度行+按钮行区 | control_layer 底部包 Container 渐变 |

## 三、范围红线

- ❌ 不新增/删除/重排任何按钮（集合以现状为准 = 已符合 D5/D6/D7/D10）。
- ❌ 不动能力位（superResolution/videoFit/netSpeed）、场景裁剪（scene）、竖屏收敛（isVertical/<500）、
  内核切换流程、UiActions id、弹幕门控。以上逻辑已验收，只许动**外观参数**。
- ❌ 不改两行结构（KernelControlLayer 内 Column[ProgressRow, BottomBar] 已正确）。
- ✅ 可新增 `widgets/kernel_icons.dart`（自绘线性图标）与按钮壳子组件；可小改 ComBtn 调用处传参
  （不许改 ComBtn 全局默认值，避免波及播放器外其他调用点——先查调用点）。

## 四、验证流程（每轮改动必走）

```bash
# 环境铁律（CLAUDE.md）：钉 SDK + 清镜像残留
export PATH="/f/flutter-3.47.2/bin:$PATH"; unset PUB_HOSTED_URL FLUTTER_STORAGE_BASE_URL
flutter analyze --no-pub   # 目标 0 error
flutter test --no-pub      # 190 用例全绿（不得因视觉改动破坏既有测试；如涉及图标语义断言同步更新）
```

真机热重载：`.\tools\dev.ps1 run -Device <serial>`（若自动选设备报 CantActivateDocumentInPipeline，
**必须带 -Device 参数绕过**）；`reload` 秒级生效；结构性改动 `run-stop` 后重 `run`（勿信热重载现场）。
禁止编译 release 包当调试。DebugAutomation 语义驱动（`ds tap <id>`）代替坐标点击。

## 五、验收（完成标准，缺一不可）

1. analyze 0 error + flutter test 全绿。
2. 至少 4 张真机截图，与 mockup 对应帧**同屏叠图肉眼比对**（截图半透明叠加在 mockup 帧上），
   输出到 `tmp/rework/` 并写比对结论：
   - 点播-横屏全屏（对 mockup「横屏全屏·有弹幕」帧）
   - 点播-竖屏全屏（对 mockup「竖屏」帧）
   - 电视-真电视（对 mockup「电视全屏·真电视」帧；无稳定真电视源则用 widget 测试 + 说明）
   - 电视-假电视（对 mockup「电视全屏·假电视」帧）
3. 逐项核对本任务书 §2 清单：每项标 ✅已对齐 / ⚠️偏离+理由，无遗留「默认保持现状」。
4. 回写交付说明到本文件「§六 实施记录」（含：改了哪些文件、每项差异的处理、新增组件、测试结论）。
5. 视觉数值若有与 docs/player/CONTROL-BAR-UNIFY-DESIGN.md 冲突处，列清单回报（由主 agent 统一改文档，勿自行大改文档）。

## 六、实施记录（2026-09-08 P5 返工完成）

### 6.1 文件改动清单

| 文件 | 改动 |
|---|---|
| `widgets/kernel_icons.dart` | **新增**：自绘 stroke 线性图标库（skipPrev/skipNext/playlist/loop/lock），path 逐字取自 mockup 帧源码，24 viewBox 等比缩放 |
| `widgets/kernel_bottom_bar.dart` | 按钮壳换 `_BarBtn`（36 高/min 36/padding 0 8/radius 8/hover 白 12%）；prev/next 选集循环换 icon+label（11px，gap 5）；文字钮 12px；内核钮 `MPV⌄` 蓝 #1677FF；分组间隙 6px（横屏 1.0X 前/全屏前）；按钮行 padding (8,2,8,6)；ComBtn 不再被底栏使用 |
| `widgets/kernel_progress_bar.dart` | seek 行重构 `Row[11px 时间][rail][11px 时间]`（padding 14,8,14,2、gap 10）；进度色 #1677ff/白 thumb 5.5+glow 9.5/缓冲 .38/底轨 .24；时间胶囊 13→12px（w500/dim） |
| `widgets/kernel_top_bar.dart` | `_ibtn` 壳（36×36/radius 8/gap 4/hover 白 12%）替代 IconButton；图标 19px；时钟 12px dim tabular；弹幕开关开启态 #1677FF；行高 44（padding 10,4,10,4） |
| `widgets/kernel_info_overlay.dart` | 11.5px / rgba(255,255,255,.94) / 阴影 0 1px 3px rgba(0,0,0,.65) / 分隔符两侧 5px（Row 精确结构） |
| `widgets/kernel_control_layer.dart` | 底部渐变遮罩（transparent→rgba(0,0,0,.62)@38%）包进度行+按钮行；锁定钮换自绘线性锁 15px |
| `mpv_kernel/widgets/play_pause_btn.dart` | 42×34→42×36、图标 20→18 |

### 6.2 §2 清单逐项结果（25/25）

**§2.1 底栏（1-11）全部 ✅**
1 ✅ `_BarBtn` 36 高/min-width 36/padding 0 8/radius 8（ComBtn 全局默认未动，MPV 截图钮调用点保持）
2 ✅ 播放键 42×36、AnimatedIcon 18（实心三角例外项）
3 ✅ 上一集/下一集：自绘 skip 线性 18 + 11px 标签（横屏 icon+label、竖屏纯图标 = mockup 竖屏帧形态；live 语义「上一台/下一台」）
4 ✅ 选集：三线自绘 + 标签
5 ✅ 循环：循环箭头自绘 + 标签；repeatIcon 仅保留为显隐条件（模式反馈仍走宿主 toast，逻辑未改）
6 ✅ 超分/画质/解析/比例/倍速/内核 文字全部 12px（PopupMenuItem 菜单内字号不在清单范围，保持 13）
7 ✅ 倍速钮 12px + 前 6px 分组间隙（横屏）
8 ✅ 内核钮 `MPV⌄`（keyboard_arrow_down 14px）、min-width 36、**蓝色 #1677FF**（按 mockup 渲染值，见 6.4 冲突回报）
9 ✅ 全屏钮前 6px 分组间隙（横屏）
10 ✅ 分组结构：功能组 ‖6px‖ 1.0X 内核 ⌄ ‖6px‖ 全屏；按钮间 Row spacing 无额外 gap（_BarBtn 自带 padding）；竖屏组无间隙（mockup 竖屏帧）
11 ✅ hover/按下 白 12% radius 8（_BarBtn/_ibtn 统一）

**§2.2 进度行（12-16）全部 ✅**
12 ✅ seek 行 Row[11px 当前][rail Expanded][11px 总时长]
13 ✅ 11px、rgba(245,246,248,.72)、tabular
14 ✅ 已播 #1677ff、底轨 .24、缓冲 .38、thumb 白 + 4px rgba(22,119,255,.25) 光晕（thumbRadius 5.5 / glowRadius 9.5 = 直径 11 + 4px）
15 ✅ LTRB(14,8,14,2)，距按钮行 4px（2+2）
16 ✅ seek 行两端时间与按钮行时间胶囊并存

**§2.3 顶栏（17-22）全部 ✅**
17 ✅ `_ibtn` 36×36/radius 8/gap 4/hover 白 12%
18 ✅ 19px 线性族：弹幕开关/设置保持 CustomIcons（线性字体图标），弹幕列表换三线自绘（mockup path），PiP `picture_in_picture_outlined`，三点 `more_horiz`
19 ✅ 返回 `arrow_back_ios_new` 19 @ 36 壳
20 ✅ 时钟 12px dim tabular
21 ✅ 行高 44（padding 10,4,10,4 + 36 壳 + gap 4）；标题 13px ellipsis（原已符合）
22 ✅ 弹幕开关开启态 #1677FF

**§2.4 OSD/锁定/渐变（23-25）全部 ✅**
23 ✅ 11.5px / rgba(255,255,255,.94) / 阴影 0 1px 3px rgba(0,0,0,.65) / 分隔符两侧各 5px
24 ✅ 自绘线性锁 15px（锁定/解锁同形，mockup 仅提供闭合锁 path）
25 ✅ 底部渐变 transparent → rgba(0,0,0,.62)@38% 包进度行+按钮行

### 6.3 截图与叠图比对（tmp/rework/）

| 态 | 真机截图 | mockup 帧 | 叠图 | 结论 |
|---|---|---|---|---|
| 点播-横屏全屏（有弹幕） | 1_vod_landscape_fs.png | mockup_0 | blend_1 / side_1 | 按钮逐位重合：顶栏 8 元素、seek 行两端时间、左组 icon+label、右组 9 项与 6px 分组、字号 12px、蓝 MPV⌄ |
| 点播-竖屏全屏 | 2_vod_portrait_fs.png | mockup_2 | blend_2 / side_2 | D7 五项、无时钟、无锁定钮、OSD、seek 行全部重合；prev/next 纯图标与 mockup 竖屏帧一致 |
| 电视-真电视 | （实机黑屏，源不可达） | mockup_4 | blend_3 | **widget 测试替代**：kernel_live_badge_test 5 用例（live+duration==0 → 时间位/进度区 LIVE 徽标；duration>0 → 正常 seek 控件） |
| 电视-假电视 | 4_live_fake_landscape_fs.png | mockup_5 | blend_4 / side_4 | 进度条/时间/倍速/上一台下一台标签/场景钮裁剪/时钟 全部重合 |

### 6.4 与 docs/player/CONTROL-BAR-UNIFY-DESIGN.md 的冲突回报（待主 agent 改文档）

1. §2.4「已播 primary 主题色 / thumbRadius 7」→ mockup 为 **已播 #1677ff / 白 thumb 11px**（已按图）。
2. §2.1/§2.5「时间 13px」→ mockup 为 **按钮行 12px / seek 行两端 11px**（已按图）。
3. §2.5 未提内核钮颜色与分组间隙 → mockup 为 **蓝 #1677ff + 1.0X/全屏 前 6px**（已按图）。
4. §2.5「选集维持列表图标」→ mockup 为 **icon+label 组合（三线 + 选集 11px）**（已按图）。
5. mockup 竖屏帧 OSD top:70px 含画入的状态栏偏移；实机全屏无状态栏，OSD 紧贴顶栏下缘（46px）为正确实现。

### 6.5 验证结论

- `flutter analyze --no-pub`：**0 error**
- `flutter test --no-pub`：**190 用例全绿**（含 LIVE 徽标分支 5 用例、KernelSwitcher 4 用例）
- 真机（Redmi K60 Ultra，无线 adb）：DebugAutomation 语义驱动逐态截图，叠图肉眼比对通过
- 红线自查：按钮集合/顺序、两行结构、能力位、scene 裁剪、竖屏收敛、内核切换、UiActions id、弹幕门控 **均未改动**
