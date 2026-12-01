# v0.7.7 — 编程调试（Workspace）

> Android 本体 0.7.7+72 ｜ py 插件 1.1.4 配套（市场已上架）｜ 2026-09-30

## 新功能：编程调试（我的页 → 编程调试）

内置代码运行沙盒，写代码即跑：

- **工作区** `/sdcard/dsplayer/workspace/`（js/php/py 三目录 + hello 示例自动播种，只补缺失绝不覆盖），支持新建/编辑/重命名/删除（整树白名单防逃逸）；
- **编辑器**：等宽字体、字号可调（10–16sp）、运行前自动保存、多 Tab（≤8 个 LRU）；
- **终端式控制台**：流式（php/node）/批量（qjs/py）如实展示，收起/半屏/全屏三态，清空/复制/导出；
- **四运行时通道**：`.js` → QuickJS（优先）/ Node.js（回落）｜ `.php` → php 运行时 ｜ `.py` → Python 引擎插件。60s 超时强杀；py 死循环超时自动重启插件进程；
- **注入环境与源生态一致**：py 可 `from base.spider import Spider`、pip 预装全家可用、`_result` 赋值 → `⇒` 行；qjs 自带 cheerio/Buffer/crypto/fs/req/local；php `require lib/spider.php` 得 BaseSpider；
- 竖屏覆盖式抽屉 / ≥600dp 固定侧栏分栏；运行时选择按语言记忆；全页 UiActions id 驱动。

## 配套插件：Python 引擎 1.1.4

新增 execCode 通道（fd 二通道无 Binder 1MB 上限、work_dir 可 import 同目录模块）。**需从市场更新 py 插件后重进编程调试页**。

## 修复

- fork 弹层内 InkWell/Slider 红屏（运行时选择/字号弹层，共享层基底 + 组件级兜底双修）+ 回归闸测试；
- 控制台状态行超长错误消息右溢 118px；
- qjs eval 档 JSON5 全局恒缺失（既有 bug 顺手修）；
- node FUSE 绕行提取共享层（常驻服务零行为变化）。

## 包体

- arm64 实测 17.0MB（对 v0.7.6 +135KB / +0.79%，零新依赖）。

## 已知限制

- 编辑器一期为纯多行输入（无高亮/行号），高亮按设计稿三步走后续评估（re_editor → CM6 增强包）；
- node 通道实跑依赖 nodejs 运行时插件（已装即用）；py 调试档无 t4_api 上下文（代理链路需真实源环境）；
- TV/遥控形态入口提示触屏专属；Windows 桌面不显示入口。

---

| 资产 | SHA256 |
|---|---|
| DsPlayer-0.7.7-arm64.apk | e71c4887fe8d9b747c6801949576141cebaca9262fc4c76eed098ce10e47f6d2 |
| DsPlayer-0.7.7-arm32.apk | 185f4d032b0cef6ba66143a0c7212dae5e669762d7c4be4b3d9d6802b7c3b428 |
| DsPlayer-0.7.7-x86_64.apk | 9cf8c48962dd2402ad32f119aea05077b7f7b4e91b0b5c41c70efa1d7eda6635 |
| DsPlayer-0.7.7-windows-x64.zip | d0a8ccd73d7b10427790a195497bf79709ada55904ea3a22b61d3273d6127c14 |
