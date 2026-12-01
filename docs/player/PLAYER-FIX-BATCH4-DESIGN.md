# 播放器问题批次④设计文档（tmp/todo4.md）

> 状态：已实施 ｜ 最后更新：2026-09-20
> 来源：`tmp/todo4.md` 4 项用户反馈。  
> 撰写日期：2026-09-08。所有行号基于当日代码快照，开发时以符号检索为准。

## 问题总览

| # | 问题                    | 根因（一句话）                                                       | 复杂度 | 优先级 |
| - | --------------------- | ------------------------------------------------------------- | --- | --- |
| 1 | 电视页小窗混入壳子底部导航栏        | 全链路无 PiP 模式感知，小窗内容=当前路由原样缩放                                   | 中   | P0  |
| 2 | Exo 内核选择面板误报「MPV 未安装」 | `_mpvUsable()` 只查 APK 安装，漏掉插件中心 files 目录安装路径                  | 低   | P0  |
| 3 | 全屏退出后整个壳子被钉成横屏        | 退出时 `fullMode()` 四向解锁 + 非全屏态重力事件仍会 `landscapeLeftMode()` 锁死横屏 | 中   | P0  |
| 4 | 预加载下一集做 UI 开关（仅点播）    | 功能健在（`DetailController._prefetchNext`），缺 Pref 键 + 三点面板开关      | 低   | P1  |

---

## 问题①：电视页小窗显示壳子底部导航栏

### 1.1 现状与根因

Android PiP 是**系统把整个 Activity 窗口缩进小窗**，小窗里显示什么完全取决于当前 Flutter 渲染树。排查结论：

| 关键事实                                                                          | 位置                                    |
| ----------------------------------------------------------------------------- | ------------------------------------- |
| `enterPip` 仅调 `enterPictureInPictureMode(16:9)`，无 `setSourceRectHint`、无任何模式回调 | `MainActivity.kt:150-170`             |
| Dart 侧 `PipService` 只有 `enterPip()` 一个单向方法，**没有 pip 状态监听**                    | `lib/services/pip_service.dart`       |
| 全代码库无 `onPictureInPictureModeChanged` / `isInPipMode` 消费点                     | 全局检索确认                                |
| 电视页是**壳内 tab**（带 `bottomNavigationBar` 玻璃导航条），PiP 时导航栏一起被缩进小窗                 | `lib/pages/shell/shell_page.dart:177` |
| 详情页是独立 push 路由（无底部导航），且常在全屏路由（纯黑视频页）里进 PiP，所以「看起来正常」                          | `lib/pages/detail/detail_page.dart`   |

即：点播小窗「只显示视频」是巧合（路由形态恰好干净），不是有实现；电视页从内嵌形态进 PiP 必然把壳子 UI 带进小窗。**修的不是电视页，是缺一整层「PiP 模式感知」**。


### 1.2 设计方案（推荐：PiP 专属路由，复用全屏路由模式）

核心思路：系统进入/退出 PiP 时通知 Dart，Dart 在 Navigator 顶推/弹一个**纯黑背景、只渲染播放器视图的 PiP 覆盖路由**——与 `KernelFullscreenPage` 的进出全屏完全同构，视频 surface 换绑逻辑已被全屏模式验证过（`exo_video_view.dart:188-263` `_enterFullScreen`：进路由时内嵌视图 video 换 `SizedBox.expand`，pop 后复位）。

**改动 1：MainActivity.kt 增加 PiP 模式回调**

```kotlin
// MainActivity.kt（configureFlutterEngine 外，override）
override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
    super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
    flutterEngine?.dartExecutor?.binaryMessenger?.let {
        MethodChannel(it, "com.dsplayer/pip").invokeMethod(
            "pipModeChanged", isInPictureInPictureMode)
    }
}
```

**改动 2：`PipService` 增加状态流 + 宿主视图回调槽**

```dart
abstract final class PipService {
  static final RxBool isInPip = false.obs;          // 全局 PiP 状态
  static Widget Function()? pipViewBuilder;         // 进 PiP 前由宿主登记

  // Dart 侧 setMethodCallHandler 接收 'pipModeChanged'：
  // true  → push PipOverlayPage（opaque:true 黑底路由）
  // false → 若栈顶是 PipOverlayPage 则 pop（幂等）
}
```

**改动 3：新增 `lib/pages/pip/pip_overlay_page.dart`**

- `Scaffold(backgroundColor: Colors.black)` + `pipViewBuilder!()` 产物。
- 宿主登记时机：`DetailController.enterPip` / `LiveController.enterPip` 调 `PipService.enterPip()` 前先写 `pipViewBuilder = () => buildKernelView(player, title, scene: ...)`（带各自 scene 与切台/切集回调，不带 sheets/pip 钮/全屏钮——PiP 内不渲染控制层，只保留缓冲指示）。
- 兜底：`pipViewBuilder == null` 时渲染纯黑页（autoPiP 路径也统一走宿主登记，覆盖）。
- pop 幂等：连续两次 `pipModeChanged(false)` 不重复 pop；用户在 PiP 小窗里点系统关闭再返回 app（事件可能不再来）→ `didChangeAppLifecycleState(resumed)` 时也检查并 pop。

**改动 4：autoPiP 路径收口**

`detail_page.dart:69-77` 退后台自动进 PiP 前，同样先登记 `pipViewBuilder`（抽一个 `DetailController.enterPip()` 内部统一登记，外部只调它）。

### 1.3 备选方案（不推荐但记录）

| 方案                     | 做法                                                                     | 否决理由                                            |
| ---------------------- | ---------------------------------------------------------------------- | ----------------------------------------------- |
| B. 全局 flag 裁剪 UI       | `isInPip` 为 true 时 ShellPage 隐藏 bottomNavigationBar、详情/电视页把播放区撑满并藏掉详情体 | 三个页面各自适配，遗漏一处就漏 UI；电视页三列面板等多处 UI 都要处理，改动面比路由方案大 |
| C. `setSourceRectHint` | 原生指定视频区域裁剪                                                             | Flutter 视图坐标传原生复杂，且视频区不铺满窗口时体验差                 |

### 1.4 顺带增强（可选，非本期必做）

`enterPip` 时按 `kernel.videoAspect` 动态 `setAspectRatio`（竖屏剧传 9:16）：通道加 `setAspectRatio(w, h)` 方法，宿主在 `isVertical` 变化时更新。默认维持 16:9 不影响本期范围。

### 1.5 涉及文件

| 文件                                                        | 改动                                         |
| --------------------------------------------------------- | ------------------------------------------ |
| `android/.../MainActivity.kt`                             | +`onPictureInPictureModeChanged` override  |
| `lib/services/pip_service.dart`                           | +`isInPip`、`pipViewBuilder`、Dart 侧 handler |
| `lib/pages/pip/pip_overlay_page.dart`                     | 新增                                         |
| `lib/pages/detail/detail_controller.dart`                 | `enterPip` 统一登记 builder                    |
| `lib/pages/live/live_page.dart`（控制器内联同文件） | 同上                                         |
| `lib/pages/detail/detail_page.dart`                       | autoPiP 路径收口到 controller                   |

### 1.6 验证

1. **改动含 MainActivity.kt（原生）→ 热重载救不了，`run-stop` + `run` 全量重装**（CLAUDE.md 调试流程）。
2. 电视页内嵌形态点顶栏 PiP 钮 → 小窗只有视频，无导航栏；退出 PiP 回内嵌电视，播放不断。
3. 点播页内嵌/全屏两种形态进 PiP 各验一次。
4. autoPiP 开关开 → 详情页退后台 → 小窗只有视频；返回 app 自动 pop 覆盖路由。
5. PiP 中上下滑切台（电视 `onNextEpisode` 挂的是 `nextChannel`）正常换画面。

---

## 问题②：Exo 内核选择面板误报「MPV 未安装」


### 2.1 根因（实锤，非猜测）

项目有**两条 MPV 插件安装路径**，两条检测链路只覆盖了一条：

| 检测方      | 调用链                                                                                                                              | APK 安装 | files 目录安装 | 结果                   |
| -------- | -------------------------------------------------------------------------------------------------------------------------------- | :----: | :--------: | -------------------- |
| 内核切换面板   | `_mpvUsable()` → `KernelPluginManager.isInstalled()` → 原生 `queryNativeLibDir`（查 APK `nativeLibraryDir/libmpv.so`）                |    ✅   |      ❌     | **files 安装被误报「未安装」** |
| 设置-播放页切换 | `_onKernelChanged` → `ensureMpvLoaded()` → **先查 `PluginCenter.detectFilesInstall()`**（`files/plugins/mpv/libmpv.so` 存在即装），再查 APK |    ✅   |      ✅     | 两路都能切                |

`kernel_switch_sheet.dart:156-165`：

```dart
Future<_MpvState> _mpvUsable() async {
  if (PlatformUtils.isDesktop) return const _MpvState(true, null);
  if (!Pref.pluginMpvEnabled) return const _MpvState(false, '已在设置中停用 MPV 插件');
  if (await KernelPluginManager.isInstalled()) return const _MpvState(true, null);  // ← 只查 APK
  return const _MpvState(false, '未安装 MPV 插件');   // ← files 安装的用户撞这里
}
```

用户「从插件中心看到是装了的、设置里也能正确切换」——正是**插件中心 files 导入**（或一键转换后卸载 APK）安装形态。`ensureMpvLoaded()`（`kernel_plugin.dart:90-104`）优先走 `PluginCenter.detectFilesInstall()` 成功加载，所以设置页没问题。

### 2.2 附带发现的同类隐患

1. **`_info` 缓存陈旧**：`mpvPluginInfo()` 成功后缓存 `_info`，仅在插件中心「重新检测」时 `invalidateInfo()`。一键转换（复制 so 到 files → 卸载 APK）后，`isInstalled()` 仍因陈旧缓存返回 true——与 2.1 相反方向的误报（卸了报装了）。
2. **设置页 `_probePlugin`**（`player_tab.dart:275-3`
3. `287`）副标题也用同一 APK 检测，files 安装时显示「未安装 · 仅 Exo 内核」，同样不准。


### 2.3 设计方案：可用性判定收敛到 KernelPluginManager 单点

**改动 1：`KernelPluginManager` 新增权威可用性方法**（与 `ensureMpvLoaded` 同判定序）：

```dart
/// MPV 可用性单点判定（内核面板/设置页统一消费，禁止各自再查）。
/// 判定序与 ensureMpvLoaded 完全一致：桌面恒可用 → 停用开关 →
/// files 目录安装 → APK 安装；原因文案直接可展示。
static Future<({bool usable, String? reason})> mpvAvailability() async {
  if (PlatformUtils.isDesktop) return (usable: true, reason: null);
  if (!Pref.pluginMpvEnabled) return (usable: false, reason: '已在设置中停用 MPV 插件');
  if (await PluginCenter.detectFilesInstall()) return (usable: true, reason: null);
  if (await isInstalled()) return (usable: true, reason: null);
  return (usable: false, reason: '未安装 MPV 插件，可在「插件」页导入插件包');
}
```

**改动 2：`kernel_switch_sheet.dart` 删掉私有 `_mpvUsable()`，改调 `mpvAvailability()`。**

**改动 3：`player_tab.dart` 的 `_probePlugin`/`_pluginSubtitle` 同步改用 `mpvAvailability()`**（副标题顺带能反映 files 安装形态，可显示「已安装（插件中心）」）。

**改动 4：缓存失效钩子补齐**（修 2.2-1）：

| 时机                                   | 动作                                                                                    |
| ------------------------------------ | ------------------------------------------------------------------------------------- |
| `PluginCenter.installFromFile()` 成功后 | `KernelPluginManager.invalidateInfo()`（并排调用，PluginCenter 不反向依赖 kernel_plugin 的话由调用方做） |
| `PluginCenter.uninstall()` 成功后       | 同上                                                                                    |
| `requestUninstallApk()` 成功后          | 同上                                                                                    |
| 插件中心已有「重新检测」                         | 保持现有 `invalidateInfo()`                                                               |

### 2.4 涉及文件

| 文件                                                          | 改动                          |
| ----------------------------------------------------------- | --------------------------- |
| `lib/services/kernel_plugin.dart`                           | +`mpvAvailability()`        |
| `lib/plugin/player_kernel/widgets/kernel_switch_sheet.dart` | 删 `_mpvUsable`，改调新方法        |
| `lib/pages/settings/tabs/player_tab.dart`                   | `_probePlugin` 改调新方法        |
| `lib/services/plugin_center.dart`（或其调用方）                    | 安装/卸载钩子后 `invalidateInfo()` |

### 2.5 验证

1. 插件中心 files 导入插件（不装 APK）→ 播放页内核切换面板：MPV 项**可用**，副标题无「未安装」。
2. 装 APK 插件 → 面板可用；卸载 APK 后点「重新检测」→ 面板不可用（缓存钩子生效）。
3. 停用开关 → 面板显示「已在设置中停用」，非「未安装」。
4. 纯 Exo 环境（从未装过）→ 文案不变。

---

## 问题③：全屏退出后整个壳子被钉成横屏


### 3.1 根因分析（三个叠加缺陷）

**缺陷 A：重力监听器在非全屏态也会把方向锁成横屏（主嫌）**

`player_kernel.dart:301-327` `_onOrientationChanged`（MPV 侧 `mpv_kernel/mpv_kernel.dart:354-394` 同逻辑）：

```dart
case DeviceOrientation.landscapeLeft:
  if (!horizontalScreen && !fs) {
    triggerFullScreen(orientation: orientation, isManualFS: false);  // 横屏自动全屏
  } else {
    landscapeLeftMode();      // ← horizontalScreen=true 时，非全屏也执行！
  }
```

`horizontalScreen` **平板设备默认 true**（`storage_pref.dart:300-308`，判定 `shortestSide >= 600`，雷神/雷电模拟器极易命中）。该分支下：

- 重力监听器随内核创建常驻（`kernelCommonInit`），退出全屏后**依然存活**；
- 用户退出全屏时手机还保持横向姿态（刚看完横屏视频的自然姿势）→ 传感器报 landscape → `landscapeLeftMode()` 把**整个壳子**锁死横屏，导航栏跑到横屏底部——与用户描述完全吻合（iPad 模式）；
- 且此分支不检查系统自动旋转开关。

**缺陷 B：退出全屏恢复成 `fullMode()` 四向解锁**

- `resetScreenRotation()`（`player_kernel.dart:421-427`）：`horizontalScreen ? fullMode() : portraitUpMode()`。
- 退出全屏链路两处消费它：基类 `triggerFullScreen(status:false)`（返回键路径）和 `_enterFullScreen` pop 续体（`exo_video_view.dart:251-259`）。
- `fullMode()` 解锁四向后，若设备物理横放/系统自动旋转开 → 壳子整体转横屏。

**缺陷 C：全屏路由无返回防抖，连续返回会穿透**

`KernelFullscreenPage` 无 `PopScope`：全屏态连按两次返回 = pop 全屏路由 + pop 宿主页，第二次 pop 发生在 `_enterFullScreen` pop 续体（恢复方向/系统栏）完成前，宿主页退出后无人再复位，方向/沉浸残留。`_fsProcessing` 守卫只覆盖 `triggerFullScreen`，**覆盖不到路由 pop 路径**。


### 3.2 设计方案

**改动 1（修 A）：非全屏态禁止重力事件锁横屏**

`_onOrientationChanged` landscape 分支改为：

```dart
case DeviceOrientation.landscapeLeft:
  if (!fs) {
    // 非全屏：只有「横屏自动全屏」语义（!horizontalScreen 且自动旋转开启），
    // 绝不在非全屏态直接锁横屏
    if (!horizontalScreen && checkIsAutoRotate 允许) {
      triggerFullScreen(orientation: orientation, isManualFS: false);
    }
    return;
  }
  landscapeLeftMode();   // 全屏内跟随
```

portraitDown 分支同理（现在也是 `!horizontalScreen` 早退 else 直接 `portraitDownMode()`）。**两个内核都要改**（`player_kernel.dart` 与 `mpv_kernel/mpv_kernel.dart` 是复制的两份）。

**改动 2（修 B）：退出全屏恢复「进全屏前的方向」而非按 horizontalScreen 重算**

`fullscreen.dart` 已有 `_lastOrientation` 记录器（`mpv_kernel/utils/fullscreen.dart:43-50`）。新增：

```dart
// 进全屏前快照当前方向集（portraitUp/fullMode 等），退出全屏时恢复快照，
// 不再经 resetScreenRotation 按 horizontalScreen 分叉
List<DeviceOrientation>? _preFsOrientation;
Future<void> snapshotOrientationForFs() => _preFsOrientation = _lastOrientation;
Future<void>? restoreOrientationAfterFs() { /* 恢复 _preFsOrientation ?? portraitUp */ }
```

接入点：

- `_enterFullScreen`（exo/MPV 两份）：`hideSystemBar()` 前快照；pop 续体 `resetScreenRotation()` 替换为 `restoreOrientationAfterFs()`。
- `triggerFullScreen(status:true/false)`（基类，重力自动进出全屏路径）：进时快照、退时恢复。
- `resetScreenRotation()` 保留给「无快照时的兜底」，兜底值改为 `portraitUpMode()`（手机竖屏壳子的安全默认；horizontalScreen 用户进壳子时 `main.dart:154-158` 已经 fullMode，不依赖播放器恢复）。

**改动 3（修 C）：KernelFullscreenPage 返回防抖**

```dart
// KernelFullscreenPage 加 PopScope(canPop: true, onPopInvokedWithResult: ...)
// 300ms 内第二次 pop 请求吞掉；同时 _enterFullScreen 的 pop 续体执行期间
// （_fullscreenRouteOpen 复位前）忽略新的进/出全屏请求
```

### 3.3 涉及文件

| 文件                                                             | 改动                                                                              |
| -------------------------------------------------------------- | ------------------------------------------------------------------------------- |
| `lib/plugin/player_kernel/player_kernel.dart`                  | `_onOrientationChanged` 非全屏分支门控；`triggerFullScreen`/`resetScreenRotation` 接快照恢复 |
| `lib/plugin/mpv_kernel/mpv_kernel.dart`                   | 同款 `_onOrientationChanged` 同步修                                                  |
| `lib/plugin/mpv_kernel/utils/fullscreen.dart`                  | +`_preFsOrientation` 快照/恢复                                                      |
| `lib/plugin/player_kernel/utils/fullscreen.dart`             | 同款（两份复制实现都要改）                                                                   |
| `lib/plugin/player_kernel/exo_video_view.dart`                 | `_enterFullScreen` 快照/恢复替换                                                      |
| `lib/plugin/mpv_kernel/mpv_video_view.dart`                    | 同款 `_enterFullScreenRoute` 替换                                                   |
| `lib/plugin/player_kernel/widgets/kernel_fullscreen_page.dart` | 返回防抖                                                                            |

### 3.4 验证（重点复现场景）

1. 模拟器（isTablet=true 形态）或平板：进横屏全屏 → 退全屏（全屏按钮/返回键各试）→ 手机保持横持姿势 5s → 壳子**必须仍竖屏**。
2. 全屏中退出后立即旋转手机到横屏：壳子不跟随（非全屏态重力不锁方向）；再进播放页进全屏横屏正常。
3. 全屏态快速连按两次返回：只退全屏不退宿主页，方向/系统栏无残留。
4. `FullScreenMode` 各档（auto/none/gravity/vertical/ratio）+ 竖屏短剧（isVertical=true）回归：竖屏全屏不误转横屏。
5. `flutter test --no-pub`：已有 54 用例零回归。

---

## 问题④：预加载下一集现状 + 三点菜单开关

### 4.1 功能现状排查结论（功能健在，且一直在生效）

| 项    | 结论                                                                                                 |
| ---- | -------------------------------------------------------------------------------------------------- |
| 实现位置 | `lib/pages/detail/detail_controller.dart:215-244` `_prefetchNext()`                                |
| 触发时机 | 本集开播成功后 fire-and-forget：直链播放（:386）、jx 解析成功（:467）、嗅探兜底成功（:493）三处 `unawaited(_prefetchNext())`       |
| 预取内容 | **仅「解析接口预请求」**：调 `resolver.resolve(下一集 url)` 拿直链缓存（20s 超时），**不含视频数据预缓冲**                           |
| 命中逻辑 | `playEpisode` 里 `_prefetchKey == '$line:$episode'` 命中则跳过解析接口（:273-285），省的是**解析等待**（弱源 1-20s），非起播等待 |
| 能力边界 | 嗅探型结果（parse=1 页面地址）不缓存（要开 WebView 后台做不了）；换源/换线路时缓存清空（:917-918）                                     |
| 电视场景 | `LiveController` **完全没有预取逻辑**，`switchChannel` 直连播放——电视天然无此功能，符合用户预期                                |
| UI   | **无任何 UI 与开关**，无条件开启——这就是「记得有但没做到 UI 里」的原因                                                         |

### 4.2 设计方案

**改动 1：新增 Pref 键**（`storage_key.dart` + `storage_pref.dart`）

```dart
static const String preloadNextEpisode = 'preloadNextEpisode';
// 默认 true：保持现状行为（老用户无感）
static bool get preloadNextEpisode =>
    _setting.get(SettingBoxKey.preloadNextEpisode, defaultValue: true);
```

**改动 2：`_prefetchNext()` 入口加守卫**（收口在函数内，三个调用点不动）

```dart
Future<void> _prefetchNext() async {
  if (!Pref.preloadNextEpisode) return;   // 开关关闭：不预取，也自然不命中
  ...
}
```

已缓存的 `_prefetched` 在开关切换后保留是**无害**的（下一集真切过去直接用，反而省一次解析），不做清除。

**改动 3：三点总面板加开关项**（`player_settings_sheet.dart` `_settingsList`）

- 位置：「片源」节，紧跟「重载视频」之后；
- 形态：`SwitchListTile`，`leading: Icon(Icons.skip_next_outlined)`，标题「预加载下一集」，副标题「提前解析下一集地址，切集免等待（仅直链源生效）」；
- 写回：`GStorage.setting.put(SettingBoxKey.preloadNextEpisode, v)` + `setState`，与同面板「海量弹幕」等开关同模式；
- **电视不显示**：三点面板只在详情页注入（`live_page.dart` 的 `buildKernelView` 不传 `sheets`，顶栏三点钮在电视场景本就不渲染），无需额外处理——天然满足「只在点播生效」。

### 4.3 涉及文件

| 文件                                                    | 改动                   |
| ----------------------------------------------------- | -------------------- |
| `lib/utils/storage_key.dart` / `storage_pref.dart`    | +键与 getter           |
| `lib/pages/detail/detail_controller.dart`             | `_prefetchNext` 入口守卫 |
| `lib/pages/detail/widgets/player_settings_sheet.dart` | 三点面板开关项              |

### 4.4 验证

1. 开关开：播直链源第 1 集 → logcat/debugPrint 确认发起下一集 resolve；切到第 2 集明显快于关开关时（或命中 log）。
2. 开关关：确认无预取请求（`flutter run` 控制台 / 抓 T4 请求），切集走正常解析。
3. 嗅探型源（parse=1）开启开关：切集行为与以前一致（预取静默跳过，不报错）。
4. 电视页：确认无三点面板、行为无任何变化。
5. 默认值 true：卸载重装后开关默认开（现状无感迁移）。

---

## 开发顺序与工作量建议

| 序 | 问题      | 预估    | 依赖/风险                                        |
| - | ------- | ----- | -------------------------------------------- |
| 1 | ②内核检测收敛 | 半天内   | 纯 Dart，无风险，先做先止血                             |
| 2 | ④预加载开关  | 半天内   | 纯 Dart，无风险                                   |
| 3 | ③方向钉死   | 1 天   | 两内核双份逻辑要同步改，回归面是全屏链路，建议单独提交并真机全场景验证          |
| 4 | ①PiP 感知 | 1-2 天 | 唯一动原生的项（MainActivity.kt），必须全量重装调试；建议最后做、独立提交 |

## 通用注意事项（开发时）

- **material_ui fork 铁律**：新 UI（PiP 覆盖页/开关项）import `material_ui`，`Theme.of` 不可用 flutter/material 直连。
- ③的两个 `_onOrientationChanged`、两份 `fullscreen.dart` 是复制关系，**改动必须镜像同步**，漏一份就是「Exo 修了 MPV 还坏」。
- ①涉及原生：调试走 `dev.ps1` 全量重装流程，禁用热重载验证原生改动；出包验证用 debug 包（`com.dsplayer.ds_player.debug`），`am start` 带 `.debug` 后缀。
- 每项改动后：`flutter analyze --no-pub` 0 error → `flutter test --no-pub` 54 用例零回归 → 真机验证。
