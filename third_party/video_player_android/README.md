# video_player_android（DsPlayer 本地 fork）

> 上游：https://github.com/flutter/packages/tree/main/packages/video_player/video_player_android
> 基线版本：**2.12.1**（pub.dev hosted，pubspec.lock 实锁；勿单独升级，
> 上游演进 = 换基线后重放补丁，补丁面仅 2 文件改动 + 1 helper + 1 测试，成本 <30min）
> fork 目的：docs/player/HARMONY-EXO-COMPAT-DESIGN.md **D4 鸿蒙/华为系 Exo 软解回退**。
> （上游原 README 已被本文件取代，原文见上游仓库对应 tag。）

## 与上游的差异（全部补丁面）

| 文件 | 改动 |
|---|---|
| `android/src/main/java/io/flutter/plugins/videoplayer/VideoPlayerPlugin.java` | D4：静态门控 `shouldEnableDecoderFallback` + 真值表纯函数重载；E1：解码顺序偏好（`decoderOrderPreference`/`SOFTWARE_FIRST_SELECTOR`/`sortSoftwareFirst`）+ `exo_decoder` 通道（setMode 下发 / onVideoDecoder 上报）；D5：`ds_player/exoSubs` 通道（onCues/onTextTracks 上报 + selectTextTrack 转发） |
| `android/src/main/java/io/flutter/plugins/videoplayer/VideoPlayer.java` | E1：构造内挂 `AnalyticsListener.onVideoDecoderInitialized` → 静态转发 decoder 名 |
| `android/src/main/java/io/flutter/plugins/videoplayer/texture/TextureVideoPlayer.java` | D4 门控 RenderersFactory + E1 软解置前 selector（按偏好）；D5：单槽 `currentSubsSource` + 起播禁选文本轨（`setTrackTypeDisabled(TEXT,true)` 防双字幕）+ `Player.Listener.onCues(CueGroup)` 文本节流上抛 / `onTracksChanged` 文本轨扁平枚举上报 + `selectTextTrack(id|-1)` 选轨（override/clearOverride） |
| `android/src/main/java/io/flutter/plugins/videoplayer/platformview/PlatformViewVideoPlayer.java` | 同上（platform view 模式对称补丁，D4/E1 面；D5 不挂——platformview 模式壳内不消费） |
| `android/build.gradle.kts` | E4：`exoplayerVersion` 1.9.2 → **1.11.0**（media3 升级，docs/player/EXO-DECODER-MODE-DESIGN.md §6） |
| `android/src/test/java/io/flutter/plugins/videoplayer/ExoCompatTest.java` | D4 新增（门控真值表单测） |
| `android/src/test/java/io/flutter/plugins/videoplayer/ExoDecoderModeTest.java` | E1 新增（偏好归一化 + 软解置前排序真值表；排序比较器反序 bug 即由此测出） |

D5 通道契约（`ds_player/exoSubs`，双向旁路，Dart 侧消费见
`lib/plugin/player_kernel/exo_embedded_subs.dart`）：

- native→Dart：`onCues({"texts": [行…]})`（文本节流，空列表=清屏）、
  `onTextTracks([{id, language, label, selected}])`（id 为 TEXT 组扁平序号，
  与选轨入参同键控）；
- Dart→native：`selectTextTrack(id|-1)`（-1 = 清 override + 禁选文本轨）；
- 单槽模型：Exo 单活跃实例（切集销毁旧/新建覆写），TextureVideoPlayer 构造
  置位 `currentSubsSource`、dispose 清位；起播默认禁选文本轨（红线：防双字幕）。

补丁形态（两处 Builder 同款）：

```java
DefaultRenderersFactory renderersFactory =
    new DefaultRenderersFactory(context)
        .setEnableDecoderFallback(VideoPlayerPlugin.shouldEnableDecoderFallback(context));
ExoPlayer.Builder builder = new ExoPlayer.Builder(context, renderersFactory);
```

`setEnableDecoderFallback` 官方语义：**主解码器初始化失败时**自动尝试更低优先级
解码器（含软解 `c2.android.*` / `OMX.google.*`）——健康播放零成本，入选设备恒开。
对「能力谎报」（`format_supported=YES` 却解码崩）是对症药；对「真超能力」
（`NO_EXCEEDS_CAPABILITIES`，如 HEVC L5.1 野源）效果待鸿蒙真机验证，救不回仍走
D2（Exo→MPV 降级），零劣化。

## 门控真值表（native 侧，决策不放 Dart）

| debug 包（FLAG_DEBUGGABLE） | MANUFACTURER/DISPLAY | fallback |
|---|---|---|
| 是 | 任意（含 null） | **true**（任意设备可验证回退链无回归） |
| 否 | maker 含 huawei / honor | true |
| 否 | display 含 harmonyos / magic | true |
| 否 | 其它（xiaomi/samsung/…/null） | false（**零回归关键路径**） |

实现注意：debug 判定用 `ApplicationInfo.FLAG_DEBUGGABLE` 而非设计文档草稿的
`BuildConfig.DEBUG`——AGP 9 库模块默认不生成 BuildConfig，且按 app 实际可调试性
判定对 `.debug` 包更精确。真值表 Java 单测在
`android/src/test/.../ExoCompatTest.java`，**已实跑通过（2026-09-14，4/4 绿）**：
`cd android && ./gradlew :video_player_android:testDebugUnitTest --tests "*ExoCompatTest*"`
（AGP 9 无 testReleaseUnitTest 任务，只有 debug 变体；首次需联网拉
testImplementation 依赖，`org.gradle.offline=true` 常态下要临时注释）。
门控日志用 `android.util.Log.i` 而非 `io.flutter.Log`——后者在 release embedding
是空方法体，release 包必须能看到这行才能验收。

## 接线与恢复法

- 接线：主 `pubspec.yaml` `dependency_overrides` 段 `video_player_android: path`，
  **必须与 gitignore 的 `pubspec_overrides.yaml` 双文件同步**（该文件整体替换主
  pubspec 同名段，漏同步=提交状态与本机漂移）。
- 恢复官方包：删两文件里的 overrides entry + `flutter pub get` 即回 hosted 2.12.1。
- 已剥离 `example/` 与 `test/`（Dart 测试，依赖 mockito 未进主解析）；保留
  `pigeons/`（通道定义参考）、`android/src/test/`（上游 Robolectric 测试 + 本 fork
  真值表测试）、`LICENSE`。根 `analysis_options.yaml` 已排除 `third_party/**`
  （vendor 自管质量门，同 `packages/**` 惯例）。
