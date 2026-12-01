# 鸿蒙 4.2 播放兼容性诊断与日志增强 设计文档

> 状态：部分实施（2026-09-21：P4 诊断已随 v0.4.3+ 连续发版进入用户侧；社群灰度回收数据待做） ｜ 最后更新：2026-09-21
> 前置阅读：docs/infra/LOGGER-DESIGN.md（本方案在其体系上扩展，不推翻）
> 需求来源：2026-09-12 鸿蒙 4.2 用户群体反馈「Exo/MPV 均转圈无画面无声音，悬浮日志看不到明显错误」
> 关键约束：**无鸿蒙真机**，一切排查数据来自用户侧导出 → 方案主线是「数据驱动远程排查 + 低风险自动降级」
>
> **实施者注**：① 文中行号为 2026-09-13 工作区快照，实施时一律按符号/代码模式定位（Grep 关键标识），勿信行号；② 工程铁律（SDK 钉版 + `--no-pub`、`tools/dev.ps1` 验证链、目录分层）见仓库 `CLAUDE.md`/`AGENTS.md`，开工前必读；③ `lib/pages/detail/detail_controller.dart` 近期已引入 `_playSeq`（播放代际号）与 `_switching`（切集编排标志），§5 降级编排必须与其集成，见 §5.2-5。

---

## 1. 根因分析（代码现状盘点）

### 1.1 为什么鸿蒙用户"看不到明显错误"——三条静默链

排查现有代码后确认：**不是没有报错，是报错在 release 包里被系统性丢弃了**。

| # | 静默点 | 位置 | 现状 |
|---|--------|------|------|
| S1 | LogBus 不接管 release 的 debugPrint | `lib/services/log/log_bus.dart:71`（`if (!kReleaseMode)`） | release 下全项目 ~百处 debugPrint（含播放错误）**一条都不进悬浮日志** |
| S2 | MPV 内核日志监听仅 debug 注册 | `lib/plugin/mpv_kernel/mpv_kernel.dart:895`（`if (kDebugMode) stream.log.listen(...)`） | mpv 的 error/fatal 内部日志（解码失败、打开失败等）release 全丢 |
| S3 | Exo 初始化错误仅 debug 打印 | `lib/plugin/player_kernel/exo_kernel.dart:229/246`（`if (kDebugMode) debugPrint('exoPlayer init err: ...')`） | `DataStatus.error` 落地但**无任何原因记录**，UI 只知道失败不知道为何 |
| S4 | `Utils.reportError` 本质是 debugPrint | `lib/plugin/mpv_kernel/utils/mpv_write_guard.dart:89` | 即使 S2 修了，release 下它的输出同样被 S1 丢弃 |
| S5 | 导出日志环境快照太薄 | `lib/services/log/log_exporter.dart` | 有版本/内核/硬解，但**无设备型号、系统版本、ABI、鸿蒙识别、codec 状态** |
| S6 | 竞态守卫静默短路 | `exo_kernel.dart:151/194/262`（`if (_playerCount == 0) return;` / `if (_playerCount == 0 \|\| _vc != vc) { dispose; return false; }`）、`mpv_kernel/mpv_kernel.dart:493/499` 同类守卫 | 播放器已销毁/换绑后异步回调（初始化、重试）回访时**直接 return，零痕迹**——竞态真发生也查无此案 |

> **关于"播放器生命周期竞态"类分析的适用性辨析**（2026-09-12 社群分享）：常见 Flutter 播放器问题归因于「未 init 完成就调方法 / dispose 后异步回调回访 / 重建后 ID 错乱 / 插件快速切集踩坑」，导致 Dart 未捕获异常**崩溃**。我们的场景是**静默转圈**而非崩溃，机理相通但表现形态不同——正因 S1~S6 把异常和竞态全部静默吞掉，本应崩溃/报错的现场在鸿蒙用户侧表现为"无声无息的转圈"。S6 的守卫命中（`_vc != vc`、`_playerCount == 0`）就是这类竞态的实锤出口，当前完全无日志。

结论：S1~S5 全部修复前，任何鸿蒙真机上的排查都是盲人摸象。**本方案第一期先消灭静默链，再谈兼容性修复。**

### 1.2 鸿蒙 4.2 播放失败假设矩阵（待数据验证）

鸿蒙 4.2 是 AOSP 双框架系统（Android 层兼容），理论上 Exo/media_kit 应正常工作。"转圈无画面无声音"且**两个内核都不行**，指向系统层差异而非单内核 bug。按嫌疑度排序：

| 假设 | 机理 | 验证信号（依赖诊断埋点） | 嫌疑 |
|------|------|--------------------------|------|
| H1 硬解 codec 差异 | 鸿蒙 MediaCodec 实现/能力集与原生 Android 有差异（如部分 SoC 的 HEVC/AV1 c2 组件异常），两个内核硬解路径全挂 | 诊断报告：hwdec 状态、`Could not open codec`、首帧超时 + 关软解后恢复 | ★★★ |
| H2 渲染 Surface 差异 | 鸿蒙图形栈对 TextureView/SurfaceView 像素交付时序不同，解码成功但上屏失败 | 有音轨事件、position 在走、`videoParams`/size 事件已到但无首帧回调 | ★★ |
| H3 明文 HTTP 被系统拦截 | 鸿蒙对 cleartext 流量策略更严（networkSecurityConfig 之外的系统级管控） | `Failed to open http://`（非 https）、clearlet 相关错误 | ★★ |
| H4 CDN 对 UA/指纹拦截 | 部分直链 CDN 按 UA/设备指纹风控，鸿蒙 UA 特征被拦 | HTTP 403/412、`Failed to open https://` + 诊断含响应码 | ★★ |
| H5 解码器初始化超时 | 鸿蒙 MediaCodec configure/start 慢或挂起（不报错只是慢），超时后静默 | 首帧 watchdog 超时事件 + 无 error 事件 | ★ |
| H6 TLS 握手差异 | 鸿蒙 BoringSSL/conscrypt 差异导致特定证书链失败 | `SSLException`/`ERR_SSL` 类错误串 | ★ |
| H7 生命周期竞态 | **鸿蒙特异性窗口**：鸿蒙对 AppLifecycle（hidden/paused）的触发时机与原生 Android 存在差异（如退后台/回前台事件更激进或时序不同），拉宽「异步 init 与 dispose/换绑」的竞态窗口——detail_page 的 autoPiP 在 `hidden` 即触发、Exo 异步 `initialize()` 飞行中撞上 `_vc != vc` 守卫被静默丢弃（S6），`DataStatus` 永远停在 loading → 转圈 | `race.abort` 埋点命中；会话 `session.start` 后既无 `init.ok` 也无 `init.error` 就终结；`lifecycle` 事件与 abort 时间关联 | ★★（快速切集/后台返回复现则实锤） |

> H1/H5 的兜底验证不需要真机：一旦自动降级（§4）上线，用户"关软解就好了"本身就是最强定位信号。

---

## 2. 需求与目标

| 编号 | 需求 | 来源 |
|------|------|------|
| R1 | release 包能捕获播放/内核/系统异常，悬浮日志看得见 | 用户拍板：全量接管 + 分级过滤 |
| R2 | 播放链路常驻轻量诊断埋点，一键导出鸿蒙定位所需的完整诊断报告 | 用户拍板：常驻轻量埋点（无感） |
| R3 | 低风险静默自动降级（硬解→软解；跨内核重试），用户无操作成本 | 用户拍板：静默自动降级 |
| R4 | 悬浮日志开关每次打开时，日志窗默认精简模式（用户手动切 pro 后记住） | 用户拍板：每次开开关默认精简 |
| R5 | 全程不劣化现有性能预算（LOGGER-DESIGN §5.1 帧预算） | 工程约束 |

非目标（本期不做）：自动上报到服务端（仍走用户手动分享日志文件）；鸿蒙原生层适配（ArkTS 侧）；落盘持久日志（LOGGER-DESIGN §5.4 仍为 P2）。

---

## 3. 方案 A：release 日志全量接管 + 分级过滤（R1）

### 3.1 LogBus 安装策略改造

`LogBus.install()`（log_bus.dart）去掉 `!kReleaseMode` 硬门，改为**模式化接管**：

```
debug 模式：现状不变（全量接管，原实现转发保 logcat）
release 模式：接管 debugPrint，但采集下限默认抬到 INFO（levelFloor=2）
           → ingestPrint 推断出的 D 级行自然被 _push 的 levelFloor 门挡掉
           → W/E 级（关键词启发：error/exception/failed/失败/异常/警告）照常入缓冲
显式 API（LogBus.log / PlayDiag 埋点）：不受影响，任何模式都收
```

要点：

1. **release 默认 `Pref.logLevel` 语义调整**：storage 现默认 0（全收）。方案引入 `kReleaseMode ? levelFloorRelease = INFO` 的运行时默认，用户在关于页手动调低时尊重用户选择（Pref 只存覆盖值，`-1` 表示跟随默认）。
2. **开销控制**：release 接管后 ingestPrint 对每条 debugPrint 增加一次正则前缀归一 + 级别推断。播放页 debugPrint 频率实测在个位数/秒级，单条 <50µs，且 `_push` 在 levelFloor 之下是 `return` 短路——不构成帧预算压力。悬浮日志开关关闭时 `collecting=false` 整条链路短路（现状已有），零成本。
3. **脱敏照旧**：`redact()` 管道对 URL pwd/token 打码（已有），鸿蒙用户的直链里常带鉴权参数，导出前必须脱敏。

### 3.2 内核错误接入

| 文件 | 改造 |
|------|------|
| `mpv_kernel/mpv_kernel.dart:895` | `stream.log` 监听去掉 `kDebugMode` 门：error/fatal → `LogBus.log(E, 'kernel', ...)`；其余级别 release 下照常 debugPrint（被 3.1 的 D 级过滤兜住） |
| `mpv_kernel/mpv_kernel.dart:527` setDataSource catch | `LogBus.log(E, 'kernel', 'MPV setDataSource 失败: $err', detail: stackTrace)`，不再只 debugPrint |
| `mpv_kernel/mpv_kernel.dart:906` stream.error | 各分支在既有处理外**补一条** `LogBus.log`（W 或 E 按语义），`Utils.reportError` 内部改为转发 `LogBus.log(E, 'kernel', ...)`（S4 消灭） |
| `exo_kernel.dart:229/246` | 两个 catch 补 `LogBus.log(E, 'exo', 'Exo 初始化失败(hint=$hint): $e')`；`DataStatus.error` 时同步记录 URL 类型/容器 hint，供诊断关联 |
| `exo_kernel.dart` _onTick | stall 重试（`_stallTicks>=8` 触发的 HLS 重试）补 `LogBus.log(W, 'exo', ...)`——这是"渐进拉 HLS 文本"假播现场的唯一信号 |

### 3.3 系统异常接入（不新增采集面）

- `FlutterError.onError` 已接入（现状）；补 `PlatformDispatcher.instance.onError`（未捕获的 Dart 异常在 release 的默认行为是只打 logcat）→ `LogBus.log(E, 'crash', ...)`。
- `main.dart` 的 `runZonedGuarded` 若有，同一通道收敛；没有则借此补上。

---

## 4. 方案 B：播放诊断埋点 PlayDiag（R2）

### 4.1 定位与数据面

新增 `lib/services/diag/play_diag.dart`：**独立于 LogBus 的结构化诊断缓冲**，常驻（不依赖悬浮日志开关），记录"播放会话"粒度的事件时间线。

```
PlayDiagSession（一次 setDataSource → 结束/错误/切换 为一个会话）
 ├─ env     环境快照（会话开始时取一次，缓存）
 ├─ events  List<DiagEvent>  // (t 相对会话起点 ms, type, data)
 └─ result  ended | error | degraded | timeout
```

容量与成本：`ListQueue` 上限 20 会话 × 每会话事件上限 64 条，超出环形淘汰最旧会话；事件均为短字符串，总内存 <100KB。写路径纯内存 List.add，无 IO 无广播——**不影响帧预算**。

> **与 Audit.log 的边界**（勿合并、勿重复建设）：`lib/services/log/audit_log.dart` 是**操作审计轨**（A 级、记"用户做了什么"如 play.start/site.switch，只记事实不记内容，开关默认关），走 LogBus 管道；PlayDiag 是**技术诊断轨**（记"播放器内部发生了什么"，结构化时间线，常驻）。两者数据面独立：Audit 继续走 LogBus，PlayDiag 独立缓冲 + 独立导出段落，仅共享 `redact()` 脱敏管道。

### 4.2 环境快照字段（鸿蒙定位的最小充分集）

| 字段 | 来源 | 说明 |
|------|------|------|
| appVersion / buildType | Constants / kDebugMode | 已有 |
| osVersion | `Platform.operatingSystemVersion` | 鸿蒙 4.2 此值通常是 "Android 12"——**不可作为鸿蒙判据** |
| manufacturer / model / display / sdkInt / release | **新增 MethodChannel `com.dsplayer/device_info`** 读 `android.os.Build`（MANUFACTURER/MODEL/DISPLAY/VERSION） | 不引 device_info_plus，30 行原生代码零依赖 |
| isHarmonyOS | `Build.DISPLAY`/`MANUFACTURER` 含 "HarmonyOS"/"HUAWEI"/"HONOR"（MagicOS 另记） | 启发式，写进报告供人判读 |
| abi | `Platform.version` 中的 abi 或 Build.SUPPORTED_ABIS[0] | so 加载问题排查 |
| kernel / hwRender / hwdec | Pref.playerKernel / Pref.hwRender / Pref.hwdecType | 已有 |
| mpvPluginLoaded | KernelPluginManager.mpvLoaded | 插件 dlopen 是否成功（H 假设前置条件） |
| netType | 现有 connectivity_utils | wifi/蜂窝 |

> MethodChannel 仅 Android 注册（MainActivity.kt）；**Windows/桌面端不注册通道**，`manufacturer/model/display/sdkInt/isHarmonyOS` 等字段统一填 `unknown`——诊断报告在桌面自测时也要能正常生成（P2 验收依赖 `DS_SELFTEST=detail`），不许因缺通道抛错阻塞。

### 4.3 播放会话埋点清单

| 事件 type | 触发点 | 数据 | 服务的假设 |
|-----------|--------|------|-----------|
| `session.start` | 两内核 setDataSource 入口 | url 特征（协议/后缀/有无显式容器，**URL 本身脱敏**）、isLive、httpHeaders 键名列表（不记值） | H3/H4 |
| `kernel.load` | KernelFactory.create | 内核名 + 插件加载结果 | H 前置 |
| `container.hint` | Exo `_formatHintOf` / mpv 侧 | hint 值 | 容器推断问题 |
| `init.ok` / `init.error` | initialize / `_createVideoController` 返回或抛错 | 耗时 ms / 错误串全文 | H1/H5 |
| `first.frame` | 首帧回调（Exo: size 事件首次非零；mpv: videoParams/首帧） | 耗时 ms | H2/H5 |
| `stall.retry` | Exo `_stallTicks>=8` HLS 重试、mpv refreshPlayer | 重试序号 | 容器推断 |
| `codec.event` | mpv `stream.log` 中含 codec/vdec/hwdec 关键词的行 | 原文 | H1 |
| `net.error` | stream.error / Exo error 中含 http/tcp/ssl 关键词 | 原文 | H3/H4/H6 |
| `degrade.*` | 降级状态机（§5）触发 | from→to、原因、结果 | 降级效果回归 |
| `race.abort` | **S6 守卫命中点**（`_playerCount == 0` / `_vc != vc` / mpv 侧同类守卫）：守卫从"静默 return"升级为"埋点后 return"，行为不变 | 守卫位置、命中时会话阶段（init 中/重试中）、距今会话起点 ms | H7 实锤专用 |
| `lifecycle` | 会话存续期内 AppLifecycleState 变化 | state 名 + 距会话起点 ms | 与 race.abort 时间关联定位 H7 |
| `session.end` | 正常结束/错误/切换 | result + 总耗时 | 汇总 |

### 4.4 一键诊断报告

`LogExporter.buildContent()` 扩展：环境快照段落换用 §4.2 全字段，末尾追加 `--- 播放诊断（最近 N 会话） ---`，按会话输出时间线（`[+1234ms] first.frame`）。用户在鸿蒙机上点"导出日志→复制/分享"即得到定位所需的完整材料；为方便社群反馈，在关于页日志卡片加一个显式的「生成播放诊断报告」快捷入口（同一内容，强调措辞，引导用户直接转发）。

隐私红线：URL 一律过 `LogBus.redact` + host 保留、query 值打码；httpHeaders 只记键名；报告不含位置/通讯录等敏感权限数据（本就不申请）。

---

## 5. 方案 C：低风险静默自动降级（R3）

### 5.1 降级状态机

```
setDataSource
   │
   ▼
[首帧 watchdog: 12s 无 first.frame 或 init.error]  ←── Exo 已有 4s stall 检测，统一抬到 12s 并两内核对齐
   │
   ├─ 当前 mpv + hwdec≠none ──► D1: 重建 mpv 软解（vc=ff / hwdec=no）→ 成功: 记 degrade.mpv_sw + 会话内记住该源「须软解」
   │                                          └ 失败: 落 D2
   ├─ 当前 exo ──► D2: KernelPluginManager.mpvLoaded?
   │                   ├ 是 → 静默切 mpv 重试同 URL（toast "已切换兼容内核"）
   │                   └ 否 → 显示 ErrorRetry（现状 UI），但文案附诊断提示
   └─ 当前 mpv（软解仍失败）──► D3: 提示切 Exo（不自动，Exo 是本体默认内核，用户可自行切）
```

### 5.2 关键决策

1. **静默降级仅限"同内核软硬解切换"与"Exo→MPV 单向"**：跨内核反向（MPV→Exo）与连续降级不做——Exo 是本体默认内核，用户手选 MPV 说明插件在且偏好明确；连续降级超过 2 次停止，防降级风暴。
2. **会话内降级记忆**：`PlayDiag` 侧缓存 `源特征 → 须软解/须换内核` 映射（LRU 16 条），同一源重进不再踩一遍超时等待；不持久化（不同网络环境结论可能不同）。
3. **降级必埋点**：每次 `degrade.*` 事件带 from/to/原因/结果，鸿蒙用户导出的报告里直接可见"降级救没救回来"——这就是 H1/H5 假设的实锤通道。
4. **watchdog 与现有 stall 检测的关系**：Exo `_stallTicks`（HLS 重试）保留，新增的 12s 首帧 watchdog 是其上位兜底；mpv 侧 `stream.error` 的 refreshPlayer 重试保留，watchdog 只兜"无任何错误事件的静默挂起"。
5. **与宿主切集编排的集成（必做，2026-09-13 detail_controller 已有 `_playSeq`/`_switching` 机制）**：
   - watchdog 启动时捕获当轮 `_playSeq`；**触发降级前先校验 `seq == _playSeq`**——解析窗口内用户已切集/换解析器的，旧轮 watchdog 直接取消，严禁旧轮降级抢占新轮内核（同一类"迟到回调回访"问题，降级自身不能成为新的竞态源）；
   - `playEpisode` 重入（含 `_switching` 置位的新编排）时**取消在飞的 watchdog 定时器**；
   - 降级重试复用宿主既有续播路径（`keepPosition` 快照进度/倍速/播放态），不自行另起 `_startPlay` 编排；
   - 降级重试同样受 §1.1 S6 守卫约束——重试前判活，命中守卫即放弃并埋 `race.abort`。

### 5.3 防御性加固（源自社群竞态分析，行为零变更）

对 §1.1 S6 列出的所有竞态守卫执行统一改造，**只加观测不改行为**：

1. **守卫命中必留痕**：`_playerCount == 0` / `_vc != vc` 等静默 return 全部升级为「记 `race.abort` 埋点 → return」，杜绝"竞态发生查无此案"。
2. **不采纳用户侧规避为产品逻辑**：社群建议的"别快速切视频 / 等加载圈转完"属临时规避，不落为防抖/禁点等交互限制；真正的修复靠 H7 数据定位后收窄竞态窗口（如 init 飞行中的 setDataSource 改为排队而非丢弃——留待 P3 后按数据决定，本期不做）。
3. **watchdog 兜底竞态**：竞态导致 `DataStatus` 卡 loading 时，12s 首帧 watchdog 是最后出口——超时本身也记 `session.end(result: timeout)`，即使 race.abort 漏埋也能暴露"会话无声终结"。

### 5.4 涉及文件

| 文件 | 改动 |
|------|------|
| `lib/services/diag/play_diag.dart` | 新增：会话/事件/环境快照/降级记忆/lifecycle 监听 |
| `android/.../MainActivity.kt` | 新增 device_info MethodChannel（~30 行） |
| `lib/plugin/player_kernel/player_kernel.dart` | 基类加 `firstFrameAt`/`notifyFirstFrame()` 钩子（Exo/mpv 各自触发） |
| `lib/plugin/player_kernel/exo_kernel.dart` | 埋点 + watchdog + D2 |
| `lib/plugin/mpv_kernel/mpv_kernel.dart` | 埋点 + watchdog + D1/D3 |
| `lib/pages/detail/detail_controller.dart`（宿主） | 降级编排放宿主层（架构边界：播放逻辑不进内核基类以下） |

---

## 6. 方案 D：悬浮窗默认精简模式（R4）

### 6.1 语义（用户拍板：每次开开关默认精简）

`LogSettings.setEnabled(true)` 时：

```dart
Pref.logWinMode = 'simple';   // 新增：开关打开 → 强制精简为本次默认
Pref.logWinRect = null;       // 现状已有：几何重置
Pref.logWinPreset = 'mini';   // 现状已有（点按钮以迷你条出现）
```

- 用户手动 `switchMode` 切回专业模式 → `Pref.logWinMode='pro'` 照旧持久化，**同一开关开启会话内**（直到下次关再开）尊重用户选择；
- 关闭开关时现状已重置 preset，补重置 mode → 下次开启恒从精简起步；
- `LogWindowController.ensureLoaded` 已按 `Pref.logWinMode` 恢复，无需改动，只改写入侧。

### 6.2 精简模式对"普通用户一眼看到问题"的适配

现状精简模式 = 顶栏搜索 + 纯列表（抄海阔视界）。微调两点：

1. 精简模式列表默认 `levelMask = I|W|E|A` 不变，但**底色/文字色对 error 行保持高亮**（现状已有 E 级配色，确认精简模式同样生效）；
2. 顶部搜索框 placeholder 换成「搜索日志，或点右上角导出给开发者」——把"导出→发给作者"这个动作在普通用户视野里前置（导出入口精简模式现状是否有？若无，顶栏加 ⋮ 收纳导出菜单）。

---

## 7. 实施步骤（建议顺序）

| 阶段 | 内容 | 交付物 | 验证 |
|------|------|--------|------|
| P1 | §3 release 日志接管（S1~S4 消灭）+ §6 精简模式默认 | LogBus/两内核/LogSettings 改动 | `tools/dev.ps1 analyze` + `tools/dev.ps1 test`；release 包自造错误验证悬浮日志可见 |
| P2 | §4 PlayDiag 埋点 + 诊断报告导出 | play_diag.dart + device_info 通道 + LogExporter 扩展 | Windows 自测 `DS_SELFTEST=detail`；导出报告人工核对字段（含桌面 unknown 降级） |
| P3 | §5 降级状态机 | watchdog + D1/D2/D3 | 单测降级状态机；Windows 模拟首帧超时（假源 URL）验证链路 |
| P4 | 社群灰度 | 发 debug/release 包给鸿蒙反馈用户 | 按 §8 回收报告模板定位 |

P1 独立可发版（立即改善"看不到错误"）；P2 上线后即可向鸿蒙用户收集报告；P3 需要前两阶段的埋点反馈调参（watchdog 12s 是否合适由 P2 数据决定）。

## 8. 验收标准

1. **静默链验收**：release 包内人为制造 Exo 初始化失败 / mpv error → 悬浮日志出现对应 E 级记录，导出内容含完整错误串与 detail。
2. **诊断验收**：拿一份鸿蒙用户导出的诊断报告，能不改代码回答 §1.2 矩阵中每个假设的"成立/排除"；快速切集 10 次 + 退后台再回前台，报告中 race.abort/lifecycle 事件完整、无静默终结的会话（session.start 后无终态）。
3. **降级验收**：模拟硬解失败源 → 自动软解重试成功且 toast 无感；连续失败 2 次后停止降级并落 ErrorRetry。
4. **精简模式验收**：开开关→窗体为精简；手动切专业→关开关→再开→回到精简；开关开启会话内切专业后重进 app 仍专业。
5. **回归**：`flutter analyze` 0 error；`flutter test` 54 用例全绿；新增 play_diag/降级状态机单测；Windows/正常 Android 真机播放无感知差异（无多余 toast/无性能回退）。

## 9. 风险清单

| 风险 | 缓解 |
|------|------|
| release 接管 debugPrint 引入性能抖动（高频日志源） | levelFloor 短路在前；如实测超预算，对已识别高频 tag（pytime/qjs）加黑名单直通丢弃 |
| 诊断报告被用户截图泄露敏感直链 | redact 全覆盖 + 文档明示；导出前 toast 提醒"报告已脱敏" |
| 静默降级掩盖真实 bug（降级救回来 → 用户不报错 → 问题失焦） | degrade 事件强制埋点 + 诊断报告显著位置列降级历史 |
| 鸿蒙启发式识别误判（部分机型 DISPLAY 不含 HarmonyOS 字样） | 识别字段只作判读参考不作逻辑分支；降级策略不依赖 isHarmonyOS，全平台一致 |
| MethodChannel 读 Build 信息在某些深度定制 ROM 异常 | try-catch 全包裹，失败时对应字段填 unknown，不阻塞主流程 |
