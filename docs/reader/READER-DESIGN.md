# docs/reader/READER-DESIGN.md — 小说阅读器 / 漫画阅读器 / 书架（阶段 D 内容形态扩展）

> 状态：已实施 ｜ 最后更新：2026-10-17
> 协议基准：DrPlayer（`<DrPlayer>`，Vue 3 Web 应用——**仅作协议行为与 UX 基准，不搬代码**）+ 标杆源实测。
> 标杆源：小说 =「阅读助手[书]」、漫画 =「漫画大全[画]」（drpyS 全功能数据已确认正常）。

---

## 一、协议规格（调研实测结论）

### 1.1 novel://（小说）

**出现位置**：`ac=play` 响应的 `url` 字段，`parse: 0`（direct）分支下。

**格式**：

```
novel://{"title":"第1章 xxx","content":"正文第一段\n正文第二段\n..."}
```

- `novel://` 后**直接跟 JSON 字符串**（非 URL 编码），整章正文一次性内联，无二次请求。
- 标杆源「阅读助手[书]」源端已完成正文 AES 解密（`decodeContent`），壳子拿到的就是明文。
- `content` 以 `\n` 分段，每行一段。
- 集列表即章节表：`vod_play_url` 为 `章节名$bookId@@chapterId@@章节名#...`，**「一集」=「一章」**；翻章 = 取下一集地址再调一次 play。

**解析算法（含兼容）**：

```dart
/// 去 'novel://' 前缀 → 直接 jsonDecode；
/// 失败（FormatException）→ 尝试 Uri.decodeFull 后再 decode（兼容 URL 编码形态）；
/// 再失败 → 抛协议异常走通用错误提示。
/// 成功后校验 title/content 字段存在，content 允许为空串（渲染空态）。
```

> DrPlayer 内部对是否 decodeURIComponent 存在两处不一致（BookReader 直接 parse / downloadService 先 decode），我方**统一为「先直接 parse、失败再 decode」的宽松序**，兼容两种源。

### 1.2 pics://（漫画）

**格式**：

```
pics://https://img.example.com/001.jpg&&https://img.example.com/002.jpg&&...
```

- 整话图片 URL 用 `&&` 拼接**一次性下发**，无分页 API、无懒加载接口。
- 解析：去前缀 → `split('&&')` → 逐项 trim/去空。
- **防盗链**：单张图片 URL 可能携带 T4 约定的 `@Header=...` 尾缀（逐张过 `parseT4PicUrl()`）；play 响应的 `headers|header` 字段同样作为图片加载请求头（与视频直链同语义）。
- 风险：图片 URL 自身含 `&&` 的源会解析错误——概率极低，撞到先补 `docs/SOURCE-COMPAT.md` 再处理。

### 1.3 与现有链路的关系

两协议与视频共用同一 `ac=play` 接口、同一 `T4Episode`（`name$url`）章节表、同一线路（`vod_play_from`）模型。**新增的只是 play 结果 url 的两种自定义 scheme**，不新增 T4 接口、不新增请求参数。

---

## 二、需求决议（2026-09-07 问答定稿）

| # | 议题 | 决议 |
|---|---|---|
| 1 | 呈现形态 | **混合**：详情页内嵌阅读区为主（播放区原位替换）+ 一键进入全屏沉浸阅读路由 |
| 2 | 功能范围 | 完整在线阅读 + **小说离线下载**（漫画离线缓存不做，进不做清单） |
| 3 | 进度记忆 | **复用 HistoryService**（继续观看列表直接出现小说/漫画），记到**页内位置**（章内滚动比例/漫画页码），旧记录缺字段按 0 兼容 |
| 4 | 源类型预判 | **要**：源名后缀 `[书]`/`[画]`/`[漫]` 预判 UI（按钮文案「开始阅读」等）；play 解析出的协议前缀仍是**最终裁判**（防源名不规范） |
| 5 | 小说翻页 | 上下连续滚动 + 底部续滑自动翻章（带冷却） |
| 6 | 漫画阅读 | 上下连续滚动（默认）+ 单击图片进入 InteractiveViewer 全屏缩放 + 阅读方向可切（上下/左到右/右到左） |
| 7 | 配色主题 | **独立阅读主题系**（纸白/羊皮纸/护眼绿/夜间），漫画底色固定深色；阅读器 chrome（控制栏）仍走 AppColors |
| 8 | 书架 | **独立底部 Tab「书架」**；小说和漫画都算图书（首期内容为已下载小说，网格结构预留漫画封面卡） |
| 9 | 下载管理 | **独立下载管理页**：任务进度/暂停/继续/取消/删除；书架 Tab 顶部入口 |
| 10 | 预取 | 小说后台预取**下 2 章**正文；漫画预取**后 3 张**图（可调，走 T4ImageCache） |

---

## 三、架构设计

### 3.1 协议层分叉（共享层，铁律落位）

**现状死路**：`novel://`/`pics://` 现在掉进「direct 且非 http → 嗅探 → 失败 → push 兜底 → toast 暂不支持」（`detail_controller.dart:230-272`）。

**改法**（符合「修复找共享层根因，禁止调用点打补丁」）：

```dart
// lib/models/t4/t4.dart
enum PlayType { direct, parse, sniff, novel, pics }   // 新增 novel / pics

// lib/services/play_resolver.dart
// resolve() 返回前统一识别：direct 且 url 前缀命中 → 改写 type（url 原样保留承载载荷）
T4PlayResult _retagCustomScheme(T4PlayResult r) {
  if (r.type == PlayType.direct) {
    if (r.url.startsWith('novel://')) return r.copyWith(type: PlayType.novel);
    if (r.url.startsWith('pics://'))  return r.copyWith(type: PlayType.pics);
  }
  return r;
}
```

- 识别收口在 `PlayResolver.resolve()` 出口（含 push 递归、画质分支后），**detail_controller 不做前缀判断**，只按 `PlayType` 分派。
- `applyProxy` 已天然放行非 http 直链，无需改。
- detail_controller：`switch (result.type)` 增加 novel/pics 分支 → 写入阅读状态 → 内嵌视图切换 / 记历史；**删除现状「非 http 直链进嗅探」对 novel/pics 的误吞**（嗅探分支条件增加 `type != novel && type != pics` 或直接依赖新 type 不再落入该分支）。
- 单测：`play_resolver_test` 增加 novel/pics 识别、宽松 JSON 解析（含 URL 编码形态）、pics headers 合并用例。

### 3.2 内容模型（lib/models/reader/ 或 t4.dart 内）

```dart
class NovelChapterContent { final String title; final String content; } // content 按 \n 分段
class ComicChapterImages { final String title; final List<ComicImage> images; }
class ComicImage { final String url; final Map<String, String> headers; } // 已并表 @尾缀 + play headers
```

### 3.3 目录布局（沿用 `pages/<mod>/` 三件套约定）

```
lib/pages/reader/
  reader_controller.dart        # 阅读宿主控制器：当前章/翻章/预取/进度上报/设置状态
  novel_reader_view.dart        # 小说阅读视图（内嵌与全屏共用同一 view）
  novel_reader_page.dart        # 全屏阅读路由页（沉浸壳：系统栏隐藏 + view）
  comic_reader_view.dart        # 漫画阅读视图（同上复用）
  comic_reader_page.dart
  widgets/
    reader_chapter_sheet.dart   # 章节列表面板（两阅读器共用；3720 章级 ListView.builder 天然懒加载）
    reader_settings_sheet.dart  # 小说设置面板（主题/字号/行高/边距）
    comic_settings_sheet.dart   # 漫画设置面板（方向/适应/预加载张数）
    reader_top_bar.dart         # 阅读器顶栏（返回/章节名/章节列表/设置/全屏切换）
    reader_bottom_bar.dart      # 底栏（上一章/进度指示/下一章）
lib/pages/shelf/
  shelf_controller.dart + shelf_page.dart      # 书架 Tab（底部导航）
lib/pages/downloads/
  downloads_controller.dart + downloads_page.dart  # 下载管理页（书架顶部入口进入）
lib/services/
  novel_download_service.dart  # 下载队列（见 §五）
  reader_prefetch.dart         # 小说 LRU 预取（下 2 章）；漫画预取直接触发 T4ImageCache
lib/utils/reader_theme.dart    # 独立阅读主题色板（§四）
```

### 3.4 路由与导航

```dart
// app_pages.dart 新增
Routes.reader    = '/reader'      // 全屏阅读页（参数：site/vodId/lineIndex/episodeIndex/kind）
Routes.shelf     = '/shelf'       // 书架 —— 同时注册为 Shell Tab
Routes.downloads = '/downloads'   // 下载管理
```

- **Shell Tab 插入**：`shell_page.dart` `_pages` 数组在「电视」后插入 ShelfPage；移动端 NavigationBar destinations 同步插入；`ShellController` 的 `navCount`/`showHomeTab`/`showSearchTab` 动态下标计算同步适配（现状是魔法下标，借机改为 destinations 驱动）。桌面 NavigationRail 增「书架」入口（与搜索/收藏同级走 `Get.toNamed`）。
- **内嵌形态**：详情页 `_playerArea`（Obx）按 `currentPlayResult.type` 分叉——novel/pics 时渲染 `NovelReaderView`/`ComicReaderView`（替换内核视图），选集列表/线路行保持不动；视图顶栏提供「全屏」按钮 → `Get.toNamed(Routes.reader, ...)`。
- 全屏路由页用 GetX binding 惯例（控制器生命周期归路由）；内嵌与全屏**共享同一个 ReaderController 状态**（detail 域注册，路由页只切壳），避免双控制器状态同步。

### 3.5 进度记忆（复用历史体系）

`HistoryService.record()` 值结构追加两个可选字段（旧记录缺失按 0 处理，向后兼容）：

```json
{ "...现有字段...": "",
  "readerScrollRatio": 0.42,   // 小说：章内滚动比例 0~1（比像素稳健，字号/行高变化后仍能近似恢复）
  "readerPage": 128            // 漫画：章内页码（0 起；小说不用此字段）
}
```

- 上报时机：翻章、退页、退后台（沿用 `_record()` 调用点扩展），滚动中防抖（1.5s）静默更新。
- 恢复：进详情恢复历史既有逻辑直接把 `episodeIndex` 恢复到章；进阅读视图时按 `readerScrollRatio`/`readerPage` 定位（`ScrollController.initialScrollOffset` 估算：`maxScrollExtent * ratio`，布局完成后二次校正一次）。

### 3.6 预判（源类型标记）

```dart
enum SourceKind { video, novel, comic }
SourceKind guessSourceKind(String siteName) {
  // 源名含 [书] → novel；含 [画] / [漫] → comic；其余 video
}
```

用途（仅 UI 预判，**不改变数据流**）：
- 详情页主按钮文案：「播放」→「开始阅读」（有历史时「继续阅读 第 N 章」）。
- 预判为 novel/comic 的源，选集行隐藏播放器相关暗示，详情页不预加载内核。
- **最终裁判仍是 play 解析**：预判 video 的源返回 novel:// 照样进阅读器；预判 novel 的源返回 http 视频直链照样起播放器。

### 3.7 平台与依赖

- **零新 pub 依赖**：漫画缩放用 Flutter 自带 `InteractiveViewer`；图片加载复用 `T4Image` + `T4ImageCache`（内存/磁盘/并发限流/Android 原生下载通道全现成）；小说正文纯 Text 渲染。
- 双端（Android + Windows）同步支持；阅读器纯 Flutter 自绘，无平台分支（全屏系统栏操作复用 `fullscreen.dart` 的 `hideSystemBar()/showSystemBar()` 对，禁裸调 SystemChrome）。

---

## 四、阅读器 UI / 视觉设计

### 4.1 设计立场

阅读器是 DsPlayer 里唯一「长时凝视」的界面，视觉目标是**纸感沉浸**：与 App「放映手册」（纸白 + 影院朱红）同源但降饱和——书页永远比 App 更安静，朱红只出现在进度与激活态上作为一点「书签红」。

### 4.2 独立阅读主题系（`lib/utils/reader_theme.dart`）

> 理由：阅读主题是**内容渲染色**（正文底/字色），非 UI 主题色，不进 AppColors 令牌；阅读器 chrome（顶/底栏、按钮、面板）仍取 AppColors，跟随日/夜场。阅读主题默认值跟随 App 日夜场初选（日场→纸白，夜场→夜间），之后用户手选记忆。

| 主题 | 背景 | 正文 | 次要文字 | 强调（进度/书签红） |
|---|---|---|---|---|
| 纸白（默认日） | `#F7F2E9` | `#2B2620` | `#8A8272` | `#C0392B` |
| 羊皮纸 | `#EFE3C8` | `#4A3B26` | `#96865A` | `#B4552D` |
| 护眼绿 | `#CBE6D0` | `#24382B` | `#6F8A79` | `#3D7A52` |
| 夜间（默认夜） | `#141414` | `#B8B2A6` | `#6B665E` | `#E06550` |

漫画阅读底色固定 `#101010`（沉浸看图惯例），页间隙同底色，不随主题变。

### 4.3 小说阅读视图

- **排版**：正文每行一段（`\n` 切分），段间距 0.6em；字号 14–24 步进滑条（默认 18）；行高 1.4–2.2（默认 1.8）；左右页边距 16–48（默认 24）。**版心限宽**：桌面宽屏正文最大 640dp 居中（超过即留白），移动端满版心。
- **字体**：跟随系统字体栈，不打包字体（APK 体积纪律）；`fontFamily` 预留设置项接口不暴露 UI。
- **章节标题**：章首显示章节名（小号、次要色、朱红左侧短竖线装饰），正文之上 24dp。
- **翻章交互**：滚动到底继续上滑 72px 触发下一章（自动加载 + 章节切换 200ms 渐显），2s 冷却防连跳；底部常驻「上一章 / 下一章」双按钮（新版心内）。到达最后一章时按钮置灰 + toast「已是最后一章」。
- **顶栏**（半透明主题背景 + 模糊）：返回（关全屏/回详情）、章节名、章节列表、设置、全屏切换。**底栏**：上一章 · 「12 / 3702」 · 下一章（复用详情页集数标签视觉语言）。
- **控制栏显隐**：单击正文中央切换顶/底栏（300ms 滑入滑出），滚动中自动隐藏；沉浸全屏下额外隐藏系统栏。
- **设置面板**（底部抽屉）：主题四选一色卡（选中态朱红描边）、字号/行高/边距滑条、恢复默认。设置即改即存（setting box，key `readerNovelSettings`）。

### 4.4 漫画阅读视图

- **默认上下连续滚动**；设置可切「左到右翻页 / 右到左（日漫）翻页」（横向模式为 PageView 逐页，RTL 即 `reverse: true`）。
- **图片**：宽度默认适配屏宽（可切适应宽/适应高/原始），页间隙 8dp；每张图走 T4Image（渐显 + 占位 + 失败单图重试按钮）。
- **单击图片** → `InteractiveViewer` 全屏查看（黑底、双击缩放 2x↔1x、捏合自由缩放、拖拽平移，边缘退出）；页内滚动阅读不做捏合（避免与滚动手势打架）。
- **预加载**：当前可视页 + 后 3 张（可调 1–10）提前触发 `T4ImageCache` 缓存；横滑模式预取当前页前后各 1。预取窗口随页码滑动，退窗即取消（同 URL 在途任务按引用计数共享，预取退窗不误杀可视项）。
- **页码指示**：滚动中右下角悬浮「128 / 96?」式页码胶囊（半透明黑底白字），停止 2s 淡出。**页码 = 视口中心命中的已构建项真实几何**（`comicPageAtCenter`），不用未构建项的估高反推——快速滑动跳过的项永不构建，按估高累计会线性漂移（117 张滑到底仍显示 32/117 的实锤根因）；估高只用于历史页码恢复的粗定位，落地后按真实几何迭代校正。

### 4.5 动效（克制，CSS 级微动效的 Flutter 对应物）

- 进入阅读视图：正文 200ms 渐显（无位移，不做花哨入场）。
- 翻章：新章内容 200ms 渐显；章节列表面板 250ms 底部滑入。
- 控制栏：300ms 垂直滑入/滑出 + 半透明模糊底。
- 禁止：视差、弹跳、任何滚动视差装饰——阅读器动效只有「出现/消失」两类。

### 4.6 书架 Tab（视觉）

- 延续「放映手册」网格卡（VodCard 同构）：封面 + 书名 + 「读到 12/3702 章 · 42%」进度副标 + 续读朱红主按钮。
- 空态：EmptyState 统一组件 + 文案「书架还是空的——在小说源详情页点『下载整本』把书收进来」。
- 顶栏右上角「下载」图标 → 下载管理页；预留下拉筛选（全部/小说/漫画，漫画下载实施前置灰）。

### 4.7 下载管理页

- 任务卡：封面缩略 + 书名 + 已下/总章数 + 线性进度条（朱红）+ 状态（下载中/暂停/完成/失败）+ 操作（暂停/继续/删除）。
- 下载中可锁屏继续（前台服务不在首期范围，退到后台暂停即可——与视频后台播放体系无关联）。

---

## 五、小说离线下载

### 5.1 存储

- **正文**：`<应用支持目录>/novels/<sha1(siteKey:vodId)>/<章节序号>.txt`（一章一文件，明文 UTF-8；避免 Hive 大字段膨胀与整箱写坏风险，符合「数据崩溃兜底」教训）。
- **书目/任务元数据**：GStorage 新增 `novelShelf` box（`_openSafe` 隔离自愈自动继承）：
  ```json
  // key: sha1(siteKey:vodId)
  { "site": {...SiteTuple}, "vodId": "...", "vodName": "...", "vodPic": "...",
    "author": "...", "chapterTotal": 3702,
    "downloadedUpTo": 120,        // 连续前缀进度（快速判「哪些章节已有」）
    "status": "downloading|paused|done|failed",
    "lastReadChapter": 12, "lastReadRatio": 0.42, "shelfTime": 1694064000000 }
  ```
- 漫画未来入书架时同 box 扩展 `kind: "comic"` 字段，网格已预留。

### 5.2 队列（`novel_download_service.dart`）

- GetxService 常驻；任务队列串行逐章：取该章集 url → `resolver.resolve` → `novel://` 解析 → 写文件 → 更新 `downloadedUpTo`。
- 断点续传：已存在章节文件跳过；暂停 = 停止取队（不删文件）；失败重试 2 次/章后整任务转 failed（可手动继续）。
- 并发 1（对源友好，drpyS 上游限速）；整本下载前弹确认（章节数 > 500 提示「章节数较多」）。
- 触发入口：详情页（预判 novel 源）「下载整本」按钮 + 选集列表长按区间下载（首期只做整本，区间进不做清单）。
- 离线阅读：书架点开 → 走本地文件渲染，章节表从 `novelShelf` 元数据 + 已下文件列表合成（无 T4 请求）；未下载完的章节行置灰不可点（点击提示去下载管理续传）。

### 5.3 备份纪律

`novelShelf` box 属用户数据，加入 `SiteBackup.save()` 覆盖点评估（首期：JSON 备份仅元数据，正文文件不进备份，文档明示）。

---

## 六、DebugAutomation / UiActions

- 新 action：`action shelf --es arg <n>`（切书架 tab）、`action reader --es arg novel|comic`（详情页内直接触发进入阅读视图）、`action download --es arg start|pause|resume|cancel`。
- UiActions 注册 `reader` scope：`reader.settings / reader.chapters / reader.prev / reader.next / reader.fullscreen / reader.theme_next`；comic scope 增 `comic.zoom`。注册表按 CLAUDE.md 约定同步维护。

---

## 七、实施清单

1. **协议层**：PlayType 扩展 + `_retagCustomScheme` 收口 + detail_controller 分派改造（嗅探分支不再误吞）+ `play_resolver_test` 用例（novel/pics/URL 编码 JSON/headers 合并）。
2. **小说阅读器**：ReaderController（翻章/预取/进度）+ NovelReaderView（内嵌）+ 章节面板/设置面板/顶底栏 + 独立主题系 + 全屏路由页；标杆源「阅读助手[书]」真机验收（进阅读/翻章/续滑/进度恢复/全屏）。
3. **漫画阅读器**：ComicReaderView（上下滚动 + InteractiveViewer + 方向切换）+ T4Image 接入（@尾缀 headers）+ 预取；标杆源「漫画大全[画]」验收。
4. **详情页集成**：源名预判（按钮文案/内核预加载豁免）+ `_playerArea` 分叉 + 历史进度读写（`readerScrollRatio`/`readerPage`）。
5. **书架 + 下载**：novelShelf box + 下载服务 + 书架 Tab（Shell 下标改造）+ 下载管理页 + 详情页下载入口。
6. **收尾**：DebugAutomation action + 单测补齐（`flutter analyze` 0 error / `flutter test` 全绿）+ ROADMAP 打勾 + SOURCE-COMPAT 补两标杆源行。

每步收尾跑 `tools/dev.ps1` 热重载验证（结构性改动 run-stop + run 全量重装）。

## 验收标准（标杆源）

- 阅读助手[书]：分类/搜索进详情 → 主按钮「开始阅读」→ 点章 3s 内出正文 → 续滑翻章无感 → 杀进程重进恢复到章内 42% 位置 → 下载整本 → 书架离线阅读（关掉 drpyS 也能读）。
- 漫画大全[画]：详情 → 点话出图流 → 上下滚动流畅（预取命中无白图）→ 单图 InteractiveViewer 缩放 → 切 RTL 方向生效 → 重进恢复到上次页码。
- 回归：普通视频源播放/嗅探/push 链路无回归（play_resolver 分支重构后跑全量单测）。

## 不做清单（本期明确不做）

> 2026-09-07 迭代二修订：「章节区间下载」已移出本清单（§八.P2 选章对话框）；
> 「本地 TXT 导入」已移交 [BOOKSHELF-DESIGN.md](BOOKSHELF-DESIGN.md)（迭代三）。

漫画离线下载 · 本地 EPUB/MOBI 导入 · 仿真翻页/横向翻页小说模式 · 双页对开 · 书签 · 亮度滑条 · 正文字体包（跟随系统）· 漫画批量预取超 10 张 · 阅读器内评论/划线。

## 风险与已知坑

- `novel://` JSON 载荷可能很大（长章百 KB 级）——在 resolver 与 UI 之间传引用不拷贝；预取 LRU 上限 8 章防内存膨胀。
- pics:// 含 `&&` 的图片 URL 会解析错位（极低概率，先补 SOURCE-COMPAT）。
- 3702 章级列表：章节面板必须 ListView.builder 懒加载 + `initialScrollIndex` 用 ScrollController 估算（勿引第三方滚动定位库）。
- HistoryService 值结构变更：所有旧记录缺 `readerScrollRatio/readerPage` 必须按 null 安全读取（沿历史记录「墓碑防复活」同思路做兼容测试）。
- 内嵌阅读视图与全屏路由共享 ReaderController：路由页 dispose 时不得注销 detail 域控制器（Getx binding 用 `Get.put(..., permanent: false)` 挂 detail 域，路由页只 `Get.find`）。

---

## 八、迭代二：体验补齐（2026-09-07 真机评审 + 需求问答定稿；已实施待手动验收）

> 本节为真机评审后的问题清单与修订决议。**与 §二/§三.4/§四 冲突处以本节为准**；
> 实施按 P0→P3 批次推进，完成后在 ROADMAP 对应条目打勾。

### 评审结论（2026-09-07）

用户实测反馈 4 条全部属实：①漫画滚到底无法翻下一话；②全屏阅读顶部系统栏黑条（未做沉浸式）；③书架无自定义布局；④下载器简陋（远逊 DrPlayer）。另有静态审计独立发现 1 个高危 bug（P0-1）与多处设计偏离。

### P0 真 bug 修复（无分歧，直接修）

- **P0-1 章内进度恢复被 accept 清零**：`detail_controller.dart` 恢复历史后调 `ReaderController.accept()`，而 `accept()` 首行 `novelScrollRatio = 0; comicPage = 0;`（reader_controller.dart:230-231）把刚恢复的进度抹掉。修复：删掉 accept 内的清零（翻章清零已由 `openChapter` 负责），或 accept 仅在章节序号变化时清零。补回归单测：模拟「历史 ratio=0.42 → accept → 仍为 0.42」。
  > **实施修订（真机反馈实锤）**：单纯删清零会引入反向 bug——从详情页选集板切到**其他章**时，历史里上一章的页码/滚动比例被原样带进新章（新章从 33/58 开始）。终态修复：detail_controller 的 reader 分支**仅当「解析章 == 历史记录章」才恢复章内进度**，切新章一律从 0；阅读器内翻章走 openChapter 自带清零不经此路。恢复语义收敛为：进详情按历史自动恢复 ✔ / 重进同一章 ✔ / 切新章从头 ✔。
- **P0-2 漫画 vertical 页码不恢复**：`_PageReader` 有 `initialPage`，`_VerticalReader` 未消费 `reader.comicPage`——默认的上下滚动模式重进永远回话首。修复：ScrollController `initialScrollOffset` 按 `_heights` 估算（布局后二次校正，同小说 ratio 恢复的双次校正模式）。
- **P0-3 `_PageReader` build 内 new PageController**（comic_reader_view.dart:325）：每次重建泄漏 + 翻页状态丢失。改 StatefulWidget 持有 + dispose。
- **P0-4 下载队列坏章卡死**（并入 §P2-③ 失败管理一起做，见下）。

### P1 沉浸式改版：透明悬浮式（覆盖 §3.4/§4.3 的系统栏描述）

**语义修订**：全屏阅读页不再隐藏系统栏（废除 `NovelReaderPage` 的 `hideSystemBar()/showSystemBar()` 调用），改为**状态栏透明悬浮在阅读背景上**（微信读书式）：

- 全屏路由页（含漫画）包 `AnnotatedRegion<SystemUiOverlayStyle>`：`statusBarColor: transparent`、`systemNavigationBarColor: transparent`，`statusBarIconBrightness` 按当前阅读主题自动反转（纸白/羊皮纸/护眼绿 → 深色图标；夜间/漫画黑底 → 浅色图标），主题切换时跟随刷新；
- 正文/图片滚动内容经 `SafeArea(top)` 版心起步，状态栏区域透出阅读底色（纸白主题下顶部即纸白，杜绝黑条）；
- 内嵌形态（详情页内）不变（本就无系统栏诉求）；
- Windows 桌面：透明悬浮语义下无需系统栏处理，阅读页不做桌面全屏接线（窗口内阅读即全形态）；
- chrome（顶/底栏）出现时状态栏图标色不变（透明悬浮本就不冲突）。

### P1 漫画翻话四向手势（补 §4.4 缺失的翻话交互）

与小说续滑同构（72px 阈值 + 2s 冷却 + 底部提示胶囊）：

- vertical：滚到底继续上滑 → 下一话；滚到顶继续下拉 → 上一话；
- PageView（ltr/rtl）：滑过最后一页继续滑 → 下一话；首页反向 → 上一话；
- 翻话成功 toast 提示话名；首/末话边界 toast「已是第一话/最后一话」；
- 翻话走 `openChapter(index±1)`（含内容类型兜底：解析出视频则交回播放器）；
- 无确认弹层（用户已确认不要确认条）。

### P1 源类型预判接线（补做 §3.6，现状 `source_kind.dart` 是死代码）

- `guessSourceKind()` 接入详情页：预判 novel → 主按钮文案「开始阅读」（有历史「继续阅读 第 N 章」）+ AppBar/操作区出现「下载整本」入口（进 P2 选章对话框）；预判 comic/novel → 详情页跳过播放器内核预加载；
- **协议前缀仍是最终裁判**（解析出视频照常起播放器，防源名不规范）。

### P2 下载器升级：对齐 DrPlayer 核心四件

1. **选章对话框**（详情页下载入口打开）：全部/区间（起止章序）/勾选章节三种模式，3700 章级虚拟列表 + 章名搜索，已下载章置灰打勾；确认后入队（断点续传语义不变，按章状态而非前缀判定）。
2. **逐章状态**：存储模型从「`downloadedUpTo` 连续前缀」升级为**逐章状态**——`chapters.json` 扩展为 `{names: [...], status: [0待下|1成功|2失败...]}`（旧文件缺 status 字段按「前 N 个=1」迁移）；下载管理任务卡可展开逐章列表（成功/失败/待下三色）。
3. **失败章跳过 + 重试**：单章重试 2 次失败 → **记录失败并跳过继续下一章**（解 418 章书被 1 个坏章卡死）；任务完成时若存在失败章 → status=`partial`（新状态，区别于 done/failed），任务卡显示「失败 n 章」+「重试失败章」按钮（仅重下失败章）。
4. **速度/剩余时间**：任务卡显示章/分钟（滑动窗口 10 章均值）+ 剩余时间估算；书架卡下载角标同步。

### P2 书架布局对齐（覆盖 §4.6 视觉描述）

- **复用点播/首页同款布局体系**：`showVodLayoutPicker` + `VodCardLayout` 7 种布局 + `Pref` 持久化（独立 key `shelfCardLayout`，不与点播互相覆盖）；书架数据（NovelShelfItem）适配成 VodCard 数据源（无封面的书用书名首字占位，progress 写入 remarks 位），7 种布局全量支持；
- AppBar 增加：下载管理入口（已有）+ **「清空书架」**按钮（确认弹窗：删除全部任务记录 + 正文文件 + 章节表 meta）；
- 排序维持入库时间倒序（不加独立排序器，与点播页行为一致）。

### P3 打磨

- 漫画图片高度跳变：预解码缓存图片宽高比（T4ImageCache fetch 时顺带 `instantiateImageCodec` 取尺寸），fit=width 模式按比例预留高度，消灭加载后跳动；
- 页码胶囊：滚动停止 2s 淡出；横滑模式补页码胶囊；
- **漫画快速滚动稳定性（2026-10-17 根修）**：页码改真实布局几何判定（见 §4.4）+ 图片下载引用计数取消 + 预取窗口防抖 + 按显示尺寸降采样解码 + 假底部防误翻（末图未构建不翻话、翻话单飞）。
- 章节面板（阅读中）加章名搜索框；
- 小说正文改 Sliver 懒构建（长章两千段首帧掉帧风险）；
- InteractiveViewer 双击缩放精确对位（围绕双击点）；
- 书架「检查章节更新」（done 书对比最新 detail 章节数，增量入队）。

### 实施顺序与验收

1. P0 四项（半天）——含 P0-1 回归单测；`flutter analyze` 0 error / `flutter test` 全绿。
2. P1 三项（一天）——真机验收：阅读页顶部无黑条且状态栏融入主题（四主题×明暗图标）；漫画四向翻话无感；预判源详情页文案/入口正确。
3. P2 四件（一天+）——验收：区间勾选下载 418 章书、人为断网制造失败章 → 任务继续走完 → 重试失败章成功；书架 7 布局切换与清空。
4. P3 随手打磨，不设验收门。

DebugAutomation 增补：`action download --es arg retry_failed`；UiActions 补 `shelf.clear`、`shelf.layout`。

