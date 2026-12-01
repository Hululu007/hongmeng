# Exo 内嵌字幕轨透出（video_player fork D5 补丁）设计

> 状态：已实施（真机 K60U 验收过；样式面板 9 项实时调节走共享 Overlay 链未单独逐项复测） ｜ 最后更新：2026-10-10 ｜ 关联版本：v0.9.4 ｜ 关联代码：third_party/video_player_android/（fork）· lib/plugin/player_kernel/exo_embedded_subs.dart · lib/plugin/player_kernel/exo_kernel.dart · lib/services/subtitle/external_sub_controller.dart

## §一 背景与目标

SUBTITLE-DESIGN.md §十限制 2：「Exo/IJK 内嵌轨不可见——video_player 插件层无字幕通道」。
本设计解除 **Exo 侧**限制：把 ExoPlayer 的字幕轨（HLS `EXT-X-MEDIA` SUBTITLES
rendition 的 WebVTT、容器内封 srt/ass 文本轨）**以纯文本形式**透出到 Dart，喂给现有
`SubtitleOverlay` 自绘层渲染。

**能力口径与 MPV 对齐**：文本形式、无 ASS 特效（sub-ass 同款取舍）、样式走壳统一
字幕样式系统（§六 9 项）——三内核视觉一致。IJK 不在本设计范围（ijkplayer 无该能力，
FongMi 同样不支持）。

fork 基线 2.12.1（官方 flutter/packages），已有 D4（鸿蒙软解回退）/E1（解码顺序）
两次原生补丁先例；本设计为 **D5 补丁**。

## §二 架构（四段式，旁路通道零改官方 Dart 层）

```
ExoPlayer(media3)
  │ onCues / onTracksChanged / TrackSelectionParameters     ← D5a fork 原生补丁
  ▼
MethodChannel 'ds_player/exoSubs'（双向旁路）               ← D5b
  │ 原生→Dart: onCues(texts) / onTextTracks([...])
  │ Dart→原生: selectTextTrack(id|-1)
  ▼
ExoSubsChannel → ExoKernel（embeddedSubtitles 映射 + cue 直写）← D5c
  ▼
ExternalSubController（embedded live cue 模式）→ SubtitleOverlay（零改动）← D5d
```

**关键决策**：
1. **旁路通道，不改官方 video_player Dart 层**——官方包（2.14.0 hosted）对
   `ds_player/exoSubs` 一无所知；fork 原生侧在 VideoPlayerPlugin 注册通道，壳内
   Dart 直连 setMethodCallHandler。与 kernel_plugin/qjs 等既有自建通道同模式，
   保留官方包升级能力。
2. **原生单槽自动注册，零 playerId 握手**——TextureVideoPlayer 构造时把自身设为
   「当前字幕源」（静态字段），dispose 时若是源则清空。ExoKernel 单 vc 生命周期下
   同时存活的 Exo 播放器实例恒为 1（切集销毁旧的、PiP 复用同 vc），单槽即正确；
   D5 补丁在 TextureVideoPlayer（texture 模式唯一实现）挂载，platformview/rtsp
   等其它实现 no-op。
3. **cue 只取文本**——onCues 的 Cue 样式/位移动作丢弃，join 成文本上抛；空列表
   = 清屏信号。与 media_kit `sub-text` 属性口径一致。

## §三 D5a：fork 原生补丁（third_party/video_player_android）

| 文件 | 改动 |
|---|---|
| `texture/TextureVideoPlayer.java` | ① 构造/ dispose 维护静态单槽 `currentSubsSource`；② `exoPlayer.addListener`：`onCues(CueGroup)` → 文本比对节流（与上次相同不发）→ `channel.invokeMethod("onCues", {texts})`；`onTracksChanged` → 过滤 `C.TRACK_TYPE_TEXT` → `invokeMethod("onTextTracks", [{id,language,label,selected}])` |
| `VideoPlayerPlugin.java` | 注册 `MethodChannel('ds_player/exoSubs')`；`selectTextTrack(id)` → 转发单槽实例：`TrackSelectionParameters.setOverrideForType(TrackGroupOverride)`（id>-1）/ `clearOverridesOfType(TRACK_TYPE_TEXT)`（id=-1，同时 `setTrackTypeDisabled(TEXT, true)` 防自动选轨） |

细节：
- **API 版本**：media3 新签名 `onCues(CueGroup)`（旧 `onCues(List<Cue>)` 已废弃），
  以 fork 实锁 media3 版本为准；
- **自动选轨策略**：起播默认**禁选**文本轨（`setTrackTypeDisabled(TEXT,true)`），
  用户在面板选择才启用——与 MPV 的「外挂激活时内嵌静音」互斥语义一致，防起播
  双字幕；
- **节流**：cue 文本不变不上抛（`texts.join('\n')` 缓存比对）；轨道列表仅在
  tracks 变化时发；
- **CueGroup.cues 为空** → 发空数组（Dart 侧清屏）。

## §四 D5b/c：Dart 通道与 ExoKernel 消费

新文件 `lib/plugin/player_kernel/exo_embedded_subs.dart`（约 80 行）：
```dart
abstract final class ExoSubsChannel {
  static const _ch = MethodChannel('ds_player/exoSubs');
  static void init({required void Function(List<String>) onCues,
                    required void Function(List<ExoTextTrack>) onTracks});
  static Future<void> select(int id);   // -1 = 关
}
/// {id, language, label, selected} 简单模型
```

ExoKernel 接线（消费现成基类接口，UI 零改）：
- `embeddedSubtitles` getter：通道上报轨道表 → `List<SubEntry>`（origin=embedded，
  name=label/language 兜底「轨道 N」，selected 映射）——字幕面板内嵌区**自动出现**
  （P0 面板遍历 embedded，空表不渲染的反面）；
- `selectEmbeddedSubtitle(entry)` override → `ExoSubsChannel.select(int.parse(entry.id))`；
- cue 流 → `ExternalSubController` 新增 **embedded live cue 模式**：
  - `activateEmbedded(SubEntry)` / 随 cue 回调直写 `currentCue`（复用现有 Rx，
    SubtitleOverlay **零改动**仍读 currentCue）；
  - 互斥（selectSubtitle 分流已预留，2220 行 `origin == embedded` 路径）：
    选内嵌 → `loadExternalSubtitle(null)`（已做）；反向补一条——外挂激活时
    ExoKernel 顺发 `select(-1)`；
- `setDataSource` / dispose：`select(-1)` + 轨道表清空（换集清理链 §4.5 同步）。

## §五 分期

| 期 | 内容 | 验证 |
|---|---|---|
| T1 | fork D5a 原生补丁 | 独立冒烟：logcat 打印 onCues/onTextTracks（不依赖 Dart） |
| T2 | ExoSubsChannel + ExoKernel 接线 | 起播带字幕轨的流 → logcat 见轨道表；面板选轨出字 |
| T3 | 互斥/清理/样式 | 内嵌↔外挂互切、换集清理、样式 9 项对内嵌 cue 生效 |
| T4 | 验收 | §六 清单 |

## §六 验收清单

- [ ] 测试流 A：HLS master 带 `EXT-X-MEDIA:TYPE=SUBTITLES`（mediaMTX/自建 m3u8+WebVTT）
- [ ] 测试流 B：本地 mkv 内封 srt 文本轨（file:// 经 FILE-PROXY 链）
- [ ] 轨道面板出现「内嵌」区（Exo）；选择/关闭/切轨正确；起播无双字幕
- [ ] 内嵌 cue 与外挂字幕互斥切换；换集自动清（回到禁选态）
- [ ] 样式面板 9 项对内嵌 cue 实时生效（同一 SubtitleOverlay）
- [ ] cue 文本渲染正确（多行/长句换行）；seek 后 cue 立即对位（cue 流随播随发）
- [ ] MPV/IJK 回归无影响（通道仅 Exo 挂载）
- [ ] analyze 零问题 + 全量测试不回退基线

## §七 风险

1. **media3 cue API 签名**随版本演进（onCues(CueGroup)），补丁以 fork 实锁版本
   为准，升基线时重放补丁（README 补丁面同步登记）；
2. **HLS 加密/分段字幕**（卫视频道常见）理论可行（demuxer 层解），真机若有
   无字轨道上报即为源侧形态问题，按实测登记；
3. **每 cue 一次通道调用**的性能：文本节流后与弹幕事件流同量级，无虞；
4. **电视字幕轨**：支持（同一通道），但电视页无字幕入口（设计如此），仅点播
   消费。
