# 本地网关设计：9978 代理 + MCP 服务（LOCAL-PROXY-MCP-DESIGN）

> 状态：已实施 ｜ 最后更新：2026-09-15 ｜ 关联版本：v0.3.2
> 目标：DsPlayer 启动时在本地起一个 TVBox 式 HTTP 网关（默认 **9978**，被占用自动顺延），
> 提供 ①`/proxy`——按 **siteKey** 路由到本地执行源（QJS/py）的代理回调；
> ②`/mediaProxy`——全量对齐 drpy-node 的流媒体代理；③`/mcp`——最新版 MCP 协议
> （**2026-07-28**）的源调试服务，供局域网内的 MCP 客户端（如电脑上的 Claude）发现工具、
> 调试源。协议基准 = `<drpy-node>\controllers\api.js` 的 `/proxy/:module/*`
> 与 `controllers/mediaProxy.js`（693 行）。
> **实施状态（2026-09-10）**：G1-G6 全部完成——G1 网关骨架/G2 qjs 接入/G3 py
> 接入/G4 mediaProxy P1（Range 206 真机验证）/G5 MCP（2026-07-28 协议 + legacy
> 兼容 + token，真机全协议验证）/G6 多线程分段（thread=4 提速 29%，md5 一致）。
> 关联：[[QJS-PLUGIN-DESIGN]] §七（qjs 源代理挂接本网关）。

## 一、结论速览

| 项 | 决策 |
|---|---|
| 监听 | 启动时 `0.0.0.0:9978` 起尝试绑定，`AddressInUse` 则 +1 顺延（上限 9998），全败放弃并 logcat 报错；一个 `HttpServer` 实例承载全部路由 |
| 路由主键 | **siteKey 唯一路由键**（壳子配置里每个源自带 sourceType，查表分派）；`do` 参数仅兼容透传不参与分派 |
| T4 (drpyS) 源 | **不进本地代理**（proxy 逻辑在 drpy-node 服务端，维持 PROXY-PLAY 现状）；对 `siteKey=drpyS_*` 的 /proxy 请求返回 501 + 引导文案 |
| 流代理 | **全量对齐 drpy-node mediaProxy**（Range/206、多线程分段、连接池、资源管理），分两步落地（P1 单线程 pipe → P2 多线程） |
| MCP | 协议 **2026-07-28**（Streamable HTTP 现代形态：无 session、无 GET 流、header-body 一致性校验）+ **legacy initialize 兼容**（当前主流客户端仍是 2025-06-18 形态）；token 鉴权；工具只读（源调试七件套） |
| 安全 | /proxy 无鉴权（播放器 URL 兼容优先，TVBox 同水位）；/mcp 强制 token；Origin 校验按规范 MUST |

## 二、需求决策记录（2026-09-10 用户确认）

1. **路由主键 = siteKey**。drpy-node 用 `do` 选引擎（py/php/cat/xbpq/默认 drpyS）+ 路径
   module 文件名；壳子里 siteKey 已内含源类型（T4Site.sourceType），`do=node` 在
   drpy-node 中并不存在，壳子版 `do` 不参与分派，仅透传给源。
2. **T4 源不进本地代理**。壳子代理只服务本地执行源（qjs / py）；远程 drpyS 源继续走
   服务端 unified-proxy（docs/t4/PROXY-PLAY.md）。
3. **流代理全量对齐 mediaProxy**（用户明确，接受工作量），分两步交付。
4. **0.0.0.0 局域网可用**（TVBox 式，电脑 Claude 可直连手机调试源）；/mcp 加 token。

## 三、端口监听与生命周期

```
main() → runApp 后异步 startLocalGateway()（不阻塞首帧）
  for (port = 9978; port <= 9998; port++) {
    try { server = await HttpServer.bind(InternetAddress.anyIPv4, port); break; }
    on SocketException { continue; }  // 绑不上就顺延（EADDRINUSE：Android errno 98 /
                                      // Windows 10048；其它绑定错误同样试下一个，
                                      // 连续 21 个全败才放弃，不逐项区分 errno）
  }
  // 全败：logcat [GATEWAY] 报错放弃，不影响 app 其它功能；DebugAutomation dump 可见状态
```

- `HttpServer` 常驻 app 进程生命周期（无前台服务诉求；进程死则端口自然释放）。
  `AppLifecycleListener detached` 时 `server.close(force: true)` 并终止全部活跃流。
- 实际端口运行期可变（每次启动重找），**不持久化**；消费方一律从运行时拼 URL：
  - qjs 源 init 注入 `proxyBaseUrl = http://127.0.0.1:<port>/proxy/<siteKey>/`
    （**siteKey 内嵌在 base 路径**——`getProxy()` 产出的 URL 不带 siteKey，见 §4.1）
  - MCP/设置页展示局域网地址：`NetworkInterface.list()` 枚举 wlan0 IPv4 拼全量 URL
- 模块落点：`lib/services/gateway/local_gateway.dart`（server + 路由分发）、
  `lib/services/gateway/media_proxy_isolate.dart`（§五）、`lib/services/gateway/mcp_server.dart`
  （§六）、`lib/services/gateway/fixad_m3u8.dart` 等路由分发（§四）。

## 四、/proxy：siteKey 路由代理

### 4.1 URL 形态（两种全支持）

> **⚠ 已演进（2026-09-15 二稿，用户拍板无兼容包袱）**：路由前缀 `/proxy/` 改为
> **`/api/<siteKey>/`**（siteKey 明文保留编码形态，只剩尾段一个 proxy 生态锚点），
> 旧两种形态（`/proxy/<siteKey>/...` 路径代理、`/proxy?siteKey=...` 参数代理）
> **删除**，存量持久化 URL 不做兼容（清空历史/收藏即可）。现行设计见
> docs/plugin/DR2-DR3-ARCHITECTURE-FAQ.md §五。以下为历史设计记录：

```
参数代理：  /proxy?do=<透传>&siteKey=<源key>&url=<enc>&header=<enc>&...任意query
路径代理：  /proxy/<siteKey>/<proxyPath>?do=<透传>&url=<enc>&...
```

- `<siteKey>` 例：`local_py_xxx`、`qjs_xxx`（qjs 源 key 前缀见 QJS-PLUGIN-DESIGN §6.1）、
  `drpyS_xxx`。查 `SiteService.byKey(siteKey)`：
  - `isQjs` → QJS 分派（§4.3）；`isPy` → py 分派（§4.4）；T4 → **501** +
    `{"error":"T4 源代理在服务端，请用 drpy-node /proxy/:module/*"}`；查无此源 → 404。
- `do` 不分派，原样进 query 透传给源（兼容 TVBox/drpy-node 客户端拼 URL 习惯，
  源侧本来就不该依赖 do 选壳子引擎）。
- **siteKey 的两个来源**（网关按「路径优先、query 兜底」取）：①源经 `js2Proxy()` 拼
  的 URL 自带 `&siteKey=` query；②源经 `getProxy()` 拼的 URL **不含 siteKey**
  （host_api 只产出 `{base}proxy?do=js`，央视频实况）——因此 qjs 源注入的
  proxyBaseUrl 必须内嵌 `http://127.0.0.1:<port>/proxy/<siteKey>/`（QJS-PLUGIN-DESIGN
  §七），路径路由天然携带；py 源 env.proxyUrl 同理用路径形态（§4.4）。

### 4.2 源响应协议（五元组，对齐 drpy-node api.js）

源 proxy 回调统一产出 `[statusCode, contentType, content, headers?, toBytes?]`：

| toBytes | content 含义 | 壳子行为（对齐 api.js L526-560） |
|---|---|---|
| 缺省/0 | 文本或字节 | 按 contentType 直接回写（text/json 加 `; charset=utf-8`） |
| 1 | base64（或 dataURL） | 解 base64（兼容 `base64,` 前缀 dataURL）后按字节回写 |
| 2 | 上游 URL | 302 到本机 `/mediaProxy?url=<enc>&headers=<enc(JSON)>&thread=1`（把客户端 Range 合入 headers 再转发） |
| 3 | 上游 URL | 不 302，壳子内联流式 pipe（§五 stream=1 路径；规避播放器不支持 302/跳转丢 header） |

- 请求侧能力注入（对齐 api.js）：`query.__range = 请求 Range 头`；
  `query.__mediaProxy = http://<请求Host>/mediaProxy`（源用它拼 toBytes=2/3 的流式
  出口，取请求 Host 头拼保证局域网设备可达）；qjs 源经 `proxyLocal(params)` 的
  params 已含全部 query + 两个 `__` 注入；py 源 env 注入同款（mediaProxyUrl 字段）。
- 请求头透传：Range 必透传；UA/Referer 从 query.header 解出合入上游请求（仅 toBytes=2/3 涉及）。

### 4.3 QJS 源分派

- `JsSpider.proxyLocal(params)` 已实现双协议（proxy1 通用 / proxy2 catvod，按
  `params.from == 'catvod'` 分流），返回四元组 `[code, contentType, body(Uint8List), headers?]`
  ——js_spider.dart 现成，直接映射为 HTTP 响应。
- 跨 isolate：HTTP 处理在主 isolate，向该 siteKey 的 worker isolate 发 **`proxyLocal`
  命令**（spider_runner.dart 唯一功能扩展点，见 QJS-PLUGIN-DESIGN §七）；源常驻池已
  逐出 → 502。worker 串行执行（与常规调用排队，原版同语义）。
- 央视频全链路就此打通：play 返回
  `http://127.0.0.1:<port>/proxy/<siteKey>/proxy?do=js&url=<enc>&_type=m3u8`
  （getProxy 路径形态，siteKey 由 base 内嵌）→ 播放器请求 → 壳子 → worker isolate
  `proxy(params)` → 解密 m3u8 → 回写播放。

### 4.4 py 源分派

- 协议同构：drpy-node hipy 引擎 `proxy(modulePath, env, query)` → 五元组；DsPlayer
  py 插件 `manager.py` 的 METHOD_MAP 已含 `proxy`，**插件侧零改动**。
- 宿主侧：`PySpiderClient` 新增 `proxyRaw(query, env)`（走既有
  `PyPluginManager.call(key, 'proxy', env, [query])`）；env 构造对齐 drpy-node
  `getEnv`：`requestHost` / `proxyUrl`（**路径内嵌 siteKey**：
  `http://<请求Host>:<port>/proxy/<siteKey>/?do=py&extend=<enc>`，对齐 drpy-node 模板
  里 module 名占位，保证源回拼的 URL 可路由）/ `mediaProxyUrl` / `ext`，取请求 Host
  头拼，保证局域网设备可达。

## 五、/mediaProxy：流媒体代理（全量对齐 mediaProxy.js）

参数（对齐 api.js L538 的重定向 URL 与 mediaProxy.js）：

```
GET /mediaProxy?url=<enc 上游地址>&headers=<enc(JSON 请求头)>&thread=<分段数, 默认1>&stream=1
```

对齐清单（693 行 mediaProxy.js → Dart 对应实现）：

| 能力 | drpy-node | Dart 实现 |
|---|---|---|
| 上游请求 | axios 实例（maxSockets 32 / keepAlive / 30s 超时） | `HttpClient`（keepAlive 天然；`maxConnectionsPerHost` 32；`connectionTimeout` 30s） |
| Range/206 | Range 透传、206/Content-Range 透传 | 逐字透传 Range → 上游；响应白名单头透传（content-type/length/range/accept-ranges），206 原样 |
| 多线程分段 | `thread=N` 分段并发 + chunk 顺序合并（chunk.js） | P2：N 路 HttpClient 并发分段拉取，`StreamController` 按段顺序 pipe；**分段策略实施时对照 chunk.js 逐条对齐** |
| 内联流式 | toBytes=3 与 `stream=1` 走 pipe 不 302 | 同语义：`HttpClient.openUrl` → `response.pipe(serverResponse)`（preserve header） |
| 302 流重定向 | toBytes=2 | §4.2 表内已列 |
| 资源管理 | activeStreams/activeRequests Set、close 清理、高负载告警（>50 流） | 同构 Set 跟踪；detached 时 force close 全部；告警进 logcat |
| UA 兜底 | random-http-ua | 透传播放器 UA 优先，缺省固定 UA |

**分两步落地**（目标全量，工程顺序）：P1 = 单线程 pipe + Range/206 + 302 语义 +
资源跟踪（覆盖央视频等 m3u8 场景已够）；P2 = thread>1 多线程分段对齐 chunk.js。
P1 完成即达「基本盘可用」，P2 补齐大文件/弱网加速。

## 六、/mcp：MCP 源调试服务（协议 2026-07-28）

### 6.1 协议形态（Streamable HTTP，2026-07-28 修订）

2026-07-28 相对 2025-06-18 的**破坏性变化**（实现必须按新版）：**移除 GET SSE 流**、
**移除 Mcp-Session-Id 协议级 session**、改为**每请求元数据**模型。实现要点：

- 单端点 `POST /mcp`；每条 JSON-RPC 消息独立 POST；body 必须单条 request/notification。
- **强制 header**（与 body 一致性校验，server MUST 校验，不符 → `400` +
  JSON-RPC 错误码 **-32020 HeaderMismatch**）：
  - `MCP-Protocol-Version: 2026-07-28`（与 body `_meta["io.modelcontextprotocol/protocolVersion"]` 一致）
  - `Mcp-Method` ← body `method`（所有请求）
  - `Mcp-Name` ← body `params.name|uri`（tools/call 等）；非 ASCII 值用
    `=?base64?<b64>?=` 哨兵编码（server 解码后比对）
- 通知（无 id）→ `202 Accepted` 空体；未知方法 → `404` + `-32601`；不支持的协议版本 →
  `400` + `UnsupportedProtocolVersionError`（附 supported 列表）。
- 响应一律 `application/json`（tools 均为短操作，不启用 SSE 响应流；规范允许服务端选择）。
- `GET/DELETE /mcp` → `405`（旧 session/GET 流语义已废除）；`Mcp-Session-Id` /
  `Last-Event-ID` 头忽略。
- **legacy initialize 兼容**（现实主流客户端仍在 2025-06-18 形态）：无
  `MCP-Protocol-Version` 头且 `method == "initialize"` 的请求按 2025-06-18 语义响应
  （返回 `protocolVersion: "2025-06-18"`、`capabilities: {tools: {listChanged: false}}`、
  `serverInfo`，不分配 session）。`notifications/initialized` → 202。
- **版本分派**：`MCP-Protocol-Version: 2026-07-28` → 现代语义（强制 header 校验）；
  `2025-03-26 / 2025-06-18 / 2025-11-25` → 旧版宽松语义服务（**不**强制
  `Mcp-Method`/`Mcp-Name` 头——那是 2026-07-28 的要求，旧版客户端不发）；无版本头且
  非_initialize_ 的请求 → 400。

### 6.2 鉴权与安全（0.0.0.0 暴露面）

- **token 鉴权（强制）**：首启生成 32 字节随机 token 存 Hive（2026-09-26 起
  新生成带 `mcp_` 前缀——sk-/ghp_ 同型的行业惯例；存量旧 token 不迁移，重置
  后拿新格式）；请求须带 `Authorization: Bearer <token>` 或 `?token=`，失败一律
  `403`（不区分「无 token」与「错 token」，不泄露存在性）。**推荐配置形态 =
  干净 URL + Bearer 请求头**（`?token=` 仅作兼容保留）；网关弹窗提供一键
  复制 Claude Desktop 可导入的 `mcpServers` JSON（`McpServer.mcpServersJson`，
  含 url+headers）与「重置 token」（置空惰性再生，旧凭证立即失效）。
- **Origin 校验（规范 MUST）**：请求带 `Origin` 且非
  `http://127.0.0.1[:*]`/`http://localhost[:*]` → `403`（防 DNS rebinding；非浏览器
  MCP 客户端通常不带 Origin，直连不受影响）。
- token 与局域网 URL 在 设置→本地网关 展示 + 一键复制（供电脑端 MCP 客户端配置）、
  可重置；网关整体开关 `Pref.gatewayEnabled`（**默认开**——本功能就是需求本体）。
- /proxy 无鉴权（播放器拉流 URL 由源拼出，无法携带 token；TVBox 同水位，风险见 §九）。

### 6.3 工具清单（只读源调试七件套）

`tools/list` 声明 `inputSchema`（JSON Schema），全部**只读**、不暴露历史/收藏等用户数据：

| 工具 | 入参 | 说明 |
|---|---|---|
| `list_sites` | — | 当前配置全部源：key/name/sourceType/enabled/api 摘要 |
| `site_home` | siteKey | home 分类（T4 走 T4Client，qjs/py 走对应 Client） |
| `site_category` | siteKey, tid, pg | 分类列表 |
| `site_detail` | siteKey, vodId | 详情+选集 |
| `site_search` | siteKey, wd, pg? | 搜索 |
| `site_play` | siteKey, flag, playUrl | 播放解析结果（jx/url/header，调试验证播放链路） |
| `app_status` | — | 网关端口/局域网地址/当前源/内核/tab（DebugAutomation dump 同款） |

- 调用侧直接复用各源 Client（与 UI 同路径，调试所见即真机行为）；单工具执行超时 30s
  → `isError: true` 文本结果（不抛 JSON-RPC 内部错误，便于客户端展示）。
- `tools/call` 返回 `{content: [{type: "text", text: <JSON字符串>}]}`（结构化输出
  schema 一期不声明）。
- resources/prompts 能力**不声明**（capabilities 仅 `tools`）——最小实现。

## 七、UI 与 DebugAutomation

- 设置页新增「本地网关」分组：开关、实际端口 + 局域网地址展示、MCP token 显示/复制/
  重置。（复制走既有 share_plus/clipboard。）
- DebugAutomation `dump` 扩展输出网关状态（端口/运行中/活跃流数）；无新 action
  （proxy 验证用 `play` 全链路覆盖，MCP 验证在电脑端做）。

## 八、测试与验收

1. **单测**：端口顺延（9978 占用时绑 9979）、五元组 toBytes 1/2/3 三态、Range 透传
   206、MCP header 校验矩阵（缺头/错值/base64 哨兵 → -32020；未知方法 → 404 -32601；
   通知 → 202；GET → 405）、token/Origin 拒绝。
2. **真机**：央视频 play 全链路出画面（proxy 解密）；电脑 `claude mcp add`（或任意
   Streamable HTTP 客户端）连 `http://<手机IP>:9978/mcp?token=...` → tools/list 出七
   工具 → site_play 调试真实源。
3. **mediaProxy P2 验收**：大文件（>500MB）thread=4 对比 thread=1 拉流速度与 CPU。

## 九、风险

| # | 风险 | 处置 |
|---|---|---|
| 1 | /proxy 局域网无鉴权开放（可被白嫖代理流量/探测） | TVBox 同水位接受；文档明示；后续可选加 referer/UA 白名单 |
| 2 | MCP 2026-07-28 刚发布，主流客户端尚未跟进（多为 2025-06-18 形态） | legacy initialize 双模兼容（§6.1）已覆盖；新版客户端走现代形态 |
| 3 | mediaProxy 多线程分段在 Dart 的实现复杂度（chunk 语义对照） | P1/P2 分步；P2 实施前先写 chunk.js 行为对照清单 |
| 4 | HttpServer 高并发下主 isolate 压力（流 pipe 在主 isolate） | 流式 pipe 是 IO 转发不占 CPU；分段并发 P2 用独立 isolate 拉取；持续观察 |
| 5 | 0.0.0.0 + 明文 HTTP | 网关是 HTTP **服务端**，不受 Android cleartext 策略影响（该策略只管出站）；网关自身的出站 http 上游请求与 app 既有 T4 源 http 播放同策略，复用现有 manifest 配置即可 |

## 十、实施阶段

- **G1 网关骨架**：local_gateway + 端口顺延 + /proxy 路由骨架 + 设置页（开关/端口展示）。
- **G2 QJS 接入**：qjs proxyLocal 命令 + 五元组/四元组映射 + 央视频真机出画面
  （与 QJS-PLUGIN-DESIGN Phase D 合并执行）。
- **G3 py 接入**：PySpiderClient.proxyRaw + env 构造。
- **G4 mediaProxy P1**：单线程 pipe + Range + toBytes=2 302。
- **G5 MCP**：协议层（2026-07-28 + legacy）+ token/Origin + 七工具 + 真机客户端联调。
- **G6 mediaProxy P2**：多线程分段对齐 chunk.js。
