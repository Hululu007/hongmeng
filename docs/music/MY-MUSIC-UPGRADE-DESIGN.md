# MY-MUSIC-UPGRADE-DESIGN · 我的音乐升级（背景适配 / 本地音乐 / 直链下载 / 音乐雷达）

> 状态：已实施 ｜ 最后更新：2026-09-30 ｜ 关联代码：lib/pages/music/、lib/services/music/
> 四项需求：①「我的音乐」页面没有像其它页一样透出自定义背景图，补齐背景适配；
> ② 新增**本地音乐播放**能力（扫目录入库、双核可播、进统一队列）；
> ③ 收藏的音频直链增加**下载落盘**能力，默认目录 `/sdcard/dsplayer/music`；
> ④ **音乐雷达**——扫描全盘常用位置发现本地音乐（MediaStore 快路径），勾选导入本地分区。
> 闭环：**下载落盘 / 雷达发现 → 本地分区可见 → 离线可播**。

---

## 一、需求与范围

| # | 需求 | 范围内 | 范围外（明确不做） |
|---|---|---|---|
| 1 | 背景图适配 | 我的音乐页 + 音乐播放页两页 Scaffold/卡片/垫底层接入 `AppBackground` | 不改背景机制本身 |
| 2 | 本地音乐播放 | 目录扫描入库、`file://` 轨道双核播放、我的音乐页「收藏/本地」分区 | 不做 ID3/内嵌封面解析、不做桌面端目录树浏览 |
| 3 | 直链下载落盘 | 收藏直链 → 串行队列下载 → 落盘 + 歌词 .lrc 同写、下载管理 sheet | 不做并发多线程分块下载、不做断点续传（音频文件小，整文件重下即可）、不做系统下载通知 |
| 4 | 音乐雷达 | MediaStore 快路径 + 预设/自定义目录浅扫、来源分组预览勾选导入、LocalMusicService v2 对账（§九） | 不做全盘递归手走、不做加密格式（.mflac/.kgma）解密、不做自动导入（必须勾选确认） |

---

## 二、现状盘点

### 2.1 背景适配断点（需求①根因）

壳子的背景机制（`lib/utils/app_background.dart`）：`GetMaterialApp._builder` 在 Navigator 下铺全局背景层，主题层同步把 `scaffoldBackgroundColor` 透明化（`theme_utils.dart:114`），AppBar 主题自动换半透明玻璃底（`theme_utils.dart:116` appBarTheme 已接 `AppBackground.barColor`）。**页面侧零工作即可透出背景**——前提是不硬编码不透明 Scaffold 背景色。

音乐两页踩了同一类坑：

| 位置 | 现状 | 后果 |
|---|---|---|
| `music_library_page.dart:21` | `backgroundColor: AppColors.bgApp`（不透明纸白/墨夜） | 整页盖死背景层 |
| `music_library_page.dart:133` | `_trackCard` 卡片 `AppColors.bgSurface` 实色 | 背景开了卡片也是白块 |
| `music_player_page.dart:63` | `backgroundColor: AppColors.bgApp` | 整页盖死背景层 |
| `music_player_page.dart:90,99-101` | 无封面分支 `ColoredBox(bgApp)` + 顶部渐隐蒙层 `bgApp` 高 alpha | 无封面时全页实色；有封面时蒙层把透出度压死 |

对照正确姿势（已在仓内多处落地）：`home/profile/live/vod` 用 `backgroundColor: AppBackground.scaffoldColor`，卡片用 `AppBackground.glassSurface(cs.brightness) ?? 实色兜底`（profile_page/changelog_page/search_page/vod_card 同款）。

### 2.2 可复用资产（需求②③）

| 资产 | 位置 | 复用点 |
|---|---|---|
| 音频后缀白名单 `kMusicAudioExt` / `musicAudioExtOf()` | `lib/services/music/music_track.dart` | 本地文件扫描后缀判定直接复用（本地多收 `.ape` 等冷门格式见 §5.6） |
| 轨道模型 `MusicTrack`（url/headers/title/artist/audioExt，可序列化） | 同上 | 本地轨 = `url: file://<path>` 的已解析直链轨道，`pending=null`，**零引擎改动即可进现有播放链** |
| 播放中枢 `MusicController`（队列/循环/挂件/通知栏全链路） | `lib/services/music/music_controller.dart` | 本地轨与收藏轨共用一条队列：通知栏/锁屏/悬浮球/媒体会话**自动工作** |
| 双核 load：`AndroidMusicCore`(just_audio) / `DesktopMusicCore`(media_kit) | `lib/services/music/music_core.dart` | 各加一个 `file://` 分支（§4.2） |
| 串行下载队列范式 | `lib/services/novel_download_service.dart`（并发 1 队列 + 状态派生 + 速度采样） | 下载服务照此模式，规模小得多 |
| HTTP 下载 | `dio ^5.9.1`（已在依赖） | `dio.download(headers:, onReceiveProgress:, cancelToken:)` 一站式 |
| sdcard 写权限 | `lib/services/storage_permission.dart` `ensureCompatible()` | 下载/扫描前统一走它（plugins_page/sub_link_import 同款调用姿势） |
| sdcard 落盘路径范式 | `lib/services/log/log_exporter.dart:149`（`/storage/emulated/0/dsplayer/logs`） | 下载目录同构：`/storage/emulated/0/dsplayer/music` |
| 文件名非法字符净化 | —（仓内无现成，小说导出 buildTxtContent 不改名） | 新增一个纯函数，单测覆盖 |
| DebugAutomation 音乐 action 组 | `lib/services/debug_automation.dart`（`music_*` 9 个 action） | 扩 3 个：下载/本地扫描/分区切换（§7） |

---

## 三、需求①：背景图适配（改法清单）

原则：**只换令牌，不动布局**。两页四处改动，全部有仓内同款范式：

1. `music_library_page.dart`
   - Scaffold：`backgroundColor: AppColors.bgApp` → `AppBackground.scaffoldColor`（未启用背景时为 null 走主题，行为不变）。
   - `_trackCard` 卡片底色：`AppColors.bgSurface` → `AppBackground.glassSurface(cs.brightness) ?? AppColors.bgSurface`；失效描边、阴影逻辑不动（夜场无影描边由 `cardBorder` 令牌已覆盖）。
2. `music_player_page.dart`
   - Scaffold：同上换 `AppBackground.scaffoldColor`。
   - 无封面分支 `ColoredBox(AppColors.bgApp)` → `SizedBox.expand()`（Scaffold 底已透明，透壳子背景层；未启用背景时主题纸白兜底）。
   - 顶部渐隐蒙层三段 alpha：`AppColors.bgApp.withValues(alpha: x)` → `alpha: x * _veilScale`，其中 `_veilScale = AppBackground.enabled ? 0.4 : 1.0`——背景开着时蒙层变薄让图透出来，封面模糊垫底保留（音乐页的氛围封面不与背景图冲突：封面图在上、背景透出主要靠四周留白与蒙层变薄）。

验收口径：外观设置开内置图背景（如 03 暮色暖橙）→ 两页透图、卡片磨砂玻璃；关背景 → 与现状逐像素一致。

---

## 四、需求②：本地音乐播放

### 4.1 数据模型：本地轨 = `file://` 直链轨道

**不加新模型、不加 MusicTrack 字段**。本地文件即一条已解析直链轨道：

```
MusicTrack(
  id: musicTrackId('file:///storage/emulated/0/dsplayer/music/a.mp3'),  // 路径 md5，天然去重
  url: 'file:///storage/emulated/0/dsplayer/music/a.mp3',
  title: 歌名, artist: 歌手（文件名解析）,
  audioExt: 'mp3', siteName: '本地', headers: {}, pending: null,
)
```

- `canFavorite` 对本地轨恒 false 语义不成立（url 非空会误判可收藏）——本地分区列表不渲染收藏交互；播放链路里对 `file://` 轨收藏按钮置灰（tooltip「本地文件无需收藏」）。
- `isLocal` 判定：`url.startsWith('file://')` getter 加在 `MusicTrack` 上（一个 getter，无序列化影响）。

### 4.2 双核 load 分支（各 ~3 行）

- `AndroidMusicCore.load`：`track.url.startsWith('file://')` → `ja.AudioSource.file(path)`（just_audio 官方本地文件通道；headers 为空不传）。
- `DesktopMusicCore.load`：media_kit `Media(path)`（libmpv 原生支持本地路径，剥 `file://` 前缀；setMediaHeader 跳过）。

通知栏封面：本地轨 `cover=null`，`_fetchArt` 现有空判自然跳过，通知栏走 mediaNotif 兜底图标——无需改动。

### 4.3 LocalMusicService（新增 `lib/services/music/local_music_service.dart`）

GetxService，扫描落 Hive + Rx 暴露，风格同 `MusicFavoriteService`：

- **目录**：单一 Pref 键 `musicLocalDir`（§6.1），默认 Android `/storage/emulated/0/dsplayer/music`、桌面 `getApplicationSupportDirectory()/music`。下载目录与扫描目录**同一个键**——闭环的物理基础。
- **`scan()`**：`Directory.list(recursive: false)`（不递归子目录，一期只认平铺）→ 后缀命中 `kMusicAudioExt` → 文件名解析（§4.4）→ 构造轨道 → 与 Hive 盒 `musicLocal`（key=路径 md5）对账（消失文件剔除、新文件写入）→ RxList 按标题排序刷新。扫描前 `StoragePermission.ensureCompatible()`。
- **增量策略（v2 对账模型，雷达引入后收敛，见 §9.6）**：存量条目逐条 `existsSync` 剔除失效（<百条毫秒级）→ 主目录浅扫补录新文件；文件 mtime+size 变化不重扫（音频文件不修改），不做 watcher。
- **UI 消费**：`RxList<MusicTrack> tracks` + `scanning` RxBool + `lastScanAt`。

### 4.4 文件名解析（纯函数，单测覆盖）

`parseLocalMusicName(basename)` → `(title, artist)`：

- `歌手 - 歌名.mp3` → artist=歌手, title=歌名（首个 ` - ` 分割，两侧去空白）；
- `歌名.mp3` → title=歌名, artist='本地音乐'；
- 下划线/点分隔（`歌手_歌名.mp3`）**不做**猜测（误切率高，宁缺毋滥）。

### 4.5 播放入口与 UI

- `MusicController.openFromTracks(List<MusicTrack>, {int startIndex})`：`openFromFavorites` 的泛化版（建队列 + `_playAt`），收藏与本地两分区都调它；`openFromFavorites` 保留为薄壳（现调用点 3 处不动）。
- **我的音乐页顶部分段控件**（原型屏2）：`收藏 | 本地` 两态切换（`RxInt` 页内态即可，不进 Pref）。
  - 收藏分区：现状全保留（清空/长按移出/失效置灰/播放全部/随机）。
  - 本地分区： AppBar 加「扫描」图标；列表行 = 封面兜底色块（无封面）+ 歌名 + 歌手 + `.ext` 徽标；行尾播放钮；空态 = 目录路径说明 + 「扫描」按钮 + 「先去收藏页下载几首」引导。
  - 播放全部/随机按钮对当前分区生效（本地轨零解析，起播即出声）。

---

## 五、需求③：直链下载落盘

### 5.1 MusicDownloadService（新增 `lib/services/music/music_download_service.dart`）

GetxService，串行队列（并发 1，NovelDownloadService 模式裁剪版）：

```
MusicDownloadTask {
  key: track.id（url md5）, title, artist, url, headers, ext,
  status: queued | downloading | done | failed,
  received, total（字节；total<=0 = 未知大小，进度条转圈态）,
  error, cancelToken,
}
final tasks = RxMap<String, MusicDownloadTask>();   // UI 订阅源
```

- **入队** `enqueue(MusicTrack)`：已存在任务（任意态）幂等跳过；`StoragePermission.ensureCompatible()` 失败 toast+return；进 `queued` 尾部，泵启动。
- **执行**：dio `.download(url, savePath, headers: track.headers, onReceiveProgress:, cancelToken:)`——headers 完整透传（防盗链源与播放同权）；失败（含 403）→ `failed` 留错误信息，**不自动重试**（用户点重试，避免死循环烧流量）。
- **落盘**：`<下载目录>/<净化文件名>.<ext>`；`track.lrc` 非空时同写 `<同名>.lrc`（utf8）。
- **完成**：`done`；本地分区下次扫描即见（下载完成后自动触发一次 `LocalMusicService.scan()`，闭环即时成立）。

### 5.2 文件命名与冲突（纯函数，单测覆盖）

`downloadFileName(track)`：

- `artist 非空 → '$artist - $title'`，否则 `title`；非法字符 `\/:*?"<>|` 与控制符 → `_`；尾空白/点去净（Windows 目录语义）。
- **冲突策略：存在即跳过并直接标 done**（同 url md5 幂等层的第二道保险；同名不同源曲目以先到者为准，不造 `(1)` 副本——本地扫描目录干净优先）。
- 重名不同后缀（a.mp3 与 a.flac）天然共存（文件名含 `.ext`）。

### 5.3 下载目录

- Pref 键 `musicLocalDir`（§6.1）与本地扫描同目录。
- 下载/扫描入口处确保目录存在（`create(recursive: true)`）。
- `/sdcard` 与 `/storage/emulated/0` 同一 FUSE 视图，统一用后者（log_exporter 同款，避免两形态并存）。

### 5.4 UI 与入口（原型屏3/4）

入口三处，全部对**已解析音频直链轨**可用（`canFavorite` 同判）：

1. **我的音乐-收藏分区行尾下载图标**（`download_outlined`）：queued/downloading 态变环形进度（`CircularProgressIndicator` + 百分比），done 态变对勾置灰。
2. **播放页 topBar 下载按钮**（收藏心形旁）：当前曲直链可下载；下载中图标带进度环。
3. **下载管理 sheet**（我的音乐 AppBar 下载图标 / 播放页 chips 加「下载」）：queued/downloading/done/failed 四态分组列表，行内进度条 + 取消（下载中）/重试（失败）/清除（完成）。

进度反馈只在 sheet 与行内，**不做系统通知栏**（audio_service 通知通道是媒体会话专用，混用即互相顶掉）。

### 5.5 生命周期与边界

- app 退出：`stopAndClear` 类路径不涉及下载；**下载随进程死**（无前台服务），重启后 queued/downloading 任务按 failed 处理（半截文件删除）——音频文件小、可一键重试，不值得为它加保活。
- 下载中播放同链路互不干扰（dio 独立连接池）。
- 桌面（Windows）：下载/扫描落 appSupport/music，功能全量可用（StoragePermission 在非 Android 恒通过）。

### 5.6 后缀口径

本地扫描与下载落盘都用 `kMusicAudioExt` 白名单。扫描侧**追加容忍** `.ape/.wma` 类冷门格式的问题：白名单是播放判定共用集，扩白名单会把在线源误分流风险引入详情页——**一期不扩**，冷门格式文件不被扫描收录即不可见，属可接受边界（写进拒绝项）。

---

## 六、数据与存储

| 键 | 类型 | 默认 | 说明 |
|---|---|---|---|
| `Pref.musicLocalDir` | String | Android `/storage/emulated/0/dsplayer/music`；桌面 `<appSupport>/music` | 本地扫描目录 = 下载目录（一键双义） |
| Hive `musicLocal` 盒 | key=路径 md5 → track JSON | — | 本地轨缓存（重启免重扫）；目录对账为准，盒可随时重建 |
| `MusicDownloadService.tasks` | 内存 RxMap | — | 会话态，不持久化（done/failed 重启即弃，事实源=目录） |

无新增 setting 迁移、无 schema 破坏（musicFav 盒不动）。

---

## 七、DebugAutomation 与验收

新增 action（`lib/services/debug_automation.dart`，注释区同步登记）：

```
am broadcast -a com.dsplayer.DEBUG --es action music_lib_tab   --es arg local|fav   # 我的音乐切分区
am broadcast -a com.dsplayer.DEBUG --es action local_scan                           # 触发本地扫描（logcat 报条数）
am broadcast -a com.dsplayer.DEBUG --es action music_download  --es arg all|current # 收藏全量下载 / 当前曲下载
am broadcast -a com.dsplayer.DEBUG --es action local_radar                          # 音乐雷达扫描（logcat 报发现/分组/加密计数）
am broadcast -a com.dsplayer.DEBUG --es action local_radar_import --es arg all      # 雷达结果导入（all=全选新发现）
```

验收清单：

1. `flutter analyze` 0 error；`flutter test` 全绿（新增 `test/music_download_test.dart`：文件名净化/冲突跳过/状态派生/`parseLocalMusicName` 四组纯函数用例）。
2. 背景适配：外观开背景图 03 暮色暖橙 → 两页透图卡片磨砂；关背景 → 与现状一致（视觉对照）。
3. 下载闭环（真机）：收藏一首直链歌 → 行尾下载 → sheet 进度 → 完成 → 切「本地」分区扫描即见 → 飞行模式播放本地轨出声 → 通知栏/锁屏控制正常。
4. 歌词：带 lrc 的源下载后 `<同名>.lrc` 落盘，本地播放该轨歌词面板可用（lrc 随本地轨恢复：`scan()` 时同目录同名 .lrc 读入 track.lrc）。
5. 失效路径：断网下载 → failed 不自动重试；下载中杀进程 → 重启无半截文件、无僵尸任务。

---

## 八、实施拆步

| 步 | 内容 | 交付 |
|---|---|---|
| P1 | 需求①背景适配（两页 4 处令牌替换） | 独立提交，可先行验收 |
| P2 | 需求②：MusicTrack.isLocal + 双核 file:// 分支 + openFromTracks + LocalMusicService（含 v2 对账模型）+ 分区 UI + scan 纯函数单测 | 独立提交 |
| P3 | 需求③：MusicDownloadService + 行尾/播放页入口 + 下载管理 sheet + DebugAutomation 三 action + 单测 | 独立提交 |
| P4 | 文档状态推进（本档 → 已实施）+ changelog 登记随下个版本发版 | — |
| P5 | 需求④音乐雷达：MediaStore 引擎 + 预设表 + 雷达 sheet（扫描/结果两态）+ 分组导入 + 过滤纯函数单测（§9.8） | 独立提交，依赖 P2 |

### 拒绝项（防镀金）

- 不做 ID3/FLAC metadata 解析、内嵌封面提取（文件名解析 + MediaStore 元数据够用，tag 解析是独立依赖）。
- 不做断点续传/分块并发（音频 3-10MB 级，整文件下载秒-分钟级）。
- 不做系统下载通知/前台服务（5.5 论证）。
- 不做本地歌单管理（文件夹即歌单）、均衡器、倍速。
- 不递归子目录（平铺约定 + .nomedia 免媒体库重复收录，目录树是文件管理器的事）。
- 不扩 kMusicAudioExt 白名单（5.6）。
- **不做加密格式解密**（.mflac/.mgg/.qmc*/.kgma 密钥体系是独立工程，雷达只计数展示，§9.4）。
- **不做全盘递归手走**（MediaStore 已覆盖常用位置；手走慢、噪声大、耗电，§9.2）。
- **不做雷达自动导入**（必须勾选确认——全盘自动收录会把铃声/录音样例灌进曲库）。
- **雷达不搬运/重命名/复制用户文件**（只登记引用，§9.1）。

### 原型

`docs/music/MY-MUSIC-UPGRADE-PROTOTYPE.html`：屏1 背景适配对照（收藏分区·玻璃卡）／屏2 本地分区（分段控件+扫描）／屏3 下载管理 sheet／屏4 播放页下载入口／屏5 音乐雷达（扫描动画+分组勾选导入）。

---

## 九、需求④：音乐雷达（全盘常用位置发现）

> 雷达 = 把散落在全盘常用位置的本地音频**发现并登记**进本地分区。与需求②③共用
> 同一 Hive 盒（`musicLocal`）与播放链路；UI 上是本地分区的一个入口，不新开页面/tab。

### 9.1 三原则

1. **只登记不搬运**：不复制/移动/重命名用户文件（GB 级不搬，元数据读出即走），轨道 url = 原路径 `file://` 引用。
2. **MediaStore 快路径为主，目录浅扫兜底，不做全盘递归手走**：系统媒体库已索引各音乐 App 下载目录，手走全盘慢且噪声大。
3. **扫描零写入、失败静默降级**：权限缺失的目录提示后跳过，绝不在扫描路径上写任何文件（本应用下载目录除外）。

### 9.2 引擎

**A. MediaStore 快路径（Android 主引擎）**

- `MediaStore.Audio.Media.EXTERNAL_CONTENT_URI` 查询：`IS_MUSIC=1 AND DURATION>=30000 AND _SIZE>=307200`，取 `DATA / TITLE / ARTIST / ALBUM / DURATION / _SIZE`。
- 收益：系统已索引（网易云/QQ音乐/酷狗等下载目录天然在列）+ **ID3 元数据现成**（TITLE/ARTIST/DURATION 直接入轨，免文件名猜测）；毫秒级完成，零 IO 风暴。
- `DATA` 路径 → `file://` 轨道。路径直读前提已实锤：targetSdk 28 + legacy 存储 + 存储三件套（py 插件同款，小米 13/荣耀 16/TV 盒子 Android 11 实测可 listSync 全盘）。
- 实现注：Flutter 侧无 MediaStore Dart API——走**既有 MethodChannel `com.dsplayer/kernel_plugin`** 在 MainActivity 增一个查询方法（返回 `List<Map>`：path/title/artist/durationMs/sizeBytes），零新依赖；勿为此引第三方 media_store 包。
- 权限：`StoragePermission.ensureCompatible()`（复用）；`Android/data|obb` 不受 MediaStore 索引，也不在雷达范围（见拒绝项）。

**B. 目录浅扫兜底**

- 对「启用的预设/自定义目录」走 LocalMusicService 同款 walk（深度 ≤2），补 MediaStore 漏登记的文件（adb push 未触发媒体扫描、.nomedia 目录等）。
- 文件名解析走 §4.4 `parseLocalMusicName`；与 MediaStore 结果按路径 md5 去重。

**C. 桌面（Windows）**

- 无 MediaStore：浅扫 `{home}/Music`、`{home}/Downloads` + 自定义目录（与 Android 共用 walk 代码，桌面冻结条款下的最小实现）。

### 9.3 预设位置表（首版，真机校准后回填）

| 目录 | 来源显示名 | 说明 |
|---|---|---|
| `/storage/emulated/0/Music` | 系统音乐 | 媒体库默认落点 |
| `/storage/emulated/0/Download` | 下载 | 文件管理器/浏览器常用落点 |
| `/storage/emulated/0/netease/cloudmusic/Music` | 网易云音乐 | mp3/flac 明文 |
| `/storage/emulated/0/qqmusic/song` | QQ音乐 | 旧版明文；新版 .mflac 加密 → 只计数 |
| `/storage/emulated/0/kgmusic/download` | 酷狗音乐 | mp3 明文为主；.kgma 加密 → 只计数 |
| `/storage/emulated/0/kuwo/download` | 酷我音乐 | 路径待真机校准 |

预设默认全开、可单关（Pref `musicRadarPresets` 位表）；MediaStore 主引擎下预设主要供**来源分组命名**与浅扫兜底，分组名 = 命中预设表则用显示名，否则用目录名。

### 9.4 过滤与加密格式口径（纯函数，单测覆盖）

- 收录：`kMusicAudioExt` 白名单命中 + `IS_MUSIC=1`；时长 ≥30s、大小 ≥300KB 二次保险（滤铃声/提示音/截断缓存）。
- 加密格式（`.mflac/.mgg/.qmc*/.kgma` 等）：**不收录不可播**，结果页聚合计数「发现 N 个加密格式文件（QQ音乐/酷狗加密，暂不支持）」。
- 与已有库去重：路径 md5 已在 `musicLocal` 盒 → 结果页不显示。

### 9.5 结果预览与导入

- 扫描完成 → 雷达 sheet **结果态**：按来源分组的勾选列表（组头全选/组内行勾选，新发现项默认全选）+ 加密计数聚合行。
- 导入 → 勾选项写入 `musicLocal` 盒（与下载/主目录同库）：`siteName`=来源显示名、`durationMs`=MediaStore 回填、`artist`=元数据 ARTIST（缺则文件名解析兜底）；toast「N 首已入本地分区」。

### 9.6 LocalMusicService v2 对账模型（对 §4.3 的正式修订）

雷达登记的文件散布全盘，主目录不再是唯一事实源，对账从「目录权威」改为**盒权威 + 存活校验**：

1. 存量条目逐条 `existsSync`（<百条毫秒级）→ 失效剔除（雷达轨与下载轨一视同仁）；
2. 主目录（下载目录）浅扫补录新文件（原目录对账逻辑收敛为这一步）；
3. 全盘新发现只经雷达按 §9.5 按需导入（不进常规 scan 路径）。

### 9.7 UI 与入口

- 本地分区 AppBar 加「雷达」图标；本地分区空态 CTA「♪ 音乐雷达找一找」。
- 雷达 sheet 两态（原型屏5）：**扫描态**（雷达扫描动画 + 实时计数「MediaStore 已索引 214 · 新发现 28」）/ **结果态**（分组勾选 + 底部「导入 N 首」主按钮 +「管理扫描位置」行：预设开关 + 自定义目录，file_picker 选目录返回真实路径直读）。
- 扫描在主 isolate 查 MediaStore（毫秒级）+ 浅扫（有界目录数），不做后台 service。

### 9.8 自动化与验收

- DebugAutomation：`local_radar`（触发扫描，logcat 报 发现/分组/加密 计数）、`local_radar_import --es arg all`。
- 单测：雷达过滤纯函数（IS_MUSIC/时长/大小/后缀/加密后缀判定/预设分组命名）。
- 真机：各音乐 App 预置样例文件 → 雷达发现并正确分组 → 导入 → 本地分区播放（飞行模式）→ 删除源文件后扫描出库；加密文件只计数不收录；analyze/test 全绿。
