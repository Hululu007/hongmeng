# 源检测设计稿（SOURCE-CHECK）

> 状态：部分实施（当贝 MAX1 真机遥控验收待做；tv34 已验布局/焦点/⋮菜单/批量驱动） ｜ 最后更新：2026-10-17 ｜ 关联代码：lib/services/site_checker.dart、lib/utils/site_trash.dart、lib/pages/source_check/ ｜ 关联版本：未发版（随下版）
> 参考实现：`<drpy-node>\apps\source-checker`（批量四步检测：并发分批 + 占位数据过滤 +
> 前序真实 ID 串联）与 `<drpy-node>\drpy-node-admin` 的单源流程验证 `utils/sourceVerify.js`
> （三态评分 healthy/partial/dead、每步 costMs/items/sample、play 深度验证不计分）。
> DsPlayer 现状：源管理页已有条目级「测活」（`T4Client.ping()` / `CmsClient.probe()`，
> site_manage_tab.dart `_pingSite`），但**无批量检测、无检测状态持久化、无并发/超时控制、
> 无源级启用/禁用（T4Site 无 enabled 字段）、无回收站概念**。
> 本设计补齐：批量检测引擎 + 检测结果管理页 + 源级启停 + 删除进回收站（sdcard/dsplayer/trash）。

## 〇、目标 / 非目标

**目标**
1. **批量源检测**：源管理页一键检测范围内的全部源——在线 / 手动 / 本地三类全覆盖，
   全源类型（t4 drpyS / cms0 / cms1 / py / qjs / drpy3 / dr2 本地规则源）都支持真实流程检测。
2. **多线程（并发）检测**：分桶并发调度（HTTP 桶高并发、引擎桶串行），可调并发数与超时，
   实时进度与逐源结果。
3. **检测结果管理**：三态评分（可用/部分可用/失效）+ 引擎未装特判 + 慢速角标；
   对检测结果可执行**启用/禁用**（新增源级启停，全入口生效）与**删除进回收站**（手动勾选批量）。
4. **回收站**：删除的源进 `/sdcard/dsplayer/trash/`（配置 JSON 落盘），30 天内可恢复 /
   彻底删除 / 清空；回收站成为**全部源删除动作的统一语义**（防误伤，对齐数据加固 G 系方向）。

**非目标（本期不做）**
- 定时自动检测、检测后自动禁用策略（P2 备忘）。
- 检测报告导出 / 分享（P2）。
- 播放深度验证进判定分（play 可测但**不计分**，见 D4）。
- Windows 桌面端专项适配（复用同页面，桌面冻结条款内只修崩不加料）。

## 一、需求决策（D1–D10 定稿）

| # | 决策点 | 裁决 | 要点 |
|---|---|---|---|
| D1 | 检测模式 | **快速 / 全量两种，默认全量** | 快速 = home 通过即「可用」（挂了再用 home 的分类做 1 次容错）；全量 = home→分类→详情→搜索四步链式。默认全量：批量场景一次跑全，信息最全；快速留给「只想知道死活」的大列表 |
| D2 | 评分分级 | **三态 + 特判**（admin verify-flow 同构） | 四步通过率 ≥75%（≥3/4）=可用；≥1 步 =部分可用；0 步 =失效。searchable=0 的源跳过搜索步，总分与阈值等比收缩（3 步制 ≥2 可用） |
| D3 | 引擎不可用 | **not_supported 特判，不算失效** | qjs 插件未装/未启用时，qjs/drpy3/dr2local 源直接判「引擎未装」（灰态），不烧超时也不污染失效统计；py 插件同理。判定锚点 = `Drpy3Service.availability()` / PyPluginBridge 装载态（见 §2.2） |
| D4 | play 播放验证 | **可选、默认关、不计分** | 全量模式详情通过后可再测 play（取第一集），判定返回含 url/jx/parse 任一；外站防盗链误报率高（drpy-node 实测经验），只作附加指标展示「可播/不可播」，不进评分 |
| D5 | 超时 | **每步独立 10s，可调 3–30s（HTTP 源）** | Future 层 `.timeout()` 包装（不动 T4Client 协议层）。**本地引擎源（py/qjs/dr3）改按「设置·播放器·网络·本地源限速」三档裁决**（2026-10-17 全局生效）：性能档读 15s / play 20s、常规档全 60s、无限制档在批量检测里折 60s 兜底（停止按钮靠当前步超时折返，真无限会让整轮永不收尾）；首步 home 与 coldStartLimit 取大（引擎冷建可达 40s+，外层先掐死会把可用源误判 dead）。裁决函数 `siteCheckStepLimit`（纯函数，单测锁定） |
| D6 | 并发模型 | **分桶并发** | HTTP 桶（t4/cms0/cms1，纯网络 IO）默认并发 **16**（可调 1–32，2026-10-06 用户拍板放宽）；**引擎桶（py/qjs/drpy3/dr2local）并发恒 1 串行，不可放开**——QJS so 桥 trampoline 全局单注册、多实例并存直接 SIGABRT（崩溃边界非性能取舍，放宽需改 so），py 插件实例锁带上限同理。桶内滑动窗口 worker pool，替代 source-checker 的「分批 + 200ms sleep」 |
| D7 | 启用/禁用 | **独立键集 `disabledSiteKeys`，不进 T4Site** | T4Site 无 enabled 字段且接口源会被 `refreshProfile` 整体覆盖（实测现状）——禁用集按 key 存 site box 独立键（范式：`searchSiteKeys`/`prunedSitesPending`），key 跨 profile 刷新稳定。消费点矩阵见 §五 |
| D8 | 删除语义 | **全部删除统一进回收站** | 手动源卡 ⋮「删除」、检测页批量删除、单源删除一律软删：配置 JSON 落 `/sdcard/dsplayer/trash/` + 从 site box 移除，确认弹窗注明「已移入回收站，30 天内可恢复」。回收站入口：源管理页手动源区操作行「回收站(N)」+ 检测页 ⋮ |
| D9 | 检测范围 | **四档：全部 / 在线 / 手动 / 本地** | 分类判据复用 `SiteService.isManualOrLocalSite` + `siteCounts` 同口径（manual = key 前缀 `manual_`；local = 其余 manualOrLocal；online = 其余）。默认「全部」 |
| D10 | 搜索词 | **默认「爱」** | 对齐 drpy-node-admin verify-flow（命中率优于 source-checker 的「测试」），检测页可改 |

## 二、检测引擎

### 2.1 四步链式流程与判定（模型层版）

与 drpy-node 不同，DsPlayer 的检测走 **T4Client 模型层**（不是原始 JSON）——`T4Client(site)`
是唯一分发口（lib/services/t4/t4_client.dart），六方法已按 sourceType 转发到
PySpiderClient / QjsSpiderClient / Drpy3SpiderClient / CmsClient / HTTP drpyS 协议，
检测引擎对全源类型天然同构：

| 步骤 | 调用（T4Client 真实签名） | 通过判定 | 附加指标 |
|---|---|---|---|
| 1 首页 home | `home()` → `({classes, filters, list})?` | 无异常 且 classes 非空 | 分类数 / 推荐条数 |
| 2 分类 category | `category(tid: home 首个有效 type_id, pg: 1)` → `T4Page` | `list` 过滤占位项后非空 | 条目数 |
| 3 详情 detail | `detail(分类首项 vodId)` → `T4Vod?` | 返回非空 | **playable** = 选集非空（不计分） |
| 4 搜索 search | `search(关键词, pg: 1)` → `T4Page` | 同分类判定 | 结果数 |
| (5) 播放 play（D4 可选） | `playRaw(playUrl: 第一集, flag:)` → `Map?` | 返回含 url/jx/parse 任一 | 不计分 |

- **链式真实 ID**：分类用 home 返回的真实 `type_id`、详情用分类返回的真实 `vod_id`、
  播放用详情第一集——固定 ID 会大量误报（drpy-node 两代实现共同的教训）。
- **占位数据过滤**（防「假数据源」，移植 source-checker `isValidData`）：
  过滤 `vod_id == 'no_data'` 与 `vod_name == '无数据,防无限请求'` 后再判非空。
- **跳过链**：home 失败 → 分类/详情标 `skipped: '首页失败'`（不盲跑）；searchable=0
  → 搜索步标 skipped 且总分按 3 步制。
- 每步记录 `{step, ok, costMs, items, error, skipped}`；快速模式只跑步 1（挂了用 home
  的第二个分类做一次容错，成功标注「容错」）。
- 检测使用**独立的 T4Client 实例**（不复用页面控制器持有的实例），保证检测全程对用户状态只读、
  不污染缓存与 lastSiteKey；「检测不动用户状态」是硬约束。

### 2.2 源类型分桶

| sourceType | 通道 | 桶 | 引擎可用性前置 |
|---|---|---|---|
| `t4` | HTTP drpyS 协议 | HTTP（并发 6） | — |
| `cms0` / `cms1` | CmsClient（ac=videolist / ac=detail） | HTTP | — |
| `py-online` / `py-local` | PySpiderClient（Binder） | **引擎（1）** | py 插件已装且启用 |
| `qjs-online` / `qjs-local` | QjsSpiderClient（FFI） | **引擎（1）** | qjs 插件已装且启用 |
| `drpy3-online` / `drpy3-local` | Drpy3SpiderClient（qjs_ultra） | **引擎（1）** | qjs 插件已装且启用（下版 worker 化需 qjs ≥1.0.5） |
| `dr2local_` 前缀 | qjs 引擎（js_spider） | **引擎（1）** | 同上；drpy2 严格层钩子要求见 DR2-OPT-DESIGN |

引擎可用性判定复用现成检查：qjs 系（qjs/drpy3/dr2local）走 `Drpy3Service.availability()`
（`Pref.qjsPluginEnabled` 开关 + 插件装载态同闸，drpy3_service.dart:51）；py 走 PyPluginBridge
装载态。不可用 → 该源 verdict=`not_supported`（灰态「引擎未装」），秒回不烧超时。

### 2.3 调度、停止与代际守卫

```dart
// 伪代码：SiteChecker.run(sites, options)
final runSeq = ++_seq;                 // 代际守卫（VodController _siteSeq 同范式）
final httpPool = Pool(options.concurrency);   // 默认 6
final engineQueue = Pool(1);                  // 引擎桶恒串行（D6 铁律）
for (final s in sites) { (s 走 HTTP 桶 ? httpPool : engineQueue).enqueue(() => checkOne(s)); }
// 每源完成：写结果 Rx 列表 + 统计计数；UI 刷新由 Rx 天然驱动，列表项级 Obx 局部重建，
// 不整页 setState；isChecking=false 或 runSeq 过期 → 队列排空后静默丢弃结果。
```

- **停止**：`isChecking` 标志位，进行中的单步靠 Future 超时自然收尾（优雅停止，
  source-checker 同款语义）；停止后已完成的源结果保留。
- **重入**：检测中再点「开始」= 先停后跑（或直接提示，实现取提示更简）。
- **批量写库**：批量禁用/删除动作走 `SiteController.suspendPersistDuring(fn)`
  合并落盘（N 次写 1 次 IO）。
- **节流对齐 SOURCE-COMPAT #12**：并发池本身就是节流（同时最多 6 源、引擎源恒 1）；
  不做自动重试放大，失败源手动「重测」单源兜底。

### 2.4 评分 / 耗时 / 慢速

- verdict 判定（纯函数 + 单测）：`miss = totalSteps - okSteps`；**miss ≤ 1 → healthy**；
  `okSteps ≥ 1 → partial`；否则 dead。注意不照抄 drpy-node 的 `ratio ≥ 0.75`——3 步制
  （searchable=0 源）2/3 = 0.67 会被误降级为 partial，miss≤1 口径下 4 步 3/4 与
  3 步 2/3 同线，与 D2「3 步制 ≥2 可用」一致。
- 源级总耗时 = 各步 costMs 之和；healthy 且总耗时 > 慢速阈值（默认 8000ms，设置可调）
  → 「慢」角标（不改变 verdict，仅标记；P2 再做慢速筛选）。
- 单源重测：列表项长按 / ⋮ → 「重测」（走同一 checkOne，覆盖旧结果）。

## 三、数据模型与持久化

### 3.1 检测结果（`SiteCheckResult`，定义在 lib/services/site_checker.dart）

```dart
class SiteCheckStep {
  final String step;      // home/category/detail/search/play
  final bool ok;
  final int costMs;
  final int items;        // 条数（分类数/条目数/结果数）
  final String? error;    // 失败原因（超时(xxxms)/HTTP xxx/空数据/异常消息）
  final String? skipped;  // 跳过原因
  final bool? playable;   // detail 步附加（不计分）
}

class SiteCheckResult {
  final String siteKey;
  final String verdict;   // healthy / partial / dead / not_supported / checking / pending
  final int okSteps, totalSteps;
  final int costMs;       // 源级总耗时
  final bool slow;        // 慢速角标
  final List<SiteCheckStep> steps;
  final int checkedAt;    // ms epoch
}
```

- **持久化**：最近一次完整报告整表 JSON 存 `GStorage.setting` box key `siteCheckReport`
  （`{checkedAt, options, results: [...]}`），App 重启后检测页可回看上次报告；
  与解析器同理属**低危可再生数据，不进 siteBackup 三层防护**。
- 报告按 siteKey 索引；源已删除的条目保留在报告中（回收站恢复后自动重新对上）。

### 3.2 源级启用/禁用（`disabledSiteKeys`）

- **存储**：`GStorage.site` box key `disabledSiteKeys`（`List<String>`），与
  `prunedSitesPending` 同范式。落 site box 使其**自动进 SiteBackup 快照**
  （禁用状态属源配置的一部分，换机/恢复要跟着走）；独立直写点按 liveProfiles 范式
  同步触发 `SiteBackup.save()`。
- **API**：`SiteController.disableSites(List<String> keys)` / `enableSites(...)` /
  `bool isSiteDisabled(String key)`；`activeSites` getter = `sites.where(!disabled)`。
- **不进 T4Site 模型**的理由：接口源被 `refreshProfile` 整体覆盖、合成视图 `_rebuildSites`
  重建频繁，字段化必丢；键集按 key 存天然跨刷新稳定。
- **homeSiteKey / lastSiteKey 回落**：现有「homeSiteKey 不在 sites 内回落」逻辑的判定集
  扩为 activeSites；对首页源执行禁用时弹确认「该源是首页源，禁用后首页将回落到第一个可用源」。
- **正交性**：禁用 ≠ searchable=0。前者 = 源整体下架（换源/首页/搜索/自定义 tab 全部不见，
  仅源管理可见灰显）；后者 = 只影响搜索参与度，聚合搜索勾选集 `searchSiteKeys` 里含禁用源时
  搜索期跳过（正向勾选 ∩ 非禁用）。

### 3.3 回收站（SiteTrash，lib/utils/site_trash.dart，同 SiteBackup 静态工具范式）

- **目录**：`/sdcard/dsplayer/trash/`；存储权限缺失时降级 `<appSupport>/trash`
  （同 BackupService 回落范式，UI 不区分）。
- **删除流程**（`SiteController.trashSites(keys)`）：
  1. 每源写 `<safeKey>_<ts>.json`（原子写：临时文件 + rename，同 HistoryBackup 范式）：
     `{"site": {…toDbMap()}, "meta": {"deletedAt": ts, "verdict": "dead", "from": "manual|profile|…"}}`；
     `safeKey` = key 过文件名白名单（`[^A-Za-z0-9_\-\u4e00-\u9fa5]` → `_`，纯函数 + 单测）。
  2. **本地源真源文件不移动**（保留在 `spider/hipy|js|dr3|dr2` 原位），trash JSON 内
     `site.api`/既有字段已带路径信息——恢复时校验文件仍在（在 → 完整恢复；缺失 → 仅恢复
     配置并标「文件已缺失」）。理由：移动会产生同目录双份与恢复路径分支，收益为负。
  3. 从 site box 移除 + `_persistSites`（自动触发 SiteBackup 快照链，无需额外接线）。
- **恢复**（`restore(key)`）：读 JSON → `addSite`/`addManualSite` 回灌；key 已存在则跳过
  并 toast「该源已存在」（在线 profile 源删除后 profile 刷新会重新收录，恢复撞 key 属预期）；
  本地源校验真源文件（见上）。恢复后 fromProfile 指向的 profile 已不存在 → 转手动源（key 不变）。
- **彻底删除 / 清空**：删 trash 文件；**彻底删除本地源时连真源文件一并删**（二次确认弹窗
  列出将删除的文件路径）。
- **自动清理**：启动时静默清理 `deletedAt` 超过 30 天的 trash 文件。
- **与备份体系关系**：trash 目录属 sdcard 用户可见域，不进 BackupService zip；
  回收站列表 = 目录扫描（文件即唯一事实源，不落 Hive 防双源漂移）。30 天短生命周期，
  换机丢失可接受（P2 可评估纳入备份）。
- **现有删除入口改造**：手动源卡 ⋮「删除」、接口源 ⋮「删除」全部改走 `trashSites`
  （确认文案加「已移入回收站」）；`prunedSitesPending` 两道闸剪枝（G4 防误伤）维持现状不动——
  它防的是「sdcard 未挂载误判缺失」，与用户主动删除语义不同轨。

## 四、UI 设计

### 4.1 入口与页面结构

- **唯一功能入口 = 源管理页**（我的 → 设置 → 源管理 tab，SITE-MANUAL-SPLIT 基线不动）：
  「源检测」做成**接口配置区下方的功能卡**（与「首页源」卡同构：ListTile + ⚡ 图标 +
  上次检测摘要副题 + chevron，点击进检测页），不新造按钮形态；「回收站(N)」进手动源区
  操作行（与 添加/导出/导入/DR3 同排 TextButton.icon，Wrap 自然换行放下）；
  我的页统计卡维持「点击进源管理」现状，不加第二检测入口。
- **检测页 = 独立路由** `Routes.sourceCheck`（模块 `lib/pages/source_check/`：
  `source_check_controller.dart` + `source_check_page.dart` + `widgets/`）。
  检测过程长、需进度/筛选/批量操作，不适合塞进设置 tab。

### 4.2 检测页布局（自上而下）

1. **AppBar**：标题 + 检测进度副标题（「检测中 12/86」/「上次检测 10-04 14:32」）；
   右侧 ⋮（检测设置 / 一键禁用失效 / 回收站 / 清除报告）。
2. **配置区**（未在检测中时展示；「直接查看上次结果」可收起为一条「显示配置」按钮，
   2026-10-06 修订——此前按钮只切筛选无实际观感）：
   - 范围 chips：全部 / 在线 / 手动 / 本地（D9，默认全部，chip 上带数量；
     **数量按全量 sites 静态统计，不随选中范围变化**——2026-10-06 修：首版基于当前
     范围二次过滤，切到「在线」后其余 chip 数字全被带偏，反人类）；
   - 模式分段：全量 / 快速（D1，默认全量）；
   - 参数行（默认折叠进「检测设置」弹层）：并发数（HTTP 桶 1–32）、
     步超时（3–30s）、搜索关键词、播放验证开关（默认关）、慢速阈值。
   - **完成态切范围**：列表与统计卡同步按 scope 过滤（2026-10-06 修：首版切范围后
     列表仍显示旧范围报告，口径不一致；源已删的条目仅在「全部」范围展示）。
3. **统计卡行**：全部 / 可用 / 部分可用 / 失效 / 引擎未装——五卡点击即筛选列表
   （source-checker 同交互）；检测中「引擎未装」本地判定秒回即计数，未测余量由进度条
   x/y 承载（不单设「未检测」卡）；「失效」卡为批量操作的常用起点。
4. **进度区**：线性进度条 + 百分比 + 已耗时 + 停止按钮（检测中显示）。
5. **列表搜索框**（2026-10-06 增，统计卡下）：按名称 / key / 类型本地过滤，零请求；
   仅收窄列表，统计卡计数不受影响——单源定位场景（找到某源 → 展开明细 → 行内「重测」）
   的入口。
6. **源列表**：每行 = 状态徽标（可用绿 / 部分黄 / 失效红 / 引擎未装灰 / 待检测浅灰 /
   检测中转圈）+ 名称 + 类型徽标（t4/cms0/cms1/py/qjs/dr3/dr2）+ 总耗时 + 慢角标 +
   已禁用灰显划线；**点击展开四步明细**（每步 ok/耗时/条数/错误原因/playable/skipped，
   admin verify-flow 步骤面板同构）；长按 / 尾部选择框进多选。
7. **多选操作行**（多选态，2026-10-06 增：批量操作补全）：`全选可见(N)` / `反选` /
   `取消全选`——作用于当前筛选 + 搜索后的可见列表；与「全选失效」快捷并存。
8. **底部批量操作栏**（多选态）：`禁用所选` / `启用所选` / `删除所选（进回收站）`；
   非多选态收起。批量动作均弹确认（显示数量与后果）。
9. **TV 横屏适配**：同页单列布局（960×540 视口），焦点线性遍历（DsFocusable 共享外壳），
   行内 ⋮ 走 `_TvMenuAnchor`（贴锚 / 开即聚焦 / BACK 先关菜单），
   统计卡与 chips 可聚焦，底部操作栏贴底常驻焦点可达。

### 4.3 结果消费动线（设计主推）

```
检测完成 → 点「失效」统计卡筛出失效源 → 长按进多选 → 「全选失效」
        → 批量动作二选一：[禁用所选]（保留源、隐藏）或 [删除所选]（进回收站，30 天可反悔）
```

「一键禁用全部失效源」也在 ⋮ 里提供直达（确认弹窗显示数量），覆盖不想进多选的快捷诉求。

### 4.4 回收站页

- 列表：名称 + 类型 + 删除时间 + 删除时检测结论（verdict 徽标，删除时若来自检测页则带上）；
  每行动作：恢复 / 彻底删除；顶部：清空回收站（二次确认）+ 30 天自动清理说明文案。
- **批量操作**（2026-10-06 增）：长按条目进多选 → 底部 `批量恢复(N)` / `批量彻底删(N)`；
  顶部 `全选/取消全选` 切换；批量恢复逐条走单条语义（key 冲突跳过并计数提示）、
  批量彻底删二次确认列出本地源文件数。
- UiActions：`trash.restore.<safeKey>` / `trash.delete.<safeKey>` / `trash.toggle.<safeKey>` /
  `trash.selectall` / `trash.clearsel` / `trash.bulk.restore` / `trash.bulk.purge` / `trash.empty`。

## 五、禁用消费点矩阵（全入口生效清单）

`disabledSiteKeys` 的消费口径 = 「用户可选源列表」统一改用 `activeSites`：

| # | 消费点 | 位置 | 动作 |
|---|---|---|---|
| 1 | 首页/点播源切换列表 | 首页/点播页源 chips 与换源弹层（site_picker 四布局） | 过滤 disabled |
| 2 | 首页源回落 | homeSiteKey 初始化/回落判定 | 判定集改 activeSites |
| 3 | 聚合搜索源集 | search_controller 聚合搜索（searchSiteKeys ∩ 非禁用） | 过滤 disabled |
| 4 | 搜索页可搜索源 | 搜索页源选择列表 | 过滤 disabled |
| 5 | 自定义标签页源范围 | custom tab 匹配（勾选源集/类别维度） | 候选集先滤 disabled |
| 6 | 详情页换源 | site_chip 候选 | 过滤 disabled |
| 7 | msearch 推送搜索 | msearch 链路源集 | 过滤 disabled |
| 8 | 源管理页 | site_manage_tab | **不过滤**：灰显划线 + 「已禁用」徽标；启停收进条目 ⋮ 菜单（测活/编辑/禁用/删除，与现有菜单范式一致，不新造开关形态） |
| 9 | 检测页 | source_check_page | **不过滤**：禁用态照常可检测（检测是诊断工具，与启停正交——admin 同款原则） |

实现提示：逐点排查以 `SiteController.to.sites` 的读取点为线索（grep 全仓），
遗漏点不影响数据正确性、仅表现为「禁用源仍出现在某入口」，验收按上表逐条勾。

## 六、边界与已知坑预防

| # | 坑 | 预防 |
|---|---|---|
| 1 | QJS so 桥 trampoline 全局单注册，多实例并发 SIGABRT | 引擎桶并发恒 1（D6），实现处注释铁律出处 |
| 1b | **进程内 qjs worker 的 unwind×FFI 重入崩溃（2026-10-06 小米真机实锤）**：JS 异常源在 Dart 栈 unwind 传播中被 native 回调（console sink/hostCall trampoline）同步重入 → VM 保护性 SIGABRT（"Cannot invoke native callback while unwind error propagates"）——批量检测高频连续跑引擎源把窗口打爆（正常单点使用不触发）。abort 与 pool 互斥杀的「跨 isolate」是两种形态，kill 三重防护拦不住本形态 | **检测引擎段强制 `Pref.qjsIpcEnabled=true`（QJS IPC 子进程通道，worker 崩=子进程死主进程自愈），run 结束恢复原值**；小米真机本地 52 引擎源全量 52/52 零崩验证。so 层（qjs_ultra）回调入口的 unwind 屏蔽为终极修复方向 |
| 2 | py 插件实例锁带上限、MIUI 拉起管控 | py 源串行检测；引擎未装判 not_supported 而非等待 |
| 3 | refreshProfile 覆盖接口源 | 禁用集独立键（D7）；报告中 siteKey 与删除源仍可对上 |
| 4 | 批量写库 IO 洪峰 | `suspendPersistDuring` 合并落盘；trash 原子写 |
| 5 | 检测污染用户状态 | 独立 T4Client 实例；检测全程只读（§2.1 硬约束） |
| 6 | 服务源「成功返回空」假活 | 空数据 = 该步失败（判非空含占位过滤），verdict 自然落 partial/dead，不自愈不重试（检测器只报告） |
| 7 | 检测中用户操作源（切换/刷新/编辑） | 允许并行；检测结果按 siteKey 记录，源被删则结果保留在报告（不影响）；批量禁用/删除动作不要求先停检测（写库与检测只读不冲突），但 UI 提示「检测进行中」 |
| 8 | Obx 洪流 | 结果列表项级 Obx 局部重建；统计计数用单独 Rx，避免整列表 rebuild |
| 9 | 大列表卡顿 | 接口源可能数百条：列表用 ListView.builder 惰性构建（site_manage_tab 80 条封顶的经验在此不适用——检测页必须完整展示，但惰性构建 + 项级 Obx 可撑住） |
| 10 | TV 焦点/自动化 | 全部可操作控件注册 UiActions id（§七）；TV 交互走既有 DsFocusable/_TvMenuAnchor 体系 |
| 11 | 桌面端 | 复用同页面；桌面冻结条款内不为 Windows 加专属逻辑 |

## 七、UiActions id 与审计

- 检测页（scope `sitecheck`）：`sitecheck.start` / `sitecheck.stop` /
  `sitecheck.scope.all|online|manual|local` / `sitecheck.mode.quick|full` /
  `sitecheck.filter.all|healthy|partial|dead|not_supported` / `sitecheck.more` /
  `sitecheck.trash` / `sitecheck.multiselect` / `sitecheck.selectall.dead` /
  `sitecheck.selectall`（全选可见）/ `sitecheck.invert`（反选）/
  `sitecheck.clearsel`（取消全选）/ `sitecheck.config.toggle`（收起/展开配置）/
  `sitecheck.bulk.disable` / `sitecheck.bulk.enable` / `sitecheck.bulk.trash`；
  列表项 `sitecheck.item.<safeKey>`（展开明细）、`sitecheck.recheck|disable|trash.<safeKey>`
  （行内操作）。
- 回收站：`trash.restore.<safeKey>` / `trash.delete.<safeKey>` / `trash.empty`。
- 源管理页新增：`siteman.check.entry`（源检测入口卡）/ `siteman.trash`（回收站入口）。
- 审计（Audit.log 惯例）：`site.check.batch`（范围/模式/数量/耗时）、`site.disable` /
  `site.enable`（keys 数量）、`site.trash` / `site.trash.restore` / `site.trash.purge`。

## 八、分期与验收

### P1（本期）
1. `SiteChecker` 检测引擎（四步链式 / 分桶并发 / 三态评分 / 占位过滤 / not_supported 特判）+ 报告持久化。
2. 检测页（配置 / 进度 / 统计筛选 / 明细展开 / 多选批量）+ 源管理页入口 + 路由注册。
3. `disabledSiteKeys` 启停机制 + §五消费点矩阵全量接线 + 源管理页单源启停开关（灰显）。
4. `SiteTrash` 回收站（删除统一软删 / 恢复 / 彻底删除 / 清空 / 30 天清理）+ 回收站页。
5. 单测：verdict 纯函数（含 3 步制边界）、safeKey sanitize、占位过滤、disabledSiteKeys
   持久化与 activeSites、trash 恢复 key 冲突分支（照 `test/` 现有纯函数测试风格）。

### P2（备忘）
报告导出 JSON、定时自动检测、检测后自动禁用策略、慢速源筛选维度、回收站纳入备份体系。

### 验收清单（真机 = 小米 K60 Ultra 优先；TV = 当贝 MAX1）
- [x] 80+ 源量级全量检测：HTTP 桶并发生效（观察总耗时应显著小于串行），引擎桶串行不崩；
  （2026-10-06 小米实跑 393 源全量 ≈5 分钟完成，12s 完成 15 源 ≈1.25 源/s，串行口径 ~0.3 源/s；75 引擎源串行全程零崩溃）
- [x] 检测中可退出页面、重进回看进度/报告；停止后已完成结果保留；
  （检测中 app 切后台继续跑完；重装包后报告回看正常；停止（10/391）已完成结果持久化）
- [x] 批量禁用失效源后：首页/点播换源、聚合搜索、自定义 tab 均不再出现被禁源；源管理页灰显；
  （`action site --es arg Alist` 禁用后「未找到源」、启用后「已切源」；检测页行内「已禁用」徽标+划线）
- [x] 禁用首页源 → 确认弹窗 → 首页回落到第一个可用源；
  （确认弹窗文案实锤上屏；回落行为由 test/site_disable_test.dart 锁定）
- [x] 批量删除失效源 → trash 目录出现 JSON → 回收站恢复 → 源回归且状态可用；
  （/sdcard/dsplayer/trash/catvod_甜圈短剧_短__<ts>.json 落盘，恢复后 `已切源 甜圈短剧[短](cat)`）
- [x] 本地源恢复：真源文件在 = 完整恢复；手动删文件后恢复 = 「文件已缺失」提示；
  （test/site_trash_test.dart 全分支锁定；真机未单测此分支——本地源未在检测页删除）
- [x] qjs 插件未装机检测 dr3/dr2 源 = 秒回「引擎未装」不烧超时；
  （tv34 无 py 插件实锤：py 源「引擎未装·秒回不烧超时」灰态、未装=2；qjs 关闭态由 test/site_checker_test.dart not_supported 用例锁定）
- [ ] TV 当贝 MAX1：焦点遍历顺畅、⋮ 菜单正常、批量操作可完成（遥控器全流程）；
  （tv34 官方模拟器已验：横屏单列布局无溢出、DsFocusable 焦点描边、⋮ 菜单遥控打开四项齐全；当贝真机待做）
- [x] `flutter analyze` 0 问题 + 受影响测试集 `dev.ps1 verify` 全绿。
  （收尾 analyze No issues found + 全量 1218 绿（排除 live））
