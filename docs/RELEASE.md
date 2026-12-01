# 出包与回归流程（RELEASE）

> 状态：持续维护 ｜ 最后更新：2026-12-01
> 五资产交付：Android 本体 APK ×3 ABI / Windows x64 便携包 / SHA256SUMS
>（2026-09-23 v0.5.5 起 Windows 包每次发版必带，用户拍板）/ Android 插件 APK 按需。
> 产物统一放 `pack/dist/`。版本策略与回归门禁见下。
>
> **产品线（open）**：DsPlayer Open 为 1.0.0 的后继开源版（applicationId
> `com.dsplayer.ds_player`、Windows `ds_player.exe`、versionCode 99），可在已装
> 1.0.0 上覆盖升级、数据保留。
> **版本策略（open）**：从 `1.0.1` 起（1.0.0 后继），每次迭代只加 `0.0.1`，
> 补丁位满 10 个自动进位（`1.0.9` → `1.1.0`）。**禁止跳版本**。
> versionCode 紧贴 1.0.0（98）之上递增，保证对已装 1.0.0 始终是升级。

## 一、环境铁律（每次都要）

```bash
unset PUB_HOSTED_URL FLUTTER_STORAGE_BASE_URL   # 全局镜像已失效，不 unset 必挂
export PATH="$PATH:<repo>/tools"    # nuget.exe（Windows WebView 相关构建需要）
```

- Flutter 3.47.2 固定不动（material_ui 生态耦合）。
- `android/gradle.properties` 已含 `kotlin.incremental=false`（勿删，增量缓存锁会挂构建）。

## 二、版本号

| 包 | 位置 | 规则 |
|---|---|---|
| 本体 | `pubspec.yaml` 的 `version`（Android versionName/versionCode 自动取；**以文件为准**，当前 `1.0.2+100`，随发版更新） | **open 版本策略（见文首 §产品线）**：从 `1.0.1` 起每次迭代叠加 `0.0.1`，补丁位满 10 自动进位（`1.0.9` → `1.1.0`）；build 号每次 +1，versionCode 紧贴 1.0.0（98）上递增 |
| 插件 | `plugin_mpv/app/build.gradle.kts` versionName | 跟 media_kit 内核档位（现 `1.0.1`），内核不变不发新（见 [PLUGIN-DISTRIBUTION.md](plugin/PLUGIN-DISTRIBUTION.md)） |
| Windows | Inno Setup 读 pubspec 版本 | 同本体 |

## 三、出包步骤

### Android 本体（arm64 + arm32 + x86_64 三包，2026-09-04 起 arm32 恢复进 dist）

> **`--obfuscate`（open 版建议加）**：建议用 `tools/dev.ps1 build-release`，
> 它内置完整参数（含 `--obfuscate --split-debug-info=build/symbols`，作为通用
> 体积/加固手段；open 版无授权符号，无需也不可能做授权符号自检）。
> **推荐用 `tools/dev.ps1 build-release`**——它内置全部出包参数。
> 手敲命令时**必须逐字带上** `--obfuscate --split-debug-info=build/symbols`。
> `build/symbols` 只本地留存（还原崩溃栈用），**不可随包外发**。debug 包一律不混淆
> （崩溃可读性第一）。
> **DWARF 无需额外处理**：`flutter build apk` 无 `--strip` 参数，构建器那条 DWARF 警告
> 是保守提示，AGP 打包时已剥离 `.debug_*` 段（2026-10-20 实测段表确认）；自检闸门
> 保留该项作为防回归兜底。

```bash
# 推荐：一条命令完成构建 + 混淆自检 + 拷进 pack/dist + SHA256SUMS
pwsh tools/dev.ps1 build-release     # 或 powershell -File tools/dev.ps1 build-release

# 手工等价命令（务必含 --obfuscate，否则自检会拒）
flutter build apk --release --split-per-abi --obfuscate --split-debug-info=build/symbols --no-pub
cp build/app/outputs/flutter-apk/app-arm64-v8a-release.apk pack/dist/DsPlayer-<ver>-arm64.apk
cp build/app/outputs/flutter-apk/app-armeabi-v7a-release.apk pack/dist/DsPlayer-<ver>-arm32.apk
cp build/app/outputs/flutter-apk/app-x86_64-release.apk pack/dist/DsPlayer-<ver>-x86_64.apk
```

- `arm64`：真机包（主发对象）。
- `arm32`：老设备兜底包（armeabi-v7a）。
- `x86_64`：模拟器包（本地雷神模拟器等 x86_64 环境；arm64 包装不上 x86_64 模拟器）。
- **so 压缩存储是打包标准**：两 gradle 工程已钉 `packaging.jniLibs.useLegacyPackaging = true`（so 在 APK 内压缩，体积近乎减半；安装时系统自动解压），出包命令不变、勿删配置，详见 CLAUDE.md 已知坑。

### Android MPV 插件（so 变更或版本变更时）
```bash
cd plugin_mpv && ./gradlew assembleRelease
cp app/build/outputs/apk/release/app-release.apk ../pack/dist/DsPlayer-MPV-kernel-plugin-<mpvVer>-arm64.apk
```

### Windows（v0.5.5 起每次发版必带，x64 便携包；**v0.9.6 起改 7z 格式**；PC 插件时代标准 = 2026-10-10 重写）

```bash
# --obfuscate 通用加固（split-debug-info 独立目录 symbols-win，本地留存勿外发）：
flutter build windows --release --obfuscate --split-debug-info=build/symbols-win --no-pub   # ~90-210s
# 便携 7z（解压即用；2026-10-10 v0.9.6 起 zip→7z：LZMA2 对 PE dll 压缩收益显著，
# 同源产物实测 zip 35.6MB → 7z 25.0MB（-29.7%），用户拍板；Win11 23H2+ 原生解压，
# Win10 需 7-Zip 等第三方工具——目标用户群可接受）：
"/c/Program Files/7-Zip/7z.exe" a -t7z -mx=9 -mmt=on \
  pack/dist/DsPlayer-<ver>-windows-x64.7z ./build/windows/x64/runner/Release/* -bso0 -bsp0
```

**构建链自检（打 7z 前逐项核对——CMake install/构建配置驱动，缺=配置被改坏）**：
- [ ] 产物目录有 **mdk.dll + mdk-\*.dll + fvp.dll**（MDK 缺省内核，fvp 首构建经
      CMake 下载 mdk-sdk——弱网失败时 curl 手动拉 `https://sourceforge.net/projects/
      mdk-sdk/files/nightly/mdk-sdk-windows-x64.7z` 落 `<fvp checkout>/windows/` 再重建；
      PC 拆包 P0 起，docs/plugin/PC-NATIVE-PLUGIN-SPLIT-DESIGN.md §四）
- [ ] 产物目录**无 quickjs_bridge.dll**（P1 起 CMake `CONFIGURATIONS Debug`——release
      剔除，正式分发形态=市场插件 qjs-win；debug 开发态仍内置免装。升级 so 落点从双变三：
      plugin_qjs jniLibs / vendored dll（debug 用）/ qjs-win 市场包 `plugins/qjs-win/build_zip_win.py`）
- [ ] 产物目录**无 libmpv-2.dll**（P2 起空壳 override 剔分发，正式分发形态=市场插件
      mpv-win，`plugins/mpv-win/build_zip_win.py`；材料 dll 从历史构建产物回拷到
      plugins/mpv-win/，gitignore 不留档）
- [ ] 产物目录有 media_kit_video_plugin.dll + media_kit_native_event_loop.dll +
      media_kit_libs_windows_video_plugin.dll（空壳包保留 pluginClass 声明——三个 dll
      缺任何一个 = 空壳 pubspec 的 flutter.plugin 段被删，CMake 未执行；
      CMakeCache 有 MEDIA_KIT_LIBS_AVAILABLE 残值错乱时删缓存重建）
- [ ] 产物目录有 t4_demo_seed/（35 文件，T4-PHP 示例种子 PC 兜底；改动种子源
      windows/t4_demo_seed/ 后须完整重建，install(DIRECTORY) 不清理孤儿文件）
- [ ] 产物目录无 fjs.dll 等历史孤儿（构建产物目录只增不减，出包前 ls 复查一次）
- [ ] 产物目录**无 `ds_player.exe.WebView2` 等运行时数据目录**（v0.9.8 实锤：曾在 Release
      目录里起动过 exe，WebView2 写入 56MB 用户数据被压进 7z——26MB 包变 43MB；冒烟
      一律解压到临时目录跑，勿直接跑 Release 目录内的 exe）

**冒烟（分钟级，发版前必跑）**：
- [ ] `dart run tool/qjs_crash_probe.dart 1` → 「全部完成，未崩溃 ✓」
      （模块 loader 跨堆释放回归守卫；换 dll 后必跑）
- [ ] 解压 7z → ds_player.exe 起动 ≥1 分钟不闪退；裸包直接播一条（MDK 缺省内核
      出帧）；插件中心三 Tab 正常（QJS 卡「未安装」引导态 + 三运行时槽位）
- [ ] 装市场插件 qjs-win 后 qjs 源可用；装 mpv-win 后设置页可选 MPV 且实播
      （native-lib 消费模式闭环，PC 拆包 §五/§六）

**回归门禁**：analyze 零问题 + flutter test 全量绿（与 Android 同门）。
**验收包命名**：正式版 DsPlayer-<ver>-windows-x64.7z（v0.9.6 起）；开发验收包加后缀
（如 -pcplugin）与正式包区分，勿混入发版资产。
**五资产**：APK×3 ABI + Windows 7z + SHA256SUMS（`gh release upload --clobber` 同步重传）。
**市场侧联动**：插件市场有变动时先跑 dsplayer-plugin 仓 check_market.py
对账闸门再发布（见该仓 README）。

### 附件校验
```bash
cd pack/dist && sha256sum *.apk *.7z > SHA256SUMS.txt
```

## 四、回归门禁（发版必过）

1. `flutter analyze` 0 error；`flutter test` 全绿。
2. 自动化链路（真实源集成测试在 test/t4_integration_test.dart，需网络）。
3. 手测清单（对照勾选）：
   - [ ] 配置导入 → 首页/分类筛选/搜索/换源
   - [ ] 详情 → 选集/换源/画质切换/收藏
   - [ ] 播放：直链（Exo+MPV 各一）+ headers 源 + 倍速 + 进度记忆恢复
   - [ ] 自动下一集；跳过片头片尾（若已实施）
   - [ ] 嗅探（Android parse=1 源一条；Windows 按当时方案状态）
   - [ ] 设置页：内核切换/插件状态、主题亮暗
4. 体积核对 + **构成复查**（mdi/fa 字体死重回包教训，2026-09-07）：
   - 三包记录实际值（2026-09-15 实测 v0.3.9 arm64 ≈ 14.7MB / arm32 ≈ 14.4MB / x86_64 ≈ 14.8MB；v0.3.8 同量级，2026-09-07 的 12.7MB 为音乐/阅读器/Agent 入库前老数据）；arm64 无硬门线，超 15MB 或对比上一版实包异常增大即查 pubspec 是否混入新重依赖。
   - 构成复查一条命令（发版前跑一次）：
     ```bash
     unzip -v pack/dist/DsPlayer-<ver>-arm64.apk | grep -E "\.ttf|\.otf|\.glsl|assets/bg" | sort -k3 -n -r
     ```
     重点盯 `.ttf`/`.otf`：**第三方包字体零引用时 icon tree shaker 不剔除、整包进 APK**（mdi 曾整包 1.3MB，flutter#191733）——出现 >100KB 的整字体即死重，查是哪个依赖带回的。
5. [SOURCE-COMPAT.md](SOURCE-COMPAT.md) 「待办」列无 P0 未修。
6. 文档闸门：`tools/doc_check.ps1 -Mode enforce` 通过（文档地图一致性 + pubspec 版本档案对齐；规范见 CLAUDE.md §文档规范）。
7. **随包材料口径**：`docs/changelog/` 直挂资产，其正文会进 APK。随包材料（changelog / README / 关于页 / 免责声明）只写用户可感知的功能行为，不写实现细节（open 版无授权，原授权泄漏约束自然失效）。
   - 实现细节只写进源码注释与内部技术文档（不进 `assets/`）。

## 五、错误日志与反馈（2026-09-15 起，v0.3.9）

- E 级日志（含未捕获异常）由 `FileErrorSink` 自动落盘 `<appSupport>/logs/ds-error-YYYYMMDD.log`
  （100KB×10 代轮转 + 第 11 文件无限 + 7 天清理，不受开关影响；设计见
  [LOGGER-DESIGN.md](infra/LOGGER-DESIGN.md) §5.4）。旧 `crash.log` 已删除，
  启动时一次性迁移为 `logs/crash-legacy.log`。
- 用户反馈时引导取该目录：Windows `%APPDATA%/com.dsplayer/logs/`（Pro，以 path_provider
  实际输出为准；1.0 公开版仍为 `%APPDATA%/com.dsplayer/`）、Android `/data/data/.../files/logs/`
  （SAF 挂载 / adb / 设备文件授权）。
- 发版后新 bug 处理路径：复现 → 先查 [SOURCE-COMPAT.md](SOURCE-COMPAT.md) 是否已知差异 →
  新差异按其「维护规则」补表再修。

## 六、发布动作

1. Releases 页上传五资产（三 APK + Windows 7z + SHA256SUMS）+ 更新说明（用户视角：新功能/修复列表，从 ROADMAP 勾选项摘）。
2. README「下载」节指向 Releases；[ROADMAP.md](ROADMAP.md) 对应任务打勾。

## 七、弱网/离线出包（2026-09-02 补）

全部 git 依赖已在 pubspec **钉死 commit**（`ref` 不用分支名；2026-09-02 起全量钉死，
含 get/canvas_danmaku/audio_service/cached_network_image_ce/flutter_smart_dialog/
window_manager/native_device_orientation/extended_nested_scroll_view/media-kit 9 处），
日常 `flutter build` / `pub get` 不再联网解析分支（已验证 `pub get --offline` 通过）。
仅当 pub 缓存缺失时才需要克隆：`pub cache clean`、换机器、升级 media-kit 版本。
弱网下的恢复顺序：

1. 直接重试 `flutter pub get`（TLS 抖动是间歇性的，多试几次常能过）。
2. 仍失败且本机有完好 checkout（`%LOCALAPPDATA%/Pub/Cache/git/media-kit-<commit>`）时，
   用它本地重建镜像（零网络）：

   ```bash
   CK="$LOCALAPPDATA/Pub/Cache/git/media-kit-<commit>"
   MIRROR="$LOCALAPPDATA/Pub/Cache/git/cache/media-kit-<urlhash>"
   rm -rf "$MIRROR"
   git clone --mirror "$CK" "$MIRROR"
   git -C "$MIRROR" remote set-url origin https://github.com/bggRGjQaUbCoE/media-kit.git
   # pub 按 origin 前缀 ref 校验镜像，必须补：
   git -C "$MIRROR" update-ref refs/remotes/origin/<ref> <commit>
   ```

   （checkout 缺 ref 时先在 checkout 里 `git update-ref refs/heads/<ref> <commit>` 再克隆。）

3. 兜底：网络可用时挂代理完成一次 `pub get` 即可，之后恢复离线。

另：Gradle 侧弱网会写坏脚本编译缓存，症状与修复见 AGENTS.md「已知坑」
（全量 Unresolved reference → 彻底重置 GRADLE_USER_HOME）。

## 八、CI 自动发版（2026-12-01 起）

`.github/workflows/` 两条流水线，产物与本文件手工出包命令**完全同参**：

| 工作流 | 触发 | 行为 |
|---|---|---|
| `ci.yml` | push master / PR | 双 job 并行：test（windows：analyze + 全量测试 exclude live）+ build-android（ubuntu：编译冒烟验 Gradle/R8 链路），不出包 |
| `release.yml` | 推 tag `v*`（须等于 pubspec 版本）或手动 workflow_dispatch | 三 job：android（版本守卫 + keystore 注入 + APK×3 + MPV 插件）→ windows（回归门禁 analyze/test + 文档闸门 + 7z 便携包）→ release（SHA256SUMS + 发 GitHub Release） |

- **测试套件是 Windows 原生**（QJS 桥按 `native/windows/x64/*.dll` 加载、平台语义/ABI 守卫用例、port_reaper `/proc` 平台专属）：analyze/test 门禁统一跑 `windows-latest`；Ubuntu 只承担 Android 编译。2026-12-01 首跑实证：同一套件在 ubuntu 上 2160 过 / 23 挂，全部为平台/时区耦合。
- **时区钉 +08:00**：只允许 `Set-TimeZone -Id 'China Standard Time'`（改 OS 时区，Dart/CRT 无 `TZ` 变量时读 OS，与开发机同机制）。**勿设 `TZ` 环境变量**——Windows CRT 只认 POSIX 格式不认 IANA 名（`Asia/Shanghai`），设了反而回落 UTC（2026-12-01 二跑实证：EPG「+0800 偏移换算到本机时区」hour 8→0）。

- **版本纪律自动化**：tag 与 pubspec `version` 不一致直接 fail（发版三件事的第 1、2 件事由版本守卫 + windows job 的 doc_check enforce 把关）。
- **签名一致性**：CI 从仓库 Secret `ANDROID_DEBUG_KEYSTORE_B64` 注入维护者 debug.keystore，**三路写入**：`~/.android`（插件 convention 手写 signingConfig 读老路径）+ `$XDG_CONFIG_HOME/.android`（**AGP 9.x 本体 debug 签名走 XDG 规范**——2026-12-01 CI `find` 实证其在 `~/.config/.android/` 随机生成，旧路径命中不了）+ `ANDROID_USER_HOME`（防 runner 镜像漂移）。android job 末尾有签名自证步打印全部产物证书，必须等于本机指纹（`342f445d…f7b3`），不一致则覆盖升级会断。一次性配置：
  ```powershell
  [Convert]::ToBase64String([IO.File]::ReadAllBytes("$env:USERPROFILE\.android\debug.keystore")) | Set-Clipboard
  ```
  粘到 GitHub 仓库 Settings → Secrets and variables → Actions → New repository secret。缺 Secret 时 android job 首步即明确报错。
- **Gradle 离线开关**：仓库钉死 `org.gradle.offline=true`（防偷偷联网），CI 用 `sed` 临时放开**仅工作区、不入库**。
- **符号铁律**：`build/symbols*` 只留在 runner，绝不进 artifact / Release。
- **发版说明**：优先取 `pack/release_notes_v<ver>.md`，缺失则 `--generate-notes`。
- **重跑幂等**：Release 已存在（tag 重推 / 手动重跑）→ `gh release upload --clobber` 重传六资产。
- 构建环境：ubuntu-latest + JDK 24 + Flutter 3.47.2（钉死）；windows-latest（自带 VS2022 / 7-Zip，构建期联网拉 mpv-dev + ANGLE 两个公开 GitHub Releases 包属预期）。
