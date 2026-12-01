# 播放增强合集（PLAYER-ENHANCE）

> 状态：已实施 ｜ 最后更新：2026-09-15 ｜ 关联代码：lib/plugin/player_kernel/
> 范围：跳过片头片尾、倍速记忆、Android PiP 重评估。锚点：`Pref.skipHeadSeconds/skipTailSeconds`
> 已有（`lib/utils/storage_pref.dart`）、设置页滑条已接（settings_page.dart:386）、
> 自动下一集已实现（detail_page `_onStatusChanged`）、ProgressBar 组件支持分段
> （`lib/common/widgets/progress_bar/`，早期基线移除 SponsorBlock 时保留的能力）。

## 一、跳过片头片尾（本期实施）

### 1.1 数据与记忆层级

| 层级 | 存储 | 生效 |
|---|---|---|
| 全局默认 | `Pref.skipHeadSeconds/skipTailSeconds`（已有） | 所有片，兜底值 |
| 每片记忆 | HistoryService 记录加字段 `headSkip:int?`、`tailSkip:int?`（Hive history box，key `siteKey:vodId` 已有） | 该片再次播放用记忆值，无记忆用全局默认 |

优先级：片记忆 > 全局默认 > 0（不跳）。每片值可通过播放器菜单手动改并写回历史记录。

### 1.2 播放链路改造

锚点：`lib/pages/detail/detail_page.dart` `_startPlay()`（seekTo 参数已有）与
`_onPositionChanged`/`_onStatusChanged`（position/status 监听已有）。

1. **片头**：`_startPlay` 里 `seekSeconds = 历史进度 + headSkip`（二者都取大者；
   仅当 `headSkip > 0 && position < headSkip + 5` 才 seek，避免回看片头也被跳）。
2. **片尾**：`_onPositionChanged` 中 `position >= duration - tailSkip && tailSkip > 0`
   → 触发自动下一集（复用播完倒计时对话框，文案「即将跳过片尾」）。防重入标志（与
   `_autoNextCounting` 同款）。
3. **进度条标记**：ProgressBar 传 `headSkip/tailSkip`，在两端画暗金色区段
   （progress_bar 组件加两个可选参数，浅色填充即可，不做圆角精细处理）。
4. **播放器菜单入口**：控制条「更多」菜单加「跳过片头/片尾」两项 → 弹滑条对话框
   （0–180s，步进 5）→ 写当前片记忆 + 立即生效（片头即时 seek，片尾等下次到点）。
5. 两内核行为一致：逻辑放 DetailController（宿主层），内核只管 seek/position——**不进 PlayerKernel**。

### 1.3 验收

- 设全局 90s/30s → 播新片自动跳片头、片尾自动进下一集；进度条两端有标记。
- 对某片单独设 0/0 → 该片不跳，其他片仍按全局。
- 进度记忆与跳片头叠加正确（上次看到 10:00 的片不再被拉回 90s）。

## 二、倍速记忆

现状：`Pref.playSpeedDefault` 存在但仅在初始化时用；菜单变速不持久化。

- 菜单选速 → `GStorage.video.put(VideoBoxKey.playSpeedDefault, v)`（写回）。
- **长按临时倍速不持久化**（松手恢复，现有行为保留）。
- 新增设置开关「记住手动倍速」（默认开，`rememberSpeed` key）——关闭时菜单变速不写回。
- Exo/MPV 两内核统一在 DetailController 层收口（`setPlaybackSpeed` 已在 PlayerKernel 抽象里）。

## 三、Android PiP 重新引入评估（出结论即可，能落地则落地）

- 目标：详情/全屏播放时进 PiP。jnigen 方案已延后（README 记录）。
- 更轻路径：**手写 MethodChannel**——MainActivity 加 `enterPip` 方法
  （`enterPictureInPictureMode(PictureInPictureParams.Builder().setAspectRatio(Rational(16,9)).build())`，
  API 26+ 判断）；manifest `android:supportsPictureInPicture="true"` + `launchMode` 复查。
- Flutter 侧：控制条 PiP 按钮（移动端显示）→ channel 调用；`autoPiP` Pref 已有（退后台自动进 PiP，
  用 `AppLifecycleState.hidden` 触发，仅播放中生效）。
- 工作量 ~半天，**做**。失败回退：按钮隐藏（channel NotAvailable catch），不阻塞发版。

## 四、不做清单（ponytail 划界）

- 进度条缩略图预览（T4 源无 sprite 数据，无从做起）。
- 音量/亮度跨会话记忆（跟系统走即可）。
- 「跳过 OP/ED 自动识别」（无数据源）。
