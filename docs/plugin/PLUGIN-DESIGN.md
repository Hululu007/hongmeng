# DsPlayer 内核插件机制设计（MPV Plugin）

> 状态：已实施（分发渠道矩阵见 PLUGIN-DISTRIBUTION，2026-09-20 已实施） ｜ 最后更新：2026-09-21 ｜ 关联代码：plugin_mpv/、lib/services/kernel_plugin.dart
> 目标：本体 APK **只带 ExoPlayer（~20MB 档）**；MPV 解码内核做成**可安装的插件 APK**，
> 安装后播放器设置中即可切换 MPV 内核。体积可控 + 内核可插拔。

---

## 一、可行性论证

### 1.1 为什么不能"下载 .so 到数据目录再加载"
Android 10（API 29）起 W^X 政策：`targetSdk >= 29` 的应用 **SELinux 策略移除了
对可写应用数据目录的 execute 权限**——`System.load/DynamicLibrary.open` 自下载
到 `files/` 的 .so 会被拒绝。DsPlayer targetSdk=36，此路不通。

### 1.2 可行路径：「插件 = 独立安装的 APK + 跨包 dlopen」
- MPV 内核打成**普通 APK**（无 UI，只含 jniLibs：libmpv.so 及其 ffmpeg 依赖集）
- 用户正常安装该 APK（系统负责把 so 解压到
  `/data/app/~~<rand>/com.dsplayer.plugin.mpv*/lib/arm64/`）
- 本体：
  1. `AndroidManifest.xml` 声明 `<queries><package android:name="com.dsplayer.plugin.mpv"/></queries>`
     （Android 11+ 包可见性）
  2. `PackageManager.getPackageInfo(PLUGIN_PKG).applicationInfo.nativeLibraryDir`
     拿到插件 so 目录
  3. 按依赖顺序 `DynamicLibrary.open(绝对路径)` 逐个加载
     （libavutil → … → libavcodec → … → libmpv → libmediakitandroidhelper）
  4. `MediaKit.ensureInitialized(libmpv: <libmpv.so 绝对路径>)`——media_kit 官方
     支持自定义 libmpv 路径（`MediaKit.ensureInitialized({String? libmpv})`）
- 该 dlopen 跨包路径读取的是 **apk_data_file**（系统解压的 native lib 目录），
  SELinux 允许 untrusted_app 只读执行——**不受 1.1 的 W^X 数据目录限制**，
  是 Android 插件化加载 native 库的经典稳定做法。

> 结论：**可行**。本体瘦身与 MPV 能力解耦，用户按需安装。

### 1.3 体积账
| 包 | 构成 | 预期 |
|---|---|---|
| 本体（Exo-only） | libflutter 11.2 + libapp ~7 + exo 插件层 ~3 + 资产 | **~20–22MB** |
| MPV 插件 APK | libmpv 14 + ffmpeg 族 + event_loop/helper | ~16MB |

## 二、插件包规格（`com.dsplayer.plugin.mpv`）

- 最小 Android 工程：1 个 stub Activity（安装后有图标可卸载）+ jniLibs（仅 arm64-v8a）
- jniLibs 内容（取自 media_kit_libs_android_video 的 maven 依赖解包）：
  `libmpv.so`、`libavcodec.so`、`libavformat.so`、`libavutil.so`、
  `libswscale.so`、`libswresample.so`、`libavfilter.so`、
  `libmedia_kit_native_event_loop.so`、`libmediakitandroidhelper.so`
- versionName 跟随内核版本（如 `1.0.1`）；升级 = 覆盖安装，本体下次启动重新探测

## 三、本体侧接口（`lib/services/kernel_plugin.dart`）

```dart
abstract final class KernelPluginManager {
  static const pluginPackage = 'com.dsplayer.plugin.mpv';

  static Future<bool> isInstalled();      // 包存在 && nativeLibraryDir/libmpv.so 存在
  static Future<String?> mpvLibDir();     // 插件 nativeLibraryDir
  static Future<bool> ensureMpvLoaded();  // 按依赖序 dlopen 全部 so + MediaKit.ensureInitialized(libmpv:)
}
```

- 内核工厂 `_createKernel()`：选 MPV 时先 `ensureMpvLoaded()`，
  失败 → 回退 ExoKernel + 明确 toast「MPV 插件未安装/加载失败」
- 设置页「播放器内核」：检测插件状态，未安装显示
  「安装 MPV 内核插件」引导（放置/下载插件 APK），已安装显示可切换

## 四、降级与边界

| 场景 | 行为 |
|---|---|
| 未装插件且选 MPV | 回退 Exo + toast 引导安装 |
| 插件版本过旧（缺符号） | ensureMpvLoaded 捕获 → 回退 Exo + 提示更新插件 |
| 卸载插件后仍选 MPV | 同"未安装" |
| Windows | 恒 MPV，不受插件机制影响 |

## 五、实施清单

1. `lib/services/kernel_plugin.dart`（检测 + 有序 dlopen + ensureInitialized）
2. `AndroidManifest.xml` 加 `<queries>`
3. MpvKernel 创建链路接插件；未装回退 Exo
4. 设置页内核项状态化（未安装/已安装/加载失败）
5. `plugin_mpv/` 插件 APK 工程（stub + jniLibs，gradle 拉 media_kit libs 依赖）
6. 出包验收：本体 APK（去 mpv 后）体积 + 插件 APK 可装可被检测

## 六、插件通道（生态预留，2026-09-02 阶段 E 划定）

本项目的「插件」分三条通道，扩展点均已存在，**不新增通用插件框架**（防过度设计）：

| 通道 | 形态 | 状态 | 代码接缝 |
|---|---|---|---|
| ① native 内核插件 | 独立 APK 携带 so，跨包 dlopen（本文档 §一–五） | ✅ 已闭环 | `KernelPluginManager` + `KernelFactory` + `PlayerKernel` 抽象 + `kernel_view.dart` 唯一视图分叉点 |
| ② 端内插件 | 下载到 app 数据目录的二进制/脚本引擎，由本体 dlopen/exec | ✅ 已闭环（dlopen 子通道=①；**exec 子通道**=二进制服务插件，见 `docs/plugin/BINARY-PLUGIN-DESIGN.md`，2026-09-15 真机闭环） | dlopen 走①接缝；exec 走 `BinaryPluginManager`（Process.start 子进程 + 探活）；Android 10 起 W^X 按 targetSdk≥29 生效，故本体 targetSdk 钉死 28（`android/app/build.gradle.kts`），升级前必须重新评估该依赖 |
| ③ 源侧脚本 | drpyS 服务端 JS（T4 源本身） | ✅ 天然支持 | 客户端把源当数据（T4Client 六接口），不做客户端脚本引擎；`T4PlayResult.sniffScript/parseExtra` 为协议预留字段（docs/DESIGN.md §4.4），暂无消费点 |

约定：
- 新增内核 = 实现 `PlayerKernel`（或复用 ExoKernel/MpvKernel）→ 在 `KernelFactory` 注册 → 在 `kernel_view.dart` 增加一个分支；宿主页（detail/live）禁止 `is/as` 具体内核类型。
- 端内插件（通道②）实施时先补设计文档（下载/校验/目录布局/版本管理），再动代码；当前仅保持 targetSdk 28 与内核接缝干净即可。

## 七、实装修正（2026-09-02，真机级验证）

首版插件机制在真机/模拟器实装时暴露三处断点，已修复：

1. **JNI 库不能跨包 dlopen**：`libmediakitandroidhelper.so` 由 Java 侧
   `MediaKitAndroidHelper` 静态块 `System.loadLibrary` 加载——跨包 dlopen 无法向 JVM
   注册 native 方法，VideoOutput 反射调用即 `UnsatisfiedLinkError` 闪退（"切换 MPV
   打开就闪退"根因）。修正：该 so 随**本体**打包（gradle excludes 移除该项，~0.4MB）；
   插件仅承载纯 FFI 库（libmpv/libav*/event_loop）。
2. **Android 渲染路径**：vo_gpu 的 GL 初始化在雷电等模拟器 GL 桥（fastpipe）上
   SIGTRAP 闪退。Android 统一走 `vo=mediacodec_embed` + `hwdec=mediacodec`
   （MediaCodec 硬解直渲 Surface）；代价：Android 上 MPV 不支持 Anime4K 着色器。
3. **插件双 ABI**：新增 x86_64（media-kit 官方 per-ABI 构建），模拟器可用；
   插件 versionCode 2。

已知环境限制：雷电/LDPlayer + media_kit 组合存在 `SurfaceProducer.id()=0`
（视频纹理无法注册 → MPV 黑屏；Exo 正常），属模拟器纹理管线兼容问题，
MPV 内核建议真机使用。

### 7.1 DASH（MPD）原生支持（2026-09-21，CI 级构建实锤）

**背景**：上游 libmpv 构建的 ffmpeg **未编入 dash demuxer**——`ff_hls_demuxer`
等符号在而 `ff_dash_demuxer` 缺失。原因是 ffmpeg 的
`dash_demuxer_deps="libxml2"` 硬依赖 libxml2，而构建脚本里没编它，
`--enable-demuxer=dash` 便静默跳过（configure 不报错）。运行时表现
`Unknown lavf format dash` + `cplayer: Failed to recognize file format`
（20ms 内即失败：选不中 demuxer 就放弃）。此前靠 detail_controller 自动
换 Exo 绕过；**1.0.2 起改本体重编，原生支持，降级逻辑已删**。

**构建**（fork `hjdhnx/libmpv-android-video-build`，GitHub Actions
`.github/workflows/build.yaml`，产物只取 `libmpv.so`）：
1. `scripts/libxml2.sh`：NDK CMake 交叉编译 libxml2 静态库。**安装必须走
   buildscripts 统一约定**——不设 `CMAKE_INSTALL_PREFIX`（保持 `/usr/local`）
   + `make DESTDIR="$prefix_dir" install`。build.sh 的 `setup_prefix()` 已把
   `$prefix_dir/usr`、`$prefix_dir/local` 都 `ln -s` 到 `$prefix_dir` 自身
   （扁平化 `/usr/local -> /`），`.pc` 写 `prefix=/usr/local`，读时由
   `PKG_CONFIG_SYSROOT_DIR=$prefix_dir` 前置回真实路径。**反向做法必挂**：
   钉绝对 `CMAKE_INSTALL_PREFIX=$prefix_dir` 会让 `.pc` 写成绝对 prefix，
   与 sysroot 叠加生成 `-I<prefix_dir><prefix_dir>/include/libxml2`
   （路径不存在 → ffmpeg 报 `libxml-2.0 not found using pkg-config`）。
   `.pc` 的 Cflags 另需补 `-I${includedir}`：ffmpeg 检测头是 homebrew 风格
   `<libxml2/libxml/xmlversion.h>`，libxml2 官方 `.pc` 只给
   `-I${includedir}/libxml2`，缺这条会找成 `include/libxml2/libxml2/...`。
2. `include/depinfo.sh` + `download-deps.sh`：注册 libxml2（`v_libxml2=2.13.5`），
   `dep_ffmpeg` 加 `libxml2`；`flavors/default.sh` 在 `--enable-demuxer=dash`
   前加 `--enable-libxml2`。
3. `build.sh` 的 `prefix_name` **必须 export**：依赖脚本以子进程运行
   （`$BUILDSCRIPT build`），只能看到 export 过的变量。漏了则 `$prefix_name`
   为空 → `-DANDROID_ABI=` 空值 → NDK toolchain 静默回落默认 ABI
   armeabi-v7a → 编出 ARM32 静态库，直到 libmpv 链接期才报
   `is incompatible with aarch64linux`。（libwebp 等不吃 `prefix_name`、
   只靠已导出的 `CC`，所以一直是好的——这类"**部分依赖正常**"的现象别误判成
   环境问题。）

**验收判据（符号级，免真机）**：新旧 `.so` 对比——`ff_dash_demuxer` 符号
出现、demuxer 总数 72 → 73，字符串表多出 `Representation`/`SegmentTemplate`/
`AdaptationSet`/`xmlReadMemory`/`-libxml2`，动态依赖表无新增（libxml2 静态
吸收，NEEDED 仍是那 7 个系统库）、SONAME 不变。
**真机口径**：模拟器验不了 MPV 播放（见上条纹理限制），且雷电宿主进程
ABI 与插件 ABI 必须匹配（宿主 arm64 → 插件也得装 arm64；宿主是
x86_64 时才用 x86_64 包）——混装报 `unexpected e_machine: 62`。

### 7.2 多架构构建与 Release 发布（2026-09-21）

fork 的 workflow 已支持**逐架构构建**，为将来按 ABI 拆分插件包预留支撑：

- `workflow_dispatch` 输入 `arches`（空格分隔）：`armv7l` / `arm64` /
  `x86` / `x86_64`（缺省全编）。构建脚本口径是 `armv7l` 等，产物按
  **Android ABI 名**命名 `libmpv-<abi>.so`（`armeabi-v7a`/`arm64-v8a`/
  `x86`/`x86_64`），可直接落 `plugin_mpv/app/src/main/jniLibs/<abi>/`。
  ⚠️ 本体 `--split-per-abi` 实际出的是 **armeabi-v7a / arm64-v8a / x86_64**
  三包（无 x86），x86 属额外预留。
- **每架构构建前必须清 `prefix/<abi>`**：否则上一架构留下的 `libxml2.a`
  会被链接进去，报 `is incompatible with aarch64linux`——且要到 libmpv
  链接期才暴露（2026-09-21 混架构实锤）。
- 构建段末尾自校验：`llvm-readelf` 看架构（Machine/Class）、`llvm-nm` 数
  `ff_dash_demuxer` 与 demuxer 总数、`NEEDED` 列表。工具从
  `depinfo.sh` 的 `v_ndk` 定位（workflow shell 无 NDK bin，不能裸调）。
- **Release 发布**：输入 `release=true` 即创建 Release，资产 = 全部 `.so` +
  `SHA256SUMS` + `MD5SUMS` + `BUILD-INFO.md`（构建时间/提交/依赖版本锚点，
  版本号从 `depinfo.sh` 读可复核）。生成逻辑在
  `buildscripts/make_release_assets.sh`（可本地 `bash -n` 与试跑）。
  tag 缺省 `build-<日期>-<短提交>`，可经 `releaseTag` 指定。
  用户输入一律经 `env` 传入，不直接插值进 `run` 脚本。
  ⚠️ 该脚本的输出目录参数须是**绝对路径**或先转绝对：脚本内部要 `cd` 进
  so 目录，相对路径会失效（首跑实锤 `output-mpv/SHA256SUMS: No such file`）。

**已发布产物**（可直取，免重编）：
`https://github.com/hjdhnx/libmpv-android-video-build/releases`
最新 `build-20260921-156ccf2` 含四架构 `.so` + 校验和 + 构建信息
（四架构实测均含 `ff_dash_demuxer`、demuxer 总数 73、NEEDED 一致）。

### 7.3 按 ABI 拆分插件包（配方，2026-09-21 备料完成，未实施）

当前 `plugin_mpv` 双 ABI（arm64-v8a + x86_64，16MB）。若将来按 ABI 拆包，
**三个目标 ABI = `armeabi-v7a` / `arm64-v8a` / `x86_64`**（与本体
`--split-per-abi` 出包包名一致，即用户口径的"arm32/arm64/x86"）。

每包需 **3 个 so**，来源各异：

| so | 来源 | 四架构齐备度 |
|---|---|---|
| `libmpv.so` | fork 的 Release（`libmpv-<abi>.so`） | ✅ 四个全有（含 x86） |
| `libmedia_kit_native_event_loop.so` | Flutter 构建中间产物 `build/media_kit_libs_android_video/intermediates/library_and_local_jars_jni/release/copyReleaseJniLibsProjectAndLocalJars/jni/<abi>/` | ⚠️ 仅 arm64-v8a / armeabi-v7a / x86_64 |
| `libmediakitandroidhelper.so` | 同上（JNI 库，本体已带一份） | ⚠️ 同上 |

**关键约束**：`media_kit_libs_android_video`（上游 prebuilt AAR）只提供
arm64-v8a / armeabi-v7a / x86_64 —— **没有 x86**。故 x86 只能算"libmpv 已备、
另两个 so 缺"的半成品；实际三包正好落在材料齐备的那三个 ABI 上（与本体一致）。
要真支持 x86 得先让 media-kit 出 x86 prebuilt（Android x86 设备罕见，暂不需要）。

**拆包步骤**（以 armeabi-v7a 为例）：
1. `mkdir -p plugin_mpv/app/src/main/jniLibs/armeabi-v7a`
2. 三个 so 拷入（`libmpv.so` 取 Release 的 `libmpv-armeabi-v7a.so`）
3. `app/build.gradle.kts` 的 `dsplayerPlugin { abiFilters = listOf("armeabi-v7a") }`
4. 升 `versionCode`/`versionName` + `assets/plugin.json` 的 `pluginVersion`
   （双处同步，convention 的 `checkPluginVersion` 强制）
5. `./gradlew assembleRelease` → 拷 `pack/dist/` → 上架市场（改 `market.json`
   与仓库 README；按 ABI 分条目或加 ABI 后缀）

**体积账**：四架构 libmpv 分别 14MB(armv7) / 16MB(arm64) / 17MB(x86) /
19MB(x86_64)；当前合包把用户不需要的 ABI 也塞进去了（16MB 包内含 arm64 +
x86_64 两份），拆包后每包只含一份。

## 八、插件标准：import 型插件统一生命周期（2026-09-10 定稿）

> 用户定稿理念：**import 型插件一律支持 APK 直装**，插件中心识别后一键固化到
> files 并引导卸载 APK。本节为标准定义，新增 import 型插件按此逐项验收。

### 8.1 标准生命周期

```
发布 APK（无 LAUNCHER，不占桌面图标，零权限）
  ├─ 通道 A：用户直装 APK → 插件页卡片识别（包存在 + 版本展示）
  │            → 一键「固化并卸载」→ 跳系统卸载页 → files 稳态
  ├─ 通道 B：插件中心文件导入 .apk/.zip → 同一落盘逻辑 → files 稳态
  └─ files 稳态：卡片展示版本 + 卸载入口（卸载 = 删目录，干净）
三态管理：仅 APK / 仅 files / 并存（并存=版本比对，提示「固化更新」或
「固化后卸载」）——plugins_page 既有实现，所有卡片复用。
```

### 8.2 插件达标矩阵

| 插件 | 载体/固化资产 | 固化方法 | 通道 A 直装 | 通道 B 导入 | 一键固化并卸载 | 达标 |
|---|---|---|---|---|---|---|
| mpv | so（nativeLibraryDir） | `installFromLibDir` | ✅ | ✅ | ✅（标杆） | ✅ |
| qjs | so（nativeLibraryDir） | `installFromLibDir(plugin:'qjs')`（2026-09-10 接线） | ✅（直装即用） | ✅ | ✅ 代码层完成（卡片按钮 + 三态来源 + 并存版本比对；真机验收待做） | 待验收 |
| agent | 资源（APK assets/www） | `installFromInstalledApk`（待新增，读 sourceDir） | 规划中 | 规划中 | 规划中 | 待做 |
| python | 引擎本体（运行依赖 APK 常驻） | 不适用——**例外类**：runtime 引擎直装运行型，`installMode='apk'` | ✅（唯一形态） | ❌ | ❌（不固化） | 例外出格 |
| mediaProxy（binary） | 可执行文件（zip bin/ 或 assets/bin） | `installFromFile`（runtime=="binary" 路由 → `BinaryPluginManager.installFromEntries`） | 规划中（`installFromBinDir` 演进项） | ✅（首通道，2026-09-15 真机验收全过：导入/chmod 700/探活/改参重启/端口占用/杀进程 crashed/自启/卸载） | 规划中（zip 导入无 APK 桌面图标负担，无需固化） | ✅ |

### 8.3 标准落地待办（agent 落地时一并完成）

1. **qjs 卡片补「固化并卸载」按钮**：✅ 2026-09-10 代码层完成——`installFromLibDir`
   泛化 `plugin` 参数（qjs 落 `plugins/qjs` 与探测路径对齐）、`installFromFile`
   按 so 特征路由落盘子目录、`_qjsCard` 补固化按钮 + 三态来源 + 并存版本比对、
   `QjsPluginManager` 补 `isFilesInstalled`/错误文案版 `requestUninstallApk`，
   并修掉 files 命中即跳过 APK 探测导致并存态识别不到的问题；真机验收待做。
2. **插件页卡片按 kind 泛化**：三态管理/版本比对/固化流程抽公共组件，卡片从
   「每插件手写一份」收敛为「kind 决定固化方法 + 数据源」。
3. **PluginCenter.installFromInstalledApk(sourceDir)**：资源型固化方法（agent
   首个消费方），与 `installFromLibDir` 构成两类固化原语：so 类 / assets 类。
4. 后续新增 import 型插件：先在 8.2 矩阵登记行，再按 8.1 生命周期验收。
