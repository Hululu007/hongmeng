# PC 端原生库插件拆包 + MDK 缺省内核设计

> 状态：已实施 ｜ 最后更新：2026-10-10 ｜ 关联代码：lib/services/kernel_plugin.dart + lib/services/qjs_plugin/qjs_plugin_manager.dart + third_party/media_kit_libs_windows_video/ + windows/CMakeLists.txt + plugins/qjs-win/ + plugins/mpv-win/

## §〇 实施结论（2026-10-10 P0-P3 全量落地，与设计的四处偏差）

1. **MPV 加载弃 SetDllDirectoryW（§6.1 方案 b）改 `MediaKit.ensureInitialized(libmpv:)` 显式路径直载**：
   fork 的 `NativeLibrary.ensureInitialized` 原生支持 libmpv 参数与 `LIBMPV_LIBRARY_PATH`
   env——与 Android 插件路径同款范式，零注入副作用。
2. **新增 `/DELAYLOAD:libmpv-2.dll`（应用层 windows/CMakeLists `add_link_options`）**：
   实施实证 `media_kit_video_plugin.dll` 与 `media_kit_native_event_loop.dll` **静态导入**
   libmpv-2.dll——不延迟加载则裸包进程启动即拒载（Windows loader 静态导入链）。
   delay-load 首次调用解析时按模块名命中宿主先以绝对路径载入的插件 dll。
3. **空壳 override 必须保留 `pluginClass` 声明 + 完整 CMake**：官方包的 CMake 不只
   打包 dll——它设置 `MEDIA_KIT_LIBS_AVAILABLE`（缺此标志 media_kit_video 走
   NOT_FOUND 分支，**MPV 视频输出代码不编译**）并提供 libmpv import lib/头文件。
   空壳 = 原包 CMake 原样 + bundled 清单仅剔 libmpv-2.dll（ANGLE 链保留）。
4. **qjs-win/mpv-win 不进 `PluginDescriptors.all`**（偏离 §5.1 字面表述，遵循
   nodejs-win 先例）：binary 型包由 `BinaryPluginManager.scan()` 按包内 name 键控
   probeLocal 市场安装态，插件页走既有卡片聚合（qjs 卡三源态/内核面板），三处
   一致性由 plugin.json name = 市场条目 id 保证。

验收全过：arm64 APK 17.6MB 持平（无 mdk/fvp so + registrant 零注册）；Windows
release 无 quickjs_bridge/libmpv、MDK 实播出帧、MPV 经插件实播（用户亲测）、拔
插件降级 MDK 不崩；qjs-win/mpv-win 已上架市场（ed52a30/ff167a1，raw 复核对账）。

## §一 背景与目标

PC（Windows）包当前 46.1MB，其中两大原生库与业务能力可拆（zip 压缩口径实测，2026-10-09）：

| 构成 | 压缩尺寸 | 原始尺寸 | 性质 |
|---|---|---|---|
| libmpv-2.dll | 14.72 MB | 36.2 MB | MPV 内核（media_kit），仅 MPV 内核消费 |
| quickjs_bridge.dll | 2.59 MB | 7.1 MB | qjs 引擎（dr2/dr3 源），仅源功能消费 |
| flutter_windows.dll + app.so + ANGLE 渲染链 | ~23 MB | ~50 MB | Flutter 固有底座，不可拆 |
| 其余（插件 dll/种子/资源） | ~5.8 MB | — | — |

用户需求三层：
1. **qjs 做成 PC 端插件上架市场**（对齐 Android 的 qjs APK 插件语义：未装 → 源引擎不可用）；
2. **libmpv 做成 PC 端插件**（MPV 从「桌面恒内置」降为可选内核）；
3. **PC 缺省播放器换 MDK**（fvp/mdk-sdk，内置，体积小于 libmpv 一个量级）——拆出 libmpv 后必须有缺省内核兜底，这是前置。

**目标体积**：核心包 ≈ 33MB（46.1 − 17.3 + mdk ~4MB），核心能力（MDK 播放/电视/UI）开箱即用；qjs/mpv 按需从市场安装。

## §二 现状事实（代码锚点，2026-10-10 实查）

1. **qjs 加载链已有全部分口**：`packages/tvbox_native` 的 `QjsBridge.open({String? path})` 支持显式路径；`lib/services/qjs_plugin/qjs_plugin_manager.dart:64/144` 已有「files 目录显式换 dll → 内置回落」探测链（Android 另有 APK nativeLibraryDir 优先）。内置来源 = `windows/CMakeLists.txt:96` install vendored dll。
2. **libmpv 加载无路径口**：media_kit fork（钉 commit 08b7b941）的 generated bindings 固定 `DynamicLibrary.open('libmpv-2.dll')`，`PlayerConfiguration` 无 libmpvPath 配置；dll 本体由 `media_kit_libs_windows_video` 包的 CMake 下载链（download_and_verify）塞进产物——**剔除 = 换掉这个包的 Windows 依赖**。
3. **平台缺省单点**：`KernelId.platformDefault()` = `isDesktop ? mpv : exo`（纪律：唯一表达点）；`mpvAvailability()` 桌面分支恒 `(usable: true)`（kernel_plugin.dart:137）——两处都是本次改造点。
4. **PC 插件消费模式现状**：binary 插件（nodejs-win/php-win 等）= 子进程 exe 形态（ServiceManager 拉起）；**尚无「宿主进程内 dlopen 插件目录 dll」先例**（Android 的 kernel_plugin 通道不覆盖 Windows）。
5. **ExoKernel（video_player 通道）在 Windows 不可用的原因**：官方 video_player 无 Windows 平台实现——fvp 恰好补上。

## §三 方案总览（三件事 + 一个新消费模式）

```
本体（~33MB）                         市场插件（按需安装）
├─ MDK 内核（fvp 内置 ~4MB 压缩）      ├─ qjs-win   quickjs_bridge.dll（2.6MB）
│    = Windows 缺省播放器              │    未装 → dr2/dr3 源不可用（引擎卡引导）
├─ ExoKernel 通道 ←─ fvp 自动接管       └─ mpv-win   libmpv-2.dll（14.7MB）
│    Windows 的 video_player 后端           未装 → MPV 内核从面板消失/置灰
└─ qjs/mpv 加载点改「插件目录优先」
```

**新消费模式「native-lib 插件」**：复用 binary 插件的 zip 形态 + plugin.json binaries + 安装/校验/落盘/版本管理全套（`installFromEntries` 落 `plugins/<name>/bin/`），但宿主消费方式是 **Dart FFI 按路径 dlopen**（qjs）或 **DLL 搜索路径注入**（mpv），不起子进程。`plugin.json` 新增 `runtime: "native-lib"` 词表值（与 `binary`/`binary-runtime` 并列；ServiceManager 不为其建服务卡，由内核/引擎面板消费）。

## §四 MDK 缺省内核（P0，先行——mpv 拆出的前提）

### 4.1 接入方式：fvp 作为 Windows 的 video_player 后端

- pubspec 加 `fvp`（Flutter 3.27+ 必须直接依赖；本仓 3.47.2 满足）。
- **注册策略：不调 `registerWith()`**——fvp 默认行为是「仅在官方 video_player 不支持的平台上自动启用」（Windows/Linux），Android 的 Exo 官方链零影响。
- 效果：`ExoKernel`（video_player 通道）在 Windows 变为可用，底层由 MDK 驱动（D3D11 渲染、硬解优先）。
- 许可证：fvp BSD-3；mdk-sdk 专有条款中 **Flutter 应用经 fvp 使用免费（key 已内置）、可用于商业软件**；DsPlayer 同时是开源项目（开源亦免费）——双保险，无水印风险（无 key 才有水印）。

### 4.2 Android 体积隔离（fvp fork 裁剪——必做，不可直接依赖）

**实锤（2026-10-10 查 fvp 源码）**：fvp 的 `android/build.gradle` 走 `externalNativeBuild cmake` + `ndk.abiFilters 'arm64-v8a','armeabi-v7a','x86','x86_64'` 四 ABI 全编，`libmdk.so`（每架构 ~10MB）与插件桥 `libfvp.so` 必进 Android APK——`registerWith(options: {'platforms': [...]})` 只控制运行时启用，**不控制打包**。直接依赖 = Android arm64 APK 从 17.6MB 涨至 ~27MB，不可接受。

**方案：fork fvp 删 Android 平台声明**（本仓 fork 钉 commit 生态第 10 处，对齐 media_kit 9 处先例）：

- fork `wang-bin/fvp` → 删其 pubspec `flutter.plugin.platforms` 的 `android:` 平台项（最小 diff，一行级）→ Flutter 构建工具为 Android 完全忽略该插件（不进 GeneratedPluginRegistrant、不编 android 模块、so 零打包）；
- 本仓 pubspec 依赖指向 fork 钉 commit（`ref` 钉死，弱网纪律同既有 git 依赖）；
- Windows/Linux 产物与上游完全一致（不动其他平台项）。
- **实施验收双证**：① `unzip -v app-arm64-v8a.apk | grep -i "mdk\|fvp"` 零命中；② Android `GeneratedPluginRegistrant` 无 FvpPlugin 注册。体积对账：arm64 APK 与改前同量级（±0.1MB）。

### 4.2 内核矩阵改动

- `KernelId.platformDefault()`：`isDesktop ? mpv : exo` → **桌面也 exo**（Windows 经 fvp=MDK；表达上桌面与移动同走 exo 通道，缺省内核单点纪律不变）。
- **UI 显示名平台映射**：内核切换面板/设置里 Windows 的 exo 条目显示「MDK（内置）」——KernelId 的 label 消费点做平台映射（枚举不动，Android 仍显示 Exo）。
- `mpvAvailability()` 桌面分支：恒 true → 探测 mpv-win 插件文件（§六）。
- 自动降级链维持 exo↔mpv 语义：Windows 上 = MDK ↔ MPV（插件）。

### 4.3 ExoKernel Windows 适配审查点

- `VideoPlayerOptions(allowBackgroundPlayback: true)` 等 Android 专属项在 Windows 的 no-op 确认；
- `_formatHintOf` 直链格式提示（HLS 等）对 MDK 后端同样适用；
- 字幕（外挂/轨道）、倍速、进度记忆、截图、弹幕层——以 DS_SELFTEST 全链 + 手测清单回归（fvp 的 video_player API 兼容面高，`setExternalSubtitle` 等扩展能力留作 P4 观察）。

## §五 qjs-win 插件（P1）

### 5.1 形态与市场条目

- 市场条目：`id: qjs-win`，`type: import`，`platforms: ["win32"]`，`minApp: <实施版>`（R4 命名对齐 nodejs-win 先例）。
- 包体：plugin.json（`runtime: "native-lib"`，`binaries: {"win32": "quickjs_bridge.dll"}`，**纯文件名声明**——铁律见 MARKET-PLATFORM-ADAPT 记忆）+ `bin/quickjs_bridge.dll`。产物源 = qjs_ultra CI 的 windows dll（与本体 vendored 同源同 SHA256）。
- `PluginDescriptors.all` 登记新 descriptor（三处同步铁律：marketId / 插件卡片分支 / 市场上架）。

### 5.2 加载决策链（qjs_plugin_manager 单点改造）

```
① Android：插件 APK nativeLibraryDir（现状不动）
② Windows：plugins/qjs-win/bin/quickjs_bridge.dll（新，市场插件）
③ files 目录显式换 dll（现状调试通道，保留）
④ exe 同目录（开发态：debug 构建仍 vendored install；release 剔除后不命中）
```

- 剔除方式：`windows/CMakeLists.txt` 的 `install(FILES quickjs_bridge.dll)` 加 `$<CONFIG:Debug>` 生成器表达式——**debug 开发免装插件，release 出包不含**。
- 未装降级面：dr2/dr3 源不可用 + 编程调试 js 通道置灰，引擎卡（qjs-win）显示「安装后可用」引导（对齐 Android qjs 未装语义）。
- **ABI 铁律延续**：dll 与本体 Dart FFI 紧耦合（2026-09-20 事故）——市场条目 changelog/minApp 必须与本体期望的 ABI 版本挂钩；加载后符号 lookup 失败天然抛错（现状即有），错误文案引导「升级本体或重装插件」。

## §六 mpv-win 插件（P2）

### 6.1 剔除与加载

- **dll 成色实证（2026-10-10）**：现内置 libmpv-2.dll 出自 fork 的 mpv-winbuild-cmake（20260607 构建），ctypes 实测 `mpv v0.41.0-725 + ffmpeg N-124868(master) + libplacebo v7.365`；特征串与 Android so 对比——**DASH/MPD（含 libxml2 前提）双端都有**，PC 另有 D3D11/NVDEC/Vulkan 硬解、zimg、uchardet、蓝光；双端同裁 Lua/Vapoursynth/SMB（libmpv 嵌入构建常规裁剪）。**插件化拆包 = 同源 dll 移位置，能力面零降级**。

- **剔除**：`dependency_overrides` 增加本仓 path 空壳包覆盖 `media_kit_libs_windows_video`（CMake 空工程、不下载 libmpv）——干净可逆，fork 升级不受影响；`media_kit`/`media_kit_video`/`media_kit_native_event_loop` 本体 dll（均 <1MB）保留。
- **加载（推荐方案 b，零 fork 改动）**：`mpvAvailability()` 判定插件存在后，宿主 FFI 调 `SetDllDirectoryW("plugins/mpv-win/bin")`——Windows legacy DLL 搜索链变为「应用目录（已剔除，不命中）→ 插件目录 → System32」，media_kit 内部固定名 `DynamicLibrary.open('libmpv-2.dll')` 即命中插件目录。备选方案 a（fork 加 `PlayerConfiguration.libmpvPath` 透传）列为 b 不可行时的后手（fork 已钉 commit 自维护，改得动，但升级成本高）。
- 首次切 MPV 内核的时机调用（内核切换/起播选核处），非进程启动即调（未装插件不注入空目录）。

### 6.2 市场条目与判定

- `id: mpv-win`，`platforms: ["win32"]`，`minApp: <实施版>`，包体 plugin.json（runtime native-lib，binaries 纯文件名）+ `bin/libmpv-2.dll`（14.7MB 压缩——对齐 IDA 惯例大包可走 Release 分发，先直接进 packages/，超限再切）。
- `mpvAvailability()` 桌面新判定：`plugins/mpv-win/bin/libmpv-2.dll` 存在 → usable；否则 reason「安装 MPV 内核插件（插件市场）」。面板 MPV 卡未装置灰 + 安装引导（复用引擎卡引导形态）。
- Android 的 mpv 条目/加载链零变化（桌面分支独立）。

## §七 体积收益核算（zip 压缩口径；2026-10-10 实测更新）

| 项 | 当前 | 拆包后（实测） |
|---|---|---|
| 本体 zip | 46.1 MB | **38.5 MB**（0.9.4-pcsplit 验收包实测；−14.7 libmpv −2.6 qjs +8.6 MDK 族） |
| qjs-win 插件 | — | 2.7 MB（实测 2.73） |
| mpv-win 插件 | — | 15.5 MB（实测；dll 单独压缩比设计估的 14.8 略高） |
| 全家桶用户 | 46.1 MB | ≈56.7 MB（38.5+2.7+15.5，且按需） |

设计期估的 ≈33MB 偏乐观：**MDK 家族实际 ≈8.6MB 压缩**（mdk.dll 1.3 +
ffmpeg-9.dll 5.8 + libass 0.8 + mdk-braw/nvjp2k/r3d 与 fvp.dll，设计只估了
mdk.dll ~4MB）。38.5MB 中 Flutter 底座（flutter_windows.dll 8.8 + app.so 8.5
+ ANGLE 链 7.2）≈24.5MB 为不可拆下限；再往下压属 Flutter 自身范畴，不在本期。

## §八 分期与验收

| 期 | 内容 | 提交 |
|---|---|---|
| P0 | fvp fork 裁剪（删 android 平台声明，§4.2）+ 依赖接入 + platformDefault 桌面改 exo（MDK）+ 显示名映射 + ExoKernel Windows 适配审查 + DS_SELFTEST/手测回归 + **Android APK 体积对账（±0.1MB）** | DsPlayer |
| P1 | qjs-win：native-lib 通道 + 加载链改造 + debug/release 剔除开关 + descriptor 登记 + 市场上架（check_market 闸门过） | DsPlayer + 市场仓 |
| P2 | mpv-win：空壳 override + SetDllDirectory 加载 + mpvAvailability 改造 + 剔除 + 市场上架 | DsPlayer + 市场仓 |
| P3 | RELEASE.md Windows 节自检项更新（新增：mdk.dll 在包/quickjs_bridge 与 libmpv **不在** release 包）+ 设计稿状态回填 | DsPlayer |

P0 必须先行（拆 mpv 前需缺省内核兜底）；P1/P2 相互独立可并行。

**验收清单（用户口径）**：
1. 裸 PC 包：点播/电视/播放全链开箱即用（MDK 缺省，直链/倍速/字幕/进度记忆/截图各一）；
2. 未装 qjs-win：dr2/dr3 源不可用 + 引擎卡引导；装后恢复（与内置同版本行为一致）；
3. 未装 mpv-win：内核面板无 MPV 可选；装后可切 MPV 且播放正常；
4. 本体 zip ≈33MB（±1MB）；市场三闸门（check_market）跑绿；
5. Android 端零回归（platformDefault Android 分支、qjs/mpv Android 加载链不动——analyze + 全量测试）。

## §九 风险与边界

- **mdk-sdk 专有许可**：Flutter/fvp 路线免费（key 内置）+ 本项目开源双覆盖；后续若脱离 fvp 直接用 mdk-sdk 需重新核条款。
- **fvp 兼容面**：MDK 对 video_player API 兼容度高但非 100%（音轨选择/播放完成事件时序等细节）——P0 回归清单必须含 DS_SELFTEST 全链 + 字幕/弹幕/连播；发现差异按 SOURCE-COMPAT 范式记表。
- **fvp Android 体积**（§4.2）：上游 android 构建四 ABI 全编 libmdk.so，**必须走 fork 裁剪路线**；fork 与上游的同步成本 = 升级时重放「删 android 平台项」一行 diff，可控。
- **裸包能力面收窄**：无 qjs/mpv 的裸 PC 版源功能不可用——引导体验要顺（插件中心置顶 + 引擎缺失时一键跳市场），不做静默残废。
- **ABI 耦合**：qjs-win dll 与本体同步升版（既有铁律的市场化延续：升 so 双落点变三落点——plugin_qjs jniLibs / vendored dll（debug）/ qjs-win 市场包）。
- **SetDllDirectoryW 全局副作用**：注入的搜索目录影响后续所有固定名 LoadLibrary——插件目录内文件名受控（仅 libmpv-2.dll），无劫持面；实施时限定「仅在判定插件存在后调用一次」。
- **桌面最小化冻结条款**：本方案是用户主动拍板的 PC 体积优化，冻结条款中「不为桌面新增功能」不适用（减法工程）；但「禁 if(isDesktop) 兼容层救 Android」纪律继续有效——所有分叉收在 platformDefault/mpvAvailability/加载链三个既有单点。
