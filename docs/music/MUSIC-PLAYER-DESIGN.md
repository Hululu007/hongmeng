# MUSIC-PLAYER-DESIGN · 音乐播放器设计（悬浮球 / 通知栏 / 锁屏 / 我的音乐）

> 状态：已实施 ｜ 最后更新：2026-09-25 ｜ 关联版本：v0.3.5 ｜ 关联代码：lib/services/music/
> 目标：在 DsPlayer 内落地一个**对标主流音乐 App**（网易云 / QQ 音乐 / 汽水音乐）的专业音乐播放器：
> 开关开启后详情页选集起播自动进入音乐播放器（整季懒解析入队）、列表循环/选歌/拖动进度、音乐旋转特效悬浮球、
> 系统通知栏媒体卡片、锁屏播放组件（MediaSession）、耳机线控/蓝牙控键、
> 「我的音乐」收藏（只收点播详情页**播放选集后解析出的音频直链**）。

---

## 一、对标功能矩阵（需求 → 主流参照）

| 能力 | 主流参照 | 本项目落地方式 |
|---|---|---|
| 旋转唱片播放页 | 网易云/QQ 音乐黑胶唱片 | 自设计 `RotatingDisc`（海报圆形裁切 + 匀速旋转，暂停减速停转） |
| 悬浮球/迷你条 | 汽水音乐悬浮球、网易云底部迷你条 | 全局 Overlay 悬浮球（旋转唱片微缩版，拖动吸边，单击展开迷你条/双击进播放页） |
| 系统通知栏 | 全行业标配（MediaStyle） | `audio_service` MediaItem → Android MediaStyle 通知（上一首/播放暂停/下一首/关闭 + 大封面 + 进度条） |
| 锁屏播放组件 | 全行业标配（MediaSession） | `audio_service` 系统媒体会话：锁屏封面/标题/拖进度/控键，免自绘 |
| 耳机线控/蓝牙 | 全行业标配 | audio_service media button 事件（play/pause/next/prev） |
| 播放列表+循环 | 列表循环/单曲循环/随机/顺序 | 复用 `PlayRepeatMode` 语义 + shuffle（队列换曲走系统会话，锁屏切歌可用） |
| 我的音乐/收藏 | 网易云「我喜欢的音乐」 | Hive 收藏盒，**只收音频直链**（判定见 §六） |
| 歌词 | 网易云逐行歌词 | P2：T4 源无歌词协议，降级为「音频信息面板」；不做伪歌词 |

**明确不做**：本地音乐文件扫描（不是文件管理器）、在线歌单/推荐（T4 无此协议）、桌面歌词、均衡器、云同步。见 §九。

---

## 二、现状盘点（可复用资产）

| 资产 | 位置 | 复用点 |
|---|---|---|
| 纯音频判定 `isAudioTrack` | `exo_kernel.dart` / `mpv_kernel/mpv_kernel.dart` | 播放区识别 music 源已实现，悬浮球/播放页入口以此为信号 |
| 循环模式 `PlayRepeatMode` | `models/common/play_repeat_mode.dart` | stop/sequence/listLoop/oneLoop 四档语义直接复用 |
| 解析链 `play_resolver` / `parse_manager` / `sniffer` / `applyProxy` | `services/t4/` | 选集 → 直链的完整管线；音乐只消费其 `type=direct` 音频产物 |
| 后台保活桥 `BackgroundPlay` | `services/background_play.dart` + 原生前台服务 | 已有前台服务通道；音乐方案落地后此开关由音乐服务收编 |
| 音频焦点 `audio_session` | pubspec 已依赖 | 音乐会话配置 `music()`（通知栏/锁屏需要的前置） |
| 悬浮按钮基建（拖动/吸边/角标） | LOGGER-DESIGN 悬浮日志按钮 | 悬浮球手势与吸边实现直接参照 |
| 收藏/历史 Hive 模式 | `favorite_service` / `history_service` | 「我的音乐」存储与卡片布局同构 |
| DebugAutomation 语义 action | `services/debug_automation.dart` | 音乐页/悬浮球登记自动化 action 供真机验收 |
| 进度记忆/自动连播状态机 | `detail_controller.dart` | 队列推进与历史落库逻辑参照 |

> ROADMAP「已知延后项」中的 **audio_service 后台播放** 由本文档正式收编为音乐方案的一部分。

---

## 三、选型对比与结论

| 方案 | 构成 | 优点 | 缺点 | 结论 |
|---|---|---|---|---|
| **A. audio_service + just_audio（后台 isolate）** |系统集成层 `audio_service` + 纯音频引擎 `just_audio`（media3 Exo 内核） | 通知栏/锁屏/线控/蓝牙/焦点/队列**全套系统级集成开箱即用**，Flutter 音乐 App 事实标准；just_audio 与 video_player 同源 Exo，体积增量小；播放与 UI isolate 分离，后台稳定 | 引入第二个播放引擎；audio_service 不支持 Windows | ✅ **Android 主路线** |
| B. 复用双内核 + 自研原生 MediaSession 通知 | 扩展现有 `BackgroundPlay` 原生服务手写 MediaSessionCompat + MediaStyle | 零新依赖 | 通知/锁屏/队列/线控/焦点的原生工作量大且易碎（Android 各版本行为差异）；重复造轮子 | ❌ |
| C. media_kit 复用 + audio_service | media_kit 跑音频 | 引擎统一 | media_kit 无法进 audio_service 后台 isolate（native event loop/单例冲突）；mpv 跑纯音频过重 | ❌ |

**定稿：方案 A（Android）+ Windows 降级**。

- **Android**：`audio_service` 托管后台音频任务，`just_audio` 播放；UI isolate 只做命令与状态订阅。
- **Windows（冻结项，只保底）**：`MusicPlayerCore` 抽象双实现——Windows 用 `media_kit` 在主 isolate 直接驱动（可后台出声、应用内控制完整），**无**系统通知栏/锁屏集成（audio_service 无 Windows 支持），不做 shim。
- 解析链产物（直链 + headers + 标题/封面）在 UI isolate 解析完成后以**纯数据 `MusicTrack`** 移交音频 isolate——isolate 不共享内存，靠消息传递即可，协议上无障碍。
- 体积门禁：`just_audio`（media3 Exo）+ `audio_service` 预估 +1.5~2.5MB，当前 arm64 11.4MB，距 21MB 门禁余量充足；出包时按 docs/RELEASE.md §三实测回填。

依赖清单（钉版本入 pubspec，遵守仓库「git 依赖钉 commit」纪律）：

```yaml
audio_service: ^0.18.x      # 系统媒体会话/通知/锁屏/线控
just_audio: ^0.10.x         # Android 纯音频引擎（media3 Exo）
```

---

## 四、架构设计

```
┌─ UI isolate ────────────────────────────────────────────────┐
│  pages/music/                    pages/settings/（开关）      │
│  ├ music_player_page  全屏播放页   ├ 播放器分组「音乐播放器」   │
│  ├ widgets/rotating_disc         ├ 起播自动分流（开=音乐接管） │
│  ├ widgets/queue_sheet  播放列表  └ 播放成功回调 → 可收藏信号   │
│  ├ widgets/queue_sheet  播放列表  └ 播放成功回调 → 可收藏信号   │
│  └ music_overlay_host 迷你条+悬浮球挂件（全局 Overlay）        │
│         │ GetxService 命令/状态                              │
│  services/music/                                            │
│  ├ music_controller    状态中枢（队列/索引/模式/播放态 Rx）    │
│  ├ music_core.dart     抽象 + Android/Windows 双实现         │
│  ├ music_media_handler audio_service BaseAudioHandler        │
│  └ music_favorite_service  「我的音乐」Hive 收藏              │
└──────────────┬──────────────────────────────────────────────┘
               │ 纯数据移交（MusicTrack: url+headers+元数据）
┌─ audio isolate（audio_service 托管，Android）────────────────┐
│  just_audio 播放 · 队列 ConcatenatingAudioSource · 循环/随机  │
│  MediaItem → 通知栏 MediaStyle / 锁屏 MediaSession / 线控     │
└─────────────────────────────────────────────────────────────┘
```

### 模块分层（新文件清单）

| 文件 | 职责 |
|---|---|
| `lib/services/music/music_track.dart` | 音乐轨道模型（§五） |
| `lib/services/music/music_controller.dart` | GetxService 状态中枢：队列/当前索引/循环模式/播放态/悬浮球显隐 Rx；对外唯一门面 |
| `lib/services/music/music_core.dart` | 抽象核心 `play/pause/seek/skip/setQueue/setRepeat`；`AndroidMusicCore`（audio_service+just_audio）/ `DesktopMusicCore`（media_kit 主 isolate） |
| `lib/services/music/music_media_handler.dart` | `BaseAudioHandler`：MediaItem/queue/playbackState 发布，系统控键回调转发 MusicController |
| `lib/services/music/music_favorite_service.dart` | 「我的音乐」Hive 收藏：增删查、去重（url md5）、排序、批量导入 |
| `lib/pages/music/music_player_page.dart` | 全屏播放页（夜场沉浸：封面模糊背景） |
| `lib/pages/music/widgets/rotating_disc.dart` | 旋转唱片：`AnimationController` 匀速旋转，暂停 `animateTo` 减速停转（主流手感） |
| `lib/pages/music/widgets/queue_sheet.dart` | 播放列表面板：选集列表/当前高亮/点选跳播/循环模式切换/清空/收藏本列表 |
| `lib/pages/music/music_overlay_host.dart` | 音乐挂件宿主：迷你条（微缩旋转封面 + 标题 + 播放暂停/下一首）+ 悬浮球（可拖动吸边、播放中旋转、单击展开/收起迷你条）全局 Overlay 挂载（形态详见 MUSIC-BALL-FUSION-DESIGN） |

### 设置开关与起播自动分流（核心交互闭环，详情页零改动）

**设计原则：不给详情页增加任何「音乐模式/合入播放列表」入口**——是否用专业音乐播放器听歌是用户级偏好，由**设置 → 播放器分组「音乐播放器」开关**（`Pref.musicPlayerEnabled`，**默认关**）决定，开启后即为标准默认行为。

| 开关态 | 详情页选集起播行为 |
|---|---|
| **关（默认）** | 完全走现有链路：Exo/MPV 视频内核播放，纯音频源维持现状（黑屏由海报封面盖住，`isAudioTrack` 逻辑不动），收藏/悬浮球/播放列表全部不介入 |
| **开** | `DetailController` 起播流程在 resolver 产出后**自动分流**：判定本集为音频直链（后缀白名单）或内核 `isAudioTrack` → 交给 `MusicController.openFromDetail(site, vod, episodes, startIndex)` 接管——整季选集**懒解析入队**（播到才 resolve，防请求风暴），列表循环/选歌/收藏/通知栏/锁屏全部生效，详情页仅展示「播放中」状态，无任何新增按钮 |

分流判定收口在 `DetailController` 单点（`_playResolved` 产物分叉处），禁止散落到选集面板/列表入口打补丁（仓库共享层纪律）：

1. 产物 `type=direct` 且后缀命中音频白名单 → 音乐接管；
2. 产物为嗅探/解析（m3u8 等）但内核起播后 2s `isAudioTrack` 判真 → 也可音乐接管（P1，与纯音频封面实验共用判定）；
3. 非音频 → 照旧视频播放，互不干扰。

**收藏信号**：`DetailController` 播放成功回调携带 `T4PlayResult`——`type=direct` 且直链后缀命中音频白名单（§六）时，播放页/迷你条出现「收藏」可用态（开关关闭时无音乐 UI，自然无收藏入口）。

**列表循环/选歌**：队列播完按 `PlayRepeatMode` 推进（复用语义），点选/拖动/线控切歌全部经系统媒体会话（锁屏切歌一致）。

**互斥**：音乐播放与视频播放共用音频焦点；详情页起播视频时 `MusicController.pauseForVideo()`（焦点自然让渡），返回音乐不自动恢复（与主流行为一致）。

**开关切换时机**：设置页切换后即时生效于**下一次起播**，不打断当前播放；开关关闭不影响已在播放的音乐队列退出（退出播放页/清空队列才停）。

---

## 五、数据模型

```dart
/// 音乐轨道（解析产物纯数据，可跨 isolate 传递）
class MusicTrack {
  final String id;            // url md5（去重键）
  final String url;           // 音频直链（已过 applyProxy/UA headers 处理链）
  final Map<String, String> headers;
  final String title;         // 选集名 → 歌名
  final String artist;        // vod 名 / 源名（备注语义）
  final String? cover;        // 详情页海报
  final Duration? duration;   // 实解析后回填
  final String? vodKey;       // 'siteKey:vodId'（回跳详情页）
  final int? episodeIndex;    // 源选集序
  final String audioExt;      // mp3/aac/m4a/... （白名单命中时的后缀）
  final DateTime addedAt;
}

/// 「我的音乐」Hive 盒：MusicFavoriteBox
/// key = track.id（url md5，天然去重）；value = MusicTrack 序列化
/// 盒级索引字段：addedAt 倒序展示；title/artist 模糊搜索内存过滤即可（量级 <千）
```

---

## 六、「我的音乐」收藏判定规则（用户明确口径）

**只收藏「点播详情页播放选集后」解析出的音乐直链**，判定链（与 `DetailController` 播放成功回调同源）：

1. 播放链路走完 resolver/嗅探，产物 `T4PlayResult.type == direct`（嗅探出的 m3u8/网页一律**不收**）；
2. 直链 URL 取 `path`（剥 query）小写后缀 ∈ 白名单：
   `{mp3, aac, m4a, mp4(a), flac, wav, ogg, opus, wma}`——常用音频后缀；
3. 两者同时命中 → 播放器出现可用「收藏到我的音乐」，未命中置灰（不做静默降级，让用户知道为何不能收）；
4. 收藏写入完整 `MusicTrack`（含 headers——**直链直连需要 Referer/UA 的源，收藏后离线重播不失效**的关键）；
5. 「我的音乐」页支持：播放全部 / 单曲删除 / 源名标签 / 失效检测（起播 404 置灰标记，不自动删除）。

---

## 七、UI 设计规范（对齐「放映手册」双轨令牌）

- **悬浮球**：56dp 圆形旋转唱片（微缩封面 + 中心孔 + 金色唱针装饰线），播放中 8s/圈匀速，暂停减速停转；未播放态 40% 透明度；拖动吸左右边（参照悬浮日志按钮）；悬浮于全局路由层，视频全屏播放页内自动隐藏（避免遮挡控制栏）。
- **全屏播放页**：夜场沉浸式（`bgApp` 夜场底 + 封面高斯模糊垫底 + 顶部渐隐），核心区大旋转唱片（对齐网易云黑胶：唱片纹理圈 + 海报圆心 + 高光），下方标题/来源/进度条/控制排（循环模式 · 上一首 · 播放暂停 · 下一首 · 收藏），收藏点亮 `gold` 暗金；日场按日场令牌出浅色变体（令牌双轨制直接生效，勿硬编码暗色——PHASE3 实锤纪律）。
- **播放列表面板**：底部抽屉（`bgSurface` 卡片），当前曲目朱红高亮 + 右侧均衡器动效条（播放中），长按出「移出列表/跳转详情页」。
- **通知栏/锁屏**：系统渲染不自绘；MediaItem 规范——`title=歌名 / artist=剧名·源名 / album=DsPlayer / artUri=海报缓存文件路径`（网络图需先落本地缓存文件，系统通知不拉网络图）。
- **设置页（播放器分组）**：新增「音乐播放器」开关（**默认关**，关=详情页选集照旧 Exo/MPV 视频内核播放；开=音频起播自动进音乐播放器）+ 悬浮球开关（默认开）/ 迷你条开关（默认开）/「我的音乐」管理入口；详情页自身零新增 UI。

交互原型见：[MUSIC-PLAYER-PROTOTYPE.html](MUSIC-PLAYER-PROTOTYPE.html)（**日场亮色版**，五屏可切换：详情页+悬浮球 → 全屏播放页 → 播放列表 → 我的音乐 → 通知栏/锁屏模拟；夜场变体按夜场令牌同构翻制——亮色用纯白卡片柔影、暗色改描边无影，遵守 PHASE3 双轨纪律）。

> **挂件形态升级**：悬浮球/迷你条的融合定稿（取消常驻迷你条 → 单击球原地整行 morph 成条 + 灵动岛三层适配）见补充篇 [MUSIC-BALL-FUSION-DESIGN.md](MUSIC-BALL-FUSION-DESIGN.md)（原型 [MUSIC-BALL-FUSION-PROTOTYPE.html](MUSIC-BALL-FUSION-PROTOTYPE.html)），定稿后挂件章节以该篇为准。

---

## 八、Android 配置与注意

- `AndroidManifest.xml`：`FOREGROUND_SERVICE` + `FOREGROUND_SERVICE_MEDIA_PLAYBACK`（API34+ 编译项，targetSdk 28 下不强制但声明无害）+ `POST_NOTIFICATIONS`（Android 13+ 通知权限）+ audio_service 所需 service/receiver 声明；
- 通知权限兜底（2026-09-25，荣耀 Android 16 无通知栏排查）：targetSdk 28 的一次性系统授权框点拒后永不重弹，且 MagicOS 等国产 ROM 对媒体通知的 AOSP 豁免未必放行——`MediaNotif`（`lib/services/music/media_notif.dart`）在 `_publishTrack` 咽喉点经原生通道 `com.dsplayer/media_notif`（MainActivity 注册）探测/申请，每次安装只主动弹一次（`Pref.musicNotifAsked`），已拒场景每会话 toast 一次指路系统设置；诊断看 `action dump` 的 `musicMedia:` 行（handlerAttached / notifEnabled / notifAsked）；
- 通知渠道：`androidNotificationChannelName: '音乐播放'`，`androidStopForegroundOnPause: true`；
  > **实施修订（2026-09-12 实测）**：实际落地 `ongoing:false + stopForegroundOnPause:false`——
  > 原组合暂停即 stopForeground → 进程冻结 → 通知按钮冻结旧态/控键失效（模拟器实锤），
  > 且 audio_service 包 assert 禁止 ongoing=true 与 stopForeground=false 并存，详见 §九 验收记录。
- 通知封面：海报先经 `image_cache` 落本地文件，MediaItem 用 `file://` artUri；
- 音频焦点：`audio_session` 配置 `music()`；耳机拔出（becomingNoisy）自动暂停；
- targetSdk 28 实锤注意：锁屏控键在 API ≤28 走 MediaStyle 通知 + session token（audio_service 自动处理），无需额外分支；
- DebugAutomation 新增 action：`music_open / music_play_pause / music_next / music_queue_show / music_fav_toggle / music_ball_toggle`。

---

## 九、实施清单与验收

**P0（闭环最小可用）**
- [x] 依赖引入 + audio_service manifest 接线 + `MusicTrack` 模型（2026-09-12：audio_service 0.18.19 / just_audio 0.10.6 钉版本；Manifest 补 AudioService/MediaButtonReceiver 声明 + MainActivity 改继承 AudioServiceActivity；`AudioService.init` 在 main() runApp 前 try-catch 兜底）
- [x] `MusicController` + `AndroidMusicCore`（audio_service+just_audio）+ `DesktopMusicCore`（media_kit 降级）（实测：Android just_audio 播放/进度/时长/错误事件全通；桌面 core 编译通过待日常使用观察）
- [x] 设置→播放器「音乐播放器」开关（默认关）+ `DetailController` 单点起播分流（开=音频直链/纯音频自动进音乐队列，懒解析队列）→ 播放/切歌/循环四档（实测：开=音乐源起播自动接管整季入队（DS音乐·网易云歌单 26 轨）；关=详情页照旧 Exo 内核零接管；**补充实锤**：音乐源产物为 php 中转直链（kg.php?type=mp3 等）常态不命中后缀白名单，已按设计意图补 `_isMusicSite`（`类型`字段/源名 [听] 标签）免后缀门禁分流，非音乐源仍严格白名单防误分流）
- [x] 全屏播放页（旋转唱片 + 进度 + 控制排）+ 播放列表面板（实测：黑胶唱片/唱针/封面模糊垫底/双轨令牌/队列高亮与 .mp3 徽标全部落地；3 处零依赖 Obx（读非 Rx `current`）触发 GetX improper use 红屏，已改读 `queue[index]` Rx 链修复）
- [x] 收藏判定链 + 「我的音乐」Hive 收藏/列表/播放（实测：音频直链点亮暗金收藏，url md5 去重，headers 完整保留；我的音乐页 播放全部/随机/源名标签/失效置灰）

**P1（专业化补齐）**
- [x] 悬浮球（拖动吸边/旋转特效/全局显隐规则）+ 迷你条（实测：暂停 40% 降透明、播放中旋转、视频全屏隐藏、播放页隐藏；**显隐语义修正**：只跟队列活跃走不随总开关消失——开关关后已播队列仍可控制；详情页/列表页常驻验证通过）
- [x] 通知栏/锁屏实测（MediaStyle 大封面/进度/线控/蓝牙控键/耳机拔出暂停）（模拟器实测：MediaStyle 通知标题/副标题/上下首/播放暂停/停止 + 态切换即时刷新（修复：暂停发布被 1s 节流吞掉，态切换改 force 发布）；**锁屏卡片/线控/蓝牙/耳机拔出待真机补验**——K60 Ultra 验收时离线，becomingNoisy 监听已实装）
- [x] 收藏曲目 headers 保留与失效检测（headers 随轨道 JSON 完整保留（单测覆盖）；起播失败 markBroken 置灰不自动删除（单测覆盖））
- [x] 设置→播放器分组（音乐播放器开关/悬浮球/迷你条/我的音乐入口）+ DebugAutomation actions（`music_open/play_pause/next/prev/queue_show/fav_toggle/ball_toggle/sw_toggle` + 验收工具 `music_url`（直链注入）/`lock`（童锁旁路）已登记；模拟器全 action 驱动验证通过）
- [x] 单测：music_track 判定（后缀白名单/去重）、队列推进（四档循环+跳过失效轨）、收藏服务增删查（3 文件 32 用例全绿；另修 hive_ce `clear()` 非同步坑——收藏服务写操作统一 await 后再 _load）

**P2（观察后按需）**
- [ ] 音频信息面板（码率/格式/headers 展示）、播放历史入 history_service（kind=music）
- [ ] 收藏批量操作/导出

**验收门禁**：`flutter analyze` 0 error · `flutter test` 全绿（新增 ≥3 测试文件）· 真机：**开关双态回归**——关：详情页选集音乐照旧 Exo/MPV 播放零行为变化；开：选集起播→音乐播放器接管→列表循环/锁屏切歌/通知栏控键/悬浮球拖动/收藏→「我的音乐」重播全通 · 出包体积实测回填 ROADMAP。

### 验收记录（2026-09-12，模拟器热重载会话 + DebugAutomation 驱动）

质量门禁：`flutter analyze` 0 issue · `flutter test` 386 过 / 3 失败（全部存量环境性：action_live 基线即失败、t4_integration 需本地 drpyS :5757）· 新增 music_track/queue/favorite 3 文件 32 用例全绿。

| 项 | 结果 | 证据/备注 |
|---|---|---|
| 开=音乐源起播自动接管（整季懒解析入队） | ✅ | DS音乐[听]·网易云歌单 26 轨入队 idx 定位起播集（dump `active=true queue=26`） |
| 开=音频直链白名单分流（非音乐源） | ✅ | 注入 mp3 直链单轨（`music_url`）直接接管并可收藏 |
| 关=详情页照旧 Exo 内核零接管 | ✅ | sw=false 起播 `route=/detail dataStatus=error`（源侧第三方解析接口故障，非接管路径）音乐队列不中断 |
| 音乐播放页（唱片/唱针/进度/控制排/chips） | ✅ | tmp/ds_shot7.png、tmp/ds_shot8.png（进度 1:17/-4:56、时长 6:12 回填） |
| 播放列表面板（高亮/eq/.mp3 徽标/循环 chip） | ✅ | tmp/ds_shot9.png（当前播放 1/1） |
| 收藏判定链（暗金点亮/置灰）+「我的音乐」 | ✅ | tmp/ds_shot10.png（共 1 首/播放全部/随机/源名标签/.mp3 徽标） |
| 悬浮球（吸边/旋转/暂停 40% 降透明/播放页隐藏） | ✅ | 模拟器：tmp/ds_shot10.png（实心）vs tmp/overlay_zoom.png（40% 降透明）；实拖 跟手→远边不吸→近左缘吸（tmp/drag_*.png）→重启后落在持久化位（tmp/drag_persist2.png）。**真机 K60 Ultra 实拖**（dpr 2.75 换算核验）：跟手 → 距缘 43.7 逻辑不吸（阈值 40 正确）→ 贴右缘吸附（tmp/dev_drag_zoom.png / tmp/dev_snap_zoom.png）→ 位置持久化生效 |
| 迷你条（微缩唱片/标题/播放暂停/下一首/朱红进度线） | ✅ | tmp/ds_shot10.png、tmp/overlay_zoom.png |
| 通知栏 MediaStyle（标题/上下首/播放暂停/停止/进度） | ✅ | 模拟器 tmp/notif_zoom.png（节流吞发布实锤已修，force 发布）；**真机 K60 Ultra**：MediaStyle 大卡 + 进度条（00:47/06:12）+ 暂停/恢复实点生效 + 按钮态实时刷新（tmp/dev_notif_zoom.png 播放中 / tmp/dev_paused_zoom.png 暂停显 ▶）；退后台控键闭环、杀 App（force-stop）通知随之消失（tmp/killed_notif_zoom.png，同进程架构预期） |
| 视频互斥 pauseForVideo（起播让渡/返回不恢复） | ✅ | 视频详情起播后音乐 `state=paused pos` 停住不自动恢复 |
| 懒解析占位→实解析回填/非音频置灰跳过 | ✅ | 队列 26 轨占位；解析失败置灰自动跳过 + 连续失败整轮护栏停止（回填逻辑单测覆盖） |
| 音乐源 php 中转直链分流（设计补充） | ✅ | kg.php/wy.php 类产物后缀不命中白名单，`_isMusicSite` 免门禁接管 |
| 物理耳机拔出暂停/蓝牙·耳机线控 | ⏳ 物理项待随手验 | AUDIO_BECOMING_NOISY 为受保护广播（shell 发送 SecurityException 实锤）无法 adb 模拟；`input keyevent` MEDIA_* 键不路由 media session、MIUI 无 `media` shell 命令——物理耳机/蓝牙设备验证（代码链路已实装：audio_session becomingNoisyEventStream→core.pause；MediaButtonReceiver manifest 注册 + handler 转发，与已验证的通知栏控键同源） |
| 锁屏 MediaSession 卡片/封面/控键（真机） | ✅ | K60 Ultra 实测 2026-09-12：锁屏白玻璃媒体卡（标题/副标题/进度 01:28/05:53/上一首·暂停·下一首/❤）；无封面轨道显系统默认唱片，注入封面图后锁屏卡自动取封面染色（tmp/dev_lock2_small.png / tmp/dev_lock_cover2_zoom.png）；锁屏卡暂停控键实点生效（state=paused） |

已知限制（如实记录）：① DS音乐源的第三方解析接口（haitangw.cc / 175.27.166.236）验收期间故障（404/JSON error），歌单内懒解析全失败走置灰跳过护栏停止——接口恢复后整季播放自然可用；② php 中转类轨道 `audioExt=''` 不可收藏（严格遵循 §六 白名单判定链），直链类（mp3/m4a 等）正常收藏；③ 通知配置偏离设计 §八（ongoing:true+stopForegroundOnPause:true → false/false）：原组合暂停即进程冻结致通知控键失效（模拟器实锤），且包 assert 禁止 ongoing=true 与 stopForeground=false 并存——代价是通知可被用户滑除（等价主动关闭，状态变化自动重建），§八 已加实施修订批注；④ 真机验收 2026-09-12 晚 K60 Ultra（测试手机，192.0.2.13 无线 TLS adb）完成：通知栏/锁屏/悬浮球/开关双态全通，物理耳机拔出与蓝牙线控为物理项待随手验（见上表）。

## 十、不做清单

本地文件扫描 · 在线歌单/歌词协议 · 桌面歌词 · 均衡器/音效 · 云同步 · Windows 系统媒体集成（冻结）· iOS（未入交付矩阵）。
