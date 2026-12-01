# App 内置 Coding Agent 设计（NextChat H5 + Dart Agent Runtime）

> 状态：已实施 ｜ 最后更新：2026-09-15 ｜ 关联版本：v0.3.4
> 需求来源：[AGENT_INTEGRATION.md](../archive/AGENT_INTEGRATION.md)（原始想法文档，保留作背景，不再直接指导实施）。
> 本文档是对其的**落地化重构**：结合本项目已有家底（本地网关 9978 / QJS 引擎 / py 插件 /
> flutter_inappwebview fork / LogBus / DebugAutomation）重新定型，修正原文档与现状冲突的部分。

---

## 一、结论速览（与原文档的差异决策表）

| 项 | 原文档方案 | 本项目落地方案 | 理由 |
|---|---|---|---|
| H5 宿主 | `asset:///` 直接加载 NextChat 产物 | **本地网关静态路由托管**：`http://127.0.0.1:<port>/agent-ui/`，网关 handler 从 Flutter assets（或下载包目录）流式读文件 | 统一 Android/Windows 双端加载方式；彻底规避 Next.js 绝对路径 `/_next/...` 与 file/asset scheme 的白屏坑；复用网关现有端口管理 |
| WebView 插件 | 新引 flutter_inappwebview ^6.0.0 | **复用现有 fork 版**——项目已两处在用：T4 action 内嵌页（已收敛为 `pages/common/webview_page.dart`，Agent 页的直抄模板）+ 嗅探（`sniff_runner.dart`），pubspec dependency_overrides 已钉 | 零新增依赖；AGP9 proguard 兼容与桌面降级策略（外部浏览器+toast）均已趟平 |
| JS 执行引擎 | TODO：集成 flutter_js | **QJS 引擎**（plugin_qjs，QuickJS so 载体，`qjs_runner_pool` 已支持任意 JS 求值） | 引擎、跨包 dlopen、进程池全部现成 |
| Python 执行引擎 | TODO：集成 chaquopy | **plugin_python 扩展一个 generic eval 入口**（现状是「已装源 + method 调用」模型，不支持任意脚本） | P3 小改动；扩展前 py 工具先降级为「仅已装源可调」 |
| API Key | 硬编码在 Dart 源码 | **Hive 存储 + 设置页「AI 助手」分组配置**（baseUrl/model/key 三项，OpenAI 兼容协议） | 硬编码 key 会随混淆包泄漏；多模型可切换 |
| NextChat 产物分发 | 打进 APK assets | **独立插件 `plugin_agent`（APK 载体，import 模式）**，与 mpv/py/qjs 四插件同生态。**import 型插件统一生命周期（用户定稿理念）**：APK 可直装（无 LAUNCHER 不占图标）→ 插件中心识别 → 一键固化到 files + 跳系统卸载（复用 MPV 转换链路三态管理）；也支持文件导入。PluginCenter 扩展 kind 分流 + 新增从已装 APK sourceDir 读 assets 的固化方法；网关 `/agent-ui` 从 files 插件目录读文件 | APK 即 zip，导入与 zip 同一安装代码路径（QJS 插件已验证该发布形态）；产物 5–10MB 不占本体体积门（APK-SIZE-20MB）；直装/导入/固化三通道全走既有插件管理链路，免安装零成本试用、卸载干净，Windows 端纯 Dart IO 同机制可用 |
| MCP 工具协议 | 自造 run_script 单工具 | **保持 run_script 单工具**（控制复杂度），但结果协议对齐网关 /mcp 的 JSON 风格；二期可选把 Agent 暴露成网关 `/agent` MCP 端点供桌面 Claude 驱动 | 原文档闭环已被「JSON 合格率 + 反馈重试」验证过思路，不推翻 |
| 脚本沙箱 | `Process.run('sh', -c)` 直跑 | **白名单命令表**（ping/curl(仅 127.0.0.1/局域网)/ls/cat 等只读集）+ 超时 10s + 输出截断 64KB；Android 上 sh 仅作降级 | App 内放任意外 shell = 拿用户手机开洞，不可接受 |
| 日志/调试 | debugPrint | **LogBus**（tag `[AGENT]`，key 自动脱敏）+ DebugAutomation 语义 action | 项目既有机制，真机排查与自动化测试复用 |

## 二、总体架构

```
┌─ DsPlayer App 进程 ─────────────────────────────────────────────┐
│                                                                  │
│  lib/pages/agent/               lib/services/agent/              │
│  ┌──────────────┐   GetX rx    ┌─────────────────────────────┐   │
│  │ AgentPage    │─────────────►│ AgentRuntime（ReAct 状态机） │   │
│  │ (GetX)       │              │  · SSE 解析/转发             │   │
│  │  └ InAppWeb- │◄──SSE 流────│  · 打断封存（client.close）  │   │
│  │    View      │              └──────┬──────────┬───────────┘   │
│  └──────┬───────┘                     │          │               │
│         │ HTTP GET /agent-ui/*        │ tool_calls        │ HTTPS │
│         ▼                             ▼          │        ▼       │
│  LocalGateway(9978)          ┌──────────────┐    │   LLM API      │
│   · /agent-ui 静态托管  ────►│ ToolExecutor │    │  (OpenAI 兼容  │
│     ↑ 读 files 插件目录       │  js→QJS 引擎 │    │   chat/        │
│     │ (PluginCenter 安装)     │  py→插件 eval│    │   completions) │
│   · /proxy（现状）           │  shell→白名单│    │                │
│   · /mediaProxy（现状）      └──────────────┘    │                │
│   · /mcp（现状）                                     │                │
│  plugin_agent（APK，kind=agent-ui）= assets/www 静态  │                │
└──────────────────────────────────────────────────────┴────────────────┘
```

数据流一句话：NextChat 前端照常发起 `/v1/chat/completions` fetch → WebView 拦截
`shouldInterceptFetchRequest` 截获 → AgentRuntime 以拦截到的 messages 为对话上下文，
注入 system 规矩 + tools 定义后**由 Dart 侧**直连 LLM（SSE）→ 逐行伪装成标准
event-stream 写回 WebView（`<think>` 折叠框照常渲染）→ 遇 tool_calls 则本地执行
→ 结果以 `role:tool` 回灌 → 循环至合格或达上限（默认 3 轮）。

## 三、阶段 P0：NextChat 产物管线 → plugin_agent 插件包

### 3.1 构建（一次性：`tools/build_agent_ui/` 脚本 + `plugin_agent/` gradle 工程）

1. `git clone https://github.com/ChatGPTNextWeb/NextChat.git`，锁 release tag。
2. NextChat 上游已提供静态构建路径（`export BUILD_MODE=standalone` 及
   Docker/静态部署形态）；若当前版本 Next build 无法纯静态导出，则回退
   `next build` + `next export`（旧 pages router 版本支持）。
3. 打包为 APK 插件（独立 gradle 工程 `plugin_agent/`，布局对齐 plugin_qjs）：
   ```
   plugin_agent/                    # 仓库根目录新工程（app 模块 + gradle 文件）
     app/src/main/assets/
       plugin.json                  { name:"Agent UI", version, kind:"agent-ui", installMode:"import" }
       www/                         index.html + _next/... （产物全量，含 sha256 清单）
   ```
   - 工程属性：`applicationId com.dsplayer.plugin.agent`、零权限、无 LAUNCHER、
     minSdk 24（对齐本体）；产物无 ABI 差异（纯 assets），**单包出 apk 不分 per-abi**，
     版本号规则对齐 docs/RELEASE.md；
   - **import 模式说明**：APK 只是被插件中心当 zip 读（assets/ 条目落 files 目录），
     不需要用户去系统里安装——与 QJS 插件发布形态完全一致；
   - 全量替换 `index.html` 及 chunk 内 `/_next/` 绝对引用为 `./_next/`（兜底；
     走网关 http 后非必需，保留以兼容系统浏览器直开场景）；
   - 体积门：产物 >12MB 触发裁剪（删 locale/font chunk）后重打。

### 3.2 宿主侧：PluginCenter 扩展 + 三通道接入 + 网关托管

> 三通道即 **PLUGIN-DESIGN §八「import 型插件统一生命周期」标准**（2026-09-10
> 定稿）的三通道，agent 是该标准首个资源型践行者；标准同时要求 qjs 卡片补齐
> 一键固化（可先行）与插件页卡片按 kind 泛化。

**三通道接入（全走既有链路，用户定稿的 import 型插件统一生命周期）：**

| 通道 | 用户动作 | 链路 |
|---|---|---|
| A. APK 直装 | 像普通应用一样安装 plugin_agent APK（无 LAUNCHER，不占桌面图标） | 插件页「Agent UI」卡片检测到已装包 → 展示版本 → **一键「固化并卸载」**（复用 MPV `_convertToFiles` 流程） |
| B. 文件导入 | 插件中心导入 .apk/.zip 文件 | `installFromFile` kind 分流：agent-ui 解压 `assets/www/`（或裸 zip `www/`）落 files |
| C. 仅 files | 固化/导入完成后的稳态 | 插件页卡片展示版本 + 卸载入口 |

- **PluginCenter 扩展**：
  - `installFromFile` 按 `plugin.json.kind` 分流——so 类落 libDir 不动；`agent-ui`
    类解压 `assets/www/**` 到 `filesPluginDir()/agent_ui/`（纯 Dart IO，双端同
    机制），meta 随包落盘；
  - 新增 `installFromInstalledApk(String apkSourceDir)`（`installFromLibDir` 的
    资源版姊妹方法）：把已装 APK 的 `sourceDir` 当 zip 读，解 `assets/www/**`
    落 files——MPV 走 `nativeLibraryDir`（so），agent 走 `sourceDir`（assets），
    二者互不影响；
  - 三态来源管理（仅 APK / 仅 files / 并存+版本比对提示固化更新）复用
    `plugins_page.dart` 现有实现，卡片从「MPV 专属」泛化为按 kind 渲染。
- **网关**：`/agent-ui/<path>` 从 `agent_ui/` 目录读文件（路径穿越防护：
  realpath 须落在目录内；Content-Type 按扩展名表）；未安装插件 → 返回内置
  兜底页（单文件 HTML：引导 APK 直装或插件中心导入，装完一键固化）。
- **AgentRuntime / ToolExecutor 留在宿主**（它们复用宿主 QJS/py 引擎与网关，
  不进插件——与 mpv 插件模式同构：插件只带载体资源，驱动逻辑在宿主）。

### 3.3 P0 验收

- [ ] **通道 A**：直装 APK → 插件页卡片识别（含版本）→ 一键固化 + 跳卸载页 →
      卸载后 files 仍可用、卡片变「仅应用内」态
- [ ] **通道 B**：同一 APK/zip 走文件导入落 files；两种载体前缀（`assets/www/`、
      `www/`）均可导入
- [ ] Android WebView（fork 版）与桌面系统浏览器（降级路径）均能经
      `http://127.0.0.1:<port>/agent-ui/` 打开并完成一轮纯聊天（不拦截、直连
      真实 API 配置）；卸载插件后回兜底页
- [ ] 路径穿越防护用例（`../` 序列 403）+ 解压即验证 manifest sha256

## 四、阶段 P1：WebView 宿主与请求拦截

### 4.1 文件落点

WebView 用法直接照抄 `pages/common/webview_page.dart`（原 action_webview_page，同为 InAppWebView
路由页，含 controller 管理/桌面降级/进度条样板），仅新增 fetch 拦截与打断按钮差异点：

```
lib/pages/agent/
  agent_controller.dart   — GetX：runtime 状态机驱动、打断、配置注入
  agent_page.dart         — AppBar(打断按钮) + InAppWebView
lib/services/agent/
  agent_runtime.dart      — ReAct 循环（纯逻辑，可单测）
  sse_parser.dart         — SSE 行解析 → delta 事件（纯逻辑）
  llm_client.dart         — OpenAI 兼容 SSE 请求（http.Client，支持 close 取消）
  tool_executor.dart      — run_script 分派（纯逻辑壳，引擎调用可注入 mock）
```

### 4.2 拦截契约

- `shouldInterceptFetchRequest`：URL 命中 `"/v1/chat/completions"` →
  解 body 取 `messages`，返回 `FetchRequestResponse(stream, 200,
  Content-Type: text/event-stream)`。其余 fetch 放行。
- WebView 设置：`javaScriptEnabled / domStorageEnabled / transparent`（对齐
  「放映手册」夜场主题，NextChat 有暗色模式可联动）。
- 桌面端：沿用共用 webview_page 既有降级——`PlatformUtils.isAndroid` 判定，
  非 Android 直接外部浏览器打开 `http://127.0.0.1:<port>/agent-ui/` + toast（网关
  托管 http 地址恰好是系统浏览器可直接打开的形态，比 action 页的任意 URL 更顺）。
- 布局：`SafeArea` + 底部留出手势条；页面入口一期放「插件/工具」页同水位 +
  设置页分组入口，不占底部导航。

### 4.3 配置注入（替代硬编码）

```dart
// Hive box 'agent': baseUrl / apiKey / model / maxLoops(默认3) / enabled
// AgentRuntime 构造时读取；system prompt 模板存 assets/agent/system_prompt.md
// LogBus 输出前对 apiKey 做 sk-**** 脱敏
```

## 五、阶段 P2：AgentRuntime 状态机（继承原文档闭环，工程化重写）

保留原思路三条支柱，逐条工程化：

1. **流式转发**：`sse_parser.dart` 纯函数化——输入行流，输出
   `ContentDelta(text) | ReasoningDelta(text) | ToolCallDelta(id,name,args) |
   Done` 事件；转发时原样透传 SSE 原始行给 WebView（不重拼 JSON，降低失真）。
2. **打断封存**：`llm_client` 持独立 `http.Client()`，打断 = `close()` 切 socket +
   `_interrupted` 标志；无论正常结束或打断，**已累积的部分回复必须 append 进
   messages**（原文档核心正确点，保留）；打断还要能掐断「第 2/3 轮自检间隙」
   ——for 循环每轮开头检查标志。UI 侧：AppBar 常驻停止按钮，仅 runtime 活跃时可见。
3. **JSON 合格率闭环**：工具返回
   `{"is_success":bool, "error_msg"?, "verified_data"?}`；不合格 → `role:tool`
   回灌 → 模型自修。轮数上限 `maxLoops`（默认 3）可配置，防死循环烧 token。

## 六、阶段 P3：ToolExecutor 引擎路由

| language | 执行路径 | 现状缺口 | 措施 |
|---|---|---|---|
| js | `QjsRunnerPool` 临时脚本求值（console.log 劫持收集 stdout，最后行 JSON 解析） | 无 | 纯复用 |
| py | plugin_python 调用链 | 现为「已装源 + method」模型 | 插件侧加 `eval` 通用入口（临时脚本执行 + stdout 回传）；完成前 py 分支返回「暂不可用」引导文案 |
| shell | `Process.run` + 白名单 + 10s 超时 + 输出 64KB 截断 | Android SELinux 限制 | 白名单只读命令集；Windows 全量验证、Android 按可用性降级 |

- 合格率 rubric 一期沿用 `score >= 90 && status` 示例协议，参数化进 system prompt；
  二期允许任务级自定义校验器（Dart 闭包注册表）。
- 所有执行结果过 LogBus（tag `[AGENT]`），脚本输出含 key/密码样字符串时打码。

## 七、阶段 P4：设置 / 日志 / 自动化测试接线

- 设置页新增「AI 助手」分组：开关 / baseUrl / apiKey（密文输入框）/ model /
  最大自检轮数（UI 包版本展示改走插件中心既有卡片，不在设置页重复）。
  存储 Hive，key 不入日志（脱敏规则复用 Logger 设计）。
- DebugAutomation 语义 action（复用 UiActions 注册表）：`agent_open` /
  `agent_send(text)` / `agent_interrupt` —— 支撑 dev.ps1 真机自动化冒烟。
- 单测（离线，纯逻辑层）：`sse_parser_test`（含 tool_calls 分片/`[DONE]`/畸形行）、
  `agent_runtime_test`（mock LLM 流：一轮直出 / 工具循环至合格 / 打断封存）、
  `tool_executor_test`（js 求值、JSON 不合格反馈、shell 白名单拦截）、
  `plugin_center_agent_ui_test`（kind 分流/解压/路径穿越防护/卸载）。
  目标：`flutter analyze` 0 error，新用例全绿，总门禁沿用 ROADMAP 基线。

## 八、实施清单（按序）

| # | 任务 | 产出 |
|---|---|---|
| 1 | P0 产物管线：NextChat 构建 + 路径改写 + plugin_agent gradle 工程出 APK | `plugin_agent/`（gradle 工程）+ `plugin_agent-<ver>.apk` |
| 2 | P0 PluginCenter kind 分流 + `installFromInstalledApk`（已装 APK 固化）+ 插件页卡片三态泛化 + 网关静态路由 `/agent-ui/*` + 兜底页 | `plugin_center.dart`/`plugins_page.dart`/`local_gateway.dart` 扩展 |
| 3 | P1 AgentPage/Controller + fetch 拦截 + 配置注入（Hive + 设置分组） | `lib/pages/agent/` + 设置接线 |
| 4 | P2 AgentRuntime + sse_parser + llm_client（含打断） | `lib/services/agent/` |
| 5 | P3 ToolExecutor：js 复用 QJS / shell 白名单 / py eval 扩展（plugin_python 侧） | `tool_executor.dart` + 插件 PR |
| 6 | P4 单测 + DebugAutomation actions + LogBus 接线 | `test/agent_*_test.dart` |
| 7 | 真机验收（Android 优先，Windows 走降级路径）+ 更新本档与 ROADMAP + plugin_agent APK 上 Releases（对齐 PLUGIN-DISTRIBUTION 渠道矩阵） | 验收记录 + 发包 |

## 九、风险表

| 风险 | 影响 | 对策 |
|---|---|---|
| NextChat 新版（App Router）无法纯静态导出 | P0 卡死 | 锁定旧 pages-router release tag 构建；终极退路：放弃 WebView，用 Flutter 原生自研极简 chat 页（`pages/agent/` 仅换视图层，services 层全部复用）——**services/视图解耦已按此设计，退路成本可控** |
| fork 版 WebView 在 Windows 无可见 WebView2 实现 | 桌面端无 UI | **已有既定答案**：沿用共用 webview_page 同款降级（外部浏览器打开网关 http 地址 + toast），不阻塞桌面端交付 |
| Next.js 产物体积超标 | 插件包过大、下载体验差 | 体积门：产物 >12MB 即触发裁剪（删 locale/font chunk）；插件独立分发不占本体门禁 |
| 用户未装 plugin_agent 就进 Agent 页 | 空白/困惑 | 网关兜底页 + 插件中心引导文案；Agent 页入口在未装插件时置灰提示（对齐未装 MPV 插件时的回退体验） |
| LLM API 明文 key 在 WebView fetch 中可见 | 泄漏 | 正式链路 key 只存在于 Dart 侧，NextChat 的原生请求体被整体替换，前端拿不到 key；设置页密文框 + 日志脱敏 |
| 模型 Function Calling 能力弱导致循环空转 | 烧 token | maxLoops 硬上限 + 连续 2 轮工具结果相同提前终止 + 提示用户换模型 |

## 十、验收标准（整体）

1. Android 真机：Agent 页可用 NextChat UI 对话；下达「写一个 JS 脚本计算 xx」类
   任务，能观察流式思考 → 本地执行 → 不合格反馈 → 自修 → 合格汇报闭环；
   中途点停止，会话上下文保留且无崩溃。
2. `flutter analyze --no-pub` 0 error；`flutter test --no-pub` 含新增 agent 用例全绿。
3. arm64 APK ≤ 21MB 门禁不破（NextChat 产物不入包验证）。
4. DebugAutomation 冒烟：`agent_open → agent_send → 截图 → agent_interrupt` 全链通过。

---

*挂接：ROADMAP 阶段 G（Agent 助手）·  关联文档：LOCAL-PROXY-MCP-DESIGN（网关/token）、
QJS-PLUGIN-DESIGN（引擎）、PLUGIN-DESIGN / PLUGIN-DISTRIBUTION / PLUGIN-CENTER-DESIGN
（插件机制与分发）、APK-SIZE-20MB（体积门）、LOGGER-DESIGN（LogBus）。*

---

## 十一、落地记录（2026-09-11，与设计的差异以本节为准）

### 11.1 核心架构差异：fetch 拦截 → 网关 `/agent-llm` SSE 端点

设计 §4.2 的「WebView `shouldInterceptFetchRequest` 截获 + 返回流式
FetchRequestResponse」**不可行**——项目 fork 版 flutter_inappwebview 的该回调
签名是 `Future<FetchRequest?>`，只能改写请求、**无响应改写能力**（无
FetchRequestResponse 类型，一次性 body 也谈不上流式）。

落地改为：**本地网关新增 `POST /agent-llm(/v1)/chat/completions` 端点**
（`lib/services/gateway/agent_gateway.dart`），AgentRuntime 以网关 handler 为
出口逐行写回 event-stream。NextChat 前端经 localStorage 注入
（key=`access-control`，`openaiUrl`/`useCustomConfig`/`openaiApiKey`）把 LLM
出口指向 `http://127.0.0.1:<port>/agent-llm`，`openaiApiKey` 注入 MCP token
（Bearer 鉴权对齐 /mcp）。收益：

- **真流式**（HttpServer 响应逐行 flush，打字机/`<think>` 折叠照常）；
- **打断即断连**（前端停止/页面关闭 → response.done → runtime.interrupt）；
- **桌面浏览器直开获得完整 Agent 能力**（同源直连网关，不再只是纯聊天降级）；
- 中间轮 `data: [DONE]` 过滤 + 工具状态以伪装 content delta 帧注入
  （`> 🔧 run_script(js) 执行中…`），多轮拼接成一条连续 SSE 流。

### 11.2 NextChat 产物管线实锤

- main 分支（App Router + Server Actions + ESLint 报错）无法静态导出，**锁定
  v2.12.4 tag**（同为 Next 14 App Router 但无 Server Actions）；`yarn export`
  + `basePath: "/agent-ui"`（已硬编码进其 next.config.mjs）一次成功，产物
  7.7MB（< 12MB 体积门）→ APK 3.5MB；
- **AGP 默认 ignoreAssetsPattern 含 `<dir>_*`——`_next` 目录不打进 APK**
  （真机实锤：资源全 404、MIME 退化为 text/plain 被 WebView 拒执行）。
  plugin_agent/app/build.gradle.kts 已覆盖 `androidResources.ignoreAssetsPattern`
  去掉该段；index.html 内无 basePath 的 serviceWorker 残留引用已剔除。

### 11.3 ToolExecutor js 后端：QJS eval worker

QjsRunnerPool 源 worker 协议强制 init 加载源模块（空 api 必炸），无法裸 eval。
落地：`qjsEvalWorkerMain`（qjs_worker.dart）——独立轻量协议（init 建
QuickjsEngine + JsHostApi[同步 req/本地存取] / eval[console 收集]/ destroy），
`QjsRunnerPool.evalScript()` 统一入口（30s 超时强杀重建）。受「quickjs 桥
trampoline 全局单注册」约束，**eval worker 与源 worker 互斥**（互相 spawn 前杀
对方，Agent 工具频率低，拉锯可接受）。

### 11.4 其他实锤

- LLM client 用 dart:io HttpClient（零新依赖），**必须显式 `req.contentLength`**
  ——dart:io 默认 chunked 请求体，mock 网关实锤 `Connection closed before full
  header`；baseUrl 宽容拼接（非 /v1 结尾自动补）。
- 网关 `/agent-ui` 静态托管：`Uri.pathSegments` 对尾斜杠产生空段，穿越防护
  需先 removeWhere 空段再拒 `..`（首版把尾斜杠 403 的实锤）；`_next` 资源
  immutable 长缓存，index.html no-cache。
- DebugAutomation 新 action：`agent_open[/:hash]`（arg 可带 NextChat hash 路由
  如 `/chat` 直达聊天页）/ `agent_send`（JS 注入 textarea + Enter）/
  `agent_interrupt` / `agent_cfg`（baseUrl/key/model JSON 注入，mock 联调用）。
  注意 adb 传 `/chat` 会被 MSYS 路径转换污染，需 `MSYS_NO_PATHCONV=1`。
- 未做：plugin_python eval 通用入口（py 分支返回降级文案，见 §六）、插件包
  Releases 上传（随下个发版）。
