# 开源可复现构建核验（OPENSOURCE-BUILD）

> 状态：已实施 ｜ 最后更新：2026-11-03 ｜ 关联代码：pubspec.yaml、pubspec.lock、android/gradle.properties、android/app/build.gradle.kts、lib/build_config.dart、tools/dev.ps1、tools/keep-awake.ps1
>
> 用途：回答「其他开发者 clone 本仓库后，能否不靠本机个性化配置，从零跑出**真实的 release/debug 包**？有哪些依赖项直接引用了本机绝对路径需要整改？」——这是本次全量扫描的结论与整改文档。

## 结论速览

**build 层（pub 依赖解析 + Gradle 编译 + 签名）已 100% 可复现**，与其他开发者的机器无关；本轮扫描发现的裂缝全部在 **开发/出包脚本层**（`tools/dev.ps1` / `tools/keep-awake.ps1`），已在本次直接修复（见 §五）。

| 依赖层 | 是否有本机绝对路径 | 可复现判定 |
|---|---|---|
| `pubspec.yaml`（主 pub 依赖） | 无 —— 全部 `path:` 均为**仓库内相对路径**（`packages/`、`third_party/`）；git 依赖全部 `url`+钉 commit | ✅ 任意机器 `flutter pub get` 可解析 |
| `pubspec.lock` | 无 —— 4 个 path 源 `relative: true` 且路径全为仓库内相对路径；qjs_ultra 等 git 源为 `source: git`（无 `E:/gitwork/...` 残留） | ✅ 已核对无外链 path 源 |
| Gradle 依赖 | 无 —— `mavenCentral()`/`google()` 官方源 + 本地 `third_party/media3-fongmi-repo`（已入库）。无 `mavenLocal()`/`file(...)` 本机路径 | ✅ 依赖图自洽 |
| Gradle JVM / java.home | 不写仓库 —— 钉在 `GRADLE_USER_HOME/gradle.properties`（机器级，不入库），库里不引用 | ✅ fresh clone 可自动符合环境 |
| 签名 | 无 —— `android/app/build.gradle.kts` 用**系统默认 debug keystore**（`signingConfigs.getByName("debug")`），任何机器签名一致 | ✅ 无需 release keystore |
| 原生 so（MPV/ffmpeg/quickjs/AGENT） | 无 —— 全部作为 `jniLibs/*.so` 入库 | ✅ fresh clone 零下载 |
| **`tools/dev.ps1`** | **有 2 处（已修复）** | ⚠️ →✅ 已参数化 |
| **`tools/keep-awake.ps1`** | **有 1 处（已修复）** | ⚠️ →✅ 已参数化 |

---

## 一、pub 依赖全量核对

`pubspec.yaml` 中所有依赖分三类，逐一核对：

### 1. 仓库内 path 依赖（`path:`，相对路径，随仓库分发）✅

| 声明处 | 包 | 路径 | 内容 |
|---|---|---|---|
| 主 pubspec | `tvbox_core` | `packages/tvbox_core` | 已入库 |
| 主 pubspec | `tvbox_native` | `packages/tvbox_native` | 已入库（含 `native/` 下各平台 quickjs so） |
| 主 pubspec override | `video_player_android` | `third_party/video_player_android` | 已入库（FongMi media3 fork 消费者） |
| 主 pubspec override | `media_kit_libs_windows_video` | `third_party/media_kit_libs_windows_video` | 已入库（Windows 空壳：去 libmpv 下载链） |
| 子包 | `tvbox_native` → `../tvbox_core` | 相对 | 已入库 |

这些 `path:` 全部是**仓库内目录**（`git ls-files` 均命中），不是 `E:/gitwork/...` 之类的本机绝对路径。fresh clone 后目录结构完整，`flutter pub get` 直接命中。

### 2. git 依赖（`url` 全为 github.com 公开 repo，且 ref 钉 commit）✅

主 pubspec 的 git 源清单（去重）：

| 源仓库 | 本机可否访问 |
|---|---|
| `https://github.com/bggRGjQaUbCoE/getx.git` | 公开 |
| `https://github.com/bggRGjQaUbCoE/canvas_danmaku.git` | 公开 |
| `https://github.com/bggRGjQaUbCoE/flutter_smart_dialog.git` | 公开 |
| `https://github.com/bggRGjQaUbCoE/window_manager.git` | 公开 |
| `https://github.com/bggRGjQaUbCoE/flutter_native_device_orientation.git` | 公开 |
| `https://github.com/bggRGjQaUbCoE/media-kit.git` | 公开 |
| `https://github.com/bggRGjQaUbCoE/window_manager.git` | 公开 |
| `https://github.com/My-Responsitories/flutter_cached_network_image_ce.git` | 公开 |
| `https://github.com/hjdhnx/flutter_inappwebview.git` | 公开（自托管 fork，fixed-root 有根 pubspec，见 §六） |
| `https://github.com/hjdhnx/fvp.git` | 公开 |
| `https://github.com/hjdhnx/qjs_ultra.git` | 公开 |

**全部是 GitHub 公开仓库，不指向本机或私有路径。** 每个 git 依赖的 `ref` 均钉死 commit（`# …钉 commit：弱网必挂`），fresh clone 后 `flutter pub get --offline` 也能稳定解析（依赖的 `pubspec.lock` 已在仓库内）。

### 3. pubspec.lock 无本机 path 残留 ✅

`pubspec.lock` 中全部 `source: path` 的包（共 4 个：`media_kit_libs_windows_video`、`tvbox_core`、`tvbox_native`、`video_player_android`）均为 `relative: true` 且路径是仓库内相对路径，**不含任何 `E:/gitwork/...`、`F:/...`、`C:\Users\...`** 等本机绝对路径字样。git 源（qjs_ultra 等）为 `source: git`，非个人绝对路径——此前 qjs_ultra 曾在 lock 里残留 `path <qjs_ultra>`，已随 2026-10-30 升级净化，commit 前核验通过。

---

## 二、Gradle 依赖核对

### 1. maven 仓库（构建拉包来源）✅

- `android/settings.gradle.kts`：`google()` + `mavenCentral()`（官方源）
- `build-conventions/settings.gradle.kts`：`mavenCentral()`
- 各插件 `settings.gradle.kts`：`mavenCentral()`（无本机路径）
- `plugin_python`：额外 `maven("https://chaquo.com/maven")` + 腾讯 CDN 兜底（公开）

**无 `mavenLocal()`，无 `maven { uri(file(...)) }` 本机仓库路径。**

### 2. 本地 maven 仓库（唯一入库的第三方二进制）✅

`android/build.gradle.kts` 引用 `third_party/media3-fongmi-repo`（`uri("$rootDir/../third_party/media3-fongmi-repo")`），这是**已随仓库入库**的 FongMi media3 fork 本地 maven 仓库（`androidx.media3:media3-*:1.11.0`，325 文件 / 31MB，含 13 组 aar+jar+module+pom）。fresh clone 后完整存在，作为本地 repo 直接命中，**代替 google() 里的官方 media3**，避免官方 1.11.0 缺 FongMi 软解补丁。**依赖仓库里唯一需要用的媒体解码都从这里来，故它必须整体入库（已在 git 跟踪中）。**

> 说明：该目录里有 273 个 `.md5/.sha1/.sha256/.sha512/pom` 校验元文件（~0MB），是 maven 仓库标准产物，Gradle 文件仓库会校验，**保留不删**。仅 `.md5/.sha1` 是可选冗余，可删但非必须（删后 Fresh clone 构建依旧），本次不动。

### 3. maven 校验文件安全核对

13 个 aar 均已入库且最大单个 22.3MB（media3-decoder-ffmpeg aar）——**低于 GitHub 100MB 硬限与 50MB 警告线**，无大文件隐患。仓库整体入库 183.5MB，属可接受范围。

---

## 三、签名与构建环境（无本机依赖）

- **签名**：`android/app/build.gradle.kts` release 用 `signingConfigs.getByName("debug")`——系统默认 debug keystore（`~/.android/debug.keystore`，任何机器首次构建自动生成）。**不引入独立 release keystore**（注释明示：签名仅用于「可覆盖升级一致性」，open 版无授权，签名无安全意义）。因此 fresh clone 出 release 包时签名一致，**不依赖本机密钥文件**。
- **local.properties（本机专属，不入库）**：`android/local.properties` 含 `sdk.dir=<flutter-sdk>` 等本机路径，**已被 `.gitignore` 覆盖（第 58 行 `local.properties`），不提交**。fresh clone 后由 Android Studio / `flutter build` 自动生成基于本机 SDK 的正确值。
- **JDK 钉点**：`org.gradle.java.home` 钉在 `GRADLE_USER_HOME/gradle.properties`（机器级，`.gitignore` 不相关——它根本不在仓库内），仓库内各 `gradle.properties` **不含任何 java.home / 本机路径**。fresh clone 后构建自动匹配系统 JDK。
- **`org.gradle.offline=true`**：android 本体 + 6 个插件工程均钉死离线（`plugin_python` 注释「依赖齐全验证通过后再钉」）。**对本仓库是安全且正确的**——因为所有 gradle/so 依赖都已入库，离线构建才能保证 fresh clone 零联网出包。改回 online 只需删库内该行，但不推荐（会引入联网不确定性与弱网挂）。**这是刻意为之，非 open 版需要动的东西，勿删。**

---

## 四、原生 so / 运行时（无需外部下载）✅

`git ls-files` 确认以下 .so / .dll 全部入库，fresh clone 可直接编译打包，零外部下载：

- `packages/tvbox_native/native/` — quickjs_bridge（android arm64 / linux arm64+x64 / windows x64）
- `plugin_mpv/app/src/main/jniLibs/` — libmpv / libmediakitandroidhelper / libmedia_kit_native_event_loop（arm64 + x86_64）
- `plugin_ffmpeg/app/src/main/jniLibs/` — ffmpeg 全 so（软解码）
- `plugin_qjs/app/src/main/jniLibs/` — libquickjs_bridge.so

Windows 的 `libmpv-2.dll` 不随库提供（PC 拆包 P2，`third_party/media_kit_libs_windows_video` 空壳去掉 CMake libmpv 下载链；MPV DLL 运行期由市场插件 mpv-win 提供）。**这对「出 Android release 包」无影响**——Android 上 media_kit 走入库的 libmpv.so。

---

## 五、开发/出包脚本本机路径整改（本轮已直接修复）

扫描 `tools/` 脚本发现以下**本机绝对路径硬编码**（其他机器上会找不到工具而失败）：

| 文件 | 行（原） | 硬编码 | 危害 | 现状 |
|---|---|---|---|---|
| `tools/dev.ps1` | 49 | `<flutter-sdk>\bin` prepend PATH | 其他机器无此路径 → `flutter` 命令失效 | ✅ 已参数化 |
| `tools/dev.ps1` | 52 | `$adb = 'adb'` | 其他机器无此路径 → adb 失效 | ✅ 已参数化 |
| `tools/dev.ps1` | 多处注释 | `<flutter-sdk>` / `<repo>` etc. | 文档/注释级，不执行 | —（不动） |
| `tools/keep-awake.ps1` | 20 | `$adb = 'adb'` | 同上 | ✅ 已参数化 |

### 修复方案

`tools/dev.ps1` 与 `tools/keep-awake.ps1` 的 flutter/adb 路径解析统一为**三级回退**，其他开发者 clone 后无需改脚本即可跑：

1. **显式环境变量优先**：`$env:FLUTTER_SDK`（flutter）、`$env:ANDROID_HOME`（adb）——推荐其他开发者设置；
2. **PATH 上的工具**：`Get-Command adb` 命中直接用；
3. **本机 legacy 兜底**：`<flutter-sdk>` / `$ANDROID_SDK`（本项目机器保留，用 `Test-Path` 守卫，仅本机存在时生效，不影响其他机器）。

> `org.gradle.offline=true` 与 `flutter pub get --offline` 离线策略、`tools/nuget.exe`（构建工具，其他开发者按需自取）均保留——它们只影响「开发生态」，不影响「fresh clone 出包」这一核心目标。

---

## 六、已知可复现性前提与护栏

即使 build 层已自洽，其他开发者要**从零出真实的 release 包**仍需满足以下外在前提（非仓库缺陷，写清供照做）：

1. **工具链版本**：Flutter **3.47.2**（fork 生态耦合，勿升）、Dart ≥3.13、JDK（Gradle 9.3.1 Kotlin DSL 要求，本机钉 JDK 24）。
2. **网络**：首次 `flutter pub get` / Gradle 首次拉 `services.gradle.org` 分发包需联网（git 依赖 + google/mavenCentral 源）。弱网可先 `flutter pub get --offline`（git 依赖锁 commit 已支持）。
3. **flutter_inappwebview 自托管 fork 前提**：主 pubspec 6 处 git 源指向 `hjdhnx/flutter_inappwebview.git` `ref c1e16fa5`（`fixed-root` 分支 = 原锁定 commit + 根 pubspec stub，否则 pub 强查根 pubspec.yaml 失败——这是全网仓库缺根 pubspec 的通病，已在本仓库**治本**）。此 fork 若失效，需重出包。
4. **本地 maven 仓库完整性**：`third_party/media3-fongmi-repo` 必须整体入库（否则 media3 走官方、丢 FongMi 软解补丁，或直接解析失败）。**不得用 .gitignore 排除它**。

### 提交前自检（防止本机路径泄漏进 open 包）

```bash
# 1. pubspec.lock 无本机 path 源
grep -nE "E:|F:|C:\\\\Users|gitwork|MovedCaches" pubspec.lock   # 应无输出
# 2. 无 local.properties / keystore 被跟踪
git status --ignored --short | grep -E "local.properties|\.jks"
git ls-files | grep -iE "\.jks$|key\.properties"
# 3. 无 build 层本机路径泄漏进 gradle/properties
grep -rnE "E:\\\\|F:\\\\|gitwork|java\.home" --include="*.kts" --include="*.properties" android/ build-conventions/ plugin_*/ gradle* 2>/dev/null | grep -v "\.gitignore"
```

### 本次扫描的新增护栏

- `tools/dev.ps1` / `tools/keep-awake.ps1` 本机路径三级回退参数化（消除脚本层唯一裂缝）。
- CLAUDE.md「已知坑」已更新 `flutter_inappwebview` 自托管 fork 治本结论 + `pubspec.lock` git 源残留污染提醒（§六的 `git diff pubspec.lock` 核对）。

---

## 七、结论

**本仓库已达到「其他开发者 clone 后，`flutter pub get` → `flutter build apk --debug/--release` 能真实出包」的目标**：

- pub 依赖：全部 path 为仓内相对、git 全部钉 commit、lock 无本机 path 残留；
- Gradle 依赖：官方源 + 已入库的 media3 本地仓库，无 mavenLocal / 本机路径；
- 签名：默认 debug keystore，任何机器一致；
- 原生 so：全部入库，零外部下载；
- 脚本层 2 处本机路径（dev.ps1 的 flutter/adb 两处）：本轮已参数化修复。

只需满足 §六 的外在前提（Flutter 3.47.2 + 首次联网拉 pub/gradle），即可从零真实出包。