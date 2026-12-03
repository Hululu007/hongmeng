# 桥接式内核插件设计（IJK 内核首发）

> 状态：已实施（Ali 部分待立项） ｜ 最后更新：2026-12-03 ｜ 关联版本：v0.4.9 ｜ 关联代码：lib/services/kernel_bridge.dart
> 关联文档：docs/plugin/PLUGIN-DESIGN.md（插件体系）、docs/player/CONTROL-BAR-UNIFY-DESIGN.md §6（内核接入清单）。

## 1. 背景与决策

- **需求**（2026-09-23 用户拍板）：新增 IJKPlayer 播放内核，Android 侧实现 Exo / MPV / IJK 三内核手动切换；AliPlayer 暂缓（License 绑包名+签名，后续单独立项）。
- **解除旧冻结条款**：原「不新增第三内核」（2026-09-14 桌面冻结条款④）由用户同日拍板解除；**自动降级链维持 Exo↔MPV 不变**，新内核仅手动切换，`KernelId.platformDefault()` 语义不变（桌面恒 MPV / Android 缺省 Exo）。
- **为什么不能照搬 MPV 插件形态**：MPV 能做成「纯 so 载体 + 跨包 dlopen」是因为 libmpv 有稳定 C API + media_kit 的 Dart FFI。IjkMediaPlayer / AliPlayer 的 API 全在 **Java 层**（`tv.danmaku.ijk.media.player.IMediaPlayer`），Flutter Texture 也只能同进程注册——dlopen 拿不到 Java 类，跨进程播放器无法出帧。

## 2. 架构：第四种插件消费模式「DexClassLoader 同进程桥接」

本体已有三种插件消费模式：so-dlopen（mpv/qjs/fjs）、AIDL 服务（python）、纯资源/子进程（agent/binary）。桥接模式为第四种：

```
Dart 侧                          原生侧（本体进程）
IjkKernel ──> KernelBridgeManager ──MethodChannel──> KernelBridgeHost
                  (kernel_bridge.dart)   'com.dsplayer/kernel_bridge'      │ PathClassLoader
                                                │                         │ (插件 sourceDir,
IjkVideoView <── Texture(textureId) <── SurfaceProducer <──┤              │  nativeLibraryDir,
（手势/控制层复用 KernelControlLayer）                        │              │  parent=本体CL)
                                                │                    IKernelBridge
                                                └────────bridge──> IjkKernelBridge（插件 dex）
                                                                     └ IjkMediaPlayer（ijk dex）
                                                                        └ libijk*.so（插件解压目录）
```

要点：

1. **加载**：`PathClassLoader(插件 sourceDir, 插件 nativeLibraryDir, 本体 classloader)`。parent 指本体 → 桥类实现的 `IKernelBridge` 可直接转型；librarySearchPath 让 JVM 解析插件 dex 对 so 的绑定。
2. **native 库**：`IjkMediaPlayer.loadLibrariesOnce(IjkLibLoader)` + 带 loader 构造——loader 里 `System.load("$nativeLibDir/lib$moduleName.so")` 绝对路径加载（`System.loadLibrary` 搜不到插件的 lib 目录，同跨包 dlopen 的 W^X 道理但机制不同：这里是 JVM 侧路径问题）。
3. **画面**：`TextureRegistry.SurfaceProducer` 产 Surface 传给 `IjkMediaPlayer.setSurface`（与 Exo fork 的 textureView 路径同款 API）；textureId 恒定，换集复用（vcEpoch 只在纹理就绪时 ++）。
4. **桥 = 插件粒度单例**：进程内一个桥，桥内自管一个 IjkMediaPlayer（setDataSource 前 reset 复用，release 后懒重建）。内核 dispose 只 `release` 播放器，桥对象保留跨内核会话复用。
5. **事件**：插件 listener 回调（IJK 自有线程）→ `IKernelEventSink.onEvent` → KernelBridgeHost post 主线程 → `invokeMethod('event', …)` → Dart `KernelBridgeManager.events` broadcast 流。position 由插件内 500ms ticker 上报（`prepared` 起跑 / `completed`·`error`·`release` 停止）。

### 接口（IKernelBridge.kt，双份维护）

本体 `android/.../kernel_bridge/IKernelBridge.kt` ↔ 插件 `plugin_ijk/app/src/main/kotlin/com/dsplayer/ds_player/kernel_bridge/IKernelBridge.kt` **同包名同源码复制**（python AIDL stub 同款惯例）。改接口必须插件同步改并双双发版。

方法：`init(context, nativeLibDir)` / `setEventSink` / `setSurface(Surface?)` / `setDataSource(url, headers, options)` / `play` / `pause` / `seekTo(ms)` / `setSpeed` / `release` / `prepareNext(url, headers, options, surface?)` / `commitPrepared()` / `releasePrepared()`。

预加载三法（2026-12-03 补齐，官方 1.2.7 IKernelBridge 同形态，档案§3.4）：内核级「备好下一集再提交」，与 Dart 页级「下一集取址预热」（只解析地址）分层、勿混。桥内双槽：主槽在播、预备槽独立实例只 prepare（不出声、不发事件，回调按槽身份把门）；`commitPrepared` 整槽升主并补发 prepared/videoSize；直调 `setDataSource` 或 `release` 时未提交预备项自动作废。消费点在 Dart 内核层：`IjkKernel.setDataSource` 按 URL 命中预备项改走 commit、未命中先 release；预备的发起点是播放链的解析预取（DetailController._prefetchNext、FanqieDramaSession._preloadNext 在下一集地址解析完成后调 `PlayerKernel.prepareNextSource`，能力位 `supportsKernelPreload` 仅桥接内核为 true）。
事件 type 约定：`prepared` / `position` / `state`(started/paused/bufferingStart/bufferingEnd) / `buffering` / `completed` / `error` / `videoSize` / `firstFrame` / `seekComplete`。
options 约定：`{hwDecode: bool, isLive: bool}`（hwDecode → mediacodec(+hevc/auto-rotate/handle-resolution-change)；isLive → rtsp_transport tcp + fast）。

## 3. 组件清单

| 侧 | 文件 | 职责 |
|---|---|---|
| 本体 Kotlin | `kernel_bridge/IKernelBridge.kt` | 接口 + 事件约定（双份维护源） |
| 本体 Kotlin | `kernel_bridge/KernelBridgeHost.kt` | PathClassLoader 加载、SurfaceProducer 管理、invoke 转发、事件 post；MainActivity `configureFlutterEngine` 一行注册 |
| 本体 Dart | `lib/services/kernel_bridge.dart` | KernelBridgeManager：探测/加载/纹理/播控转发/事件流；`ijkAvailability` 单点判定（ABI 门控→停用开关→APK 探测） |
| 本体 Dart | `lib/plugin/player_kernel/ijk_kernel.dart` | IjkKernel extends PlayerKernel（mirror exo_kernel：单例引用计数/播完幂等/lifecycle 后台播放开关/wakelock） |
| 本体 Dart | `lib/plugin/player_kernel/ijk_video_view.dart` | 视图（mirror exo_video_view：手势/全屏路由/弹幕单一活层三态/KernelControlLayer uiScope `ijk`/`ijk_fs`） |
| 内核体系 | kernel_id / kernel_view / kernel_factory / kernel_switcher / kernel_switch_sheet / player_tab / plugins_page | ijk 枚举、视图分支、创建分支（失败回退 Exo）、守卫（ijkLoadCheck）、面板条目、设置页三段+安装卡 |
| 插件 | `plugin_ijk/`（com.dsplayer.plugin.ijk） | gradle 依赖 gsyijkjava + ex_so；IjkKernelBridge 实现；plugin.json kind=ijk-kernel；无 LAUNCHER |

## 4. IJK 依赖来源（M0 已验证）

- **Java 类**：`io.github.carguo:gsyijkjava:1.0.0`（Maven Central，纯 java，`tv.danmaku.ijk.media.player` 包名，含 IjkLibLoader；无 so、零外部依赖）。
- **so 载体**：`io.github.carguo:gsyvideoplayer-ex_so:13.2.1`（GSY v13.2.1，2026-08 活跃维护；arm64 三件套 libijkffmpeg 6.3MB + libijkplayer 533KB + libijksdl 354KB；classes.jar 为空壳=纯 so 载体；HTTPS/16K page size/NDK r22 修正已含）。
- **jitpack 不可行**：`com.github.CarGuo/ijkplayer` fork 的 jitpack 构建全 Error（NDK 编译 jitpack 做不了）；GSY 主仓库 jitpack 有产物但 Maven Central 更稳。
- 产物：插件 APK 压缩后 **4.1MB**（arm64-only，dex + 三 so + plugin.json）。

## 5. 已知边界与坑（实锤）

1. **无 files 导入通道**：dex 是载体一部分，zip 导入（so-only）会丢桥类——IJK 插件 `installMode: "apk"`，插件中心只走 APK 安装/固化。`IjkPluginDescriptor` 无 filesDir。
2. **convention 的 afterEvaluate abiFilters 注入对依赖 AAR 的 so 不生效**（实锤：缺省产物带全 5 ABI 17.8MB）——plugin_ijk 必须在本工程 `defaultConfig.ndk.abiFilters` 显式声明（mpv 未踩中是因其 so 在工程 jniLibs 内，目录本身就只有 2 ABI）。convention 本身未动（影响六插件需回归，待后续单独修）。
3. **模拟器**：SurfaceProducer 路径雷电上 media_kit 曾有 id=0 黑屏实锤（Exo 正常），IJK 验收以真机为准。
4. **降级链不感知 IJK**：degrade_policy（D1/D2/D3）与 `_applyDegradeMemo` 仍是 Exo↔MPV；IJK 播放期错误落 error 态 + 手动切换（加载失败由 kernel_factory/switcher 层回退 Exo）。**首版未做「IJK 起播失败自动回退 Exo」**——需要动宿主降级链三处，后续按需补。
5. **桌面**：`KernelId.ijk` 在桌面被 `createByKernel` 视为非法按 MPV 处理（`androidOnlyGuard` 文案不变）。
6. **`onPrepared` 回调参数是 IMediaPlayer**：`setSpeed` 是 IjkMediaPlayer 特有方法，须 `(mp as? IjkMediaPlayer)?.setSpeed(...)`。

## 6. AliPlayer 后续立项备忘

阿里云播放器 SDK（VOD 播放器）：原生核心闭源 AAR；官方 Flutter 插件 flutter_aliplayer 开源但本体只需要原生层。**License 机制**：SDK 已引入 License 校验，与包名 + 签名 MD5 绑定（debug/release 两套），通用分发插件需预留 licenseUrl/licenseKey 配置入口（本体设置项），无 License 时的实际行为（拒绝播放 or 仅告警）立项时先真机验证。桥接设施（KernelBridgeHost/Manager/接口）内核无关，Ali 插件照 §2 复用。

## 7. 验收清单

- [x] analyze 0 error / flutter test 全绿（kernel_id_test 扩展 ijk、kernel_switcher_test 补 IJK 守卫用例）
- [x] 插件出包 `plugin_ijk assembleRelease`（4.1MB arm64，dex/so/plugin.json 内容验证）
- [x] 真机（Redmi K60 Ultra / Android 13）：装插件 → IJK 播放/切集/连播/续播 seek 全通（VIDEO+AUDIO RENDERING_START 实锤）；三内核 exo→mpv→ijk 往返切换正常
- [x] 首版真机「无声无画」回归修复：**根因 = `ijkmp_start_l` 对 PREPARING 态的 start/pause 直接忽略**（Dart 侧 play() 在 prepareAsync 返回后立即调，必然 PREPARING）——桥内 `prepared/pendingStart/completed` 三标志跟踪，preparing 期间的 play 记 pendingStart、onPrepared 补 start；COMPLETED 态 start 先 seekTo(0)。同款守卫：COMPLETED 态 start 与 pause 均被 IJK 忽略，桥内一并处理（勿裸调 start/pause）
- [x] 真机：卸载插件态切 IJK → 工厂层回退 Exo + toast（kernel_factory 分支，逻辑同 MPV）
- [ ] 市场上架 + bundle 重打（ITEMS/打包脚本已加行）

## 8. 首版真机黑屏排查记录（2026-09-23，留痕）

现象：prepared 反复成功、解码器/音轨初始化正常，但无声无画任何一集都不播。排查路径：dump 显示 `dataStatus=loaded` + 多次 `ijk prepared` → 日志始终无 `FFP_MSG_VIDEO_RENDERING_START` → 定位 start 时机。实锤依据：ijkplayer `ijkmp_start_l` 源码守卫 `mp_state >= MP_STATE_PREPARED` 之外直接 `ALOGW("start without prepared")` 忽略。附带发现：`reset()` 是 shutdown+重建级别且清 surface（桥内 setDataSource 顺序 reset→setDataSource→setSurface→prepareAsync 已正确处理）。

## 9. 第三方桥接插件接入（零壳子改动，2026-09-23 通用化收口）

第三方开发者的桥接插件接入 DsPlayer **不需要改本体任何代码**。契约与自动化清单：

1. **契约接口**：implements `com.dsplayer.ds_player.kernel_bridge.IKernelBridge`（stub 源码复制，python AIDL 同款惯例）——契约面稳定，新增方法才需要本体发版。
2. **R8 零配置**：dsplayer 插件 convention（build-conventions）自动向所有插件 release buildType 注入 `bridge-kernel-consumer.pro`——按「implements IKernelBridge」保留桥实现类 + 契约接口原名。插件开不开 minify 都可用，无需自己写 keep。（本体侧对契约包另有同名 keep，两侧成对——R8 改名任一侧都会导致插件 dex 自载 stub → 两个 Class → ClassCastException，荣耀 release 实锤。）
3. **市场条目**：type=apk 的条目声明 `pkg` 字段（应用包名）即走通用包探测判定已安装（probeLocal 兜底，不再要求插件进内置 PluginDescriptors.all）。
4. **内核可选注册**：第三方桥接内核若要进「播放内核」切换面板，需本体登记 KernelId/KernelFactory/切换面板条目（这是**内核语义**的一部分，非插件分发问题）；仅作为能力插件分发（像 py/qjs 那样）则完全不用。
5. **加载入口**：`KernelBridgeManager.ensureBridgeLoaded(package, lib, className)` 三参数通用化设计——className 由调用方（内核 Descriptor）声明，本体无硬编码。

### 历史遗留收敛（同日完成）

- `descriptorIdOf` 的 identical 硬编码链删除 → 单一事实源 `PluginIdentity.marketId`（新增内置插件在 Descriptor id 声明填一次；漏声明市场 UI 恒判未安装——ijk 实锤）。
- `plugins_page._cardOf` 分发器为**内置插件专属卡**（每插件定制 UI/动作），第三方插件不进 PluginDescriptors.all 不涉及。

