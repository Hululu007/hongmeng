# EPG 稳定服务设计与开源源调研（EPG-SERVICE-DESIGN）

> 状态：已实施 ｜ 最后更新：2026-10-16 ｜ 关联代码：lib/services/t4/epg_service.dart、lib/utils/storage_pref.dart、lib/pages/live/widgets/live_settings_sheet.dart、lib/services/plugin_market/market_manager.dart（server.json runtime/autoStart）、plugins/epg-tool/

用户需求（2026-10-16）：「拥有稳定的 EPG 服务」。背景：EPG 功能本体已落地（LIVE-DESIGN §六），但源侧配置的 EPG 地址可能缺失或失效——本设计解决「用户不配也有、配的坏了能兜底」的稳定性问题。附开源 EPG 源调研与 iptv-tool 移植评估（用户点名）。

## 一、开源 EPG 源调研（2026-10-16 实测）

| 源 | 形态 | 盒子直连实测 | 名称容忍度 | 结论 |
|---|---|---|---|---|
| **老张EPG（51zmt）逐频道** `epg.51zmt.top:8001/api/diyp/?ch={name}&date={date}` | DIYP JSON | **✅ 直连 RTT 15ms**，CCTV 全系列真实节目单 | 需干净名（`CCTV10科教`→未提供；`CCTV5+` 命中）→ 靠清名重试兼容 | **✅ 选为默认** |
| 老张EPG（51zmt）全量 `epg.51zmt.top:8001/e.xml.gz` | XMLTV gzip | ✅ 直连（域名同源） | 表内 101 频道（`CCTV10`/`湖南卫视` 干净名；`CCTV-10` 带横线不在）→ 靠前缀模糊对表 | ✅ 备选预置（一次拉全，本地对表） |
| 112114 `epg.112114.xyz/?ch={name}&date={date}` | DIYP JSON | **❌ HTTP 超时**（DNS 解析到 69.30.25.21 不可达；PC 端需代理才通） | 最优（`CCTV10科教`/`CCTV1综合` 直接命中） | ⚠️ 保留备选（部分网络可达），**不作默认** |
| fanmingming `live.fanmingming.cn/e.xml` | XMLTV | ❌ 连不上（HTTP 000） | — | 弃 |
| **iptv-tool**（taksssss，1.1k star，PHP） | 自建服务 | —（需部署） | 模糊匹配 + 别名 + 正则（最强） | 见 §四 移植评估 |

**关键教训**：PC 端 curl 实测受本机代理影响（112114 在 PC「可用」是代理假象）——**EPG 源可用性必须以盒子真实网络实测为准**（本次用盒子 `ping`/app 实拉双重验证）。

## 二、实现：全局兜底链（已落地）

### 2.1 候选链（逐级尝试、先成者胜）

```
整表（XMLTV）:  源 epg 字段 > m3u 头 url-tvg > 全局兜底（Pref.epgGlobalUrl）
逐频道（DIYP）: 源 epg 模板 > 全局兜底模板
```

- 源作者配的 EPG 坏了/缺失 → 自动落到全局公共源；三层全空才「暂无节目单信息」。
- `Pref.epgGlobalUrl`：**键缺省 = 内置 51zmt 逐频道**（实测直连稳定）；`''` = 关闭兜底；可换预置/自定义（键值即模板或全量地址）。

### 2.2 名称容错（兼容各源的命名差异）

1. **匹配侧四级**：精确（tvgId → tvgName → 频道名/归一别名）→ 紧凑前缀模糊（`CCTV10科教` 对表 `CCTV10`；**最长前缀优先**防 `CCTV10` 吃成 `CCTV1`；表名 ≥2 字符防单字误配）；仅单向（频道名以表名开头）。
2. **拉取侧名变体**：`{name}` 逐个尝试 `tvgName` → 频道名 → 清后缀名（正则剥 `CCTV10科教`→`CCTV10`）——112114 吃带后缀名、51zmt 吃干净名，变体覆盖两者。
3. **占位响应拦截**：`channel_name=未提供` 或全档标题含「暂未提供节目预告」→ 视为未命中（51zmt 未匹配时返回这种占位而非报错）；标题广告后缀 `--免费使用` 剥除。

### 2.3 UI（电视设置弹窗「EPG 设置」tab）

三段式预置源选择（51zmt 逐频道[默认] / 51zmt 全量 / 112114，选中态 + 各自说明）+ 候选链说明 + 管理入口。UiActions：`live_settings.tab.0/1`、`live_settings.epg.preset.0/1/2`。

### 2.4 实测验收（当贝 MAX1）

- CCTV10科教：真实节目单全显示（正在播「02:51-06:00 再见」+ 下一档 + 全天时间轴：味道/探索·发现/健康之路/百家讲坛…）；
- 名称容错生效：源里 `CCTV10科教` 对上了 51zmt 的干净名 `CCTV10`（清名变体命中）；
- EPG 设置 UI：三预置源 + 说明，切换即重载。

单测：`test/epg_service_test.dart` 20 用例（含前缀模糊最长优先/单字防误配/预置常量锚点/默认值回落）。

## 三、iptv-tool 移植评估（用户点名项目）

### 3.1 项目画像

`taksssss/iptv-tool`（GPL-2.0，1.1k star）：PHP + Alpine + nginx 的 Docker 应用（20MB 镜像），功能 = EPG 抓取/生成（SQLite 预抓库 + 定时任务 + 模糊匹配/别名/正则）+ 电视源聚合测速 + 台标管理 + 多格式输出（DIYP/百川/超级电视/XMLTV）。tvbox 用法 `index.php?ch={name}&date={date}`（与我们已实现的模板通道同构）。

### 3.2 可行性结论（2026-10-16 实机验证）

**✅ 可行**——关键前提已实测通过：

| 前提 | 实测 |
|---|---|
| 现成 PHP 运行时 | `plugins/php-runtime/`（PHP 7.3.22 静态 ELF，市场 1.3.2）：盒子实跑 `-v` 正常 |
| 扩展齐备 | `php -m`：**sqlite3 / pdo_sqlite / curl / mbstring / zlib / xml / zip 全有**；实测 `SQLite3` 建表插入查询成功、`gzdecode` 可用——iptv-tool 所需运行时面全覆盖 |
| 服务承载 | 现有「服务」体系（ServiceManager）跑 php -S/nginx 形态已有先例（T4-PHP 预置） |
| 数据目录 | appSupport/sdcard 可写（服务包同款落点） |

### 3.3 移植方案：**方案 A 已实施并上架**（2026-10-16 同日）

**实施结果**（市场条目 `epg-tool` 1.0.0，真机全链验收过）：
- 裁剪 20MB→1.4MB（815→310 文件）；保留 index/public/update/scraper/proxy/check + opencc；裁管理页/tinyfilemanager/phpliteadmin/Parsedown/crond；
- 我方 `router.php` 引导层（不改上游）：建表引导 + nginx 短路由重写 + 数据新鲜度自愈（替代 crond 常驻循环）；
- 本体侧扩展（同批）：`server.json` 支持 **`runtime=php`**（解压 server/php + `php -S <port> <entry>` 服务配置）与 **`autoStart`** 字段；`plugininstall` 动作/导入弹层补 serverPack 分支（此前仅文件选择通道可达）；
- 接入零改造验证：电视设置 → EPG 设置新增「本机自建服务」预置（`http://127.0.0.1:5678/index.php?ch={name}&date={date}`），选中即生效；
- 源码登记 `plugins/epg-tool/`（vendor/ 上游逐字 + router.php 我方 + build_zip.py 可复现打包），详见 `plugins/UPSTREAMS.md` §4b。

**实施中修掉的坑（留档）**：
1. **新鲜度判据不可用 db mtime**：上游 `initialDB()` 每次请求建表 → data.db 恒「新鲜」→ 后台抓取永不触发（首轮真机实测 epg_data 恒空）；改判 `update_log` 最新时间戳；
2. **PHP 路径不可走静态直通**：router 若把 `/index.php` 当静态文件放行，内置服务器直接服务该文件会绕过建表/自愈逻辑；
3. **zip 必须含 workDir 顶层目录**：平铺 PHP 文件到 zip 根会落到 `server/php/` 根（workDir 解析失败）；
4. **端口冲突**：手工测试服务占 5678 时正式服务静默起不来（探活打到测试服务）；手机验证服务状态先清外部占用。

**方案 B（整包镜像化）不采用**：nginx+fpm 双进程 + 管理页 + MySQL/Redis 与壳的插件体系重复度高。
**方案 C（仅公共源）**：保留为兜底（§二 全局兜底链仍然有效）——自建与公共源并存，用户在 EPG 设置里可选。

### 3.4 许可策略（已拍板并实施）

iptv-tool 为 **GPL-2.0**。用户 2026-10-16 拍板：**独立插件包分发 + 保留原许可**——
- 插件包为独立分发单元，上游文件逐字不改随包带上 `LICENSE.iptv-tool.txt` 全文；
- 主仓 `plugins/epg-tool/` 不把上游代码并入 DsPlayer 编译链路，只存打包脚手架（`build_zip.py` / `server.json` / 我方 `router.php`）与 vendor 存档；
- 我们的新增代码（`router.php`）与上游文件物理分离，不构成 patch。

## 四、未做与决策项

| # | 项 | 说明 |
|---|---|---|
| 1 | ~~iptv-tool 方案 A 实施~~ | ✅ **已实施并上架**（§3.3/§3.4，市场条目 `epg-tool` 1.0.0） |
| 2 | 自定义 EPG 地址输入口 | 当前弹窗只有四预置（51zmt 逐频道/51zmt 全量/本机自建服务/112114）；`Pref.epgGlobalUrl` 已支持任意模板，UI 输入框可后补（设置页源管理已有 EPG 编辑入口覆盖手动场景） |
| 3 | 全量 XMLTV 的台标补全 | 51zmt 全量表含 `<icon src>`（FongMi 用其补 logo），本壳已有 tvg-logo/源模板双通道，暂不叠加 |
| 4 | EPG 数据持久扩展（7 天节目表） | 当前只取当天（正在播/下一档够用）；自建服务侧 SQLite 已存 days_to_keep=7 天，如需节目回看/预告扩展再评估 |
| 5 | 桌面端自建服务 | epg-tool 声明 platforms=android（php 运行时插件仅 Android arm64）；PC 走公共源预置即可 |
