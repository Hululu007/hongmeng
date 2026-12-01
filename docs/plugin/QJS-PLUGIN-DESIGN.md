# QJS 插件设计（QJS-PLUGIN-DESIGN）

> 状态：已实施 ｜ 最后更新：2026-10-15 ｜ 关联版本：v0.3.2 ｜ 关联代码：plugin_qjs/ · hjdhnx/qjs_ultra（so 源码仓）
> 目标：把 `tmp/plugins/qjs_packages/` 的 TVBox JS 爬虫执行层（Dart 源码 + QuickJS 预编译 so）
> 落成 DsPlayer 第三款插件 **`plugin_qjs`**（仅 arm64），安装后可执行 QuickJS 能跑的
> TVBox/drpy2 爬虫源，验收基准源 = `tmp/plugins/qjs_packages/test/央视频.js`。
> **实施状态（2026-09-10）**：Phase A-D 已完成并通过真机验收——K60 Ultra 上
> 央视频.js 源 首页 50 部/6 分类 → 详情 30 集 → play → 本地网关代理解密 →
> Exo 出画面（CCTV-13）全链路跑通。插件 APK 3.0MB（`plugin_qjs/`，arm64）。
> 本地网关见 docs/infra/LOCAL-PROXY-MCP-DESIGN.md（G1/G2 完成，mediaProxy P2/MCP 未做）。
> 对齐对象：`plugin_mpv/`（so 载体形态）、`plugin_python/`（源管理/插件中心形态）。

## 一、结论速览（TL;DR）

1. **插件形态选 mpv 式「so 载体插件」，不选 py 式 AIDL 服务插件**。qjs_packages 的执行层
   （tvbox_core/tvbox_native）是**纯 Dart** 代码，插件 APK 里没有 Dart 运行时，抄 py 的
   AIDL 形态意味着在插件进程里用 Kotlin+JNI 重写全部 数千行执行层——现有代码全部作废。
   正确姿势：插件 APK 只携带 `libquickjs_bridge.so`（arm64，6.7MB），宿主进程内 FFI 执行。
2. **执行链路全部现成**：tvbox_core（Spider 协议/JsSpider/宿主全局函数/isolate 调度）+
   tvbox_native（FFI 绑定/同步 HTTP/GBK）+ 5 个真实源的一致性测试基线，宿主侧只需
   「引入包 + 接线」（源收录/路由/缓存/插件中心/UI），无引擎层开发。
3. **新增的唯一大件是宿主本地代理服务**：TVBox 源的 `js2Proxy/getProxy` 播放链路依赖
   它。央视频.js 实证 play 返回 `<proxyBase>proxy?do=js&url=...&_type=m3u8`（加密电视流
   靠 proxy 函数解密出 m3u8），**没有本地代理这类源播不了**，故一期必需（py 插件无此件）。
   该代理为**壳子级组件**（QJS/py 源共用，9978 顺延端口 + siteKey 路由 + mediaProxy +
   MCP 服务），设计独立成文：**docs/infra/LOCAL-PROXY-MCP-DESIGN.md**，qjs 只负责挂接（§七）。
4. 与 py 插件最大差异：**源不下发**。qjs 执行在宿主进程内，源文件直接本地读 +
   依赖模块懒加载同步下载（原版 TVBox 同语义），无 PFD/AIDL/WakeActivity/前台服务。

## 二、现状资产盘点（tmp/plugins/qjs_packages/）

### 2.1 tvbox_core（纯 Dart，零依赖，可直接进宿主）

TVBox 爬虫运行时核心，**刻意零 pub 依赖、不 import Flutter**（desktop/mobile 共享前提）：

| 文件 | 职责 |
|---|---|
| `lib/src/spider/spider.dart` | Spider 统一接口（init/home/homeVod/category/detail/search/play/live/proxyLocal/action/destroy），返回 JSON 字符串，对齐原版 `com.github.catvod.crawler.Spider` |
| `lib/src/spider/js_spider.dart` | **JsSpider**：每源一个 JS 引擎实例；cat 源判定三信号（`__jsEvalReturn`/`BaseSpider`/`lang: 'cat'`，见 §5.4）+ default 导出兼容；`TvBoxModuleLoader` 模块加载（`//bb`/`//DRPY` bytecode + 源码，缺依赖回空模块不炸；协议说明符不拼 base）；`proxyLocal` 双协议（proxy1 通用 / proxy2 catvod） |
| `lib/src/spider/cat_runtime_globals.dart` | cat 源运行时全局注入脚本（`BaseSpider`/`fetch`/`log`/`print`/`md5X`，drpy-node `libs_drpy/drpyInject.js` 等价物，见 §5.4） |
| `lib/src/spider/spider_runner.dart` | **SpiderRunner**：worker isolate 服务循环 + UI 侧异步代理。JS 源的 `req()` 是同步 HTTP，必须跑独立 isolate（原版 `newSingleThreadExecutor` 同语义） |
| `lib/src/spider/module_source.dart` | ModuleSource 抽象（**必须同步**）；`//bb`/`//DRPY` bytecode 解码；404 页面当模块的无效内容判定 |
| `lib/src/host/host_api.dart` | **JsHostApi**——「最不能出错的一层」：向 JS 全局注入 `_http`/`req`/`http`/`getProxy`/`js2Proxy`/`local.get|set|delete`/`cancelByTag`，对齐原版 `Global.java`/`local.java`/`net.js` 的函数名/参数序/返回结构 |
| `lib/src/host/sync_http.dart` | SyncHttpRequest/Response 抽象（buffer 0文本/1字节/2base64、postType、tag 取消） |
| `lib/src/host/storage.dart` | KeyValueStore 抽象（JS `local` 存储的宿主实现位） |
| `lib/src/js/js_engine.dart` | JsEngine 抽象 + 工厂注册表（绑定路线并行：自建 FFI / flutter_qjs_next） |
| `lib/src/model/source_bean.dart` | SourceBean/SpiderKind：api 以 `.js` 结尾→js 源（含 `.js?`），含 `.py`→py，其余→jar |
| `packages/tvbox_core/lib/conformance_suite.dart` | 引擎一致性测试套件（类型映射/宿主函数/模块加载/bytecode，跨包复用） |

### 2.2 tvbox_native（纯 Dart + dart:ffi，仅依赖 ffi 包 + tvbox_core）

| 文件 | 职责 |
|---|---|
| `lib/src/quickjs/qjs_bindings.dart` | quickjs_bridge.c 的 FFI 绑定（~60 个符号：eval/compile/bytecode/module loader/host function/value 读写/stringify/parseJson/memory limit…）；`QjsBridge.open(path)` 打开动态库，支持显式路径（**插件化挂载点**）/环境变量 `TVBOX_QJS_LIB`/平台默认名 |
| `lib/src/quickjs/quickjs_engine.dart` | QuickjsEngine implements JsEngine；三个 `NativeCallable.isolateLocal` 回调（hostCall/moduleLoad/normalize）；⚠ `JsEngineConfig.timeoutMs` 为接口预留**未实现**（so 无 interrupt handler） |
| `lib/src/http/dart_sync_http.dart` | **DartSyncHttpClient**：共享内存握手方案——主 isolate（FFI 调用栈内）写请求后 `sleep` 2ms 轮询忙等，辅助 isolate 用 dart:io 异步请求写回；不用 SendPort（FFI 栈内收不到端口消息）；含取消代际/优雅退出（P1.5） |
| `lib/src/http/gbk_codec.dart` + `gbk_table.dart` | GBK 解码自带表（源 charset=gbk 场景，零外部依赖） |
| `lib/src/platform/ffi_platform_bridge.dart` | PlatformBridge 的 FFI 实现：同步 HTTP=纯 Dart；**jar/py 爬虫明确不支持**；路径/代理参数注入 |

### 2.3 预编译 so（源码已入仓，2026-09-21 起）

`tvbox_native/native/` 下：`android/arm64-v8a/libquickjs_bridge.so`、
`linux/arm64|x64/libquickjs_bridge.so`、`windows/x64/quickjs_bridge.dll`。
构成：QuickJS（`2026-06-04`）+ BoringSSL/lexbor/sqlite3/zlib/wasm3 扩展 +
`bridge/quickjs_bridge.c` 胶水层。

**C 源码与构建链已入仓**：`hjdhnx/qjs_ultra`（2026-09-21 建立，基于上游
AAswordman/Operit 派生 + DsPlayer 的 per-context 回调补丁）。从「黑盒二进制
依赖」转为**可自修、可复现构建**：CI 出四架构 `.so`（Release 可直取），
本地亦有一键脚本（DsPlayer 侧 `tools/qjs_native/build_so.py`）。风险闭环见 §11。

### 2.4 测试基线（现成，直接复用）

- `tvbox_native/test/spider_sources_test.dart`：**5 个真实源**（drpy2 规则源 3 个：
  `[磁]6V新版`/`drpy2-[t3]热片`/`drpy2-30wMV[听]`，经 `lib/drpy2.min.js` 引擎、规则文本
  走 init(ext)；cat 直连源 2 个：`funwx.min.js`/`央视频.js`）跑 home/homeVod/category/search。
- `multi_source_concurrent_test.dart`：A=单 isolate 5 引擎交错；B=5 isolate 并行加载 so——
  **多源并发模型已被验证**。
- `conformance_quickjs_test.dart`/`gbk_codec_test.dart`/`dart_sync_http_test.dart`。
- `test/lib/`：drpy2.min.js、crypto-d2、htmlParser、jinja、jsonpathplus、url_join、模板.js
  ——cat 源的模块依赖族（相对 import，随源分发）。
- `test/央视频.js`：验收基准源，`import './_lib.cntvParse.js'`、init 里 `readColumns()`
  同步 req 拉取栏目表、play 返回 js2Proxy 代理 URL（见 §七）。

## 三、架构决策：so 载体插件（对齐 plugin_mpv），非 AIDL 服务插件（py 式）

### 3.1 为什么不能抄 py 的 AIDL 形态

py 插件的 AIDL 形态成立的前提是「执行引擎（Chaquopy Python）**在插件 APK 内**」，
AIDL 只传 JSON 字符串。而 qjs_packages 的执行层是 Dart 代码——**插件 APK 里没有 Dart
虚拟机**。若坚持独立进程，必须在插件进程内用 Kotlin + JNI 重写：QuickJS 绑定、同步
HTTP、模块加载、宿主全局函数、Spider 调度（≈ tvbox_core/tvbox_native 全部 + manager）
——现有 数千行 Dart 代码与其测试基线全部作废，且「最不能出错」的 JsHostApi 契约层
要重抄一遍。收益只有进程隔离，而 TVBox 原版（含所有 Flutter 系壳子）都是
进程内执行，风险面（第三方 JS 崩溃带崩宿主）由 QuickJS 的 memory limit +
isolate 隔离 + 调用级超时兜底（§5.3）。

### 3.2 选定形态

```
plugin_qjs APK（com.dsplayer.plugin.qjs）
  └─ jniLibs/arm64-v8a/libquickjs_bridge.so   ← 唯一有效载荷（同 plugin_mpv 模式）
宿主（Android 主进程）
  ├─ PluginCenter 检测/固化（复用 mpv 链路：nativeLibraryDir 或 files 目录）
  ├─ QjsBridge.open('<libDir>/libquickjs_bridge.so')  ← qjs_bindings 现成的显式路径入口
  └─ worker isolate × N：JsSpider + JsHostApi + DartSyncHttpClient（源执行全在宿主进程）
```

跨包加载 so 的可行性已被 mpv 插件实锤（`nativeLibraryDir` 系统解压目录 dlopen，
`useLegacyPackaging=true`；不受 targetSdk 28 W^X 限制）。模拟器不可用与 mpv 同理
（arm64-only so，houdini/x86_64 环境无法加载），MPV 验证需真机的结论同样适用。

### 3.3 与两个已有插件的对齐矩阵

| 维度 | 抄谁 | 说明 |
|---|---|---|
| 插件包形态（无 LAUNCHER/StubActivity/零权限/gradle/签名/版本双处同步） | **plugin_mpv** | 纯 so 载体，逐条照抄 |
| PluginCenter 元数据/installMode/导入固化/插件页卡片 | **plugin_mpv** | `installMode: "import"`，zip/apk 解包提取 so 链路现成 |
| 源收录（配置 type=3 判定进 sites）/源存储语义/源管理页/结果缓存/忙冷却/T4 路由 | **plugin_python** | 「py-online/py-local」镜像出「qjs-online/qjs-local」 |
| so 加载方式（nativeLibraryDir→dlopen） | **plugin_mpv** | KernelPluginManager.queryNativeLibDir 同款查询，但走 PluginCenter 泛化 |
| 执行层 | **qjs_packages 现成** | tvbox_core/tvbox_native + SpiderRunner，无开发 |
| 不抄 | — | AIDL/PySpiderService/WakeActivity/前台服务/POST_NOTIFICATIONS/源 PFD 下发/py 的 engine.manager（isolate+内存限制替代 LRU 实例管理） |

## 四、plugin_qjs 插件工程

### 4.1 目录结构（与 plugin_mpv 逐位对齐）

```
plugin_qjs/
├── settings.gradle.kts            # rootProject.name = "DsPlayer QJS Engine Plugin"
├── build.gradle.kts               # AGP 9.1.0（同 plugin_mpv/plugin_python）
├── gradle.properties              # JDK24 钉死 + org.gradle.offline=true（验证后）
├── gradle/wrapper/...             # Gradle 9.3.1
├── gradlew / gradlew.bat / local.properties(gitignore)
└── app/
    ├── build.gradle.kts           # 见 §4.3
    └── src/main/
        ├── AndroidManifest.xml    # 见 §4.2（零权限、无 LAUNCHER）
        ├── assets/plugin.json     # 见 §4.4
        ├── jniLibs/arm64-v8a/libquickjs_bridge.so   # 从 qjs_packages 拷入
        └── kotlin/com/dsplayer/plugin/qjs/StubActivity.kt  # 打开即 finish，同 mpv
```

### 4.2 AndroidManifest（零权限——网络全在宿主进程）

```xml
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <application
        android:label="DsPlayer QJS 引擎"
        android:icon="@android:mipmap/sym_def_app_icon">
        <!-- 占位组件（无 UI，打开即 finish）：不注册 MAIN/LAUNCHER——
             插件由本体跨包 dlopen 消费，无需桌面入口（与 mpv/py 一致） -->
        <activity
            android:name=".StubActivity"
            android:exported="true" />
    </application>
</manifest>
```

对比：mpv 零权限（仅内核 so）；py 需要 FGS/INTERNET/POST_NOTIFICATIONS 三件。
qjs 的网络请求发生在**宿主**进程（DartSyncHttpClient），插件 APK 无任何组件被拉起，
**零权限**是正确形态，勿照抄 py。

### 4.3 build.gradle.kts 关键段

```kotlin
android {
    namespace = "com.dsplayer.plugin.qjs"
    compileSdk = 36
    defaultConfig {
        applicationId = "com.dsplayer.plugin.qjs"
        minSdk = 24
        targetSdk = 36                       // 同 mpv（无组件被拉起，无 FGS 诉求）
        versionCode = 1
        versionName = "1.0.0"
        ndk { abiFilters += listOf("arm64-v8a") }   // 需求明确：仅 arm64
    }
    packaging { jniLibs.useLegacyPackaging = true } // so 压缩存储，安装时解压到 nativeLibraryDir
    signingConfigs { create("release") { /* 本机 debug keystore，同 mpv/py */ } }
    buildTypes { release { isMinifyEnabled = false; signingConfig = signingConfigs.getByName("release") } }
}
```

无 AIDL（`buildFeatures.aidl` 不需要）、无 externalNativeBuild（so 直放 jniLibs）、
无 Chaquopy。**插件升版本双处同步**：`versionName/versionCode` + `assets/plugin.json`
的 `pluginVersion`（插件中心展示读后者，2026-09-10 实锤纪律）。

### 4.4 assets/plugin.json

```json
{
  "name": "DsPlayer QJS 引擎",
  "kind": "qjs-engine",
  "pluginVersion": "1.0.0",
  "component": "quickjs",
  "componentVersion": "<so 内 quickjs-ng 版本，实施时实测定>",
  "installMode": "import"
}
```

`installMode: "import"` = mpv 同款：PluginCenter 既支持 APK 直装检测
（`queryNativeLibDir` 式探测 + `PluginMetaReader` 读元数据），也支持 zip/apk 文件导入
固化到 `<appSupport>/plugins/qjs/`（files 路线顺带覆盖未来 Windows 桌面形态，§九）。
PluginCenter 现有防呆（`installMode=='apk'` 拒绝导入）不影响 qjs；无元数据含
`libpython*` 拒绝规则不涉及。**PluginCenter 需新增**：按 kind 识别 qjs 包
（或最简：按 so 文件名 `libquickjs_bridge` 识别，零元数据也能兜底）。

### 4.5 构建与发布

`cd plugin_qjs && ./gradlew assembleRelease` → `pack/dist/DsPlayer-QJS-<ver>-arm64.apk`
（发布渠道同 docs/plugin/PLUGIN-DISTRIBUTION.md）。构建环境铁律同 plugin_mpv（JDK24 钉死、
首构建临时开网、验证后 `org.gradle.offline=true`）。

## 五、宿主执行层移植

### 5.1 包引入方式：path 依赖（推荐）而非拷贝

把 `tmp/plugins/qjs_packages/{tvbox_core,tvbox_native}` 挪进仓库
`packages/`（建议路径 `packages/tvbox_core`、`packages/tvbox_native`），宿主
pubspec 加两个 path 依赖。理由：两包自带 **9 个测试文件**（tvbox_native 6：
conformance/5 源基准/并发/GBK/同步 HTTP/spider_api；tvbox_core 3：module_source/
config/conformance 占位——套件实体在 packages/tvbox_core/lib/conformance_suite.dart），拷进 lib/ 会脱管这些基线；两包刻意零 Flutter 依赖，path 依赖
不影响 obfuscate 出包。宿主新增 hosted 依赖仅 `ffi` 一个——**弱网三步铁律适用**
（先查 pub.dev SDK 约束、逐个 pub add 后台跑、报错看完整输出）。

### 5.2 so 加载链路（挂接 PluginCenter）

so 加载链路（挂接 PluginCenter，已实现在 `lib/services/qjs_plugin/qjs_engine_host.dart`）：

1. 探测序（对齐 `KernelPluginManager.mpvAvailability`）：files 目录
   （`<appSupport>/plugins/qjs/`）→ APK 安装（包名 `com.dsplayer.plugin.qjs` 可见 +
   `nativeLibraryDir` 含 `libquickjs_bridge.so`）。
2. 加载：`QjsBridge.open(path: '<libDir>/libquickjs_bridge.so')`——qjs_bindings 的
   `open({String? path})` 是现成入口；**`QjsBridge._instance` 是 isolate 内静态单例**，
   每个 worker isolate 各自 open（dlopen 引用计数，无碍；静态字段不跨 isolate 共享，
   UI isolate 不需要加载）。
3. 桌面 dll（远期）：`QjsBridge._open` 已支持 Windows 默认名 `quickjs_bridge.dll`。

### 5.3 isolate 模型与生命周期（对齐 py 的 manager 性能层）

- **每源一个 worker isolate**（`SpiderRunner.spawn(entryPoint)`，entryPoint 为
  顶层函数并标 `@pragma('vm:entry-point')`；spider_runner.dart 头注释已给模板）。
  多源并发 = 多 isolate 并行（multi_source_concurrent_test 路线 B 已验证）。
- **常驻池上限 + LRU 逐出**（对齐 py manager 的 LRU30/IDLE_EXPIRE 语义）：建议
  上限 4~6 个常驻源 isolate，空闲 10min 销毁；引擎 memory limit 64MB/个
  （`JsEngineConfig` 默认）天然封顶内存。
- **超时/忙冷却**（对齐 py）：调用级 30s Future 超时 → `markEngineBusy(siteKey)` 5s
  拒新 + **销毁重建该源 isolate**（JS 死循环无 interrupt handler 可救，重建是唯一
  恢复手段；spider.destroy() + isolate.kill）。UI isolate 永不执行 JS，界面不卡。
- 方法级合并等待（`sha1('key|method|args')` 指纹）照抄 py_plugin_manager。

### 5.4 同步 HTTP 与模块源（联网补依赖）

- JsHostApi 注入的 `http` = `DartSyncHttpClient()`（worker isolate 内创建）。
  忙等发生在 worker 的 OS 线程，UI 无感；TLS 走 dart:io/BoringSSL，Android OK。
  注意：单请求缓冲上限 1MB（请求 JSON = URL + headers，正常源远够）；2ms 轮询的
  CPU 代价仅在请求在途期存在。
- **ModuleSource 实现 = 本地缓存优先 + 未命中同步下载**。这是对接口注释
  （「网络下载须在引擎初始化前完成」）的有意偏离：cat 源的依赖树不可静态枚举
  （任意模块内都可能出现相对 import），且原版 TVBox `FileUtils.loadModule` 本就是
  同步下载。技术可行性成立：loadSync 发生在 worker isolate 的 FFI 栈内，
  DartSyncHttpClient 的握手辅助 isolate 是新 spawn 的，不受影响。
  缓存布局见 §6.2；cheerio/crypto-js 大模块走 `saveBytecode` bytecode 缓存
  （js_spider 内置该优化，二次启动零编译）。
- **`assets://` 库目录协议（2026-10-06 实装；2026-10-15 续修）**：cat 生态源
  `import … from 'assets://js/lib/<file>'`（FongMi 语义 = 读 APK 内置
  assets/js/lib，库打进包体；drpy-node 语义 = 重写到 spider/catLib）。本实现取
  drpy-node 语义——`resolveAssetModule`（tvbox_core/module_source.dart）把
  `assets://js/lib/<file>` 映射到 `<sdcard>/dsplayer/catLib/<file>`，三个模块
  解析入口统一接入（`TvBoxModuleLoader.normalizeName` / `JsSpider._resolveDep`
  / `_CacheModuleSource._resolve`，后者并顺带修正 `/` 开头绝对路径在 http base
  下被 Uri.resolve 拼坏的既有不一致）。库文件不进 APK/插件包，由市场
  **catLib 库包**（type=source，`plugins/catlib/`，303KB zip / 8 文件 1.1MB，
  target=dsplayer）分发安装，装完即生效（worker 实时读盘，bytecode 缓存照常）；
  目录候选由宿主组装进 `QjsWorkerConfig.assetLibDirs`（worker 读不到
  path_provider；`:qjs` 进程隔离通路经 `QjsSpawnConfig.assetLibDirs` 注入——
  此前漏注入会让引擎进程直接抛 MissingPluginException，全部 qjs 源 spawn 失败）。
  库包不含 drpy-node 服务端的 `libs_drpy/` 依赖树（alist.js 的
  `../../libs_drpy/drpyCustom.js` 一行）——那属服务端内部布局，按「改源适配」
  原则由源侧改 import 或本地化处理。
  **2026-10-15 续修（真机取证：K60 Ultra 检测页 `…/cat/assets://js/lib/mod.js`
  报错）**：①**协议说明符是绝对引用，禁止拼 base**——`assets://` 未命中 catLib
  时旧行为拼出 `http://host/cat/assets://…`（无效 URL → 网关 404 → 空模块 →
  「Could not find export」误导报错），现由 `isProtocolModuleSpec` 三入口统一
  短路，报告文案保留协议名 + 一次性可操作提示（`hintMissingAssetModule`：
  指出探测目录与「装 catlib 库包」的处置）。
- **cat 源运行时面（2026-10-15，drpy-node cat 引擎等价物）**：cat 源判定
  `JsSpider.isCatSource` 三信号——`__jsEvalReturn`（drpy 系直连工厂）、
  `BaseSpider`（drpy-node 类继承约定，`class Spider extends BaseSpider`）、
  `lang: 'cat'`（drpy-node `@header` 标记，`init(cfg)` 型源全靠它）。判定命中即
  `_ensureCatGlobals` 注入 **`cat_runtime_globals.dart`**：`BaseSpider`（构造器把
  home/category/search/play/homeVod/proxy 别名到 *Content 方法上，宿主包装器靠它
  找到方法；自带 `fetch(url, options, headers)` 门面 = 第三参头 + `data` 解析
  JSON、失败回落原文）、`log/print`→console.log、`md5X`（走 so crypto）。
  **漏注入的实锤症状**：`class Spider extends BaseSpider` 求值抛 ReferenceError
  → 主模块导出落空 → 「爬虫未在全局对象上导出 J…」（甜圈短剧[短] 等 6 源）。
  `init` 侧 `decodeCatExt` 对齐 drpy-node `libs/catvod.js`：gzip+base64
  （`H4sI` 前缀，drpy-node 对 alias 形态 ext 的压缩）解压 + `../json/<file>` 拼
  服务 json 静态目录 URL（`<api origin>/json/…`，alist 的 drives 配置形态）。

### 5.5 local 存储（JS `local.get/set/delete`）

`KeyValueStore` → 宿主 Hive 落一个独立 box（key 已含 `cache_{rule}_{key}` 前缀 +
siteKey 隔离，js_spider/host_api 现成），或最简先落内存 + 退后台持久化。一期建议
独立 box 直落（量小，写频低）。

## 六、源管理与 T4 路由整合（对齐 py 体系）

### 6.1 源形态与收录判定

T3 爬虫源按 api 分两型（spider_sources_test 已给出两种装载范式）：

| 型 | api 指向 | 装载方式 | 例子 |
|---|---|---|---|
| **cat 直连型** | 爬虫本体 .js（含 `__jsEvalReturn` 或 default 导出） | api 文件直接作 spider 主模块加载；cat 判定命中即注入四件套 + 运行时面（`BaseSpider` 等，见 §5.4） | 央视频.js、funwx.min.js |
| **drpy-node cat 生态型** | 爬虫本体 .js（`class Spider extends BaseSpider` 或头标 `lang: 'cat'`） | 同上（api 常为 drpy-node 服务 `/cat/<file>.js`，worker 下载后即本地执行）；`init(cfg)` 收 cfg 对象，`cfg.ext` 经 `decodeCatExt` 预处理 | 甜圈短剧[短].js、alist.js、嗷呜动漫[漫].js |
| **drpy2 引擎型** | 引擎 js（drpy2.min.js 等），规则在 ext | api=引擎文件；ext **原样透传** `init(ext)`——drpy2 引擎内部识别 URL（自行 req 拉取）或规则文本（测试即传文本，等价工作）；若实测个别引擎不拉 URL，再由壳子预取文本兜底（drpy2 内部 eval 规则，pdfh/pdfa/request 由引擎自带） | TVBox 配置 `drpy2_*`/`catvod_*` 条目 |

收录点 `site_service._parseConfigInto`：现有逻辑只收 `type=4` 与 `type=3 && api 含 .py`；
扩展为 `type=3 && api 含 .js`（`.js?` 也算，对齐 source_bean.dart SpiderKind 判定）
→ `site.sourceType = 'qjs-online'`（drpy2 引擎型同样收录，ext 处理见上）。
`_rebuildSites` 自愈过滤同步加 `qjs-online` 条款。`t4.dart` 仿 `isPy` 加
`bool get isQjs`。本地导入源 = `qjs-local`（镜像 py-local：sdcard
`/storage/emulated/0/dsplayer/spider/js/<目录或文件>`，显示名取文件名/rule.title，
key 前缀 `local_js_`）。

### 6.2 源存储（与 py 的三位置语义对齐，但**无插件运行时缓存层**）

1. **qjs-online 缓存**：`<appSupport>/js_cache/<sha256(api主文件)>/` 目录——
   `main.js`（api 主文件）+ `modules/`（按需同步下载的依赖模块，按 normalizeName
   相对路径落盘）+ `meta.json`（源 URL/下载时间/ext 快照）。索引存 site box
   `jsCacheIndex`（镜像 pyCacheIndex）。下载用裸 HttpClient（**勿走 T4Request.dio**，
   全局 responseDecoder 破坏原始字节——py 实锤同款纪律）。
2. **qjs-local 真源**：sdcard `spider/js/` 直接读；依赖模块从同目录解析。
3. ~~插件运行时缓存~~：不存在——执行在宿主进程，源文件本地直接可读，无 PFD 下发。

### 6.3 T4Client 路由与 QjsSpiderClient

- `t4_client.dart` 仿 `_py` 挂 `QjsSpiderClient? _qjs`：`site.isQjs` 时六方法转
  `QjsSpiderClient`（新建 `lib/services/qjs_plugin/qjs_spider_client.dart`，
  对齐 py_spider_client 结构：30s 超时、结果短 TTL 缓存（home 5min/category 60s）、
  home+homeVod 并行、category 空闲预取下一页——py 的性能层全套照抄）。
- 协议映射（SpiderRunner 命令 → TVBox Spider 方法）：`homeContent(filter)` +
  `homeVideoContent()` / `categoryContent(tid,pg,filter,extend)` / `detailContent(ids)` /
  `searchContent(wd,quick,pg)` / `playerContent(flag,id,vipFlags)` / `action`。
  与 py 客户端的同构差异点：js 侧 `detail` 只把**首个 id** 传给 JS（js_spider 现成行为，
  `ids.first`）；py 侧按服务端 api.js 传 ids 数组（源内自取 array[0]）。两边各自由其
  执行层适配，宿主客户端不用关心。
- `detail`/`search` 返回的 vod 列表结构同 TVBox（vod_id/vod_name/vod_pic/vod_remarks），
  `_parseVodList` 可与 py 共享或复制（T4Vod.fromJson 直用）。

### 6.4 play 结果与播放链路

`play` 返回原始 JSON（`{parse, playUrl, url, header, flag, ...}` TVBox 形态，hipy
py 源同血统）→ 仿 py 的 `playRaw()` 直接进既有 `PlayResolver` 管线。返回的
header 注入播放器走既有 resolvePlayHeaders 链。`playerContent` 之外若源声明
`sniffer`/`isVideo`（Spider 接口有），一期不接（DsPlayer 自有嗅探器已覆盖）。

## 七、本地代理挂接（js2Proxy，一期必需）

> 代理服务本体是壳子级组件，设计见 **docs/infra/LOCAL-PROXY-MCP-DESIGN.md**（9978 顺延端口、
> siteKey 路由、mediaProxy 流代理、/mcp 源调试）。本节只写 qjs 的挂接点。

### 为什么必需（央视频.js 实证）

```js
// 央视频.js init：
js2Base = await getProxy(true) + '&url=';
// play（334 行）：电视流/高清流全部经代理返回（内容需解密/拼接）：
urls.push('2000Proxy', js2Base + encodeURIComponent(liveUrl) + '&_type=m3u8');
// 430 行 async function proxy(params)：代理回调，输出解密后的 m3u8
```

play 返回的是 `<proxyBase>proxy?do=js&...&url=<enc>`，播放器请求它时必须由**宿主**
回调 JS 的 `proxy(params)` 拿到真实内容回写。原版 TVBox 的 9978 端口干的就是这件事。

### qjs 挂接点

- **不自建 server**：壳子网关（`lib/services/gateway/`）持有 `HttpServer`，qjs 侧在源
  isolate 初始化时注入 `proxyBaseUrl = 'http://127.0.0.1:<网关端口>/proxy/<siteKey>/'`
  ——**siteKey 必须内嵌在 base 路径里**：host_api 的 `getProxy()` 只产出 `{base}proxy?do=js`
  （不带任何 siteKey，央视频实况），路由信息只能由 base 携带；拼出的
  `/proxy/<siteKey>/proxy?do=js&url=...` 命中网关路径路由（js2Proxy 形态则自带 siteKey
  query，冗余无害）。`localProxyBaseUrl` 不需要——单机播放一律本机回环，host_api 已兼容
  缺省回退。
- **worker isolate 命令扩展**：网关收到 `/proxy/<qjs源>/...`（路径内嵌 siteKey）或
  `/proxy?siteKey=<qjs源>&...` 后向该源 worker
  isolate 发 `proxyLocal` 命令（**spider_runner.dart 需扩展此命令**，这是 tvbox_core
  唯一的功能性改动点），worker 调 `JsSpider.proxyLocal(params)` 返回
  `[code, contentType, body(Uint8List), headers?]` 四元组 → 网关写 HttpResponse；
  worker 串行执行（与常规调用排队，原版同语义）。源已被逐出常驻池 → 502。
- 双协议分流由 js_spider 现成承担：`params.from == 'catvod'` → `_proxy2`，否则
  `_proxy1`；m3u8 响应的 Content-Type 取四元组 headers（js_spider 已解析）。

## 八、插件中心与 UI、DebugAutomation

- **插件页**（plugins_page）新增「QJS 引擎」卡片：镜像 Python 卡片结构（已装检测/
  版本双概念展示/导入按钮/一键转换 files/卸载跳系统页），复用 PluginCenter 现成
  链路，新增仅卡片本体。
- **源管理页**：镜像 `py_sources_page.dart` 建 `qjs_sources_page.dart`
  （qjs-online 缓存管理 + qjs-local 导入/删除）。
- **DebugAutomation**：零新增 action——qjs 源进 sites 后，现有
  `source <名>` / `play` / `dump` 全链路直接覆盖 qjs 源验收（dump 可顺带带出
  sourceType）。不新造通道（ponytail）。
- 语义化 id / UiActions：无新自绘控件，不涉及。

## 九、平台矩阵

| 平台 | 一期 | 说明 |
|---|---|---|
| Android arm64 真机 | ✅ 交付目标 | plugin_qjs APK；模拟器不可用（arm64-only so，同 mpv 的 houdini 结论） |
| Android 32 位 | ❌ | 需求明确仅 arm64；so 也只有 arm64 |
| Windows 桌面 | 后置 | `windows/x64/quickjs_bridge.dll` 现成；走 PluginCenter files 导入即可，无 APK 概念；等 Android 侧验收后小改挂载 |
| Linux | 后置 | 同上（native/linux so 现成） |

## 十、测试与验收计划

1. **包级基线（零成本，随 path 依赖带入）**：`packages/tvbox_native` 下现成测试全绿
   （conformance/5 源/并发/GBK/sync_http）——真机 so 用
   `TVBOX_QJS_LIB` 指向解压后路径可跑同一套。
2. **宿主单测**：源收录判定（type=3 .js/.py 混合配置）、jsCacheIndex 持久化、
   proxy server 路由（本地起真实 server + 假源回调）。
3. **真机验收（DebugAutomation 全链路）**：
   - 装插件 → 插件中心识别 → 导入央视频.js（本地或在线）→ `source 央视` →
     `play`：电视流应出画面（proxy 解密链路打通的铁证）；
   - home/category/detail 各环节截图 + logcat（`[DSDEBUG]`）；
   - drpy2 型源（6V新版）跑 home/category/search；
   - 异常路径：杀进程重启恢复、断网补依赖、超时源忙冷却 + isolate 重建。
4. **体积验收**：插件 APK ≈ 7MB 内（so 6.7MB 压缩后更小）；宿主本体增量 ≈ 0
   （Dart 代码 + ffi 包）。

## 十一、风险与未决问题

| # | 风险/未决 | 影响 | 处置 |
|---|---|---|---|
| 1 | ~~**so 黑盒**：quickjs_bridge.c 源码与构建脚本不在仓，bug 无法自修~~ | ~~高~~ | **已闭环（2026-09-21）**：源码 + 构建链入仓 `hjdhnx/qjs_ultra`（含四架构 CI 与 Release 发布）；per-context 补丁即在此仓维护，跨 isolate SIGABRT 已修并真机验证 |

### 实施实锤（2026-09-10 真机，勿重蹈）

1. **cat 源 async 方法**：`home/detail` 等 `async function` 返回 Promise，引擎 FFI
   拿不到落定值——js_spider 根模板为每个方法生成 `__w_*` 同步包装（结果写全局
   `__rd/__rv`），Dart 侧循环 executePendingJobs + 2ms 忙等轮询（包级测试
   `isA<String>` 断言宽松从未暴露此洞）。
2. **Windows dll 缺陷**：`evaluateModule` 任何 import 必崩（RtlFreeHeap 堆损坏；
   基础 eval/宿主函数正常）——桌面 dll 路径不可用，验证一律走 Android 真机 so。
3. **PlayResolver urls**：TVBox play 返回 `{"parse":0,"urls":[flag,url,...]}` 扁平
   数组（非 `url` 键）——play_resolver 已扩展（映射多画质 qualities）。
4. **toBytes=1**：JS proxy 五元组第 5 元=1 时 content 是 base64（央视频分片实况），
   必须解码为字节再回写——js_spider._proxy1 已实现。
5. **代理 base 的 siteKey 必须百分号编码**：中文 key 未编码 → 网关 Uri 解析抛
   FormatException，播放器侧静默挂起——proxyBaseFor 已用 Uri.encodeComponent。
6. **worker isolate 日志**：stderr 在 Android 不进 logcat——worker 内用 `print`
   （走共享 stdout → I/flutter），qjs_worker.debugLog 已定版。
| 2 | **引擎无墙钟超时**（timeoutMs 未实现，无 interrupt handler） | 中 | 调用级 30s 超时 + 忙冷却 + 销毁重建 isolate（§5.3） |
| 3 | **drpys 配置的 drpy2_*/catvod_* 条目 ext 实际形态**（URL/文本/JSON）未实测 | 中 | 实施第一步抓真实 T4 配置确认；ext 预取逻辑按实测写 |
| 4 | drpy2.min.js 引擎版本兼容（test/lib 的 vs 各配置源的） | 中 | 源自带引擎文件按源分发（缓存目录按源隔离已保证）；不全局共用一份引擎 |
| 5 | `proxyLocal` 需扩展 spider_runner（tvbox_core 唯一功能改动） | 低 | 上游意识明确（Spider 接口已含 proxyLocal），改动小 |
| 6 | 共享内存握手单请求 1MB 上限；2ms 忙等 CPU | 低 | 正常源远够；超限按既有异常路径返回空响应 |
| 7 | 第三方 JS 质量（死循环/巨内存/恶意） | 中 | memoryLimit 64MB + isolate 崩溃仅毁该源 + 超时重建；不做 JS 沙箱审计（原版同水位） |
| 8 | 弱网新增 `ffi` 依赖 | 低 | 三步铁律（AGENTS.md 2026-09-07 条款） |

## 十二、分阶段实施（建议）

- **Phase A 插件工程**：plugin_qjs 目录 + so 拷入 + gradle 全套 + 真机装包 dlopen
  冒烟（一个 dart CLI 式自检即可验证 `QjsBridge.open` + evaluate 1+1）。
- **Phase B 包引入与引擎挂载**：packages/ 挪正 + pubspec path + ffi 依赖 +
  现成测试全绿（desktop 上先跑通，TVBOX_QJS_LIB 指 windows dll）。
- **Phase C 宿主接线**：PluginCenter kind/qjs 卡片 + so 探测加载 +
  QjsSpiderClient + SpiderRunner 池 + site_service 收录/路由 + 源缓存存储。
- **Phase D 本地代理**：壳子网关骨架（LOCAL-PROXY-MCP-DESIGN G1）+ spider_runner
  `proxyLocal` 命令 + 央视频电视流出画面（真机）。
- **Phase E 验收出包**：§十清单全过 → pack/dist 出 APK → 文档（本文件 +
  SOURCE-COMPAT 补 T3 js 源差异条目）+ ROADMAP 勾选。

## 十三、明确不做（YAGNI）

- AIDL/独立进程/前台服务/WakeActivity/POST_NOTIFICATIONS——无服务进程，全不适用。
- jar 爬虫 / py 经 qjs 桥（ffi_platform_bridge 明确不支持，DsPlayer 已有独立 py 插件）。
- WebView 型源、`sniffer`/`isVideo` 接口对接（自有嗅探器覆盖）。
- JS 源文件头元数据约定（py 的 @header）——TVBox 源元数据在配置条目里，本地源用
  文件名/rule.title，不新造格式。
- 多 ABI 插件包、Windows 一期交付、flutter_qjs_next 第二绑定路线（conformance
  已为未来切换留了口子，但一期只做自建 FFI）。

## 附录：dr2 在线源适配实装与性能优化待办（2026-09-11）

现状：**凑合跑通**。在线 dr2 源（api 含 drpy2 的引擎 js）由 QjsRunnerPool 拦截，
改走内置 quickjs 适配包（`assets/qjs/drpy2/`，与 `packages/test/lib` 同源的
drpy2.min.js + jinja/模板/htmlParser(Jsoup 含 pdfh/pdfa/pd/pdfl)/crypto-d2/
jsencrypt-d2/jsonpathplus/url_join 八文件闭包），ext 原样透传由引擎 req 拉取
源规则。求值不走 module 通路——quickjs-ng 对含 import 依赖的 module 求值不可
靠（依赖顶层执行完成而求值根 job 被静默丢弃 / 直接求值主模块引擎永久等待，
两台真机实锤），由 JsSpider 的 bundle 拍平改写成单个 script（IIFE + __sp_load
注册表，惰性+缓存；named/default/side import 支持，含中文绑定名），宿主注入
pdfh/pdfa/pd/pdfl（绑定 htmlParser 的 Jsoup）。

**性能优化待办**（当时选择稳定性优先，以下按收益排序）：

1. **多实例 pool 恢复**：quickjs 桥的 `setCallbacks` 是全局静态注册（单组
   host-call/module-load/normalize trampoline），多引擎并存时后建 isolate 的
   trampoline 覆盖前者，旧 worker 的 JS 一调宿主函数即 SIGABRT「Cannot invoke
   native callback from a different isolate」（多源来回切闪退实锤）。现约定
   进程内单实例：切源必须杀旧建新（destroy → 等 onExit 800ms → 强杀兜底，
   约 2-3s）。优化方向：桥提供 per-runtime 回调注册后，恢复 maxIdle>1 的
   多源并存缓存，来回切免重建。
2. **拍平产物缓存**：每次 initialize 对 drpy2.min.js 全依赖树重新改写+编译
   （~250KB script）。可按源缓存拍平产物文本（或编译字节码），以依赖文件
   mtime+api 失效。
3. **crypto-d2/jsencrypt-d2 黑名单**：两库（WebCrypto/rollup 产物）求值必
   栈溢出/挂死（真机+桌面实锤），现跳过求值用 Proxy 递归桩占位——涉及加密
   的源解析降级为空数据。待定位 polyfill 卡死根因或桥补 WebCrypto 后移除
   黑名单。
4. **桌面 dll 不可用作 module/大脚本回归**：quickjs_bridge.dll 的 module
   import 场景堆崩（RtlFreeHeap）且行为与真机 so 不一致；桌面回归只覆盖
   script evaluate 路径（tmp/d2_selftest.dart）。
5. 宿主函数（req/http 等）闭包抛异常已统一转 JS Error（native callback 内
   Dart 异常穿透会 SIGABRT，引擎层已整体兜底封死），但具体错误文本偏粗
   （桥 _takeExceptionMessage 对部分场景只返回 "JS exception"），排障依赖
   worker 日志落盘（js_cache/*/worker.log，荣耀等 ROM logcat 全盲时的主通道）。
