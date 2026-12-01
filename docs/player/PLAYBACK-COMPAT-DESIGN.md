# 播放兼容性补齐设计（probe 自查 / 协议预判选核 / 探测增强）

> 状态：已实施 ｜ 最后更新：2026-10-07 ｜ 关联代码：lib/services/play_resolver.dart、lib/plugin/player_kernel/exo_kernel.dart、lib/pages/live/live_page.dart

## 一、背景与现状

三内核（Exo / MPV / IJK）对媒体格式的识别机制存在架构差：

| 维度 | MPV / IJK（ffmpeg 系） | Exo（Media3） |
|---|---|---|
| 真实媒体容器（TS/FLV/MP4/MKV） | libavformat 统一 probe，按字节签名自动选 demuxer | ProgressiveMediaSource + DefaultExtractorsFactory 逐个 sniff——**同为内容嗅探，能力对齐** |
| 播放列表型流（HLS/DASH/SS） | HLS 也是 demuxer，同层参与 probe 自动切 | 独立 MediaSource 类型，**构建时必须定死**，无运行时切换机制 |
| 猜错代价 | 微秒级同层切换 | 整个 MediaSource 重建（秒级，黑一帧） |

壳子侧现有兜底链：`_formatHintOf` 后缀提示 → `probeStream`（Content-Type 探测，电视选址消费 `NetworkSource.hlsHint`）→ Exo 格式对立重试（stall.retry / Source error 换对立格式）。douyu 中转 FLV 场景（HEAD=404、GET=301→FLV）已全链闭环（2026-10-07 实锤）。

## 二、剩余缺口与决策

| 缺口 | 决策 | 理由 |
|---|---|---|
| 电视 `rtmp/rtsp/rtp/udp` 等非 http 频道 Exo 必失败，MPV/IJK 原生支持 | **做：协议预判选核**（§三） | ffmpeg 系专属协议，预判省掉「失败一轮」 |
| 点播中转无后缀直链（实为 HLS）走渐进首猜失败 → stall.retry 多等 4s | **做：Exo 内核格式自查**（§四） | `hlsHint` 通道已铺好，内核层收口覆盖全部点播路径 |
| probe 只看首跳 Content-Type：302 后才是 m3u8、Content-Type 乱标判不出 | **做：probe 增强**（§五） | 一次请求内可判，纯函数零风险 |
| ASS/SSA 特效字幕、外挂字幕加载 | 不做 | libass 为 MPV 独占能力，Exo/IJK 无对应技术面 |
| 多音轨切换 | 不做 | video_player 插件不暴露音轨 API，插件硬边界 |
| Widevine DRM / 自签证书 https | 不做 | 版权限制 / 低收益 |

## 三、电视协议预判选核

### 3.1 现状

`LiveController` 选址对非 http URL（`rtp://` 等）原样交给当前内核：Exo 无对应 MediaSource 直接失败，用户须手动切 MPV/IJK。电视页**没有**点播的首帧 watchdog 降级链，失败即终态。

### 3.2 方案

`play()` 在 `resolving` 置位**之前**做协议预判（复用 switchKernel 自身的 resolving 守卫）：

```
play(channel):
  …选中态/记忆落盘…
  target = _supportedKernelFor(channel.currentUrl)   // null = 当前内核可播
  if (target != null && target != Pref.playerKernel):
    await switchKernel(target, persistPref: false)   // 静默切换：不改用户默认内核
    return                                           // switchKernel.resume 已按新内核重播本频道
  …原选址/播放流程…
```

- **协议支持矩阵**：`http/https` 全内核；`rtmp/rtmps/rtsp/rtp/srt/udp` 等 ffmpeg 系 scheme 仅 MPV/IJK（media3 RTSP 模块未暴露于 video_player，按不支持计）。其余未知 scheme 不预判，维持现状交给内核。
- **已装探测**：MPV 优先（`mpvLoadCheck`），未装回落 IJK（`ijkLoadCheck`）；两者皆缺 → 不切换，toast「该频道协议需要 MPV/IJK 内核插件」后走原流程失败提示。
- **持久化纪律**：必须 `persistPref: false`（2026-09-23 实锤——降级写 Pref 会静默改写用户默认内核）。协议预判与降级同类，均属会话级行为。
- switchKernel 既有 `resume` 回调内含嗅探判定 + probe hint 透传（2026-10-07 批次），非 http 直链跳过嗅探/探测直接 setDataSource，与预判路径自然衔接。

### 3.3 边界

- 备线同为非 http：switchKernel.resume 只播 currentUrl，不做备线轮换（rtmp 频道备线轮换无探测手段，语义可接受）；切台离开该频道不回切内核（用户可手动切回，会话级不折腾）。

## 四、Exo 内核格式自查（点播探测推广）

### 4.1 现状

`probeStream` 产物 `hlsHint` 仅电视选址消费；点播中转直链（无后缀、实为 HLS）仍走渐进首猜 → 4s stall.retry 对立重试，能播但多等一轮。

### 4.2 方案

Exo 内核 `setDataSource` 的 hint 决策链改为三级：

```
外部显式提示（dataSource.hlsHint，电视已传）
  ↓ null（未提供）且 URL 无显式后缀且为 http(s)
内核自查：probeStream(url).isHls（PlayDiag 留痕 container.probe）
  ↓ 仍 null（判不出/探测失败）
_formatHintOf 既有推断（电视无后缀强判 HLS 的历史兜底保留）
```

- 后缀命中（.m3u8/.mpd/.ss/.ts/.flv/.mp4）**不 probe**（明示无歧义）。
- 点播收益：中转无后缀 HLS 首猜即中，省 4s 重试轮；判不出时行为与现状完全一致（零回归面）。
- 电视已传提示的不再重复探测；电视探测判不出（null）时内核自查一次（幂等 GET，代价可忽略）。
- 分层说明：内核层 import `probeStream`（services 层）——单体 app 无洁癖约束，避免在内核层重写探测。

## 五、probeStream 增强

### 5.1 判定优先级（一次请求内收全）

```
1. GET 首字节 #EXTM3U 前缀          → isHls = true   （Content-Type 乱标兜底）
2. 3xx Location 后缀 / URL 自身后缀  → .m3u8=true；.flv/.ts/.mp4/.mpd/.ss=false（douyu 302→.flv 实锤形态）
3. Content-Type 含 mpegurl          → isHls = true
4. 其余                              → null（交内核推断 + 对立重试兜底）
```

- 首字节读取：HTTP 响应首个 chunk（HLS playlist 文本与 FLV 头均在首 chunk），判后立即 `close(force: true)`，电视无界流安全。
- 可用性判定不变：首跳状态 < 400 即活（3xx 有 Location 即上游活着）。

## 六、验收清单（2026-10-07 小米 K60 Ultra 真机）

- [x] douyu FLV 中转：点播推送首帧 ≤ 原耗时（probe 自查不劣化）；电视切台不回归
- [x] 中转无后缀直链：Exo 日志 `container.probe isHls=false`（302 Location .flv 后缀判定命中）、首猜即中无 stall.retry 轮
- [x] 非 http 频道（rtmp 测试流）：Exo 默认内核下切台自动切 MPV 起播（loadfile rtmp）、`Pref.playerKernel` 保持 exo 不变
- [x] MPV/IJK 均未装：toast 引导（逻辑路径，未真机复现——小米装有 MPV）
- [x] 普通带后缀直链（.m3u8/.mp4）：行为零变化（hasExplicitSuffix 短路不 probe）
- [x] 全量测试绿（24 play_resolver + verify 99 受影响面）+ analyze 零问题

### 实施修正记录

- `LiveService.parseTxt` 的 URL 白名单旧值只放行 `http`/`rtp` 前缀，rtmp 行被整行丢弃（真机实锤：RTMP 频道不进列表）——白名单收敛到 `LiveService.ffmpegSchemePrefixes` 单一事实源，txt 解析与选核预判同源
- `probeStream` HEAD 200 但头/后缀判不出时落 GET 复核做首字节终裁（乱标无后缀恰是最需要内容判定的形态，不为省一次请求放弃终裁）
- **IJK 插件 1.0.2 配套（2026-10-07 用户实锤「IJK 播不起 rtmp」）**：ijkplayer 的 ffmpeg 编译协议白名单默认不含 rtmp 系（`Protocol 'rtmp' not on whitelist` 黑屏），且 **Java 层 `setDataSource(url, headers)` 对 rtmp URL 内部强写默认白名单**（format-opts 字典顺序实锤：它恒为最后写入项）——修复 = 桥 `applyOptions` 透传 FORMAT 类 setOption + `protocol_whitelist` 在 setDataSource 之后覆盖注入（`plugin_ijk` 1.0.2，市场已同步）
- **手动切核的协议拦截**：Exo 缺省下切台由 play() 预判静默切核；但用户手动在内核面板选 Exo 播 rtmp 频道仍会真实失败（Exo 无 ffmpeg 协议面）——`LiveController.switchKernel` 对 Exo 目标 + ffmpeg 系协议频道拦截 toast

### Exo RTSP 能力补齐（2026-10-07 追加，零 fork 改动）

探查发现 fork 的 video_player_android **native 层早已全链就绪**：`media3-exoplayer-rtsp`
依赖在、`VideoPlayerPlugin.videoAssetWithOptions` 对 `rtsp:` scheme 分流
`VideoAsset.fromRtspUrl` → `RtspVideoAsset`（`RtspMediaSource.Factory`）——URI 原样
传 native 自分流，Dart 层零校验。所谓「没暴露」只是壳子自己的行为挡住了：

- `LiveController.switchKernel` 的 Exo 拦截清单收敛为 **rtmp 系**（`rtmp?s://`），
  rtsp 放行（Exo 可播，media3 官方 `RtspMediaSource`）
- 电视预判选核**保持 rtsp 走 MPV/IJK**（media3 RTSP 对监控类服务器/组播的
  兼容性弱于 ffmpeg，兼容性优先）；Exo 的 rtsp 能力在点播直链与手动路径生效
- 真机验证（mediaMTX 同一路流自动 RTSP 分发 8554）：点播推送
  `rtsp://…/demo1` Exo 出图 ✓；电视 rtsp 频道预判切 MPV 出图 ✓

### Exo RTMP 能力补齐（2026-10-07 二批，LibRtmp 本体集成）

用户拍板补齐。选库踩坑：**ant-media/LibRtmp-Client-for-Android 的 README 看
起来对口，实际是推流向 fork**（自带 flvmuxer 推流器）；但其 `RtmpClient`
保留 butterb 原版完整拉流能力（`open(url, isPublishMode=false)` + `read`），
且它正是**老 ExoPlayer 官方 `extensions/rtmp` 的依赖**（`io.antmedia:rtmp-client`，
maven central 预编译 aar 含 librtmp so，免本地 NDK）——按官方同源集成：

- fork `video_player_android`：gradle 加 `io.antmedia:rtmp-client:3.2.0` +
  `RtmpDataSource`（media3 `BaseDataSource` 适配，open=read 拉流流式喂
  extractors）+ `RtmpVideoAsset`（`DefaultMediaSourceFactory` 包
  RtmpDataSource.Factory，FLV 由 extractors 内容嗅探）+
  `videoAssetWithOptions` 对 `rtmp:/rtmps:` scheme 分流
- 本体 `proguard-rules.pro`：keep `io.antmedia.rtmp_client.**`（JNI 注册防 R8 改名）
- 行为矩阵不变：电视预判选核**保持 rtmp 走 MPV/IJK**（LibRtmp 对不规范
  服务器的兼容性弱于 ffmpeg）；Exo 的 rtmp 能力在点播直链与手动切核生效
- 手动切 Exo 拦截**解除**（有 LibRtmp 兜底，Exo 可试，失败自然报错换核）
- 回归面论证：DataSource 层仅 `rtmp(s):` scheme 分流，http/https/HLS/DASH
  的 DataSource/MediaSource 选择零接触
- 真机验证：点播推送 `rtmp://…/demo1` Exo（LibRtmp）出图 ✓；douyu http
  推送回归 ✓；offline 钉死恢复后离线构建复验 ✓
