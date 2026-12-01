# DsPlayer 开发路线图（任务总索引）

> 状态：持续维护 ｜ 最后更新：2026-10-20
> 本文档是接下来所有开发事项的**总调度**。设计文档**已全部出齐**——
> 每项任务都指向一份可直接执行的文档，按目标模式开发时：
> **先读该文档全文 → 按文档「实施清单/验收」逐项做 → 完成后在本文档打勾**。

---

## 文档总索引（按目录分组）

> 收纳标准：`t4/` T4 协议 / 源管理 / 播放链路协议 · `player/` 播放器内核 / 控制栏 / 渲染 / 伴生能力 · `plugin/` 插件体系全家族 · `agent/` 内置 Coding Agent · `archive/` 被取代的背景资料 · `music/` 音乐播放器 · `reader/` 小说漫画阅读与书架 · `ui/` 页面交互视觉 + App 级体验 · `infra/` 横切基建与专项审计 · `reference/` 外部资料快照。

### 顶层 · 活文档 / 总纲

| 文档 | 说明 | 状态 |
|---|---|---|
| [DESIGN.md](DESIGN.md) | 项目定位 / T4 协议规格 / 架构分层（其余文档的协议基线） | 总纲 · 已交付 |
| [ROADMAP.md](ROADMAP.md) | 本页：任务总调度（阶段划分 / 任务→文档索引 / 完成标记） | 活 · 持续 |
| [SOURCE-COMPAT.md](SOURCE-COMPAT.md) | 源兼容矩阵（已知差异 17+ 条），新坑先补表再修 | 活 · 持续维护 |
| [RELEASE.md](RELEASE.md) | 出包步骤 / 版本规则 / 回归门禁 / crash.log | 活 · 持续 |

### t4/ · T4 协议、源管理、源侧数据语义与播放链路协议

| 文档 | 说明 | 状态 |
|---|---|---|
| [t4/ACTION-DESIGN.md](t4/ACTION-DESIGN.md) | T4 Action 动态页面设计（设置中心 / 插件 UI 基座） | 已交付 |
| [t4/ACTION-INTEGRATION-GUIDE.md](t4/ACTION-INTEGRATION-GUIDE.md) | T4 Action 对接完整指南（壳子无关） | 已交付 |
| [t4/FOLDER-DESIGN.md](t4/FOLDER-DESIGN.md) | vod_tag=folder 目录型条目适配（文件管理器式源） | 已实施（真机验收待做） |
| [t4/MERGE-LIST-DESIGN.md](t4/MERGE-LIST-DESIGN.md) | 合并分类（mergeList=1）：整分类并表单线路选集 | 已实施（真机验收待做） |
| [t4/PARSE-MANAGE-DESIGN.md](t4/PARSE-MANAGE-DESIGN.md) | 解析管理设计稿 | 已交付 |
| [t4/PUSH-PROTOCOL.md](t4/PUSH-PROTOCOL.md) | push:// 与 co@ 聚合标识（push_agent 中转，单测覆盖） | 已实施 ✅ |
| [t4/PROXY-PLAY.md](t4/PROXY-PLAY.md) | 代理播放模板（unified-proxy，设置可开 + 模板可改） | 已实施 ✅ |
| [t4/SNIFFER-DESIGN.md](t4/SNIFFER-DESIGN.md) | Android 无感嗅探 / 自定义规则页 / 超时重试 / Windows headless | 主体 ✅（资源级嗅探待做） |
| [t4/SOURCE-PROFILE.md](t4/SOURCE-PROFILE.md) | 多配置接口管理（单选启用 / 拖拽排序 / 整体切换）+ 接口/电视地址编辑 | 已实施 ✅ |

### player/ · 播放器内核 / 控制栏 / 渲染 / 播放期行为与伴生能力

| 文档 | 说明 | 状态 |
|---|---|---|
| [player/BUILD-MPV-LITE.md](player/BUILD-MPV-LITE.md) | 自编译精简 MPV 构建指南（体积裁剪；**2026-09-21 用户评估当前体积可接受，搁置**） | 搁置 |
| [player/CONTROL-BAR-UNIFY-DESIGN.md](player/CONTROL-BAR-UNIFY-DESIGN.md) | 控制栏统一与内核无缝切换设计 | 已交付 |
| [player/CONTROLBAR-VISUAL-REWORK.md](player/CONTROLBAR-VISUAL-REWORK.md) | 控制栏视觉规格返工任务书（P5） | 已交付 |
| [player/DANMAKU-DEFLATE-FIX.md](player/DANMAKU-DEFLATE-FIX.md) | 弹幕 deflate 压缩修复任务书 | 已交付 |
| [player/DANMAKU-DESIGN.md](player/DANMAKU-DESIGN.md) | 弹幕：解析 → 渲染 → 设置/快捷开关 全链路上线 | 已实施 ✅ |
| [player/DANMAKU-API-INTEGRATION.md](player/DANMAKU-API-INTEGRATION.md) | 弹幕服务接入参考（外部实现）+ 差距核对 | 背景资料 |
| [player/DOLBY-VISION-HDR-DESIGN.md](player/DOLBY-VISION-HDR-DESIGN.md) | 杜比视界 / HDR 播放支持（探测驱动按需启用，D1-D4 三批次：MPV gpu-next / DV 源探测 / 自动软解策略 / decoderFallback 恒开） | 设计稿 |
| [player/EXO-DECODER-MODE-DESIGN.md](player/EXO-DECODER-MODE-DESIGN.md) | Exo 解码方式切换（硬解 / 软解透明化） | 已交付 |
| [player/HARMONY-DIAG-DESIGN.md](player/HARMONY-DIAG-DESIGN.md) | 鸿蒙 4.2 播放兼容性诊断与日志增强 | 已交付 |
| [player/HARMONY-EXO-COMPAT-DESIGN.md](player/HARMONY-EXO-COMPAT-DESIGN.md) | 鸿蒙 / 华为设备 Exo 解码兼容性处理 | 已交付 |
| [player/HARMONY-DECODER-OPTIONS-DESIGN.md](player/HARMONY-DECODER-OPTIONS-DESIGN.md) | 鸿蒙 4.2 解码器备选方案（media3 升级 / 预编译软解扩展） | 已交付 |
| [player/LIVE-DESIGN.md](player/LIVE-DESIGN.md) | 电视：lives 解析（同名合并多线路）/ 三列布局 / 双内核 / 收藏 | 已实施 ✅ |
| [player/MPV-RENDER-DESIGN.md](player/MPV-RENDER-DESIGN.md) | MPV 插件三联修复（渲染分支化 / 控制栏 loading 兜底 / 开关生效时机） | 已实施（真机验收待做） |
| [player/PLAYER-DISPLAY-DESIGN.md](player/PLAYER-DISPLAY-DESIGN.md) | 播放器分辨率直显 + 竖屏短剧全屏适配 | 已实施 |
| [player/PLAYER-ENHANCE.md](player/PLAYER-ENHANCE.md) | 跳过片头片尾 / 倍速记忆 / 循环模式 / Android PiP | 已实施 ✅ |
| [player/PLAYER-FIX-BATCH4-DESIGN.md](player/PLAYER-FIX-BATCH4-DESIGN.md) | 播放器问题批次④设计文档 | 已交付 |
| [player/control-bar-mockup.html](player/control-bar-mockup.html) | 控制栏原型（html） | 原型 |

### plugin/ · 插件体系全家族（机制 / 中心 / 分发 / 各引擎插件）

| 文档 | 说明 | 状态 |
|---|---|---|
| [plugin/PLUGIN-DESIGN.md](plugin/PLUGIN-DESIGN.md) | 内核插件机制（检测 / 跨包 dlopen / 回退；§八 import 型统一生命周期标准） | 主体 ✅ |
| [plugin/PLUGIN-CENTER-DESIGN.md](plugin/PLUGIN-CENTER-DESIGN.md) | 插件中心：zip/apk 导入 files 免安装 + 一键转换 | 已实施 ✅ |
| [plugin/PLUGIN-DISTRIBUTION.md](plugin/PLUGIN-DISTRIBUTION.md) | 插件分发与版本管理（分发渠道矩阵待做） | 主体 ✅ |
| [plugin/PLUGIN-BUNDLE-DESIGN.md](plugin/PLUGIN-BUNDLE-DESIGN.md) | 插件整合包（安装器壳）设计 | 已实施（2026-09-12） |
| [plugin/BINARY-PLUGIN-DESIGN.md](plugin/BINARY-PLUGIN-DESIGN.md) | 二进制插件机制设计（通道②落地） | 已交付 |
| [plugin/BATCH-20260917-DESIGN.md](plugin/BATCH-20260917-DESIGN.md) | 2026-09-17 需求批次（11 项：IDM+/首页错位/搜索布局/py 回归/服务预置/路径统一） | 已实施（2026-09-17） |
| ~~plugin/BINARY-PLUGIN-IMPL-PROMPT.md~~ | 二进制插件机制实施提示词（已删除） | 施工单 |
| [plugin/binary-plugin-prototype.html](plugin/binary-plugin-prototype.html) | 二进制插件原型（html） | 原型 |
| [plugin/QJS-PLUGIN-DESIGN.md](plugin/QJS-PLUGIN-DESIGN.md) | QJS 插件（mpv 式 so 载体 + 宿主 FFI 执行） | 全部 ✅（v0.3.2 已发布） |
| [plugin/PY-PLUGIN-DESIGN.md](plugin/PY-PLUGIN-DESIGN.md) | Py 爬虫源插件设计（Chaquopy） | 已实施（2026-09-09） |
| [plugin/DRPY3-PLUGIN-DESIGN.md](plugin/DRPY3-PLUGIN-DESIGN.md) | drpy3 规则集成设计（fjs 引擎） | 已实施（2026-09-13） |
| [plugin/DR2-OPT-DESIGN.md](plugin/DR2-OPT-DESIGN.md) | DR2（drpy2/QJS）适配优化方案 | 已实施（2026-09-14） |
| [plugin/DR2-DR3-ARCHITECTURE-FAQ.md](plugin/DR2-DR3-ARCHITECTURE-FAQ.md) | DR2/DR3 架构与链路 FAQ | 已交付 |

### agent/ · App 内置 Coding Agent

| 文档 | 说明 | 状态 |
|---|---|---|
| [agent/AGENT-DESIGN.md](agent/AGENT-DESIGN.md) | App 内置 Coding Agent（NextChat H5 离线包 + Dart AgentRuntime + 本地脚本工具闭环） | 代码层 + 真机验收 ✅（2026-09-11；py eval 扩展延后） |

### archive/ · 被明确取代 / 降级为背景资料

| 文档 | 说明 | 状态 |
|---|---|---|
| [archive/AGENT_INTEGRATION.md](archive/AGENT_INTEGRATION.md) | 早期「极简自主 Coding Agent」实施文档（重构为 AGENT-DESIGN，本件留作背景） | 归档 · 已取代 |

### music/ · 音乐播放器及其形态演进

| 文档 | 说明 | 状态 |
|---|---|---|
| [music/MUSIC-PLAYER-DESIGN.md](music/MUSIC-PLAYER-DESIGN.md) | 音乐播放器（悬浮球 / 通知栏 / 锁屏 / 我的音乐） | 已实施（2026-09-12 真机 K60 Ultra 验收） |
| [music/MUSIC-PLAYER-PROTOTYPE.html](music/MUSIC-PLAYER-PROTOTYPE.html) | 音乐播放器六屏原型（html） | 原型 |
| [music/MUSIC-BALL-FUSION-DESIGN.md](music/MUSIC-BALL-FUSION-DESIGN.md) | 音乐挂件融合（悬浮球 × 迷你条 × 灵动岛） | 已实施 + 真机验收（2026-09-12） |
| [music/MUSIC-BALL-FUSION-PROTOTYPE.html](music/MUSIC-BALL-FUSION-PROTOTYPE.html) | 挂件融合原型（html） | 原型 |

### reader/ · 小说 / 漫画阅读与书架

| 文档 | 说明 | 状态 |
|---|---|---|
| [reader/READER-DESIGN.md](reader/READER-DESIGN.md) | novel:// 与 pics:// 阅读协议：小说 / 漫画阅读器 + 独立书架 Tab + 离线下载 | 已实施（标杆源真机验收 2026-09-07） |
| [reader/BOOKSHELF-DESIGN.md](reader/BOOKSHELF-DESIGN.md) | 书架迭代三：本地 TXT 导入 / 导出 TXT / 统一书柜 / 搜索筛选统计 | 已实施（模拟器验收过，真机验收待做） |

### ui/ · 页面 / 交互 / 视觉设计 + App 级体验功能

| 文档 | 说明 | 状态 |
|---|---|---|
| [ui/UI-MATURITY-REFACTOR-PLAN.md](ui/UI-MATURITY-REFACTOR-PLAN.md) | UI 机制成熟度重构（对标 Immich 90 分，Pro 2.x）：T1 SettingTile 行级 DSL + T2 字号/间距 token + T3 三态收口 + T4 site_manage 拆分；pages 预期 77k→6.2~6.5 万；与 DEGPL-B3 并行两线 | 待实施 |
| [ui/UI-DESIGN.md](ui/UI-DESIGN.md) | 成品（peekpro）逐屏拆解 / 交互需求来源 | 已交付 |
| [ui/UI-REDESIGN.md](ui/UI-REDESIGN.md) | 「放映手册」设计语言总纲 | 阶段 1 ✅ |
| [ui/UI-REDESIGN-PHASE2.md](ui/UI-REDESIGN-PHASE2.md) | 阶段 2–5 组件 / 页面级实施规格 | 大部分 ✅ |
| [ui/UI-REDESIGN-PHASE3.md](ui/UI-REDESIGN-PHASE3.md) | 日场/夜场令牌双轨 + 背景系统 2.0 + 外观四分组 + 纯黑主题入口 | 已实施（待手动验收） |
| [ui/UI-COMPACT-REDESIGN.md](ui/UI-COMPACT-REDESIGN.md) | UI 紧凑化整改计划（Phase 4 · Density） | 已交付 |
| [ui/VOD-REFRESH-DESIGN.md](ui/VOD-REFRESH-DESIGN.md) | 点播页分类切换局部刷新（loading 收窄到网格 sliver） | 已实施 |
| [ui/VOD-PAGING-DESIGN.md](ui/VOD-PAGING-DESIGN.md) | 翻页健壮性（重复页判到底 / 失败可重试 / footer 三态）+ 分类选择面板 | 已实施 |
| [ui/VOD-PERF-OPT-DESIGN.md](ui/VOD-PERF-OPT-DESIGN.md) | VOD 列表图片管线性能优化 | 已实施 |
| [ui/VOD-PUSH-ENTRY-DESIGN.md](ui/VOD-PUSH-ENTRY-DESIGN.md) | 点播页主动推送入口 | 已交付 |
| [ui/HISTORY-FAV-LAYOUT-DESIGN.md](ui/HISTORY-FAV-LAYOUT-DESIGN.md) | 历史 / 收藏页布局切换 | 已交付 |
| [ui/INPUT-CLEARABLE-DESIGN.md](ui/INPUT-CLEARABLE-DESIGN.md) | 输入框统一 Clearable（清除按钮） | 已交付 |
| [ui/PROFILE-DESIGN.md](ui/PROFILE-DESIGN.md) | 「我的」页面重设计 | 已交付 |
| ~~ui/PROFILE-IMPL-PROMPT.md~~ | 「我的」页面重设计实施提示词（已删除） | 施工单 |
| [ui/PROFILE-PROTOTYPE.html](ui/PROFILE-PROTOTYPE.html) | 「我的」页原型（html） | 原型 |
| [ui/IMPORT-BACK-NAV-DESIGN.md](ui/IMPORT-BACK-NAV-DESIGN.md) | 外部导入的返回导航与任务栈隔离 | 已实施 |
| [ui/IMPORT-AUTO-ROUTE-DESIGN.md](ui/IMPORT-AUTO-ROUTE-DESIGN.md) | 外部导入自动路由（dr3 等；spider/drpy3→dr3 更名） | 已实施（2026-09-14） |
| [ui/import-route-prototype.html](ui/import-route-prototype.html) | 导入路由原型（html） | 原型 |
| [archive/CHILD-LOCK-DESIGN.md](archive/CHILD-LOCK-DESIGN.md) | 童锁（启动验证）：七段 LED 拼数字 + 设置页安全卡片（鸿蒙批已删除，归档备查） | 背景资料 |
| [archive/child-lock-prototype.html](archive/child-lock-prototype.html) | 童锁原型（html，随机制归档） | 背景资料 |
| [archive/child-lock-prototype-flutter.html](archive/child-lock-prototype-flutter.html) | 童锁 Flutter 原型（html，随机制归档） | 背景资料 |

### infra/ · 横切基建与专项审计（网关 / 日志诊断 / 体积性能复用审计）

| 文档 | 说明 | 状态 |
|---|---|---|
| [infra/LOCAL-PROXY-MCP-DESIGN.md](infra/LOCAL-PROXY-MCP-DESIGN.md) | 本地网关 9978（代理 + mediaProxy）+ MCP 源调试服务 | G1-G6 ✅（真机验收） |
| [infra/PY-QJS-DR3-PROXY-INJECTION-AUDIT.md](infra/PY-QJS-DR3-PROXY-INJECTION-AUDIT.md) | PY / QJS / DR3 三引擎本地代理 getProxyUrl 注入适配审计 | 已交付（2026-09） |
| [infra/LOGGER-DESIGN.md](infra/LOGGER-DESIGN.md) | 日志审计机制与悬浮日志窗（LogBus 汇聚层 + 审计轨 + 悬浮窗） | 代码层 ✅（真机验收待做 2026-09-10） |
| ~~infra/LOGGER-IMPL-PROMPT.md~~ | 悬浮日志机制实施交接提示词（已删除） | 施工单 |
| [infra/logger-mockup.html](infra/logger-mockup.html) | 悬浮日志窗原型（html） | 原型 |
| [infra/logger-mockup-flutter.html](infra/logger-mockup-flutter.html) | 悬浮日志窗 Flutter 原型（html） | 原型 |
| [infra/APK-SIZE-20MB.md](infra/APK-SIZE-20MB.md) | APK 极致精简调研（20MB 档；arm64 已压至 11.4MB） | 主体 ✅（§4 微优化未做完） |
| ~~infra/IMAGE-PY-PERF-AUDIT-DESIGN.md~~ | 图片管线与 py 插件性能审计 & 改进方案（已删除） | 背景资料 |
| ~~infra/IMAGE-PY-PERF-AUDIT-REVIEW.md~~ | 性能设计文档落地评审（已删除） | 背景资料 |
| ~~infra/IMAGE-PY-PERF-DEV-PLAN.md~~ | 图片管线与 py 插件性能改造开发执行文档（已删除） | 背景资料 |
| [infra/REUSE-AUDIT.md](infra/REUSE-AUDIT.md) | 代码复用性审计报告 | 已交付 |
| ~~infra/REUSE-REFACTOR-PROMPT.md~~ | REUSE 重构实施提示词（已删除） | 背景资料 |

### reference/ · 外部资料快照（原文不改动）

| 文档 | 说明 | 状态 |
|---|---|---|
| [reference/_apidoc.txt](reference/_apidoc.txt) | 外部 API 文档快照（txt） | 外部 |
| [reference/quickjs-android-api-docs.html](reference/quickjs-android-api-docs.html) | QuickJS Android 2026 JS API 完整文档（§23 全局速查表；QJS 引擎能力文档） | 外部 |
| [reference/deepseek_markdown_20260912_65f101.md](reference/deepseek_markdown_20260912_65f101.md) | 外部资料：Flutter 小说阅读器沉浸式全屏阅读方案 | 外部 |

> 另见仓库级工具说明 [tools/README.md](../tools/README.md)（dev.ps1 开发 CLI：analyze/test/出包/DebugAutomation 封装 + stats.ps1 代码量统计）。

## 当前状态快照（2026-09-04）

| 项 | 状态 |
|---|---|
| P0 骨架 + P1 核心链路（浏览/搜索/详情/播放/收藏/历史/设置） | ✅ 完成 |
| 弹幕 / 电视 / push / 代理播放 / 多配置接口 / 嗅探深化 | ✅ 完成（见文档索引） |
| UI 改版 2026-09：详情单页重构 / 电视三列（源N换台）/ 底部导航减负+搜索常驻开关 / 紧凑卡片（海报 0.72）/ 插件页路由化 | ✅ 完成 |
| QJS 插件生态 + 本地网关 2026-09-10（[QJS-PLUGIN-DESIGN.md](plugin/QJS-PLUGIN-DESIGN.md) / [LOCAL-PROXY-MCP-DESIGN.md](infra/LOCAL-PROXY-MCP-DESIGN.md)）：QJS 引擎插件（TVBox/drpy2 JS 源本地执行）/ 本地网关 9978（源代理 + mediaProxy 多线程）/ MCP 源调试服务（2026-07-28 协议） | ✅ 完成（v0.3.2 发布） |
| 需求批次 2026-09-05（tmp/todo.md）：换源网格图标固定居中 / 外观背景图（内置渐变 6 + 内置图片 21 张 assets/bg + 相册自定义 + 轻磨砂 σ10 默认关 + 蒙层浓度 + 玻璃质感开关 + 所选背景预览条，全局生效，背景从状态栏下沿开始）/ 首页横滑卡片比例 / 热搜三布局切换 / 首页源独立（点播换源不影响，搜索热搜取首页源） | ✅ 完成 |
| 播放增强 2026-09：循环模式（停止/顺序/列表循环/单集循环）/ 竖屏全屏上下滑切集 / 换集保持倍速 / 自定义 UA / 纯音频封面（实验） | ✅ 完成 |
| DebugAutomation 通道：21 个语义 action + UiActions 控件注册表（按 id 点击自绘控件），debug/release 双包生效 | ✅ 完成 |
| 插件中心：zip/apk 导入 files 免安装 + 一键转换（已装 APK → files + 卸载） | ✅ 完成 |
| 音乐播放器（[MUSIC-PLAYER-DESIGN.md](music/MUSIC-PLAYER-DESIGN.md) 阶段 H）：开关分流+懒解析队列+播放页/悬浮球/迷你条+「我的音乐」+ 通知栏 MediaStyle + 真机锁屏封面/控键；P0/P1 全量 ✅（真机 K60 Ultra 验收通过），仅物理耳机拔出/蓝牙线控待随手验 | ✅（2026-09-12） |
| 服务 Tab 2026-09-16（[SERVICES-DESIGN.md](plugin/SERVICES-DESIGN.md)）：插件中心 Tab 化（插件｜服务）+ 用户自定义进程服务（占位符四件套/探活/PID 复验/keepAlive 前台服务/导入导出/运行时插件卡收敛）；keepAlive 孤儿收养真机验证过；nodejs/php 运行时插件包已制作并真机双服务并跑验收（node tcp 5757 / php -S 9980 curl 实证） | ✅ 机制全量（2026-09-16） |
| 服务 Demo 引导 + 打开 Web 2026-09-16（[SERVICE-DEMO-DESIGN.md](plugin/SERVICE-DEMO-DESIGN.md)）：一键创建 node/php 探针 demo（server/<运行时>/demo/ 目录约定）+ 服务卡通用「打开 Web」（内置 WebView 开本机端口页）+ 端口硬拦 | ✅ 完成（真机双 demo 探针页验收） |
| 插件中心 UI 重构 2026-09-16（[PLUGIN-CENTER-UI-REDESIGN.md](plugin/PLUGIN-CENTER-UI-REDESIGN.md)）：AppBar 标题「插件中心」+ 授权管理 tonal 图标钮（verified_user）+ 动作排序；服务页摘要条 12dp 对齐 + primaryContainer 主题色适配（三主题真机跟随验证） | ✅ 完成（真机验收） |
| 服务表单路径插入 2026-09-16（[SERVICE-PATH-INSERT-DESIGN.md](plugin/SERVICE-PATH-INSERT-DESIGN.md)）：启动参数/工作目录 SAF 选文件/目录一键回填（tree/document URI 纯 Dart 解码 + __sdcard__ 归一 + 空格硬拦 + package.json 探测提示不阻止 + openDocumentPicker 原生通道） | ✅ 完成（真机验收） |
| 插件市场 2026-09-16（[PLUGIN-MARKET-DESIGN.md](plugin/PLUGIN-MARKET-DESIGN.md)）：插件中心第三 Tab——市场索引 JSON（https 直链/本地文件）在线安装（import 静默导入 / apk 系统安装+权限与 FileProvider 新增）+ 多市场同 id 归并择优 + 官方市场预置（hjdhnx/dsplayer-plugin 已建仓含首批 4 包）+ 插件卡片「有更新」联动；模拟器全链自测通过（本地 sdcard 市场 + adb reverse 在线下载安装 + APK 引导链），修 4 个真 bug（hints 数据源竞态/cacheSignal 缺失/scope 泄漏/toggle 闭包旧值） | ✅ 机制全量（真机在线/APK 直装验收通过：v0.4.4 装 APK 修复 + 2026-09-20 真机装 lx-sync/danmu-api 全链） |
| **App 内置 Coding Agent**（[AGENT-DESIGN.md](agent/AGENT-DESIGN.md) 阶段 G）：NextChat 产物管线 + plugin_agent 插件 + 网关 `/agent-llm` SSE + ToolExecutor（QJS eval worker/shell 白名单）+ 4 单测 + 真机 ReAct 闭环 | ✅ 完成（2026-09-11 真机验收） |
| **MPV 原生 DASH 播放**（[PLUGIN-DESIGN.md](plugin/PLUGIN-DESIGN.md) §7.1）：重编 libmpv 含 `ff_dash_demuxer`（含静态 libxml2），插件 1.0.2；删除 DASH 自动降级 Exo 逻辑 | ✅ 完成（2026-09-21 真机首帧 39ms） |
| **QJS 进程隔离 + so 根治**（[QJS-PROCESS-ISOLATION-DESIGN.md](plugin/QJS-PROCESS-ISOLATION-DESIGN.md)）：Phase A–C（`:qjs` 子进程 + Binder 通道 + 大载荷）+ per-context 回调根治跨 isolate SIGABRT（so 重编，ABI 同步升本体） | ✅ 完成（真机验收） |
| **QJS so 源码入仓** `hjdhnx/qjs_ultra`（2026-09-21）：从黑盒二进制转为可自修/可复现构建（四架构 CI + Release + Dart 包） | ✅ 完成 |
| **py 源保护路线 A**（[PY-SOURCE-PROTECT-RESEARCH.md](plugin/PY-SOURCE-PROTECT-RESEARCH.md)）：pyc 二进制源兼容加载 + 一键编译脚本 + 形态角标（路线 B Cython so 未做，按需） | ✅ 路线 A 全量 |
| **插件市场**（[PLUGIN-MARKET-DESIGN.md](plugin/PLUGIN-MARKET-DESIGN.md)）：三类条目（环境/应用）+ 12 条目在架（含 py/mpv/qjs/fjs/agent/bundle/iptv/lx-sync/danmu-api）+ 图标 + GitHub 加速代理 + md5 强校验 | ✅ 完成（多轮真机验收） |
| **服务 Tab + 运行时插件**（[SERVICES-DESIGN.md](plugin/SERVICES-DESIGN.md)）：用户自定义进程服务 + nodejs/php 运行时 + 服务包形态（zip + server.json 自动建服务） | ✅ 完成（真机验收） |
| 已知未解：纯音频封面判定待调（MPV 渲染已根修，见 [MPV-RENDER-DESIGN](player/MPV-RENDER-DESIGN.md)） | ⏳ |
| 安装包（v0.4.7，2026-09-21） | `pack/dist/`：本体 arm64 16.6MB · arm32 16.4MB · x86_64 16.8MB · MPV 插件 1.0.2（8.1/16.3MB 双形态）· QJS 插件 1.0.1（3.1MB）· Windows setup 上一版 |

质量门基线：`flutter analyze` 0 issue · `flutter test` **750 通过**（3 失败均为存量环境性：action_live 2 例基线即失败 + t4_integration 需本地 drpyS :5757 常驻，未起则超时失败属预期）。
**环境铁律**：优先用 `tools/dev.ps1`（环境自动处理）；手动执行每条 flutter/gradle 命令前
`unset PUB_HOSTED_URL FLUTTER_STORAGE_BASE_URL` + 钉 SDK（见 [RELEASE.md](RELEASE.md) §一）。

---

## 执行顺序总览

```
阶段 A（UI 落地）──► 阶段 B（体积/分发）──► 阶段 C（播放与源能力）──► 阶段 D（内容形态扩展）
  1–2 天              2–4 天                 3–5 天                    按需
        │                                                        持续性：SOURCE-COMPAT / RELEASE 随手维护
        └─ A、B 可并行；C 内部项相互独立；D 顺序自定（建议 DANMAKU → LIVE → PUSH → PROXY）
```

每个阶段收尾跑 [RELEASE.md](RELEASE.md) §三出包 + §四回归门禁，更新 `pack/dist/`。

---

## 阶段 A：UI 重设计落地

> 执行文档：[UI-REDESIGN-PHASE2.md](ui/UI-REDESIGN-PHASE2.md)（细化 [UI-REDESIGN.md](ui/UI-REDESIGN.md) 阶段 2–6）。
> 交互需求溯源：[UI-DESIGN.md](ui/UI-DESIGN.md)。

- [x] 阶段 2：基础组件库（VodCard 纸白柔影 / SkeletonGrid / RatingBadge / FilterPanel 双形态 / ScrollTopButton；SectionHeader 核对补缺）
- [x] 阶段 3：点播页重做（源下拉 + 桌面侧栏筛选 + 重置 + 骨架屏）
- [x] 阶段 4：首页板块化（轮播 + 分类行 + 板块网格）
- [x] 阶段 5：详情页 Tab 化（简介/选集）+ 播放器控制条视觉（双内核同步）
- [x] 双端重编回归 + 更新 `pack/dist/`（PHASE2 收尾节）：Android `--split-per-abi --obfuscate`（arm64 21.0MB，≤21MB 门禁）与 Windows `flutter build windows` 均编译通过；Windows 冒烟启动正常（Impeller+media_kit 注册）；`pack/dist/DsPlayer-0.1.0-arm64.apk` 已更新 + SHA256SUMS。注：本机未装 Inno Setup，setup.exe 沿用上一版（Windows 产物 exe 需重打安装包时补跑 docs/RELEASE.md §三）

## 阶段 B：体积与内核插件

> 依据：[APK-SIZE-20MB.md](infra/APK-SIZE-20MB.md)（方案矩阵与微优化清单）、
> [PLUGIN-DESIGN.md](plugin/PLUGIN-DESIGN.md)（机制，本体/检测/回退/设置状态化已实现）、
> [BUILD-MPV-LITE.md](player/BUILD-MPV-LITE.md)、[PLUGIN-DISTRIBUTION.md](plugin/PLUGIN-DISTRIBUTION.md)。

- [x] 按 [BUILD-MPV-LITE.md](player/BUILD-MPV-LITE.md) 固化编译脚本到 `tools/build_mpv_lite/`（bash -n 通过；本机无 WSL2+NDK，NDK 编译待在 WSL2 执行，README 已写明步骤与回退）
  - **2026-09-21 状态**：体积裁剪**搁置**（用户评估当前体积可接受）。libmpv 现由 CI 重编（fork `hjdhnx/libmpv-android-video-build`，四架构 + Release），方向已从"裁剪"转为"增能"（DASH demuxer，见 [PLUGIN-DESIGN](plugin/PLUGIN-DESIGN.md) §7.1）
- [x] 按 [PLUGIN-DISTRIBUTION.md](plugin/PLUGIN-DISTRIBUTION.md) 实施分发落地：versionName 一次查询带回（MainActivity+MpvPluginInfo）、设置页三分支、复制链接对话框、Releases URL 入 `build_config.dart`（Releases 页首发与 SHA256SUMS 属发版动作，见 docs/RELEASE.md §六）
- [x] libapp 瘦身附加项（APK-SIZE §4 微优化集合）：iconfont 子集替换 fa/mdi 字体（0.73MB）、`resConfigs("zh","en")`、R8 full + shrinkResources（均完成，结论见 APK-SIZE §6；shader 剥离受单包资产限制记录天花板）
- [x] Windows WebView 嗅探重选型实施（[SNIFFER-DESIGN.md](t4/SNIFFER-DESIGN.md) §一）：flutter_inappwebview fork 版（AGP9 proguard 兼容，整族 dependency_overrides 同 commit）+ HeadlessInAppWebView 无窗嗅探

## 阶段 C：播放与源能力增强

> 各项相互独立，每项先读对应文档。

- [x] 跳过片头片尾 + 倍速记忆 + Android PiP（[PLAYER-ENHANCE.md](player/PLAYER-ENHANCE.md)：片记忆>全局默认、进度条暗金区段、播放器「更多」滑条、rememberSpeed 开关、MainActivity enterPip + autoPiP）
- [x] 嗅探深化：资源级嗅探/自定义规则/超时重试（[SNIFFER-DESIGN.md](t4/SNIFFER-DESIGN.md) §二–四：候选优先级+1.5s 收集窗+噪音过滤+m3u8 校验、站点正则规则页、自动重试 1 次+重试/换线路/取消）
- [x] 多配置接口管理（[SOURCE-PROFILE.md](t4/SOURCE-PROFILE.md)：SourceProfile 模型、_rebuildSites 合成视图、configUrls 迁移、启动静默刷新、ReorderableListView 设置分组）
- [x] 插件化后本体 dart 层二次瘦身复核（结论：media_kit dart 层非残留——MPV 内核跨包 dlopen 后仍需 dart 层驱动，删除即砍内核能力；APK-SIZE §6）

## 阶段 D：内容形态扩展（P3，顺序自定）

- [x] 弹幕系统（[DANMAKU-DESIGN.md](player/DANMAKU-DESIGN.md)：XML/JSON 双格式解析+base64 嗅探+10MB 截断、DanmakuViewController 时间轴游标/seek 重定位/暂停冻结、两内核挂载、设置滑条组+快捷开关；单测 danmaku_test）
- [x] 电视（[LIVE-DESIGN.md](player/LIVE-DESIGN.md)：lives 解析 txt/JSON+备线、KernelFactory 共享内核创建、双端页面+shell「电视」入口、收藏置顶、5s 探测备线轮换；单测 live_test）
- [x] push:// 与 co@ 聚合标识（[PUSH-PROTOCOL.md](t4/PUSH-PROTOCOL.md)：resolve 前置拦截、push_agent 宽松匹配、一层防环、co@ 嗅探失败兜底；单测 push_test）
- [x] 代理播放（[PROXY-PLAY.md](t4/PROXY-PLAY.md)：applyProxy 统一收口 direct 直链+画质列表、headers 置空、模板占位符、设置页网络分组；单测 proxy_test）
- [x] 小说/漫画阅读 + 书架（[READER-DESIGN.md](reader/READER-DESIGN.md)：PlayType 扩展 novel/pics 共享层分叉、内嵌+全屏双形态阅读视图、独立阅读主题系、HistoryService 加章内进度字段、书架 Tab + 小说离线下载；标杆源真机验收 2026-09-07 通过：阅读助手[书] 进阅读/翻章/全屏沉浸/设置面板/退出系统栏恢复/下载 418 章入队/书架/离线阅读，漫画大全[画] 图片流/页码胶囊/深色沉浸；手势级细节（续滑翻章/InteractiveViewer 捏合）留日常使用观察）
- [x] 阅读器迭代二：体验补齐（[READER-DESIGN.md](reader/READER-DESIGN.md) §八：P0 章内进度清零/漫画页码恢复/PageController 泄漏；P1 沉浸式改透明悬浮式/漫画四向翻话手势/源类型预判接线；P2 下载器对齐 DrPlayer 四件（选章对话框/逐章状态/失败章跳过重试/速度估算）+ 书架复用 VodCardLayout 7 布局 + 清空书架；P3 打磨项随手；单测 reader_download_test，待手动真机验收）
- [x] 书架迭代三：书画柜对齐（[BOOKSHELF-DESIGN.md](reader/BOOKSHELF-DESIGN.md)：本地 TXT 导入（file_picker+charset 编码检测、DrPlayer 同款断章、按章切文件复用离线管线）/ 导出 TXT（share_plus 13 分享 + saveFile 保存对话框，任务卡+书架长按双入口）/ 统一书柜（收藏小说漫画自动入书架在线条目，T4Site.category 类型字段 + 源名标签双判定，取消收藏同步）/ 书架搜索+双维筛选+存储统计；单测 bookshelf_test（编码链+断章），analyze 0 error / 131 单测全绿，debug 包已推真机，待手动验收）
- [x] folder 目录型条目适配（[FOLDER-DESIGN.md](t4/FOLDER-DESIGN.md)：文件管理器式源 vod_tag=folder——`T4Vod.isFolder` 判定（宽松 contains，isAction 在前）、`openVod` 三态分发收敛 5 处列表入口（vod_entry.dart，action 信号语义逐入口对齐）、`/folder` 目录路由页（嵌套 push 逐层独立 controller tag 隔离 + depth 30 层软上限 + `preventDuplicates: false` 实锤勿漏）、vod_card 无图占位文件图标 13 组映射（file_icon.dart，DrPlayer fileTypeUtils 全表移植）；单测 folder_test/file_icon_test，analyze 0 error / 143 单测全绿，待手动真机验收）

## 阶段 E：专业化重构（2026-09-02）

> 目标：组件复用、模块化、低冗余、可维护；预留插件生态；专注 Android（targetSdk 28），Windows 冻结。UI 呈现零变化。

- [x] 死代码清理：`models/common/` 38 个零引用文件、分页基座残留（common_controller/common_list_controller/loading_state）、play_resolver 测试桥与死方法、SuperResolutionCapable 标记、双 LoadingWidget、bili_colors/theme_ext 死 getter、DurationExtension.label、service_locator 并入 audio_session
- [x] Android targetSdk 28（端内执行插件预留 W^X 能力，compileSdk 保持 36；minSdk 显式钉 24）
- [x] 共性 UI 基座：`pages/common/paged.dart`（PagedController 分页状态机 + LoadMoreGate，home/vod 接入；单测 paged_controller_test）、`vod_grid.dart`（列数/网格/触底 footer 收口 4 份拷贝）、`states.dart`（ErrorRetry/EmptyState 统一 5 处错误 8 处空态）、`confirm.dart`（清空确认）
- [x] God file 拆分（view/controller/widgets 三件套）：detail（1139→3 文件）、settings（1080→6 文件 tabs/）、search（1151→3 文件）、sniffer（580→纯逻辑 service + pages/sniff/sniff_runner UI 编排）、favorite/history_service 拆分
- [x] 架构修正：detail 路由补 binding（控制器生命周期归路由，修实例滞留）、消灭 VodPageHolder 全局静态（home→vod 走 VodController.openCategory）、liveFavs/sniffRules 入 SiteBoxKey、VodCard 硬编码色入 AppColors、player_kernel 去 pages/ 反向依赖（danmaku_model 入 models/）、isFileSource 残留 @override 清理
- [x] 内核规范化：`kernel_view.dart` 唯一视图分叉点（detail/live 不再 is/as 具体内核）、ExoVideoView 归位 plugin 层、早期命名更名（pl_player→mpv_kernel，PlPlayerController→MpvKernel，PLVideoPlayer→MpvVideoPlayer）
- [x] 插件生态预留：[PLUGIN-DESIGN.md](plugin/PLUGIN-DESIGN.md) 增补「插件通道」章节（native 内核插件已落地 / 端内插件 targetSdk28 路线 / 源侧脚本视为数据）

---

## 阶段 F：QJS 源与本地网关（2026-09-10 起，v0.3.2 已发布）

> [QJS-PLUGIN-DESIGN.md](plugin/QJS-PLUGIN-DESIGN.md)（插件/执行层，Phase A-D 已完成并真机验收：
> 央视频.js 源 首页/详情/play/网关代理解密 Exo 出画面）、
> [LOCAL-PROXY-MCP-DESIGN.md](infra/LOCAL-PROXY-MCP-DESIGN.md)（网关 G1/G2 同步落地）。
> 插件包 `pack/dist/DsPlayer-QJS-plugin-1.0.0-arm64.apk`。

- [x] plugin_qjs 插件工程（so 载体，零权限无 LAUNCHER）+ 宿主 worker isolate 执行层
- [x] 源收录/路由（type=3 api 含 .js → qjs-online；sdcard spider/js → qjs-local）+ T4Client isQjs 六方法
- [x] 本地网关 G1/G2：9978 顺延监听 + /proxy qjs 分派 + PlayResolver urls 数组/toBytes 支持
- [x] 插件中心 QJS 引擎卡片（独立源管理页按需后置：qjs 源已在点播源列表可见）+ 网关信息弹窗（端口/局域网地址/MCP token）
- [x] G3 py 源 /proxy 接入（PySpiderClient.proxyRaw + getEnv 同构 env）
- [x] G4 mediaProxy P1（单线程 pipe + Range/206 + toBytes=2 302，真机 206 验证）
- [x] G5 /mcp 源调试服务（MCP 2026-07-28 + legacy initialize 兼容 + token/Origin；真机验证 -32020/-32601/legacy/tools 全通过）
- [x] G6 mediaProxy P2（多线程分段对齐 chunk.js 语义；thread=4 提速 29%，md5 一致）
- [x] DebugAutomation dump 带网关状态（端口/MCP token）

## 阶段 G：App 内置 Coding Agent（已实施 2026-09-11，真机验收通过）

> 执行文档：[AGENT-DESIGN.md](agent/AGENT-DESIGN.md)。UI 走独立 APK 插件 `plugin_agent`
> （import 模式，布局对齐 plugin_qjs：零权限/无 LAUNCHER，产物进 assets/www），
> 与 mpv/py/qjs 同生态，Runtime/工具层留宿主。
> 顺序：P0（产物管线+插件化）→ P1（WebView 拦截）→ P2（AgentRuntime）→
> P3（工具引擎路由）→ P4（测试接线）。

- [x] P0：NextChat 静态产物管线 + plugin_agent gradle 工程出 APK（assets/www）+ PluginCenter kind 分流/`installFromInstalledApk` + 网关 `/agent-ui` 托管 + 兜底页 + 插件页卡片按 kind 泛化（三态）（2026-09-11：v2.12.4 锁版静态导出 7.7MB→APK 3.5MB；AGP 默认忽略 `_` 开头 assets 目录，已覆盖 ignoreAssetsPattern——`_next` 打包坑实锤；真机通道 A 固化/卸载/三态转换全通）
- [x] P1+P2：AgentPage（GetX + InAppWebView）+ AgentRuntime/SSE/打断——**落地差异：fetch 拦截改网关 `/agent-llm` SSE 端点**（fork 版 shouldInterceptFetchRequest 只能改写请求无响应能力；网关端点真流式/打断即断连/桌面浏览器同链路），NextChat baseUrl 经 localStorage 注入指向网关、apiKey 注入 MCP token；设置页新增「AI」tab（基址/密文 key/模型/自检轮数）
- [x] P3：ToolExecutor（js→QjsRunnerPool 新增 eval worker（qjsEvalWorkerMain 轻量协议 + 与源 worker trampoline 互斥）/ shell 白名单（只读集+元字符拒绝+curl 限内网）/ py 降级文案——plugin_python eval 扩展延后）
- [x] P4：单测 4 文件（sse_parser/agent_runtime mock 流/tool_executor 白名单/plugin_center agent-ui 分流）+ DebugAutomation（agent_open/agent_send/agent_interrupt/agent_cfg）+ 真机验收（NextChat 加载 + ReAct 闭环：mock LLM tool_calls → QJS `req('/ping')` → 结果回灌汇报全通）；插件包已出 pack/dist（Releases 上传待发版）
- [x] P0 插件标准收口（[PLUGIN-DESIGN.md](plugin/PLUGIN-DESIGN.md) §八）：qjs 卡片补「一键固化并卸载」（2026-09-10 代码层完成：installFromLibDir plugin 参数泛化 + installFromFile so 特征路由 + _qjsCard 三态/固化按钮 + QjsPluginManager isFilesInstalled 与签名对齐 + 修 files 命中跳过 APK 探测的并存识别缺口；analyze 0 issue / 单测全绿；真机验收待做）

> **说明（2026-09-21 清理）**：本节原有 4 行 `[ ] P1–P4` 计划项与上方实施记录重复
> （P1+P2 合并落地、P3/P4 已完成），属陈旧残留，已删。现行状态以上方 `[x]` 为准。

## 阶段 H：音乐播放器（已实施 2026-09-12，锁屏/线控真机补验）

> 执行文档：[MUSIC-PLAYER-DESIGN.md](music/MUSIC-PLAYER-DESIGN.md)（选型：audio_service + just_audio，
> Windows 降级 media_kit 主 isolate）。交互模型：**设置→播放器「音乐播放器」开关（默认关）**，
> 开=详情页选集起播自动进音乐播放器（详情页零新增 UI）；顺序：P0 播放闭环 →
> P1 悬浮球/迷你条 + 通知栏/锁屏实测 → P2 观察项。

- [x] P0：依赖接线 + MusicController/双端 Core + 设置「音乐播放器」开关（默认关）+ DetailController 单点起播分流（懒解析队列）+ 播放页/列表面板 + 「我的音乐」收藏（2026-09-12：audio_service 0.18.19 + just_audio 0.10.6；音乐源 php 中转直链补 `_isMusicSite` 免后缀门禁分流；模拟器验收通过，详见设计文档 §九验收记录）
- [x] P1：悬浮球（旋转/吸边实拖+位置持久化，模拟器+真机双验）+ 迷你条 + 通知栏实测（MediaStyle 全控件+态切换+退后台控键闭环+真机进度条；三修：节流吞发布/stopForegroundOnPause 冻结进程/ongoing 断言联动）+ **真机 K60 Ultra 验收（2026-09-12 晚：通知栏/锁屏封面与控键/悬浮球实拖吸边全通）**+ 开关双态回归 + 视频互斥 + DebugAutomation（music_* 8 action + music_url/lock 验收工具）+ 单测 3 文件 32 用例；仅剩物理耳机拔出/蓝牙线控待随手验（adb 无法模拟，见设计文档 §九）
- [ ] P2：音频信息面板 / 播放历史 kind=music / 收藏批量操作（观察后按需）

## 阶段 I：2026-09-17 需求批次（已实施+真机验收通过 2026-09-17）

> 执行文档：[BATCH-20260917-DESIGN.md](plugin/BATCH-20260917-DESIGN.md)（tmp/todo/todo1.md 11 项，
> 需求已与用户逐项确认定稿）。顺序：独立小项（#2→#3→#10→#9→#1）→ php 包重做链
> （#6→#7→#11→#5）→ py 修复（#4）→ 整合包（#8）。

- [x] #2 首页分类错位修复（home 映射提纯函数 homeChipIndexOf + paged reload 代数守卫；单测 2 用例）
- [x] #3 搜索结果布局改按钮弹窗（七档 resultLayout 持久化 + vodLayoutDelegate 分派 + 列表 padding 12 对齐热搜）
- [x] #10 WebView 复制按钮（onLoadStop/onUpdateVisitedHistory 存 URL + webview.copy id）
- [x] #9 端口前置名称下方 + 空端口保存确认 + 列表 Web 按钮恒显示（无端口点击 toast）
- [x] #1 IDM+ 下载对接（detail.downloadVideo + MainActivity downloadViaIdm 定向 ACTION_SEND + share_plus 回落；headers 签名预留）
- [x] #6 路径统一 bin/（php 1.1.0 = php7 静态单文件 + sites2；installFromEntries 补 runtime 覆盖清目录；tools/pack_runtime_zip.py）
- [x] #7 T4-PHP 预置（php -S 0.0.0.0:19978 -t __plugin:php__/sites2；http 探活）
- [x] #11 PHP_PATH/LD_LIBRARY_PATH 统一（drpys 预置 + node/php demo env + node_probe.js）
- [x] #5 drpys 预置重做（workDir __sdcard__dsplayer/server/node/drpy-node、tcp 5757）+ env KV 焦点链修复（chips/SAF 填充到焦点框）
- [x] #4 py 插件回归修复 + 版本回收 1.0.5/vc10（默认 audit、严格层仅 hard 安装、开关开=off、撤 grant/权限声明/GrantActivity/AIDL 探针；selfcheck_fs_guard 三模式自检过；assembleRelease 构建过）
- [x] #8 整合包重打（Bundle 1.0.5/vc6，五插件 pluginVersion==versionName 校验全过；py 单包已出 pack/dist）

## 阶段 J：2026-09-17 起的迭代批次（v0.4.1 → v0.4.7，逐版档案见 changelog）

> 本段为版本级索引（细则以各版档案为准）。阶段 I 之后的连续迭代不再逐项拆阶段，
> 统一按版本归档；每版均走 [RELEASE.md](RELEASE.md) 发版三件事 + 回归门禁。

| 版本 | 主题 | 档案 |
|---|---|---|
| v0.4.1 | 服务表单路径插入（SAF 选文件/目录回填）+ 插件中心 UI 重构 + WebView 组件统一 | [v0.4.1](changelog/v0.4.1.md) |
| v0.4.2 | 服务/插件专项 + node 服务 sdcard 修复（FUSE 绕行） | [v0.4.2](changelog/v0.4.2.md) |
| v0.4.3 | 服务体验专项：启动 loading + 退出清算治理 + t4_demo 种子释放 | [v0.4.3](changelog/v0.4.3.md) |
| v0.4.4 | cr 演员跳转 + 「我的」页主题快捷区 + 源叠加治理 + 详情头部防拉爆 | [v0.4.4](changelog/v0.4.4.md) |
| v0.4.5 | 源管理手动源分离（列表/添加/搜索/编辑）+ CMS gzip 修复 | [v0.4.5](changelog/v0.4.5.md) |
| v0.4.6 | todo4 全量批次（20 项需求）+ 市场应用类条目（IPTV/洛雪）+ 电视源全面增强 | [v0.4.6](changelog/v0.4.6.md) |
| v0.4.7 | MPV 原生 DASH 播放 + todo7 批次 + 弹幕匹配大补齐 + QJS 源码入仓 | [v0.4.7](changelog/v0.4.7.md) |

**跨版本的主线推进**（散落在上述版本里，单独列出以免淹没）：

- **QJS 引擎**：进程隔离 Phase A–C → per-context 回调根治跨 isolate SIGABRT（so 重编）→ so 源码入仓 `hjdhnx/qjs_ultra`（四架构 CI + Dart 包）
- **py 源保护**：路线 A（pyc 二进制源兼容加载 + 一键编译 + 形态角标）全量落地；路线 B（Cython so）未做
- **插件市场**：三 Tab 架构 → 类别字段（环境/应用）→ 12 条目在架（含服务包 type=server 形态）→ 分发渠道矩阵
- **弹幕**：源自带 `danmaku` 字段解析渲染 → 外部接口自动匹配（danmu_api 对接，六项补齐：超时/标题清洗/一步式端点/去重/容错/时间偏移）
- **播放内核**：MPV 内核 → 控制栏统一 → DASH 原生支持（重编 libmpv）

## 阶段 K：全面 UI 美化（2026-09-21 起）

> 执行文档：[ui/UI-POLISH-PROTOTYPE.md](ui/UI-POLISH-PROTOTYPE.md)（全站 12 屏 1:1 可交互原型 + 落地顺序）
> 与 ~~ui/UI-POLISH-RESEARCH.md~~（外部方法论对照，调研文档已删除；吸收/否决结论并入 UI-POLISH-IMPLEMENTATION-PROMPT.md）。
> 顺序：**原型定案 → 基建三张唯一来源表 → 系统精修 → 逐页落地 → 无障碍收尾**；每批以
> `flutter analyze --no-pub` 0 issue + `flutter test --no-pub` 与基线一致收口，「更流畅」类结论
> 受 [VOD-PERF-OPT-DESIGN](ui/VOD-PERF-OPT-DESIGN.md) §4.8 约束（release/profile + 真机 + 同源同网）。

- [x] 前置调研：吸收/否决判定 + 七项任务切片（~~UI-POLISH-RESEARCH~~，已删除）
- [x] 全站原型：12 屏 HTML（日/夜双轨可切，令牌唯一来源 `prototype/tokens.css`）
- [x] **实施提示词交接单**：UI-POLISH-IMPLEMENTATION-PROMPT.md（目标/边界/六批计划/逐屏映射/防回退/暂停条件）——可直接交 Goal 模式 agent 执行
- [x] 基建（批次 0）：`Bp` 断点常量（`lib/utils/breakpoints.dart`，10 文件散点替换）/ `Motion` 动效常量（`lib/utils/motion.dart`）/ 间距映射定案（原型 20/24 暂不补档，见 IMPLEMENTATION-PROMPT §十一）；`tools/proto_check.ps1` 防回退断言已挂 pre-commit（warn 级，2026-09-21）
- [x] 逐页落地：批次 1-6 逐页核对全部闭环（2026-09-21，AUDIT §五批次执行记录）——原型 19 屏与代码逐项一致；代码侧实改五项（回顶钮令牌化 / LrcView 歌词滚动 padding bug / 书架行尾 ⋮ / 音乐收藏心 tooltip / 插件卡裸串收敛）
- [ ] 系统精修：背景参数化滑条（了结 Phase 3 遗留）+ 网格纵横比 + 图标走查与子集化（图标审计：custom_icon.ttf 15KB 已足够小）
- [ ] 无障碍收尾：Semantics 语义标签 + touch target ≥44dp 走查

## 阶段 L：TV / 盒子形态（一体包 + 竖屏/横屏双界面模式 + 焦点导航，待启动）

> 执行文档：[ui/TV-FOCUS-NAV-DESIGN.md](ui/TV-FOCUS-NAV-DESIGN.md)（界面模式/形态判定 → 方向与布局联动 → Flutter 焦点体系 →
> 组件层 → 逐页改造 → 原生侧 → 键位表 → 验收 → P0–P4 计划 → 风险与暂停条件）；
> **交接单**：~~ui/TV-FOCUS-NAV-IMPLEMENTATION-PROMPT.md~~（交接单已删除；设计见 [ui/TV-FOCUS-NAV-DESIGN.md](ui/TV-FOCUS-NAV-DESIGN.md)）。
> **2026-09-24 用户定案**：手机/TV **一体包**（同一 APK 不拆 flavor）；UI 整分**竖屏/横屏双模式**——手机自动识别
> 默认竖屏、TV 自动识别横屏，设置（外观 tab「界面模式」）可手动切换，手机切横屏用于调试预览 TV 同构 UI。
> 动因见 [ui/COMPETITIVE-GAP-ANALYSIS.md](ui/COMPETITIVE-GAP-ANALYSIS.md) §四 差距 ①。
> 现状基线（2026-09-21 实读、2026-09-24 复核）：**焦点基础设施为零**（全仓仅 3 个文件用 `FocusNode`，都是输入框/弹层）、
> 无 TV 形态判定、**app 方向不锁定**（唯一方向控制在播放器全屏 `fullscreen.dart`）、Manifest 无 leanback 声明。
> **注意**：TV 是新形态，不属「桌面最小化冻结条款」范围，
> 但禁止把 TV 逻辑塞进 `isDesktop` 分支（应独立 `isTv` / `FormFactor`）。

- [x] P0 基建：`FormFactor`/`isTv` 判定 + **`UiForm` 界面模式（auto/portrait/landscape）+ 方向锁定 + `isWideLayout` 布局收敛 + 外观 tab 设置项 + 播放器退全屏方向恢复按模式走** + `TvKeys` 键位表 + `DsFocusable`/`DsFocusScope` 焦点视觉（2026-09-24 完成：模拟器实测切横屏→锁横+Rail 布局、切回竖屏复原；analyze 0 issue + 全量测试 788 用例全绿；遗留：壳 Rail 矮高度（TV 540dp）溢出 132px 归 P1）
- [x] P1 骨架页：壳（左侧 Rail + 焦点分区）、首页、点播、`DsFocusGrid`（列记忆方向策略）（2026-09-24 完成：DsFocusable 接 VodCard 共享外壳与轮播、壳 Rail/内容区焦点分区 + tab 焦点落位、Rail 矮视口溢出修复、顺修 Rail selectedIndex 失刷；列记忆由 SDK 几何遍历提供，模拟器行为级验收通过）
- [x] P2 详情与播放器：选集网格、控制栏六语义（OK/←→/↑↓/MENU/BACK）+ 长按连续进退（2026-09-24 完成：KernelControlLayer 统一键位层、TvLongPressStepper 自计时、选集格 DsFocusable、TV 控制层 8s；模拟器电视链路 OK/切台验证通过，vod 播放/长按 seek 待真机）
- [x] P3 其余页：电视三列、设置（←→ 调滑条）、搜索输入方案、音乐/阅读器、弹层焦点陷阱（2026-09-24 完成：showAppSheet 焦点陷阱、电视页矮视口适配 + 三列 D-pad 实测、阅读器翻章键位；漫画键位待后续）
- [x] P4 原生与发布：Manifest（leanback `required=false` /banner/UiModeManager）、**同一 APK 一体包交付**、文档回填（2026-09-24 代码落地并 debug 包验证；**盒子真机验收 2026-09-26/27 已完成**（当贝 MAX1：`773f9db`/`3be8d2b`/`5e767d0`），**随 v0.7.0 发版（2026-09-28）**）
- [x] TV 版横屏布局深化（2026-09-24 用户纠偏后立项）：内容页变体分叉修复后，横屏模式仍需按**原型 [ui/prototype/19-tv-landscape.html](ui/prototype/19-tv-landscape.html)**（960×540 1:1 设计稿，6 屏：01 首页/02 点播/03 详情/04 电视/05 搜索/06 设置）做 TV 版重排；**执行曾走 ~~ui/TV-LANDSCAPE-IMPLEMENTATION.md~~（交接单已删除）**——首页大轮播+大海报行（10-foot 字号/组件）、详情左海报右选集横排、设置左侧大导航、焦点态规格（朱红 2px 描边+5px 光晕+scale1.06+角标徽章）。分批实施，每批 analyze/test + 模拟器截图验收（2026-09-24 批次 1–3 全部落地并 AVD 验收：壳 TV Rail/顶栏、首页 TV Banner+热播 129 卡、点播筛选常驻列+6 列网格、详情横屏一屏化、设置左分组栏、焦点光晕+徽章基建；~~isTv 焦点视觉/翻页拦截/提示卡须盒子真机~~→已验收 2026-09-26/27 当贝 MAX1（`3be8d2b`/`769c61d`）；~~搜索九宫格按 IME 优先口径暂不做~~→已反转，见下条）
- [x] **TV 键盘与手机推送输入（2026-09-24 用户拍板立项，IME 优先旧口径反转）**：照 FongMi/TV 范式全面补齐 TV 文字输入——搜索页左置 **7 列自绘键盘**（功能行 7 键+字符区，键帽 DsFocusable，KeyRepeat 连删，搜索后键盘收起）+ 右历史/热搜词区焦点化 + **手机推送输入**（网关 `/action?do=search|push|setting` 协议与 FongMi 同名同参 + push 伪站直链播放 + 推送引导页二维码 + 手机 Web 面板 3 tab：搜索/推送/设定）；中文主力=点选历史/热词+手机打字推送，拼音联想/语音不做（生态不可用）；低频输入场景照 FongMi 保持系统 IME + Web 设定兜底。**设计文档：[ui/TV-KEYBOARD-PUSH-DESIGN.md](ui/TV-KEYBOARD-PUSH-DESIGN.md)；裁决原型：[ui/prototype/20-tv-keyboard-push.html](ui/prototype/20-tv-keyboard-push.html)（取代原型 19 · 05 搜索九宫格屏）**。P0 键盘+搜索 TV 化 → P1 推送链路（2026-09-24 完成 + tv34 验收 + **随 v0.5.6 发版**：tag/Release 五资产；验收修复六连含键盘互斥占位；连带完成=TV 侧栏补我的入口/首页·搜索·书架常驻开关联动三形态/页内返回补齐（音乐/阅读器/横屏详情）；**v0.5.7 追补横屏三修（3820dd4/aeb 前后：状态栏常驻隐藏/壳顶栏移除/挖孔黑条/童锁横屏布局重排/界面模式 id 常驻化）随 v0.5.7 发版**；遗留=词区 D-pad 跨区**显式**导航、do=danmaku|control 等协议位待议（~~isTv 焦点视觉真机、连删 KeyRepeat 真机~~→键盘已过 2026-09-26 盒子验收 `3be8d2b`）；**追立：横屏详情页两列布局设计（用户实锤选集纵向空间不足——左播放+信息/右线路+选集独占全高），已实施 `c85f4c6`（2026-09-25，tv34 验收）**：[ui/TV-DETAIL-TWO-COLUMN-DESIGN.md](ui/TV-DETAIL-TWO-COLUMN-DESIGN.md) + [原型 21](ui/prototype/21-tv-detail-two-column.html)）

## 阶段 M：竞品对照得出的另两块短板（待排期）

> 依据：[ui/COMPETITIVE-GAP-ANALYSIS.md](ui/COMPETITIVE-GAP-ANALYSIS.md) §四。**排在阶段 L 之后**（L 是结构性缺口，M 是深度补齐）。

- [ ] M1 **播放器周边深度**：字幕设置（内嵌/外挂切换 + 样式）、音轨选择、DLNA 投屏、多内核与第三方硬解接入——对照 FongMi 的字幕面板 560 行 / 音轨面板 500 行 / DLNA 882 行
- [ ] M2 **源兼容面**：把 TVBox 标准 JSON 源（type=3 系）纳入一等公民，与 T4 / drpy2 / drpy3 / py 并列；**前置**：先补 `docs/SOURCE-COMPAT.md` 的兼容矩阵（新坑先补表再修）

## 持续性事项（不设阶段，随手维护）

- [ ] 每实测一个新源出差异：先在 [SOURCE-COMPAT.md](SOURCE-COMPAT.md) 补行（含根因/处置/状态）再修代码
- [ ] 每次发版走 [RELEASE.md](RELEASE.md)：出包 → 回归门禁 → Releases 上传 → 本页打勾
- [ ] 修复涉及协议共性时改共享层（t4_client/models/play_resolver），禁止调用点打补丁

## 已知延后项速查

audio_service 后台播放（已收编至 [MUSIC-PLAYER-DESIGN.md](music/MUSIC-PLAYER-DESIGN.md) 阶段 H）· 弹幕发送（只读已设计）· 漫画离线下载（在线阅读已设计 [READER-DESIGN.md](reader/READER-DESIGN.md)）· 源测活徽标自动化 ·
进度条缩略图预览 · 推送 UI（被动 push 解析已设计）。细节见各文档「不做清单」。

**2026-09-21 新增搁置/降级项**：

- **libmpv 体积裁剪**（[BUILD-MPV-LITE](player/BUILD-MPV-LITE.md)）：用户评估当前体积可接受，搁置；
- **鸿蒙量化复测**（[EXO-DECODER-MODE](player/EXO-DECODER-MODE-DESIGN.md) G3 三态实测 / [HARMONY-EXO-COMPAT](player/HARMONY-EXO-COMPAT-DESIGN.md) G4 灰度回收 / [HARMONY-DIAG](player/HARMONY-DIAG-DESIGN.md) P4 社群数据）：**用户确认鸿蒙已不闪退**，剩余项降级为「数据回填」（非缺陷）。
