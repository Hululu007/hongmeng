# v0.3.2 — QJS 插件生态 + 本地网关（源代理 / 流代理 / MCP 源调试）

## 新功能

### QJS 爬虫引擎插件（plugin_qjs）
- 本地执行 TVBox/drpy2 系 JS 爬虫源（QuickJS 引擎，arm64）：接口配置里 type=3 的 `.js` 源自动进入点播源列表；sdcard `dsplayer/spider/js/` 本地 .js 源自动扫描收录（`_lib.` 依赖放同目录即可）
- 异步源方法（async home/detail/play 等）完整支持；多源并发执行（每源独立 isolate，超时自动重建）
- 插件中心新增「QJS 爬虫引擎插件」卡片：启停开关 / 版本 / 卸载
- 验收基准：央视频源 首页/分类/详情/播放 全链路真机跑通（加密直播流经本地代理解密）

### 本地网关（127.0.0.1:9978 起，被占用自动顺延）
- 源内代理函数统一入口：`/proxy/<siteKey>/...`——QJS 源与 py 源的 proxy 均已接入（T4 远程源维持服务端代理）
- **mediaProxy 流媒体代理**：Range 断点续传（206）、`thread=N` 多线程分段加速（单连接慢的源可显著提速，不支持 Range 的上游自动回退单线程）
- py 源代理环境（proxyUrl/mediaProxyUrl 等）与 drpy-node 服务端同构

### MCP 源调试服务（`/mcp`）
- 实现 MCP 最新协议 **2026-07-28**（Streamable HTTP 每请求元数据模型），并向下兼容旧版客户端的 initialize 握手（2025-06-18）
- 只读源调试工具七件套：`list_sites` / `site_home` / `site_category` / `site_detail` / `site_search` / `site_play` / `app_status`——电脑端 MCP 客户端（Claude 等）经局域网直连手机/PC 上的 DsPlayer，远程调试真实源
- 安全：token 鉴权（插件页 →「本地网关」弹窗查看/复制）+ Origin 校验

## 增强与修复
- PlayResolver 支持 TVBox `urls` 扁平数组多线路（映射画质列表）
- py 源播放代理：`PySpiderClient.proxyRaw`（proxy 方法 + getEnv 同构环境）
- DebugAutomation `dump` 增加网关状态与 MCP token

## 插件包
- **新增** `DsPlayer-QJS-plugin-1.0.0-arm64.apk`（QJS 引擎，需安装）
- MPV 内核插件（1.0.1）与 Python 插件（1.0.2）无变更，沿用上一版

## 已知限制
- Windows 桌面的 QJS 引擎暂不可用（quickjs_bridge.dll 模块加载缺陷，待上游修复）；Android arm64 真机不受影响
- 模拟器（x86_64/houdini）无法加载 QJS 插件（arm64-only）

---

**SHA256 校验**见附件 `SHA256SUMS.txt`。反馈请附 crash.log（Windows `%APPDATA%/com.dsplayer/ds_player/crash.log`）。
