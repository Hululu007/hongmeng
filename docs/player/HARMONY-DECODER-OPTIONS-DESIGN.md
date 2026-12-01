# 鸿蒙 4.2 解码器备选方案（media3 升级 / 预编译软解扩展）设计文档

> 状态：设计稿 ｜ 最后更新：2026-09-15
> docs/player/HARMONY-EXO-COMPAT-DESIGN.md §8）。前置阅读：docs/player/HARMONY-EXO-COMPAT-DESIGN.md（已实施的
> D4 软解回退 + D5 错误分类 + D6 设备记忆）、docs/player/HARMONY-DIAG-DESIGN.md（诊断体系）。
> 来源：2026-09-15 有踩坑作者反馈「Exo 在鸿蒙 4.2 上没法硬解是解码器问题，通常可以
> 采用预编译（解码器）或者直接 media3 解决」。

---

## 1. 概念澄清（作者的两条路是什么、跟 Exo 什么关系）

### 1.1 Exo 与 media3 的关系

**media3 = ExoPlayer 的新家。** ExoPlayer 自 2021 年起整体并入 AndroidX Media3
（`androidx.media3:media3-exoplayer`），类名从 `com.google.android.exoplayer2.*`
迁到 `androidx.media3.exoplayer.*`。所谓「直接换 media3」分两种情况：

- 作者如果还卡在 **老 exoplayer2**（2023 年停止维护）或 **media3 ≤1.5.x**，升级到
  media3 1.6.0+ 确实可能直接解决——社区实测 media3 1.6.0 对一批华为/鸿蒙设备的
  MediaCodec 兼容问题有修复（官方 changelog 不点名厂商，只写 "on some devices"）。
- **本项目已经在 media3 1.9.2 上**：`third_party/video_player_android/android/
  build.gradle.kts` 的 `exoplayerVersion = "1.9.2"`。1.9.2 > 1.6.0，上述修复已包含；
  且 1.9.1 还修了「Dolby Vision 回退 AVC/HEVC codec 失败」这类 decoder fallback bug，
  1.11.0（2026-08）修了「某些设备 decoder 在收到输入缓冲前丢弃全部样本」。
  → **「换 media3」对本项目的残余增量只剩「再往上升版本」**（见方案 A）。

### 1.2 「预编译解码器」是什么

指**随 APK 分发的预编译软解 so**（FFmpeg、libhevc、libavc、dav1d 等），绕开设备
MediaCodec（鸿蒙 4.2 兼容层能力谎报/残缺的那一层）。在 Exo 体系里有两种接入形态：

1. **扩展 renderer**：media3 官方扩展模块（`decoder_ffmpeg`/`decoder_av1`/
   `decoder_vp9` 等）把软解 so 包装成 `Renderer`，经 `DefaultRenderersFactory`
   的 `EXTENSION_RENDERER_MODE` 注册，配合 `setEnableDecoderFallback` 在硬解
   初始化失败时回退（正是我们 D4 的机制，回退候选从「系统软解」扩到「自带软解」）。
2. **换内核**：整个解码管线换成软解播放器——**本项目的 MPV 内核就是 FFmpeg 软解的
   完全体**（`Pref.hwRender=false` 默认软解，鸿蒙真机验证过能播）。

**关键事实（2026-09-15 检索实锤）**：media3 官方软解扩展的覆盖面 = 全部音频编码
（ffmpeg/flac/opus/midi…）+ **AV1/VP9 视频**；**没有 H.264/HEVC 的视频软解扩展**。
而鸿蒙 4.2 的两个失败签名恰恰是 H.264 High@L3.1（失败 A）与 HEVC Main@L5.1
（失败 B）。→ 作者说的「预编译」若指视频 H.264/HEVC 软解，**没有现成开源件**，
需自编译 AOSP libavc/libhevc + 自写 `MediaCodecRenderer` 替代层（周级工程）。

---

## 2. 本项目现状对照（为什么作者的两条路大部分「已经做了」）

| 作者的解法 | 本项目对应物 | 状态 |
|---|---|---|
| 直接换 media3（新版本） | media3 1.9.2（随 fork 基线） | ✅ 已在 1.6.0 修复线之上，残余增量见方案 A |
| 预编译软解（音频） | 不适用（痛点是视频） | — |
| 预编译软解（视频 AV1/VP9） | media3 官方扩展可引入 | 不适用（痛点是 H.264/HEVC） |
| 预编译软解（视频 H.264/HEVC） | **MPV 内核 = FFmpeg 软解完全体** | ✅ D2（Exo→MPV 降级）已上线并真机验证 |
| 硬解失败自动回退软解 | D4 `setEnableDecoderFallback`（回退到系统软解 c2.android.*） | ✅ 已实施，等 G4 鸿蒙复测验证 |

即：作者项目（推测单内核 Exo）必须二选一才能播；本项目是**双内核 + 三层降级链**
（D1 软解重建 → D2 换 MPV → giveUp），两条路各有一个「已实现的等价物」。剩余的
开放问题只有两个，都等 G4 鸿蒙复测给数据：

- **Q1**：D4 的系统软解回退在鸿蒙 4.2 上是否救得回失败 A（能力谎报类）？
- **Q2**：失败 B（HEVC 超能力声明）救不回时，用户对「切 MPV 的黑帧/进度跳」的
  忍受度是否构成「Exo 内无缝软解」的产品诉求？

---

## 3. 方案矩阵（三档，按成本升序）

### 方案 A：fork 内升级 media3（1.9.2 → 1.11.x）——低成本，已纳入实施（2026-09-15 用户拍板）

> 状态更新：原「G4 复测失败才触发」——用户已拍板随「解码方式切换」功能一并实施，
> 落地设计见 **docs/player/EXO-DECODER-MODE-DESIGN.md §6（E4）**；本节保留为背景与验证方法。

- **做什么**：只改 fork 的 `android/build.gradle.kts` 一行 `exoplayerVersion = "1.11.0"`
  （或升 video_player_android 基线重放补丁，见 fork README 维护策略）。预期 API 零
  变动（video_player_android 用的是稳定 `ExoPlayer.Builder` 面）；`media3-test-utils`
  同步升（仅 test）。
- **实证依据**：1.9.1 codec fallback 修复、1.11.0 「某些设备 decoder 丢全部样本」
  修复（RELEASENOTES.md 1.9.1/1.11.0 段）；1.10.1 还有 API<30 的 codec 复用优化
  （鸿蒙 4.2 = API 28，正中射程）。
- **成本**：fork 内改一行 + 一次 gradle 联网 + 真机回归（半天）；不满足「无回归」
  就回滚一行。
- **触发条件**：G4 复测**仍有** Exo 解码类失败（`cls=codec` 出现）——有失败样本才
  有 A/B 对照价值。
- **验证方法**：同灰度包流程，鸿蒙真机播原失败源，对照 `cls=`/`decoderFallback`
  日志与诊断报告 `degrade.trigger` 次数。

### 方案 B：预编译软解扩展（H.264/HEVC 视频）——高成本，默认不立项

- **做什么（若立项）**：自编译 AOSP `libhevc`/`libavc`（或 FFmpeg 全量）为 so，
  自写 `MediaCodecRenderer` 替代层（不走 MediaCodec API，直接喂 Surface），经
  `RenderersFactory` 注入为最低优先级 renderer，接进现有 D4 回退链。
- **为什么默认不立项**：
  1. 无官方件，H.264/HEVC 软解 renderer 全靠自己写（media3 官方明确只有
     audio/AV1/VP9 扩展），工程量周级起；
  2. 1080p 软解耗电/发热（风险清单 §10 同款结论：能播 > 省电，但这是产品取舍）；
  3. **能力与 MPV 内核 100% 重叠**（FFmpeg 软解 + 已验证可播），区别仅是「Exo 内
     无缝」vs「D2 切一次内核（黑帧 + 进度续播）」；
  4. 野源 HEVC 1080p 标 L5.1 属转码不规范，内容侧修复（转码）才是根治，播放器侧
     兜底已有。
- **触发条件（同时满足才立项）**：G4 复测失败 B 依旧 + 系统软解回退也救不回
  （诊断报告 `cls=codec` 且 init.error 无 `decoderFallback` 成功）+ 用户明确反馈
  「切 MPV 的体验不能接受」。

### 方案 C：维持现状（D4 + D2/MPV 兜底）——默认项

- G4 复测若：失败 A 被 D4 救回（init.ok 直达）、失败 B 走 D2 秒切 MPV——即验收
  §9.1 全达成，**本方案矩阵整体休眠**，仅保留方案 A 作为常规跟进项（media3 版本
  跟随 video_player_android 上游演进）。

---

## 4. 决策树（G4 复测后的分支）

```
G4 鸿蒙真机复测（灰度包 decoderFallback=true）
├─ 失败 A 直接出画面（init.ok，无 cls=codec）
│   └─ D4 生效 → 维持现状（方案 C）；方案 A 降级为常规跟进
├─ 失败 A 仍 init.error(cls=codec)
│   ├─ 诊断报告抓 decoder 列表：系统软解（c2.android.avc/OMX.google）缺失？
│   │   ├─ 缺失 → 方案 A（升 media3 换 codec 选择/回退策略）先行；无效再评估方案 B
│   │   └─ 在场但初始化失败 → 方案 A 先行（1.11.0 设备解码修复正对路）
├─ 失败 B 走 D2 切 MPV 出画面
│   └─ 问用户：切内核黑帧可接受？ 可接受 → 方案 C；不可接受 → 方案 B 立项评审
└─ 失败 B 连 MPV 都失败
    └─ 非 Exo 层问题（网络/源），另立诊断
```

**G4 复测时必须顺带采集的数据（决定后续所有分支）**：鸿蒙 4.2 的 MediaCodec
decoder 全列表。做法：诊断报告（关于页生成）已含环境快照；补一条
`adb shell dumpsys media.player` 或在 logcat grep `MediaCodecUtil` 的 decoder
枚举输出，确认 `OMX.google.hevc.decoder` / `c2.android.hevc.decoder`（系统软解）
是否在场——**这是方案 B 立项评审的前置数据**（系统软解都在场且 D4 失败，说明
回退候选被严格能力检查拦下，自编译软解才有增量）。

---

## 5. 方案 A 落地步骤（若触发）

1. `third_party/video_player_android/android/build.gradle.kts`：
   `val exoplayerVersion = "1.11.0"`（含 media3-exoplayer/hls/dash/rtsp/
   smoothstreaming 五处，同一变量统一钉版）；
2. `cd android && ./gradlew :video_player_android:assembleDebug`（临时开网一次，
   AGENTS 铁律）——API 若有断代（1.9→1.11 的 `MediaCodecVideoRenderer` 内部变更
   不影响稳定面，预期零改动），编译报错即回退版本号；
3. `ExoCompatTest` + 既有 flutter test 回归（门禁不变）；
4. 出灰度包（`--no-obfuscate`，同 P4 物料约定），鸿蒙真机 A/B：1.9.2 包 vs 1.11.0
   包各播原失败源 ×3，对照诊断报告 `cls=codec` 出现次数；
5. 无效则回滚一行 + 恢复 offline 标志，结论记入本方案文档 §6。

## 6. 实验记录（真机 A/B 后回填）

| 日期 | 包 | media3 | 失败源 | 结果 | 证据 |
|---|---|---|---|---|---|
| （待 G4 复测回填） | | | | | |

---

## 7. 风险与边界

| 风险 | 缓解 |
|---|---|
| media3 1.11.x 与 video_player_android 2.12.1 的 pigeon 生成面有 API 漂移 | 只动 exoplayerVersion 一行，编译期即暴露；回滚 = 还原一行 |
| 升级引入新行为差异（HLS live 边界/缓冲策略）影响正常设备 | 非鸿蒙真机回归 + `flutter test` 门禁；灰度包只发鸿蒙反馈用户 |
| 方案 B 自编译软解的维护成本（NDK/源码跟进） | 默认不立项；立项则限定只在鸿蒙门控设备启用（复用 D4 的 native 门控） |
| 诊断报告误导（能力谎报导致 decoder 列表「在场」但不可用） | decoder 列表只作立项前置参考，最终以 A/B 实测为准 |

## 8. 与既有文档的关系

- docs/player/HARMONY-EXO-COMPAT-DESIGN.md：本方案矩阵是其「§2 video_player 升级（❌ 后续）」
  与「§1.3 行业调研（media3 1.5→1.6 修复）」两行的展开与更新——1.9.2 已含 1.6.0
  修复线，升级目标相应上调至 1.11.x。
- MPV 内核能力：方案 B 的能力对照物（MPV=FFmpeg 软解），MPV 落地后方案 B
  的「无缝软解」诉求进一步弱化。
