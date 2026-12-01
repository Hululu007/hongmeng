# Exo 解码方式切换（硬解/软解透明化）设计文档

> 状态：部分实施（2026-09-21 用户确认鸿蒙已不闪退；G3 的三态定量复测仍待做，属数据回填非缺陷） ｜ 最后更新：2026-09-21
> 三态实测待用户（结果回填 docs/player/HARMONY-DECODER-OPTIONS-DESIGN.md §6）。
> 增补（2026-09-15 用户反馈后）：①模拟器硬解拦截——模拟器无视频硬解，转译环境
> 硬解初始化有 native crash 风险（用户模拟器切硬解闪退实锤），`normalizeMode`
> 统一拦截（菜单 hw 置灰、switchDecoderMode/设置页切换回退 auto + 提示）；
> ②设置页播放器 tab 新增「解码方式（Exo）」SegmentedButton 入口（不依赖三点
> 菜单，切换下次播放生效）；③灰度包增补 x86_64 变体（模拟器用户请装 x86_64 包，
> 勿用 arm64 包走转译）。
> 前置阅读：docs/player/HARMONY-EXO-COMPAT-DESIGN.md（D4 软解回退门控，本设计在其上叠加）、
> docs/player/HARMONY-DECODER-OPTIONS-DESIGN.md（media3 升级为本文档 E4 纳入实施）
> 已拍板决策（2026-09-15 苏格拉底问答）：①强制语义 = **尽力并回退**（强制只改首选，
> 硬解失败仍回退软解，但菜单/诊断明示）；②持久化 = **全局持久、按内核分存**
> （写 Pref 跨启动，仅 Exo 生效）；③覆盖范围 = **仅 Exo 内核**（MPV 维持现状）；
> ④本次**含 media3 1.9.2→1.11.x 升级**。

---

## 1. 概念定界（Exo 语境下的「硬解/软解」）

- Exo（media3）的视频解码**全部经 MediaCodec API**；「硬解/软解」的区别在解码器
  组件本体：硬件解码器（`OMX.hisi.*`/`OMX.MTK.*` 等厂商件）vs 系统软解
  （`c2.android.avc.decoder`/`OMX.google.*`）。media3 的 `MediaCodecInfo` 带
  `hardwareAccelerated`/`softwareOnly` 标记（低版本 API 靠名称推断，带 `inferred`
  标志，判定函数要容忍）。
- 现状：解码器选择是黑盒——media3 默认硬解优先；D4 的
  `setEnableDecoderFallback` 让华为系设备（+debug 包）硬解初始化失败时自动换
  列表中后续解码器（即系统软解）。鸿蒙能播大概率就是这条链在兜底，但**用户
  看不到、控不了**。
- 本设计把三件事补齐：**可选**（用户手动定首选）、**可见**（当前实际在用什么解）、
  **可诊断**（decoder 事实进 PlayDiag 诊断报告）。

## 2. 方案总览

| 编号 | 项 | 摘要 |
|---|---|---|
| E1 | fork：解码顺序偏好 + 实际 decoder 上报 | `MediaCodecSelector` 软解置前变体；`AnalyticsListener.onVideoDecoderInitialized` 上报 decoder 名；fork 内自注册 MethodChannel（双向上报+下发） |
| E2 | Dart：偏好状态 + 会话归属 | `Pref.exoDecoderMode`（auto/hw/sw，默认 auto）；ExoKernel 持 Rx 实际态；切换=写 Pref + 通道下发 + 当前集进度续播 |
| E3 | UI：三点面板「解码方式」行 | Exo 专属 tile（当前态副标题实时显示）+ 三选弹层；UiActions 全量注册 |
| E4 | media3 升级 1.9.2 → 1.11.0 | fork `exoplayerVersion` 一行；带 1.9.1 codec fallback 修复、1.10.1 API<30 codec 复用优化（鸿蒙 4.2=API28 正中射程）、1.11.0 设备解码修复 |
| E5 | 诊断 | `decoder.actual=<name> (hw\|sw)` 进 PlayDiag 会话；「硬解失败已回退」toast 明示 |

## 3. E1：fork 补丁面（third_party/video_player_android）

### 3.1 解码顺序偏好

- `VideoPlayerPlugin` 新增静态字段 `decoderOrderPreference`（`"auto"`/`"sw_first"`）
  + 静态 setter；由 3.3 的通道下发。**不改上游 pigeon 通道链**（D4 同款理由）。
- 两处 ExoPlayer.Builder 补丁点（`TextureVideoPlayer`/`PlatformViewVideoPlayer`
  的 create lambda）在现 `DefaultRenderersFactory` 构造上追加：
  ```java
  if ("sw_first".equals(VideoPlayerPlugin.decoderOrderPreference)) {
      renderersFactory.setMediaCodecSelector(VideoPlayerPlugin.SOFTWARE_FIRST_SELECTOR);
  }
  ```
- `SOFTWARE_FIRST_SELECTOR`：委托 media3 默认 `MediaCodecSelector.DEFAULT` 取全量
  列表，再按 `MediaCodecInfo.softwareOnly` **稳定排序**（软解在前、硬解在后）。
  不做过滤剔除——硬解仍留在列表尾部作回退候选（配合 enableDecoderFallback 的
  「尽力并回退」语义：软解也不行时还有硬解兜底）。
- 语义矩阵：

| Pref 值 | 菜单显示 | selector | 回退链 | 实际效果 |
|---|---|---|---|---|
| auto | 自动（硬解优先） | 默认 | D4 门控不变 | 现状：硬解优先，失败换后续（含软解） |
| hw | 硬解优先 | 默认（与 auto 同行为） | 不变 | 用户意图表达 + 失败回退时明示 toast（E5）；行为上与 auto 等价是**有意的**——「强制」已被拍板为尽力并回退 |
| sw | 软解优先 | SOFTWARE_FIRST | 不变 | 系统软解先上，软解也不行才试硬解 |

### 3.2 实际 decoder 上报

- `VideoPlayer` 基类构造处 `exoPlayer.addAnalyticsListener(...)`：实现
  `onVideoDecoderInitialized(EventTime eventTime, String decoderName, long)`，
  回调 `VideoPlayerPlugin.onVideoDecoderInitialized(decoderName)`（静态转发）。
- **单活跃播放器简化**：事件不带 playerId——ExoKernel 是单例、同一时刻只有一个
  Exo 流在解码，Dart 侧按「最近一次 setDataSource 之后收到的」归属当前会话。
  decoder 名单播一次（media3 对同一 codec 复用不重复回调；换集重建 controller
  会重新回调），重复到达幂等。
- 硬/软分类在 Dart 侧做（见 E2），fork 只透传原始名（低版本 API 的
  hardwareAccelerated 标记有 inferred 灰色地带，分类规则收敛在一处便于修）。

### 3.3 通道（fork 自注册，宿主零改动）

- `VideoPlayerPlugin.onAttachedToEngine` 里注册
  `MethodChannel("io.flutter.plugins.videoplayer/exo_decoder")`：
  - Dart → native：`setMode`（`auto`/`sw_first`，写静态字段；hw 与 auto 同行为，
    Dart 侧不发包）；
  - native → Dart：`onVideoDecoder`（`{name: String}`，3.2 的事件转发）。
- onDetachedFromEngine 反注册；通道处理异常全部吞掉（诊断面，绝不炸主流程）。

## 4. E2：Dart 状态与会话归属（exo_kernel + detail_controller）

- `Pref.exoDecoderMode`：字符串 `auto`/`hw`/`sw`，默认 `auto`；全局持久、仅 Exo
  消费（MPV 不读）。
- `ExoKernel`：
  - `setDataSource` 起播前经通道下发当前偏好（native static 是进程级，重启后
    Dart 侧首播时补发一次即可；给通道调用包 try-catch）。
  - `final decoderInfo = Rxn<DecoderInfo>()`：`DecoderInfo{name, isSoftware}`
    （分类纯函数 `classifyDecoderName(String)`：`c2.android.*`/`OMX.google.*`/
    含 `.sw` 后缀等 → 软解；其余硬解，含 media3 `inferred` 情形按保守判定并在
    诊断中带 `?` 标记）。通道 `onVideoDecoder` 到达即更新 + `PlayDiag.event(
    'decoder.actual', '$name (${isSoftware ? 'sw' : 'hw'})')`。
  - 回退明示：事件到达且 `Pref.exoDecoderMode == 'hw' && isSoftware` → 本会话
    首次 toast「硬解失败，已切换软解播放」（每 setDataSource 会话至多一次，
    `firstFrameAt == null` 前置）。
- `DetailController.switchDecoderMode(String mode)`：写 Pref → 通道下发 → 重播
  当前集（对齐 `switchQuality` 模式：`_startPlay(result.url, headers,
  seekSeconds: 当前位置, speed, silent: true)`；`resolving.value` 时不允许，
  toast 稍后再试）。**切换必重播**：native 偏好在 controller 创建时读取，不重建
  不生效。

## 5. E3：UI（player_settings_sheet 三点面板）

- 位置：宿主面板 `_settingsList`「播放器」节之后、「片源」节之前，插 **Exo 专属
  tile**（`c.player is ExoKernel` 才显示；MPV 不出现——已拍板仅 Exo）。
- 行内容：标题「解码方式」；副标题实时反映三段信息（Obx 读 `decoderInfo`）：
  - 首选：`自动`/`硬解优先`/`软解优先`
  - 实际：`硬解播放中 (OMX.hisi.video.avc)` / `软解播放中 (c2.android.avc)` /
    未上报时 `待检测`
  - 回退场景：`硬解失败，软解播放中`
- 点击弹三选弹层（与 `kernel_switch_sheet` 同形态）：自动 / 硬解优先 / 软解优先，
  当前项高亮；选择即 `switchDecoderMode` + 关层。
- UiActions（铁律，debug/release 双注册）：`sheet.decoder`（入口）、
  `sheet.decoder.auto` / `sheet.decoder.hw` / `sheet.decoder.sw`（三选）。
- 面板为 StatefulBuilder：选择后 `setState` 刷新副标题。

## 6. E4：media3 升级（1.9.2 → 1.11.0）

- fork `android/build.gradle.kts`：`val exoplayerVersion = "1.11.0"`（五处依赖同
  变量统一生效）。
- 临时开网一次拉依赖（AGENTS 铁律）；预期 video_player_android 2.12.1 消费的
  稳定 API 面（`ExoPlayer.Builder`/`MediaItem`/事件回调）在 1.11 无断代，编译
  报错即回滚该行（升级失败不阻塞 E1-E3，独立可回退）。
- 依据：1.9.1 修复「Dolby Vision 尝试回退 AVC/HEVC codec 失败」、1.10.1 优化
  API<30 codec 复用、1.11.0 修复「某些设备 decoder 收到输入缓冲前丢弃全部样本」
  （RELEASENOTES.md 实证条目）。

## 7. E5：诊断与验收数据

- `decoder.actual` 事件进 PlayDiag 会话流，诊断报告自然带出——G4 遗留问题
  「鸿蒙到底硬解还是软解在播」自此有数据答案。
- 鸿蒙真机三态实测回填 docs/player/HARMONY-DECODER-OPTIONS-DESIGN.md §6 实验记录表：
  auto / 硬解优先 / 软解优先 各播原失败源，记录实际 decoder 名与成败。

## 8. 实施步骤（G1–G3）

| 阶段 | 内容 | 验证 |
|---|---|---|
| G1 | fork 补丁（selector 变体 + analytics 上报 + 通道）+ Dart 侧 Pref/分类/事件接线 + media3 1.11.0 升级 | Java：selector 排序真值表单测（ExoCompatTest 同包新增，testDebugUnitTest 跑法已验证）；Dart：`classifyDecoderName` 分类单测；`pub get --offline`/analyze/全量 test 门禁；模拟器 debug 包播放冒烟（decoder.actual 事件到达） |
| G2 | UI（三点面板行 + 三选弹层 + UiActions）+ 切换重播编排 + 回退 toast | 模拟器/真机：三态切换各自重播生效、菜单副标题正确、`adb broadcast tap sheet.decoder.*` 可驱动；非华为 release 门控回归（decoderFallback=false 不受影响） |
| G3 | 灰度包（--no-obfuscate）+ 鸿蒙真机三态实测 | 回填 §7 实验表；鸿蒙验收「auto 下实际软解可见、切换软解优先稳定出画」 |

## 9. 验收标准

1. 三点面板出现「解码方式」行（仅 Exo），副标题实时显示首选 + 实际解码器；
2. 三态切换各自持久（重启保持）、切换即当前位置续播重播；
3. 硬解优先 + 硬解失败场景：不中断播放、回退软解、toast + 菜单明示「硬解失败，
   软解播放中」；
4. `decoder.actual` 进诊断报告，鸿蒙真机可判读硬解/软解事实；
5. media3 1.11.0 下全量门禁绿（analyze 0 error、flutter test 全绿、Java 单测过），
   非华为 release `decoderFallback=false` 行为不回归；
6. 非目标：MPV 侧无任何改动；上游 pigeon 通道链不动。

## 10. 风险

| 风险 | 缓解 |
|---|---|
| media3 1.11 与 video_player_android 2.12.1 API 断代 | 独立可回退（一行），E1-E3 不依赖升级成功 |
| 低版本 API 的 hardwareAccelerated 推断不准（inferred） | 分类函数保守判定 + 诊断带 `?` 标记；最终以解码器名实况为准 |
| 通道事件在 controller 销毁窗口到达（换集竞态） | 诊断用途幂等，按当前会话归属；误归属不影响播放正确性 |
| 偏好是进程级 static，Dart 重启后 native 不知情 | Dart 首播前无条件下发一次（幂等） |
| fork 补丁面扩大（+selector/+analytics/+通道） | 全部集中在 VideoPlayerPlugin/VideoPlayer/两处 Builder，README 补丁表同步更新；上游演进重放成本仍 <1h |
