# 鸿蒙/华为设备 Exo 解码兼容性处理 设计文档

> 状态：部分实施（2026-09-21 用户确认鸿蒙已不闪退，D4-D7 验证闭环生效；G4 的灰度定量复测待做） ｜ 最后更新：2026-09-21
> 前置阅读：docs/player/HARMONY-DIAG-DESIGN.md（诊断体系与 D1/D2 降级状态机）、docs/infra/LOGGER-DESIGN.md
> 目标：在不动 D2（已验证有效）的前提下，把 Exo 侧能做的兼容处理全部落地——
> 核心是 **D4：Exo 内部解码器软解回退**（fork video_player_android），配套错误
> 分类、设备级降级记忆、诊断补强。

---

## 1. 问题定案（真机证据链）

### 1.1 两份失败签名（同一台鸿蒙 4.2 设备）

| | 失败 A（直链 MP4→TS） | 失败 B（红果短剧 MP4） |
|---|---|---|
| 容器/编码 | `video/mp2t` + H.264 `avc1.64001F`（**High@L3.1**） | `video/mp4` + HEVC `hvc1.1.6.L186`（**Main@L5.1**，1080×1920@30） |
| 能力查询 | `format_supported=YES` | `format_supported=NO_EXCEEDS_CAPABILITIES` |
| 定性 | **能力谎报**：MediaCodec 宣称支持、实际解码崩——鸿蒙兼容层典型病 | **真超能力**：解码器声明能力集盖不住 HEVC L5.1（野源转码 SPS 声明激进） |
| 附加 | 1080×450（高度非 16 对齐，硬解常见雷区） | 二次 formatRetry 按 HLS 重试 → `Source error`（对解码类错误徒劳） |

共性：**野源转码 SPS 不规范**（HEVC 1080p 标 L5.1；450 高度）+ **鸿蒙 4.2 MediaCodec 兼容层较真/残缺**（能力谎报、`decoder_name=null` 无诊断信息）。正规 Android 设备普遍容忍，鸿蒙不复容忍。

### 1.2 为什么 MPV 能播（自洽性验证）

本 app `Pref.hwRender` 默认 false → MPV 走**软解**（FFmpeg），完全绕开鸿蒙 MediaCodec 硬解管线。D2（Exo→MPV）真机验证有效——这是假设矩阵 **H1（硬解 codec 差异）的实锤**，也是 H1/H5 兜底验证条款的兑现。

### 1.3 行业调研结论（2026-09-14 检索）

| 层次 | 方案 | 来源/先例 | 对本项目的适用性 |
|---|---|---|---|
| Exo 内部 | `DefaultRenderersFactory.setEnableDecoderFallback(true)`：主解码器初始化失败自动尝试更低优先级解码器（含软解 c2.android.*/OMX.google.*） | ExoPlayer #8185（默认 false 的官方讨论）、掘金 ExoPlayer 源码分析、media3 官方排障文档 | **首选**。但 Flutter 官方 `video_player` 不暴露 RenderersFactory，需 fork |
| 设备门控 + fork 播放插件 | fork `video_player_android` 打华为/鸿蒙门控补丁 + dependency_overrides 本地覆盖 | **现成范本**：imlinhanchao/growth-diary 的 HUAWEI_FIX_README（video_player_android 2.8.17，Huawei/Honor 门控 + EXTENSION_RENDERER_MODE_PREFER）；Flutter #81804（联发科 OMX.MTK 同款病） | 与本仓库 path-override 模式（drpy3）同构，工程路径现成 |
| 跨播放器回退 | Exo 失败换内核 | Jellyfin/Xibo "switch player"、国内双内核（Exo/IJK）惯例 | **已上线（P3-D2），真机验证有效** |
| 升级媒体栈 | media3 1.5.x 华为已知 bug → 1.6.0 兼容修复（随 video_player_android 版本） | HUAWEI_FIX_README | 作为 fork 基线选择的考量项，非独立方案 |
| 内容侧转码 | 平台侧重编码规避 | Netflix/大平台 | 野源聚合不适用 |

---

## 2. 方案总览（本期做/不做）

| 编号 | 项 | 做否 | 摘要 |
|---|---|---|---|
| D4 | **Exo 软解回退**（fork video_player_android 2.12.1，native 门控） | ✅ 做 | 华为/荣耀/鸿蒙设备（+debug 包）自动 `setEnableDecoderFallback(true)`；`format_supported=YES` 类失败在 Exo 内被软解救回，不再烧降级链 |
| D5 | **错误分类驱动的重试/降级策略** | ✅ 做 | PlatformException 按签名分类：codec 类跳过 formatRetry（徒劳+噪声）、直走降级；source 类维持现状 |
| D6 | **设备级降级记忆升级** | ✅ 做 | 现有 memo 按源 URL；升级为会话级设备记忆——同设备 ≥2 个不同源 Exo 解码失败后，后续集直接快路径降级 |
| D7 | **诊断补强** | ✅ 做 | `init.error` 事件带分类 token 与 `format_supported` 摘录；诊断报告可见分类统计 |
| D8 | **No active player with ID 1 排查** | 🔍 排查项 | 截图 22:23:58.260 出现 media_kit 错误于 Exo retry 窗口内——先取 detail 堆栈定位，堆栈清晰且修复面小时顺手修，否则独立立项 |
| — | video_player 升级（media3 1.6 华为修复） | ❌ 后续 | fork 钉 2.12.1 基线；升级与 fork 冲突，作为 fork 后的独立演进项（展开为 docs/player/HARMONY-DECODER-OPTIONS-DESIGN.md：现状已在 media3 1.9.2，升级目标上调至 1.11.x；预编译软解扩展评估亦在该文档） |
| — | HEVC 类（NO_EXCEEDS_CAPABILITIES）在 Exo 内救回 | ⚠️ 部分覆盖 | 软解回退对"严格能力检查"场景的效果需鸿蒙真机验证（软件解码器同样可能拒 L5.1 声明）；救不回的仍走 D2，零劣化 |

---

## 3. D4：Exo 软解回退（核心方案）

### 3.1 fork 方案：vendor 本地路径包

- **基线**：`video_player_android` **2.12.1**（当前锁定解析版本，pubspec.lock 实锁；`video_player` 2.14.0）
- **落位**：`third_party/video_player_android/`，从 pub cache 拷贝后**剥离 `example/` `test/`**（2.9MB → 约 0.4MB），保留 `pigeons/`（定义参考）与全部源码
- **接线**：主 `pubspec.yaml` 新增 overrides 段：
  ```yaml
  overrides:
    video_player_android:
      path: third_party/video_player_android
  ```
  ⚠️ **双文件同步铁律**（CLAUDE.md/内存实锤）：本机 `pubspec_overrides.yaml`（gitignore）的 `dependency_overrides` 是**整体替换**主 pubspec 同名段——同一 entry 必须同步写入该文件，否则本机构建与提交状态漂移。
- 路径依赖解析零联网（offline get 可过），gradle 走包内 `android/build.gradle.kts`（Kotlin DSL，media3-exoplayer/hls/dash/rtsp 由 `exoplayerVersion` 变量统一钉版）。

### 3.2 补丁面（精确到行，基于 2.12.1 源码勘察）

| 文件 | 位置 | 改动 |
|---|---|---|
| `android/src/main/java/io/flutter/plugins/videoplayer/texture/TextureVideoPlayer.java` | :60 `new ExoPlayer.Builder(context)` | Builder 前构造门控 RenderersFactory |
| `android/src/main/java/io/flutter/plugins/videoplayer/platformview/PlatformViewVideoPlayer.java` | :60 同 | 同上 |
| `android/src/main/java/io/flutter/plugins/videoplayer/VideoPlayerPlugin.java` | 类内新增 static helper | `ExoCompat.shouldEnableDecoderFallback(context)`（见 3.3） |

补丁形态（两处 Builder 同款）：

```java
DefaultRenderersFactory renderersFactory =
    new DefaultRenderersFactory(context)
        .setEnableDecoderFallback(VideoPlayerPlugin.shouldEnableDecoderFallback(context));
ExoPlayer.Builder builder = new ExoPlayer.Builder(context, renderersFactory);
```

### 3.3 门控策略（native 侧，决策不放 Dart）

```java
// 依 Build.MANUFACTURER / Build.DISPLAY 判定；入选即恒开——
// enableDecoderFallback 仅在主解码器初始化失败时才生效，健康播放零成本
static boolean shouldEnableDecoderFallback(Context context) {
  if (BuildConfig.DEBUG) return true;              // debug 全开：模拟器可验证回退链无回归
  String maker = Build.MANUFACTURER == null ? "" : Build.MANUFACTURER.toLowerCase();
  String display = Build.DISPLAY == null ? "" : Build.DISPLAY.toLowerCase();
  return maker.contains("huawei") || maker.contains("honor")
      || display.contains("harmonyos") || display.contains("magic");
}
```

**为什么门控放 native 而非 Dart 通道**：把开关穿透到 Dart 需要连改三包（`video_player` 的 `VideoPlayerOptions` → `video_player_platform_interface` 通道参数 → `video_player_android` 生成物，其中含 pigeon 代码生成链），fork 面扩大三倍；而门控是**设备级静态事实**（该设备是否华为系），native 七行代码即可，无按源/按次切换诉求。若未来需要按源开关，再走三包 fork 作为后手（设计留档）。

**语义与边界**（写码时勿夸大）：`enableDecoderFallback` 官方语义是"初始化失败时允许回退到更低优先级解码器"，对 **失败 A（YES 谎报）** 是对症药（软解 c2.android.avc/OMX.google 必然能解 High@L3.1）；对 **失败 B（NO_EXCEEDS_CAPABILITIES）** 的效果取决于回退候选是否也被严格能力检查拦下——**需鸿蒙真机验证**，救不回的走 D2，零劣化（见 §2 警告行）。

### 3.4 维护策略

- fork 基线钉 2.12.1；上游升级 = 重放补丁（补丁集中在 2 文件 + 1 helper，重放成本 <30min）
- `third_party/` 内放 `README.md`：fork 来源、补丁 diff、上游版本、恢复法（删 overrides 即回官方包）
- 不提交 example/test；LICENSE 保留

---

## 4. D5：错误分类驱动的重试/降级策略

### 4.1 分类器（exo_kernel 内纯函数，可单测）

```dart
enum ExoErrorClass { codec, source, unknown }
static ExoErrorClass classifyExoError(String platformExceptionText) {
  // codec：解码器选择/初始化/运行失败——重试同管线无意义，直接降级
  if (t.contains('MediaCodecVideoRenderer') || t.contains('format_supported=')) return codec;
  // source：拉流/容器问题——保留现有 formatRetry（容器推断纠偏）语义
  if (t.contains('Source error') || t.contains('Source error on thread')) return source;
  return unknown;
}
```

### 4.2 策略表

| 错误类 | formatRetry（对立格式重试） | 后续路径 |
|---|---|---|
| codec | **跳过**（真机实证：重试只是再烧一次 + `Source error` 噪声） | dataStatus=error → 宿主 `_handlePlayStall('init.error')` 即时降级（现路径，无需 12s） |
| source | 维持现状 | 维持现状 |
| unknown | 维持现状 | 维持现状 |

- 真机时序佐证：22:23:58.256 首败 → .571 retry 终败，仅隔 315ms、纯浪费；分类后 codec 类直接终态。
- 实施点：exo_kernel 现有 `!ok && formatRetryable && !_formatRetried` 条件追加 `&& classify(lastErr) != codec`；两处 catch 的日志行补 `cls=` 前缀。

---

## 5. D6：设备级降级记忆升级

- 现状：`PlayDiag.memoFor/memoPut` 按**源 URL** 记忆（LRU16），同一源重进免 12s。
- 问题：短剧源同病相怜——每换一集/一源都重新踩一遍「失败 → 即时降级」的完整链路（虽不再等 12s，仍有切内核黑帧与 toast）。
- 升级：**会话级设备记忆**（PlayDiag 静态计数器，不入持久层）：
  - 触发：`_handlePlayStall` 成功完成 D2/D1 时，distinct source 计数 +1；
  - 生效：计数 ≥2 后，新会话 `sessionStart` 时直接走快路径（Exo `_startPlay` 前置判断 → 等价于用户手选 MPV 的效果，但不写 `Pref.playerKernel`、不持久化）；
  - 重置：用户手动切回 Exo 内核（`switchKernel` 调用即清零）/ app 冷启动。
  - 实施注：落点在 detail_controller 的 memo 消费处加"设备级短路"分支；诊断事件 `degrade.memo hit=device` 以便报告可判读。
- 边界：仅会话内生效、可被手动切内核一键重置——防止单一坏源把整台设备的 Exo 永久打入冷宫（风险清单 §10-3）。

---

## 6. D7：诊断补强

- `init.error` / `net.error` / 终态事件：data 追加 `cls=codec|source|unknown` 与 `format_supported=` 后的取值摘录（`YES`/`NO_EXCEEDS_CAPABILITIES`/缺省）；
- 诊断报告会话行自然带出（无报告格式改动）；
- `DeviceEnv.harmonyHint` 保持只判读不分支的既有纪律（D4 门控在 native 侧独立实现，两者互不依赖）。

---

## 7. D8：`Bad state: No active player with ID 1`（排查项）

- 现象：鸿蒙真机 22:23:58.260（Exo formatRetry 窗口内）出现 media_kit 格式错误——疑似某组件在内核销毁/重建窗口摸了已 dispose 的 media_kit Player（音乐接管/弹幕/预取链路待排查）。
- 步骤：悬浮日志展开该行 **detail 堆栈**（或诊断报告）→ 定位调用点 → 若属 S6 同类守卫缺失则按「埋点+守卫」最小修复；若与 P3 降级编排交叉，遵守"降级自身不造竞态"约束。
- 不盲修：无堆栈前不动代码。

---

## 8. 实施步骤（G1–G4）

| 阶段 | 内容 | 验证 |
|---|---|---|
| G1 | vendor fork + 门控补丁 + overrides 双文件接线 | `pub get --offline` 过；debug 包模拟器/真机播放与 0.3.5 无回归（fork 无损验证）；`shouldEnableDecoderFallback` 真值表单测 |
| G2 | D5 分类器 + formatRetry 跳过 + D7 诊断 token | 分类器单测（YES/NO_EXCEEDS/Source error/未知四用例）；debug 包自造错误路径观察日志 cls 前缀 |
| G3 | D6 设备级记忆 | 单测（阈值/重置/手动切内核清零）；模拟器模拟降级链路观察快路径 |
| G4 | D8 堆栈取证 + 鸿蒙用户灰度复测 | 诊断报告对照：`degrade.trigger` 次数下降（D4 生效则不再出现 codec 类降级）、首帧直达 `init.ok` |

灰度包建议 `--no-obfuscate` 诊断包（沿用 P4 物料约定），先发鸿蒙反馈用户。

---

## 9. 验收标准

1. **鸿蒙真机（核心）**：原失败源在 Exo 下直接出画面（D4 对失败 A 生效），或降级更快且诊断报告 codec 类 `degrade.trigger` 不再出现；失败 B 若仍走 D2，行为不劣化。
2. **正常设备零回归**：非华为系设备 `shouldEnableDecoderFallback=false`，主解码器一次成功，播放路径与 0.3.5 无差异；debug 包全开 fallback 亦无回归。
3. **分类器**：单测覆盖四类签名；formatRetry 不再对 codec 类错误触发。
4. **回归门禁**：`tools/dev.ps1 analyze` 0 error；`tools/dev.ps1 test` 全绿（新增分类器/门控/设备记忆单测）；既有 451+ 用例不回退。
5. **fork 卫生**：`third_party/` 体积 ≤0.5MB；README 完整（来源/补丁/恢复法）；删 overrides 后官方包可无缝回退（编译验证一次）。

## 10. 风险清单

| 风险 | 缓解 |
|---|---|
| fork 后 video_player 上游安全/兼容修复不再自动跟进 | 基线钉 2.12.1 + README 登记升级流程（重放补丁）；补丁面仅 3 文件 |
| overrides 双文件不同步导致"提交了但本机没生效"（历史实锤） | G1 验收显式核对两文件 + `pub get --offline` 后确认 registrant 生效 |
| `enableDecoderFallback` 在鸿蒙兼容层无软解候选（c2.*/OMX.google 缺失） | 回退失败仍走既有 D2，零劣化；诊断报告可判定（init.error 是否消失） |
| 软解高分辨率耗电/性能（failure B 若软解成功） | 仅在硬解失败后触发，属"能播 > 省电"的正确取舍；1080×1920@30 软解在中端机可承受 |
| NO_EXCEEDS_CAPABILITIES 场景回退无效 | 见 §2 警告行：部分覆盖预期，救不回走 D2 |
| 设备级记忆误伤（单坏源升级成全设备绕行） | §5 阈值 ≥2 个**不同**源 + 手动切内核即重置 + 会话级不持久 |
| 并行会话工作区冲突 | 实施前 `git status` 核对；vendor 目录独立无交集 |
