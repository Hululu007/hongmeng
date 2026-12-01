# PLAYER-DISPLAY-DESIGN — 播放器分辨率直显与竖屏全屏适配

> 状态：已实施 ｜ 最后更新：2026-09-15 ｜ 关联代码：lib/plugin/player_kernel/
> 问题：① 播放器顶栏分辨率只显示 720P/1080P 判级标签，需求为显示具体「宽x高」
>（短剧 1080x1920、主流横屏剧 1920x1080）；② 点击全屏时壳子恒定锁横屏，
> 短剧类竖屏视频全屏后两侧大黑边，体验错误。

## 一、现状定位

### 1.1 分辨率显示：判级标签替换直显

- 判级函数：`lib/plugin/player_kernel/player_kernel.dart:724-734`
  `resolutionTagOf(w, h)` 按短边判级返回 `'4K'/'1080P'/'720P'/...`。
- 赋值点（仅两处）：
  - MPV：`lib/plugin/mpv_kernel/mpv_kernel.dart:535-541`，`stream.videoParams.listen` 里
    `resolutionLabel.value = resolutionTagOf(w, h)`；
  - Exo：`lib/plugin/player_kernel/exo_kernel.dart:190-194`，video 尺寸监听里同样赋值。
- 展示点（仅两处）：`mpv_video_view.dart:555-558`、`exo_video_view.dart:334-337`，
  空串不显示。
- 数据源已有精确 w/h：MPV `VideoParams.w/h`，Exo `value.size.width/height`——**只差格式化**。

### 1.2 全屏方向：两内核行为分裂，Exo（默认内核）恒横屏

| 内核 | 全屏路径 | 现状 |
|---|---|---|
| **Exo（Android 默认）** | `exo_video_view.dart:151-160` `_enterFullScreen` | **硬编码** `setPreferredOrientations([landscapeLeft, landscapeRight])`——基类的 `changeOrientation` 完全没被调用，`isVertical` 判定（`exo_kernel.dart:156/192`，video size 到达即同步判定）白算。退出全屏（:193-196）同样硬编码回 portraitUp。 |
| MPV | 基类 `player_kernel.dart:triggerFullScreen → changeOrientation` | `changeOrientation` **设计上支持竖屏**：`mode == FullScreenMode.auto && isVertical` 时 `portraitUpMode()`（保持竖屏全屏）。默认 `Pref.fullScreenMode` 就是 auto（`storage_pref.dart:142-148`）。但有两个时机缺口，见 1.3。 |

### 1.3 MPV 侧 isVertical 的时机缺口（「恒定横屏」的另一半）

1. `setVideoData(isVertical: null)` → `mpv_kernel.dart:274` 先置 `isVertical.value = false`；
   真值要等 `stream.videoParams` 异步事件（`mpv_kernel.dart:535-539`）才纠正。
2. **自动全屏必错**：`mpv_kernel.dart:301-303` 在 `setVideoData` 流程内触发
   `triggerFullScreen(status: true)`——此时刻 videoParams 必然未到，isVertical 恒 false → 横屏。
3. 手动全屏：已开播（videoParams 已到）时 isVertical 正确、可竖屏；但若 MPV 事件流异常
   （插件 dlopen 的 native event loop 可靠性存疑，见 [MPV-RENDER-DESIGN.md] §1.2），
   videoParams 永不到达 → isVertical 永假 → 恒横屏，且分辨率标签也永不出（同源症状）。
4. 全屏后 videoParams 才到（竖屏确认）时，`changeOrientation` 不会被重新触发——
   isVertical 的变化与全屏状态之间没有联动。

### 1.4 行业对照

- `mpv_kernel.dart:496-530`（自研 MPV 控制器）：`_onOrientationChanged` 监听系统方向流，`_isVertical`
  贯穿全部决策（竖屏时 portraitUp 分支、禁用横屏自动触发等）。
- `mpv_kernel.dart:1199`：非全屏嵌入模式的 `fit=fill` 对竖屏视频有专门处理。
- 行业成熟做法（参考多方桌面/移动播放器实现）确认「竖屏视频竖屏全屏」是成熟做法，无需发明。

## 二、方案设计

### 2.1 分辨率直显（问题①）

1. 共享层（`player_kernel.dart`）新增：

   ```dart
   /// 分辨率直显：宽x高（竖屏视频自然呈现 1080x1920），未知返回空串
   String resolutionTextOf(int width, int height) =>
       (width <= 0 || height <= 0) ? '' : '${width}x${height}';
   ```

   保持「宽x高」恒定顺序（与用户示例一致），不做短边排序——竖屏显示 `1080x1920` 正是需求。
2. 两处赋值点改调 `resolutionTextOf`（`mpv mpv_kernel.dart:540`、`exo_kernel.dart:193`）；
   `resolutionTagOf` 删除（无其他调用点，git 可找回；未来若做画质徽标再按需引回）。
3. UI 展示点（两处）无需改动——仍读 `resolutionLabel.value`，空串不显示语义不变。
4. 文本长度从 `1080P`（5 字符）变为 `1920x1080`（9 字符）：顶栏标题行空间核对，
   必要时 `FittedBox`/`maxLines:1 + ellipsis` 兜底（两处展示点先目视验证，预计无碍）。

### 2.2 竖屏全屏适配（问题②）

统一走基类 `changeOrientation`，废除硬编码：

- **Exo `_enterFullScreen`**：横屏锁替换为
  `await ctr.changeOrientation(isVertical: ctr.isVertical.value)`（orientation 参数不传，
  走 mode 分支；Exo 的 isVertical 在 video size 回调同步判定，时机可靠）；
  退出全屏改 `resetScreenRotation()`（基类已有，等价现 portraitUp 硬编码）。
- **MPV 时机补缺**：
  1. `stream.videoParams.listen`（`mpv_kernel.dart:535-541`）里，当
     `isFullScreen.value && isVertical 变化` 时重新 `changeOrientation(isVertical: ...)`——
     迟到的分辨率立即纠正全屏方向；
  2. 自动全屏（`mpv_kernel.dart:301-303`）推迟到首帧参数到达后触发
     （videoParams 监听里若发现 `pendingAutoFullScreen` 标志则补触发）；
     若参数 3s 未到，按横屏兜底触发并解除标志（避免永不进全屏）。
- **竖屏全屏的控制栏形态**：`_buildControls` 当前是横屏向布局（左右分区 + 底部长条进度）。
  portraitUp 全屏下先保证可用（能出控制栏、能 seek、能退出全屏），竖屏专属布局
  （顶部悬浮进度等）列为二期；实现入口：控制栏 build 里按
  `isFullScreen.value && isVertical.value` 分支，本期仅调整间距使竖屏下不溢出。
- **嵌入模式 fit**：短剧在详情页嵌入窗口的显示（`BoxFit.fill` 对竖屏的
  特殊处理）——现状 `videoFit` 默认值未对竖屏特化，若嵌入窗口出现变形，以
  `isVertical ? contain 类 fit : 现状` 一行修正，实施时目视决定，不预先扩需求。

## 三、实施清单

1. [ ] `player_kernel.dart`：新增 `resolutionTextOf`，删除 `resolutionTagOf`（同步改两处赋值）。
2. [ ] 顶栏分辨率文本两处展示点目视核对（Exo/MPV 各一）。
3. [ ] `exo_video_view.dart`：`_enterFullScreen`/退出改走 `changeOrientation`/`resetScreenRotation`。
4. [ ] MPV `mpv_kernel.dart`：videoParams 监听里补「全屏中 isVertical 变化 → 重入 changeOrientation」。
5. [ ] MPV 自动全屏推迟到首帧参数（含 3s 横屏兜底）。
6. [ ] 竖屏全屏控制栏最小适配（不溢出、可操作）。
7. [ ] 回归：横屏剧全屏方向不变；短剧（竖屏源）Exo 与 MPV 双内核全屏均保持竖屏；
   换集/换源后全屏状态方向重算；桌面端全屏路径（enterDesktopFullScreen）不受影响。
8. [ ] 质量门：`flutter analyze --no-pub` 0 error；`flutter test --no-pub` 无回归。

## 四、验收标准（真机）

- 横屏 1920x1080 源：顶栏显示 `1920x1080`，全屏横屏（行为同现状）。
- 竖屏 1080x1920 短剧源：顶栏显示 `1080x1920`；Exo 与 MPV 内核点全屏均**保持竖屏**、
  视频满屏无大黑边；退出全屏回竖屏正常。
- 自动全屏（若开启）对竖屏源进竖屏全屏，不再恒横屏。
- 未知分辨率流（w/h 为 0）：顶栏不显示分辨率文本（现状语义）。

## 五、风险

- `changeOrientation` 依赖 `mode`（FullScreenMode）设置：用户设为 `none` 时手动全屏不锁方向
  （基类既定语义，非本方案引入）；设置页若有全屏模式选项需同步核对文案。
- MPV 竖屏判定与分辨率标签同源依赖 videoParams 事件——若命中 MPV-RENDER-DESIGN §1.2 的
  event loop 问题，两者一并失效；两文档的实施顺序建议先 MPV-RENDER（诊断先行）再本篇。
- 竖屏全屏控制栏本期只做「可用」级适配，专属布局留二期，避免范围膨胀。
