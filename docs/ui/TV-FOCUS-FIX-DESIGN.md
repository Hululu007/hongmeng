# TV 焦点系统集中整改设计（童锁/按钮视觉/输入框/滑块/弹窗/播放器六问题）

> 状态：已实施 ｜ 最后更新：2026-09-26 ｜ 关联代码：lib/utils/theme_utils.dart、lib/pages/common/focus/ds_focusable.dart、lib/pages/common/clearable_text_field.dart、lib/pages/common/tv_keyboard.dart、lib/pages/child_lock/、lib/pages/settings/tabs/appearance_tab.dart、lib/pages/detail/detail_page.dart
> 背景：2026-09-26 用户 TV 盒子 盒子真机反馈六问题（最新版 TV 模式），已逐条代码归因实锤；本文是**实施交接单**——归因证据、三层整改设计、批次、验收、红线齐备，实施 agent 无需重新调查。
> 实施记录（2026-09-26 当贝 MAX1 实测）：批次 A–D 全部落地并 TV 盒子 盒子验收——童锁段焦点底衬一眼可见、导航图跟随、段区↔按钮双向可达；键盘 sheet 录入「BC」回填+完成收层闭环；焦点遍历可穿过滑块群不被困死（上下不误调值，左右调值由单测覆盖）；弹窗 autofocus 落首输入框/取消钮；播放器小窗焦点框+OK/`detail.playarea` 进全屏。**实施修正**：①`SevenSegmentLock._segment` 旧结构外层 Focus 与 DsFocusable 双 node 分离致视觉全盲，已改为 focusNode 显式传入 DsFocusable（单一焦点承载）；②确认/清空按钮不包 DsFocusable（FilledButton 自带 node 同样冲突），视觉走主题层 focused 态；③Flutter Slider 的 `_traditionalNavShortcutMap`（默认 NavigationMode）才是四键吃满的真凶，`_directionalNavShortcutMap` 反而放行上下。遗留：tv34+debugTvKb 行为面回归、手机竖屏触摸零差异回归待用户自测。

---

## 一、问题归因（全部代码实锤，行号为 2026-09-26 现状）

用户六现象 → 三类根因：**两个「控件吃掉方向键」的机制陷阱**（输入框/滑块）、**一个「原生 Material 组件焦点视觉未被基建覆盖」的系统性欠账**（按钮类）、外加播放器区焦点未接线。

| # | 现象（用户原话） | 根因 | 代码证据 |
|---|---|---|---|
| 1 | 童锁界面「没有明显遥控器焦点，遥控基本在盲操作」 | 焦点**机制**其实在（`autofocusSegment` 首帧抢焦 + 七段显式导航图都在），是**视觉**问题：段焦点走 `DsFocusable`（scale 1.06 + 2px 描边），但描边围着的是 **44dp 透明热区矩形**——段形是 ~16dp 细条 CustomPaint，描边画在段间空隙里基本看不见；`showBadge:false` 关掉了徽章。另有动线隐患：段导航图把所有段的 `arrowRight` 消费了，TV 恒横屏、按钮列在 LED 右侧，段区→确认按钮**可能无出口**（b 段 right 无映射会放行 SDK 几何遍历，真机可达性未验证） | `lib/pages/child_lock/widgets/seven_segment_lock.dart` `_segment()`（160–212 行）、`_nav`（56–90 行）；`lib/pages/child_lock/child_lock_page.dart`（横屏分栏 209–217） |
| 2 | 系统很多按钮「焦点都不明显」「确认和取消按钮几乎看不到焦点」 | 全仓裸 Material 按钮几十处未接 `DsFocusable`（该组件只包了 12 个文件，覆盖不到原生按钮）。M3 默认焦点态 = onSurface ~10% overlay——`highlightStrategy=alwaysTraditional` 已设所以**有**高亮，但 TV 观看距离下 10% 灰等于没有。例：童锁确认是裸 `FilledButton`（child_lock_page.dart:193）、通用确认弹窗裸 `TextButton/FilledButton` | `lib/utils/theme_utils.dart:67` `ThemeData(...)` 未注入任何 buttonTheme 焦点增强；`lib/pages/common/confirm.dart:18–33` |
| 3 | 遥控到输入框后「没法离开焦点，上下左右都不行，只能返回，接口配置没法保存」 | `EditableText` 内建 Shortcuts 把方向键消费为**光标移动**。搜索页已有正确范式（`readOnly` + OK 跳自绘 `TvKeyboard` + IME 键兜底解锁）但**只接了搜索/推送两页**；`site_manage_tab` 11 处 `ClearableTextField` 全裸奔，保存按钮永远到不了。`ClearableTextField` 全仓 22 文件使用 | 范式：`lib/pages/search/search_page.dart`（`_inputReadOnly` 54 行、OK→`_kbScope` 469–490 行、IME 解锁 405–413 行）；`lib/utils/wide_layout.dart:42` `isTvKeyboardSemantics`；受灾区：`lib/pages/settings/tabs/site_manage_tab.dart`（286/294/901/1007/1170/1209/1215/1223/1415/1419/1508 行），且其表单叠在 `showDialog` 里（225/1160/1404 行）同时踩 #5 |
| 4 | 外观滑块「上下左右都变成拖动进度条，焦点没法逃离」 | **Flutter 3.47 官方行为**：Slider 把 arrowUp/Down/Left/Right 四键**全部**映射为 `_AdjustSliderIntent` 调值消费（`_shortcutMap`），官方无配置项。焦点一旦进滑块四方向全被吃，只能返回键逃离。全仓 Slider 10 个文件 | `flutter/packages/flutter/lib/src/material/slider.dart:649–652`；受灾区清单见 §三.2a |
| 5 | 系统类二次确认弹窗「确认取消只能盲点」 | 两层：①视觉同 #2；②`showDialog` 弹层**无焦点陷阱与 autofocus**——弹窗打开后焦点可能仍留在被遮页面上，根本没进弹窗。P3 已给 `showAppSheet`（底部弹层统一入口）接了 DsFocusScope，`showDialog`/`AlertDialog` 这条路是缺口。全仓 AlertDialog 15 文件 | `lib/pages/common/confirm.dart`（无 autofocus）；AlertDialog 散点：action_views / child_lock_verify_dialog / webview_page / downloads_page / play_link_dialog / detail_dialogs / music_library_page / py_sources_page / plugins_page / binary_sheets / sniff_rules_page / parse_manage_page / about_tab / appearance_tab / site_manage_tab |
| 6 | 播放器区域「没法获取焦点，无法全屏等操作」 | 详情页 `_playerArea` → `buildKernelView` 直接返回 PlatformView 手势层，外层**没有任何 Focus/DsFocusable**——PlatformView 不参与 Flutter 焦点树，D-pad 遍历直接跳过它，OK 键够不到「进全屏/唤控制栏」。TV 两列布局的 400×225 小窗里只有返回钮可聚焦 | `lib/pages/detail/detail_page.dart`：`_playerArea`（243 行）、`buildKernelView`（335 行）、TV 两列小窗（600–615 行，仅 `_tvBackButton` 549–568 行有焦点） |

## 二、设计原则

- **业内对照**（Android TV / Leanback / Google TV / FongMi-TV 通用做法）：
  - 焦点即高亮：TV 上焦点态必须是**背景级别变化 + 描边**，不能只靠细环；
  - 输入框在焦点系统里是普通项：方向键**永远可离开**，OK 才进入输入态（自绘键盘/系统 IME）；
  - 滑块 = 步进器语义：左右调值、上下移焦点；
  - PlatformView 不吃焦点 → 外层包 Focus/DsFocusable 承接。
- **红线**（全批次适用）：
  1. `DsFocusable` **全形态统一结构勿拆**（2026-09-24 评审实锤：拆掉后非 tv 丢 OK 激活）；差异只允许在视觉层；
  2. 焦点视觉仅 isTv 启用；触摸形态（手机竖屏/横屏调试）行为零差异——焦点框可有但不抢触摸（红线 8）；
  3. **行为类拦截（滑块/输入框）统一 gate 在 `isTvKeyboardSemantics`（= `PlatformUtils.isTv || Pref.debugTvKb`，wide_layout.dart:42）而非裸 isTv**——这样 tv34 模拟器开 debugTvKb 就能全链验收行为，isTv 纯视觉才必须盒子真机；
  4. 新增可聚焦控件**必须注册 UiActions 语义 id**（禁坐标铁律）；注册前 `grep -rn "bindScope" lib` 全仓查重；
  5. sheet/弹层**结构性改动必须冷启动验证**（热重载 BottomSheet 子树重建红屏实锤，见 CLAUDE.md 2026-09-22 坑）；
  6. 弹层 builder 内禁用入口 context 查祖先（deactivated 红屏实锤），一律用 builder 自己的 context；
  7. 不碰桌面冻结条款边界（TV 是新形态，禁止塞进 `isDesktop` 分支）；不改 `DsFocusable` 现有参数语义，只增不改。
- **总改动量预估**：新增 2 个文件（TvSlider、tv_keyboard_sheet）+ 修改 ~30 个文件（多为 import + 一行替换/一行 autofocus）。

## 三、整改设计（三层）

### 层 1：全局焦点视觉基建（治 #1 #2 #5 视觉面）

**1a. 主题层按钮焦点强化（根修，一处改全仓）**

落点 `lib/utils/theme_utils.dart` `getThemeData()`（37 行起）。给六类按钮主题统一注入：

```dart
// 焦点即高亮（TV 六问题 #2 根修）：focused 态主色 18% overlay + 1.5px 主色描边
final focusOverlay = WidgetStateProperty.resolveWith((s) =>
    s.contains(WidgetState.focused) ? seedColor.withValues(alpha: 0.18) : null);
final focusSide = WidgetStateProperty.resolveWith((s) =>
    s.contains(WidgetState.focused) ? BorderSide(color: seedColor, width: 1.5) : null);
// filledButtonTheme / textButtonTheme / elevatedButtonTheme / outlinedButtonTheme
// / iconButtonTheme / segmentedButtonTheme 六处：
// ButtonStyle(overlayColor: focusOverlay, side: focusSide)
```

非 focused 态 resolveWith 返回 null = 回落组件自身 style，常态外观零变化。主题层一处改，全仓裸按钮（含全部弹窗按钮）焦点立即一眼可见，**无需逐个包 DsFocusable**。注意 seedColor 取该主题主色（getThemeData 入参已有）。

**1b. `DsFocusable` 增 `focusFill` 参数（通用小增强，向后兼容）**

`lib/pages/common/focus/ds_focusable.dart`：加 `final bool focusFill;`（默认 false）。true 时焦点态在 child 底下叠一层主色 ~12% 填充（decoration.color，随 `_focused` 插值），给「透明内容」类目标用——童锁段是第一个消费者。结构不动（仍在现有 AnimatedContainer 里加），描边/光晕/scale 逻辑原样。

**1c. 弹窗焦点陷阱 + autofocus（治 #5 的「焦点没进弹窗」）**

- `confirm.dart`：取消钮 `autofocus: true`——危险操作安全默认落「取消」（TV 弹窗业内安全惯例）；
- 其余 14 个 AlertDialog 文件逐个补 actions 首钮 `autofocus: true`：删除/清空类默认落「取消」，纯提示类（我知道了/确定）默认落确认。每处一行；
- Flutter `AlertDialog` 本身不会自动给 actions 焦点，必须显式 `autofocus`——这是 showDialog 路线与 showAppSheet（已有 DsFocusScope）的差距，本期补齐。

### 层 2：控件级焦点陷阱根修（治 #4 #3）

**2a. 共享 `TvSlider`（新文件 `lib/pages/common/focus/tv_slider.dart`）**

```dart
/// TV 语义下滑块：左右调值（官方）、上下移焦点（拦截官方四键吃满）
class TvSlider extends StatefulWidget { ...同 Slider 核心参数透传... }
```

机制：内部自建 `FocusNode`，`node.onKeyEvent` 拦 `arrowUp/arrowDown` → 转发 `DirectionalFocusAction`（`FocusNode.focusInDirection` 等价语义）并返回 `KeyEventResult.handled`；left/right 放行保留官方调值。**`FocusNode.onKeyEvent` 是焦点节点上的第一优先拦截点，先于内部 Shortcuts**，官方机制内干净解法。gate：`isTvKeyboardSemantics` 为 false 时直接返回原生 Slider（零行为差异）。

替换清单（10 文件，多为 import + `Slider(` → `TvSlider(`）：
`appearance_tab.dart`（`_sliderTile` 一处改覆盖 5 个滑块）、`player_tab.dart`、`agent_tab.dart`、`detail/widgets/danmaku_settings_sheet.dart`、`detail/widgets/detail_dialogs.dart`、`detail/episode_panel.dart`、`reader/widgets/reader_settings_sheet.dart`、`reader/widgets/comic_settings_sheet.dart`、`music/music_player_page.dart`、`lib/plugin/player_kernel/kernel_settings.dart`。

**2b. 输入框 TV 键盘接管下沉 `ClearableTextField`（22 文件受益，核心改动集中 3 处）**

- **新 helper `showTvKeyboardSheet`**（新文件 `lib/pages/common/focus/tv_keyboard_sheet.dart`）：把现成 `TvKeyboard` 塞进 `showAppSheet`（底部弹层统一入口，弹层焦点陷阱 P3 已做好）；布局用 `app_sheet.dart` 的 `sheetScrollBody()` 范式 + TvKeyboard 高度约束（横屏 540dp 视口下 ≤45% 或固定 ~260dp，勿溢出）；TvKeyboard 功能行加「完成」键（收 sheet + 回焦输入框）；连接删机制勿破坏（SingleActivator includeRepeats）。
- **`ClearableTextField` 接管**（`lib/pages/common/clearable_text_field.dart`）：加可选参数 `tvKeyboard`（bool?，null=自动接管）。`isTvKeyboardSemantics && tvKeyboard!=false` 时组件内部：effective `readOnly:true` + Shortcuts(OK 三键) → `showTvKeyboardSheet(controller:..., onDone: 回焦)`；sheet 的 IME 键回调 → 解锁 readOnly 唤系统输入法（复刻 search_page `_openSystemIme` 语义）。外部已传 `focusNode` 的照用，没传的自建。
- **避让**：`search_page` / `push_page` 两处已自管键盘态（整屏键盘 + `_kbScope`/`_imeUnlocked`），传 `tvKeyboard: false` 保持自家逻辑，勿双接管。
- 效果：方向键永远可离开输入框（它是普通焦点项），OK 才进输入态——FongMi/TV、Netflix 登录页同款范式。数字输入（端口等）TvKeyboard 已有 0-9 键覆盖。

### 层 3：页面级焦点落位（治 #6 + 童锁动线）

**3a. 详情页播放器小窗接焦点（治 #6）**

TV/横屏详情两列布局的 400×225 小窗（detail_page.dart:600–615）外层包 `DsFocusable`：`onActivate` = 未全屏时进全屏（**与 UiActions `action fs` 同通道**——具体方法看 `lib/services/debug_automation.dart` 的 `fs` case 走 DetailController 哪个入口，勿另写第三条全屏路径）；注册 UiActions id `detail.playarea`。全屏内控制栏遥控语义 P2 已有基建不动。PlatformView 不吃焦点也不冲突（焦点系统纯 Dart 侧）。竖屏布局不包（触摸零差异，仅 TV/横屏分支）。

**3b. 童锁动线补口（治 #1 残余）**

- 确认/清空按钮包 `DsFocusable`（吃到 1a 主题强化的同时也明确焦点语义）；
- 段区→按钮列出口验证：b 段 `arrowRight` 无映射已放行 SDK，在 TV 盒子/tv34+debugTvKb 实测横屏分栏下 LED→确认按钮可达；不可达则在 `_nav` 补显式映射（如 g/d 的某方向 → 跳出段区交给 SDK）；
- 段焦点视觉：`SevenSegmentLock._segment` 的 DsFocusable 开 `focusFill: true`（1b），焦点段 = 主色底衬 + 描边 + scale 三重表达。

## 四、实施批次（可独立交付，按序执行）

| 批次 | 内容 | 规模 | 自验门 |
|---|---|---|---|
| A | 层 1 全部：主题六按钮主题焦点强化 + `focusFill` 参数 + 15 文件弹窗 autofocus | ~半天 | analyze 0 error；任意 AlertDialog 截图焦点态明显 |
| B | 层 2a：`TvSlider` + 10 文件替换 | ~半天 | 单测：TvSlider 上下键拦截返回 handled、左右放行（参考现有 widget test 风格，fork MaterialApp）；analyze/test 绿 |
| C | 层 2b：`showTvKeyboardSheet` + `ClearableTextField` 接管 + search/push 避让 | ~1 天 | analyze/test 绿；tv34+debugTvKb：输入框 OK 弹键盘 sheet 录入回填、方向键可离开 |
| D | 层 3：播放器小窗焦点 + 童锁动线/视觉 | ~半天 | analyze/test 绿；六问题场景逐条过 |

每批次完成后跑 `flutter analyze --no-pub`（0 error 门）+ `flutter test --no-pub`（离线全量）；涉及 sheet/弹层结构的批次（C）真机/模拟器验证一律冷启动（`run-stop` + `run`），不信热重载。

## 五、验收清单（六问题逐条）

**环境与判定分工**：
- `tv34` AVD（emulator-5554）：布局、键事件消费、sheet 结构；`Pref.debugTvKb` 开启后可验行为拦截（#3 #4 的行为面）；
- **TV 盒子 盒子**（192.0.2.10:5555，arm64/Android 11，已装 `com.dsplayer.ds_player.debug`）：isTv 纯视觉面（焦点高亮/focusFill/徽章）最终裁决——tv34 的 isTv 恒 false 验不了视觉；
- TV 盒子（192.0.2.11:5555）与 TV 设备（192.0.2.12:5555）为 armeabi-v7a/Android 9，未装 app；如需验收需出含 v7a 的包（flutter debug 默认 universal 含 v7a 可直装）；
- 手机真机：竖屏模式触摸行为零差异回归（红线 8）。

| # | 场景 | 通过标准 |
|---|---|---|
| 1 | 冷启动童锁（TV 盒子） | 焦点自动落顶段且一眼可见（底衬+描边）；方向键按导航图走；段区方向键能到达确认按钮；OK 拼数正常 |
| 2 | 任意 AlertDialog（删除确认等） | 弹窗打开焦点自动进弹窗且落在默认钮；确认/取消焦点态背景级可见；OK/返回语义正确 |
| 3 | 设置→接口管理→编辑表单（TV 盒子） | 输入框按 OK 弹 TvKeyboard sheet 录入回填；方向键在表单里永远可离开输入框；录入后保存按钮可达、可保存 |
| 4 | 设置→外观→滑块（debugTvKb/TV 盒子） | 焦点到滑块后按**上下即离开**（焦点移动），左右调值；无需返回键逃离；10 个替换点抽查 3 处 |
| 5 | 详情页 TV 两列布局（TV 盒子） | 焦点可落到播放器小窗（视觉高亮）；OK 进全屏；全屏内控制栏遥控不受影响；`action tap detail.playarea` 可驱动 |
| 6 | 手机竖屏全回归 | 输入框 tap 弹 IME、滑块拖动、按钮无焦点残留、搜索/推送页自家键盘逻辑不变 |

## 六、与既有文档的关系

- 本文档是 [TV-FOCUS-NAV-DESIGN.md](TV-FOCUS-NAV-DESIGN.md)（P0–P4 基建）的**缺陷修复专项**，不推翻其任何定案；
- 实施完成后把本文档状态推进 `已实施`，并按需回填 TV-FOCUS-NAV-DESIGN.md §六/§九 相关行；发版走 RELEASE.md 三件事（用户另行安排，不随本专项自动触发）。
