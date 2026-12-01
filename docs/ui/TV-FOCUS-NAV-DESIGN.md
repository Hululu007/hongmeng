# TV / 盒子形态：焦点导航与遥控设计（下阶段开发指南）

> 状态：已实施（P0–P4 落地；2026-09-26/27 于当贝 MAX1 真机验收——壳级导航反转定稿见 §十三、焦点六问题集中整改 `3be8d2b`；随 v0.7.0 发版（2026-09-28）；播放器遥控另见 PLAYER-REMOTE-KEYMAP.md） ｜ 最后更新：2026-10-01 ｜ 关联代码：lib/utils/platform_utils.dart、lib/models/common/ui_form.dart、lib/utils/wide_layout.dart、lib/utils/tv_keys.dart、lib/pages/common/focus/、lib/pages/shell/shell_page.dart、lib/plugin/player_kernel/utils/fullscreen.dart、android/app/src/main/AndroidManifest.xml
> 背景：[COMPETITIVE-GAP-ANALYSIS.md](COMPETITIVE-GAP-ANALYSIS.md) §四 差距 ①（对照 FongMi/TV 的 leanback 变体：10.4k Java + 5.5k XML 的 D-pad 焦点体系）
> 本文是**开发指南**：现状 → 形态判定 → Flutter 焦点体系 → 组件层设计 → 逐页改造 → 原生侧改动 → 键位表 → 验收 → 分阶段计划 → 风险与暂停条件。

---

## 一、现状（2026-09-21 实读，2026-09-24 复核）

| 事实 | 证据 |
|---|---|
| **焦点导航基础设施为零** | 全仓仅 3 个文件用 `FocusNode`（`clearable_text_field.dart`、`service_sheets.dart`、`search_source_sheet.dart`），都是输入框/弹层用途，**无任何方向导航、无焦点视觉、无键位映射** |
| 无 TV 形态判定 | `lib/utils/platform_utils.dart` 只有 `isDesktop` / `isMobile` / `isEmulator`；无 `isTv` / `FormFactor`，无 `UI_MODE_TYPE_TELEVISION` 判定 |
| 原生侧无 TV 声明 | `android/app/src/main/AndroidManifest.xml` 无 `android.software.leanback` uses-feature、无 `LEANBACK_LAUNCHER`、无 `android:banner` |
| **方向不锁定，唯一方向控制在播放器全屏** | 全仓仅 `lib/plugin/player_kernel/utils/fullscreen.dart` 调 `setPreferredOrientations`；Manifest 无 `screenOrientation`，手机当前跟随传感器旋转——「竖屏/横屏模式」是首个把 app 方向管起来的机制（见 §3.1） |
| 播放器控制栏是触摸优先 | `kernel_control_layer.dart` 以手势为主（单击显隐、双击分区、上下滑切集），无 D-pad 语义 |
| 已有可复用的自动化通道 | `lib/services/debug_automation.dart` + `UiActions`（按语义 id 驱动，禁坐标）——**TV 键位验收可直接复用这套** |

**结论**：这不是"给现有页面加几个焦点框"，而是要**补一层输入与焦点体系**（focus layer），再让各页接上；同时按 §三的界面模式机制把「布局形态 + 屏幕方向」整体管起来。

## 二、目标与非目标

**交付形态（2026-09-24 用户定案）**：手机/TV **一体包**（同一 APK 双形态，不拆 flavor）——软件 UI 整分**竖屏模式与横屏模式**两种：**手机自动识别默认竖屏模式，TV 自动识别默认横屏模式**；设置里可手动调整，**让手机也能切到横屏模式预览 TV 同构 UI，方便调试**。

**目标**：在同一套 Flutter 代码里支持上述双模式与**遥控器优先**的电视/盒子形态——D-pad 方向导航可用、OK/返回/菜单语义正确、焦点可见且移动跟手、大屏布局不浪费空间。

**非目标（明确排除）**：
- 不做第二套 UI 实现（对照 FongMi 的 `mobile`/`leanback` 双份 UI，我们走**一套 UI + 形态自适应**，与既有 `Bp` 断点体系一致）。
- **不违反「桌面最小化冻结条款」**：TV 是**新形态**（遥控输入 + 大屏 + 无触摸），不属于桌面；禁止把 TV 逻辑塞进 `isDesktop` 分支，应为独立的 `isTv` 判定；界面模式设置项在桌面隐藏（桌面恒横窗口，不锁方向、不加戏）。
- 不引入 TV 专用第三方包（Flutter TV 生态的包多已停更；用 SDK 自带的焦点体系）。

## 三、界面模式与形态判定（两个正交维度，勿搅在一起）

- **界面模式 `UiForm`（用户可调，决定布局形态与屏幕方向）**：`auto`（默认，跟随设备）/ `portrait`（竖屏模式）/ `landscape`（横屏模式）。
- **设备形态 `FormFactor`（系统判定，决定输入方式与 TV 专属行为）**：`phone` / `tablet` / `tv` / `desktop`。

**正交性**：手机切横屏模式 = 横向布局 + 锁横屏方向，但**触摸输入不变、不等于 `isTv`**（焦点体系仍由 TV 判定驱动，触摸设备上焦点框可有但不抢触摸）；反之 TV 恒横屏模式。把两者搅在一起会导致「手机横屏调试时 D-pad 行为被误开启」或「TV 布局绑定到错误的输入假设」。

**auto 档解析（唯一自动来源）**——`Platform.isAndroid` 前提下，TV 判定优先级（任一命中即 TV）：

1. **原生信号（最准）**：`UiModeManager.getCurrentModeType() == UI_MODE_TYPE_TELEVISION`，经 MethodChannel 暴露；
2. **输入信号**：`HardwareKeyboard.instance` 中不存在触摸能力、但存在方向键（盒子/电视遥控常见 DPAD）；
3. **兜底**：屏幕最短边 ≥ `Bp.desktop`（1100）× 0.5 且无触摸（防误判：**不用屏幕尺寸单独判定**，投屏到大屏的手机不能被当 TV）。

auto 解析表：TV → 横屏模式；手机/平板 → 竖屏模式；桌面 → 不适用（设置项隐藏）。

落地：`lib/utils/platform_utils.dart` 增 `static bool isTv`（带缓存）+ `FormFactor` 枚举作为设备形态唯一来源——现有 `isDesktop` 保留但内部改走 `FormFactor`，避免多处判定漂移；`lib/utils/storage_pref.dart` 增 `Pref.uiForm`（默认 `auto`）。

### 3.1 方向锁定联动（界面模式 → SystemChrome）

生效点：启动时 + 设置页改值时立即生效，`SystemChrome.setPreferredOrientations`：

| 界面模式 | 方向锁 | 说明 |
|---|---|---|
| 竖屏模式 | `[portraitUp]` | 手机默认形态；现状 app 不锁方向（§一），这是首个方向管理点 |
| 横屏模式 | `[landscapeLeft, landscapeRight]` | TV 形态 + 手机调试预览 |
| 桌面 | 不调用 | 桌面无方向概念 |

**与播放器全屏的叠加规则**：播放器全屏已有独立方向控制（`fullscreen.dart` 的 `_landscape()/_portrait()`），全屏期间它接管；**退出全屏的恢复逻辑必须回到界面模式对应方向**——现状 `_portrait()` 写死竖屏，横屏模式（TV/调试）下退全屏会被错误拉回竖屏，实施 P0 时按模式方向改此恢复基准，勿在调用点各写一份。

### 3.2 布局联动（横屏模式 ≠ 自动触发宽屏断点——实锤）

**主流手机横屏 logical 宽约 780–880dp，普遍达不到壳页 Rail 断点 `Bp.tablet`（900）**（例：1080×2400 / dpr≈2.75 → 横屏宽 ≈873dp；16:9 老机型 ≈698dp）。只锁方向不切布局的话，手机切横屏模式看到的是「竖屏 UI 横过来摆」，不是 TV 同构的横向 UI——与用户调试诉求不符。

因此**横屏模式必须显式强制宽屏布局分支**：壳页等布局判定从 `width > Bp.tablet` 收敛为一个 getter（如 `isWideLayout` = `width > Bp.tablet || uiForm == landscape`），各页勿散写；TV 宽度恒 >900 天然命中宽屏分支，无需特判。竖屏模式**不反向收紧**（平板竖屏 ~800dp 仍走 phone 档网格，与现状一致）。

### 3.3 设置入口

设置 → 外观（`lib/pages/settings/tabs/appearance_tab.dart`）主题模式节下方增「**界面模式**」：跟随设备（默认）/ 竖屏 / 横屏三选；切换立即生效（方向锁 + 布局重建）。TV 上该节隐藏（auto 恒横屏，物理横屏设备选竖屏无意义）；桌面隐藏。

## 四、Flutter 焦点体系要点（版本约束 3.47.2）

| 需求 | API | 备注 |
|---|---|---|
| 焦点节点 | `FocusNode`（`canRequestFocus` / `onFocusChange` / `skipTraversal`） | 一卡一 node 成本高 → **卡片用 `Focus`（widget 形态，内部自建 node）**，列表项建议 `FocusTraversalGroup` + 显式 node 复用 |
| 分区 | `FocusScope`（左栏/内容/底栏/弹层各一） | 弹层必须**独立 FocusScope + autofocus**，形成焦点陷阱 |
| 方向策略 | `FocusTraversalGroup(policy: …)`；`ReadingOrderTraversalPolicy`（默认）/ `WidgetOrderTraversalPolicy` | **实施修正（2026-09-24）**：SDK 默认策略已 mixin `DirectionalFocusTraversalPolicyMixin`，其方向查找是几何实现——上下优先「与焦点列 band 相交 + 垂直最近」（即列记忆）、出 band 退化中心线最近、左右沿行，并内置同轴 Scrollable 过滤（网格上移自然滚出网格到工具行）。**P0 不再自写 `DsGridTraversalPolicy`**，直接用默认策略；P1 实测网格若出现列记忆偏差再补自定义 |
| 键位 | `Shortcuts` + `Actions`（推荐）或 `Focus.onKeyEvent` | **实施确认（2026-09-24）**：`WidgetsApp._defaultShortcuts`（Android 非 web 平台）已内建 arrow→`DirectionalFocusIntent`、select/enter/gameButtonA→`ActivateIntent`、escape→`DismissIntent`——方向移动与 OK 激活的默认通路开箱即用，P0 的 `DsFocusable` 只需显式补一层 Shortcuts 保证包装非交互内容时 OK 语义成立 |
| 高亮策略 | `FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional` | TV 上若用 `automatic`，纯键盘环境下高亮会时有时无；已在 `PlatformUtils.initFormFactor` 判定 TV 后设置，触摸形态保持默认（红线 8） |
| 焦点恢复 | `FocusScope.of(context).requestFocus(node)` / `previousFocus` | 弹层关闭后必须回到打开它的控件（否则焦点丢失，D-pad 无响应） |
| 焦点遍历顺序 | `FocusTraversalOrder(order: NumericFocusOrder(n))` | 跨分区（左栏→内容）时用 |

**自定义网格策略草案**（原草案，暂缓——SDK 几何方向查找已覆盖列记忆语义，见上表实施修正；P1 实测偏差再启用）

```
class DsGridTraversalPolicy extends FocusTraversalPolicy {
  // 上下移动时优先找到"同列"的下一个卡片：按 (行,列) 几何计算而非 widget 顺序
  // 找不到同列则退化为最近几何项（ReadingOrder 兜底）
  // 行内左右直接沿用 ReadingOrder
}
```
> 实现要点：策略需读取焦点节点的 `Rect`（`node.context` 的 `RenderBox`），用几何而非 index 计算——因为网格列数随 `Bp` 变化，index 会错位。

## 五、组件层设计（新增 `lib/pages/common/focus/`）

| 组件 | 职责 | 视觉规格（TV 形态） |
|---|---|---|
| `DsFocusable` | 包装任意子 widget，提供焦点态 + 焦点框 + 点击/OK 触发 | 焦点态：`scale 1.06`（`Motion.fast`）+ 2px 主色描边 + `cardShadow` 加强；与 `_PressableCard` 的按压态**互斥**（TV 无按压） |
| `DsFocusScope` | 分区包装（内容区/侧栏/弹层），含 `autofocus` 与 `onExit` 方向回调 | 无视觉 |
| `DsFocusGrid` | 网格容器：接 `FocusTraversalGroup(policy: DsGridTraversalPolicy)` | 与 `VodGridSliver` 组合，不复制布局逻辑 |
| `DsFocusList` | 纵向列表：上下移动、左右交还给上层分区 | 行焦点态：整行主色 8% 底 + 左侧 3px 主色指示条 |
| `TvKeys`（`lib/utils/tv_keys.dart`） | 键位映射（见 §七）+ 全局 `Shortcuts` 表 | — |
| `DsSnackbar`/Toast | TV 上 toast 需更久（无触摸可关闭） | 时长 ×1.5 |

**焦点视觉原则**：焦点必须**一眼可见且不依赖颜色**（色盲/低对比电视）——描边 + 缩放 + 阴影三重表达；夜场令牌下描边用 `AppColors.resolvePrimary`。

## 六、逐页改造清单

| 页面 | 改造要点 |
|---|---|
| **壳 `shell_page`** | TV/横屏形态下底栏 → **左侧竖向 Rail**（复用壳页既有 Rail 形态——实际断点是 `width > Bp.tablet`（900，`shell_page.dart` 的 `isDesktop` getter），非 `Bp.desktop`；TV 与横屏模式天然命中（§3.2），焦点分区独立）；进入任何 tab 后焦点落在**第一个可交互项**（首页=轮播或首卡） |
| **首页** | 轮播：左右切换、OK 进详情、**焦点在轮播时不抢方向键**（用 `FocusScope` 包住）；横滑行与网格走 `DsFocusGrid`；「换一批」等工具钮加进遍历顺序 |
| **点播** | 头部动作行（筛选/布局/搜索/⚡/推送/收藏/历史）在 TV 上以**焦点顺序 = 视觉顺序**遍历；筛选弹层内 chips 网格化 |
| **详情** | 内嵌播放器区（OK=播放）、选集网格 `DsFocusGrid`（此处列记忆最关键）、工具行（分页/倒序/布局）在网格**上方**、焦点从网格上移即到工具行 |
| **播放器控制栏** | D-pad 语义（**TV 核心体验**）：← → 在控制栏按钮间移动（不同时 seek）；**长按** ← → 连续快退/快进；↑ ↓ 切集/切台（与手机上下滑一致）；OK = 播放/暂停（控制栏隐藏时 OK 唤出）；MENU/三点 = 更多面板；BACK = 退全屏 → 再按退出播放。控制层显示时长在 TV 上延至 **8s**（电视 D-pad 反应慢） |
| **电视** | 三列（分组 160 / 频道 240 / 换线）在 TV 上**天然适合 D-pad**：← → 切列，↑ ↓ 切项，OK 选中；焦点列高亮（列标题 + 24% 底） |
| **设置** | 六 tab 用 `FocusTraversalOrder` 固定顺序；表单行内开关/滑条支持 ← → 调值（滑条）与 OK 切换（开关）；输入框在 TV 上需屏幕键盘方案（见 §八） |
| **搜索** | TV 上输入是难点：优先方案=**调起系统 IME**（`TextInput` 在 TV 上多数盒子可用）；兜底=应用内九宫格键盘（后置）；热搜/历史 chip 网格可直接选词 |
| **音乐/阅读器** | 音乐：控制排 D-pad 遍历 + OK；播放列表弹层焦点陷阱；阅读器：← → 翻章、OK 唤出上下栏（与沉浸态一致） |
| **全局** | 所有 `showModalBottomSheet`/`showDialog` **必须**：①独立 `FocusScope` + `autofocus` 首个可交互项；②关闭后焦点回到打开者；③BACK 关闭弹层而非退页面（已由 `main._onBack` 的 backHandler 通道承接，TV 下需确保优先级正确） |

## 七、键位映射表（Android TV 遥控 → Flutter → 语义）

| 遥控键 | Android KeyCode | Flutter `LogicalKeyboardKey` | 全局语义 | 播放器内语义 |
|---|---|---|---|---|
| 上 | `KEYCODE_DPAD_UP` (19) | `arrowUp` | 焦点上移 | 切上一集 / 上一台 |
| 下 | `KEYCODE_DPAD_DOWN` (20) | `arrowDown` | 焦点下移 | 切下一集 / 下一台 |
| 左 | `KEYCODE_DPAD_LEFT` (21) | `arrowLeft` | 焦点左移 | 焦点左移（**长按**=连续快退） |
| 右 | `KEYCODE_DPAD_RIGHT` (22) | `arrowRight` | 焦点右移 | 焦点右移（**长按**=连续快进） |
| OK | `KEYCODE_DPAD_CENTER` (23) / `KEYCODE_ENTER` (66) | `select` / `enter` / `gameButtonA`（盒子差异，**三者都要处理**） | 触发焦点项 | 播放/暂停（控制栏隐藏时唤起控制栏） |
| 返回 | `KEYCODE_BACK` (4) | `escape` / `goBack` / `browserBack` | 弹层关→页面退→tab 归位 | 退全屏 → 退出播放 |
| 菜单 | `KEYCODE_MENU` (82) | `contextMenu` / `F10` | 打开当前页上下文面板 | 打开「更多」三点面板 |
| 播放/暂停 | `KEYCODE_MEDIA_PLAY_PAUSE` (85) | `mediaPlayPause` | — | 播放/暂停（同 OK） |
| 快进/快退 | `KEYCODE_MEDIA_FAST_FORWARD` (90) / `REWIND` (89) | `mediaFastForward` / `mediaRewind` | — | 快进/快退（长按连续） |
| 音量（系统接管，不处理） | — | — | — | — |

**两处必须实测的坑**：
1. **盒子差异**：部分盒子 OK 键发 `select`，部分是 `enter`，少数发 `gameButtonA`；**一律三者同义处理**，不要只判一个。
2. **长按判定**：Flutter 的 `KeyRepeatEvent` 在部分 ROM 上不发/延迟大——长按连续进退要**自己计时**（按下 400ms 后进入连续模式，每 200ms 步进一次），不要依赖 `KeyRepeatEvent`。

## 八、原生侧改动（Android）

1. `AndroidManifest.xml`：
   - `<uses-feature android:name="android.software.leanback" android:required="false" />`（`required=false` 保证手机可装同一 APK）；
   - `<uses-feature android:name="android.hardware.touchscreen" android:required="false" />`；
   - 主 Activity 增 `android:banner="@drawable/tv_banner"`（TV 启动器需要 320×180 banner）；
   - **可选**：额外声明 `LEANBACK_LAUNCHER` category 使盒子启动器可见（与手机 `LAUNCHER` 并存；确认不影响现有安装与 `am start` 调试口令）。
2. `MainActivity`：
   - **确保 `onKeyDown`/`dispatchKeyEvent` 不拦截 DPAD/OK/BACK**（交给 Flutter）；如既有拦截（如返回键处理）需按 TV 语义放行；
   - `UiModeManager` 判定经 MethodChannel 暴露给 Dart（§三 auto 档解析）。
3. **不改** targetSdk（28 钉点勿动）、不动 gradle 环境性配置。
4. 若需 TV 专用的 `LEANBACK_LAUNCHER` 图标/banner：`android/app/src/main/res/drawable-*/tv_banner.png`（320×180，进 git 之前先按 `docs/infra/APK-SIZE-20MB.md` 的体积口径确认可接受）。

## 九、验收方法（无电视也能验）

**模拟器/真机模拟遥控**（`adb shell input keyevent`，与 `UiActions` 互补：键位验输入层，id 验业务层）：

```bash
export PATH="/f/flutter-3.47.2/bin:$PATH"; unset PUB_HOSTED_URL FLUTTER_STORAGE_BASE_URL
ADB=adb
$ADB -s <serial> shell input keyevent 20   # 下
$ADB -s <serial> shell input keyevent 22   # 右
$ADB -s <serial> shell input keyevent 23   # OK
$ADB -s <serial> shell input keyevent 4    # 返回
$ADB -s <serial> shell input keyevent 82   # 菜单
```
- **雷电模拟器**可映射键盘方向键（设置→按键映射），是零硬件验证 D-pad 的最快路径；
- **手机上切「界面模式 → 横屏」即可秒级预览 TV 同构的横向 UI**（§三，2026-09-24 由用户需求定案为正式设置项，不再需要调试用假 TV 开关）+ `dev.ps1 reload`；注意横屏模式 ≠ `isTv`——布局与方向已切，但焦点/D-pad 行为仍需模拟器键映射或 `input keyevent` 验证。

**验收清单（每页）**：①进入页面后焦点自动落在合理位置；②全部可交互项都能靠 D-pad 到达（含滚动区外的工具钮）；③焦点不丢（弹层关后回到打开者）；④BACK 语义正确（弹层→页面→tab）；⑤TV 布局无横向浪费（内容区宽度、卡片列数按 `Bp`）；⑥播放器内六种遥控语义全部可用。

**自动化**：新增 `UiActions` scope `tv`（如 `tv.focus.next/prev/left/right`、`tv.enter`、`tv.back`），把"焦点移动"也变成可按 id 驱动的语义——否则 TV 体验无法进回归脚本。

## 十、分阶段计划

| 阶段 | 内容 | 交付判据 |
|---|---|---|
| **P0 基建（✅ 2026-09-24 完成）** | `isTv` + `FormFactor` 判定；**`UiForm` 界面模式（auto/portrait/landscape）+ 方向锁定 + `isWideLayout` 布局收敛 + 外观 tab 设置项（§三/§3.1/§3.2/§3.3）+ 播放器退全屏方向恢复按模式走**；`lib/utils/tv_keys.dart` 键位表；`DsFocusable` / `DsFocusScope` 焦点视觉；`FocusManager.highlightStrategy` 设定 | ✅ 雷电模拟器实测：外观 tab「界面模式」切横屏 → 方向锁横（SurfaceOrientation 1）+ 壳变左侧 Rail，切回竖屏完全复原；D-pad/`tv.*` UiActions 语义驱动可消费（焦点系统工作）；`flutter analyze` 0 issue、全量 test 788 用例全绿（含新增 11 例） |
| **P1 骨架页** | 壳（左侧 Rail + 分区）、首页、点播、列表网格 `DsFocusGrid`（列记忆） | 三页全 D-pad 可达；焦点不丢。**已登记：横屏/TV 矮高度（540dp）下壳 Rail 8 项溢出 132px（模拟器实测），P1 需做 Rail 高度自适应（滚动或收拢，勿擅自删减项——TV 信息架构待用户拍板）** |
| **P2 详情与播放器** | 详情（选集网格 + 工具行）、播放器控制栏六语义 + 长按连续进退 + TV 控制层显示时长 | 遥控能完成「进详情→选集→播放→切集→退全屏→退出」全链路 |
| **P3 其余页** | 电视三列、设置（滑条 ←→ 调值）、搜索输入方案、音乐/阅读器、弹层焦点陷阱全覆盖 | ✅ 2026-09-24 落地：showAppSheet 统一入口接 DsFocusScope 焦点陷阱（关闭回焦由 ModalRoute.restoreFocus 自带）；电视页矮视口适配（播放器区固定 340 溢出 56px 实锤 → 占可用高 55%）、三列 D-pad 实测全通（↑↓ 切项/OK 选台/列表跟随，原生 focusable + SDK 几何遍历免费获得）；小说阅读器 ←→ 翻章/OK 唤出上下栏/↑↓ 滚动；设置滑条（Slider 原生焦点调值）/搜索 IME/音乐控制排免费获得无代码增量；漫画阅读器键位登记待后续 |
| **P4 原生与发布** | Manifest/banner/UiModeManager、**同一 APK 一体包交付（手机+TV 共用，leanback `required=false` 保手机可装，不拆 flavor）**、TV 真机（盒子）验收、文档回填 | ✅ 2026-09-24 代码落地并 debug 包验证：leanback/touchscreen `required=false` + tv_banner（纯 XML 零体积）+ LEANBACK_LAUNCHER 并存、isTvMode（UiModeManager）原生信号接通、确认无按键拦截；aapt 核对 APK Manifest 四项全在、构建/冷启动/横屏运行 0 异常；**盒子真机验收已于 2026-09-26/27 完成（当贝 MAX1 入列 `773f9db`、焦点六问题整改 `3be8d2b`、壳级导航定稿 `5e767d0`）；随 v0.7.0 发版（2026-09-28）** |

**与既有排期的关系**：TV 形态与 [UI-POLISH-IMPLEMENTATION-PROMPT.md](UI-POLISH-IMPLEMENTATION-PROMPT.md) 的 UI 落地**并行不冲突**，但**同一页不要同时改**——建议 UI 落地先过 批次 0–2（基建 + 壳/首页/列表/详情），TV 形态从 P0 基建起跟进，避免同文件反复改。

## 十一、风险与暂停条件

**风险**
1. **焦点抖动**：TV 上图片大、布局重，焦点移动若触发 relayout 会跟手变差 → 焦点态只用 `transform`/`BoxShadow`（不改变布局尺寸）。
2. **盒子碎片化**：不同 ROM 的键位与 `KeyRepeatEvent` 行为不一 → 键位映射必须**多键同义 + 自行计时**（§七）。
3. **输入法**：部分盒子无可用 IME，搜索页可能需自建键盘（成本最高的单点）→ P3 先做系统 IME 方案，实测不可行再评估。
4. **性能**：TV 分辨率高（1080p/4K），图片解码与内存压力大于手机 → 复用 `VOD-PERF-OPT-DESIGN` 的管线结论，TV 档单独设缓存上限。
5. **形态判定误伤**：投屏/大屏手机被误判为 TV 会导致交互错乱 → 判定必须包含"无触摸"信号（§三）。

**已定案（2026-09-24 用户拍板）**
- ~~是否要为 TV 单独出一份产物~~ → **同一 APK 一体包**（手机/TV 共用，leanback `required="false"` 保手机可装）；**UI 整分竖屏/横屏双模式**，手机 auto 默认竖屏、TV auto 默认横屏，设置可手动切换（手机切横屏用于调试预览，见 §三）。

**仍需用户拍板**
- 是否接受在设置页为 TV 增加专属项（控制层显示时长、焦点框粗细等）；
- 搜索输入自建键盘是否纳入本期（成本最高的单点）；
- 电视端是否要独立的信息架构（例如首页板块删减），还是与手机同构。

## 十二、参考

- 对照实现：`<FongMi-TV>`（FongMi/TV）——`app/src/leanback/` 的 activity 布局与 `ui/` 目录可作 D-pad 交互的参考样本（**只读参考，不拷贝代码**）。
- 仓库内相关：`docs/ui/UI-POLISH-IMPLEMENTATION-PROMPT.md`（批次 0 的 `Bp` 断点基建是 TV P0 的前置）、`lib/services/ui_actions.dart`（TV 验收的语义 id 基座）、`lib/utils/platform_utils.dart`（形态判定落点）。

## 十三、壳级导航交互定稿（2026-09-26 当贝 MAX1 真机反转，与上文冲突处以此为准）

用户真机实测否决了「跨分区双向导航」（§六早期设计：内容区最左按左回 Rail），四项定稿全部落地并真机验收：

| 交互 | 定稿行为 |
|---|---|
| Rail 上下 | 域内**线性循环**（端点回绕：末项「设置」再按下回「首页」）；冷启动焦点在 Rail 首项（动态适配首页开关） |
| Rail / 侧栏按右 | **不进内容区**（2026-09-27 用户拍板二次修订：没点确认键不该获得对应页面的焦点——进入唯一通道 = OK 激活 Rail/侧栏项） |
| OK（Rail/侧栏项） | 切到对应页面 + **焦点确定性落该页第一个可聚焦元素**（设置页同款；「焦点去哪儿」不可预期即缺陷） |
| 内容区方向键 | **困域**：上下左右只在内容区内移动，到边界即停；按左**不再**逃回 Rail |
| 返回键分层 | 焦点在内容区 = 焦点交回 Rail「当前 tab 对应项」（非首项）；焦点在 Rail = 双击退出（首次 toast「再按一次返回键退出」，2s 内再按走服务清算后 pop） |
| 焦点视觉色 | 全局统一 `AppColors.focusRing`（DsFocusable 描边/光晕/底衬/徽章 + 主题层六类按钮 focusOverlay/focusSide 同源）；默认跟随主题色，外观页「遥控焦点色」可覆盖为调色板固定色（`Pref.tvFocusColor`，-1=跟随；UiActions `appearance.focuscolor.<0..28>`） |

### 实现铁律（真机实锤，勿回退）

- **分区级方向键语义必须挂 `Focus.onKeyEvent`，不能依赖 `DsFocusScope.onBoundary`**：焦点项的 `DsFocusable` 自带 `DirectionalFocusIntent` Action（fallback 转发 SDK 几何移动），方向键在焦点项层就被消费，scope 级 Actions **永远收不到边界事件**——首版把 Rail 循环写在 onBoundary 里真机完全不生效。壳 Rail 的拦截器 = `shell_page._onRailKey`（`_railScope` 容器 Focus.onKeyEvent），与播放器控制栏 `_moveFocusLinearly` 同构。
- 线性回绕工具 = `lib/pages/common/focus/focus_wrap.dart` 的 `moveFocusWrapInScope`（traversalDescendants 线性序 + Dart `%` 非负回绕）。
- 返回键从内容区回 Rail 的落点靠 `_railNodes`（nav id → 持久 FocusNode 表，Rail 项 `DsFocusable.focusNode` 注入），保证「在点播页按返回，焦点回『点播』钮」。
- PopScope 现挂壳 build 公共层（TV `_buildDesktop` 分支此前**无任何返回拦截**，遥控返回直接退 app——2026-09-26 用户实锤后修复）。

### 真机验收记录（TV 盒子，debug 包）

Rail 10 次下键回绕到首项 ✓；OK 进点播后按左 3 次+下 1 次焦点始终在内容区 ✓；返回键焦点精确落 Rail「点播」项 ✓；返回 toast + 双击（delta=1980ms）退出清算、前台回桌面 ✓；外观页切「森野晨绿」后 Rail 焦点框全局变绿、切回「跟随主题」恢复 ✓。~~遗留观察项：分类 chip 行（「推荐」等选中态主色底）叠加 focusOverlay 后焦点不可辨，待统一 chip 焦点视觉~~（已于 2026-09-27 修复：`b39493a` chips/头部按钮焦点色描边补齐 + `c4bf2ee` 外观页主题配色 tab）。
