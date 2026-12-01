# plugins/ — 插件市场源管理

> 外部重打包类条目的**上游仓库与制作方法详解**见 [UPSTREAMS.md](UPSTREAMS.md）。

## 插件三概念对照（先读这一节，避免命名混淆）

本仓有三个名字相近、职责完全不同的「插件相关」目录：

| 名字 | 是什么 | 位置 |
|---|---|---|
| `ext/plugin_*` | **Gradle 原生插件工程**（mpv / qjs / python / ffmpeg / ijk / agent / bundle），各自独立构建出插件 APK；六个工程共享 `ext/build-conventions/` 构建约定 | `ext/plugin_mpv/` … `ext/build-conventions/` |
| `plugins/`（本目录） | **插件市场条目源 + 运行时资源**：source 源码包、runtime zip、binary zip 的原材料与打包脚本（`build_zip.py` 等），只读素材、不参与编译 | `plugins/demo-sources/`、`plugins/php-runtime/` … |
| `packages/` | **pub 子包 / JS 适配包开发源**：`tvbox_core`、`tvbox_native` 是 Dart path 依赖包；`test/` 是 drpy2 适配包开发源（JS，见 `packages/README.md`） | `packages/tvbox_core/` … |

> 一句话记忆：**`ext/` 编译出 APK，`plugins/` 是市场素材，`packages/` 是代码依赖。**

官方插件市场 = GitHub 仓库 `hjdhnx/dsplayer-plugin`（唯一分发渠道，本地 clone
`<dsplayer-plugin>`）。本目录管理**市场条目的源**，保证发布内容可追溯、
可复现；市场仓库的 `packages/` 保留历次发布产物（git 历史即版本档案）。

## 条目 ↔ 源位置对照（29 条目 + 1 退役，2026-10-16 对账）

> 对账口径：市场 35 条目（2026-10-16 `check_market.py` 全 PASS 口径）= 本表
> 30 行（29 活跃 + fjs 退役行；含 2026-10-16 新增 epg-tool、filebrowser 双包）
> + 5 个纯第三方 apk（aigw/raccoon/zhipu-gw/idmplus/mtmanager——独立桌面
> 应用直装、无源码概念不登记），2026-10-16 对账。

| 市场条目 | 形态 | 源位置 | 说明 |
|---|---|---|---|
| demo-sources | source 源码包 | **`plugins/demo-sources/`**（本目录直管） | 源文件在 `spider/` 子目录（dr2/dr3/hipy/js/html 五类本地源；html 含 bilibili/Web源演示 + 歪比巴卜 booster + fm 桥自验探针 fm-selftest.html 与 GM 探针 gm-probe.web.json+js 成对）；`build_zip.py` 打包（Python zipfile 强制 UTF-8 文件名 + 固定时间戳可复现 md5），根部动态生成 `source.json`（`{"target":"dsplayer"}`）——包内路径即 dsplayer 目录树整体解压，`spider/…` 与 `server/…` 配套目录可共存；`dirs` 顶层白名单可选。**⚠️ 1.1.0 起依赖本体 target 支持**：旧版 app 会把 spider/ 平铺成 spider/spider/（源扫不到），先发本体再上市场 |
| catlib | source 源码包（引擎库） | **`plugins/catlib/`**（本目录直管） | qjs 引擎 `assets://js/lib/<file>` 库目录协议的库文件分发（cat 生态 catLib 8 文件，上游 = hjdhnx/drpy-node spider/catLib，零相互依赖）；`build_zip.py` 打包（同 demo-sources 纪律），`source.json` target=dsplayer → 落 `sdcard/dsplayer/catLib/`；**不打进 APK/插件包**（303KB zip 对 1.1MB 原文件），装完即生效无需重启；引擎侧接入见 `resolveAssetModule`（tvbox_core/module_source.dart）与 QJS-PLUGIN-DESIGN §5.4；不含 drpy-node 服务端 `libs_drpy/` 依赖树（该属源侧适配） |
| php | runtime zip | **`plugins/php-runtime/`** | t4_demo 源码入仓；`tools/pack_runtime_zip.py` 打包；php 引擎与 php.js 上游在 drpy-node 仓库 |
| php-win | runtime zip（Windows 官方发行版） | **`plugins/php-win/`**（本目录直管） | PHP 8.5.11 官方 NTS x64（vs17）zip 全部内容入 bin/（`php -S` 场景免 TS 版，sha256 强制对官方 sha256sum.txt）；`build_zip_win.py` 打包；条目 desc 注明 VC++ 运行库依赖 |
| python | runtime zip | **`plugins/python-runtime/`** | musl CPython 3.12 独立进程（区别 py 的 Chaquopy 进程内形态）；`build_zip.py` 打包（材料=python-build-standalone aarch64-musl + Alpine musl loader，构建机缓存 tmp/pybi/）；DNS shim/CA/wrapper 在 assets/sitecustomize.py（装进随包 site-packages）；产物 dist/（gitignore）；配套本体「依赖管理」py_runtime.dart |
| python-win | runtime zip（Windows 官方发行版） | **`plugins/python-win/`**（本目录直管） | CPython 3.12.10 官方 embeddable amd64 入 bin/（md5 强制对官方发版页）+ `python312._pth` 解开 import site 追加 site-packages 行 + get-pip（阿里源）预置爬虫九件套 + assets/sitecustomize.py 证书桥（SSL_CERT_FILE/REQUESTS_CA_BUNDLE 挂随包 cacert.pem）+ 装完剥 bin/Scripts（exe 存根内嵌构建机绝对路径，且本体 pip 通道恒走 `python -m pip`）；`build_zip_win.py` 打包（需联网，弱网坑：jsonpath 仅 sdist，先装 setuptools 再 --no-build-isolation）；PC 定位 = PyT4 服务 / drpys 服务端（PYTHON_PATH）/ 编程调试，hipy 客户端源不移植 |
| py | apk | `ext/plugin_python/`（gradle 工程） | Chaquopy 引擎 |
| mpv | apk | `ext/plugin_mpv/` | libmpv so（jniLibs） |
| mpv-win | runtime zip（Windows dll） | fork **mpv-winbuild-cmake**（20260607 构建；dll 与历史内置同源，PC 拆包 P2） | 0.9.5 起本体空壳化，装插件后内核面板可选 MPV |
| qjs | apk | `ext/plugin_qjs/` | so 源在 hjdhnx/qjs_ultra |
| qjs-win | runtime zip（Windows dll） | hjdhnx/**qjs_ultra** CI（与 qjs 同源，MinGW 构建；0.9.5 起本体不内置 dll，PC 拆包 P1） | wasm3 修复等见市场 README 要点表；dll 与历史 vendored 同源 |
| agent | apk | `ext/plugin_agent/` | NextChat + 网关注入 |
| ffmpeg | apk | `ext/plugin_ffmpeg/` | so 源在 FongMi/media fork（release-1.11.0-fongmi） |
| ijk | apk | `ext/plugin_ijk/` | 依赖 CarGuo/ijkplayer（io.github.carguo） |
| bundle | apk | `ext/plugin_bundle/` | 安装器壳；assets/plugins/*.apk gitignore |
| fjs | 已退役下架 | `ext/plugin_fjs/`（留档，已随退役删除） | drpy3 运行时已并入 qjs |
| mediaProxy | server zip（Go 二进制） | **`<drpy-plugin>/mediaProxy`**（hjdhnx/drpy-plugin，用户自有仓可推送；leader-follower 引擎源码 + build/ 三平台产物在库；2026-10-09 实锤：市场包 android 二进制与此处 build/mediaProxy-android 逐字节一致） | ⚠️ **历史误载纠正（2026-10-09）**：4343823 曾把 `<mediaProxy>`（Zhu-zi-a 上游 2024 老克隆，853 行旧式分块实现，无 leader-follower/无 5575）误标为「市场 1.1.1 配套源码」，该仓**非源、勿引用**（**已于 2026-10-09 由用户删除**）；「SSE flush 修复」说法两仓代码均无对应（疑与 DsPlayer 网关 v0.5.11 的 SSE 修复混淆）。1.2.1 起双平台包，双二进制取 drpy-plugin build/ 同会话产物（win 重编配方 `CGO_ENABLED=0 GOOS=windows GOARCH=amd64 go build -trimpath -ldflags "-s -w"`，UPX 可选）；组包脚本 `market_zip.py` 在 drpy-plugin 仓 mediaProxy/ 下（`--ver x --android <ELF> --win <exe>`） |
| nodejs | env zip（纯二进制） | Node.js 24 静态链接 arm64 构建（无源码；**二进制存档于 [Release plugin-artifacts](https://github.com/hjdhnx/DsPlayer/releases/tag/plugin-artifacts)**） | [市场历史留档](https://github.com/hjdhnx/dsplayer-plugin/commits/main/packages)即全部 |
| nodejs-win | runtime zip（Windows 官方发行版） | **`plugins/nodejs-win/`**（本目录直管） | Node.js 24.21.0 官方 win-x64 zip 全部内容入 bin/（材料缓存 tmp/pc-runtime/，sha256 强制对官方 SHASUMS256.txt）；`build_zip_win.py` 打包（Python zipfile 纪律）；PC 插件支持自 minApp 0.9.4 起，win 条目独立 id 防双平台死重 |
| proot | runtime zip（Termux 官方池二进制） | **`plugins/proot/`**（本目录直管） | Linux 沙盒运行时（PRoot 5.1.107.92 arm64 四件套：exec/loader/talloc/shmem）；材料 = Kelivo 仓 pinned 存档（`dependencies/termux/proot-5.1.107.92.tar.xz`，来自 Termux pool 官方 deb）；`build_zip.py` 打包（sha256 闸门对 NOTICE 钉定值）；许可证 = GPL-2.0+/LGPL 以**独立进程执行**无传染（NOTICE 随包）；配套本体实验室·Linux 沙盒模块（`lib/services/sandbox/`，需本体 ≥0.9.10）；仅真机可用（模拟器内核多禁 ptrace） |
| mediaProxy-win | server zip（Windows PE） | 与 mediaProxy 同源 = **`<drpy-plugin>/mediaProxy`** | 1.2.2 单平台拆包后独立版本线（1.0.0 起）；win 二进制同会话构建，组包脚本 `market_zip.py --win` |
| go-music-dl | import binary zip（Go 单文件） | 上游 **guohuiyuan/go-music-dl**（音乐搜索/试听/下载 web 服务） | 2026-10-12 上架 1.1.1：市场侧重打包——仅修包内 plugin.json `binaries.android` 剥 `bin/` 前缀（纯文件名铁律），二进制与上游发行版逐字节一致；端口 37777 |
| OpenList | import binary zip（Go 单文件） | 上游 **OpenListTeam/OpenList**（官方 arm64 发行版） | 2026-10-12 上架 1.3.0：原包直接上架（plugin.json 本已合规）；env 注入 CNB2API_DNS 国内 DNS 白名单修复 Android DNS；端口 5244，默认 admin/123456 |
| frp | import binary zip（Go 单文件） | **`<dsplayer-plugin-build>/frp`**（构建仓子项目，2026-10-12） | frpc v0.71.0 官方 tag tarball + patches/ 注入式构建（Android 公共 DNS 修复 / 配置模板自动生成 / 免 npm 精简管理面板），GOOS=linux arm64 + UPX 3.77MB；构建与升级流程见该目录 `README-安装说明.md` |
| filebrowser | import binary zip（Go 单文件） | **`<dsplayer-plugin-build>/filebrowser`**（构建仓子项目，2026-10-16） | 2.63.24 = 上游末版 v2.63.23（已归档）+ **一行中文补丁重打包**（注入式编译：patch locale en→zh-cn + 自编译，参数对齐官方 release；新装即中文界面）；Android 适配全在 plugin.json——env 注入 HOME（实测缺失启动即退：go-homedir 探测 getent 失败）+ 首跑账号 admin/admin（bcrypt 预哈希）+ 数据库落插件私有目录（**Android 11+ sdcard 是 FUSE，不支持 bbolt mmap，实测 ENOSYS**）；端口 8080，根目录 /storage/emulated/0；K60U（arm64/Android 13）+ CM311（32 位/Android 9）真机全链验收过。**⚠️ 运行中覆盖安装 ETXTBSY 坑已在本体 204feff3 根修**（旧版本体需先停插件再装） |
| filebrowser-arm32 | import binary zip（Go 单文件） | 同上目录（`plugin-arm32.json`） | filebrowser 32 位（armeabi-v7a）补位包，独立版本线（市场 abis 门控，64 位设备不显示）；CM311（Android 9 移动盒子）真机 stop→装→启全链 + 默认中文验证过 |
| iptv-ccsh | live json（数据包） | **`plugins/iptv-ccsh/`**（本仓直管）；上游数据 = CCSH/IPTV 仓库的 live.m3u + epg（gh-proxy 引用，见 json 内 url） | json 即全部内容 |
| lx-sync | server zip（含完整源码） | 上游 **lyswhut/lx-music-sync-server 2.1.0** + 我方 stub 回退补丁（node24 require(esm) 崩溃修复）——补丁后完整源码随 zip 发布，市场 git 历史留档 | 升级 = 上游新版重打 + 补丁重放 |
| danmu-api | server zip（含完整源码） | 上游 **LogVar/danmu_api**（AGPLv3）——完整源码随 zip 发布，市场 git 历史留档 | 升级 = 上游新版重打 |
| **epg-tool** | server zip（runtime=php，含裁剪源码 + 我方引导层） | **`plugins/epg-tool/`**（本仓直管）；上游 **taksssss/iptv-tool** epg/ 核心（GPL-2.0，`LICENSE.iptv-tool.txt` 随包）——`vendor/` 存裁剪后上游文件（逐字不改）+ `router.php` 引导层（我方新增：建表/短路由/数据新鲜度自愈）；`build_zip.py` 打包 | 升级 = 重新 sparse clone 上游 epg/ → 重放裁剪清单 → 双处升版本（server.json + 脚本默认值）；⚠️ 需本体 ≥「server.json runtime=php 支持」版本（2026-10-16 批次） |

## 发布流程（所有条目通用）

1. 改源/构建 → 产物落到市场仓库 `packages/`（**旧版本包删除**，git 历史留档）；
2. `market.json` 更新 version/size/md5/changelog/updatedAt + README 条目表同步；
3. push 后拉 raw 复核（updatedAt 是客户端缓存新旧唯一判据）。

## 注意

- gradle 插件工程（plugin_*/）保留在仓库根目录：settings.gradle includes、
  build-conventions、tools 脚本全部按根路径引用，搬移会连锁破坏构建——
  追溯以本表为准，勿为目录美观而搬移。
- demo-sources 源文件**只改本目录**（历史工作区 tmp/source 已删除防双源漂移）；
  改完跑 `build_zip.py` → 市场仓库上架（升版本号换新文件名，同名 zip 永不重传）。
- 上游重打包类（mediaProxy/nodejs/lx-sync/danmu-api）升级时：新版本 zip 与
  上游 commit/版本号记入 market.json changelog，市场仓库历史即追溯链。
- **2026-09-29 盘点结论（2026-10-09 更新）**：五条外部条目全部确认在位——mediaProxy
  源 = **`<drpy-plugin>/mediaProxy`**（自有仓，详见 UPSTREAMS.md §一；
  同名旧克隆 `<mediaProxy>` 系误载，**已删除**）；lx-sync/danmu-api 完整源码随发布 zip 留档于市场仓库历史；
  nodejs/iptv-ccsh 为纯二进制/数据包（无源码概念）。唯一缺口 = nodejs 静态
  构建的原始下载源未登记（用到时需重新考证）。
