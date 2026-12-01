# docs/reader/BOOKSHELF-DESIGN.md — 书架迭代三：本地 TXT 导入 / 导出 TXT / 统一书柜

> 状态：已实施 ｜ 最后更新：2026-09-20
> 注：2026-09-20 模拟器验收通过（GBK 导入/断章/阅读/双维筛选/存储统计/导出/清空）；
> 过程中修复断章误判正文的缺陷（chapter_parser）。
> 实施修订：编码检测依赖由 fast_gbk 改为 **charset**（fast_gbk 1.0.0 SDK 约束 `<3.0.0` 不支持 Dart 3）；
> file_picker 取 v12（API 全静态化，saveFile 收 bytes 返回 Uri）、share_plus 钉 13.3.0（<13 与
> device_info_plus 13 的 win32 版本冲突，弱网解析报错信息「git parameters」具误导性）。
> 前置：[READER-DESIGN.md](READER-DESIGN.md)（阅读器与书架一期/二期，离线下载管线 §5）。
> 对标基准：DrPlayer 书画柜（`<DrPlayer>` BookGallery/localBookService/chapterParser/downloadService），
> 已逐文件调研（结论摘录见 §一）；**超越点**：编码检测（DrPlayer 仅 UTF-8，GBK 乱码）、
> 存储模型（DrPlayer 全文塞 localStorage，我们复用一章一文件管线）、联动语义（见 §二#3）。

---

## 一、调研结论（DrPlayer 书画柜事实）

| 议题 | DrPlayer 实际做法 | 评价 |
|---|---|---|
| 本地导入 | 书画柜「更多操作→添加本地图书」，`<input type="file" accept=".txt">`，**固定 UTF-8 无编码检测**（GBK 直接乱码），书名=文件名，全文存 localStorage（100MB 总限额） | 乱码是实测痛点；全文入库不可扩展 |
| 智能断章 | chapterParser.js：中文（第X章/回/节/部分/卷/篇/集/幕、卷X）+ 数字 + 英文（Chapter/Part/Section）+ 特殊（序章/楔子/引子/前言/后记/尾声/终章/番外/外传/附录）+ 括号行（【】〖）《》「」『』）；门槛：标题行 >50 字不算、≤20 字无句读含关键词算；无标题兜底按 ~3000 字/章切分；首章 <100 字合并下一章 | 规则成熟，照搬 |
| 导出 TXT | 下载任务 completed 后「导出」：**下载TXT文件 / 导出到书画柜** 两个动作；格式 = `书名\n\n` + 每章 `章节名\n\n正文\n\n---\n\n`；仅 completed 可导 | 格式照搬；导出时机放宽（partial 也能导已下部分） |
| 收藏联动 | **不是自动入柜**——书画柜页把收藏中源名含 `[书]/[画]` 的条目过滤出来**聚合展示**（元数据级，点开仍在线拉详情）；下载完成也不自动入柜（addBookFromDownloadTask 是零调用死代码） | 用户感知的「自动进书画柜」实为过滤展示；我们做更强的统一书柜（§二#3） |
| 书画柜页能力 | 搜索（书名/作者）+ 分类单选（全部/我的书架/本地图书/我的漫画柜）+ 存储统计条 + 布局固定网格 | 我们已有 7 布局，补搜索/筛选/统计 |
| 本地漫画 | **不支持**（导入仅 .txt，下载器仅小说 txt） | 本期同样不做（不做清单） |

**源类型判定新事实**：drpyS 配置接口每个源带 **`类型` 字段**（实测分布：影视 122 / 无 126 / 小说 12 / 漫画 17 / 短剧 13 / 音乐 8 / 听书 8 / 动漫 3 / 图片 1 / 搜索 4；标杆源「阅读助手[书]」=`小说`、「漫画大全[画]」=`漫画`）。**126 个源无类型字段**，源名标签兜底仍然必要——判定必须两层合流。

---

## 二、需求决议（2026-09-07 问答定稿）

| # | 议题 | 决议 |
|---|---|---|
| 1 | 本地 TXT 导入 | **GBK 等编码检测 + DrPlayer 同款断章**；导入时按章切文件，完全复用现有离线阅读/进度/书架管线 |
| 2 | 导出 TXT | **分享面板（Android）/ 保存对话框（Windows）**；格式照 DrPlayer；未完成的书可导已下部分 |
| 3 | 收藏联动 | **统一书柜**：收藏小说/漫画时照常进「我的收藏」，**同时自动在书架生成在线条目**（点击进详情阅读）；取消收藏同步摘除；书架可对在线条目直接发起下载升级为离线。**强调**：收藏行为本身与「我的收藏」零变化 |
| 4 | 源类型判定 | **`类型` 字段优先 + 源名 `[书]/[画]/[漫]` 标签兜底**（两层合流，T4Site 新增字段承载） |
| 5 | 书架页 | 搜索 + 分类筛选 + 存储统计**全做**；7 布局切换维持 |

---

## 三、功能设计

### 3.1 本地 TXT 导入

**入口**：书架 AppBar「导入」图标（`Icons.upload_file_outlined`）→ 系统文件选择器（多选 `.txt`）。

**依赖立项（新，需临时开网拉一次后恢复钉死——CLAUDE.md 铁律）**：

| 包 | 用途 | 说明 |
|---|---|---|
| `file_picker` | 选文件（Android SAF / Windows 对话框）+ `saveFile`（Windows 导出保存框） | 官方维护；v12 起 API 全静态化：`FilePicker.pickFiles` 取消返回**空列表**（非 null）、`saveFile` 收 `bytes` 自写文件返回 `Uri?` |
| `charset` | GBK 解码（+编码检测能力备用） | 纯 Dart 无原生；**原选型 fast_gbk 1.0.0 的 SDK 约束 `<3.0.0` 不支持 Dart 3 已弃**，charset 2.0.1 支持 Dart 3 且含 gbk/iso/windows 全系编解码 |

**编码检测链**（`lib/utils/txt_codec.dart`，纯函数 + 单测）：
1. BOM 探测：UTF-8 (EF BB BF) / UTF-16LE/BE (FF FE / FE FF) / UTF-32；
2. 无 BOM → 先按 UTF-8 严格解码（`utf8.decode(allowMalformed: false)`），失败（FormatException）→ GBK 解码；
3. 双失败 → 报错「无法识别的文件编码」。
> 中文 ANSI txt 实为 GBK 系，此链覆盖 >99% 场景；UTF-16 记事本「Unicode」导出也顺带覆盖。

**智能断章**（`lib/utils/chapter_parser.dart`，纯 Dart + 单测）：
- 规则照搬 §一 DrPlayer 正则表（含门槛：>50 字非标题、≤20 字无句读含关键词、跳过分隔线行）；
- 兜底：全书无命中 → 按 ~3000 字/章自动切分；首章 <100 字合并进下一章；
- 上限保护：章节数 >5000 时转「整本单章」模式并提示。

**存储（关键架构决策——与下载书完全统一）**：
- 导入时逐章写 `<appSupport>/novels/local_<id>/<章序>.txt`，章节表写 `chapters.json`（names + status 全 `done`）——**与下载书同一目录约定**；
- `novelShelf` 条目：`NovelShelfItem` 扩展 `kind` 字段（`online` 在线收藏 / `shelf` 下载书 / `local` 本地导入；旧数据缺省 = `shelf`）；本地书 `site = {}`、`vodId = 'local_<id>'`、`chapterTotal` = 断章数、`author` = 空；
- 封面缺省：书卡用**书名首字彩色圆**占位（复用 site_picker_sheet 首字母圆的视觉）；
- 阅读/进度/删除/清空：**零改动复用**现有 `enterOffline` 离线管线（ReaderController 离线分支读文件渲染，小说阅读器全功能：主题/字号/续滑翻章/进度恢复）。

### 3.2 导出 TXT

**入口**：
1. 下载管理页任务卡「导出」按钮（`status ∈ {done, partial}`；partial 导出已下部分并在文件头标注「未完成，已含 n/m 章」）；
2. 书架长按菜单新增「导出 TXT」（离线书通用——下载书与本地导入书都能导）。

**格式（照 DrPlayer）**：

```
书名

章节名

正文

---

章节名

正文

---
```

**落地方式**：
- **Android**：`share_plus` 系统分享面板（文件以 `书名.txt` 临时文件分享，可发微信/存文件管理器/发邮箱）；
- **Windows**：`file_picker.saveFile`（系统保存对话框，默认文件名 `书名.txt`）→ 拿路径直接写文件；
- 拼接：逐章读 `<章序>.txt` 拼全量（单书正文量级 MB 级，一次性拼内存可接受；单章 >10MB 的异常文件跳过并提示）。

### 3.3 统一书柜（收藏联动）

**源类型判定升级（共享层）**：
- `T4Site` 新增 `category` 字段（`fromJson` 读 `json['类型']`，`toDbMap`/profile 序列化同步持久化）；
- `lib/utils/source_kind.dart` 重构：

```dart
enum SourceKind { video, novel, comic }
SourceKind resolveSourceKind(T4Site site) {
  switch (site.category) {
    case '小说': return SourceKind.novel;
    case '漫画':
    case '图片': return SourceKind.comic;   // pics:// 协议源（爱推图/推图网等）
  }
  // 源名标签兜底（126 个无类型字段源）
  if (site.name.contains('[书]')) return SourceKind.novel;
  if (site.name.contains('[画]') || site.name.contains('[漫]')) return SourceKind.comic;
  return SourceKind.video;
}
```
- 详情页预判（detail_page `_header`/`_playerArea`）从 `guessSourceKind(site.name)` 切换到 `resolveSourceKind(site)`。

**联动写入**：
- `toggleFavorite` 收藏动作后（detail_controller）：`resolveSourceKind(site) != video` 且 `vod.isAction == false` → 调 `NovelDownloadService.addOnlineEntry(item)`：在 novelShelf 生成 `kind=online` 条目（元数据 only：site/vodId/vodName/vodPic/author，`chapterTotal=0`、无正文、状态字段复用 `status='paused'` + kind 区分）；
- **取消收藏**：同步移除——但若该书已有下载内容（存在正文目录/`chapterTotal>0`）则仅摘除收藏关联（条目保留），实现：条目加 `favMark` bool；取消收藏时 `favMark && 已有内容` → 置 `favMark=false` 保留，纯在线条目 → 删除；
- **重复收敛**：已有同 key 条目（下载过/已导入）→ 只置 `favMark=true` 不重建；
- 「我的收藏」行为**零变化**（用户强调点）。

**书架在线条目交互**：
- 点击 → `Get.toNamed(Routes.detail, arguments: DetailArgs(siteKey, vod))` 进详情在线阅读（复用现有收藏页同款 DetailArgs 跳转）；
- 条目角标「在线」；长按菜单：下载（进选章面板，下载完成升级为离线条目）/ 从书架移除 / 导出（不可用置灰）；
- 离线条目角标：下载中百分比 / 失败 n 章（现角色标语义维持）。

### 3.4 书架页升级

- **搜索**：AppBar 搜索图标 → 展开搜索框（书名/作者模糊，DrPlayer 同款字段）；清空即恢复全量；
- **分类筛选**（两组正交 chips，横向单行各一组，选中态朱红）：
  - 内容形态：全部 / 小说 / 漫画；
  - 来源：全部 / 离线（下载+本地）/ 在线（收藏联动）/ 本地导入；
  - 每组带计数；筛选结果 = 两维 AND；选择持久化（session 内记忆即可，不落盘）；
- **存储统计**：AppBar「存储」图标 → 弹层：正文目录总占用（`<appSupport>/novels` 递归求和）+ 图片缓存占用（复用 `T4ImageCache.totalSize`）+ 「清理图片缓存」按钮（`T4ImageCache.clear`）；不做 100MB 限额（文件落盘无 localStorage 边界）；
- 7 布局切换维持不变；空态文案按筛选组合给出引导（如筛选=空 → 「该分类还没有书」）。

### 3.5 DebugAutomation / UiActions

- `action download --es arg export`：导出最近一个可导任务（分享面板拉起）；
- UiActions：`shelf.import`（拉起文件选择——自动化价值有限，注册但备注）、`shelf.search`、`shelf.stat`；
- 单测新增：`txt_codec_test`（BOM/UTF-8/GBK/乱码兜底）、`chapter_parser_test`（同款断章规则集 + 3000 字兜底 + 门槛边界）。

---

## 四、实施清单

1. **依赖与协议层**：file_picker/fast_gbk/share_plus 引入（临时开网一次）；T4Site.category + 序列化；resolveSourceKind 重构（detail_page 切换调用）；SOURCE-COMPAT 无涉（纯客户端判定）。
2. **本地导入**：txt_codec + chapter_parser（含单测）→ 导入流程（选文件→解码→断章→逐章落盘→条目入库）→ 书架「导入」入口 → 真机验收（GBK 老书导入/阅读/进度/删除）。
3. **导出**：导出拼接服务（任务卡 + 书架长按双入口）→ Android 分享 / Windows 保存对话框验收（partial 书导出已下部分）。
4. **统一书柜**：addOnlineEntry/favMark 语义 + toggleFavorite 联动 + 在线条目跳转/下载升级 + 取消收藏同步 → 验收（收藏→书架出现→点开阅读→取消收藏→条目消失；下载过的书取消收藏不丢）。
5. **书架页**：搜索 + 双维筛选 chips + 存储统计弹层 → 验收。
6. **收尾**：DebugAutomation/UiActions + 单测全绿 + ROADMAP 打勾。

## 验收标准（标杆场景）

- 导入一本 GBK 编码《凡人修仙传》txt（~11MB）→ 章节数合理（>1000 章）→ 书架出现（本地导入分组）→ 点开即读 → 杀进程重进回到上次位置 → 导出 TXT 与原文逐字一致（UTF-8）。
- 收藏「阅读助手[书]」一部小说 →「我的收藏」正常出现 **且** 书架同步出现在线条目 → 书架点它直接进详情阅读 → 取消收藏 → 书架条目消失；先下载再取消收藏 → 条目保留变离线。
- 「漫画大全[画]」收藏同理进书架（漫画分组），类型字段判定生效（源名标签和类型字段任一命中即可）。
- 下载管理页对 418 章书导出 → Android 分享面板出现 `书名.txt`，微信「文件传输助手」可接收。

## 不做清单（本期明确不做）

本地 EPUB/MOBI/AZW3 · 本地漫画（图片文件夹/ZIP/CBZ）导入 · 书签 · 断章规则自定义编辑 · 书架 JSON 备份导入导出（DrPlayer 的「导入/导出收藏」对等物）· 分组/文件夹 · 置顶 · WebDAV 同步。

## 风险与已知坑

- `file_picker` Android 走 SAF，**不能用 `withData: true` 拿大文件**（会 OOM）——只拿路径后用 dart:io 流式读；
- GBK 与 Big5 混排书极罕见，不做 Big5（撞到再补 SOURCE-COMPAT 思路的记录）；
- share_plus 分享临时文件路径在 Android 需写应用缓存目录后 `Share.shareXFiles`（勿传 content:// 未授权 URI）；
- 收藏联动与「数据崩溃兜底三层防护」的关系：novelShelf 不进 SiteBackup 的结论维持（§READER-DESIGN 5.3），在线条目丢失 = 重新收藏一次，可接受；
- 断章对「正文里出现『第一章』字样行内」的误切：门槛规则（>50 字不算）已覆盖绝大多数；解析结果章节数异常（<5 或 >5000）时 UI 提示「智能断章置信度低」并提供整本单章回退按钮。
