# MPV-RENDER-DESIGN — MPV 插件黑屏 / 控制栏唤不出 / 硬件渲染开关失效

> 状态：已实施 ｜ 最后更新：2026-09-20 ｜ 关联代码：lib/plugin/mpv_kernel/
> 问题（用户实测，插件 APK 装好后）：① MPV 内核有声无画、视频区域全黑；② 无法唤起播放器控制栏；
> ③ 设置里「硬件渲染」开关不能实时生效，需重启软件。
> 三症状同根因链，本文一并设计。

## 一、现状定位（代码与依赖源码证据）

### 1.1 Android 上 hwRender 开关「完全无效」，不只是「不实时」

`lib/plugin/mpv_kernel/mpv_kernel.dart:390-403`（`_initPlayer`）：

```dart
_videoController = await VideoController.create(
  player,
  configuration: VideoControllerConfiguration(
    enableHardwareAcceleration: Pref.hwRender,          // 默认 false
    androidAttachSurfaceAfterVideoParameters: true,
    vo: Platform.isAndroid ? 'mediacodec_embed' : null, // Android 恒定
    hwdec: Platform.isAndroid ? 'mediacodec' : hwdec,   // Android 恒定（显式传参）
  ),
);
```

media_kit fork（`media_kit_video/lib/src/video_controller/android_video_controller/real.dart:222-224`）：

```dart
'hwdec': configuration.hwdec ?? (configuration.enableHardwareAcceleration ? 'auto-safe' : 'no'),
```

- **显式 `hwdec` 参数优先**于 `enableHardwareAcceleration` 的 fallback → 我方恒传 `'mediacodec'`，
  `enableHardwareAcceleration` 的唯一作用（hwdec fallback）被永久短路。
- AndroidVideoController 的 native 配置表中**没有** enableHardwareAcceleration 项
  （它只存在于桌面 NativeVideoController 链路，`native_video_controller/real.dart:110`）。
- 结论：**Android 上开/关 hwRender 产生的 mpv 配置一字不差**——「开关不实时生效」的真相是
  「开关永不生效」。用户重启后画面变化的归因（若有）来自其它波动，不是这个开关。

### 1.2 控制栏唤不出：dataStatus 卡 loading 分支没有手势层

`lib/plugin/mpv_kernel/mpv_video_view.dart:261-268`：

```dart
.none || .loading => const Scaffold(
  backgroundColor: Colors.black,
  body: Center(child: CircularProgressIndicator(...)),   // ← 无 GestureDetector
),
```

手势层与控制栏都挂在 `.loaded => _buildPlayer(context)` 分支内（`mpv_video_view.dart:346-378`）。
`dataStatus` 卡在 loading ⇒ 黑底转圈、无任何手势 ⇒ 控制栏永远唤不出。

兜底逻辑存在（`mpv_kernel.dart:518-524`）：`playing` 事件到达时强制置 loaded（注释明言此场景）。
「有声」说明 mpv 解码播放正常，但 `playing` 事件若不抵达 Dart 层则兜底失效。两个候选：
- **native event loop**：`media_kit_native_event_loop.so` 现随**插件包**分发（kernel_plugin.dart
  dlopen 序表，`services/kernel_plugin.dart:106-116`），跨包 dlopen 后其事件线程与 Flutter
  侧的注册关系需实测验证（本体只带 helper JNI 库，见 CLAUDE.md 勿剔清单）；
- 或该特定流在 mediacodec_embed 直渲失败时事件流异常。

### 1.3 黑屏：两条已知线 + 一个未兑现的设计意图

| 环境 | 机制 | 证据 |
|---|---|---|
| 雷电内核模拟器（雷神等） | media_kit `SurfaceProducer.id()=0` → Flutter 纹理拿不到 → MPV 黑屏（Exo 正常） | CLAUDE.md 已知坑，此前已记录「MPV 验证需真机」 |
| 真机 | `vo=mediacodec_embed + hwdec=mediacodec` = 硬解直通 Surface 直渲，理论上可出画 | mpv 官方 vo 语义；待真机实测确认 |
| 「软件渲染」意图 | hwRender=false 本应关掉硬件路径；Android 上如 1.1 所述从未实现 | 本文档新增结论 |

`vo=mediacodec_embed` 是为绕开模拟器 GL 桥对 `vo_gpu` 的 SIGTRAP 而全局钉死的
（CLAUDE.md：雷电 fastpipe GL 桥闪退）。**它不该是全平台恒量，而应是分支量**。

## 二、mpv Android 渲染组合矩阵（调研结论）

| 组合 | 解码 | 上屏 | Anime4K | 已知风险 |
|---|---|---|---|---|
| `vo=mediacodec_embed` + `hwdec=mediacodec` | 硬解直通 | MediaCodec → Surface 直渲（不经 Flutter 纹理滤镜链） | 无 | 模拟器 id=0 黑屏线 |
| 默认 render（vo 不设）+ `hwdec=mediacodec-copy` | 硬解拷回内存 | mpv render → GL → Flutter 纹理 | 有 | 模拟器 GL 桥 SIGTRAP；真机可用 |
| 默认 render（vo 不设）+ `hwdec=no` | 软解 | 同上 | 有 | CPU/发热高；模拟器 SIGTRAP |

早期基线对照（`mpv_kernel.dart:747`）：`enableHardwareAcceleration: hwdec != null`，
**不显式设 vo**——Android 走 media_kit 默认 render 上下文。我方钉 mediacodec_embed 是模拟器
特化，早期基线无此诉求。

## 三、方案设计

### 3.1 渲染配置分支化（修 1.1 + 1.3，核心改动）

`MpvKernel._initPlayer` Android 分支按 `Pref.hwRender` 给出**真正不同**的组合：

- `hwRender = true`（硬件直渲，默认推荐给真机）：
  `vo=mediacodec_embed` + `hwdec=mediacodec`（现状 true 组合，省电低延迟）。
- `hwRender = false`（兼容模式）：
  `vo=null`（不设，走 media_kit render 上下文）+ `hwdec=mediacodec-copy`
  （硬解拷回；若个别机型仍异常，降级 `hwdec=no`，留 `Pref.forceSoftwareDecode` 二级开关或
  长按菜单入口，本期先做 copy 档）。
- 模拟器（GL 桥 SIGTRAP + id=0 双坑）：MPV 在模拟器上**本来就被标注不可用**（CLAUDE.md）。
  不为模拟器做分支特化，但 `KernelFactory.create()` 在模拟器上选 MPV 时 toast 明示
  「模拟器上 MPV 内核存在黑屏已知问题，建议使用 ExoPlayer」（需要新增 `PlatformUtils.isEmulator`
  探测：`Build.FINGERPRINT` 含 generic/vsoc，或 `TelephonyManager` 信道——一期用 fingerprint
  字符串匹配即可）。

开关语义重定义：设置项文案改为「硬件直渲（Surface 直通）」，副标题说明两种模式的实际差别
（Anime4K 支持差异），替代现有 D3D11 文案（那是 Windows 语境）。

### 3.2 hwRender 生效时机（修 ③「要重启」）

现状：`Pref.hwRender` 只在 `Player/VideoController` 创建期读取一次；`MpvKernel` 单例
（`mpv_kernel.dart:226-232`）在最后一个使用页退出时 dispose（`updatePlayCount`）。
⇒ **生命周期上「退出播放页再进入」本就会重建内核**，无需重启应用——只是 Android 配置恒定
导致重建无差别（1.1），用户才感知「必须重启」。

方案（分层落地）：

- **L1（本期）**：3.1 生效后，开关写入 `Pref.hwRender` + toast 文案改为「重新进入播放页后生效」。
  另在 `KernelFactory.create()` 增加开关 dirty 检查：设置页变更时置
  `KernelPrefs.renderDirty = true`，`create()` 发现 dirty 且单例存活 → 先 `dispose` 旧单例再建新
  （防止「从设置页返回播放页」场景复用旧内核——当前从详情页进设置页时播放页未销毁，单例仍在）。
- **L2（实验性，默认不做）**：运行时 `NativePlayer.setProperty('vo'/'hwdec')` 热切换。
  风险：`mediacodec_embed ↔ render` 切换需要 mpv 重建整条 video 输出链，media_kit 的
  VideoController surface 管理与之失配的几率高（fork 已有 surface 相关历史坑）。若要做，
  先在真机验证 `setProperty('hwdec')`（低风险）→ `setProperty('vo')`（高风险）逐级放开。

### 3.3 控制栏唤不出（修 ①② 的界面侧兜底）

- **loading 分支挂最小手势**（`mpv_video_view.dart:262-268`）：转圈层外包
  `GestureDetector(onTap: () => ctr.controls = true)`——即使 dataStatus 卡住，点击也能强制
  进入控制态（`showControls` 的渲染虽在 loaded 分支，配合下一条兜底联动）。
- **兜底事件源加倍**（`mpv_kernel.dart:518-524`）：除 `playing` 外，`stream.position` /
  `stream.duration` 任一到达且 `dataStatus == loading` 时同样置 loaded（position 事件在有声播放时
  必然持续到达，可靠性远高于单点 playing）。
- **event loop 诊断项**（实施前先做，5 分钟）：真机跑插件 MPV，`adb logcat | grep -iE
  "media_kit|event.loop|libmpv"`，确认 `media_kit_native_event_loop` 初始化输出存在；
  若缺失 → 插件 dlopen 序（`kernel_plugin.dart:106-116` 的 priority 8）虽已把 event_loop 收尾
  加载，但需确认其 `NativeEventLoop.initialize` 注册调用在跨包 so 下成功。若 event loop 确认
  失效，`PlayerConfiguration` 改用 Dart 侧轮询兜底（fork 支持关闭 native event loop）。

## 四、实施清单

1. [ ] 诊断先行：真机 + 插件 MPV 跑 logcat，确认 native event loop 与 vo/hwdec 实际生效值
   （mpv 日志 `VO: [mediacodec_embed] ...`），把 1.2/1.3 的两个候选假设收敛成一个。
2. [ ] `mpv_kernel.dart`：Android 渲染配置按 `Pref.hwRender` 分支化（3.1 矩阵），删除恒定 vo/hwdec。
3. [ ] `PlatformUtils.isEmulator` 探测 + `KernelFactory.create()` 模拟器选 MPV 时警示 toast。
4. [ ] 设置页（`player_tab.dart:93-106`）：文案改「硬件直渲」，副标题按 3.1 语义重写，
   toast 改「重新进入播放页后生效」；接 `KernelPrefs.renderDirty`。
5. [ ] `KernelFactory.create()` dirty 检查 + 单例重建（3.2 L1）。
6. [ ] `mpv_video_view.dart` loading 分支最小手势；`mpv_kernel.dart` 兜底事件源加倍（3.3）。
7. [ ] 回归：Exo 内核全链路不受影响；桌面 MPV（Windows，hwRender 默认 false 的 D3D11 路径）
   行为不变——分支只动 Android。
8. [ ] 质量门 + 真机验收（见 §五）。

## 五、验收标准（真机为准，模拟器仅验「提示与回退」）

- 真机 + 插件：默认配置（hwRender=true）出画、有声、控制栏单击唤出/消失。
- 真机关 hwRender：退出重进播放页后走 render 上下文组合，出画（性能下降可感知属预期），
  Anime4K 菜单出现（Exo 下仍隐藏不变）。
- 开关不再要求重启应用；「从设置页返回播放页」场景下重建生效。
- 模拟器：选 MPV 时有警示 toast；黑屏不回归恶化（维持已知坑现状），Exo 正常。
- 视频加载失败流：loading 蒙层可点击唤出控制栏（含「返回」按钮可达）。

## 六、风险与回退

- `hwdec=mediacodec-copy` 在个别真机的兼容性未知 → 保留 `hwdec=no` 一级降级；
  渲染分支全部收敛在 `_initPlayer` 一处，回退即恢复恒定组合（git revert 单点）。
- dirty 重建若与「播放进度记忆 / 自动连播」交互出 bug，可先仅保留 toast 提示（退化为
  「下次冷启动生效」），不阻塞渲染分支化主收益。
- 模拟器不投入修复（双 native 坑在 fork 深处），投入产出比不成立，明示即可。
