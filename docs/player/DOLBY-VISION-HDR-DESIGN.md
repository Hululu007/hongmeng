# 杜比视界 / HDR 播放支持设计文档（探测驱动按需启用）

> 状态：设计稿 ｜ 最后更新：2026-10-09 ｜ 关联代码：lib/services/play_resolver.dart、lib/services/diag/degrade_policy.dart、lib/plugin/mpv_kernel/mpv_kernel.dart、third_party/video_player_android/
> 调研基线：2026-10-09 双仓排查（FongMi TV `<FongMi-TV>` @2f88a0b87 ↔ 本仓三内核现状）；同日精修校审（media_kit vo 消费链/probeStream 调用面/ffmpeg 插件依赖三项实证修正，见 D1-D3 ⚠️ 标记）。
> 设计目标：**在默认行为零回归的前提下，把杜比视界（DV）与 HDR 的可补能力全部补齐**——
> 非 DV 源的播放路径一行不改，DV 源按探测结果按需启用正确路径。

---

## 1. 背景与现状结论

### 1.1 杜比视界的难点

DV 不是一种编解码，而是 HEVC/AV1 基层（BL）+ 动态元数据（RPU）的组合。关键分界：

| Profile | 特征 | 播放要求 |
|---|---|---|
| P5（dvh1.05/.06） | IPTPQc2 专色基层，**与 HDR10/SDR 无兼容层** | 必须有 DV RPU 感知的渲染（tone-map），否则紫/绿严重失真 |
| P8（dvh0/dva1/dva2） | BL 即 HDR10 兼容 | 无 RPU 渲染时可回落 HDR10 tone-map，可看（略偏色） |
| P7（dvhe，蓝光双层 BL+EL） | EL 残差层（NLQ） | 需专门的 P7 拆层 + NLQ 合成，普通 ffmpeg 软解不支持 |
| P4（dvhe） | 蓝光单层 | 同 P8 类似，少见 |

**DV 失真的特殊性：解码与出画全部「正常」，只是颜色错——不会报错、不会无首帧**，
因此现有降级链（`_handlePlayStall` 只认首帧超时/显式 error，`lib/services/diag/degrade_policy.dart`）
永远不会捕获它，也不会自愈。这是本设计引入「预探测」的根本原因。

### 1.2 三内核现状（2026-10-09 实证）

| 内核 | DV 能力 | 现状 |
|---|---|---|
| **Exo** | **三内核最强（间接获得）** | media3 已是 FongMi fork（`release-1.11.0-fongmi`，官方 1.11.0 + 82 增量提交，见 `third_party/video_player_android/android/build.gradle.kts:59-75`）；其 `media3-decoder-ffmpeg` AAR 内 libplacebo 已静态链接，`FfmpegLibrary.getDolbyVisionOutputMode` 按 P4/5/7/8/9/10 分类、native 层注入 DOVI side-data 并用 libplacebo 做 RPU tone-mapping（fork 源码仓 `<media-fork>`，`jni/ffvideo_placebo.cc:74-90`；NLQ 明确不支持）。装 plugin_ffmpeg + 软解 = P5/P8 正确。硬解路径赌设备 MediaCodec 自带 DV 解码器 |
| **MPV** | 二进制有能力，配置链走不到 | libmpv so（`plugin_mpv/app/src/main/jniLibs/arm64-v8a/libmpv.so`）内 `vo_gpu_next`/`libplacebo`/`dovi` 字符串俱全；但 media_kit fork 固定 `vo=gpu`，真机默认 `hwRender=false` 纯软解 → P8 靠 vo_gpu 默认 tone-map 压 SDR 可看，**P5 紫/绿失真**。全程无任何 tone-mapping/target-colorspace 属性设置 |
| **IJK** | 基本无 | gsyvideoplayer-ex_so 13.2.1 的 ffmpeg 为 n4.3，hevc 解码器不消费 DV RPU、无 PQ→SDR tone-mapping |

### 1.3 应用层现状（全部为零）

- 全仓 `dolby/toneMap/colorInfo/hdrStaticInfo/dvh1` 搜索：lib/、android/ 源码零命中（仅插件卡片文案与 docs 提及 media3 1.9.1 的 DV fallback 修复）。
- `probeStream`（`lib/services/play_resolver.dart`）只判「是不是 HLS」（Content-Type/后缀/首字节签名），**不解析 m3u8 `CODECS="dvh1..."` 属性**；`NetworkSource.hlsHint` 仅容器提示。
- 内核选择/降级（`kernel_factory.dart`、`kernel_switcher.dart`、`degrade_policy.dart`）与编解码零关联。

## 2. 参照系：FongMi TV（<FongMi-TV>）怎么做的

它的 DV 能力来自**私有 media3/mpv/ffmpeg fork（`app/libs/lib-*.aar`，仓库无源码）+ 应用层四件事**：

1. **DV 输出策略三态开关**（Auto/On/Off，`setting/DecodeSetting.java:33-40`）：同时下发 Exo 的 `setDolbyVisionOutputPolicy()`（`player/exo/ExoUtil.java:134`）与 mpv 的 `MpvAndroidOptions.setDolbyVisionOutputPolicy()`（`player/mpv/MpvUtil.java:87`）——决定 DV 直出显示器还是回退 HDR10/SDR。
2. **扩展渲染器全开 + 解码器自动降级**：`EXTENSION_RENDERER_MODE_ON` + `setEnableDecoderFallback(true)` 恒开（`ExoUtil.java:132-133`）+ fork 专属 `DecodeTrackSelector` 硬/软路由 + 解码失败 HARD↔SOFT 重试一次（`player/PlayerManager.java:473-483`）；FFmpeg 侧含 **`FfmpegDolbyVisionP7Converter`**（P7 拆层，proguard-rules-media.pro:71-73 可见）。
3. **mpv 私有选项**：`android-dolby-vision-output`（RPU 直通）+ `demuxer-dovi-profile7`（P7 demux 拆层）——随其私有 so，上游 mpv 无此选项。
4. **Surface 直通**：默认 SurfaceView，DV 直通下禁全部 GL 视频特效（直通不做合成）。

另：HDR10/HLG 它也完全交给系统 MediaCodec+显示管线，app 层不构造 ColorInfo、不做 tone-mapping；音频默认 passthrough。ijkplayer 已于 2025-02 删除。

**结论：FongMi 的「输出策略开关」「P7 转换器」「mpv 私有选项」全部依赖其私有 aar/so，DsPlayer 无等价物可搬；可搬的是思路（扩展渲染器兜底 + 自动降级 + 直通渲染纪律）。DsPlayer 的翻盘点是自己的 fork 已带 libplacebo RPU tone-mapping + libmpv 已带 gpu-next——缺的只是接线与探测。**

## 3. 设计原则

1. **探测驱动、按需启用**：只有探测到 DV 源时才改变播放行为；非 DV 源走现有路径，逐字节不变。
2. **用户显式 > 自动**：`Pref.exoDecoderMode` 显式 sw/hw 时尊重用户，DV 覆写仅在 auto 模式生效。
3. **每项独立交付、独立回退**：分三批，批次内每项可单独提交/单独 revert；含行为放开的项（D4）必须过真机回归矩阵后才合入。
4. **设备能力探测一次、缓存**：`MediaCodecList` 查 `video/dolby-vision` 解码器是廉价同步调用，进程内缓存。

## 4. 待办清单

### 批次一（D2/D3 纯增量与窄条件分支，D1 拆两路线，先行）

#### D1 · MPV 内核接入 vo_gpu-next（P5 正确路径）

- **改动点**：`lib/plugin/mpv_kernel/mpv_kernel.dart:728-738` `_initPlayer()` 的 `VideoControllerConfiguration`。新增 `Pref.mpvVo`（`auto`/`gpu`/`gpu-next`，默认 `auto`）：`auto` = 现状（真机不设 vo → media_kit 默认 `gpu`）；**探测到 DV 源**（D2）且非模拟器时，会话级覆写为 `gpu-next`。模拟器分支 `mediacodec_embed` 一律不动。
- **依据**：libmpv so 已带 gpu-next + libplacebo（so 内字符串实证）；`VideoControllerConfiguration.vo` 确被 Android 路径消费（media_kit fork `android_video_controller/real.dart:44`）。gpu-next 下 mpv/libplacebo 自动完成 DV RPU → SDR 的 tone-mapping（P5 正确、P8 更准），软解路径（`hwRender=false` 默认）即完整闭环，so 不用动。
- **⚠️ 实施前必须解决（2026-10-09 校审实证）**：media_kit fork 的 surface 尺寸同步块（`real.dart:157` `if (vo == 'gpu')`：`SetSurfaceTextureSize` + `android-surface-size` + 重挂 wid/vo）**只对 vo=='gpu' 生效**。传 `gpu-next` 会走 custom vo 路径在 load 时挂 wid（`:106-109`），但 Surface 停留 1x1（SurfaceTexture 未 setDefaultBufferSize，media_kit issue #339 同因）→ 渲染花屏/纯色。**不是纯配置改动**，两条路线：
  - **路线 A（fork 一行补丁）**：`real.dart:157` 条件放开为 `vo == 'gpu' || vo == 'gpu-next'`，同时把 DsPlayer 侧 `androidAttachSurfaceAfterVideoParameters` 从显式 `false` 改为 `null`（让 media_kit 按 vo 类型自决挂载时机——`real.dart:41` 的 getter 就是这么设计的）。成本：fork 是 `bggRGjQaUbCoE/media-kit` 钉 commit 的 pub git 依赖（pubspec 7 处 `ref: 08b7b941`），改 fork = 推新 commit + 7 处重钉 + 本地 git 镜像重建（AGENTS pub git 依赖铁律配方）。
  - **路线 B（D1-alt，零 fork 改动）**：不做 MPV 的 gpu-next，改为 **DV 源内核引导**——探测到 DV 源且设备无 DV 能力且当前内核是 MPV 时，复用现有降级链框架（`degrade_policy.dart` 已有 mpv→exo 方向）引导切 Exo（配合 D3 的 Exo 自动软解 = 正确路径）。代价：MPV 用户播 DV 源会被切走，违背「内核尊重用户选择」的边际；但零依赖变更。
  - 拍板建议：先 B 后 A——B 随 D3 一步到位（DV 源至少有一条正确路径），A 作为 MPV 原生 DV 能力的后续升级独立立项。
- **附加核实点**：gpu-next 在 `gpu-context=android`（EGL/ANativeWindow）下的可用性需真机实证（mpv 的 android EGL context 理论同时服务 gpu/gpu-next，但本仓 libmpv 构建未验证过 gpu-next 路径）；`hwdec=mediacodec` 直渲与 gpu-next 互斥（直渲不经 GL），DV 会话若 `hwRender=true` 则 gpu-next 无意义——DV 覆写仅在软解路径生效。
- **风险与回退**：gpu-next 对 GL 上下文要求更高，老 GPU 可能初始化黑屏——Pref 出口可手动切回；默认 `auto` 下非 DV 源零变化；DV 源若 gpu-next 黑屏会触发现有降级链（首帧超时→内核切换），可自愈，不产生静默失败。
- **验证**：真机矩阵（小米 K60U、当贝 MAX1、荣耀）×{hwRender=false, true} ×{DV P5 测试源, DV P8 源, 普通 SDR 源（回归）}；SDR 源在 auto 模式下逐帧对照改前（应零差异）。

#### D2 · DV 源探测与标记（纯增量）

- **改动点**：
  1. DV 解析纯函数（输入 m3u8 文本→枚举）：master playlist `#EXT-X-STREAM-INF:...,CODECS="..."` 的视频 codec 首段匹配 `dvh1.`（P5）/`dvh0|dva1|dva2.`（P8 系）/`dvhe.`（P4/P7）。独立单测（真值表：P5/P8/纯 HDR10/SDR/无 CODECS/畸形行）。
  2. **探测挂点必须前移到起播链统一层**（校审修正）：`probeStream` 现有 3 个调用点（`live_page.dart` 两处电视选址 + `exo_kernel.dart:365` Exo 内核格式自查）——**MPV/IJK 起播根本不经过 probeStream**，D1/D3 拿不到产物。探测应在 detail_controller 起播链（或 play_resolver 出口）对 HLS 形态统一做一次，产物进 `DataSource`；Exo 现有的自查 probe 可复用同一结果（对 Exo 零新增请求，MPV 新增一次 HEAD/GET 首跳，电视路径已有 5s 总闸不受影响）。
  3. `DataSource`（`lib/plugin/player_kernel/models/data_source.dart`）加可选字段（对齐 `hlsHint` 的透传形态），三内核构造点透传；`StreamProbe` record 加字段是编译期全调用点可见（3 处），编译器兜底不漏改。
  4. PlayDiag 事件 `source.dovi=p5/p8/unknown` 进会话流（诊断自然带出）。
- **读体细节**：现有 `_firstChunkIsHls` 只读 `resp.first` 一个 chunk，master playlist 行数多时 `#EXT-X-STREAM-INF` 可能落在第二 chunk——DV 解析需按 Content-Length 上限或固定字节窗（如 16KB）多读，电视无界流必须有读上限。
- **局限（一期接受）**：①media playlist（单层 m3u8，很多源直接给）无 CODECS 属性 → 探测不到，靠 D3 的运行期校验兜底观察；②直链 mp4 的 dovi box 解析成本高，一期不做（URL/文件名含 `dovi/dolby` 的弱启发可选，不参与行为分支只进诊断）。
- **风险**：纯增量。非 HLS 源不触发新请求；HLS 源新增一次与现有 probe 合并的请求。

#### D3 · 设备 DV 能力探测 + DV 源自动策略（批次一核心行为项）

- **改动点**：
  1. 设备能力：`lib/services/kernel_plugin.dart` 通道加 `hasDolbyVisionDecoder`（MainActivity 侧 `MediaCodecList(REGULAR_CODECS)` 遍历 decoder 的 `supportedTypes` 含 `video/dolby-vision`；进程内缓存）。不动 video_player fork——app 自有通道已有 `isPackageInstalled`/`loadFfmpegDecoder` 等先例（kernel_plugin.dart:68/124）。
  2. **Exo**：起播前若「DV 源 && `Pref.exoDecoderMode == auto` && 设备无 DV 解码器 **&& ffmpeg 插件在场**」→ 经**现有** `setMode` 通道（`exo_kernel.dart:116-123` `_pushDecoderMode`）下发 `sw_first`（FFmpeg 软解 + libplacebo tone-map）。**ffmpeg 插件在场是必要条件**（校审修正）：无插件时 `FfmpegLibrary.isAvailable()=false`、ffmpeg 渲染器不挂载，`sw_first` 只会重排 MediaCodec 系统软解（对 DV 无收益、徒增行为变化）——插件在场判定用现有 `loadFfmpegDecoder` 通道/探针。设备有 DV 解码器 → 维持现状硬解直出（DV 设备的正确路径）。用户显式 sw/hw 不覆写。
  3. **无脏状态（校审确认）**：`_pushDecoderMode` 每次 `setDataSource` 都按当前 Pref 重发——DV 会话的 `sw_first` 覆写随下一个普通源自动回落 `auto`，进程级 native static 不会脏留。
  4. **MPV**：按 D1 路线定——路线 B 即本项的内核引导（复用 `degrade_policy` 框架加「DV 源且无设备能力」决策分支）；路线 A 落地后改为 gpu-next 会话覆写。`hwRender=true` 且设备无 DV 硬解时 mpv `hwdec=auto-safe` 的 DV 行为未实证——列为实验项，一期不改（auto-safe 失败会自回软解，不会静默，可接受）。
  5. 运行期校验（诊断，不做行为分支）：Exo 现有 `onVideoDecoderInitialized` 通道已在报 decoder 名（`decoder.actual` 事件）——decoder 名含 `dolby` 即实证 DV 硬解在用，与预探测对照进 PlayDiag。
- **风险**：行为分支只在「DV 源 + auto + 无 DV 能力设备 + 插件在场（Exo 路径）」条件同时成立时触发，正常源/DV 设备路径零变化。误探测的代价 = 多走软解（更慢但颜色对），可接受方向。

### 批次二（行为放开，真机回归矩阵通过后才合）

#### D4 · Exo decoderFallback 恒开（对齐 FongMi）

- **现状**：`setEnableDecoderFallback` 仅 DEBUG/华为/荣耀/鸿蒙/MagicOS 开（`VideoPlayerPlugin.java:119-144`，D4 鸿蒙门控，真值表 `shouldEnableDecoderFallback(debuggable, manufacturer, display)` 有单测锚点 ExoCompatTest）。
- **改动**：真值表改为恒 true（保留函数与单测结构，一行），同步更新 ExoCompatTest。
- **依据**：官方语义是「**主解码器初始化失败时**才回退到列表后续解码器（含软解）」，健康播放路径零成本（本 fork 代码注释自证）；FongMi 恒开。收益：全设备的 codec 级兜底生效（含 media3 1.11 DV 回退 AVC/HEVC 失败的修复面扩大）。
- **风险**：小米/当贝当前恒 false，放开即行为变化；个别设备 fallback 触发次生问题的可能无法静态排除。**必须**过真机回归矩阵（小米 K60U / 当贝 MAX1 / 雷神模拟器）各播放若干集无异常才合入；真值表函数一行可秒回退。

### 批次三（质量参数与呈现，可选/实验）

#### D5 · MPV tone-mapping 质量参数（实验项，默认不改）

- `hdr-compute-peak`：media_kit fork 默认 `no`（省性能）；gpu-next 下置 `yes` 可提升 tone-map 峰值精度，性能代价真机实测后再定。
- tone-mapping 算法保持 `auto` 不动（gpu-next 默认 spline 系，改算法无用户价值证据）。

#### D6 · DV 呈现（可选）

- 播放诊断/详情页对 DV 源显示「杜比视界 P5/P8」标记（数据源 = D2 产物，UI 形态另行小稿）。低优先级，无播放正确性收益。

## 5. 明确不做（含理由，防后续误立项）

| 项 | 理由 |
|---|---|
| **IJK 内核 DV/tone-mapping** | ffmpeg n4.3 无 RPU 消费与 PQ tone-mapping 能力，升级 so 成本高；IJK 定位是兼容兜底内核，DV 源走 Exo/MPV（D3 自动策略已保证） |
| **HDR 直通输出协商**（FongMi DolbyVisionOutputPolicy 等价物） | 依赖其私有 aar 无源可搬；tone-map 到 SDR 是安全默认；直通受 Flutter SurfaceProducer/TextureView 合成链约束，且 DV-capable 设备硬解路径已直出（D3 保留），无需再开 |
| **DV P7（蓝光双层 BL+EL+NLQ）** | 本仓 fork 的 ffmpeg extension 明确不支持 NLQ（ffvideo_placebo.cc 日志实证）；FongMi 的 P7Converter 在其私有 aar；P7 源在全内核都将只出 BL（P8 类画质），接受 |
| **音频专项（EAC3/TrueHD/DTS）** | 三内核已基本覆盖：Exo 靠 ffmpeg 插件（AC3/DTS/TrueHD 软解兜底，插件卡片文案在案）、MPV 内置 ffmpeg 全解、IJK 的 ffmpeg 4.3 自带这三类 decoder；平台侧 DV-capable 盒子普遍自带 EAC3 硬解 |
| **Windows 桌面专项** | 桌面冻结条款（只修崩不新增）；D1 的 vo 参数桌面同生效，gpu-next 若真机验证通过可顺带在桌面抽查，不单独立项 |

## 6. 回归保障与验收

1. **非 DV 源零回归断言**：批次一全部改动在「无 DV 探测命中」时走原路径；验证 = 普通 SDR/HDR10 源在改动前后同源同设备对照（画面/性能无差异）+ 全量测试绿（`dev.ps1 verify` 为主，提交前一次 analyze+全量）。
2. **DV 源验收矩阵**：P5 源 ×{Exo+ffmpeg 插件, MPV} ×{小米 K60U, 当贝 MAX1}——改前紫/绿失真 → 改后颜色正确；P8 源改前可看 → 改后更准；DV-capable 设备（若有）硬解直出不回退。
3. **降级自愈验证**：人为把 `Pref.mpvVo` 指向 gpu-next + 老设备（当贝 MAX1）播放——若 gpu-next 黑屏，验证首帧超时降级链正常接管（不出静默黑屏）。
4. **插件矩阵**：Exo 路径验证必须含「装 plugin_ffmpeg」形态；未装插件时 DV 源行为=现状（赌设备解码器），不新增承诺。
5. 每批交付物：analyze 零问题 + `dev.ps1 verify` + 真机截图/录屏证据。

## 7. 开放问题（实施前拍板）

1. **D1 路线拍板（新增，2026-10-09 校审）**：路线 A（media_kit fork 一行补丁 + 7 处重钉，MPV 原生 gpu-next DV 能力）vs 路线 B（DV 源内核引导切 Exo，零依赖变更）。建议先 B 后 A：B 随 D3 一步到位保证 DV 源至少一条正确路径，A 独立立项做 MPV 原生能力。
2. **gpu-next 是否转正为 MPV 默认**：D1 路线 A 验证通过后，默认值保持 `auto`(=gpu) 还是直接全局 gpu-next？建议先「DV 源会话级启用」观察一段时间，再拍板全局切换（涉及所有 MPV 播放的渲染路径）。
3. **D4 恒开的合入时机**：与批次一同发还是独立发版观察？建议独立（行为放开类改动单独可归因）。
4. **DV 探测命中后的 UI 提示口径**（D6）：toast 一次「杜比视界源，已启用软解还原」还是静默只进诊断？倾向静默 + 诊断可见，避免打扰。若 D1 走路线 B（切内核），切换本身对用户可感知，可借现有内核切换 toast 顺带说明。

## 8. 实施顺序建议

D2（探测，纯增量，挂点前移起播链）→ D3（Exo 自动软解策略 + MPV 路线 B 内核引导，依赖 D2）→ 真机矩阵回归 → D4（恒开，独立批次过回归）→ D1 路线 A（media_kit fork 补丁，独立立项）→ D5/D6 视余力。

批次一预计改动面：`play_resolver.dart`（探测+挂点前移）、`data_source.dart` + 三内核透传（字段）、`kernel_plugin.dart` + MainActivity（能力通道）、`exo_kernel.dart`（setMode 条件下发）、`degrade_policy.dart`/`detail_controller.dart`（DV 内核引导分支）、新 Pref 键 + 设置页出口、探测纯函数单测。fork（video_player_android）批次一不动，批次二 D4 动一行；media_kit fork 仅 D1 路线 A 涉及（独立立项）。
