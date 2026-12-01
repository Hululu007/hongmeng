# 解析管理设计稿（PARSE-MANAGE）

> 状态：已实施 ｜ 最后更新：2026-09-20 ｜ 关联代码：lib/services/t4/parse_manager.dart
> 参考实现：DrPlayer（同作者 Vue3 Web 播放器，`<DrPlayer>\dashboard\src\views\Parser.vue`
> + `stores/parser.js`）。其「解析」页是一套用户自定义 jx 解析接口管理系统：增删改查、启停、
> 拖拽排序、TVBox 生态 `parses` JSON 导入导出，播放时 `jx=1` 从启用的解析器中选一个
> （上次手选 > 列表第一个），json 型拼 URL 直解、嗅探型拼好后交 WebView 嗅探。
>
> DsPlayer 现状：`jx=1` → `ParserService.tryParse`（仅当 url 含 `url=` 时盲试 json 直解，
> `lib/services/t4/parser_service.dart:10`）→ 失败即把 jx url 直接当网页嗅探
> （`lib/pages/detail/detail_controller.dart:374-395`）。**无解析器列表概念、无管理 UI**。
> 本设计把 DrPlayer 的解析管理移植过来，插在「jx=1」与「嗅探」之间。

## 〇、目标 / 非目标

**目标**
1. 解析器列表（jx 解析接口）的用户管理：增删改查、启停、排序、导入导出。
2. `jx=1` 播放链路接入解析器列表：手选优先 + 失败自动轮询 + **播放器控制栏手动切换**
   （exo/mpv 双内核通用入口，D6）。
3. **官源/非官源分流**：主流平台（爱优腾芒哔）的 jx=1 只走 flag 匹配的解析器、禁嗅探；
   非官源保留现状嗅探兜底。
4. 源配置解析器：drpyS 配置 JSON 自带 `parses` 字段，随 profile 拉取并入解析池。

**非目标（本期不做，见 §七 P2 备忘）**
- json 解析器的进阶取值路径（urlPath/headersPath/qualitiesPath）——DrPlayer UI 未暴露。
- 批量解析测试、嗅探型解析器测试、文件级导入导出。
- 源配置解析器的单条启停/编辑（v1 只读展示，见 §4.3）。

## 一、需求决策（2026-09-07 问答定稿 D1–D4；2026-09-08 用户裁决补充 D5–D7）

| # | 决策点 | 裁决 | 要点 |
|---|---|---|---|
| D1 | 解析器选择策略 | **手选优先 + 失败自动轮询 + 播放器控制栏手动切换** | 默认用上次选中；失败自动试下一个启用的；全部失败走兜底（切换入口形态以 D6 为准） |
| D2 | 无解析器可用时 | **官源/非官源分流** | 官源（爱优腾芒哔）：jx=1 **不嗅探**，无可用解析器直接提示配置；非官源：可尝试嗅探，嗅探不了报错 |
| D3 | 字段深度 | **完整对齐含 flag** | 解析器声明支持的平台标识（预置 优酷/腾讯/爱奇艺/芒果/哔哩），官源场景按 flag 过滤 |
| D4 | 列表来源 | **源配置 parses 拉取 + 手动导入/增改** | drpyS 配置 JSON 有输出 `parses` 字段，随 profile 拉取；手动增删改/JSON 导入并存 |
| D5 | 单解析器超时 | **15s 硬顶（2026-09-08 裁决）** | json 型请求超时 15s；嗅探型嗅探超时覆写 15s（`webSniff` 加可选参数）。超时 = 该解析器失败，进下一个/兜底；**不做总预算**（60s 与无上限都否——轮询总时长 = N×15s，效率靠排序管理） |
| D6 | 切换入口 | **播放器控制栏通用（双内核，2026-09-08 裁决）** | exo/mpv 控制栏各加「解析」按钮 + bottom sheet，行为一致；对标 TVBox 播放中切解析的主流体验；详情页线路行入口**不做**（唯一入口在控制栏，避免双入口维护） |
| D7 | TVBox 对标 | **json 响应 header 透传** | TVBox 主流 json 解析响应为 `{code,url,header}`——`header` 字段（map）并入该直链的播放请求头（exo `httpHeaders` / MPV `setMediaHeader` 均现成支持），只取 url 是 DrPlayer 的裁剪、TVBox 生态直链常带防盗链头 |

## 二、数据模型与持久化

### 2.1 模型（`T4Parser`，定义在 `lib/services/t4/parse_manager.dart`）

```dart
class T4Parser {
  final String id;                   // 'p_<microsecondsSinceEpoch>'，导入冲突时重新生成
  final String name;                 // 展示名，必填
  final String url;                  // 解析接口前缀，必填；支持 {url} 占位（无占位 = 尾拼 enc(target)）
  final int type;                    // 0=嗅探型（拼好后交 WebView 嗅探） 1=json 型（GET 取直链）；
                                     //   兼容字符串 '0'/'1' 与数字（TVBox parses 原生形态）
  final List<String> flags;          // 支持的平台标识，空 = 未声明（官源场景不参与，见 §3.2）
  final Map<String, String> header;  // 可选请求头（json 型 HTTP 注入；嗅探型本期不注入，见 §七）
  bool enabled;                      // 默认 true
  final bool fromProfile;            // true = 来自源配置 parses（只读项，不落用户列表）
}
```

### 2.2 存储（`GStorage.setting` box）

- 用户列表：key `parsers`，整表 JSON 数组（数组顺序即轮询顺序），内层字段形态与 TVBox
  `parses` 一致：`{name,url,type,ext:{flag:[...]},header,enabled,id}`。
- 上次手选：key `parserLastSelected` 存解析器 `id`（被删/禁用 id 视为无记忆）。
- 源配置 parses：key `profileParses:<profileId>` 存 `GStorage.site` box（与
  `profileSites:<id>` 同构同生命周期，profile 删除时一并清理）。
- 不并入 `siteBackup` 快照：解析器属低危可再生数据（可重新导入/重新拉取），不进三层防护
  体系；setting/site box 本身在 `GStorage._openSafe` 单箱损坏隔离保护内。

### 2.3 平台判定表（官源识别，纯函数 + 单测）

> **2026-09-08 用户裁决优化（对齐 DrPlayer「是否正版」规则）**：判定输入收窄为
> **jx=1 响应的 url（待解析页链接）本身**，整串词边界匹配平台域名（目标页域名在
> query 里、编码/未编码均命中；`\b`+`(?!\w)` 边界避免 example.com 误命中 le.com
> 这类子串）。线路名关键词判定废弃。域名清单扩至 12 平台（新增 搜狐/西瓜/PPTV/
> 咪咕/乐视/1905/风行），编辑 UI 平台多选同步扩至 12 项。

| 平台 | flag 标识 | 域名特征 |
|---|---|---|
| 优酷 | `youku` | youku.com |
| 腾讯 | `qq` | qq.com |
| 爱奇艺 | `iqiyi` | iqiyi.com |
| 芒果TV | `mgtv` | mgtv.com |
| 哔哩哔哩 | `bilibili` | bilibili.com / b23.tv |
| 搜狐 | `sohu` | sohu.com |
| 西瓜视频 | `ixigua` | ixigua.com |
| PPTV | `pptv` | pptv.com |
| 咪咕视频 | `migu` | miguvideo.com |
| 乐视 | `le` | le.com |
| 1905电影网 | `1905` | 1905.com |
| 风行 | `fun` | fun.tv |

- 管理页编辑 UI 的平台多选即此 12 项（存 flag 标识，展示中文名）；未列入表中自定义
  flag 值允许保存（不参与官源判定，仅作声明）。

### 2.4 服务（`ParseManager extends GetxService`，常驻单例）

```dart
List<T4Parser> parsers;                     // 用户本地列表（RxList）
List<T4Parser> profileParses;               // active profile 的源配置解析器（RxList，只读）
T4Parser? get lastSelected;                 // id → 在任一池中且 enabled 才返回
void select(String id);                     // 记忆手选
void applyProfileParses(List<T4Parser>);    // SiteService 拉取/切换 profile 后回调注入
List<T4Parser> resolvePool({String? platformFlag});  // 解析池（见下）
// add/update/remove/toggle/reorder/importFromJson/exportJson → 每次变更即 put('parsers', …)
```

**解析池拼接顺序**（`resolvePool`）：上次手选（若 enabled 且平台匹配）→ 用户本地 enabled
列表 → active profile 的源配置 parses（enabled）。`platformFlag` 非空时整体过滤
`flags.contains(platformFlag)`（官源场景）。

## 三、播放链路改造（核心）

### 3.1 json 型直解（`ParserService` 扩展）

```dart
/// json 直链解析结果：url + 播放请求头（TVBox 主流响应 {code,url,header}，
/// header 可空；D7 裁决透传到播放内核）
class ParserDirect {
  final String url;
  final Map<String, String> headers;
}

/// 按解析器直解：GET 拼 URL，响应 json 的 url 字段取直链、header 字段取
/// 播放请求头；失败返回 null
static Future<ParserDirect?> tryParseWith(T4Parser p, String targetUrl)
```

行为对齐 TVBox 主流 json 解析（含 DrPlayer `api/services/parser.js`）：
- 完整地址：`p.url` 含 `{url}` 占位 → 替换；否则尾拼 `encodeURIComponent(targetUrl)`。
- 请求头：默认桌面 Chrome UA + `Referer: 完整地址`，再被 `p.header` 逐键覆盖。
- 响应 `json['url']`（点分路径取值复用现有 `_extractUrl`），非 http 视为失败；
  **请求超时 15s（D5）**。
- 响应 `header` 字段（map<string,string>，TVBox 主流防盗链形态）→
  `ParserDirect.headers` 由宿主层并入播放请求头（exo `networkUrl(httpHeaders:)` /
  MPV `NativePlayer.setMediaHeader` 均现成支持）；缺失 = 空表不注入。
- 现有 `tryParse`（盲试）原样保留——仅作 §3.2 非官源兜底序列的一环，不删。

### 3.2 jx=1 编排（`detail_controller` 的 `PlayType.parse` 分支重写）

```
jx=1 → platformFlag = 官源判定（§2.3，输入 = 响应 jx url 本身）
│
├─ 官源（命中平台域名）：
│    池 = resolvePool() 全池 → flag 声明匹配的专用解析器优先；
│    专用池为空回落全池（新平台解析器普遍未声明 flag，保证正版正常触发解析）
│    手选（D6）不受 flag 过滤限制（明确指定语义优先）
│    全池为空 → toast「该平台需要专用解析接口，请前往解析管理配置」，结束
│    池非空 → 顺序轮询（json 型 tryParseWith / 嗅探型 webSniff，均 15s/个硬顶 D5）
│              命中即 applyProxy（含 ParserDirect.headers 合并）→ 开播
│              全部失败 → toast「该平台的解析接口均失败，可换线路或更换解析接口」，结束
│              【全程禁嗅探兜底——官源页面对嗅探无意义，不浪费等待】
│
└─ 非官源：
     池 = resolvePool()                       // 全量：手选 > 本地 > 源配置
     顺序轮询（同上，15s/个硬顶；无总预算——N 个最坏 N×15s，效率靠排序管理 D5）
     池耗尽 → 兜底 = 现状行为原样：
       tryParse(parseUrl) 盲试 → 直接嗅探 parseUrl（webSniff 内部含一次自动重载重试）
       仍失败 = 现状 toast（可尝试换线路）——零回归
```

- 解析序列为纯顺序逻辑，抽成纯函数放 `parse_manager.dart`；嗅探能力以**函数类型
  参数注入**（如 `Future<SniffOutcome?> Function(String url, {Duration? timeout})`），
  由 detail_controller 宿主层在调用编排时把 `SniffRunner.webSniff` 传入——
  **`parse_manager.dart` 禁止 import `pages/`（services → pages 反向依赖，阶段 E
  player_kernel 同款先例）**；`ParserService` 同在 services 层可直引。官源判定表
  与池过滤同入离线单测。
- 单解析器失败定义：json 型 = 请求异常/**15s 超时**/响应无直链；嗅探型 =
  `webSniff` **15s 超时**（`webSniff` 加可选 `timeout` 参数覆写嗅探超时设置，
  不传行为不变）或未命中（`switchLine` 语义**不**在此消费——那是 parse=1 源内
  换线路提示，jx 场景换解析器优先于换线路）。
- 轮询期间 resolving 转圈静默执行，不做逐个 toast（吵）；轮询总时长 = N×15s
  无总预算（D5 裁决：60s 总预算与不设上限都太极端），用户靠「排序」控制列表效率。

### 3.3 手动切换（播放器控制栏通用入口，exo/mpv 双内核——D6）

- **入口 = 两个内核控制栏各加「解析」图标按钮**：
  - Exo：`lib/plugin/player_kernel/exo_video_view.dart` 控制栏（UiActions scope `exo`/`exo_fs`）；
  - MPV：`lib/plugin/mpv_kernel/mpv_video_view.dart` 控制栏（scope `mpv`/`mpv_fs`）。
  - 显示条件由宿主计算并透传：`kernel_view.dart` 的 `buildKernelView` 加
    `showParserButton`（宿主：`当前结果 type == parse` 或 `解析池非空`）与
    `onParserTap` 两个透传参数——**参数透传链三级（kernel_view → 各内核视图 →
    控制栏），加参数时三级都要核对（全屏参数手抄漏一级静默失效的已知坑）**。
  - UiActions 同步注册 `parser` id 到上述四个 scope（回调同款；CLAUDE.md 约定：
    新增自绘控件必须注册 id，DebugAutomation `tap parser` 可直接驱动）。
- 点击弹 bottom sheet（宿主 context `showModalBottomSheet`；项目约定无
  `Get.dialog`，SmartDialog 仅 toast）：解析器列表按解析池顺序，当前选中高亮，
  本地/源配置来源分组或徽章区分（源配置项只读），底部「管理解析器」跳设置管理页。
- 选中行为：`ParseManager.select(id)` 记忆 → **仅用该解析器**重新解析当前集并播放
  （重解析取当前 `lineIndex/episodeIndex` 的选集重走 resolve，jx 编排只跑这一个，
  失败不轮询，toast 提示可换其他解析器/线路；手选 = 明确指定语义）。
- 切换不打断现有播放：sheet 内选择前画面照常；确认后才中断重解析。
- 对齐 TVBox 播放中切解析的主流体验（DrPlayer 为播放器头部选择器，本仓无头部
  常驻条，控制栏是等价落点）；详情页线路行入口**不做**（唯一入口在控制栏）。

## 四、解析管理页 UI（`lib/pages/settings/parse_manage_page.dart`）

入口：设置 → 播放 tab「嗅探与解析」组（`player_tab.dart:180-195`）加 ListTile「解析管理」，
subtitle「jx 解析接口，官源走匹配解析，非官源失败回落嗅探」，与「站点嗅探规则」并列同构。

### 4.1 我的解析器（上半区，可编辑）

- 列表：卡片行 = 名称 + 类型徽章（JSON/嗅探）+ 平台 flag 徽章（如「腾讯/优酷」）+ URL
  单行摘要 + 启停 Switch + 点行进编辑；`ReorderableListView` 长按拖拽排序（框架自带零依赖，
  落库即存）。
- AppBar：+ 添加；溢出菜单 = 全部启用 / 全部停用 / 导入 / 导出。
- 编辑对话框：名称（必填）、URL（必填，`http(s)` 校验）、类型单选（json/嗅探）、
  平台多选（优酷/腾讯/爱奇艺/芒果TV/哔哩哔哩，预置五项，可自建自由文本）、
  请求头（多行文本，`jsonDecode` 即时校验，非法禁保存；嗅探型时提示「本期不生效」）。

### 4.2 导入/导出（剪贴板双向，零依赖）

- 导出：`{"parses":[{name,url,type,ext:{flag:[...]},header,enabled}...],"exportTime","version":"1.0"}`
  复制到剪贴板 + toast。内层字段名与 TVBox/DrPlayer 完全一致，互导无损。
- 导入：对话框粘贴 JSON（TVBox `parses` 结构或本工具导出结构）→ 解析校验 → 追加合并
  （新 id、`enabled=true` 强制、type 数字/字符串兼容、`ext.flag` 数组或缺失兼容），
  汇总 toast「导入 N 个，跳过 M 个（格式非法）」。

### 4.3 源配置解析器（下半区，只读）

- 展示 active profile 的 `parses`（名称/类型/flag 徽章/来源 profile 名），无 profile 或无
  parses 时整组隐藏；空态文案「源配置未提供解析接口」。
- v1 只读：不提供单条启停/编辑/排序（用户想覆盖 → 在「我的解析器」加同名项，池顺序本就在前）。
  profile 刷新/切换后自动更新（`refreshProfile` 注入）。
- **2026-09-08 用户裁决修订**：内容仍只读（不可编辑/删除/排序），但每条加**启停开关**——
  拉取的配置里坏掉的解析可本地屏蔽。实现：停用 id 集合存 `profileParsesDisabled:<profileId>`
  （site box，与 `profileParses:<id>` 同生命周期，profile 删除/换址一并清理）；TVBox parses
  常无 id，按 url 派生稳定 id（`pc_<url>`）；enabled 效果 = 配置声明 且 未被本地停用。
  AppBar「全部启用/全部停用」同样覆盖源配置（停用 = 全部进停用集，启用 = 清空停用集；
  配置自身声明 enabled:false 的条目不受「全部启用」影响）。

## 五、DrPlayer 语义对照与裁剪清单

| DrPlayer 功能 | DsPlayer 取舍 | 理由 |
|---|---|---|
| 增删改查/启停/搜索筛选 | ✅ 全保留（搜索筛选砍——个人列表 <10 条，无检索需求） | 管理刚需；检索对个人量级无意义 |
| vuedraggable 拖拽排序 | ✅ `ReorderableListView` 原生拖拽 | 框架自带 |
| flag 平台多选（预置五平台） | ✅ 全保留，并用于官源判定过滤 | D2/D3 裁决 |
| 单/批量测试（预置示例页） | ✂️ 砍，P2 再说 | 嗅探型测试要开 WebView 成本高 |
| 一键启用/停用 | ✅ AppBar 菜单 | 一行逻辑 |
| `parses` JSON 导入导出（文件） | ✅ 改剪贴板双向，格式原生互通 | 零依赖；文件级见 §七 |
| 从配置地址拉取 parses | ✅ 内化为 profile 拉取（`refreshProfile` 顺带提取，无需独立入口） | drpyS 配置 JSON 自带 parses（D4 裁决） |
| 播放器头部解析器选择器 | ✅ 移到播放器控制栏（exo/mpv 双内核通用按钮） | D6 裁决：切解析必须做成播放器内通用能力，对标 TVBox 播放中切解析；本仓无头部常驻条，控制栏是等价落点 |
| 解析 API 失败回退原始选集 URL | ✅ 等价于 §3.2 非官源兜底 | 语义一致 |
| `selectedParser` 记忆（存完整对象） | ✅ 改存 id | 对象冗余，id + 失效判断足够 |

## 六、文件改动清单

| 文件 | 动作 | 内容 |
|---|---|---|
| `lib/services/t4/parse_manager.dart` | 新增 | T4Parser 模型 + ParserDirect + ParseManager 服务 + 平台判定表 + 解析序列编排纯函数（嗅探能力函数类型注入，**禁 import pages/**） |
| `lib/services/t4/parser_service.dart` | 修改 | 加 `tryParseWith`（返回 `ParserDirect`，15s 超时，响应 header 透传）；`tryParse`/`_extractUrl` 原样保留 |
| `lib/services/site_service.dart` | 修改 | `refreshProfile`/`_parseConfigInto` 处提取 `data['parses']` → `ParseManager.applyProfileParses`；**两处** profile key 失效点同步清 `profileParses:<id>`：`removeProfile`（:414 附近）与编辑 URL 重算 id（:394 附近，对齐 `_profileSitesKey` 清理点） |
| `lib/pages/detail/detail_controller.dart` | 修改 | `PlayType.parse` 分支改走 §3.2 编排；加 `switchParser(id)` 与 `showParserButton` 宿主判定 |
| `lib/pages/sniff/sniff_runner.dart` | 修改 | `webSniff` 加可选 `timeout` 参数（解析场景传 15s 覆写嗅探超时设置；不传行为不变） |
| `lib/plugin/player_kernel/kernel_view.dart` | 修改 | `buildKernelView` 加 `showParserButton`/`onParserTap` 透传参数 |
| `lib/plugin/player_kernel/exo_video_view.dart` | 修改 | 控制栏「解析」按钮 + UiActions `parser` id（`exo`/`exo_fs` scope） |
| `lib/plugin/mpv_kernel/mpv_video_view.dart` | 修改 | 控制栏「解析」按钮 + UiActions `parser` id（`mpv`/`mpv_fs` scope） |
| `lib/pages/settings/parse_manage_page.dart` | 新增 | §四 管理页（我的解析器 + 源配置只读组） |
| `lib/pages/settings/tabs/player_tab.dart` | 修改 | 「嗅探与解析」组加入口 ListTile |
| `lib/utils/storage_key.dart` / `storage_pref.dart` | 修改 | `parsers` / `parserLastSelected` key 与 getter（`profileParses:<id>` 不进公共 key——对齐 `profileSites:<id>` 先例，留在 ParseManager 内部私有方法） |
| `test/parser_manage/`（目录） | 新增 | 模型序列化 / 导入合并 / 官源判定表 / 池过滤与拼接顺序 / 轮询编排（依赖注入 mock，含 15s 截断）/ TVBox header 透传离线单测 |

约定遵循：UI 全走 material_ui fork import；`GetxService` 常驻注册对齐现有 services 模式；
本设计不动 `play_resolver.dart` 的 jx 分支（仍返回 `PlayType.parse`，编排留在宿主层，
对齐「播放逻辑放 DetailController 宿主层」架构边界）。

## 七、边界与 P2 备忘

- **嗅探型解析器的 header/UA 本期不注入 WebView**：`SniffRunner.webSniff` 现签名无 UA 参数
  （内置硬编码 Chrome 120）；需注入时扩签名传 `headers`，涉及双端 WebView 差异，P2。
- **parse_extra 尾拼**：DrPlayer 外部嗅探服务把 `parse_extra` 原样拼到嗅探 URL 尾部，
  DsPlayer 内置嗅探路径现状未消费（`jx` 与 `parse=1` 两路一致），本设计不改变现状，P2 对齐项。
- 文件级导入导出、json 型解析器单测按钮、urlPath 进阶取值、源配置解析器单条启停、
  搜索筛选：P2。
- Windows 嗅探走 HeadlessInAppWebView（WebView2），缺失机器上嗅探型解析器会持续失败——
  轮询预算会快速耗尽进兜底，不卡死；提示文案沿用现有「可尝试换线路」。

## 八、验收清单

1. **单测**（离线）：T4Parser 序列化 round-trip（含 type 数字/字符串兼容、ext.flag）/
   导入合并（去重、非法跳过、enabled 强制）/ 官源判定表（域名/线路名/两者皆否）/
   解析池拼接顺序与 flag 过滤 / 轮询编排（手选优先 → 顺序轮询 → 兜底触发、
   **单解析器 15s 截断**，json/嗅探型各验）/ TVBox 响应 header 透传合并。
2. **兜底零回归**：清空解析器列表 → 播一个非官源 jx=1 网页源 → 行为与现状一致（盲试+嗅探）。
3. **官源分流**：配置 flag=「腾讯」的 json 解析器 → 播腾讯线路 jx=1 → 不嗅探、走该解析器出片；
   清掉该解析器 → 直接提示配置解析（不进入嗅探等待）。非腾讯线路不受 flag 过滤影响。
4. **真机链路**：配置 1 json 型 + 1 嗅探型解析器 → 播非官源 jx=1 源 → json 失败自动落嗅探型 →
   出片；解析器全部响应慢/挂起 → 单个 15s 即失败轮下一个，不出现分钟级等待；
   下次播放默认上次手选。
5. **控制栏切换（双内核）**：exo 与 mpv 各验——jx=1 播放中控制栏出现「解析」按钮 →
   弹 sheet → 切换解析器立即生效并记住；非 jx 且池空时按钮不显示；
   DebugAutomation `tap parser` 可驱动（双内核 scope 都验）。
6. **TVBox header 透传**：json 解析器响应带 `header`（如 Referer 防盗链）→
   直链播放请求头生效（不带则 403 的直链，带后出片）。
7. **源配置解析器**：含 parses 的 profile 拉取后管理页下半区可见、播放链路自动并入池；
   切换 profile 跟随变化；无 parses 的 profile 整组隐藏；profile 编辑换地址后旧
   `profileParses:<旧id>` key 无残留。
8. **管理页**：增删改查/拖拽排序/一键启停即时落库；导入导出 round-trip；
   粘贴 DrPlayer 导出文件内容可直接导入。
9. `flutter analyze` 0 error；`flutter test` 全绿。
