# 播放器触摸手势增强设计（Exo/IJK 补齐亮度/音量/快进快退）

> 状态：已实施 ｜ 最后更新：2026-10-17 ｜ 关联代码：lib/plugin/player_kernel/gesture/

## 一、背景与调研

用户参照 FongMi TV 手机版（`<FongMi-TV>`）的手势体验提出增强诉求：左半屏上下滑调亮度、右半屏上下滑调音量、左右滑动快进快退。经调研，**DsPlayer 的 Android 默认内核（Exo）恰好缺失这三类手势**，MPV 内核反而全量具备——本设计的主目标是把缺口补齐并统一口径，而非引入新交互范式。

### 1.1 FongMi TV 手机版手势模型（参照系，实测代码调研）

核心类 `app/src/mobile/.../ui/custom/CustomKeyDown.java`（GestureDetector 单入口）+ `VideoActivity`（回调与 UI 反馈）：

| 手势 | 判定与增量 | 备注 |
|---|---|---|
| 左半屏竖滑 → 亮度 | `Δ = deltaY / 视频高 × 2.0`，窗口级 `screenBrightness`，范围 [0,1] | 滑半屏高走完全量程 |
| 右半屏竖滑 → 音量 | `Δ格 = deltaY / 视频高 × 2 × maxVolume`，`setStreamVolume` flag=0 抑制系统弹窗 | 同上 |
| 水平滑动 → 快进快退 | `50ms/px`，拖动中仅显示「当前位置+增量」（clamp 到 [0,时长]），**松手才真正 seekTo** | 电视禁用 |
| 模式锁定 | 起步位移 ≥ 20dp 时按 `\|Δx\|` vs `\|Δy\|` 大小判定方向，本次手势不再切换 | 一次性锁定 |
| 边缘禁区 | 屏幕 4 边 24dp 内不触发手势 | 防系统边缘返回误触 |
| 提示浮层 | 顶部中央黑 50% 圆角 28dp 胶囊：亮度/音量=图标三档+进度条；seek=方向箭头+目标时间；**松手立即隐藏** | |
| 附加 | 双击（竖屏进全屏/全屏播放暂停）、长按 2x 倍速（松手恢复）、fling 上下换集（夹角>70°）、双指缩放 1–5x、锁定态全部手势失效 | |

### 1.2 DsPlayer 三内核手势现状

| 能力 | MPV（自研） | Exo（Android 默认） | IJK |
|---|---|---|---|
| 单击显隐控制层 | ✅ | ✅ | ✅ |
| 双击三区（快退/暂停/快进） | ✅ 分区 1/4·1/2·1/4 | ✅ 分区 1/3·1/3·1/3 | ✅ 同 Exo |
| 竖滑亮度/音量 | ✅ 三分区（左 1/3 亮度、右 1/3 音量、中 1/3 全屏/切集） | ❌ | ❌ |
| 横滑快进快退 | ✅ 带「松开手指，取消进退」角区 | ❌ | ❌ |
| 竖屏视频全屏上下滑切集 | ✅ 中 1/3 区（§4.5 折中规则：小幅切集/深滑或快甩退出全屏） | ✅ **全屏区任意位置**（60px 触发） | ✅ 同 Exo |
| 长按倍速 / 双指缩放 | ✅ / ✅ | ❌ / ❌ | ❌ / ❌ |
| 边缘禁区 / 模式锁定 | ✅（位移 3:1 判定）/ ✅ | ❌ / ❌ | ❌ / ❌ |

MPV 现有增量口径（`mpv_kernel/mpv_video_view.dart` `_onPanUpdate`）：

- 亮度：`Δ = -dy / (视频高 × 3)`（滑 3 屏高走完量程），写基类 `setBrightness()`；
- 音量：`Δ = -dy / (视频高 × 0.5)`（滑半屏高走完量程），20ms 节流，写基类 `setVolume()`；**起点 = 系统当前音量**——MPV 视图（`_getCurrVolume` + `FlutterVolumeController.addListener`）自带同步，Exo/IJK 共享手势层曾缺失导致起步恒 100%（基类 volume Rx 移动端初始 1.0 且无人同步），真机实锤起步瞬间跳大声，2026-09-30 修复：手势层 initState 挂监听（emitOnStart 立即回调=初始同步 + 音量键实时追平，消费基类 `volumeInterceptEventStream` 防抖门控；dispose 按 `subscription.cancel()` 而非全局 `removeListener()`，防内嵌↔全屏共存窗口误摘单槽监听）；
- seek：`sliderScale × dx / maxWidth`——`sliderScale` 基类已有（`useRelativeSlide` 默认 false → 绝对模式，满宽 = `sliderDuration`(默认 90)s；相对模式 = 时长 × 90%），走基类 `isSeeking/seekToPos/onSeekEnd()` 状态机，左上/右上角 12.5% 区域触发「松开手指，取消进退」toast。

### 1.3 已有基建（复用，不重造）

基类 `player_kernel.dart` 已具备，共享手势层直接消费：

- `setVolume(double)` / `setBrightness(double)`（flutter_volume_controller + ScreenBrightnessPlatform，`updateShowSystemUI(false)` 已抑制系统音量弹窗；含 `setSystemBrightness` 亮度写系统开关）；
- seek 状态机：`isSeeking` / `seekToPos` / `sliderScale` / `onSeekEnd()`（含 `feedBack()` 震动与自动隐藏暂停）；
- `doubleTapFuc(DoubleTapType.left/center/right)` + `fastForBackwardDuration`（默认 10s）；
- `controlsLock`（锁定态）、`isLive` 场景语义、指示器状态位（`showBrightnessStatus`/`volumeIndicator`）。

Pref 已存在但**设置页无入口**（早期移植基线带来）：`enableSlideVolumeBrightness`（默认 true）、`enableSlideFS`（默认 true）、`useRelativeSlide`、`sliderDuration`、`fullScreenGestureReverse`。

### 1.4 差距结论

Android 主战场（默认 Exo）日常播放没有亮度/音量/快进快退手势，是真实体验缺口；同时 Exo/IJK 的「全屏区任意位置竖滑切集」与 MPV 的「中 1/3 区切集」口径不一致（用户 §4.5 裁决过 MPV 折中规则），双内核切换时肌肉记忆错乱。

## 二、目标与非目标

**目标**

1. 新建共享触摸手势层，Exo/IJK 接入后补齐：竖滑亮度/音量、横滑快进快退、边缘禁区、模式锁定、中央提示浮层；
2. 竖屏视频全屏切集收敛到与 MPV 一致的分区口径；
3. 双击分区统一到 MPV 口径（1/4·1/2·1/4）；
4. 设置页暴露「滑动调节亮度/音量」开关（复用既有 Pref，三内核统一消费）；
5. 手势判定与增量计算抽纯函数，配最小单测。

**非目标（本期不做）**

- 不改 MPV 内核的任何手势行为（真机验证过的既有基线）——**实施时核实 MPV 已全量具备规格能力**（三分区竖滑/横滑 seek/双击 1/4/长按倍速/边缘禁区 25px：`PlayerGestureMixin.isPosAllowed=false` 时拦截全部回调含单指 pan），MPV 零改动即达成三内核一致；
- 不做双指缩放、fling 换集的 Exo/IJK 补齐（交互复杂度高、非核心诉求）；
- 桌面（Windows）不接入（桌面冻结条款；桌面已有触控板/滚轮路径）；
- TV 焦点导航不受影响（本设计纯触摸路径，无键盘源时不触发）。

## 三、手势规格（Exo/IJK 新手势层）

### 3.1 分区模型（决策 D1：对齐 MPV 三分区，不照搬 FongMi 二分区）

FongMi 是「左右半屏」二分区，无中区分区；DsPlayer MPV 是「三等分」且中 1/3 区承载切集/全屏功能。**取 MPV 口径**，理由：

- 双内核行为一致优先（用户可随时切内核，手势肌肉记忆必须连贯）；
- DsPlayer 有 FongMi 没有的功能诉求（竖屏短剧切集已上线且用户裁决过折中规则），二分区放不下；
- 亮度/音量的手感差异（半屏 vs 三分之一屏起步）远小于「切集入口消失」的退化。

| 落点分区 | 竖滑 | 横滑 |
|---|---|---|
| 左 1/3 | 亮度 | seek |
| 中 1/3 | 竖屏视频全屏 = 切集（见 3.4）；其余场景预留（本期无动作） | seek |
| 右 1/3 | 音量 | seek |

双击分区同步统一为 1/4·1/2·1/4（现状 Exo/IJK 是 1/3 分割，中央暂停区扩大是纯增益）。

### 3.2 判定与锁定

- 方向判定：起步累计位移超过 **20dp** 后锁定模式（对齐 FongMi 阈值），`|dx| > 3×|dy|` → 横滑，`|dy| > 3×|dx|` → 竖滑（对齐 MPV 3:1 严格比，比 FongMi 的大小比较更防斜滑误触）；竖滑模式按**起步落点**分区锁定；
- 锁定后本次手势不再切换模式；位移不足 20dp 即松手 = 无操作（不影响 tap）；
- 边缘禁区：四边 **24dp** 内的手势不触发（防系统边缘返回/全面屏手势误触）；
- 守卫链（命中任一则整层禁用）：`controlsLock`（锁定态）→ `!enableSlideVolumeBrightness`（设置开关，仅关亮度/音量，seek 与切集不受此开关控制）→ 非移动端。

### 3.3 增量计算（与 MPV 数值完全一致）

| 项 | 公式 | 量程手感 | 边界 |
|---|---|---|---|
| 亮度 | `new = start − dy / (视频高 × 3)` | 滑 3 屏高走完 0→100% | clamp [0,1]，窗口级 `setApplicationScreenBrightness`（跟随基类 `setSystemBrightness` 开关语义） |
| 音量 | `new = start − dy / (视频高 × 0.5)`，20ms 节流 | 滑半屏高走完 0→100% | clamp [0, maxVolume]，走基类 `setVolume()`（已抑制系统弹窗） |
| seek | `posDelta = sliderScale × dx / maxWidth`（基类既有口径：绝对模式满宽 90s） | 拖动中仅预览目标时间 | clamp [0, 时长]；**松手才真正 seekTo**；电视（`isLive`）整条禁用 |

- 亮度/音量/seek 的**基准值在手势起步时快照**（对齐 FongMi `onDown` reset），拖动中在快照上累加，避免监听器异步写回导致漂移；
- seek 拖动中同步隐藏缓冲圈、复用基类 `isSeeking/seekToPos` 状态机（自动隐藏计时让位，`onSeekEnd()` 统一收尾 + 震动反馈）。

### 3.4 竖屏切集的分区收敛（决策 D2：行为变更，需评审确认）

现状 Exo/IJK：竖屏视频全屏时**全视频区任意位置**竖滑切集（60px 触发）。本设计收敛为**仅中 1/3 区**竖滑切集，左右 1/3 区改为亮度/音量。变更理由：双内核口径统一（MPV 已是中区分区语义，§4.5 用户裁决在案）。代价：左右区切集入口消失——但左右区竖滑本来就会与亮度/音量冲突，二选一是必然，MPV 裁决时已做过同样取舍。触发阈值维持 60px 与「一次手势一次切集」语义。

### 3.5 中央提示浮层

新共享组件，形态对齐 MPV 现状（不发明新样式）：

- 位置：屏幕中央，`IgnorePointer` 不拦手势，`AnimatedOpacity` 150ms 淡入淡出；
- 形态：黑 50%（`Color(0x88000000)`）圆角 64 胶囊，图标 + 文本，复用 `AppColors` 之外的纯黑胶囊（与 MPV 视觉一致，此浮层是播放器场景组件不走纸白主题令牌）；
- 亮度：图标三档（<1/3 low、<2/3 medium、其余 high）+ 百分比；
- 音量：同三档 + 百分比；
- seek：方向箭头 + 目标时间（`mm:ss`，clamp 后的目标位置）；
- 隐藏时机：亮度/音量松手后短暂驻留（MPV 现状带 timer 延迟，对齐其时长）；seek 松手即隐（seek 结果由进度条位置自证）。

### 3.6 场景差异

| 场景 | 行为 |
|---|---|
| 电视 | seek 禁用（横滑无动作）；亮度/音量可用 |
| 竖屏视频全屏 | 中 1/3 切集 + 快甩退出（P1 只收敛分区，快甩/深滑退出全屏语义不搬到 Exo/IJK，维持现状 60px 单向触发） |
| 纯音频（海报态） | 手势照常 |
| 控制层显示中 | 亮度/音量/seek 照常生效（对齐 MPV/FongMi）；切集维持现状守卫「控制层隐藏时才可切」 |
| 桌面 | 整层不挂载 |

## 四、技术方案

### 4.1 新文件（共享层，三内核可复用）

```
lib/plugin/player_kernel/gesture/
├── touch_gesture_math.dart    # 纯函数：方向锁定 / 分区判定 / 三类增量计算 / 边缘禁区（可单测）
├── touch_gesture_layer.dart   # TouchGestureLayer StatefulWidget：GestureDetector + 模式状态机 + 中央提示浮层
└── gesture_indicator.dart     # 中央胶囊浮层（亮度/音量/seek 三形态）
```

- `TouchGestureLayer` 参数：`ctr`（PlayerKernel 基类，消费 setVolume/setBrightness/seek 状态机）、`episodeSwipeEnabled` + `onEpisodeSwipe`（竖屏切集透传）、`isLive`；把现 Exo/IJK 两份同构的竖滑切集代码收敛进来（消重）；
- tap / doubleTap 一并搬入 layer 统一注册（方向竞选由 GestureDetector 的 horizontal/vertical drag 原生承担，layer 内先累计后锁定）；
- 亮度值状态 layer 自持（起步快照 + 当前值 Rx），松手后回写基类 `brightness` 状态位。

### 4.2 接入点改动

| 文件 | 改动 |
|---|---|
| `lib/plugin/player_kernel/exo_video_view.dart` | 视频区 GestureDetector 替换为 `TouchGestureLayer` 包裹；删除 `_swipeDy/_swipeDir/_swipeEpisodeEnabled` 本地实现与 `_onDoubleTap` 本地分区（约 −50 行） |
| `lib/plugin/player_kernel/ijk_video_view.dart` | 同上（与 Exo 同构） |
| `lib/pages/settings/tabs/player_tab.dart` | 播放节新增开关「滑动调节亮度/音量」（读写 `Pref.enableSlideVolumeBrightness`，文案注明对三内核生效） |
| `lib/utils/storage_pref.dart` | 无改动（Pref 已存在） |

基类 `player_kernel.dart` 预期零改动或仅小改（如 `fastForBackwardDuration` 消费已在，无新增接口）。

### 4.3 单测

`test/touch_gesture_test.dart`：针对 `touch_gesture_math.dart` 纯函数——方向锁定（横/竖/斜向 3:1 判定）、分区判定（1/3 落点、边缘 24dp 禁区）、亮度/音量增量与 clamp、seek 增量（绝对/相对两模式）、快照基准不漂移。gesture widget 交互不入 widget test（手势竞技场在测试环境不稳定，真机验收覆盖）。

## 五、分期与实施状态

| 期 | 内容 | 状态 |
|---|---|---|
| P1 | 共享手势层（`gesture/` 三文件）+ Exo/IJK 接入 + 切集分区收敛 + 双击分区统一 + 长按倍速（提前自 P3：基类 `setLongPressStatus` 三内核通用，视图挂回调即得）+ 设置开关 + 单测 9 用例 | **已完成**（analyze 0 issue + 全量测试 887 绿，2026-09-26） |
| P2（可选） | MPV 指示器组件（亮度/音量胶囊、Backward/ForwardSeekIndicator）搬移共享，MPV view 改 import | 未做（纯重构，无行为收益时不动） |
| P3（暂缓） | 双指缩放/fling 换集补齐 Exo/IJK、`useRelativeSlide`/`sliderDuration` 设置暴露、Exo/IJK 引入 MPV 的「深滑/快甩退出全屏」 | 未做，观察 P1 真机反馈再定 |

### 长按临时倍速的「松手仍 3x」根修（2026-10-17）

用户实锤偶发：全屏长按临时 3 倍速，有时松手后仍停在 3 倍速。三条独立通道：

1. **恢复基准被覆盖（主因）**：三内核的 `setPlaybackSpeed` 每次调用都写 `lastPlaybackSpeed = 当前速度`，而加压/恢复两次异步调用可能乱序——恢复参数读到加压后的 3.0，于是「恢复」到 3.0。定式 = `LongPressBoost` 状态机：加压前速度**只在进入时快照一次**，恢复只认这份快照，且与「是否加压中」严格配对（重复按下/松开幂等）。
2. **事件丢失**：`LongPressGestureRecognizer` 在**已 accepted 后**被 reject 只 `_reset()`，既不发 `onLongPressEnd` 也不发 `onLongPressCancel`（Flutter 源码实锤）——手势层/视图销毁、退全屏、内嵌↔全屏重挂都会命中。定式 = 确定性时机兜底复位：`isFullScreen=false`（内核 ever）、`TouchGestureLayer.dispose`、MPV view `dispose`、`kernelCommonDispose`、控制层 `dispose` 与退全屏。
3. **TV OK 长按**：KeyUp 被焦点切换吞掉时 `_okHoldActive` 永不复位。定式 = 每次 OK KeyDown 先释放上一次残留；退全屏/组件销毁释放。

配套：换集/切内核传 `basePlaybackSpeed`（加压中取快照基准，不能把临时 3x 当用户设置带进新会话）；`setDataSource` 消费 `speed` 参数并统一走 `setPlaybackSpeed`（目标 1x 时也纠正残留 UI 值）；MPV `setPlaybackSpeed` 在「平台速率已等于目标」时仍同步 Rx（旧实现直接 return 留下 Rx 与实际长期不一致）。单测 `test/long_press_boost_test.dart`（9 例）锁定状态机不变量。

**实施落点与设计的差异记录**：

- 开关 `enableSlideVolumeBrightness` 在手势层**运行时读 Pref**（基类字段是启动固化的 `late final`，直接用会失去即时生效；MPV 侧维持 late final，开关对其重启生效）；开关仅控亮度/音量，seek 与切集不受它控制（§3.2）；
- 亮度快照异步取（`ScreenBrightnessPlatform.instance.application`，基类 `brightness` Rx 默认 -1 无人写），就绪前不应用增量，两帧内完成无感知；
- seek 未搬 MPV 的「松开手指，取消进退」角区（设计未含，YAGNI）；
- 视图净删 ~150 行（两份同构切集/双击实现收敛进共享层），基类零改动、MPV 零改动。

## 六、测试与验收

1. `flutter analyze --no-pub` 0 error + `flutter test --no-pub` 全绿（新增 touch_gesture_test）；
2. 真机（Redmi K60 Ultra，数据线优先）Exo 内核逐项验收：
   - 左 1/3 上滑变亮 / 下滑变暗（黑暗环境看低档可视性，验证窗口级亮度不污染系统设置）；
   - 右 1/3 上下滑音量（无系统音量弹窗遮挡）；
   - 任意区横滑：目标时间实时预览、松手跳转正确、到 0/片尾 clamp、震动反馈；
   - 斜 45° 滑动不误触发（3:1 判定）；四边 24dp 内滑动不触发（系统返回优先）；
   - 竖屏视频全屏：中 1/3 切集正常、左右区变亮度音量（确认 D2 变更符合预期）；横屏视频全屏同规格；
   - 电视：横滑无动作、竖滑亮度音量正常；
   - 锁定态全部手势失效；控制层显示时亮度/音量/seek 照常、控制层交互不被浮层遮挡；
   - 双击分区 1/4·1/2·1/4 生效；
   - MPV 内核回归抽查：手势行为与改前一致（本设计不碰 MPV，防 import 波及）；
3. 关闭「滑动调节亮度/音量」开关后：亮度/音量手势失效、seek/切集/双击不受影响；
4. Android TV 形态（tv34 AVD）冒烟：遥控器路径无回归（本设计零焦点代码，抽查即可）。

## 七、风险与边界

- **亮度 ROM 差异**：窗口级 `screenBrightness` 各 ROM 表现不一（MIUI/鸿蒙实测基类路径已可用，`setSystemBrightness` 开关兜底），真机验收含暗环境观察项；
- **D2 行为变更**：竖屏切集从全区收敛到中 1/3 区，属于用户可感知变化，评审时需明确确认（若否决则退回全区切集 + 左右区竖滑仍调亮度音量的双轨，冲突规则另行设计）；
- **手势与弹幕层**：弹幕层已 `IgnorePointer`，浮层同样不拦手势，无预期冲突；
- **预测式返回手势**：24dp 边缘禁区缓解，targetSdk 28 legacy 路径实测冲突面小；
- **MPV 零改动承诺**：P1 不 import/不搬移 MPV 内代码，规避「真机验证过的既有基线」回归风险。
