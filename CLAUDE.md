# DsPlayer

> **双文件约定**：本文件与 `AGENTS.md` 内容逐字一致，`CLAUDE.md` 是唯一源文件。
> 要改内容请**只改 `CLAUDE.md`**；`AGENTS.md` 是 pre-commit 钩子（`.githooks/pre-commit`）在提交时自动复制的镜像。
> 新环境启用钩子（clone 后执行一次）：`git config core.hooksPath .githooks`。

AI 多功能智能规则聚合壳子：跨平台应用外壳 + 内置浏览器 + 规则编辑器 + 运行环境管理工具
（Flutter 3.47.2 + GetX + Hive + media_kit / video_player）。**产品定位**：本软件不是"给某个
具体协议用的影视播放器"，而是**通用规则聚合与运行环境管理工具**——靠「浏览器 + 规则编辑器 +
运行环境管理」这套通用工具链存活；对外文案一律不强调影视属性、不把任何具体协议写成产品定义
（协议名只在技术文档与源开发者指南里作为实现细节出现）。

交付：Windows setup + Android APK + 可选 MPV 内核插件 APK。

## 常用命令

```bash
# 前置：确认 flutter 在 PATH 上，版本必须是 3.47.2（fork 依赖耦合，勿升级）。
flutter --version

# analyze/test/build 一律加 --no-pub：flutter 的隐式 pub get 不带 --offline，
# 弱网下 git 依赖解析会挂十几分钟并以 exit 128 收场，症状酷似「缓存损坏」。
# 需要解析依赖时显式跑一次 `flutter pub get`。
flutter analyze --no-pub    # 质量门：No issues found（0 error/0 warning/0 info）
flutter test --no-pub       # 全量离线测试
flutter test --no-pub --exclude-tags=live     # 默认快速全量（排除需要外部服务的 live 用例）
flutter test --no-pub test/sniffer_test.dart  # 跑单个测试文件

flutter build apk --release --split-per-abi --obfuscate --split-debug-info=build/symbols --no-pub
flutter build windows --release --no-pub
cd ext/plugin_mpv && ./gradlew assembleRelease   # MPV 内核插件 APK（独立 gradle 工程）
```

### 出包约定

- 出包统一走 `tools/dev.ps1 build-release`（已内置完整参数）。
- `--obfuscate` 用于体积/加固，**debug 包一律不混淆**（崩溃可读性第一）。
- `build/symbols` 是混淆后的符号映射表：**只本地留存用于还原崩溃栈，绝不可随包外发**
  （`.gitignore` 已覆盖）。
- 混淆管 **Dart 层**；Kotlin dex 层不受 Dart 混淆保护。

### 验证提效

- **改动面验证**：`tools/dev.ps1 verify` 自动算 git 改动面的受影响测试集（import 一跳闭包）
  并排除 live 跑，10~40s。命中集是下限保护（防漏跑），不是充分覆盖。
- `flutter analyze` + 全量 `flutter test` 收尾只跑一次（提交/发版前），中途迭代不跑——
  analyzer 冷启动 2-5 分钟，反复冷跑纯烧时间。
- **提交前必须 analyze 零问题**（No issues found——0 error/0 warning/0 info）。
  IDE「问题」面板与 `flutter analyze` 是同一 analyzer + 同一份 `analysis_options.yaml`，
  本地 analyze 干净 = IDE 干净。**pre-commit 已自动卡这道门**（`.githooks/pre-commit`
  的 dart_analyze 段），任何 error/warning/info 直接拒绝提交。
- Windows 上把项目目录、Flutter SDK、Pub Cache、GRADLE_USER_HOME 加入 Windows Defender
  排除列表，通常能砍 30-50% 冷启动时间。

## 调试流程

验证顺序从快到慢：

1. `flutter analyze`（静态门）
2. `flutter test`（离线，不需要设备）
3. 需要看真机 UI/交互 → **热重载会话**（`tools/dev.ps1` 封装）
4. Windows 桌面全链路自测 → `DS_SELFTEST=detail build/windows/x64/runner/Release/ds_player.exe`

**禁止拿 release 包当调试手段**——release 全量构建是十分钟级。仅两种情况才出 release：
出包交付；或改动只在 release 生效（混淆/签名/资源压缩/插件 dlopen 的 release 路径）。

### 热重载会话（主力手段）

```powershell
.\tools\dev.ps1 run        # 启动会话（后台；装一次 debug 包，首次编译几分钟）
.\tools\dev.ps1 reload     # hot reload：~1-3s，页面状态保留（改 UI/方法体后用）
.\tools\dev.ps1 restart    # hot restart：~3-5s，状态重置（改 main/初始化/全局状态）
.\tools\dev.ps1 run-stop   # 结束会话
```

- 改一行文案 → reload → UI 更新全流程 3 秒内。对比 build+install 一轮 1-2 分钟，提效 20 倍+。
- **结构性改动后热重载不可信**：Stack↔Column 换层级、固定头/滚动区重组、modal 底部面板
  的子树结构改动（加 if/else 空态分支）这类改动，多次 hot reload 叠加后视图树会留残影，
  sheet/面板类重建还可能直接红屏。结构性重构验证一律 `run-stop` + `run` 全量重装。
- 会话死亡检测：reload 前检查 `build/run.log` 里 `Lost connection` 是否出现在最后一次
  `Syncing files` 之后；判定死亡就重新 `run`。会话假活时 reload/restart 指令照常「已发送」
  但根本没生效，现象是「改了没变化」酷似代码问题——先看 run.log，别怀疑代码。
- hot reload **不重跑 initState**——新增的 UiActions id 要 hot restart 或重开页面才会注册。
- 热重载救不了的改动：pubspec 依赖、build.gradle、AndroidManifest、`android/` 或
  `ext/` 下的原生代码 → 停会话重新 `flutter run`（增量构建，快）。
- `flutter run` **必须 `--no-pub`**（dev.ps1 已内置）。
- debug 是 JIT：卡顿、内存偏高、首开慢都正常，别把 debug 卡顿当 bug；查性能用 `--profile`。
- 别 `adb uninstall` 重装：Hive 数据会丢失。

### 真机调试约定

- **禁止坐标盲点**：`adb input tap <x,y>` 点不准。自动化一律走语义 id —— 所有要参与自动化的
  按钮/页面元素必须注册 UiActions 控件 id（`bindScope`），用 `action tap <id>` 触发，不碰坐标。
- **发现不好自动化的地方 → 主动注册 id 再操作**，绝不盲猜坐标或盲按方向键。注册前先
  `grep -rn "bindScope" lib` 全仓查重。
- 多设备在线时所有 adb 命令必须带 `-s <serial>`，不带会打到错误设备。
- 新增自动化能力必须 adb 与 MCP **双通道同时具备**：新增 UiActions id 由 `ui_tap <id>` 泛化覆盖；
  新增 AppDriver 动作必须同步登记 `AutomationCore.actionCatalog`（`test/automation_catalog_test.dart`
  双向对账会拦）。
- 改设备系统设置必须「先记原值、用完即恢复」。
- 部分机型（荣耀/华为）`adb logcat` 被系统屏蔽，改走 app 内建日志落盘：
  `am broadcast -a com.dsplayer.DEBUG --es action logpull` → 写入
  `/sdcard/dsplayer/logs/` → `adb pull` 取回。

## 目录

- `lib/` — 业务代码，模块布局约定：`pages/<mod>/` = `<mod>_controller.dart` +
  `<mod>_page.dart` + `widgets/`（弹窗/局部组件）。全 App 共享 Widget 在
  `lib/common/widgets/`；页面强耦合共享件在 `lib/pages/shared/`。
- `lib/services/t4/` — T4 协议层：client（协议）/ play_resolver（ac=play 状态机）/
  sniffer（嗅探纯逻辑）/ parser（jx 解析）/ live_service（电视 lives txt 解析）/
  danmaku_service（弹幕）；嗅探 UI 编排在 `pages/sniff/sniff_runner.dart`
- `lib/plugin/player_kernel/` — PlayerKernel 抽象基类 + ExoKernel + `kernel_view.dart`
  （**内核视图唯一分叉点**，宿主页禁止 is/as 具体内核）
- `lib/plugin/mpv_kernel/` — MPV 内核（基于 media_kit 的自研 MpvKernel + MpvVideoView）
- `lib/models/common/` — 仅保留在用枚举
- `docs/` — 设计文档与版本档案。**入口与全量地图见 `docs/README.md`**；
  改代码前先读 `docs/ROADMAP.md`（任务总调度）；动 T4 协议层前读
  `docs/SOURCE-COMPAT.md`（已知差异矩阵，新坑先补表再修）
- `ext/` — 原生扩展模块家族：`ext/plugin_agent|bundle|bytevc2|ffmpeg|ijk|mpv|python|qjs/`
  （Gradle 插件工程）+ `ext/build-conventions/`（各插件共享构建约定）
- `third_party/` — vendored 依赖与第三方参考源
- `pack/dist/` — 出包产物（gitignore）
- `tools/` — `dev.ps1` 开发 CLI（analyze/test/出包/安装/自动化封装，见 `tools/README.md`）、
  `stats.ps1` 代码量统计、`doc_check.ps1` 文档一致性闸门、`gen_launcher_icons.py` 图标生成

## 文档规范

文档入口与全量地图是 `docs/README.md`。闸门：`tools/doc_check.ps1`（warn 级挂 pre-commit
只提示；enforce 级进发版回归门禁）。

### 一、路由表（动代码前先读对应文档）

| 我要动 … | 先读 |
|---|---|
| 任务排期 / 阶段与完成标记 | `docs/ROADMAP.md` |
| T4 协议 / 源对接 / 播放解析 | `docs/SOURCE-COMPAT.md` + `docs/DESIGN.md` |
| 出包 / 版本 / 回归门禁 | `docs/RELEASE.md` |
| 插件体系 / 各引擎插件 | `docs/plugin/PLUGIN-DESIGN.md` 起（分发看 `PLUGIN-DISTRIBUTION.md`） |
| 播放器内核 / 控制栏 / 渲染 | `docs/player/` 对应主题文档 |
| 页面 / 交互 / 视觉 | `docs/ui/UI-REDESIGN.md` 总纲 + 对应 `PHASE` 文档 |
| 找任意文档 / 确认归属 | `docs/README.md` |

### 二、元信息块（每份受控文档头部一行）

`docs/` 下的受控文档（`.md` 与 `.html`）在标题下紧跟一行元信息块：

```
> 状态：<状态值> ｜ 最后更新：YYYY-MM-DD ｜ 关联版本：vX ｜ 关联代码：path
```

- **状态是 6 值枚举，不得自造**：`已实施` / `部分实施` / `待实施` / `设计稿` /
  `持续维护` / `背景资料`。
  - `部分实施` 必须括注剩余项，如 `部分实施（真机验收待做）`。
  - `持续维护` 仅用于四份顶层活文档（DESIGN / RELEASE / ROADMAP / SOURCE-COMPAT）
    与 `docs/README.md` 文档地图。
  - `背景资料` 仅用于 `archive/` 与 `reference/`；`reference/` 是原文快照，整份不改动、
    不写元信息块。
  - `changelog/` 例外：版本档案的状态值统一为 `版本档案`。
- 尾字段按需：`关联版本` / `关联代码` 仅在可考时填写。
- HTML 文档用等价注释：`<!-- 状态：<状态值> ｜ 最后更新：YYYY-MM-DD -->`。
- **禁止双源**：状态只此一处，正文内不得再出现「状态：…」类声明。

### 三、发版三件事（缺一不可）

1. **升版本**：只改 `pubspec.yaml` 的 `version`（版本唯一来源）。
2. **建档案**：新建 `docs/changelog/v<版本>.md`（六节结构）并在
   `docs/changelog/README.md` 索引表顶部登记一行；依据须给可复核锚点
   （`chore(release)` 提交 / tag / 产物名），不得编造。
3. **过闸门**：`tools/doc_check.ps1 -Mode enforce` 通过。

### 四、活文档维护

- 「活文档」= 顶层四份（`DESIGN.md` / `RELEASE.md` / `ROADMAP.md` / `SOURCE-COMPAT.md`）
  与 `docs/README.md` 文档地图，随开发**随手维护**，不作为一次性交付。
- **实施后回填状态**：功能落地或验收后把元信息块的 `状态` 推进到 `已实施`。
- **旧机制定案删除后同步处置**：对应文档删除或降级（移入 `archive/` 并标 `背景资料`），
  不放任双轨描述。

## 架构边界

- **许可证**：整体 GPL-3.0。仓内存在少量 GPL 派生的红名单文件
  （`lib/pages/sniff/sniff_runner.dart` / `lib/services/t4/sniffer.dart`）——
  **只修致命 bug，不加新功能、不重构**。全仓禁止新增任何从其他 GPL 项目移植的代码；
  新功能一律自研或找 MIT/BSD 源。
- **三内核**：`PlayerKernel`（`lib/plugin/player_kernel/player_kernel.dart` 抽象基类，
  含 UI/手势平台层）→ `MpvKernel`（media_kit/mpv，自研唯一实现）/ `ExoKernel`
  （video_player）/ `IjkKernel`（桥接插件）。平台缺省统一
  `KernelId.platformDefault()` = Exo。Android MPV 走插件跨包 dlopen
  （`lib/services/player/kernel_plugin.dart`），未装回退 Exo。播放逻辑放
  DetailController 宿主层，不进 PlayerKernel；播放视图一律经 `kernel_view.dart`
  的 `buildKernelView()` 创建。
- **material_ui 生态**：页面/组件 import `package:material_ui/material_ui.dart`，
  **不要**用 `flutter/material` 的 ThemeData/ColorScheme/ThemeMode（独立类型）。
  **实锤后果**：文件若只 import flutter/material，其 `Theme.of` 拿不到 material_ui 主题，
  **静默回落 M3 默认紫 ThemeData**（#6750A4），且无任何报错。getx 也是 fork：
  无 `Get.dialog`/`Get.snackbar`，用 `showDialog` / `SmartDialog.showToast`。
  本地化 delegates 双注册（material_ui + flutter_localizations 官方，缺一则 debug 断言崩），
  见 `lib/main.dart`。
- **分层与依赖方向**：`services/{infra,log,diag,backup}`（L1 基础设施）→
  `services/{qjs_plugin,py_plugin,drpy3,binary_plugin}`（L2 运行时适配）→
  `services/{site,t4,music,media,cast,subtitle,security,...}`（L3 领域）→
  `services/{gateway,agent,automation,browser,plugin_center,...}`（L4 编排）。
  禁止反向依赖：L1→L2/L3/L4、L2→L3/L4、L3→L4、`services→driver/router/pages`。
  跨层需要反向能力时走端口（`lib/services/<域>/<name>_port.dart`），在 `main.dart`
  装配段绑定。门禁实现见 `tools/code_check.ps1` 与 `tools/arch3/arch3_check.py`。
- **文件体量**：新文件 ≤1,200 行。既有大文件进 `tools/arch3/size_ratchet.json`，
  **只降不升**。拆分手法优先级：`part`（同 library 共享私有成员）→ 实现类 + 门面转发 →
  独立文件 + `export` 转发。语言硬约束：`part` 不能承载 `static` 成员；`extension`
  不能声明 `override`。
- **门面 API 不可变**：`DetailController` / `SiteController` / `PlayerKernel` / `Pref` /
  `AppDriver` 只增不改（不删、不改名、不改签名）。改门面必须同步更新 API 快照
  （`python -I tools/arch3/arch3_check.py api --update`）并在提交说明写明理由。

## 已知坑

### 构建与依赖

- **`targetSdk = 28`**（`android/app/build.gradle.kts` 显式钉死，compileSdk 保持 36）：
  为「端内执行插件」保留 app 数据目录 exec/dlopen 能力（Android 10 的 W^X 限制按
  targetSdk≥29 生效）。勿随 Flutter 模板升回。
- **Gradle Kotlin DSL 脚本编译「全量 Unresolved reference」（连 `run`/`file`/`it` 都不识别）
  → 先查 JDK**：JDK 17 编译较新版本 Gradle 的 Kotlin DSL 脚本会必挂，换 JDK 24 即好。
  此症状与「缓存损坏」同形，但清缓存治不了 JDK 问题。排障口诀：①最小工程对照分环境/工程；
  ②换 JDK。机器专属的 `org.gradle.java.home` 应写在 `GRADLE_USER_HOME/gradle.properties`，
  **不要入库**。
- **pub git 依赖弱网会被卡死在 clone**：git 依赖的 `ref` 必须钉 commit，用分支名时每次解析
  都要联网查 refs，TLS 抖动即挂。坏 clone 还会损坏 pub cache 镜像导致之后离线也挂。
- **单仓多子包的 git 依赖**：pub 对 git 源（即使带 `path:` 子目录）强查**根** `pubspec.yaml`。
  上游仓库根目录没有 pubspec 会直接解析失败。解法是 fork 一份补根 pubspec stub。
- **弱网新增 pub 依赖三步**：①先查 SDK 约束是否兼容当前 Dart；②**逐个** `pub add`
  （多包合并一次拉容易卡死）；③报错必须看完整输出——`Unable to resolve package X with the
  given git parameters` 常是误导信息，真因是版本冲突。
- **`flutter_inappwebview` 是单仓多子包**：本仓指向自托管 fork，其 `ref` 承载了补根 pubspec
  的补丁。改分支须重出包。
- **GRADLE_USER_HOME 若用 junction 迁到别的盘**：按「彻底重置」排障时若把目录改名/删除，
  Gradle 会原位重建**普通目录**，几次构建即回填数 GB。重建后必须重新迁移。

### 插件

- **七插件 gradle 统一 convention**（`ext/build-conventions/` included build）：
  签名/debug keystore、`useLegacyPackaging`（跨包 dlopen 硬前提）、lint 禁用、abiFilters
  基线全部收敛。`checkPluginVersion` task（挂 assembleRelease）强制
  `versionName == plugin.json pluginVersion` 双处同步，不一致直接构建失败。
  `plugin_python` 例外保持独立手写构建（Chaquopy 与 convention classpath 的 AGP 分属不同
  classloader，强行合并会 `NoClassDefFound`）。
- **插件 APK 一律无桌面图标**：插件由本体跨包加载/固化消费，无需桌面入口——Manifest
  不注册 MAIN/LAUNCHER。验证法：`adb shell cmd package resolve-activity --brief -c
  android.intent.category.LAUNCHER <包名>` 应无 activity。例外：`plugin_bundle` 是安装器
  不是插件，有桌面图标。
- **插件升版本双处同步**：插件中心展示的版本读的是插件 APK 内 `assets/plugin.json` 的
  `pluginVersion`，不是 build.gradle 的 versionName。漏改后者 UI 永远显示旧版本。
- **R8 裁剪三查**（「debug 正常 release 失效」排查）：①dex type-descriptor 类集合对比；
  ②插件资源是否被 `getIdentifier(字符串)` 反射引用（是则登记进 `res/raw/keep.xml`，
  否则 `isShrinkResources` 会删掉）；③grep dex 里 JNI 桥消费的**字段/方法名字符串**
  （R8 改字段名不改类名，类集合对比有盲区）。
- **桥接式内核插件**（Java 层播放器 API）：契约接口双份维护（本体 ↔ 插件 stub 同包名），
  R8 两侧成对 keep。验收必须含 release 包——debug 不混淆，R8 改名炸 cast 只有 release
  才暴露。
- **插件 ABI**：装插件前先查宿主进程 ABI（`adb shell getprop ro.product.cpu.abi`）。
  arm64-only 插件在纯 x86_64 无转译环境会 `INSTALL_FAILED_NO_MATCHING_ABIS`。
  模拟器的视频解码栈普遍不可靠——**视频级播放验收必须真机**，模拟器只验 UI/键位语义。
- **QJS so 与 Dart 是跨包紧耦合**：`qjs_bridge.so` 由本体 Dart 直接 FFI 调用。
  改 so 导出函数签名 = 改 ABI，必须**同时升本体版本并出包**，不能只换 so——
  旧版本 Dart 按旧签名调用会 SIGSEGV，且崩溃在启动早期无法自救，只能覆盖安装救援。
- **Android DNS 铁律**：Android **不存在 `/etc/resolv.conf`**（musl/glibc 均硬编码读它）——
  任何非 bionic 运行时（独立 Python 进程、Go/Rust 静态二进制）在设备上做域名请求都会踩
  「解析失败或巨慢」。新做插件/服务/运行时必须先看
  `docs/reference/android-dns-solution.go` 的方案。

### 数据安全

- **hive_ce 对写坏 box 的自恢复 = 清空该 box**（日志 "Recovering corrupted box."）：
  进程被杀（force-stop/断电）正卡在写盘时，启动后该 box 整箱消失。已做两层防护：
  `GStorage` 单 box 损坏隔离自愈（不连坐）；SiteController 每次持久化把 site box
  快照进 setting box。
- **数据崩溃兜底（勿破坏）**：`lib/utils/site_backup.dart` JSON 原子备份（临时文件+rename），
  触发点：`_persistSites` / 电视地址增删改 / 退后台。`lib/utils/history_backup.dart` 独立
  快照（history 是写频最高 box，record 60s 节流拍 + 退后台无条件拍），启动时若 box 空且
  备份在则整箱还原。**清空语义闭环**：`clear()`/删至空箱必须同步 `discard()`，
  防「清空后下次启动整箱复活」。新增其它高频写 box 的备份时照此范式。
- **退出必须走 `AppShutdown.run()`**（`lib/services/infra/app_shutdown.dart`）：
  音乐/投屏/网关/服务/插件全停 + 快照拍与排空 + hive compact，幂等 + 12s 超时兜底。
  旧行为「直接退」会把 node 等子进程留成孤儿占端口，下次启动 EADDRINUSE。
  **新增任何退出路径必须走 AppShutdown**。

### 播放内核

- **video_player 的 Dart 层锁屏自动暂停**：`video_player` 主包在
  `allowBackgroundPlayback=false`（默认）时注册生命周期观察者——锁屏自动 pause。
  ExoKernel 创建 controller 必须带 `VideoPlayerOptions(allowBackgroundPlayback: true)`。
  排查两大误导：`mixWithOthers` 在 Android 是死参数；多轮重装可能清 Hive 数据让
  「后台播放」开关静默回 false。
- **Exo 换源必须重置 playerStatus**：播完状态卡在 `completed` 后，`_onTick` 的守卫会永久
  挡住后续流转。`ExoKernel.setDataSource` 里重置为 paused（已加勿删）。
- **video_player 按 URI 后缀推断媒体源类型**：`*.php?id=x` 302→m3u8 会被当渐进流，
  拿到播放列表文本后全部 extractor 失败，画面永远「正在连接」。
  `exo_kernel._formatHintOf` 对电视形态无显式视频后缀时按 HLS 提示。
- **MPV 内核**：`libmediakitandroidhelper.so` 是 JNI 库，必须随本体打包（跨包 dlopen
  无法注册 JNI，勿剔）。Android 上 MPV 统一 `vo=mediacodec_embed`，代价是无 Anime4K。
  `hwdec` ≠ `hwRender`，两者不可混用。

### UI / 焦点

- **全仓禁用 `Get.forceAppUpdate()`**：它的实现是 `engine.performReassemble()` =
  hot-reload 级全树无差别重建，低端设备上应用主题时主线程阻塞超 5 秒直接 ANR 闪退。
  一律用 `Get.appUpdate()`（普通 setState 级）。同理警惕 `performReassemble`。
- **双文件/输入控件焦点纪律**：输入框一律 `ClearableTextField`、滑块一律 `TvSlider`
  （全局 `TvArrowEscape` 层 + 控件接管层已系统性根治「焦点被困死」）。
  **新代码禁止自写 onKeyEvent 方向拦截做焦点逃离**。裸 `TextField`/`Slider` 由
  `test/tv_focus_guard_test.dart` 静态守卫当场拦红。
- **按钮视觉纪律**：通栏/成对拉伸按钮不许用全局 32 基线（PC 宽度下比例失调）。
  页面级通栏/成对 CTA 一律 `Ds.ctaButton()`（44 高）；小卡内密集场景用
  `Ds.cardButton()`（40）。**成对按钮行两侧必须同高**。
- **弹层/面板内不许出现「全宽拉伸元素链」**：`showAppSheet`/`showAppSheetBox` 已在
  宽屏封 540dp 居中，勿绕过基座直调 `showModalBottomSheet`。
- **小屏弹窗动作行必须用 `dialogActionRow()`**：`AlertDialog.actions` 内部是
  `OverflowBar`，按钮总宽超一行就整体改竖排、一行一个。`dialogActionRow` 用 `Wrap`
  做 2~3 个一行折行。
- **弹窗宽度已定宽 420**（`dialogTheme.constraints`）：`AlertDialog` 内部是
  `IntrinsicWidth`，宽度取内容固有宽，同屏会出两种宽度。
- **底栏选中胶囊是自绘的**（`_NavPill`）：M3 内置 indicator 尺寸固定 64×32 且受 icon
  槽约束压成短粗椭圆。动画必须自持 controller——隐式动画版在底栏高频 rebuild 场景
  （首页加载/错误重试）会整块透明闪烁。
- **退出全屏后状态栏区域全黑**：Flutter `setEnabledSystemUIMode(edgeToEdge)` 不带
  `overlays:` 只改模式、**不重新显示**已被 immersiveSticky 隐藏的系统栏。进/出全屏一律
  走 `hideSystemBar()`/`showSystemBar()` 对，禁止裸调 SystemChrome。
- **主 tab 页锁屏解锁后状态栏蒙雾**：Flutter 每帧 paint 才向状态栏重发
  `AnnotatedRegion<SystemUiOverlayStyle>` 样式，**style 里 null 字段 = 引擎保持原值不修改**。
  AppBar 每次 paint 完整重发故能自愈，无 AppBar 的主 tab 页必须把状态栏三件套声明齐全。
- **`Gradient.linear` 多色必须显式 `stops`**，否则整帧静默空白。

### GetX / 响应式

- **`ListView.builder` 的 itemBuilder 在 layout 阶段惰性调用**，其中读取 Rx **不注册
  Obx 依赖**——数据变了列表不重建。Rx 必须在 Obx builder 的**同步段**读取（提前
  `final x = rx.value`，闭包引用局部变量）。
- **Rx 同一实例赋值被相等判断短路不通知**（同对象赋同值），需手动 `rx.refresh()`。
- **Obx 依赖注册只发生在 builder 的同步执行期**——子组件的 build 里读 Rx 不注册依赖；
  **Obx builder 内一次 Rx value 都没读 = 零依赖 → GetX 直接抛「improper use of a
  GetX」整页红屏**。条件分支里读 Rx 尤其危险（`cond ? rx.value : 0` 条件不命中即零依赖）。
  定式：响应式组件**自带 Obx + 同步段快照**（`List.of(rxList)` / `Map.from(rxMap)`）。
- **页面 StatefulWidget 的 `initState` 里 `ever(...)` 注册的 worker 必须在 dispose 里取消**
  （存 `late final Worker` 字段 + dispose 调 `.dispose()`）——worker 生命周期挂在 controller
  上而 controller 是常驻单例，页面重建后残留 worker 回调打到 disposed State，
  `setState() called after dispose` 异常会顺着同步回调链被 catch 塞进 `error.value`，
  整页变错误态。
- **普通 Pref（非 Rx）控制常驻缓存页显隐必失效**：壳内 IndexedStack 常驻 tab 页不随设置
  切换重建。定式：全局 `ValueNotifier` 镜像（main 启动时从 Pref 初始化 + 设置页双写 +
  页面 initState 订阅 setState）。
- **`collection` 的 C 形闭包共享变量坑**：`for (var i = 0; i < n; i++)` 里注册的回调
  全调最后一项。必须用 `for-in` / `.indexed` 每轮新绑定。

### 网络 / 协议

- T4 请求必须**合并 site.api 自带 query**（pwd），`Uri.replace(queryParameters:)`
  会覆盖丢参。
- HTTP 层固定 `IOHttpClientAdapter`——Http2Adapter 对 h1-only 源握手失败。
- 分页终止判 `no_data` 哨兵；`vod_id=null` 是合法响应；`headers|header` 双字段兼容。
- media_kit fork 的 `Media` 无 httpHeaders 参数，注入头用
  `NativePlayer.setMediaHeader(headers:)`。
- 电视同名频道必须合并多线路（换源列表的数据基础）：解析层 `_mergeOrAdd`（同组同名）+
  `_mergeCrossGroup`（跨组合并到首现组）。`parseJson` 空结果是 `const []`（不可变），
  合并函数对空列表要先短路返回。
- **JSON 处理统一走 `lib/utils/json_utils.dart` 的 `JsonUtils`**（json5 容错封装）：
  解析源侧/网络文本一律 `JsonUtils.parse`；自有存储等可信标准 JSON 用 `parseStrict`；
  序列化用 `encode`。**禁止新代码直连 `dart:convert` 的 `jsonDecode`**。
  注意 `parse` 解析失败返回 null 而不抛异常——「非 JSON 纯文本需原样保留」的场景必须判
  null 回退原串。

### 工具与流程

- **`git commit -m ... <paths>` 不会忽略已暂存区**：Git 会把「已暂存的其它文件」一并纳入
  该次提交，只有未暂存的改动才受 pathspec 限制。分批提交前先 `git status --short` 记下
  预先暂存的文件，提交后 `git show --stat HEAD` 核对文件清单。
- **工具报「File has been modified since read」的正确处置 = 重新读再重发**：
  这是文件新鲜度校验，Read 之后文件被外部改动过（format/代码生成/git 操作/并行会话写盘
  都会触发），不是故障。立即重新 Read 再原样重发即可。**严禁改用脚本直接写文件绕开**——
  会绕过权限模式与 pre-commit 钩子，并盲overwrite外部改动。
- **`flutter analyze` 的 Lint 报错必须当场修掉再提交**，不要积累。逃生口
  `git commit --no-verify` 仅限 analyzer 误报等极端场景。
- **修复找共享层根因**（t4_client/models/play_resolver），禁止调用点打补丁；
  非平凡逻辑留最小可跑检查。

## 约定

- 始终用中文回复（提交信息一律中文；代码标识符/日志除外）。
- UI 文案中文；默认亮色主题；设计令牌只取 `lib/utils/app_colors.dart`。
- **设计令牌纪律**：`AppColors` 令牌全部是非 const getter（日/夜场双轨）——禁止用于
  const 表达式、禁止落 `static final` 缓存；夜场卡片无影改描边，用
  `AppColors.cardShadow/cardBorder`；主题色夜场提亮统一走 `AppColors.resolvePrimary`。
- **版本号唯一来源 = `pubspec.yaml`**：升版本只改 pubspec 的 `version`；
  `Constants.appVersion` 由 main() 启动时经 PackageInfo 回填。
- **文件体量**：新文件 ≤1,200 行；拆分优先用 `part`（同 library 共享私有成员）。
- **播放状态写入口**：`playing` / `resolving` / `playerStatus` / `dataStatus` 的物理赋值
  只许在 `lib/pages/detail/controllers/playback_state_store.dart`。新增状态字段先加单一
  写入口 + 契约测试，再在页面读。
- **新代码放置**：页面 → `lib/pages/<mod>/`；领域服务 → `lib/services/<域>/`；
  跨层端口 → `lib/services/<域>/<name>_port.dart`；自动化动作 →
  `lib/driver/actions/<域>_actions.dart`（map 注册，禁止巨型 switch）；
  UiActions 控件 id → `bindScope(owner, {id: callback})`，命名 `<owner>.<语义>`；
  契约测试 → `test/arch3/<域>_contract_test.dart`。
- **测试要求**：新增/修改行为必须补契约测试（`test/arch3/`），断言输入输出而非「跑通不崩」；
  改动面跑 `tools/dev.ps1 verify`；全量跑 `tools/dev.ps1 test`，通过数不得低于基线。
- **提交前门禁（缺一不可）**：

```bash
flutter analyze --no-pub
tools/dev.ps1 verify
python -I tools/arch3/arch3_check.py scc --assert-zero
python -I tools/arch3/arch3_check.py layers --assert-zero
python -I tools/arch3/arch3_check.py size --check
python -I tools/arch3/arch3_check.py api --check
powershell -NoProfile -ExecutionPolicy Bypass -File tools/code_check.ps1 -Mode enforce
powershell -NoProfile -ExecutionPolicy Bypass -File tools/doc_check.ps1 -Mode enforce
```

- **禁止清单**：
  - 新增 `import 'package:flutter/material.dart'`（唯一 `material_ui`，守卫
    `test/material_import_guard_test.dart`）；
  - 红名单文件加功能/重构；
  - 改 `pubspec.yaml` 依赖版本（发版除外）、动 `android/`/`ext/`/`third_party/`（需单独评审）；
  - 硬编码本机路径进仓库；
  - 裸 Hive key 字符串（用 `StorageKey`/`SiteBoxKey` 常量）；
  - `Get.forceAppUpdate()`（用 `Get.appUpdate()`）；
  - 直连 `jsonDecode`（用 `JsonUtils`）；
  - 自写 onKeyEvent 方向拦截做焦点逃离（用 `ClearableTextField`/`TvSlider`/`DsFocusable`）。
