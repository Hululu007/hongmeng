# GATEWAY-HOME-DESIGN — 9978 网关首页（Web 控制台）

> 状态：已实施（360dp 窄屏目测与 Claude 实连待人工） ｜ 最后更新：2026-09-26 ｜ 关联代码：lib/services/gateway/gateway_home.dart、lib/services/gateway/local_gateway.dart
> 原型：[gateway-home-prototype.html](gateway-home-prototype.html)（自包含响应式，日/夜可切，无外部依赖）
> 需求来源：用户 2026-09-26「9978 根路由要显示有意义的内容，美观、适配 PC 与移动端」。

## §一、定位与目标

**一句话**：`http://<设备IP>:9978/` 从 404 变成**网关门户页**——局域网内任何人（家人/自己的电脑/手机浏览器）打开即见「这台设备跑着什么、能干什么、怎么用」，并把高频动作（AI 对话遥控、MCP 配置）做成一键直达。

**访问者与诉求**：

| 访问者 | 诉求 |
|---|---|
| 自己（手机/电脑浏览器） | 快速进 AI 对话遥控；看设备/服务状态；拿 MCP 配置 |
| 电脑端（配 MCP/调试源） | 拿端点与 Claude 配置 JSON；确认网关活着、版本对不对 |
| 家人 | 一个能点的入口进 AI 对话（不需要懂端口/路径） |

**非目标**：不做鉴权门户（与 /proxy 同水位：局域网可信开放）；不做实时日志流；不做远程控制台（控制走 aichat/MCP，页面只做**状态展示 + 入口导航**）；不引入任何外部 JS/CSS 依赖（局域网可能无外网，单文件自包含）。

## §二、信息架构（五分区，原型同构）

```
┌────────────────────────────────────────────────────┐
│ ① 品牌条  DsPlayer 网关 · HONOR AMG-AN00            │
│           v0.5.11 · 已运行 3 天 2 小时 · 端口 9978  │
├────────────────────────────────────────────────────┤
│ ② 状态卡（grid 自适应 2×2 / 4×1）                   │
│  [网关·运行中] [AI 遥控·在线] [MCP·12 工具] [源·23 个] │
├────────────────────────────────────────────────────┤
│ ③ 正在播放  央视大全[官] ·《流浪地球》第 1 集         │
│             （空闲时显示「设备空闲」）                │
├────────────────────────────────────────────────────┤
│ ④ 快速入口（核心价值区）                             │
│  ┌───────────────┐  ┌────────────────────────────┐ │
│  │ ✦ AI 对话遥控   │  │ MCP 服务（Streamable HTTP）  │ │
│  │ 打开 /aichat →  │  │ 端点 + 复制 Claude 配置 JSON │ │
│  └───────────────┘  └────────────────────────────┘ │
│  源代理 API：/api/<siteKey>/…（面向源作者，折叠说明）  │
├────────────────────────────────────────────────────┤
│ ⑤ 页脚  文档（GitHub）· 页面生成时间                  │
└────────────────────────────────────────────────────┘
```

各分区内容口径：

1. **品牌条**：产品名 + 设备型号（MethodChannel 取 ro.product.model，失败省略）+ app 版本（`Constants.appVersion`）+ 运行时长（main 启动时间戳起算，`X 天 X 小时` 粒度）+ 端口。
2. **状态卡**（四张，纯展示）：网关（运行中/端口）、AI 遥控（插件可用且网关启 → 在线；未装 → 未安装）、MCP（工具数 = `McpToolRegistry.visibleTools.length`，控制开关关闭时显示「仅源调试」）、影视源数量（`SiteController.sites.length`，容错 `-`）。
3. **正在播放**：DetailController 在播 → 源名/片名/集数；MusicController 在播 → 歌名；两者皆无 → 「设备空闲」。全部容错（dump 整段 try 教训），采集失败即空闲。
4. **快速入口**：
   - **AI 对话遥控**：大按钮直开 `/aichat`（唯一强入口，占视觉 C 位）。
   - **MCP 服务**：干净端点文本 + 「复制 Claude 配置 JSON」按钮（复用 `McpServer.mcpServersJson`，token 受 `aiChatAutoToken` 开关管——关时 JSON 省略 headers 并提示「token 见 app 网关设置」）+ 控制工具开关状态一行说明。
   - **源代理 API**：`<details>` 折叠块，面向源作者写 3 行示例（`/api/<siteKey>/`、`/mediaProxy?url=`、`/ping`），默认收起不干扰。
5. **页脚**：GitHub 仓库链接 + 「页面生成于 HH:mm:ss」（服务端渲染时间戳，刷新即新）。

## §三、技术方案：服务端渲染单文件 HTML

**选型**：Dart 侧拼 HTML 字符串（数据内嵌），**不做** SPA/外部框架/静态资产文件。理由：零依赖（离线局域网可达）、单 handler 即完成、页面无交互状态（复制按钮用 20 行内联 JS，`navigator.clipboard` + `execCommand` 兜底）。

- 新文件 `lib/services/gateway/gateway_home.dart`：
  ```dart
  abstract final class GatewayHome {
    /// 数据快照采集——全部独立 try-catch，任一失败降级为 '-'/'空闲'
    static Map<String, String> _collect();
    static String render(); // 快照 → 完整 HTML（含内嵌 CSS/JS）
  }
  ```
- 路由：`local_gateway._handle` 增 `path == '/' || path == '/index.html'` → `GatewayHome.render()` 写回（text/html; charset=utf-8）。
- uptime 起点：main() 里记一行启动时间戳（静态字段）。
- 设备型号：优先 MethodChannel `getDeviceInfo`（kernel_plugin 通道顺带），失败回落 `Platform.operatingSystemVersion`。

## §四、视觉规范（放映手册 Web 化）

| 令牌 | 亮色（日场） | 暗色（夜场，`prefers-color-scheme: dark`） |
|---|---|---|
| 背景 | `#FAFAF7` 纸白 | `#16161C` |
| 卡片 | `#FFFFFF` + 1px 边 + 轻阴影 | `#1E1E26` + 边 |
| 主色 | `#FF512F` 落日焰火（按钮/高亮） | 同色提亮 `#FF6A47` |
| 文字 | `#222` / 次 `#666` | `#EAEAEA` / 次 `#999` |
| 圆角/间距 | 卡 12px / 页 padding 24px（移动 14px） | 同 |

- **响应式**：状态卡 `grid-template-columns: repeat(auto-fit, minmax(150px, 1fr))`（PC 4 列 / 移动 2 列自动换行）；快速入口 `minmax(280px, 1fr)`（PC 两列 / 移动单列）；`max-width: 880px` 居中限宽（PC 不拉伸）。
- 字体系统栈 `system-ui`；标题 15-18px、正文 12-13px（信息密度型页面）。
- 交互态：入口卡 hover 抬升（PC）；复制按钮点击后文案变「已复制」1.2s。

## §五、安全水位

1. 页面**无鉴权**（与 /proxy 同水位）：展示的设备名/版本/播放状态属低敏信息；**不展示** token 明文、收藏/历史等用户数据。
2. **Claude JSON 的 token 下发受 `aiChatAutoToken` 开关管**（与 aichat 页面下发同一开关）：关 → JSON 省略 `headers` 字段 + 页面提示手动填；开 → 带完整 Bearer。
3. 页面不含任何可写操作（复制进剪贴板是访问者本地行为）。
4. `mcpControlEnabled` 关 → MCP 卡显示「仅源调试（7 工具）」。

## §六、实施清单

| # | 任务 | 验收 |
|---|---|---|
| 1 | `GatewayHome.render()/_collect()` + main 启动时间戳 | `curl http://127.0.0.1:9978/` 返回完整 HTML；各数据与 app 实况一致 |
| 2 | 根路由接入 `_handle` | `/` 与 `/index.html` 200；其余未知路径仍 404 |
| 3 | 复制按钮 JS（clipboard API + fallback） | PC Chrome/Edge、手机浏览器点「复制」均有 toast 且剪贴板正确 |
| 4 | Claude JSON 按开关带/不带 headers | 开关两态对比 |
| 5 | 容错：杀掉 DetailController 场景（未播放） | 播放卡显示「设备空闲」，页面不 500 |
| 6 | 响应式与日夜 | PC 880px 居中 4 卡；手机 390px 单列 2 卡行；系统暗色自动适配 |

单测：`gateway_home_test`——render() 含关键锚点（`/aichat` 链接、mcp 端点、版本号、设备空闲兜底）、采集容错（无 controller 环境不抛）、JSON 开关两态。

## §七、风险

| # | 风险 | 处置 |
|---|---|---|
| 1 | 信息暴露面扩大（设备型号/播放内容局域网可见） | 与 /proxy 同水位可接受；文档明示；`gatewayEnabled` 总开关关闭即全下线 |
| 2 | 主 isolate 渲染开销 | 单次字符串拼接 <1ms；无轮询无长连接 |
| 3 | 控制器采集炸主线程 | 采集全独立 try-catch（dump 教训），失败降级文案 |
| 4 | Claude JSON 带 token 的泄露面 | 受 `aiChatAutoToken` 开关管（与 aichat 同一水位）；token 可随时重置 |

## §八、关联

- [LOCAL-PROXY-MCP-DESIGN](LOCAL-PROXY-MCP-DESIGN.md)（网关本体与 MCP）、[AICHAT-REMOTE-DESIGN](../agent/AICHAT-REMOTE-DESIGN.md)（aichat/MCP 功能面）
- 原型：[gateway-home-prototype.html](gateway-home-prototype.html)
- 后续可选（不承诺）：活跃流数（需跨 isolate 桥接）、自动刷新、二维码（需内嵌 QR 生成器）

——完——

---

## §九、落地记录（2026-09-26 实施完成）

- **模板资产化（用户拍板二次修正）**：页面 HTML **不塞 Dart**——放
  `assets/web/gateway/index.html` 打包成资产，`GatewayHome._template()`
  rootBundle 加载 + 缓存，渲染 = `{{KEY}}` 占位符替换（push 面板同款伺服
  形态）。**DIY 美化直接改 assets/web/gateway/index.html 后重新打包即可**；
  占位符清单见模板头部注释。Claude 配置 JSON 由 Dart 构造为 JSON 字符串
  字面量（jsonEncode 转义）整体替换 `{{CLAUDE_JSON}}`，其 LOCATION 由页面
  JS 按 location.origin 运行时替换。

- 实施 = §六清单全量：GatewayHome（render/_collect/dispatchKey + startedAt）、根路由与 `/remote/key/<code>`、main 启动时间戳；遥控器面板（D-pad/OK/返回/主页/菜单/音量±/静音/播放暂停/快进退/数字 0-9/语音键 84）内嵌页面，入口卡打开。
- **按键注入方案实锤**：`MainActivity.dispatchKeyEvent(KeyEvent(ACTION_DOWN/UP, code))`（runOnUiThread）把局域网按键合成为**本窗口**原生 KeyEvent——引擎按键流（HardwareKeyboard→Focus→Shortcuts）与实体遥控器同一条路，INJECT_EVENTS 不涉及（只进自己窗口）；无需 shell `input`（SELinux 拦）也无需 Dart 侧合成（无公开 API）。
- 真机验收（荣耀）：`curl /` 返回完整页（品牌条/状态卡/入口/遥控器 JS 锚点全中）；`POST /remote/key/24` ×3 → `{"ok":true}`；`/remote/key/4` 返回键 → 壳子弹「再按一次返回键退出」toast（截图铁证，双击退出逻辑响应=完整走壳子按键语义）。
- 测试：gateway_home_test 4 用例（锚点/容错降级/Claude JSON 两态/VM dispatchKey false）；全量 872 绿。
- 备注：Claude JSON 的 LOCATION 由页面 JS 按 location.origin 运行时替换（服务端不做 host 假设，同 bootstrap 口径）；token 下发受 aiChatAutoToken 开关管。
