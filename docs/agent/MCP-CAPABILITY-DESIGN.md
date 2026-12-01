# MCP 能力全景与扩展指南

> 状态：已实施 ｜ 最后更新：2026-10-18 ｜ 关联版本：v0.9.14 ｜ 关联代码：lib/services/gateway/mcp_tool_registry.dart、lib/services/gateway/mcp_tools/、lib/services/gateway/mcp_jobs.dart、lib/services/gateway/mcp_server.dart

2026-10-18 用户需求驱动的 MCP 能力全面盘点与扩容。基线（用户原话）：「**确保至少自动化动作支持的功能它都有**，并且它其他方面的功能也要足够强大……缺的能力尽可能补齐，为后面软件停更后其他开发人员扩展提供最大的灵活性」。

本文件既是**能力清单**（现在有什么），也是**扩展手册**（后来者怎么加）。改动工具面必读。

## 一、结论摘要

| 项 | 改造前 | 改造后 |
|---|---|---|
| 工具数 | 25 | **79**（只读 39 / 控制 40） |
| 源内容查询 | 首页/分类/详情/搜索/解析（字段残缺：无筛选、无选集 URL） | 11 件：**筛选元数据**、分类带 ext 筛选、详情带解析后选集 URL、完整 PlayResolver 结果、跨源聚合搜索、单源测活、源内动作、cr 自定义列表 |
| 源管理 | 无 | 19 件：启停/手动添加/配置导入导出/软删/回收站四件/配置档五件/本地源扫描/**批量检测作业化**/两份报告读取 |
| 媒体库 | 收藏/历史/插件/服务/当前播放（部分） | 13 件：+ 电视频道与 **EPG 节目单**、音乐状态与收藏、书架、收藏导入导出与精确删除、历史精确删除与清空 |
| 系统运维 | 无 | 19 件：市场来源与条目、**设置读写（白名单 60+ 项）**、**运行日志读取**、备份列表与导出、投屏状态与扫描断开、**通用作业表** |
| 长任务 | 30s 硬超时截断（沙盒除外） | 通用作业表（提交→jobId→轮询→取消），批量源检测已接入 |
| 协议面 | tools/list + tools/call | + `annotations`（readOnly/destructive/idempotent）+ `title` + initialize `instructions` |
| 代码组织 | 单文件 809 行 | 8 个域文件（每域一文件，新增只改一处） |

关键设计：**工具实现全部复用 UI 的同一套 service 方法**——不存在"MCP 版逻辑"。UI 修一条链，MCP 自动受益；反之亦然。

## 二、代码组织（后来者的入口）

```
lib/services/gateway/
├─ mcp_server.dart          Streamable HTTP 协议层（sessions/SSE/鉴权/Origin）
├─ mcp_tool_registry.dart   唯一聚合点：域表拼接 + 门控 + 按名查找 + 视图派生
├─ mcp_jobs.dart            通用异步作业表（长任务提交/轮询/取消）
└─ mcp_tools/
   ├─ mcp_shared.dart       底座：McpToolDef/McpToolOutput/mcpSchema/mcpJson/
   │                        取数投影(filters/lines/vodList)/spider 沙箱/appDump
   ├─ source_query_tools.dart   源内容查询（11，只读）
   ├─ source_admin_tools.dart   源配置管理（19，控制）
   ├─ media_tools.dart          媒体库（13，读 + 少量写）
   ├─ system_tools.dart         系统运维（19，读 + 白名单写）
   ├─ dev_tools.dart            源开发（7：spider 读写/dr3 试跑/qjs/web 求值/网页嗅探）
   ├─ sandbox_tools.dart        实验室沙盒（4）
   └─ control_tools.dart        壳子控制（6：动作/点击/状态/截图）
```

聚合顺序即 `tools/list` 顺序：**只读域在前，控制域在后**——客户端/AI 先看到"能看什么"，再看到"能改什么"。

## 三、源内容查询（source_query_tools.dart）

把源当数据库用的全部入口。全部经 `T4Client` 分派，http / qjs / py / drpy3 / cms 五类引擎行为一致。

| 工具 | 读 | 关键点 |
|---|---|---|
| `list_sites` | 源清单 | 默认只列启用源；`includeDisabled` 连禁用源；带 searchable/filterable/fromProfile |
| `site_home` | 首页 | 分类 + **filters（筛选元数据）** + 推荐列表 |
| `site_filters` | **筛选分类** | `{tid: [{key,name,options:[{value,label}]}]}`；给 tid 只回该组（含 `found` 标记）。**用户明确指出的缺口** |
| `site_category` | 分类列表 | `ext` = 筛选键值对（键与取值来自 site_filters）；tid 空串=推荐流 |
| `site_detail` | 详情 | **`lines`：解析后的线路/选集，每集带 URL 与下标**；`includeRaw` 附原始 play_from/play_url |
| `site_search` | 单源搜索 | 分页 |
| `site_search_all` | **跨源聚合搜索** | 并发窗口（默认 4 源 / 每源 12s）+ 总预算 `budgetSec`（默认 22）；超预算的源标 `notSwept` 不阻塞响应 |
| `site_play` | 播放解析 | 默认走完整 `PlayResolver`（type/url/qualities/headers/subs/lrc/pic）；`raw=true` 回源原始响应 |
| `site_ping` | 测活 | 单源，返回耗时 |
| `site_action` | 源内动作 | ac=action 通道（登录/签到等源自定义） |
| `site_custom_list` | cr 列表 | 演员/系列跳转页，源 host 相对路径基座 |

**筛选用法闭环**（这是用户点名的场景）：

```
site_filters {siteKey, tid:"1"}                → 组 year 选项 [{value:"2024"},{value:"2023"}]
site_category {siteKey, tid:"1", ext:{"year":"2024"}}  → 筛选后的分页列表
```

## 四、源配置管理（source_admin_tools.dart）

| 工具 | 分类 | 说明 |
|---|---|---|
| `site_toggle` | 写 | 批量启停（禁用 ≠ 删除，配置保留） |
| `site_export` | 读 | 导出全部源为配置 JSON（迁移/备份/交其它壳子） |
| `site_web_fullscreen` | 写 | **Web 源「切过去自动全屏」按源开关**（非 Web 源拒绝；省略 enabled = 翻转） |
| `site_add` | 写 | 手动加单源（t4/cms0/cms1/web），返回新 key |
| `site_import` | 写 | 导入 TVBox/drpyS 配置 JSON，返回 added/updated |
| `site_remove` | 写（软删） | 进回收站（30 天可恢复），本地源真文件保留 |
| `trash_list` | 读 | 回收站条目 + 真源文件是否还在 |
| `trash_restore` | 写 | 按 key 批量恢复，回文件缺失提示 |
| `trash_purge` | 写（不可逆） | 彻底删除（本地源连真文件） |
| `trash_empty` | 写（不可逆） | 清空条目（**不碰**真文件） |
| `profiles_list` | 读 | 配置档 + 当前档 + 无档模式标记 |
| `profile_activate` | 写 | 整档换血 |
| `profile_refresh` | 写 | 重拉配置 |
| `profile_add` | 写 | 按 URL 添加并激活（失败回滚） |
| `profile_remove` | 写 | 删档（当前档自动切下一个） |
| `local_sources_sync` | 写 | 重扫本地源目录（all/py/qjs/dr2/dr3/web），写完源免重启 |
| `site_check` | 写（作业） | **批量检测，立即返回 jobId**；完成自动落报告 |
| `site_check_report` | 读 | 上次检测报告（verdict 过滤 / 按耗时排序 / 可选步骤明细） |
| `risk_check_report` | 读 | 脚本源风险扫描报告（评分 + 命中规则） |

`site_check` 是通用作业表的第一位用户：提交 → `job_status` 轮询（progress/phase/verdicts 汇总）→ `job_cancel` 协作式停止（内部转 `SiteChecker.stop()`，步间折返）。

## 五、媒体库（media_tools.dart）

| 工具 | 说明 |
|---|---|
| `fav_list` | 收藏倒序，可按 siteKey 过滤 |
| `history_list` | 历史 + 线路/集/进度秒，可按 siteKey 过滤 |
| `playing_now` | 当前播放：片名/源/线路/集/集 URL/内核/数据态/进度/倍速/全屏 |
| `live_list` | 电视分组 → 频道 + 备线数 + 台标 + 当前标记 + 收藏频道 |
| `live_epg` | 频道节目单：正在播 / 下一档 / 完整列表（需电视页已加载） |
| `music_status` | 当前曲/队列/播放态/进度/循环随机/挂件形态/收藏判定 |
| `music_fav_list` | 音乐收藏（歌名/歌手/直链） |
| `shelf_list` | 书架/下载条目（状态/章数进度/阅读位置），可按 novel/comic 过滤 |
| `fav_remove` / `fav_export` / `fav_import` | 精确删收藏 / 导出 JSON / 导入合并 |
| `history_remove` / `history_clear` | 精确删历史（有删除墓碑防播放中回写）/ 清空（同步作废备份快照） |

读取面全部直读 service 内存态（与 UI 同源，无第二份缓存）；`live_list` 在电视页未打开时返回 `loaded=false`（频道表随页面生命周期）。

## 六、系统运维（system_tools.dart）

| 工具 | 说明 |
|---|---|
| `plugins_list` / `plugin_toggle` | binary/native 插件 + 启用态；启停写 Pref 并失效探测缓存 |
| `services_list` / `service_logs` / `service_control` | 服务状态/pid/端口/最近错误；**日志尾部 N 行**；start/stop/restart 结构化回执 |
| `market_sources` / `market_entries` / `market_install` | 市场来源；归并条目 + 已装/本地版本/可更新（`onlyUpgradable`）；按 id 安装（等待式作业） |
| `settings_get` | 无参=全部可读快照（约 60 项）；给 key=单项（带 `writable`） |
| `settings_set` | **白名单写入**：布尔/数值带范围校验，主题类即时生效 |
| `logs_read` | 运行日志环冲（级别/模块/关键词过滤）——荣耀等 logcat 被封机型唯一通道 |
| `backup_list` / `backup_now` | 快照列表；立即导出（可选含插件文件，超窗转 jobId） |
| `cast_status` / `cast_scan` / `cast_disconnect` | DLNA 投屏状态 / 扫描 / 断开 |
| `job_list` / `job_status` / `job_cancel` | 通用作业表 + 沙盒作业表合并视图 |

**设置白名单原则**（`settingsSchema` / `_settingsWriters`）：可写键必须同时可读（能回读确认）；凭据、一次性标记、迁移位、备份元键**一律不入白名单**（如 `agentApiKey`、`mcpToken`、`siteBackup`、`disclaimerAckVersion`）。新增可写项时，先加读闭包再加写闭包，单测会自动核验"可写 ⊆ 可读"。

## 七、源开发与沙盒

`dev_tools.dart`：

| 工具 | 说明 |
|---|---|
| `read_source` | 无 path=递归列 spider 树（dr3/dr2/js/hipy/html）；给 path=读全文 |
| `write_source` | 写文件（沙箱校验，拒绝 `..`/隐藏/反斜杠）；写 dr3/ 自动入库 |
| `delete_source` | 删文件（不进回收站，不可恢复，标 destructive） |
| `dr3_run` | drpy3 源试跑 home/homeVod/category/search/detail/play/action，草稿直跑或读文件 |
| `qjs_eval` | QJS 引擎执行任意 JS（验证 so 能力 / 源片段行为） |
| `web_eval` | 活跃 Web 源页面内执行 JS（Promise-aware） |
| `sniff_url` | **嗅探任意网页直链**（两级：后台无感 → 前台人工；作业化） |

`sandbox_tools.dart`：`sandbox_status` / `sandbox_exec` / `sandbox_install` / `sandbox_job`。沙盒是停更后的关键扩展通道——用户可自行在 proot Linux 里装 Python/Node/PHP 并跑脚本源。

### 嗅探工具 `sniff_url`（两级策略，2026-10-19）

AI/MCP 需要「给个网页，把播放直链抓出来」的能力——源站常把真流藏在播放页里，纯 HTTP 拿不到。本工具复用壳子实验室「嗅探测试」的完整链路，按模式分两级：

```text
mode=background  屏外 WebView 跑（用户完全无感、看不到任何界面）
                 命中即回；未命中→ job failed
mode=foreground  可见 WebView 打开（用户自己过验证码 / 点播放 / 手势解锁）
                 页面每 2.5s 自动结算；命中→写回作业 + 自动关页
                 超时（默认 180s）或用户关页 → 写回 failed + 自动关页
mode=auto（默认） 先后台；后台未命中自动升级前台
```

**为什么必须作业化**：前台嗅探要等人操作，可能几十秒到几分钟——远超 MCP 30s 窗口。工具立即返回 `jobId`（mode=foreground/auto 升级时为 `{done:false,status:'running'}`），AI 用 `job_status` 轮询；后台命中通常数秒内 `done`。

**结果结构**：`{hit, mode: 'background'|'foreground', url, headers}`——`headers` 里可能带 `Referer`（防盗链源的必需头，取了要一起用）。

**受控前台的实现要点**（`LabSniffPageArgs.jobId` 非空即受控）：

- 页面用**已有的** `CandidateCollector` + `SniffRunner.settleBest` 结算，与实验室手动模式同一条链，不新增嗅探逻辑；
- 命中的回写有三条路都覆盖：自动结算命中、用户手点「取回直链」、以及 `dispose` 时兜底（用户直接返回/杀页面 → 作业置 failed，**绝不留 running**）；
- 自动关页只发生在受控模式；手动入口（实验室页点前台嗅探）保持原行为——结果面板留给用户复制/播放。

**不做的事**：不在前台模式里替用户点播放（那会替用户做决定且常点错元素——这是前台模式存在的理由）；不静音（用户要听到/看到画面判断是否加载成功）。

## 八、壳子控制（control_tools.dart）

| 工具 | 说明 |
|---|---|
| `app_action` | **全量 100 条自动化动作目录直接内嵌在描述里**（含导航/换源/播放/电视/音乐/插件/市场/引擎/服务/沙盒/系统/调试），与 adb 广播同一实现 |
| `ui_tap` / `ui_list` | 按语义 id 点自绘控件 / 列出当前可点 id |
| `app_dump` | 路由/tab/形态/内核/源/线路/集/数据态/控件 id |
| `app_status` | 网关端口、平台形态、源与配置档计数、内核、MCP 控制开关 |
| `app_screenshot` | PNG 截图（image content；agent 线自动剔除） |

## 九、协议层增强（mcp_server.dart）

- **annotations**：每个工具声明 `readOnlyHint` / `destructiveHint` / `idempotentHint` + 中文 `title`。客户端能据此给用户"这个操作会改数据/不可撤销"的提示，AI 也能据此决定是否需要先确认。
- **instructions**：`initialize` 响应带服务端使用说明（推荐工作顺序：先状态 → 再只读查询 → 最后动手 → 长任务走作业表）。2025-06-18 规范起客户端会把它注入模型上下文。
- 既有能力不变：Streamable HTTP、session LRU、SSE 长流与 progress 帧、Origin 校验、token 鉴权、`tools/list_changed` 广播。

## 十、长任务模式（mcp_jobs.dart）

MCP 工具响应窗口 30s（`mcp_server.dart:_toolTimeout`），超时**只截断响应、不取消执行**。因此分钟级任务必须作业化：

```dart
final job = McpJobs.create('site_check', '检测 N 源')
  ..onCancel = SiteChecker.stop;          // 协作式取消挂点
unawaited(() async {
  try {
    final r = await 长任务(onProgress: (p, phase) {
      job..progress = p..phase = phase;
      job.append(line);                   // 环形缓冲 128KB
    });
    McpJobs.finish(job, result: {'summary': ...});
  } catch (e) { McpJobs.fail(job, '$e'); }
}());
return {'jobId': job.id, 'status': 'running'};
```

消费侧：`job_status {jobId}` 轮询 → 完成态含 `result` 摘要；`job_cancel` 触发 `onCancel` 并置 `canceled`（终态不被 finish/fail 覆盖）。LRU 上限 16，只逐已完成作业。

**等待式作业（`runWithJobWait`）**适用于"通常几秒、偶尔很慢"的任务（备份导出、跨源聚合搜索）：工具内先同步等 `waitSec`（默认 22，上限 28，必须小于协议层 30s），窗口内完成直接回 `{done:true, result}`；超窗回 `{done:false, jobId, hint}`，任务**照常跑完**并落作业表，客户端改用 `job_status` 续取。这样既保留"一次调用拿结果"的爽感，又不会撞 30s 硬超时。当前使用者：`backup_now`；`site_search_all` 用「时间预算 + 未搜源标记」的等价形态（不建作业，直接标注 `notSwept`）。

**新增长任务一律挂本表**，不要新增第三套作业机制（沙盒表为历史实现，语义同构，`job_list` 已合并展示）。

## 十一、扩展手册（停更后接手者读这里）

### 加一个工具（最常见）

1. 判断归属域：内容是"读源数据"→ `source_query_tools.dart`；"改源配置"→ `source_admin_tools.dart`；"读/改用户媒体库"→ `media_tools.dart`；"系统/运维"→ `system_tools.dart`。
2. 在该域 `final List<McpToolDef> xxxTools = [...]` 末尾加一项。
3. 命名：`<域>_<动>`；只读用 list/get/read，控制用 set/add/remove/apply。
4. 用 `mcpSchema({...})` 写 schema，`mcpJson(() async { ... })` 写执行体。
5. **写工具必须显式 `control: true`**（否则单测红灯：非 control 却非只读 = 会被无门控调用）。
6. 破坏性操作加 `destructive: true`。
7. 复用现成 service 方法，**不要**在工具里重写业务逻辑。
8. 跑 `flutter test test/mcp_tool_surface_test.dart`（结构 + 基线守护）。

### 加一个可写设置项

1. `system_tools.dart` 的 `settingsSchema` 加读闭包（中文名 + `Pref.xxx`）。
2. 同一文件的 `_settingsWriters` 加写闭包（含范围校验）。
3. 可写键必须同时可读——单测自动核验。
4. **不要**把凭据/一次性标记/备份元键放进白名单。

### 加一个长任务

按 §十 模式创建 `McpJob`，务必设 `onCancel`（协作式停止），并在 `onProgress` 里更新 `progress`/`phase`/`append`。

- **恒异步**（提交即返回 jobId，如 `site_check`）→ 手写 `McpJobs.create` + `unawaited` 跑体。
- **通常快、偶尔慢**（备份、市场安装）→ 直接用 `runWithJobWait(...)`，窗内回结果、超窗回 jobId。
- **既有返回形态不能改**（如 `dr3_run`/`qjs_eval` 的 `{ok, method, result}`）→ 用 `runWithJobSoft(...)` 包一层，超窗时回 `{ok:false, pending:true, jobId}`。

后两者的 `waitSec` 默认 20，**必须留出 10s 余量**给协议层 30s 硬超时；不要设到 30。

### 加一个新引擎的源调试通道

参考 `dev_tools.dart` 的 `dr3_run`：`source`/`path` 二选一 + `method` 白名单 + 缺省参数表 + 结果 8KB 截断 + `runWithJobSoft` 兜窗（引擎排队/慢执行不应丢结果）。新引擎有自己的 `_run` 工具即可，不需要改协议层。

### 与内置 AI 助手的关系

`McpToolRegistry.agentTools` = `visibleTools` 去掉 `app_screenshot`。**加到这里就等于两条线同时生效**（MCP 客户端 + 壳内 AI 助手），不要为 AI 线单独维护工具表。

## 十二、验收锚点

单测（`flutter test`）：

- `test/mcp_tool_surface_test.dart`（18 例）：名字唯一/schema 合法/annotations 语义/门控划分/工具面规模/app_action 描述含全量动作目录/筛选工具存在/settings 白名单 ⊆ 可读清单/投影口径（filters/lines/vodList）/spider 沙箱/作业表状态机与 LRU/`runWithJobWait` 窗内完成·超窗·失败三态。
- `test/mcp_source_query_tools_test.dart`（12 例，真 socket 往返）：**筛选元数据三层结构**、分类页 ext 真正编码进请求（base64 JSON 解码对照）、详情解析选集 URL、完整 PlayResolver、聚合搜索排除不可搜源、未知源统一报错。
- `test/mcp_system_tools_test.dart`（13 例）：设置读写白名单（读回一致/越界拒绝/凭据拒写）、日志级别与关键词过滤、作业表三工具、`instructions` 与 `annotations`。
- `test/mcp_media_tools_test.dart`（10 例）：收藏导出导入闭环、精确删除、历史删除墓碑、未装载服务降级回执。
- `test/mcp_streamable_http_test.dart`：tools/list 全量可见 + 关控制开关后只剩只读集。
- `test/mcp_read_tools_test.dart`、`test/mcp_source_tools_test.dart`：既有读取件与源开发件零回归。

真机/客户端锚点：

1. `initialize` 响应含 `instructions`；`tools/list` 返回 79 项且每项有 `title`/`annotations`。
2. `site_filters {siteKey}` → 拿到筛选组；`site_category` 带 `ext` → 列表随筛选变化。
3. `site_detail` → `lines[0].episodes[0].url` 可直接喂 `site_play`。
4. `site_check` → 立即回 jobId；`job_status` 轮询到 done 且带 verdicts 汇总；`site_check_report` 可读同批结果。
5. `logs_read {query:"error"}` 能取到刚才失败那步的日志。
6. 关闭"控制类工具"开关 → `settings_set`/`app_action`/`write_source` 全部从 tools/list 消失且调用被拒；只读面照常。
7. `market_entries {onlyUpgradable:true}` 能列出可升级条目；`market_install {id}` 装完 `localVersion` 更新。
8. `live_list` → `live_epg` 能取到当前频道正在播的节目名（需电视页已打开）。
9. `backup_now` 在慢设备上返回 `{done:false, jobId}`，`job_status` 最终拿到 `{file,bytes}`。

## 十三、已知边界（不做的事）

- **不提供任意 Hive 读写**：设置走白名单，数据走语义工具（`fav_import` 等）。裸箱写入会绕过备份/快照链与一致性约束。
- **不提供任意 HTTP 请求工具**：源请求必须经 `T4Client`（要带 site ext/pwd/headers，并受本地源限速档约束）。
- **不提供 shell（宿主侧）**：宿主 shell 走 `sandbox_exec`（proot 隔离）；spider 文件读写已是沙箱化的。
- **`app_action` 不做参数 schema 化**：单工具 + 自然语言 arg 是 2026-09-25 的架构裁决（~~`AI-MCP-AUDIT` §P2-5~~，审计文档已删除），高频动作已独立成结构化工具，长尾动作留在 `app_action`。
- `site_check` 不并发多轮：引擎侧已有静态 `_checking` 守卫，本工具在提交前直接拒绝并提示读上次报告。
