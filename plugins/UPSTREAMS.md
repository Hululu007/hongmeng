# plugins/UPSTREAMS.md — 上游来源与插件制作方法

> 目的：市场条目里「源不在本仓库」的那部分，把**上游在哪、如何制作成
> DsPlayer 插件**记录在案——多年后仍能从上游重做出同样的包。
> 条目↔源位置速查见 [README.md](README.md)；上架流程与市场仓库约定见
> CLAUDE.md「官方插件市场」条目。最后更新：2026-10-09。

---

## 一、外部重打包类（源不在本仓库）

### 1. mediaProxy（Go 媒体代理服务，市场 1.2.1）

| 项 | 内容 |
|---|---|
| 制作源 | **`hjdhnx/drpy-plugin` 仓库 `mediaProxy/` 子目录**（自有仓，本地 `<drpy-plugin>`，全部已提交已推送）。V1.1.0 leader-follower 流式重写（b3d2331）与三平台构建（7267534）提交均在案 |
| 市场产物 | zip = `plugin.json`（runtime=binary，`params=-port 5575`，healthCheck :5575）+ `bin/` 双平台二进制（1.2.1 起 android + win.exe，platforms=android+win32） |

**制作方法**：
1. Android：`mediaProxy/scripts/build_goproxy.ps1`（ARM/ARM64 专属脚本）→
   `build/mediaProxy-android`；
2. Windows：`CGO_ENABLED=0 GOOS=windows GOARCH=amd64 go build -trimpath
   -ldflags "-s -w" -o build/mediaProxy-win.exe .`（UPX 压缩可选）；
3. 组包：`mediaProxy/market_zip.py --ver x --android <ELF> --win <exe>`
   （2a85a84 起，双二进制取 build/ 同会话产物）。
   **实证**：市场 1.1.1 的 bin 与 `build/mediaProxy-android` md5 逐字节一致
   （553513e568d25379c70d8445961257bb）。

**辨析（2026-09-29 误判纠正，2026-10-09 终态）**：`<mediaProxy>`
（origin Zhu-zi-a/mediaProxy，leader 重写前的旧克隆，853 行旧式分块实现）**不是
发布源**——其 proxy.go 无 5575/leader-follower 特征，与在售二进制对不上；此前
误把它的未提交改动当 1.1.1 配套源入库（4343823），并曾据此误编 1.2.0 的 win
二进制（同日 1.2.1 纠正）。**该克隆已于 2026-10-09 由用户手动删除**，勿再引用。
plugin.json 的 homepage/_source 指向 drpy-node 亦为早期分发遗留。

### 2. nodejs（Node.js 24 运行时，市场 1.0.0）

| 项 | 内容 |
|---|---|
| 上游 | **无源码概念**：`bin/node24-arm64` = Node.js 24 **静态链接 arm64 单文件**（官方 nodejs.org 不发布该形态；原始下载源未考） |
| 二进制存档 | **https://github.com/hjdhnx/DsPlayer/releases/tag/plugin-artifacts**（2026-09-29 存档，防丢失） |
| 市场产物 | zip = `plugin.json`（runtime=binary-runtime，`binaries.android=node24-arm64`）+ 二进制 |

制作 = 二进制 + plugin.json 打 zip，无其他步骤。升级 Node 版本 = 换二进制重打包。

### 2b. proot（Linux 沙盒运行时 PRoot，市场 1.0.0）

| 项 | 内容 |
|---|---|
| 上游 | **termux/proot 5.1.107.92**（GPL-2.0+）+ 依赖 libtalloc 2.4.3（LGPL-3）/ libandroid-shmem 0.7（BSD-3），全部取自 **Termux 官方包池**（`packages.termux.dev/apt/termux-main/pool/main/p/proot/` 的 aarch64 deb） |
| 材料来源 | Kelivo 仓 pinned 存档 `dependencies/termux/proot-5.1.107.92.tar.xz`（github.com/Chevey339/kelivo，AGPL——仅取其归档的 Termux 官方二进制，不涉其代码）；sha256 对 `plugins/proot/NOTICE` 钉定值核验 |
| 市场产物 | zip = `plugin.json`（runtime=binary-runtime，`binaries.android=libproot_exec.so`）+ `bin/` 四件套 + NOTICE |
| 许可证口径 | GPL/LGPL 二进制以**独立进程执行**（本体 Process.start spawn 不链接进 APK），无传染；对应源码 = Termux proot 树同版本 |

升级 = Termux pool 拉新版 aarch64 deb → 解出四件替换 `bin/` → 刷 NOTICE 的 sha256 → 双处升版本 → `build_zip.py` 重打（脚本内置 sha256 闸门防漂移）。

### 3. php（PHP 7 运行时 + t4_demo 种子，市场 1.3.1）

| 项 | 内容 |
|---|---|
| 上游 | php7 静态 ELF 二进制（**用户提供**，仓内不入：打包时读 `tmp/binary/php7/php`）；t4_demo 站点源码入仓 `plugins/php-runtime/t4_demo/` |
| 制作 | `python tools/pack_runtime_zip.py`（校验 ELF 魔数 → 收集 t4_demo → 产出 `pack/dist/DsPlayer-PHP-runtime-plugin-<ver>-arm64.zip`，META 在脚本内） |
| 产物结构 | zip = `plugin.json` + `bin/php` + `t4_demo/**`；导入端整包解压 + 补执行位；t4_demo 是种子（「示例」导入时释放到 sdcard，已存在不覆盖） |

### 4. iptv-ccsh（电视源数据包，市场 1.1.0，**本仓直管 `plugins/iptv-ccsh/`**）

| 项 | 内容 |
|---|---|
| 上游 | 无代码：json 数据包，引用 **CCSH/IPTV** 仓库采集源（live.m3u + e.xml.gz，经 gh-proxy 引用，见 json 内 url 字段） |
| 制作 | json 更新电视组（name/url/ua/epg）即可，无构建步骤 |

### 4b. epg-tool（EPG 节目单服务，市场 1.0.0，**本仓直管 `plugins/epg-tool/`**）

| 项 | 内容 |
|---|---|
| 上游 | **taksssss/iptv-tool**（GPL-2.0，PHP + SQLite）`epg/` 目录——EPG 抓取/生成/多格式输出（DIYP/百川/超级电视/XMLTV） |
| 许可策略 | **独立插件包分发 + 保留原许可**（用户 2026-10-16 拍板）：上游文件逐字不改随包（`LICENSE.iptv-tool.txt` 全文）；主仓 `plugins/epg-tool/vendor/` 存裁剪后上游文件 + 我方新增 `router.php` 物理分离、不 patch 上游 |
| 裁剪清单 | 20MB/815 文件 → 1.4MB/310 条目：保留 6 个核心 php（index/public/update/scraper/proxy/check）+ assets/opencc（繁简转换，public.php 硬依赖）+ 三个默认配置；裁掉 manage.php/login、管理页 UI（html/js/css/fonts/img 13MB）、tinyfilemanager/phpliteadmin、Parsedown.php（仅 manage 用）、crond.php（常驻循环） |
| 我方引导层 | `router.php`：①建表引导（上游 index.php 假设表已存在，headless 无管理页需自建 initialDB）；②nginx 短路由重写对齐（/t.xml → index.php?type= 等，注入 QUERY_STRING）；③数据新鲜度自愈（update_log 时间戳判据 + .update.lock 防重入 → 后台异步 update.php，替代上游 crond 常驻——移动端不驻 cron 进程）。**判据坑实锤**：不可用 data.db mtime（initialDB 每次请求建表 → 文件恒「新鲜」→ 永不抓取） |
| 预置 | `vendor/assets/defaultConfig.json` 的 xml_urls = 51zmt 全量（盒子实测直连稳定）；cached_type=''（静态 PHP 无 Memcached/Redis 扩展，显式关闭少一次类探测） |
| 制作 | `python plugins/epg-tool/build_zip.py <版本>`（zip 含 workDir 顶层目录 epg-tool/；server.json version 与参数双处同步闸门；固定时间戳可复现 md5） |
| 升级 | 重新 sparse clone 上游 `epg/`（`git clone --filter=blob:none --sparse` + `sparse-checkout set epg`）→ 重放裁剪清单 → 双处升版本；⚠️ 需本体支持 `server.json` 的 `runtime=php`（2026-10-16 批次） |
| 真机验收 | 当贝 MAX1：安装→服务自启（php -S 5678 tcp 探活 OK）→首抓 97 频道/194 行→DIYP 查询 35 档/日→电视页「本机自建服务」预置显示真实节目单（正在播/下一档/全天时间轴） |

### 5. lx-sync（洛雪同步服务，市场 2.1.2）

| 项 | 内容 |
|---|---|
| 上游 | **lyswhut/lx-music-sync-server 2.1.0**（发布包含完整源码与 node_modules） |
| 我方补丁 | node_modules 两处启动即崩的回退：`music-tag-native/index.js` 换 stub、`compress-commons`/`archiver`（v8 ESM 链，node24 `require(esm)` 基类 undefined）换 CJS 兼容版——**补丁内容只在发布 zip 里**（市场 git 历史留档），上游无此改动 |

**制作方法**：上游 2.1.0 发布 zip 解包 → 上述两处 node_modules 补丁重放 →
原样打回 zip（目录前缀 `lx-music-sync-server/`）→ 上市场。
**铁律**：node24 与本机 node 版本行为有差异，**上架前必须本机 node 试跑 + 真机验证**。

### 6. danmu-api（弹幕 API 服务，市场 1.0.0）

| 项 | 内容 |
|---|---|
| 上游 | **LogVar/danmu_api**（AGPLv3）——完整源码（含 node_modules、config）随 zip 发布 |
| 制作 | 上游源码整目录（`danmu-api/` 前缀）打 zip 上市场；依赖精简/裁剪按当次 changelog |

---

## 二、本仓库 gradle 插件工程（源在 plugin_*/）

制作统一为：工程内 `./gradlew assembleRelease`（版本三处同步：gradle
versionName/versionCode + assets/plugin.json 的 pluginVersion + manager ping
engine 串）→ `pack/dist/` 留档 → 市场上架（apk 直装类）。逐工程要点：

| 工程 | 上游依赖/要点 |
|---|---|
| plugin_python | Chaquopy 17.0.0（Python 3.12）； wheels/ 预构建；pip 阿里源 |
| plugin_mpv | libmpv so（jniLibs，源：hjdhnx/libmpv-android-video-build CI） |
| plugin_qjs | libquickjs_bridge so（源：hjdhnx/qjs_ultra，CI 出四架构） |
| plugin_agent | NextChat v2.15.x（assets 内 web 资源） |
| plugin_ffmpeg | so 源：FongMi/media fork（release-1.11.0-fongmi）decoder_ffmpeg |
| plugin_ijk | CarGuo/ijkplayer（io.github.carguo gsyijkjava + ex_so） |
| plugin_bundle | 安装器壳：assets/plugins/ 放四个单插件 apk（gitignore，build_bundle.ps1 一键） |
| plugin_fjs | 已退役（drpy3 并入 qjs），留档 |

## 三、源码包

| 条目 | 制作 |
|---|---|
| demo-sources | 本目录直管：改 `spider/dr2|dr3|hipy|js/` 源文件（带 server/ 配套就建 `spider/` 旁的 `server/` 目录）→ `build_zip.py <版本>`（可复现 md5，根部自动生成 source.json target=dsplayer）→ 上市场（⚠️ 依赖本体 target 支持，见 README 条目表） |
