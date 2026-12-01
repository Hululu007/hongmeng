# MPV-UPSTREAM-REFERENCE-DESIGN — 上游参考工程：Predidit/media-kit 零回归摘取框架（MPV 优化完善阶段任务书）

> 状态：部分实施（真机回归矩阵待做） ｜ 最后更新：2026-09-30 ｜ 关联版本：v0.7.5 ｜ 关联代码：lib/plugin/mpv_kernel/、lib/services/kernel_plugin.dart

## 一、定位与原则

- **本文档 = MPV 优化完善阶段的任务书与安全框架**。参考源 = `Predidit/media-kit`（Kazumi 作者 fork，本地浅克隆 `build/_probe/media-kit-predidit`，gitignore 内）；**运行时依赖不动**：既有 media-kit fork（`bggRGjQaUbCoE/media-kit` @ `08b7b941`，pubspec 7 处 override 钉 commit）。
- **零回归的工程定义**：① 默认播放路径逐字节不变（`VideoControllerConfiguration` 现值、mpv 初始属性集、URL 处理三件套均不动）；② 变更只落在错误路径 / 默认关的可选路径；③ 每项独立 commit 可回滚；④ 回归矩阵证据化（§五）。
- **谱系纪律：抄行为，不抄结构。** 自研 MPV 内核（`lib/plugin/mpv_kernel/`）基于既有 media-kit fork，Predidit 属上游参考谱系；禁止按 Predidit 的结构重构既有实现，只摘「失败模式认知 + 错误路径守卫 + 触发式逃生门」。

## 二、取证异常记录与复核结论

**异常（2026-09-28 会话）**：产出初稿时工具通道出现伪造/交叉污染——①一段 Bash 输出为注入的 markdown 测试标记物（`## Hair Porosity` / `Marker: PREDIDIT_FIX_TEST_114_1`）；②对 pub-cache fork `real.dart` 的 grep 返回了 unified diff hunk（交叉污染）；③diff 续段语法不合法。初稿因此全部证据打 `[待复核]` 并停手（未改任何代码）。

**复核定案（2026-09-30 会话）**：先以内容已知文件（`plugin.json`、`pubspec.yaml` 头部）做探针，逐字节一致 → 通道恢复可信；随后按初稿 §五清单逐条复核，**8/8 通过**，结论已并入 §三。残留说明：diff 中段（160-380 行区间）仅在污染窗口读过一次，其内容已由前段、后段与新增测试文件三方佐证一致。

## 三、已定案证据

### 3.1 两侧基本盘

| 项 | 既有 media-kit fork（08b7b941） | Predidit fork（main @ 803c4a2，2026-09-27） |
|---|---|---|
| 活跃度 | 既有基线 | 活跃：Kazumi 生产在用，19+ PR，Flutter 新版本适配分支 |
| native 库分发 | `media_kit_libs_*` 5 子包（gradle） | **libs 包全删**，改 code assets hook（`hook/build.dart` + `native_bundles.json`；`buildCodeAssets=false` 时 hook no-op；source 支持 bundled/system/local） |
| `MediaKit.ensureInitialized({String? libmpv})` | 有（跨包 dlopen 绑定点） | **有，签名一致**（`media_kit.dart:23`）→ 跨包 dlopen 架构兼容前提成立 |
| `setMediaHeader`（fork 扩展） | 有（`real.dart:1906` → 静态 `setHeader`：UA/`referrer` 走独立属性，headers 走 `http-header-fields`，assert 禁 headers 带 UA） | **无** |
| `Player.create(configuration:)`（fork 扩展） | 有 | **无** |
| `Media(httpHeaders:)` | 无（既有 fork 移除） | 有（上游式） |

### 3.2 运行时 fork 未加固面（T1/T2 的问题驱动，均为本次复核实读）

1. **事件处理无空指针守卫**：`real.dart:948/1014` 对 `event.ref.data` 直接 cast 后即解引用，`prop.ref.name.toDartString()` 先于任何 format 判断；Predidit `803c4a2` 针对的正是这里（属性不可用/删除时 mpv 事件携带 `format=NONE, data=null`；极端 teardown 下 name/data 异常）。现有代码靠 format 守卫「侥幸」挡住删除事件，异常边缘窗口真实存在。
2. **flag 读法为 Int8**：`real.dart:1018/1029`（pause/core-idle），mpv 的 MPV_FORMAT_FLAG 数据是 4 字节 int——非崩溃项，Predidit 已改 Int32。
3. **disposed 竞态抛 StateError**：`setProperty/getProperty` 均带 `throwIfDisposed()`（real.dart 共 26 处）；MPV 控制器的 8 处属性写调用点（下表）不在任何 catch 保护区（全 controller 仅 4 处 catch：523/1090/1129/1205）→ dispose 竞态下异常直接进异步链。
4. **MPV 控制器属性调用面**（v0.7.5 实测行号，全部为写、零 `getProperty` 读——状态一律消费 Dart 侧流）：

| 行号 | 调用 | 场景 |
|---|---|---|
| 572/574/584 | `command(['change-list','glsl-shaders',…])` | Anime4K 動静切换 |
| 639 | `setMediaHeader(userAgent: …)` | `_initPlayer`（新实例，无 disposed 面） |
| 761 | `setMediaHeader(userAgent:, referer:, headers:)` | `_createVideoController`，open 前 |
| 775/776 | `setProperty('user-agent'/'referrer', …)` | open 前双保险（DASH 分片 403 修复） |
| 801 | `setProperty('vid', …)` | 听视频，`_setData` 尾部与 open 后——**dispose 竞态窗口最实** |

### 3.3 Predidit `803c4a2`（"handle unavailable mpv properties safely"）修复定性

991 行 diff，五部分：①新增 `native_property.dart` 安全读器（null 安全 + arena 内存管理，`readNativeString/Int64/Node` + `NativeNodeMap`）；②`_handler` 加 `data==nullptr`/`name==nullptr` 守卫 + flag Int8→Int32；③audio-params/video-params 处理改用 NodeMap（类型安全提取）；④observed 回调与 `path`/`playlist-pos` 读取改安全读器（后者加越界检查）；⑤Darwin 侧 `MPVHelpers.swift` 守卫 + 新增 `video_dimensions.h` C++ 助手；附两个测试文件（事件无载荷行为 + 属性读器单测）。**结论：修复本体在 media_kit 包内部，项目层不可达。**

### 3.4 属性基线对照与裁决（防「看起来是提升」）

Predidit 初始属性集（`real.dart` init 段）对照自研 MPV 控制器（`_initPlayer` opt + per-media extras；extras 经 fork `real.dart:377` 落为 mpv 属性）：

| 属性 | Predidit | MPV 控制器 | 裁决 |
|---|---|---|---|
| `keep-open: yes` | 有 | 未设（completed 事件驱动循环/连播） | **一票否决**：语义冲突 |
| 渲染类（`scale/dscale=bilinear`、`dither=no`、`sigmoid/correct/linear-downscaling=no`、`hdr-compute-peak=no`） | 有 | 未设 | **一票否决**：改变画面输出 |
| `subs-fallback/subs-with-matching-audio`、`osd-level` | 有 | 不适用（mpv 字幕未用、控制层自绘） | 不收 |
| `cache/cache-on-disk=yes` | 有 | extras 按源/电视/文件分策略（`Pref.initBuffer/initLiveBuffer`） | 不收（双轨冲突+磁盘占用） |
| `ao=opensles`（旧模拟器 null） | 有 | `ao=Pref.audioOutput`（可配置） | 不收（已有配置面） |
| `demuxer-max-bytes/back-bytes` | bufferSize 常量 | extras 策略 | 不收（已有策略） |
| `network-timeout: 5` | 有 | 未设 | **需 A/B**（慢源误伤风险） |
| `demuxer-lavf-o` 内 `seg_max_retry=5` | 有 | extras 组装未含 | **需 A/B**（分片瞬断重试；注意与本项目 B 站分片 403=鉴权问题语义不同，救不了鉴权） |
| `hr-seek: yes / hr-seek-framedrop: no` | 有 | 未设 | 需 A/B（seek 行为） |
| `audio-display: no` | 有 | 未设 | 需 A/B（纯音频封面轨抑制） |

## 四、实施任务书（下阶段 MPV 优化完善）

### T0 基线固化（零代码，先行）
真机三件套（小米 K60U / 荣耀 / TV 盒子）+ Windows `DS_SELFTEST`，用 DebugAutomation（`play`/`dump`/`logpull`）+ PlayDiag（first.frame latency、`degrade.*`、错误事件计数）留档当前 MPV 健康证据。此后每项改动重放比对。性能纪律：release/profile、同源同网、冷热分开。

### T1 错误路径写守卫（唯一允许直接实施的代码项）
- **改动面**：`mpv_kernel/mpv_kernel.dart` 新增守卫 helper（try/catch + `PlayDiag.event` 留痕 + debugPrint；同步写与异步 command 双形态；独立成可注入 onDiag 的小文件以便单测——ponytail：非平凡逻辑留一个可跑检查），§3.2-4 的 8 处调用点过一遍；同时审计各调用点的异常着陆面，仅在无更高层 catch 兜底处落地（`_initPlayer` 内的 639 为新建实例，无 disposed 面，不包）。
- **安全论证**：happy path 属性写成功、catch 永不进入；仅 disposed/不可用分支行为从「StateError 进异步链」变为「留痕后静默」。§3.2-3 是真实问题驱动。
- **验收**：analyze 0 error + 相关 test 文件 + T0 矩阵重放；守卫路径以代码审查 + 静态路径论证为主（disposed 竞态难人为构造）。
- **回滚**：独立 commit，revert 即回。

### T2 触发式逃生门（默认不做，写入档）

1. **包内加固（vendor 路线）**：触发条件 = 真机取证（tombstone/dropbox）指向 media_kit `_handler` 的换集/卸载瞬间 SIGSEGV 且可复现。步骤 = 拷运行时 fork 的 `media_kit`+`media_kit_video` 两包进 `third_party/`（path override；⚠️ `pubspec_overrides.yaml` 的 dependency_overrides 整体替换主文件同段，双文件同步），按 §3.3 摘 `803c4a2` 守卫（①② 必摘，③④⑤ 随手）；libs 族 5 包不动；验收走全量矩阵 + 混淆 release。
2. **SurfaceTexture 回退**（Predidit `enableAndroidSurfaceProducer: false`）：其 Skia-only 前提在 Impeller 主渲染器下价值≈0——只作为长尾设备黑屏的组合拳（关 Impeller + SurfaceTexture）记入 `MPV-RENDER-DESIGN` 降级阶梯，**不写代码**。
3. **libmpv so 升级通道**：触发条件 = 出现「旧 so 播不了、新 so 能播」的具体源。A/B 用 files 目录安装模式（`kernel_plugin.dart` files 优先加载，删目录即回滚）；升级走自家 CI 重编**保 ff_dash_demuxer + libxml2**（Predidit 的 Android 二进制无此定制，勿直取）；componentVersion 双处同步 + 市场三件套照走。

## 五、回归矩阵（每项改动必过）

真机三件套 + tv34（UI 语义）+ Windows selftest；PlayDiag 比对 = 首帧延迟在噪声带内、无新增错误事件；每项独立 commit，过不了即回滚，不恋战。

## 六、明确不做清单

- 不整体换依赖；不动 `VideoControllerConfiguration` 默认值（真机无 vo / 模拟器 `mediacodec_embed` 是实测定案）；不按 §3.4「一票否决」项改属性集。
- 不照 Predidit 结构重构自研 MPV 内核；ohos / x11 / SPM / 截图等与播放主链无关的全部不碰。
- Windows 侧受桌面冻结条款：libmpv 桌面升级只在「真坏了」时做。
- 无真实问题驱动时，一切「看起来是提升」的属性/结构改动不收（YAGNI）。

## 七、实施记录

### T1 错误路径写守卫（2026-09-30 实施）

实施 commit = 本次提交（代码+文档单 commit，`git log --grep='MPV-UPSTREAM-REFERENCE'` 可复核；T2 未实施——触发式，未触发）。

**改动**：

- 新增 `lib/plugin/mpv_kernel/utils/mpv_write_guard.dart`：`MpvWriteGuard.sync`（setProperty/setMediaHeader 的 void 形态）与 `MpvWriteGuard.async`（command 的 Future 形态）双形态守卫——try/catch + `PlayDiag.event('mpv.write.gone', '<tag>: $e')` + debugPrint，返回 bool；onDiag 可注入（默认 PlayDiag.event，单测覆盖用）；catch 内只留痕，禁止重试/降级。
- `mpv_kernel/mpv_kernel.dart` 两处落守卫（行号为实施后实测）：
  - `setShader` 三处 glsl-shaders command（578/587/596）包 `async` 守卫——外部链 `kernel_settings.dart:59` / `kernel_bottom_bar.dart:324` 手势闭包无 catch，是裸抛面；`await copyShadersToExternalDirectory` 刻意留在守卫外（shader 落盘失败是真实初始化错误，保持原路径进 setDataSource 的 init.error）。
  - `_applyOnlyPlayAudioMpv` vid setProperty（810）包 `sync` 守卫——外部链 `setOnlyPlayAudio`（`kernel_settings.dart:156` / `player_settings_sheet.dart:105` 手势闭包）无 catch。
- 审计后**不包**的 4 处：646（`_initPlayer` 内新建实例，无 disposed 面，任务书定案）；768/782/783（`_createVideoController` 内，唯一上游 `setDataSource` → 既有 524 行 catch 兜底，符合「仅在无上层兜底处落地」）。getProperty 全仓零调用，未涉及。
- 铁律自查（§六）：未改属性集、未动 `VideoControllerConfiguration`、未换依赖、未 vendor、未重构 MPV 内核、无 forceAppUpdate。

**验证**：`flutter analyze --no-pub` **0 issue**；全量 `flutter test --no-pub` **1019 passed + 5 skipped 全绿**（含新增 `test/mpv_write_guard_test.dart` 6 用例：同步/异步抛错不外抛且留痕被调、跨 microtask 抛错被接住、happy path 零进 catch、onDiag null 静默）。守卫路径以代码审查 + 静态路径论证为主（disposed 竞态难人为构造，任务书 §四 T1 验收口径）。

**T0 状态（部分完成）**：TV 盒子（192.0.2.10:5555）在线，DebugAutomation 三件套已执行并留档 `build/`（gitignore，不入 git）：`t0-dbbox5c-dump.log`（DSDEBUG 全景 dump）+ `t0-dbbox5c-logpull-20260930.txt`（日志快照 167KB，2026-09-30 11:22）。缺口：盒上前排源均为工具/书籍型（设置中心(DS)、番茄小说[书]），`play` 分别落 action-webview（exo）与阅读器路径，**MPV 内核视频播放基线未取得**——§五回归矩阵执行时先选定直链影视源再补首帧延迟/错误事件基线并重放比对。小米 marble 当时离线未执行。实验后盒子配置已还原（源=设置中心、内核=exo）。

**回滚**：revert 本 commit 即回（纯错误路径增改，无配置/依赖/属性集变更）。
