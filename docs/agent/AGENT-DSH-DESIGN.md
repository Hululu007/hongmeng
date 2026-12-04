# AI 助手换 DSH 式设计（原生助手面 + 三档路线）

> 状态：**第一档已按用户 2026-12-04 令撤下**——AI 页签恢复 DSH 换入前原版（NextChat WebView 托管面＋原设置三件），原生聊天面/会话数据层/提示词预设/技能五卷/AI 页签内引导卡已删，自动化 agent_send/agent_eval 回 WebView 原路；运行时四钩子因站点一键修复（SiteRepairTask）共用未回退、留置（网关路径不传钩子＝原版行为）；第三档壳侧（DshModuleManager 等）留置休眠、模块包从未上架 ｜ 最后更新：2026-12-04 ｜ 关联版本：待发版
> 需求来源：用户 2026-12-02 18:04 令「你要给我改成他那套一模一样」（DSH Go／DeepSeek Harness）。
> 硬约束：DSH Go 本体 AGPL-3.0，本仓禁新增 GPL 移植代码——全程**照样子与协议自研**：
> 只读其公开源码作界面/功能/协议参考；远程协议用 MIT 的 ds-harness-remote 规格。
> 全量拆解与分档计划见工作区报告 `~/workspace/hongmeng/REPORT_AGENT_DSH.md`。

---

## 一、三档路线总览

| 档 | 形态 | 引擎 | 状态 |
|---|---|---|---|
| 一 | 原生 DSH 式聊天面 + DeepSeek 端点预设 | 壳内既有 AgentRuntime（自研 ReAct） | **本批落码** |
| 二 | 同一原生面换后端：DSH 远程客户端 | 用户电脑/服务器上的真 DSH 宿主（ds-harness-remote，MIT） | 计划（需加密依赖评审） |
| 三 | 本机引擎做成 **FXPK 模块插件**（moduleId=`dsh`，与演员库/海阔同格） | 插件内 Linux 运行时 + Node + DSH，出厂预装 dsh-purge | 壳侧已落码（2026-12-03 三档批：白名单/装载器验明/DshModuleManager/运行时下载仓/模块主页/插件中心卡/助手引导卡/契约测试）；引擎启停经 DshEnginePort 出壳，原生 PRoot 桥与运行时实包待后续批 |

三档共用同一原生面与会话模型：会话归属后端，第二/三档接入时给
`AgentChatSession` 只增 `backend` 字段（fromJson 缺省兼容）。

## 二、第一档落地结构

- **运行时钩子**（`services/agent/agent_runtime.dart`，网关路径不传 = 行为不变）：
  `approvalGate`（工具逐次审批）、`steeringProvider`（工具轮间隙抽插话）、
  `onToolEvent`（工具生命周期 → 工具卡）、`onNote` + `wireNotes`（注记旁路，
  原生面关线路注记）、`extraSystemPrompt`（预设拼接）。
- **数据层**：`agent_chat_models.dart`（会话/消息/工具记录 + 回放拼装纯函数；
  工具结果不全的半截回合降级纯文本回放）、`agent_chat_store.dart`
  （Hive box `agentChats`，上限 100 段）、`agent_prompt_presets.dart`
  （按模型命中的附加系统提示词，设置页维护，仓内不内置第三方提示词文本）。
- **控制器**：`pages/agent/agent_chat_controller.dart`（草稿会话发首条才落盘；
  生成中发送 = 插话，待发条可改排队/中断并发送/撤回；审批 completer，
  停止时先拒待审批防挂死；「本对话都允许」落会话标记，重启仍生效——
  与 DSH 的重启失效口径有差异，取更稳的落盘口径，报告已注明）。
- **界面**：`agent_chat_page.dart` + `agent_chat_widgets.dart`（顶栏会话钮/
  模型胶囊/新对话、思考折叠、工具卡、审批卡、自动允许状态条、待发条、
  未配置时 DeepSeek 引导卡）；`agent_pane.dart` 懒建/单实例/常驻三规则不变，
  `activeWebView` 留兼容空字段。
- **设置**：AI 助手分组加 DeepSeek 一键预设、新对话默认自动允许开关、
  提示词预设入口（`agent_prompt_presets_page.dart`）。
- **自动化**：`agent_send` 改投 `AgentChatController.deliverExternalText`；
  `agent_eval` 对原生面如实回不支持（无 WebView）；页面 bindScope = `agent`。

## 三、已知取舍（第一档）

- 正文渲染为纯文本 SelectableText：仓规禁擅自加依赖，Markdown 渲染待
  pubspec 评审后补（代码块/表格在纯文本下可读不错位）。
- 附件（图片/文件）、语音输入、朗读、`/model` 等斜杠命令、会话文件夹/
  置顶/归档、@引用：DSH 有而第一档未做，逐项登记在报告对照表，排后续批。
- 旧 NextChat 面退役但网关 `/agent-llm` 与 plugin_agent 托管链**保留**
  （外部浏览器打开与 MCP 客户端仍可用），是否下线另行立项。

## 四、第二/三档接口预留

- 第二档：`AgentChatController` 的后端调用收敛在 `_runTurn` 一处，换成
  ds-harness-remote 客户端（DshClient 等价 API）即完成面对接；加密依赖
  （X25519/ChaChaPoly/SHA-256）进 pubspec 须单独评审。
- 第三档：moduleId = `dsh`，白名单已扩为 `{'actress','hiker','aisub','dsh'}`
  并落码（2026-12-03 三档批）：装载器 `_validateDshModule` 落盘前
  验明（含破甲配对自洽硬验）、`DshModuleManager` 同账法折算运行态
  并收口引擎环境状态机，运行时首启下载走 `DshRuntimeStore`（Range
  续传 + sha256 双核）；载荷取「瘦包 + 首启下载运行时」口径。
  purge 预装与版本配对见报告「purge 内置方案」一节——**配对已按
  ZXEB 本源复核改钉：purge 1.1.79（MIT）↔ DSH 0.2.2-rc.5**（旧钉
  1.2.15/Apache-2.0 是同源维护线口径，与本源不是一条线，见
  REPORT_DSH_TIER3.md 复核节）。引擎进程启停经 `DshEnginePort`
  端口出壳，未绑定时如实失败、不假装运行中。
