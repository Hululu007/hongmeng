# 智能语音遥控器设计（VOICE-REMOTE-DESIGN）

> 状态：设计稿（2026-09-26 按 v0.6.0 代码现状评审校准，见 §十三） ｜ 最后更新：2026-09-26 ｜ 关联代码：lib/services/automation_core.dart、lib/services/gateway/mcp_tool_registry.dart、lib/services/gateway/gateway_home.dart、lib/utils/tv_keys.dart

一句话：**把"说话"变成 DsPlayer 的第一输入方式**——TV 盒子上打开开关后，对着遥控器说"换个源""看 CCTV5""搜流浪地球""下一集"，app 全部 UiActions 自动化能力即可被自然语言驱动。参考 macbrow（macOS 语音助手）的路由编排逻辑，但执行层、路由层全部端上自持，零外部 API 依赖。

## §一、目标与定位

**目标**：

1. 覆盖"几乎全部 UI 自动化能力"：工具表直接由 UiActions 注册表 + DebugAutomation 语义动作生成，不是手写一份静态清单——控件注册到哪，语音就能控到哪。
2. 自然对话：支持追问（信息不全反问）、确认（高危操作语音确认）、追问上文（"换个源，这个卡"绑定当前播放任务）、复合指令（"搜流浪地球，用第一个源播放"，≤5 步拆分）。
3. 离线优先：规则层 + 本地小模型全链离线可用；云端 LLM 仅作可选增强。弱网/断网电视照常遥控。
4. TV 一等公民：遥控器语音键 / 长按 OK 说话；手机端悬浮麦克风入口。桌面（Windows）按冻结条款**不做**语音。

**非目标**：不做通用语音助手闲聊（L2 可选扩展，不承诺）；不做跨 app 控制；不做桌面端。

**设计总原则**（对应仓库既有纪律）：

- **执行层零新建（2026-09-26 升级为：地基三件已就绪，直接消费）**：①`AutomationCore`（aichat 线已落地，含 `_lastResult` 回执 + actionCatalog + 对账测试）；②`McpToolRegistry` 工具注册表（工具 desc/inputSchema 单源，语音 L1 prompt 直接取材）+ `appDump()` 结构化状态（L1 状态注入直接复用）；③网页遥控器 `GatewayHome.dispatchKey` 已预埋**语音键 84 原生 KeyEvent 直通**（`/remote/key/84`）——语音触发层落在 KeyEvent 层即天然覆盖「实体遥控器 + 网页遥控器」两个来源。
- **分层漏斗**：L0 规则（<10ms）→ L1 本地小模型（0.5–3s）→ L2 云端 LLM（可选）。L0 截流 80% 高频指令，L1 只处理长尾，体验与成本同时可控。
- **select-not-generate**：所有枚举型参数（源/频道/集数/tab）一律"编号选择"，模型返回下标而非文本，杜绝幻觉参数。

## §二、总体架构

```
┌─ 触发（三个来源，同一条 KeyEvent 链）───────────────────────────┐
│ TV：按住遥控器语音键(84/231)   网页遥控器：🎤按钮(/remote/key/84) │
│ 手机：悬浮麦克风球(pointer down/up 同 push-to-talk 时序)          │
└──────────────┬─────────────────────────────────────────────┘
               ▼
  ① VoiceCapture   采集 + STT（一期系统 ASR / 完全体 sherpa-onnx 离线流式）
               ▼  转写文本
  ② VoiceRouter    三层漏斗：
                   L0 规则层（关键词+槽位模板，命中即出）
                   L1 本地小模型（plugin_llm 的 llama-server，JSON 结构化路由；
                     工具表取材 McpToolRegistry，状态注入复用 appDump()）
                   L2 云端 LLM（复用 LlmClient，可选）
               ▼  结构化决策 {tool, args, confidence, missing?, confirm?}
  ③ VoiceSession   会话状态机（置信度分流 / 追问 / 确认 / followup 记忆 / 复合拆分）
               ▼
  ④ VoiceExecutor  执行总线（AutomationCore.handle + UiActions.invoke）
               ▼
  ⑤ VoiceFeedback  TTS 播报 + 聆听浮层 / 结果卡 / 确认对话框
```

**模块与现有基建的映射**：

| 模块 | 新文件（规划 `lib/voice/`） | 复用的现有基建 |
|---|---|---|
| VoiceCapture | `capture/` | Android SpeechRecognizer / sherpa-onnx 插件 so（§六） |
| VoiceRouter | `router/` | plugin_llm 本地模型服务（§七）、`agent/llm_client.dart`（L2） |
| VoiceSession | `voice_session.dart` | —（纯逻辑，重点单测对象） |
| VoiceExecutor | `voice_executor.dart` | **AutomationCore（从 DebugAutomation 抽取的进程内动作层）+ UiActions.invoke** |
| VoiceFeedback | `ui/` | AppColors 令牌、DsFocusable（TV 焦点）、悬浮件纪律、SmartDialog.showToast |
| 工具表 | `voice_tools/` | UiActions 注册表动态读取 + 控制器状态（§三） |

**新增原生依赖**：无必须项。一期系统 ASR 零依赖；完全体 sherpa-onnx 走 so 载体插件（qjs/fjs 同款跨包 dlopen，C API 纯 FFI 无 JNI 注册问题），不装插件自动回落系统 ASR。

## §三、工具表：把 UiActions 变成 LLM 的函数表（本设计核心）

### 3.1 执行层（已落地，直接消费——2026-09-26 校准）

- **语义动作**：原设计的「AutomationCore 抽取重构」已随 AI 远程遥控线落地（`lib/services/automation_core.dart`）：`handle(action, arg) → ActionResult{ok, message}`（message 与真机 toast/logcat 同源）+ `actionCatalog` 动作清单（源码 case 对账测试守护）。语音线 P0 **直接消费，零重构工作量**。
- **控件 id**（页面内自绘控件）：`UiActions.ids` 实时读取（`<域>.<控件>[.<参数>]` 约定），无需任何新注册动作。

### 3.2 工具表：以 McpToolRegistry 为底座（2026-09-26 简化，取消自建 VoiceTool 模型）

工具语义声明**不再自建第三份**，两层分工：

- **McpToolRegistry（既有单源）**：`app_action`（描述内嵌 actionCatalog）/`ui_tap`/`ui_list`/`app_dump` 的 desc + inputSchema **直接作为 L1 prompt 的工具表素材**——与 MCP/aichat 线永远同源，新增工具三线同时生效；
- **语音侧自持的只有 L0 关键词表**（同义说法样例："下一集/上一个/声音大点/切到{channel}/{N}倍速/全屏"）——集中维护于 `lib/voice/rules.dart`（纯函数），配快照单测；risk 分级（safe/confirm）与上下文可用性谓词也归语音侧——执行入口在 VoiceExecutor 统一判（AutomationCore 动作集内无「恢复出厂」类，denied 级天然不存在，与 MCP 线安全评估同结论）。

### 3.3 上下文（直接复用 `McpToolRegistry.appDump()`）

VoiceContext = `appDump()`（aichat 线已落地的结构化状态：路由/tab/界面形态/内核/当前源/lines/episode/dataStatus/`UiActions.ids`）+ FormFactor——**不另建取数层**。过滤示例：

- `player.*` 仅播放页可用；`channel/source` 仅电视页可用；`ep/line/quality` 仅详情/播放可用；
- 控件类工具额外要求 id ∈ `UiActions.ids`（控制栏 3s 自动隐藏导致 id 未挂载时，执行前先走 `controls` 动作唤起——现状已知语义，复用）。

### 3.4 参数策略：select-not-generate

| 参数类型 | 供给 | 模型输出 | 执行侧校验 |
|---|---|---|---|
| 枚举（源/频道/线路/画质/tab） | VoiceContext 动态枚举，prompt 中**编号列表** | `{"pick": <下标>}` | 下标越界 → 追问 |
| 集数 | episodes 数量 | `{"number": 42}` | 超集数范围 → 追问 |
| 自由文本（片名 query） | — | `{"slot": "<原话原样切片>"}` | 非空即用（L1 prompt 明令只准回原话子串） |
| 无参 | — | — | — |

频道/源规模大（数百）恰是编号选择的主场："切到 CCTV5"模型只需回下标，永不拼错频道名。**槽位切片约束**写入 L1 系统提示词（"slot 字段必须是用户原话的连续子串"），并在执行侧做子串校验兜底。

### 3.5 防漂移巡检（挂进既有测试门）

- **既有已覆盖**：`automation_catalog_test`（actionCatalog ↔ 源码 case 对账）——L0 关键词表引用的动作天然受它保护；
- **语音侧新增**：`test/voice_rules_test.dart` 两条断言：①L0 关键词表引用的 action 名 ⊆ AutomationCore case 集（写错动作名红灯）；②20 条高频说法快照全命中（回归基线）。

## §四、三层路由漏斗（VoiceRouter）

### 4.1 L0 规则层（毫秒级、离线、覆盖高频）

- 输入：ASR 转写文本 + VoiceContext。方法：关键词/正则 + 槽位模板（"下一集/上一个/暂停播放/声音大点/切到{channel}/{N}倍速/全屏"）。
- 词表来源即 `lib/voice/rules.dart` 关键词表（§3.2），配 `test/voice_rules_test.dart` 快照（20 条高频说法全命中）。
- 纯函数无副作用，命中即返回决策；未命中流向 L1。

### 4.2 L1 本地小模型（完全体核心）

- **推理服务**：plugin_llm 插件提供的 llama-server（OpenAI 兼容 `/v1/chat/completions`），模型 Qwen3-0.6B GGUF Q4_K_M（约 400MB，中文指令跟随与 JSON 约束输出已够用；备选 Qwen2.5-0.5B-Instruct）。
- **Prompt 结构**（单次请求，无多轮 agent 循环——延迟敏感）：
  1. 系统段：角色定义 + **只准输出一个 JSON 对象** 的硬约束 + slot 切片规则 + 输出 schema：`{"tool":"<id>","args":{...},"confidence":0~1,"missing":["..."],"ask":"<追问文案>"}`
  2. 工具段：**经上下文过滤后的工具表**（取材 McpToolRegistry 声明：name/desc/inputSchema + 编号枚举），播放页场景实测可压至 ~30 条 ≈ 1K token；
  3. 状态段：`appDump()` 摘要（当前页/当前源/当前集/播放态——aichat 线 agent_gateway 状态注入同款模式）；
  4. 会话段：最近 3 轮对话 + 上一个任务记忆（followup）。
- **延迟预算（中端盒子 CPU）**：prefill 1–2K token 约 0.5–1.5s + decode ~30 token 约 0.5–1s，端到端 ≤3s。三项缓解：按页过滤工具表（最大头）、llama-server prompt cache（系统段+工具段前缀复用，连续对话免重算）、max_tokens 钳 64。
- **置信度分流**：confidence ≥ 0.65 直执行；0.45–0.65 且无 missing → 低风险直执行/高风险转确认；< 0.45 或 missing 非空 → 追问（沿用 macbrow 实测阈值经验，上线后按日志调参）。

### 4.3 L2 云端 LLM（可选增强，默认关）

- 复用 `agent/llm_client.dart` 的用户自配 LLM（不碰 AgentRuntime 的 coding 工具链，只消费 chat 能力）。
- 用途：内容问答（"这部讲的什么"——详情页数据塞上下文）、追问文案润色、L1 降级（插件未装/超时 3s → 若已配云端则转发，否则回落规则层 + "没听懂"反馈）。

### 4.4 分流与降级链总表

```
转写 → L0 命中 ────────────────────────────► 执行
      └ 未命中 → L1（plugin_llm 在跑？）
                    ├ 是 → JSON 决策 ─ 置信度够 ──► 执行/追问/确认
                    │                 └ 不足 ────► 追问
                    └ 否/超时 → L2（已配云端？）
                                  ├ 是 → 同上
                                  └ 否 → 规则层兜底词 + toast「没听懂，试试：下一集 / 换个源」
```

## §五、会话状态机（VoiceSession）

```
Idle → Listening（触发）→ Routing（ASR final）→ [追问 Asking ⇄ Listening，≤2 轮]
       → Confirming（risk=confirm，等"确认/取消"）→ Executing → Speaking → Idle
```

- **追问防循环**：同一意图连续追问 ≤2 轮，超限放候选列表 UI（复用换源弹层式候选交互）让用户点选。
- **followup 记忆**：记录最近一次工具调用（tool/args/时间戳/受影响对象），TTL 5 分钟；"换个源，这个卡""继续""再大点声"依赖它解析指代。指代对象 = 当前详情/播放上下文 + 最近任务。
- **复合指令拆分**：L1 prompt 允许输出 `{"steps":[决策,...]}`（≤5）；L0 不拆分（复杂句自然落 L1）。逐步执行，任一步 confidence 不足则中断转追问。
- **打断（barge-in）**：Speaking 期间任何新的触发（按键/麦克风活动）立即 `TTS.stop()` 回 Listening。
- **会话超时**：Listening 无语音 8s、Asking/Confirming 无输入 15s → 自动回 Idle（TV 上不留遮罩挡焦点）。

## §六、语音输入：STT 分期路线

| | 一期（P0） | 完全体（P3） |
|---|---|---|
| 引擎 | 系统 `SpeechRecognizer`（`shouldInsertPunctuation=false`，partial 结果驱动聆听 UI） | sherpa-onnx 离线流式 zipformer 中文 int8（模型 ~70MB） |
| 网络依赖 | 视 ROM 实现，多数上云（开启时提示） | **纯离线** |
| 体积 | 0 | so 插件 ~10–15MB + 模型 70MB 首启下载 |
| 唤醒词 | 无——**显式按键触发定稿**（按住语音键说话，免唤醒常驻监听不做） | 同左（sherpa-onnx 仅用于离线流式 STT，不做 KWS） |

**触发方式与入口分工（2026-09-26 校准）**：

- **TV/盒子** = 按住遥控器语音键（84/231）+ 兜底「长按 OK 说话」；
- **手机网页遥控器**（v0.6.0 已上线）= 「🎤 语音搜索」按钮（`/remote/key/84`）——按钮已存在，语音链路落地后**自动激活**（现在是注入 84 无消费方）；P1 将网页按钮升级为按住说话（pointer down/up 注入 84 down/up，与实体键同链）；
- **手机 app 内** = 悬浮麦克风球（**几何一律 LayoutBuilder cons.biggest，禁止 MediaQuery.sizeOf**——悬浮件口径铁律；builder 层弹层入口函数体加 `_showing` 并发守卫）。与 AI tab（v0.6.0 已上线）的分工：AI tab = 打字遥控常驻入口（NextChat 完整会话/历史），悬浮球 = 任意页面免切换的快捷语音——两者并存不合并；远期可选增强：悬浮球/AI tab 加「语音听写」模式（转写文本经 `agent_send` 通道填入 NextChat 输入框，说长句免打字），一期不做。

**6a. 遥控器语音键键值表（2026-09-25 用户实测定稿起点）**

用户手头遥控器的语音键（麦克风键）实测为 **Android keycode 84 = `KEYCODE_SEARCH`**——TV 盒子/投影生态大量遥控器的语音键映射的正是它（语义即"语音搜索"），同场景另有 `KEYCODE_VOICE_ASSIST(231)`、个别厂商自定义键值。据此设计键值表机制（不是硬编码单个键值）：

- **默认键值表**：`84, 231`（SEARCH + VOICE_ASSIST），`Pref.voiceKeyCodes`（逗号分隔可配置）——杂牌遥控器/学习型遥控器键值千奇百怪，表可配才兜得住长尾；设置页语音卡内提供「当前按下键值」实测入口（按下任意键显示 keycode，一键加入表）。
- **拦截层与守卫（2026-09-26 校准：原生 KeyEvent 层，不走 tv_keys.dart）**：语音键拦截放 **MainActivity 的 onKeyDown/onKeyUp**（原始 keycode 经 MethodChannel 转发 `voiceKeyEvent(code, action, repeat)` 给 Dart），三条理由：①`tv_keys.dart` 是 **LogicalKeyboardKey 集合**（Flutter keymap 映射后），`KEYCODE_VOICE_ASSIST(231)` 等键映射后可能成 unknown 键，原始 keycode 不可靠恢复；②push-to-talk 的 **keydown/repeat/keyup 完整时序**在原生层最全（引擎 KeyEvent 流对非焦点键的 keyup 有丢失风险）；③与网页遥控器 `GatewayHome.dispatchKey` **同层同源**——网页遥控器"🎤 语音搜索"按钮（`rc(84)`，v0.6.0 已上线）注入的 84 走原生 `dispatchKeyEvent`，同一条原生链即天然覆盖「实体遥控器 + 网页遥控器」两个触发来源。**焦点守卫**：主焦点在 EditableText（输入中）时放行不拦——SEARCH 键在部分输入场景有系统语义，不与文字输入打架。
- **按住说话 = 主形态（2026-09-25 用户定稿）**：交互模型收紧为 **push-to-talk**——按住语音键录音（keydown 起录，**过滤 repeat 连发**），聆听浮层显示「正在聆听」；松开（keyup）即停录转识别 → 路由 → 执行 → 回执/TTS。**免唤醒的常驻监听（KWS 唤醒词）不做**——常驻麦克风耗电、隐私敏感、误唤醒，遥控器天然在手，显式按键最稳。点按模式不做（无 keyup 边界的超时猜测体验差，push-to-talk 反而实现更确定）。
- **验证配方**（tv34/真机通用）：`adb shell input keyevent 84` 模拟语音键 → `action dump` 确认 VoiceSession 进入 Listening → 全链自动化可达，不依赖真人对着遥控器说话。tv34 无 GMS 语音服务时系统 ASR 不可用——键值→Listening→浮层→超时回 Idle 的**触发链本身**在 tv34 可完整验收（§十二.3 的口径不变：STT 可用性按设备实测）。
- **与其他键的关系**：84/231 在 Listening 态期间再次按下 = 立即结束录音转识别（点按即说即发）；长按 OK 兜底（`KEYCODE_DPAD_CENTER` 长按 600ms）与语音键互为冗余，OK 长按在焦点为可点击控件时不触发（防误触确认键）。

**隐私边界**：默认关闭；开启时一次性说明「语音引擎与数据去向」（系统 ASR 可能上云 / sherpa-onnx 纯端上）。转写文本与路由日志仅落本地（复用 LogBus/悬浮日志体系），提供清除入口。

**权限**：`RECORD_AUDIO` 运行时授权，拒绝时开关旁给出引导态（不阻塞 app 其他功能）。

## §七、本地模型插件（plugin_llm）

- **形态**：二进制插件 exec 通道（`tools/pack_binary_zip.py` 同款流程），zip 内含 `llama-server` arm64 二进制（~5MB）+ `plugin.json`。**模型文件不进包**：首启在服务卡内引导下载 Qwen3-0.6B GGUF（源：ModelScope 优先 + hf-mirror 兜底 + 用户自填 URL），sha256 校验后落 `files/plugins/llm/models/`。编译走 GitHub Actions（llama.cpp 社区 Android workflow 改建，遵守"编译 so 优先 CI"铁律）。
- **端口**：ServiceManager 分配，走 9978 顺延体系，与既有服务共存。
- **无桌面图标**、`useLegacyPackaging`、R8/convention 等一律照二进制/服务插件既定约定。
- **设备门槛**（设置页明示）：建议 RAM ≥ 4GB 开启本地模型；2GB 设备仅规则层 + 云端可选。进程独立（exec 通道），OOM 不连坐本体。
- **Windows 桌面**：不构建不注册（桌面冻结条款）。

## §八、执行层对接（VoiceExecutor）

1. **语义动作**：`AutomationCore.handle(action, arg)`（§3.1 重构后），语音、adb broadcast、未来的快捷方式三端共用一个实现——动作行为天然一致（如 `ep` 按播放序列、`channel` 按名包含/序号）。
2. **控件动作**：`UiActions.invoke(id)` 直调；目标 id 不在当前 `ids` 且属于控制栏域 → 先 `controls` 唤起再重试（一次性封装在 Executor，业务无感）。
3. **执行前守卫**：resolving/dataStatus=loading 态的播放类指令 → 等待或提示（沿用" resolving 源验不了面板"经验）；risk=confirm → 转 Confirming 态。
4. **危险操作策略**：`denied`（恢复出厂、清空历史等）**不进工具表**，语音永远触达不了；`confirm`（退出 app、删除收藏、清缓存）→ 确认对话框，接受语音"确认/取消"与遥控器 OK/返回。
5. **执行结果回执**：每个 ActionResult 附一句播报文案（"已切到第 3 集""已为您换到量子资源"），供 TTS 与结果卡消费。

## §九、UI 与交互设计

- **设置入口（2026-09-26 校准：进「AI 助手」tab，不新建卡片）**：设置页现为 tab 化（about/agent/appearance/data/player/site_manage），语音遥控按能力归属进 **agent_tab（AI 助手）新增「语音遥控」分组**（`_group` 同款样式，置于现有「AI 助手」「LLM 接入」分组之后）——键：`voiceAssistantEnabled`（**主开关即"智能语音识别开关"**）、`voiceKeyCodes`（键值表，默认 "84,231"）、`voiceTtsEnabled`；`voiceAsrEngine`/`voiceLocalModel` 随 P2/P3 分期再加（一期无引擎可切，不摆空开关）。
- **聆听浮层**：TV 横屏（原型 19 同语言：底部居中胶囊 + 波形 + 实时转写）与手机竖屏（底部半屏）两形态；不抢焦点（TV 焦点体系红线：浮层出现不改遍历根，返回键关闭浮层而非退出页面）。
- **结果反馈**：执行中 toast 级轻反馈；追问/确认走对话框（语音可答，也可遥控器点）；失败给"试试这样说"示例（教育用户收敛说法，反哺命中率）。
- **TTS**：系统 `TextToSpeech`（中文），播报范围 = 执行回执 + 追问 + 确认请求；列表类结果不逐条播报（弹候选卡）。

## §十、分期实施计划

| 期 | 内容 | 出口判据（DoD） |
|---|---|---|
| **P0 可用** | 原生 KeyEvent 拦截通道（MainActivity voiceKeyEvent + 键值表 84/231，§6a）+ 系统 ASR + push-to-talk 会话 + L0 规则层（`lib/voice/rules.dart` 首批高频 ~15 类）+ 聆听浮层 + 执行回执 toast/TTS + 设置 agent_tab「语音遥控」分组。**地基（AutomationCore/McpToolRegistry）已就绪直接消费，无重构项** | 真机：手机 + TV 各 10 条高频指令语音可用（TV 按住语音键说话→松开即执行）；网页遥控器 🎤 按钮同链可用；端到端 ≤1s；`flutter analyze/test` 绿 |
| **P1 完整工具面** | L0 关键词表扩至全量高频说法；上下文过滤（appDump 驱动）；VoiceSession 状态机（追问/确认/followup/复合拆分）；`voice_rules_test` 防漂移单测；TTS 播报补全；网页遥控器 🎤 升级按住说话 | 单测全绿；真机：追问、确认、跨页 followup 场景各 3 例通过；网页遥控器按住说话同链 |
| **P2 本地大脑** | plugin_llm 插件（llama-server + 模型下载管理）；L1 路由 + 编号选择 + slot 切片；降级链 | TV 盒子（4GB 档）：长尾指令 30 例 L1 决策正确率 ≥85%，端到端 ≤3s；断网全链可用 |
| **P3 完全体** | sherpa-onnx 离线流式 STT 插件；语音键表实测入口；L2 云端问答；延迟打点与调参 | 离线盒子全链 ≤3s；键值表可配（实测入口加键零改码）；误触发/误执行为零事故；「语音遥控覆盖率巡检」纳入发版回归 |

每期独立可发版，P0 完成即"能用的语音遥控器"，与"完全体"的差距只在长尾理解力与全离线。

## §十一、测试与验收

- **单测**（离线、无设备）：`voice_rules_test`（L0 快照）、`voice_tool_registry_test`（3.5 巡检）、`voice_session_test`（状态机：追问循环上限/确认/超时/barge-in/复合拆分）、`voice_router_decision_test`（L1 JSON 解析容错：坏 JSON/越界下标/非法 tool 名一律安全回落）。
- **真机验收清单**：设备优先级按铁律（数据线真机 > 无线 > 雷电；TV 布局用 AVD tv34，isTv 行为须盒子真机）。用例域：点播（搜/播/换源/换线/换集/倍速/弹幕/收藏）、电视（切台/切源/收藏）、音乐（播/切/队列）、系统级（tab 导航/主题/返回）、异常（断网/插件未装/权限拒绝/3s 控制栏隐藏后指令）。**语音键专项**（§6a）：`input keyevent 84`/`231` 模拟按下 → Listening 浮层出现；**push-to-talk 时序**：keydown（非 repeat）起录 / 长按期间 repeat 事件被过滤不重复起录 / keyup 停录转识别（`input keyevent --longpress` 可验 repeat 过滤）；按住期间按返回 = 取消录音；输入框聚焦时按键不拦截；长按 OK 兜底与可点击控件焦点不误触。
- **延迟打点**：ASR final → 决策出 → 执行完成三段计时进日志（复用 t4 层 `_timed` 打点风格），真机数据回填本节。

## §十二、风险与红线

1. **工具表漂移**是第一风险——防漂移单测（§3.5）进常规 `flutter test`，新增 automation 动作/控件不注册即红。
2. **0.6B prefill 性能**在低端盒子不可控：靠上下文过滤 + prompt cache 缓解；实测 prefill > 3s 的设备档位在设置页建议关本地模型（门槛明示，不做自动降级魔法）。
3. **系统 ASR 的 ROM 差异**（TV 盒子普遍缺失 Google 语音服务）：P0 需在无 GMS 盒子上实测；不可用则该设备提示走 P3 离线引擎，P0 的 TV 出口判据以"长按 OK 可触发、可用设备全链通"为准。
4. **悬浮件/弹层三大已踩坑**照抄铁律：悬浮麦克风几何用 LayoutBuilder cons.biggest；builder 层触发的对话框函数体 `_showing` 守卫；sheet 内祖先查找用 builder 自己的 context。
5. **桌面冻结**：语音模块所有入口 `FormFactor.desktop` 不注册；无 `if (isDesktop)` 兼容层。
6. **隐私红线**：不新增任何必配云端依赖；L0/L1 数据不出端；日志可清。

## §十三、评审校准记录（2026-09-26，v0.6.0 现状）

设计定稿（adfc335）后本体连发多版至 v0.6.0，本节记录按代码现状的逐项校准（与设计的差异以本节为准）：

| # | 漂移事实（代码核实） | 校准动作 |
|---|---|---|
| 1 | **AutomationCore 已落地**（aichat 线实施，`automation_core.dart` + actionCatalog + 对账测试） | §3.1 从「重构点」改「直接消费，零重构」；P0 移出重构项，工作量下降 |
| 2 | **McpToolRegistry 单源工具表新增**（desc/inputSchema 单源 + `appDump()` 结构化状态 + `agentTools`） | §3.2 取消自建 VoiceTool 声明模型——L1 工具表/状态注入直接取材 registry（三线同源）；语音侧只自持 L0 关键词表（`lib/voice/rules.dart`）；§3.3 上下文=appDump() 不另建取数层 |
| 3 | **网页遥控器上线且预埋语音键通路**（`GatewayHome.dispatchKey` 注释明写"语音键 84 全语义直通"；首页已有「🎤 语音搜索」按钮 `rc(84)`，受 mcpControlEnabled 门控） | §6a 拦截层矫正到**原生 KeyEvent 层**（MainActivity onKeyDown/onKeyUp 转发原始 keycode）——与 dispatchKey 同层同源，网页遥控器语音按钮与实体遥控器天然同链；触发来源扩为三个（§六）；P0 DoD 增网页遥控器同链验收 |
| 4 | **tv_keys.dart 实态**是 LogicalKeyboardKey 集合（Flutter keymap 映射后），231 等键映射可能成 unknown，且 keyup 时序对非焦点键有丢失风险 | 拦截不走 tv_keys（理由三条入 §6a）；tv_keys 继续服务焦点导航键，职责不混 |
| 5 | **AI 助手底栏 tab 化落地**（nav.agent + AgentPane 懒建单实例） | §六入口分工：AI tab=打字遥控常驻入口，悬浮球=任意页面快捷语音，并存不合并；「语音听写注入 NextChat」（agent_send 通道）列远期可选 |
| 6 | **设置页 tab 化**（6 tab；agent_tab 已有「AI 助手」「LLM 接入」分组先例） | §九设置落点：agent_tab 新增「语音遥控」分组（不新建卡片/页）；一期不摆 `voiceAsrEngine`/`voiceLocalModel` 空开关（随 P2/P3 落） |
| 7 | 触摸手势三内核统一（gesture/ 共享层）、mgtv UA 修复等 | 与语音线无交集，不动 |

**校准后 P0 工作量评估**：地基三件（执行层/工具表/按键通路）全部就绪，P0 净新增 = 原生键值转发通道 + 系统 ASR 会话 + L0 规则层 + 聆听浮层 + 设置分组——比原估明显降低，且网页遥控器语音按钮随 P0 自动激活。

——完——
