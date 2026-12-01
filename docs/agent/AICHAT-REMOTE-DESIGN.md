# AI 远程遥控设计：aichat 局域网直达 + MCP 自动化工具全集（AICHAT-REMOTE-DESIGN）

> 状态：已实施（P1–P3 代码落地 + 单测全绿；injectCompat 注入模板版本化已随 `e5b2786` 落地见 §12.5；真机已有修复实锤 `94666cf` SSE 三连崩根治 / `03b6fd6` AI 对话 401 根修；§九清单式验收与多设备并发实测仍待做） ｜ 最后更新：2026-10-01 ｜ 关联代码：lib/services/gateway/agent_gateway.dart、lib/services/gateway/mcp_server.dart、lib/services/gateway/mcp_tool_registry.dart、lib/services/automation_core.dart、lib/services/agent/

一句话：**把壳子既有 AI 能力（NextChat + AgentRuntime）与自动化能力（DebugAutomation + UiActions）同时局域网化**——电视上装壳子，局域网内手机/电脑浏览器打开 `http://<TV_IP>:<port>/aichat` 即得远程 AI 聊天遥控器；电脑 MCP 客户端（Claude Desktop / Cursor 等）配置壳子 `/mcp` 端点即可全自动驱动壳子界面。两种玩法共用同一套自动化内核（AutomationCore），一份实现三层消费。

## §一、结论速览

| 项 | 决策 | 依据 |
|---|---|---|
| 局域网直达路径 | `/aichat` → 302 → `/agent-ui/`（NextChat 产物 basePath=/agent-ui 硬编码在构建产物，改路径需重构建产物，302 别名零成本） | AGENT-DESIGN §11.2 |
| 配置注入收敛单点 | **网关 serve index.html 时动态注入 bootstrap 脚本**：用 `location.origin` 拼 openaiUrl + 注入 token——本机 WebView 与局域网浏览器同一段代码覆盖；`AgentController.injectScript()`（写死 127.0.0.1）删除 | 现状局域网浏览器打开零注入（核心缺口） |
| token 自动注入 | `Pref.aiChatAutoToken`（**默认开**）：开=页面自动带 token 即开即用；关=只注入 openaiUrl，token 手填。局域网可信基线与 /proxy 无鉴权开放同水位 | §五 安全 |
| MCP 定位变更 | 从「只读源调试七件套」升级为「**全能力自动化工具集**」（用户 2026-09-25 拍板）——写操作全量开放，token 守门不变 | 本文档 §四 |
| **MCP 传输层重构** | 现状（POST-only + JSON 单模 + 无 session + 无 GET 流的 2026-07-28 每请求元数据形态）**重写为标准 Streamable HTTP**：initialize 分配 `Mcp-Session-Id`、POST 双模响应（JSON/SSE 按需）、GET SSE 长流（tools/list_changed / 进度推送）、DELETE 终止 session；协议基线 **2025-06-18**（生态主流），2026-07-28 专属 header 校验（Mcp-Method/Mcp-Name）**删除**（框架发展原则：新机制定案旧即删） | §四.2 |
| **工具注册表单源化** | 新建 `McpToolRegistry`：工具声明（name/desc/schema/execute/onProgress/控制门控）单一来源——MCP tools、AgentRuntime（NextChat 线）、未来语音线三端从同一注册表生成，**MCP 重构后 aichat 插件自动获得同款工具** | §四.3、§六 |
| plugin_agent 新版适配 | NextChat 升级 = 换 tag 重跑既有构建管线；bootstrap 注入模板**版本化**（plugin.json meta `injectCompat` 声明，网关按 meta 选模板，不匹配降级手动配置引导） | §六.6 |
| 自动化内核 | `AutomationCore` 重构（DebugAutomation 的 action 大 switch 抽共享层）——**与 VOICE-REMOTE-DESIGN §3.1 是同一个重构点**，语音/MCP/AgentRuntime 三端消费 | 修共享层不修调用点纪律 |
| MCP 新工具五件 | `app_action` / `ui_tap` / `ui_list` / `app_dump`（结构化）/ `app_screenshot`（MCP image content，Claude 可看图决策） | §四 |
| agent 截图 | **不给 AgentRuntime 截图**（OpenAI 兼容 tool result 传图多数中转不支持）；aichat 玩法用 app_dump 文本状态闭环，MCP 玩法用截图闭环——两层能力分明 | §四/§六 |
| 后台拉活 | MCP 控制动作执行前 `_ensureForeground()`（targetSdk 28 后台 startActivity 无限制的红利，NEW_TASK\|SINGLE_TOP 拉起不重建） | §七 |
| LLM 配置 | 壳子统一配置（Hive「AI 助手」分组），局域网访问者共享——即「远程用壳子的 AI 聊天」语义 | 用户原话 |

## §二、现状盘点（2026-09-25 代码核实）

| 组件 | 现状 | 结论 |
|---|---|---|
| 本地网关 | `0.0.0.0:9978` 顺延至 9998，`HttpServer` 常驻（local_gateway.dart） | 局域网物理可达，**无需改动** |
| `/agent-ui/*` | plugin_agent 落盘产物静态托管（agent_gateway.dart `_serveStatic`），未装回兜底页 | 局域网浏览器能打开页面，**但见下行** |
| NextChat 配置注入 | 仅 app 内 WebView 打开时由 `AgentController.injectScript()` 注入，openaiUrl **写死 `http://127.0.0.1:<port>/agent-llm`** | **局域网浏览器打开 = 零注入**，NextChat 处于默认空配置状态——本设计 P1 要解决的核心缺口 |
| `/agent-llm` | token 鉴权（Bearer/query，对齐 /mcp），**无 Origin 校验**；每请求 `new AgentRuntime()`，前端断开即 interrupt | 局域网同源 fetch 天然无 CORS；**多设备多会话并发天然支持**（会话历史在各自浏览器 localStorage） |
| `/mcp` | token 强制 + Origin 校验；协议为 **2026-07-28 每请求元数据形态**：POST-only（GET/DELETE → 405）、响应一律 application/json、无 session、无 GET 流；**七件套全部只读** | 与标准 Streamable HTTP 差距明确：缺 session 管理、SSE 响应/长流、进度通知——§四.2 重构对象；浏览器型 MCP 客户端还会被 Origin 校验误伤（§四.5） |
| AgentRuntime/ToolExecutor | ReAct 循环 + `run_script`（js→QJS eval worker / shell 白名单 / py 降级） | 无壳子控制工具——玩法 A 的"智能"缺最后一环 |
| DebugAutomation | 顶层 action 约 65 个（tab/site/play/ep/line/quality/channel/source/repeat/speed/danmu/fs/pip/fav/nav/tap/controls/music_*/agent_*/svc/download/reader/tvkb/...，2026-09-25 前后新增 tvkb/shelf 守卫）；`dump` 已拆 `_dumpDetail()` 整段 try 守卫（个别 controller 未注册不再静默无输出） | 动作全集现成，只在 switch 里、仅 adb 消费——AutomationCore 重构即三层可复用；dump 拆分使 `app_dump` 工具可直接复用 `_dumpDetail` 的取数逻辑 |

## §三、总体架构

```
┌─ 壳子（电视/手机，装 DsPlayer）──────────────────────────────────────────┐
│  LocalGateway 0.0.0.0:9978                                              │
│   ├─ /api/<siteKey>/  /mediaProxy          （现状不动）                  │
│   ├─ /aichat ──302──► /agent-ui/  ◄─ serve index.html 时注入 bootstrap： │
│   │        NextChat 静态产物                  location.origin + token    │
│   ├─ /agent-llm  ◄─ NextChat fetch（同源）                              │
│   │      AgentRuntime（每请求一实例）──tools──► ToolExecutor              │
│   │           │ SSE 回流                    ├─ run_script（现状）        │
│   │           ▼                             └─ app_action ★新           │
│   │        LLM API（壳子统一配置）                  │                     │
│   └─ /mcp ★Streamable HTTP（session + SSE 双模 + GET 长流）              │
│        ◄─ MCP 客户端（Claude Desktop/Cursor/自写脚本）                    │
│          McpToolRegistry ★单源 ── 七件套(只读) + app_action/ui_tap/       │
│          ui_list/app_dump/app_screenshot(控制五件)                       │
│                        │                                                 │
│                        ▼ 全部落点（registry execute →）                   │
│               AutomationCore ★新（DebugAutomation switch 抽共享层）      │
│               + UiActions.invoke + Flutter 截图                          │
└──────────────────────────────────────────────────────────────────────────┘
   玩法 A：手机浏览器 → /aichat → NextChat 界面 → 对话「放流浪地球」
           → agent 调 app_action → 电视自动搜索播放（聊天式遥控器）
   玩法 B：电脑 Claude mcp add http://tv:9978/mcp?token=...
           → 对话驱动 app_action/ui_tap + app_screenshot 看图闭环
```

## §四、P2（先讲内核）：MCP Streamable HTTP 重构 + 自动化工具全集

> 工程顺序上 P1（局域网 aichat）不依赖本节，但本节是两种玩法的公共地基，故先行描述。

### 4.1 AutomationCore 重构（与 VOICE-REMOTE 共享）

- 把 `debug_automation.dart` 的 action 大 switch 抽为 `lib/services/automation_core.dart`：
  ```dart
  class ActionResult { final bool ok; final String message; }
  abstract final class AutomationCore {
    static Future<ActionResult> handle(String action, String? arg);
    static String get actionCatalog; // 动作清单文档（app_action 工具描述与 agent system prompt 同源）
  }
  ```
- **改分发层不改动作实现**：DebugAutomation receiver 变成 `AutomationCore.handle(...)` 的薄壳（logcat 反馈格式不变，adb 自动化行为零变化）；MCP `app_action` 与 AgentRuntime 工具面直调同一实现。
- 重构红线：`git grep` 全部 `case '` 分支逐条对照搬迁，不丢动作；搬迁后 `flutter test` 既有用例全绿 + adb 冒烟（`action tab 1`/`play`/`dump`）逐条对照。

### 4.2 传输层重构：标准 Streamable HTTP（协议基线 2025-06-18）

现状（mcp_server.dart）是 POST-only + JSON 单模 + 无 session + 无 GET 流的 2026-07-28 每请求元数据形态，重写为标准 Streamable HTTP：

| 能力 | 目标行为 |
|---|---|
| `POST initialize` | 版本协商按标准（body `params.protocolVersion` 为主，客户端版本支持则回显，不支持回服务器最高版本）；响应头 **`Mcp-Session-Id: <32hex>`**（session 登记）；`capabilities.tools.listChanged: true` |
| `POST` 其余请求 | 带 `Mcp-Session-Id` 头则查 session 表（未知/过期 → `404` 让客户端 re-initialize）；**无头照常服务**（无状态模式——一次性 curl/简单脚本友好，兼容现状 legacy 客户端） |
| **POST 双模响应** | 默认 `application/json`；客户端 `Accept: text/event-stream` 且工具带 `progressToken` 时 → **SSE 响应流**（`notifications/progress` 帧逐个 flush → 最终 result 帧 → 关流） |
| `GET /mcp` | `Accept: text/event-stream` → **server→client SSE 长流**：30s 心跳（`: ping` 注释帧）+ 广播通知（`notifications/tools/list_changed` 等）；不再 405 |
| `DELETE /mcp` | 显式终止 session → 200 |
| 进度通知 | `tools/call` 请求带 `_meta.progressToken` 的，长工具执行中发 `notifications/progress`（progressToken 回带 + progress/message）；AutomationCore/截图工具加可选 `onProgress` 回调 |
| `tools/list_changed` | `mcpControlEnabled` 开关切换/工具集变化 → 对全部 GET 长流广播，MCP 客户端自动刷新工具列表 |
| 通知（无 id） | `202 Accepted` 空体（含 `notifications/initialized`/`notifications/cancelled`——cancelled 语义=断开对应执行） |
| **删除项** | 2026-07-28 专属 header 校验（`Mcp-Method`/`Mcp-Name`/body `_meta` 版本一致性 → -32020）整体删除；`MCP-Protocol-Version` 头校验按 2025-06-18 语义（存在且不支持 → 400，不存在宽松服务） |
| batch 请求 | 一期不实现（body 为 JSON-RPC batch 时 400 + 明确文案；客户端生态基本单条，实测有需求再补） |

- **session 表**：`Map<String, _McpSession>`（createdAt/lastSeen/protocolVersion/clientInfo），上限 16 LRU 驱逐 + 1h 不活跃惰性清理——多客户端（Claude Desktop + Cursor 同时连）各自 session 互不干扰。
- **事件总线**：`McpEvents`（简单 Stream/回调注册表）承载 server→client 广播，GET 长流是它的唯一消费面。
- **安全不变**：token 强制（Bearer/query）+ Origin 校验（§4.5 同源放宽）；GET 长流同样过鉴权。
- 落点：`mcp_server.dart` 内拆 `_transport`（session/SSE/分发）与 `_tools`（registry 消费）两层，文件结构随之理顺。

### 4.3 McpToolRegistry：工具注册表单源化（三端一份声明）

MCP 重构的同时把工具层抽成单一注册表——**这是「重构后适配 aichat/NextChat 插件」的主语义**：

```dart
class McpToolDef {
  final String name, desc;
  final Map<String, dynamic> inputSchema;
  final Future<McpToolOutput> Function(Map<String, dynamic> args,
      {void Function(double progress, String message)? onProgress}) execute;
  final bool control;      // 控制类：受 Pref.mcpControlEnabled 门控（tools/list 与 call 双拦）
}
class McpToolOutput {
  final List<Map<String, dynamic>> content;  // [{type:'text'|'image', ...}] 混排
  final bool isError;
}
abstract final class McpToolRegistry { static List<McpToolDef> get tools; }
```

三个消费端：

| 消费端 | 生成物 |
|---|---|
| MCP server（本节） | `tools/list` 声明 + `tools/call` 分派（含门控过滤与 progressToken 接线） |
| **AgentRuntime（NextChat 线，§六）** | OpenAI function calling `tools` 定义 + dispatch——**run_script 与 app_action 等全部经 registry**，aichat 与 MCP 永远同款工具，新增工具两线同时生效 |
| VOICE-REMOTE（未来） | L1 prompt 工具表（§3.2 已规划同构） |

### 4.4 新增工具（registry 首批控制五件）

| 工具 | 入参 | 行为 | 说明 |
|---|---|---|---|
| `app_action` | `action: string, arg?: string` | `AutomationCore.handle`；描述字段内附 `actionCatalog` 动作清单（约 60 个，分组枚举） | 主力工具：LLM 一个工具拿到全部壳子能力 |
| `ui_tap` | `id: string` | `UiActions.invoke(id)`；未命中返回可用 id 提示 | 页面内自绘控件直点（`player.next` 等） |
| `ui_list` | — | `UiActions.ids` 结构化返回 | 当前页面可点控件全集（控制栏 3s 自动隐藏时先 `app_action controls` 唤起——描述里写明） |
| `app_dump` | — | 路由/tab/内核/源/lines/episode/dataStatus/播放态/**UiActions ids**，结构化 JSON | DebugAutomation `dump` 的结构化版（logcat 文本版保留给 adb 通道） |
| `app_screenshot` | `scale?: number`（0.1–1.0，默认 0.5） | Flutter 视图截图，返回 `{type:"image", data:<base64 PNG>, mimeType:"image/png"}` + 缩略 text 说明 | **看图决策闭环**：Claude/Cursor 收到截图可直接"看到"壳子界面再决定下一步动作 |

- `tools/call` 返回 content 数组（text/image 混排，§4.3 `McpToolOutput`）；七件套迁移进 registry（行为不变）。
- 截图实现：`await WidgetsBinding.instance.endOfFrame` 后取 `(WidgetsBinding.instance.renderer.renderView.paintBoundary as RenderRepaintBoundary).toImage(pixelRatio: scale)` → PNG bytes → base64。1080p 全尺寸 PNG 可达 MB 级，默认 0.5 缩放（数百 KB）；实施时验证 renderView 转型（3.47 API，若 cast 失败的备选：根 widget 包 RepaintBoundary 或 Android 原生 flutterView 截图通道）。
- 门控：`Pref.mcpControlEnabled`（**默认开**）——关时 control=true 的工具从 tools/list 消失且 call 返回禁用提示（源调试七件套不受控，维持现状）。设置页「本地网关」分组出开关。
- 危险面评估：动作集内无「恢复出厂」类（在设置页 UI 内不在 action 集）；`exit`/`childlock`/下载取消等均可在动作粒度接受（token 内可用，语义可逆或可重入）。**不做二级确认**——MCP 客户端本身就是人在驱动的会话，确认应由客户端侧（人与 Claude 对话）承担。

### 4.5 Origin 校验放宽（同源页面放行）

现状「带 Origin 且非 127.0.0.1/localhost → 403」会误伤浏览器型 MCP 客户端从局域网 IP 打开的场景。改为：**Origin 的 `host:port` == 请求 `Host` 头 → 放行**（页面与本服务同源，仍拒绝外部站点 origin，DNS rebinding 防护语义不变）。

### 4.6 与七件套的关系

源调试七件套保留（调试所见即真机行为的定位不变）；新五件是**控制面**。`app_action` 里的 `site/sitecfg/play` 等与七件套的 `site_home/site_play` 有语义重叠但层级不同（前者驱动 UI 状态机，后者直调 Client）——并存不合并：MCP 客户端调「换源」走 app_action（真实 UI 行为），调「验证某源 category 返回」走 site_category（纯数据面）。

## §五、P1：局域网 aichat 直达

### 5.1 网关 bootstrap 注入（核心改动）

`agent_gateway.dart _serveStatic` 对 `index.html` 特殊处理：读文件为字符串，`<head>` 后插入：

```html
<script>
(function(){
  try {
    var KEY='access-control';
    var url = location.origin + '/agent-llm';
    var token = '<服务器端注入：aiChatAutoToken 开 ? McpServer token : 空>';
    var raw=JSON.parse(localStorage.getItem(KEY)||'{}');
    var st=raw.state||{};
    if(st.openaiUrl!==url || st.openaiApiKey!==token || st.useCustomConfig!==true){
      st.openaiUrl=url; st.openaiApiKey=token; st.useCustomConfig=true;
      raw.state=st;
      localStorage.setItem(KEY, JSON.stringify(raw));
      location.reload();
    }
  } catch(e) {}
})()
</script>
```

- `location.origin` 动态化：127.0.0.1 / TV 局域网 IP / 任意可达地址访问一律正确，从此**不再有 host 假设**。
- 注入只对 `index.html`（no-cache 已有），静态 chunk 不动；`_next` immutable 缓存不受影响。
- **删除 `AgentController.injectScript()`**（写死 127.0.0.1 的旧注入）——网关注入单点覆盖 app 内 WebView 场景（WebView 加载的就是网关 URL，origin=127.0.0.1 同样被 bootstrap 覆盖）。`agent_send`/`interrupt`/`pageUrl` 保留。
- token 注入开关 `Pref.aiChatAutoToken` 默认开（决策依据：网关安全基线=局域网可信 + token 防外网——与 /proxy 无鉴权开放同水位；关掉后页面仍注入 openaiUrl，NextChat 自身设置里手填 token，兜底页给一句引导文案）。

### 5.2 `/aichat` 别名与设置页

- local_gateway 路由：`GET /aichat` → 302 `Location: /agent-ui/`。
- 设置页「本地网关」分组追加：**aichat 局域网地址**（`http://<wlan0 IP>:<port>/aichat`）展示 + 一键复制；`aiChatAutoToken` 开关；`mcpControlEnabled` 开关（P2 落地时加）。
- 二维码（P4 打磨）：TV 场景电视屏显码手机扫码直达。需新增 `qr_flutter` 依赖——走弱网三步铁律（先 `curl pub.dev/api/packages/qr_flutter` 查 SDK 约束兼容 Dart 3.13 → 单包 `pub add` 后台跑 → 看完整输出）；体积影响 ~100KB，本体 20MB 门内可吸收。

### 5.3 P1 验收

- 手机浏览器（同 Wi-Fi）打开 `http://<TV_IP>:9978/aichat` → 自动进入已配置状态 → 发一句话得到流式回复（壳子 LLM 配置生效）。
- app 内 Agent 页（WebView）行为不变（bootstrap 覆盖后无需旧注入）。
- 未装 plugin_agent：局域网访问同样回兜底引导页。
- token 关闭时：页面可聊需手填 token（NextChat 设置项），兜底引导文案可见。

## §六、P3：aichat 智能遥控（AgentRuntime 工具面）

让玩法 A 从「远程聊天」升级为「聊天式遥控」：

1. **ToolExecutor 全面换源到 McpToolRegistry**：`run_script` 与 `app_action` 等全部工具经 registry 声明（§4.3）——OpenAI function calling `tools` 定义与 dispatch 从 registry 生成，结果协议沿用 `{"is_success":bool,"error_msg"?,"verified_data"?}`（不合格反馈自修闭环复用）。**收益**：MCP 侧新增/修改工具，aichat 线零改动自动生效——这是「MCP 重构后适配 NextChat 插件」的机制保证：协议层怎么换发动机，NextChat 前端与 ToolExecutor 接口不变。
2. **system prompt 重写**（assets/agent/system_prompt.md）：告知 agent「你运行在一台 DsPlayer 影视壳子上，可以通过 app_action 控制它：换源/搜索/播放/切集/切台/音量/弹幕……动作清单如下。回答用户关于播放控制的请求时优先使用动作而非解释」。附动作分组清单（与 `app_action` MCP 工具描述同源维护，避免两份清单漂移——抽公共常量 `AutomationCore.actionCatalog`）。
3. **状态注入**：AgentRuntime 每次请求在 system 尾部附 `app_dump` 摘要（当前页/播放态/当前源/当前集/当前频道）——agent 知道"现在在播什么"才能正确解析"换个源""下一集"这类指代。
4. **截图不进 agent**：OpenAI 兼容协议的 tool result 传图多数中转/模型组合不支持，收益不可靠——aichat 玩法用文本状态闭环已足够；看图闭环是 MCP 玩法（Claude 原生 image content）的专属能力。**分层即设计**。
5. 多轮 ReAct 循环（maxLoops 默认 3）驱动「搜索→选源→播放」链：agent 依次 `app_action(search)`→`app_action(play)` 或经 UiActions 点选，中间状态由伪 delta 帧（`> 🔧 app_action(play) 执行中…`）流给前端，NextChat 无需任何改动。
6. **plugin_agent 新版（NextChat 升级）适配**——「重构后适配新的 ai nextchat 插件」的完整答案：
   - **构建侧**：管线已固化（锁 release tag、`basePath: "/agent-ui"` 硬编码进 next.config.mjs、AGP `ignoreAssetsPattern` 修复，AGENT-DESIGN §11.2）——升级 = 换 tag 重跑管线 + 三通道发布（直装/导入/固化），无新机制；
   - **注入模板版本化**：P1 的 bootstrap 注入脚本与 NextChat 的 localStorage 结构强耦合（`access-control` zustand persist 键位）——plugin.json meta 增 `injectCompat: <n>` 字段，网关按 files 插件 meta 选注入模板；meta 缺失/版本不匹配时降级为「手动配置引导页」（NextChat 设置里手填 openaiUrl/token），**不静默错配**；
   - **进度可视化**：registry 工具的 `onProgress`（§4.2 进度通知）→ AgentRuntime 转伪 delta 帧流给前端（现有机制复用），新版 NextChat 同样零改动；
   - **升级验收清单**：bootstrap 注入生效（localStorage 键位比对）+ `agent_send` 的 `document.querySelector('textarea')` selector 在新版 DOM 下有效性（NextChat 改版换 DOM 时随版修 selector）+ 聊天/工具循环回归。

## §七、并发与前台语义

- **多设备并发**：每请求独立 runtime + 会话历史在各浏览器 localStorage——多台手机同时用各自会话互不干扰；**控制命令交错的最后写入胜出**（TV 只有一屏，语义自然）。UiActions 回调与 GetX 调度都在 UI isolate 执行，无数据竞争。
- **前台要求与拉活**：控制类动作依赖页面/控件挂载，app 后台时导航类动作会失败。TV 形态天然常驻前台；手机场景由 `app_action` 执行前 `_ensureForeground()` 兜底——targetSdk 28 无后台启动 Activity 限制，`startActivity(MAIN, NEW_TASK|SINGLE_TOP)` 拉到前台不重建（launchMode standard 定稿不受影响，栈顶时走 onNewIntent）。失败（极少数 ROM 限制）时 ActionResult 明确返回「请手动打开 DsPlayer 后重试」。
- **执行回执**：AutomationCore 动作结果即 MCP text content / agent tool result，LLM 可据 `ok/message` 自行重试或换路——闭环由模型编排，壳子不做隐式重试。

## §八、分期实施与 DoD

| 期 | 内容 | DoD |
|---|---|---|
| **P1 局域网 aichat** | bootstrap 注入（§5.1）+ `/aichat` 302 + 删旧注入 + `aiChatAutoToken` 开关 + 设置页地址/复制 | 手机浏览器经 `/aichat` 开箱即聊（TV 真机 + 局域网手机实测）；app 内 Agent 页回归不变；token 开关两态验收 |
| **P2 MCP Streamable HTTP + 全能力** | ①传输层重构（§4.2：session/POST 双模/GET 长流/DELETE/进度通知，删 2026-07-28 header 校验）②McpToolRegistry 单源化（§4.3，七件套迁移）③AutomationCore 重构（§4.1，adb 冒烟逐条对照）④控制五件工具 ⑤Origin 同源放行 + `mcpControlEnabled` | 官方 SDK 客户端（Python/TS MCP client）initialize→session→tools/list→call 全链；电脑 Claude `mcp add` 出 12 工具；`app_action tab 2` 真机切页；`app_screenshot` 在 Claude 对话中显示截图；带 progressToken 的长工具可见进度通知；无 session 无头模式照常；既有七件套与 adb 通道回归全绿 |
| **P3 智能遥控** | ToolExecutor `app_action` + system prompt + 状态注入（§6） | 手机 aichat 说「搜流浪地球用第一个源播放」→ TV 自动完成搜索选源起播（真机 E2E）；说「下一集」「切 CCTV5」正确执行 |
| **P4 打磨** | 二维码（qr_flutter 弱网三步）+ 多设备并发实测 + 动作文档对账巡检 + **plugin_agent 新版升级演练**（换 tag 重跑管线 + injectCompat 模板对账，§六.6） | 扫码直达；双设备并发会话不串扰；`automation_catalog_test`（actionCatalog ↔ DebugAutomation case 集合对账）+ `inject_compat_test`（registry 工具表 ↔ MCP tools/list 声明 ↔ agent tools 定义三方对账）进常规测试；NextChat 新版产物经注入模板判定通过 |

每期独立可发版；P1 完成即「局域网远程 AI 聊天」可用，P2 完成「MCP 全自动化」，P3 完成「聊天遥控器完全体」。

## §九、测试与验收

- **单测**（离线）：bootstrap 注入脚本生成（token 开/关两态、origin 占位正确）；`/aichat` 302；Origin 同源放行矩阵（同 Host 放行/外部 origin 403/无 Origin 直连）；**Streamable HTTP 协议矩阵**（initialize 版本协商 body/头两路、session 分配-校验-404-DELETE-过期-LRU 驱逐、POST JSON/SSE 双模选择、GET 长流心跳与广播帧格式、progressToken 接线、batch → 400、无 session 无头直连）；content 数组序列化（text/image 混排）；`automation_catalog_test` 对账。
- **真机**（设备优先级铁律；TV 形态用 AVD tv34 验布局、控制行为须盒子/手机真机）：
  1. P1：电视装壳子 → 手机浏览器 `/aichat` 聊天（§5.3 三条）。
  2. P2：电脑 Claude Desktop 配 `http://<IP>:9978/mcp?token=...` → `app_dump` 看状态 → `app_action play` → `app_screenshot` 确认出画面 → `ui_tap player.next` 切集。
  3. P3：aichat 对话驱动播放链（§八 P3 DoD）。
  4. 异常：token 错 401/403；`aiChatAutoToken` 关闭态；未装 plugin_agent 兜底页；app 后台时 `app_action` 拉活或明确报错。

## §十、风险表

| # | 风险 | 处置 |
|---|---|---|
| 1 | bootstrap 注入改 index.html 响应路径（流式→整读） | index.html 仅 ~2KB 且 no-cache，整读注入无性能影响；`_next` chunk 保持流式 |
| 2 | token 随页面自动下发 = 局域网任何设备可全功能操控 | `aiChatAutoToken` 开关（默认开，安全水位与 /proxy 开放一致并文档明示）；token 可重置即时踢出全部已注入会话 |
| 3 | AutomationCore 重构丢动作/变语义 | 逐 case 对照搬迁 + adb 冒烟清单 + 既有测试；重构是搬运不是重写 |
| 4 | 截图 API 转型失败 / PNG 过大 | 实施时验证 renderView cast；备选原生通道；scale 参数钳制 + 默认 0.5 |
| 5 | app 后台动作失败 | `_ensureForeground()`（targetSdk 28 红利）+ 失败回执明示 |
| 6 | qr_flutter 新依赖弱网风险 | P4 才引入，三步铁律先行；失败则二维码降级为「URL + 复制」现状不动 |
| 7 | 多设备控制交错 | 最后写入胜出语义（单屏物理事实），文档明示不做事务化 |
| 8 | LLM 配置缺失（用户没配 baseUrl/key） | aichat 页面回复网关侧明确错误提示（「请在壳子 设置→AI 助手 配置模型」），不静默空转 |
| 9 | session 泄漏 / GET 长流资源占用 | session 上限 16 LRU 驱逐 + 1h 惰性清理；GET 流 30s 心跳探活；mediaProxy 长流管理经验复用 |
| 10 | 删除 2026-07-28 header 校验破坏既有消费方 | 实施前确认本仓无依赖该 header 形态的客户端（现状生态为 2025-06-18/legacy）；**LOCAL-PROXY-MCP-DESIGN.md §六实施后同步回填改版说明**（活文档纪律） |
| 11 | NextChat 新版改 localStorage 键位/DOM 结构 | `injectCompat` 注入模板版本化 + 降级手动配置引导；`agent_send` selector 随新版 DOM 修正（§六.6 验收清单） |

## §十一、关联

- 前置现状：[AGENT-DESIGN.md](AGENT-DESIGN.md)（/agent-ui 与 /agent-llm 落地记录）、[LOCAL-PROXY-MCP-DESIGN.md](../infra/LOCAL-PROXY-MCP-DESIGN.md)（网关与 MCP 协议基线；**P2 实施后其 §六须回填 Streamable HTTP 改版说明**）
- 共享内核：[VOICE-REMOTE-DESIGN.md](../ui/VOICE-REMOTE-DESIGN.md) §3.1（AutomationCore 同一重构点，语音/远程两线谁先实施谁建，后者直接消费）
- 挂接：ROADMAP 待登记；设置页「本地网关」/「AI 助手」分组扩展

## §十二、落地记录（2026-09-25，与设计的差异以本节为准）

### 12.1 已落地（P1–P3 + P4 二维码）

| 块 | 内容 |
|---|---|
| P1 局域网 aichat | `AgentGateway.bootstrapScript/injectBootstrap`（纯函数，location.origin 动态拼出口，token 开关两态）；`/aichat` 302；删除 `AgentController.injectScript()`（写死 127.0.0.1 旧注入）与 agent_page 的 onLoadStop 注入；`Pref.aiChatAutoToken`（默认开）；网关弹窗（插件中心服务 tab）加 aichat 地址 + 复制 + token 开关 |
| P2 传输层 | mcp_server.dart 重写为标准 Streamable HTTP（2025-06-18 基线）：initialize 版本协商 + `Mcp-Session-Id`（16 上限 LRU + 1h 惰性清理）、POST JSON/SSE 双模（progressToken → progress 帧）、GET 长流（握手帧 + 30s 心跳 + 广播）、DELETE 终止、无 session 无头模式照常；2026-07-28 header 校验删除；Origin 同源放宽（authority == Host 头） |
| P2 工具面 | `McpToolRegistry` 单源（七件套迁移 + 控制五件 app_action/ui_tap/ui_list/app_dump/app_screenshot，control 受 `Pref.mcpControlEnabled` 门控，tools/list 过滤 + call 拦截双闸，切换广播 tools/list_changed）；`AutomationCore`（DebugAutomation.handle 薄转发 + `_lastResult` 回执通道 + actionCatalog + `automation_catalog_test` 对账） |
| P3 智能遥控 | AgentRuntime `_tools` getter = run_script + registry agentTools（排除 app_screenshot）；dispatch 分流（run_script → ToolExecutor，其余 → registry，统一 is_success 协议）；system_prompt.md 增「壳子控制工具」遥控规则段；每轮 system 尾部注入 `appDump()` 状态摘要 |
| P4 二维码 | 网关弹窗渲染首个局域网 aichat 地址的 QrImageView（qr_flutter 已在依赖 4.1.0——pub add 触发弱网全量重解析报误导性 git parameters 错，实际无需新增） |

### 12.2 实锤（后续改这块必读）

1. **dart:io GET 长流两连坑**：①响应头在首次 write 才发出——handler 挂 listener 后不写帧，客户端 `openUrl→close` 与服务端互相等死（握手注释帧修复）；②handler 必须挂起等待断连，否则 handle 的 finally `close()` 立即掐断长流（`await disconnected.future`）。
2. **HttpResponse 同步 write 广播报「StreamSink is bound to a stream」**：per-stream `StreamController` 的 `add`（异步微任务派发）规避，listener 在 `stream.listen` 回调里 write。
3. **3.47 截图 API**：`RendererBinding.renderView` 已 deprecated 且 `RenderView` 无 `paintBoundary`——唯一稳定截图面 = main._builder 包 `RepaintBoundary(key: AppScreenshot.boundaryKey)`（`lib/services/app_screenshot.dart`），`findRenderObject() as RenderRepaintBoundary → toImage`。
4. **agent 线工具定义容错**：`_tools` getter 读 `Pref` 门控在 Hive 未就绪环境（mock 单测/极早期）会 LateInitializationError——try-catch 降级为仅 run_script，工具定义失败不能炸对话。
5. **回执语义**：`ActionResult.ok` 只表达执行链路未抛异常，业务成败在 message 文本里（与真机 toast/logcat 同源）——MCP/LLM 消费方按文本自行判断。
6. **catalog 纪律**：actionCatalog 一行一动作（`- name` 行首格式是对账测试的解析口径），合并行会让对账/覆盖测试双红灯。

### 12.3 测试基线

新增 3 文件 22 用例：`agent_gateway_bootstrap_test`（8，注入两态/幂等/转义/穿越）、`automation_catalog_test`（3，catalog↔源码 case 对账 + 关键动作覆盖 + toJson 契约）、`mcp_streamable_http_test`（11，真实 socket：鉴权/Origin 矩阵/版本协商/session 全生命周期/batch 拒绝/门控两态/广播帧/405）。全量 `flutter test` 813 用例全绿。

### 12.4 待办

- **真机验收**（§九清单）：手机浏览器经 `/aichat` 开聊、电脑 Claude Desktop 全链（含截图看图）、aichat 说「搜 xx 用第一个源播放」E2E、扫码直达、token 开关两态、后台拉活。
- **multi-device 并发实测**（多浏览器同时 aichat + MCP 客户端并存）。

### 12.5 plugin_agent 1.1.0 升版记录（2026-09-25，§六.6 机制落地）

- **injectCompat 版本化已实施**：`PluginMeta.injectCompat`（缺省 1 = 存量 v2.12.4 产物兼容，降级只对声明更高版本的包生效）；`AgentGateway.supportedInjectCompat = 1`，超支持值注入「手动配置引导横幅」（不写页面配置——键位未知时写错比不写更糟）。单测覆盖两态 + 缺省兼容。
- **NextChat 升级实锤**：v2.16.1（2025-07）引入 `app/mcp/actions.ts`（'use server'，被 5 处深度引用）——**Server Actions 与静态导出不兼容且其 MCP 市场功能依赖 Node 服务端，静态场景无增益**，降选 **v2.15.8**（无 Server Actions，`access-control`/`openaiUrl`/`textarea` 全部与 v2.12.4 同形，bootstrap v1 模板直接兼容）。构建：clone v2.15.8 → next.config.mjs 注入 `basePath: "/agent-ui"` → `yarn export`（node22，install 341s + export 271s）→ 剔 `serviceWorkerRegister.js`（export 会生成它，SW 缓存会顶掉网关注入的 no-cache index.html）。
- **发布三件事完成**：`pack/dist/DsPlayer-Agent-UI-plugin-1.1.0.apk`（3.89MB，vc2）；市场上架 `packages/agent-1.1.0.apk`（旧包删除，三处 md5 一致 `b64f152c…`，updatedAt 已刷，远端 raw 复核通过）；PLUGIN-MARKET-DESIGN §十四版本现状已回填。

——完——
