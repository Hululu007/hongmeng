# PC 端 Python 本地源执行设计（python-win 常驻 worker）

> 状态：部分实施（P0+P1 已完成 2026-10-10，P2 观察项未做；live 端到端 6/6 全绿，真机 UI 验收待用户） ｜ 最后更新：2026-10-10 ｜ 关联版本：v0.9.5 ｜ 关联代码：lib/services/py_plugin/

## 〇、结论速览

PC（Windows）目前**不能执行本地 py 源**（type==3 且 api 含 `.py`）：py 执行通道是 Android 专属的 Chaquopy Binder，PC 上一用即抛「Python 引擎绑定失败：MissingPluginException」。本设计用已上架的 **python-win 运行时插件**（CPython 3.12.10 embeddable + 预装爬虫依赖）承担 PC 端 py 源执行：

- **核心方案**：python-win 包内新增**常驻 HTTP worker 进程**（127.0.0.1，端口从 57591 起自动探测递补，2026-10-10 评审定稿），**原样复用移动端 Chaquopy 插件的纯 Python 引擎 `manager.py`**（SpiderManager：实例 LRU 缓存 / init 协调 / 实例锁 / envelope，与移动端逐字节同语义）——「init 后带缓存」由它天然继承，绝不做「每次 `python xx.py`」式冷执行。
- **分叉点**：`PyPluginManager`（`lib/services/py_plugin/py_plugin_manager.dart`）的全部引擎调用收敛在 `_callRaw`/`ensureBound` 两个私有入口，Windows 上替换为 HTTP 适配 `PyWorkerClient`；另有 `isInstalled`/`hasStoragePermission` 两个公开方法需补 Windows 分支（共四处，见 §5.3）。`T4Client` 六方法 / `PySpiderClient` / `PySourceStore` / `PyResultCache` / 本地网关 `do=py` 代理**全链零改动自动生效**。
- **依赖管理对标**：移动端 python 卡的「依赖管理」按钮判定 `info.name == 'python'`（`plugins_page.dart:2087`）匹配不上 PC win 包实体名 `python-win`，是**一行级判定缺口**；`PyRuntime` 底层（定位/pip 安装/卸载/清单）对 win 布局已完备（`py_runtime.dart:50-94,193-226`），补上入口即对标。附带处理：pip 装卸后重启 worker 使新依赖生效。
- **编程调试 Workspace**：PC 端 py 档（Chaquopy）恒不可用属预期；**pybin 档（python.exe 直跑）已可用**，qjs/node/php 也全部可用——**本模块不需要开发**，仅在本设计落地后把检测文案收敛（§5.7）。

审核通过后按 §九分期实施：P0 = worker 全链（py-online 源跑通）；P1 = py-local 放开 + 依赖管理入口 + 文案收敛；P2 = 可选项。

---

## 一、现状盘点：PC 端能力缺失（代码依据）

### 1.1 移动端 py 源执行链（对齐基准）

一个 py 源从配置到调用的完整链路：

| 环节 | 位置 | 说明 |
|---|---|---|
| 源类型判定 | `site_service.dart:1065` | `final isPy = typeStr == '3' && api.contains('.py');` → `sourceType='py-online'`（:1095-1099） |
| 类型守卫 | `models/t4/t4.dart:86` | `isPy => sourceType == 'py-online' || 'py-local'` |
| 调用分叉 | `t4_client.dart:159,199,260,287,314,336,361-368` | home/category/detail/search/playRaw/action/ping 七处 `if (site.isPy) return py.xxx(...)` |
| 源客户端 | `py_plugin/py_spider_client.dart` | 协议映射 hipy.js 六方法 + proxy；home 5min / category 60s 结果缓存（`py_result_cache.dart`）；忙冷却、超时逐出自愈 |
| 源就绪 | `py_plugin/py_source_store.dart:378-429` | `ensureReady` → py-online 下载缓存 `py_cache/<sha256>.py` / py-local sdcard 指纹检测 → `PyPluginManager.loadSource(path)` 取 key |
| 引擎桥 | `py_plugin/py_plugin_manager.dart` | MethodChannel `com.dsplayer/py_plugin`（:23）；`call/loadSource/unloadSource/ping/execCode` 全部经 `_callRaw`（:369-405）+ `ensureBound`（:147-152）；方法级并发合并（:226-245） |
| 宿主原生 | `android/.../PyPluginBridge.kt` | bind/loadSource/call/execCode 分支（:109-186）；大响应 fd 二通道（:598-644）；NOT_BOUND 退避重绑由 Dart 侧承担 |
| AIDL 契约 | `android/app/src/main/aidl/.../IPySpiderService.aidl` | ping / loadSource(pfd) / call / unloadSource / setFsGuardMode / callBigFile / execCode |
| 插件宿主 | `plugin_python/.../PySpiderService.kt:45-163` | `Python.start(AndroidPlatform)`（Chaquopy 运行时初始化 ~1-2s，:19 注释）；loadSource sha256 落盘幂等（:109-146）；call 压 Binder 后台优先级（:148-163） |
| **Python 引擎** | `plugin_python/app/src/main/python/engine/manager.py` | **SpiderManager：实例 LRU（30 个）、init 30s 超时与 inflight 协调、并发 init 信号量 3、实例锁 10s 快返、idle 30min 清理、envelope 组装、T3 兼容桩**（常量 :55-60，主流程 :439-609） |

**关键事实（PC 方案的立足点）**：`manager.py` 是**纯标准库 Python**（import 清单 ：15-31 全为 hashlib/json/threading/importlib 等标准库，零 Chaquopy/Android 依赖；grep 证实不 import engine 内其它模块——http_pool/fs_guard 均零引用，自包含），文件头注释明示它移植自 drpy-node 的 `spider/py/core/t4_daemon.py`、**只砍掉了 socketserver/pickle 传输层**——即「把这套实例管理包成网络服务」在原上游本就是它的原始形态。把它放进 python-win 包由 CPython 跑，行为与移动端完全同构。

引擎目录结构与移植面（`find plugin_python/app/src/main/python -name '*.py'` 实测）：

| 文件 | 角色 | PC worker 处置 |
|---|---|---|
| `engine/manager.py` | SpiderManager 引擎本体 | **拷贝**（核心） |
| `engine/__init__.py` | 包标记 | **拷贝**（`from engine.manager import ...` 需要） |
| `engine/demo_source.py` | 内置零网络自测源（固定数据，ping/call 全链自测） | **拷贝**（P0 worker 冒烟材料） |
| `base/spider.py` | hipy 源基类（T3/T4 双环境，`_ENV` 检测） | **拷贝** |
| `base/htmlParser.py` | 源生态 HTML 解析器 | **拷贝**（源脚本 import 面） |
| `engine/fs_guard.py` | Android 写入守卫（Chaquopy 侧） | 不拷（PC 无此防线，manager 也不引用它） |
| `engine/smoke.py` | Chaquopy 打包冒烟（fs_guard 联动） | 不拷 |
| `engine/http_pool.py` | 独立 HTTP 连接池工具 | 不拷（manager 零引用） |

依赖面实测：`base/spider.py` import `requests/lxml/urllib3/Crypto(pycryptodome)`（:16-27）——python-win 预装清单全覆盖（urllib3 随 requests 传递安装）；其 Java 互操作 `from com.github.tvbox.osc.util import LOG, PyUtil` 在 try/except ImportError 保护内（:29-35），而 manager 的 `_create_spider` 每次先 `install_t3_stub()` 预注册桩（manager.py T3 桩段，纯 `sys.modules` 注入无 Java 依赖）→ import 命中桩、`_ENV='T3'` 走桩逻辑，**PC worker 行为与移动端完全一致，无需任何干预**。`base/` 无 `__init__.py`（namespace package，PEP 420）——移动端就靠它跑，拷贝保持原样即可。

### 1.2 PC 端缺失矩阵

| 维度 | Android | Windows 现状 | 依据 |
|---|---|---|---|
| py-online 源进列表 | 是 | **是**（无平台过滤） | `site_service.dart:1065`（解析无平台分支） |
| py-local 源扫描 | 是 | **否**（恒早退） | `site_service.dart:430` `if (!PlatformUtils.isAndroid) return;` |
| 引擎可用性 | 开关+安装+绑定 | **恒不可用** | `py_plugin_manager.dart:69` `if (!PlatformUtils.isAndroid) return false;` |
| 浏览/播放/搜索/收藏回跳/推送/MCP/网关代理 | Binder | **全部抛「Python 引擎绑定失败：MissingPluginException」**（无平台前置闸，错误在调用点爆） | `py_plugin_manager.dart:171,182-184`；调用面清单见 §1.4 |
| 检测页 | 走安装/开关闸 | 秒回 not_supported，文案引导 drpys 服务 | `site_checker.dart:350-352`（唯一有 PC 优雅分支的入口） |
| 插件中心 py 卡（Chaquopy APK 卡） | 已装即渲染 | 恒不渲染（合理，Android 专属卡） | `plugin_descriptor.dart:400-413` probe → `isInstalled()` 恒 false |
| 订阅直链导入（lang=hipy） | 落 sdcard 生效 | 无效（写死 Android 路径且 PC 不扫描） | `sub_link_import.dart:101-113` |
| 网关 do=py 代理 | 通 | 路由存在，最终仍打到 Binder → 502 | `local_gateway.dart:439-441,550-559` |

### 1.3 边界定稿的来历（本设计要修订它）

PC 不做 py 客户端执行是 **PC-PLUGIN-DESIGN §4.7 的边界定稿**（`docs/plugin/PC-PLUGIN-DESIGN.md:171-176`），原文否决理由是「**重实现**子进程版 spider 框架成本高且与『框架发展原则』相悖」——该判断的前提如今已失效：spider 框架**无需重实现**，`manager.py` 就是现成的纯标准库 Python（§1.1 关键事实），随 python-win 包分发即得，与「新机制定案后旧的即删」的框架发展原则同向。当时落下的代码锚点 `site_service.dart:426-428` 注释、`site_checker.dart:350-352` 文案与 python-win 包 desc（「hipy 客户端源仅 Android」）都应随本设计修订（§5.7、§十一）。

### 1.4 py 分叉的完整调用面（确认零改动红利）

`T4Client` 实例化点全部自动随 `site.isPy` 分叉进 py 通道（`home/home_controller/folder/category/vod/detail/search/site_manage/debug_automation/novel_download/site_checker/play_resolver(push agent)/mcp_tool_registry/music_controller/action` 等 20+ 处，`grep -rn "T4Client(" lib` 可复核）——这些调用点**没有任何一处需要感知引擎是 Binder 还是 HTTP worker**，分叉收敛在 `PyPluginManager` 一处即可全链生效。唯一绕过 `T4Client` 的直接消费是本地网关代理 `local_gateway.dart:550-559`（`PySpiderClient(site).proxyRaw`），同样经 `PyPluginManager.call`，自动随分叉生效。

---

## 二、python-win 运行时与 Workspace 现状

### 2.1 python-win 包现状（介质已就绪）

- 包元数据：`plugins/python-win/plugin.json`——`runtime: "binary-runtime"`，`binaries.win32 = bin/python.exe`，`pyRuntime` 段声明 `pythonBin/siteDir/shimFile/env(PYTHONPATH)`。
- 包内容（`plugins/python-win/build_zip_win.py`）：官方 **python-3.12.10-embed-amd64**（md5 校验 ：29-31）+ get-pip + **预装爬虫依赖** `requests lxml pycryptodome pyquery bs4 jsonpath json5 jinja2 cachetools`（:33-36，阿里源）；`python312._pth` 已追加 `Lib/site-packages` 并解开 `import site`（:38-47）→ **`sitecustomize.py` 自动加载**（注入 SSL_CERT_FILE 证书桥）；`bin/Scripts` exe 存根已剥（:112-115）。
- 安装落位：`%APPDATA%\com.dsplayer\plugins\python-win\`（`binary_plugin_manager.dart:42-45` + 扁平化 shim `pc_flat_support.dart:38-46`）。
- 运行时定位已双形态：`py_runtime.dart:50-94` `locate()` 经 `matchesRuntimeRole(name,'python')`（`binary_plugin_model.dart:174-175`，`name=='python' || name=='python-win'`）双形态互认；win 布局无 loader、`pythonCmd = [python.exe]` 直跑（:128-130）、env 仅 PYTHONPATH（:143-148）。
- **embeddable 无 tkinter 等桌面件，纯控制台引擎场景无缺口；`.pth` 已含 `.`（bin/ 根）→ 包内 `import engine.manager` 类布局天然可用（§5.9 材料落位依赖此点）。**

### 2.2 依赖管理：能力已具备，缺的只是入口

- 底层 `PyRuntime`（`py_runtime.dart`）对 win 布局**已完备**：已装包扫描 `dist-info/METADATA` 零进程开销（:161-184）；pip 安装 `[python.exe, -m, pip, install, --no-cache-dir, --index-url, <镜像>, <spec>]`（:211-225，spec 字符白名单 ：200）；按 RECORD 卸载（:233-248）；镜像三选（:39-43）；爬虫一键装清单与 Chaquopy 构建期清单同款（:26-36）。pip 通道走 `OneShotRunner`（`includeParentEnvironment: true`，`one_shot_runner.dart:60`），Windows 上系统 TEMP/网络/证书均无障碍。
- UI 弹层 `lib/pages/plugins/widgets/py_deps_sheet.dart` 跨平台（安装/一键爬虫装/卸载/镜像切换/终止在途 pip）。
- **缺口根因（一行级）**：入口按钮判定 `lib/pages/plugins/plugins_page.dart:2087` `if (info.name == PyRuntime.pluginName)`——`PyRuntime.pluginName == 'python'`（:19），PC win 包实体名是 `python-win`，精确匹配不命中 → PC 卡片无「依赖管理」按钮。修法：改 `BinaryPluginInfo.matchesRuntimeRole(info.name, PyRuntime.pluginName)`，Android/PC 双形态同时命中（§5.6）。
- 附带差异：pip 安装/卸载改的是磁盘 site-packages，**运行中的 worker 已 import 的模块不刷新**——装卸成功后须重启 worker（§5.6）。

### 2.3 编程调试 Workspace：PC 已可用，无需开发

- 运行时枚举 `PlaygroundRuntimeId { auto, qjs, node, php, py, pybin, sh }`（`playground_runtime.dart:22`）；可用性判定 ：45-73。
- PC 实况：qjs（qjs-win dll）/ node（nodejs-win）/ php（php-win）全部可用；**pybin 档 win 分支已实现**（`_pythonCommand()` :352-380，win32 返回 `[python.exe]` 直跑）；**py 档（Chaquopy）恒不可用**（`py_plugin_manager.dart:69`）→ auto 降级链 `py → pybin` 在 PC 自动落到 pybin（:80-95），未装运行时时给引导文案。
- 结论：**用户所说「编程调试界面 PC 端除 py 引擎（chaquopy）外其他都在、理论都能用」与代码一致**，本模块零改动；pybin 直跑已是最优编程调试通道（原生 argv、119ms 级冷启 vs cha ~2.2s，`docs/plugin/PLAYGROUND-DESIGN.md:170`），worker 的 execCode 通道仅作 P2 观察项（§七）。

---

## 三、方案选型

### 3.1 候选对比

| 方案 | 形态 | init 缓存 | 生命周期 | 结论 |
|---|---|---|---|---|
| A. 每次直跑 | 每调用 `python.exe xx.py`（OneShotRunner） | **无**——进程即弃，源重新 import+init，每次 1-3s 起 | 无进程管理 | **否决**（用户明确要求：必须复用 init 后缓存） |
| B. **常驻 HTTP worker** | `python.exe py_worker_server.py` 常驻，127.0.0.1，端口 57591 起自动探测递补，JSON over HTTP | **有**——manager.py 实例 LRU 常驻进程内存 | 复用/对齐 BinaryPluginManager 现成机制（探活/端口预检/SYSTEMROOT env/退出清理） | **选定** |
| C. stdio 行协议 worker | stdin/stdout JSON-RPC 常驻进程 | 有 | 需自建帧协议；源代码 `print()` 污染协议流（须帧化/重定向），调试观察性差 | 备选，否决 |

选 B 的决定性理由：

1. **引擎复用是逐字节的**：manager.py 本就源自带 socket 传输层的 t4_daemon.py（§1.1），套回传输层是「恢复原形」而非新造；C 方案的 stdio 反而要处理源 print 污染（移动端 Chaquopy 把源 print 进 logcat 不进 envelope，HTTP 方案里源 print 只进 worker stdout 日志流，与移动端观测行为一致）。
2. **无 1MB payload 天花板**：移动端 Binder 大响应要 fd 二通道（`PyPluginBridge.kt:598-644`）；HTTP body 无此限制，Dart 侧 bigFile 分支在 PC 路径自然不触发。
3. **基建全部现成**：`BinaryPluginManager.portBusy` 双栈端口预检（:584-602）、`probeHealth`（:462-492）、Windows env 白名单经验（SYSTEMROOT/TEMP/TMP，:361-371，mediaProxy-win 实锤）、退出清理 `stopAll`（:543-552）——worker 直接复用或对齐，mediaProxy-win 是同形态先例。
4. **同机部署无鉴权面**：worker 恒绑 127.0.0.1，无跨机暴露；loopback 不触发 Windows 防火墙弹窗。

### 3.2 性能设计（对用户点名的正面回答）

不做「每次 `python xx.py`」的冷执行（方案 A 否决理由）。方案 B 的性能账：

- **冷启动一次**：spawn python.exe（embeddable ~100ms 级）+ import 引擎（manager.py 纯 py，<100ms）+ 首轮探活 500ms + 端口收养扫描/逐口探测（毫秒级，loopback 连接拒绝即时返回）→ **端到端 ~0.5-1s，仅在进程不在时发生一次**；此后每次调用是 loopback HTTP（~1-5ms 开销）+ 源逻辑本身。
- **init 缓存**：worker 进程内跑 manager.py，源实例 LRU 30 个、idle 30min 清理、并发 init 信号量 3、实例锁 10s 快返（常量 `manager.py:55-60`）——**与移动端逐字节同语义**，「init 过下次带缓存调用」天然成立。
- **Dart 侧三层缓存原样生效**：`PyResultCache`（home 5min/category 60s）、`_methodInflight` 方法级并发合并（`py_plugin_manager.dart:226-245`）、引擎忙冷却 5s（:31-36）——分叉不动这些层，PC 免费获得全部防雪崩语义。
- **探活不逐调用做**：`ensureStarted` 进程内状态标志 + 单飞，仅 HTTP 连接失败时才重新探测/重启（§5.4）。
- 内存账：embeddable CPython 常驻 ~20-50MB + 源实例——桌面场景可接受；worker 可选 idle 自杀（P2，§七）。

---

## 四、总体架构

### 4.1 架构与调用链

```
T4Client / PySpiderClient / 本地网关 do=py        （零改动）
        │ ensureReady / call / proxyRaw
        ▼
PySourceStore ──► PyPluginManager                 （唯一分叉点，§5.3）
        │                     ▲
        │ Android             │ Windows（新增）
        ▼                     ▼
  MethodChannel          PyWorkerClient（HTTP 适配，§5.2）
        │                     │ 127.0.0.1:57591
        ▼                     ▼
  PyPluginBridge.kt     python.exe py_worker_server.py（python-win 包内，§5.1）
        │                     │
        ▼                     ▼
  PySpiderService.kt    engine.manager（manager.py，同一份代码）
        ▼                     ▼
     manager.py ◄─────────同源复用（构建期从 plugin_python 拷入，§5.9）
```

### 4.2 分叉点收敛原则

`PyPluginManager` 是全仓唯一感知「Binder vs worker」的类（§1.4 调用面论证；类内四处分叉见 §5.3）。对外契约不变：`isInstalled / ping / loadSource / call / unloadSource / execCode / stopExec` 签名与语义（含异常类型 `PyPluginException`）保持，PC 行为由内部分叉实现。**禁止**在 T4Client/页面/网关层再写任何 `Platform.isWindows && isPy` 分支。

---

## 五、详细设计

### 5.1 worker 进程（Python 侧，python-win 包内新增）

新文件 `bin/py_worker_server.py`（本仓维护，随 `installFromEntries` 整包解压落位，`binary_plugin_manager.dart:156-241`）：

- **位置铁律：必须放 `bin/` 根下与 `engine/`/`base/` 平级，禁止建子目录**。原因：`python <script>` 的 `sys.path[0]` = **脚本所在目录**——放 `bin/` 根下时 sys.path[0] = bin/ → `from engine.manager import call` / `import base` 直接可用；放 `bin/py_worker/` 子目录则 sys.path[0] = 该子目录，`import engine` 立即 ModuleNotFoundError（P0 首跑必挂坑）。双保险：脚本开头一行 `sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))`。
- **embeddable `_pth` 隔离模式忽略 `PYTHONPATH`**：`python312._pth` 存在时 CPython 走隔离路径语义，环境变量 PYTHONPATH 不参与 sys.path——spawn 侧**不需要也不应该**传 PYTHONPATH（§5.2 同步修正）。包内路径全靠 `_pth` 既有三行：`python312.zip` / `.`（**exe 相对路径** = bin/，即 engine/base 所在层） / `Lib/site-packages`（pip 装的包）+ `import site`——已由 build 脚本配好（`build_zip_win.py` PTH_LINES :38-47），worker 零配置可用。
- `ThreadingHTTPServer(('127.0.0.1', port), Handler)`（`daemon_threads = True`），端口参数 `--port` **必传**（由 Dart 侧探测选定后传入，worker 不自行选口——Dart 必须先知道端口才能探活与调用，见 §5.2）。
- 路由（协议见 §六）：`GET /ping`、`POST /load_source`、`POST /call`、`POST /unload_source`；全部 JSON in/out，body 即 envelope（manager 模块级函数返回的 JSON 串**原样**作为响应体，不做二次包装——Dart 侧 `_parseJson` 通道零适配）。
- **模块级函数直接复用**（实测签名，manager.py）：
  - `/call` → `call(path, method_name, env, args_json)`（:763，docstring 实锤「script_key 即 script_path」——Kotlin 层 `sourceFileOf(key)` 先做 key→path 转换再传入，worker 同款）；
  - `/ping` → `ping()`（:824，返回 `{"success":true,"python":"3.12.x","engine":"1.1.4"}`——engine 版本号硬编码在 manager.py，随插件版本同步维护）；
  - `/unload_source` → `evict_script(path)`（:834，按脚本路径逐出实例）+ 删落盘文件。
- **`/load_source` 是 worker 唯一要自写的引擎逻辑**（对齐 `PySpiderService.kt` Kotlin 层 :112-140 的等价物）：读文件 bytes → sha256 → magic 嗓探定形态（ELF 头 `7F 45 4C 46` → `.so`；CPython 3.12 pyc magic `CB 0D 0D 0A` → `.pyc`；其余 `.py`）→ **临时文件 + rename 原子落盘**到 `<插件dir>/py_worker_sources/<sha><ext>`（幂等：目标已存在不重写）→ 返回 key；`sourceFileOf` 同款三形态查找（`.so > .pyc > .py`，PySpiderService.kt:228-234）。
- 引擎装载：`from engine.manager import call, ping, evict_script, get_manager`；manager 模块级单例 `get_manager()`（:745）。
- 生命周期：`/ping` 与每次请求刷新 `last_active`；**不做** idle 自杀（P2 可选）；未捕获异常落 stderr（被 Dart 侧日志环缓冲收集），单请求异常不影响进程。启动即写 stdout banner（`[py_worker] ready 127.0.0.1:<port> engine=1.1.4`）——Dart 侧探活失败时排障依据（对齐 mediaProxy banner 经验）。
- `Process.setThreadPriority(BACKGROUND)`（PySpiderService.kt:154 的 Android 压权）在 PC 无对应概念，不对齐。

骨架（开工基准，约 90 行）：

```python
#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""DsPlayer PC 端 py 源执行 worker（docs/plugin/PC-PY-EXEC-DESIGN.md §5.1）。
常驻 127.0.0.1，复用 engine.manager（与移动端 Chaquopy 插件同一份代码）。"""
import argparse, hashlib, json, os, sys, tempfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))  # bin/（engine/base 所在层）
from engine.manager import call as mgr_call, ping as mgr_ping, evict_script  # noqa: E402

SOURCES_DIR = Path(__file__).resolve().parent.parent / 'py_worker_sources'

def _sniff_ext(head: bytes) -> str:
    if head[:4] == b'\x7fELF': return '.so'
    if head[:4] == b'\xcb\r\r\n': return '.pyc'   # CPython 3.12 magic
    return '.py'

def load_source(path: str) -> dict:
    data = Path(path).read_bytes()                    # Dart 侧传本机绝对路径
    if not data: return {'success': False, 'error': 'empty source file'}
    key = hashlib.sha256(data).hexdigest()
    dst = SOURCES_DIR / f'{key}{_sniff_ext(data[:4])}'
    if not dst.exists():
        SOURCES_DIR.mkdir(parents=True, exist_ok=True)
        tmp = dst.with_suffix(dst.suffix + '.tmp')    # 原子落盘：tmp + rename
        tmp.write_bytes(data)
        os.replace(tmp, dst)
    return {'success': True, 'key': key}

def source_file_of(key: str):
    for ext in ('.so', '.pyc', '.py'):
        f = SOURCES_DIR / f'{key}{ext}'
        if f.exists(): return f
    return None

def unload_source(key: str) -> dict:
    f = source_file_of(key)
    evicted = evict_script(str(f)) if f else 0        # 实例逐出（manager.py:834）
    if f: f.unlink()
    return {'success': True, 'evicted': evicted}
# Handler：/ping → mgr_ping()；/load_source → load_source(body.path)；
# /call → source_file_of(body.key) 转 path 后 mgr_call(path, method, env, args)
#         （key 未命中 → {"success":false,"error":"unknown key (source not loaded)"}，
#          与 PySpiderService.kt:151-152 同文案——PySpiderClient 的 unknown-key
#          自愈按此串判定）；/unload_source → unload_source(body.key)。
# main：argparse --port 必传 → ThreadingHTTPServer(('127.0.0.1', port)) + banner。
```

### 5.2 PyWorkerClient（Dart 侧，新文件 `lib/services/py_plugin/py_worker_client.dart`）

Windows 专用通道，`abstract final class`，静态方法与 `PyPluginManager` 的内部需要一一对应：

- `ensureStarted()`（单飞 `_starting` future）：状态标志 `_running` 为真直接返回；前置开关检查（任一关即抛对应文案，与 Android 的 `ensureBound` 开关语义对齐）：`Pref.pyPluginEnabled`（引擎总开关，沿用同一 Pref）与 `Pref.binaryPluginEnabled('<python-win 实体名>')`（插件卡开关——对齐 `autoStartAll` 的消费口径 `binary_plugin_manager.dart:558`，用户在 python-win 卡上关闭插件则 worker 不应启动）。通过后 `PyRuntime.locate()` 拿 `pythonCmd`（null → 抛「未安装 Python 运行时插件（python-win）」）→ **端口段两步走**（2026-10-10 评审定稿，端口灵活化）：
  - **候选段**：`57591..57610`（20 个，与 5757 drpys / 5758 PyT4 / 9978 网关 / 57574 mediaProxy 错开起步）。
  - **步骤 1 收养扫描（先于一切 spawn，严格单实例）**：对候选段逐个 `GET http://127.0.0.1:<port>/ping`——连接成功且响应含 worker 标识（`"role":"dsplayer-py-worker"`）→ **收养该端口**（`_activePort=<port>`，`_running=true`，不 spawn）。必须**先扫全段再 spawn**而不能「找到第一个空闲口就起」：否则残留 worker 在段内后段（如 57593）、前段端口空闲时（57591/57592）会直接 spawn 出双 worker 泄漏。逐口 ping 的成本可忽略（无监听端口 loopback RST 即拒，<1ms/个；仅收养命中才有 HTTP 往返），且只在冷启动/崩溃重启时发生。
  - **步骤 2 选口 spawn**：收养无命中 → 从 57591 起逐个 `ServerSocket.bind(InternetAddress.loopbackIPv4, port)` 试探（成功立即 close 释放），选**第一个 bind 成功的空闲口**。**不用 `BinaryPluginManager.portBusy`**：它是双栈（v4+v6）语义、回答「是否被占」，而 worker 恒绑 v4 loopback——v6 被占不影响 worker，精确模拟 worker 绑定行为的 v4 bind 试探才能不误跳可用口。全段 bind 全失败（极端）→ 抛「57591~57610 端口段均被占用，请释放后重试」。
  - spawn：`Process.start(pythonCmd.first, [workerPath, '--port', '<选定端口>'], workingDirectory: 插件 dir, includeParentEnvironment: true)`——**端口由 Dart 侧选定后经参数传入，worker 不自行选口**（Dart 必须先知道端口才能探活与调用；worker 侧 `--port` 必传）。**不传 PYTHONPATH**：embeddable `_pth` 隔离模式忽略它（§5.1），包内路径已由 `_pth` 三行配好；传了也无害但属误导性死代码，不留。Windows 下父环境继承是安全的（OneShotRunner 同款，`one_shot_runner.dart:60`；`SYSTEMROOT` 白名单问题只存在于 `includeParentEnvironment:false` 的 BinaryPluginManager 通道，此处不适用）。
  - 探活：复用 `BinaryPluginManager.probeHealth(type:'http', path:'/ping', port: _activePort)`（:462-492）6 轮节奏（首轮 500ms），超时 → kill + 抛错。bind 试探到 worker 实际绑定之间存在极小的竞抢窗口（TOCTOU），**不在 spawn 内做换口重试**（YAGNI）：报错后调用方重入 `ensureStarted` 自然重新扫描换口。
  - 成功 → 采集 `/ping` 的版本信息缓存（供检测页/卡片展示）。
  - stdout/stderr：`transform(LineSplitter)` 进内存环形缓冲（≤500 行，对齐 `BinaryPluginManager.logsOf` 形态），供 `logsOf()` 诊断导出；banner 打实际端口（排障依据）。
  - 端口不持久化：每次 ensureStarted 从段头扫描即可（毫秒级），残留 worker 靠收养扫描自然归位，无状态可漂移。
- `callRaw(String method, Map args) → Future<String>`：HTTP POST，返回 body 字符串（envelope JSON）。**连接失败（SocketException/连接拒绝）→ 单飞重启 worker 一次 → 重试该请求一次 → 仍失败抛 `PyPluginException`**（对齐 `_callRaw` 的 NOT_BOUND 重试语义，`py_plugin_manager.dart:369-405`）；单请求超时沿用调用方已有的 30s/60s `.timeout`（`py_spider_client.dart:53-55`），HTTP client 本身不再叠超时。
- `loadSource(path)` / `unloadSource(key)` / `ping()` / `restart()`（kill 进程 + 复位状态；pip 装卸后调用，§5.6）。
- app 退出清理：挂 `shell_page.dart:455-456` 退出清算（`BinaryPluginManager.stopAll` 同批）与 `debug_automation.dart:1408-1409`（exit action）两处，调用 `PyWorkerClient.shutdown()`（kill 常驻进程）；窗口直关 X 等未走清算的路径靠下次启动的收养扫描兜底（残留 worker 被 ping 收养，不泄漏不双开）。

### 5.3 PyPluginManager 平台分叉（改动核心，diff 最小化）

`lib/services/py_plugin/py_plugin_manager.dart` 四处分叉（1/2 为主干，3/4 为 P0/P1 各需一处）：

1. `_callRaw`（:369）：入口加平台分叉——`PlatformUtils.isWindows` 时走 `PyWorkerClient.callRaw(method, args)`（含其内置的重启重试），Android 原逻辑不动。返回值仍是 envelope JSON 字符串 → `_parseJson`（:407）与 bigFile 分支（:262-270）**零改动**（HTTP 路径 envelope 直返，`bigFile` 键不存在自然跳过）。经 `_callRaw` 的方法全部自动分叉：`ping / loadSource / call / unloadSource / setFsGuardMode / execCode`。
2. `ensureBound`（:147）：Windows 分支替换为「`Pref.pyPluginEnabled` 开关检查（两项，见 §5.2）+ `PyWorkerClient.ensureStarted()`」；`_bound` 标志在 PC 由 worker 状态映射。
3. `isInstalled()`（:68）：Windows 分支返回 `PyRuntime.locate() != null`（语义：python-win 在装即「引擎已安装」，插件卡/检测页判定随之正确）；版本信息 `_version/_pluginVersion/_componentVersion` 用 worker `/ping` 的 `python/engine` 字段填充（`_componentVersion` = CPython 版本、`_pluginVersion` = engine 版本，对齐 Android 侧 `queryPyPlugin` 的字段语义）。
4. `hasStoragePermission()`（:106）：Windows 分支直接返回 `true`（PC 无 Android 存储权限概念；唯一消费点 `syncPyLocalSources`（`site_service.dart:432`）在 P1 放开 PC 扫描后需要它放行——分叉落在本类内维持分叉点收敛，禁止在 site_service 调用点写平台判断）。

**不经 `_callRaw`、直接 `_channel.invokeMethod` 的方法处置清单**（消费面逐个查证过）：

| 方法 | PC 行为 | 处置 |
|---|---|---|
| `hostImportance()` | 内部 catch 恒 -1（:203-209） | 不处理（唯一消费点 `debug_automation.dart:319` 诊断通道，-1 无害） |
| `stopExec()` | 走 unbind channel | 不处理（仅 Workspace py 档调用 `workspace_controller.dart:460-461`，PC 上 py 档不可用不可达） |
| `ensureStoragePermission` / `needsFolderAccess` / `openPluginAllFilesAccess` / `openAppDetailsSettings` / `requestUninstallApk` | Android 卡片动作 | 不处理（PC 不渲染 Chaquopy 卡，入口不可达；内部 catch 兜底） |
| `bind` / `unbind` / `wake` / `queryPyPlugin` | 仅 Android 分叉路径调用 | PC 分叉不经过，天然隔离 |

其余不动：`call` 的方法级合并、忙冷却、`PyExecResult`、`decodeEnvelope`、全部上层（`PySpiderClient/PySourceStore/PyResultCache/网关`）。

`execCode`（:296）Windows 分支：worker 若实现 `/exec`（§六可选路由）则透传；否则保持现状（PC Workspace 走 pybin，不需要它）。

**`unknown key` 自愈链的文案依赖**：`PySpiderClient._invoke` 按错误文案 `"unknown key"` 判定引擎丢实例（`py_spider_client.dart:59`，触发 `markSessionUnloaded` 清会话重灌）——worker 的 `/call` 在 key 未命中时**必须返回同款文案** `unknown key (source not loaded)`（对齐 `PySpiderService.kt:151-152`），否则 PC 丢失整条自愈链。已写入 §5.1 骨架注释。

### 5.4 生命周期、自愈与失效链

| 场景 | 行为 | 对齐的既有机制 |
|---|---|---|
| worker 进程崩溃 | HTTP 连接失败 → ensureStarted 重启一次 → 重试一次 → 抛 `PyPluginException` | `_callRaw` NOT_BOUND 退避重试（`py_plugin_manager.dart:383-397`） |
| 源死循环/卡死 | 调用方 30s 超时 → `markEngineBusy` + `evictInstanceOnce`（unload 清实例）；**连续 2 次超时同一 worker → `PyWorkerClient.restart()` 杀进程重建**（worker 版杀手锏，比 Android 重启 Binder 服务更便宜） | `py_spider_client.dart:34-38` 忙冷却 + `py_source_store.dart:465-485` 逐出单飞 |
| 引擎重启后源实例丢失 | call 报 unknown key → `markSessionUnloaded()` 清会话 → 下次 ensureReady 重灌 | `py_source_store.dart:383-387`（unknown key 驱动，已存在） |
| 源脚本更新 | py-online `checkUpdate` 换 sha → 新 key loadSource；py-local mtime+size 指纹变化 → 重装载 | `py_source_store.dart:584-610 / 389-406`（已存在） |
| pip 装卸依赖 | 成功后 `PyWorkerClient.restart()`（已 import 的旧模块随进程淘汰） | 新增，见 §5.6 |
| worker 残留进程 | 启动时端口段收养扫描（§5.2 步骤 1），命中即复用不双开 | PortReaper「收养先于 reap」口径 |

### 5.5 py-local 源 PC 放开

1. **目录**：`PySourceStore.localDirPath`（`py_source_store.dart:33`，现为 `static const '/storage/emulated/0/dsplayer/spider/hipy'`）改为 `static String get localDirPath` 平台分叉——Windows 返回 `<appSupport>/sdcard/dsplayer/spider/hipy`。**与 qjs/dr3 的既有实现严格同构**（`qjs_source_store.dart:24`、`drpy3_source_store.dart:28` 同款 `<appSupport>/sdcard/dsplayer/spider/<族>`；Android 侧 sdcard 公共区 = 桌面 `<appSupport>/sdcard/` 模拟根，`service_manager.dart:812`）。该目录与 `LocalGateway._initDesktopRoots` 的 `fileProxyRoot = '<appSupport>/sdcard/dsplayer/'` 同根（`local_gateway.dart:168-182`），file:// 语义自洽。注意 PC-PLUGIN-DESIGN §4.7 表格里写的 `<appSupport>/dsplayer/...`（无 `sdcard` 段）是**实现前旧口径**，修订 §4.7 时一并勘正（§十一）。引用点（`localSourcePath` :71-88、`syncPyLocalSources` 的 scanRoot、`pruneMissingLocalSites`）语法不变。
2. **扫描门**：`site_service.dart:430` `if (!PlatformUtils.isAndroid) return;` → PC 放开；紧随的 `PyPluginManager.hasStoragePermission()`（:432）由 §5.3-4 的平台分叉在 PC 返回 true 放行（分叉落在 PyPluginManager 内，本处零改动）。调用点 `site_service.dart:192,915` 在启动/配置刷新链上，放开后 PC 启动自动扫描入库；`py_sources_page.dart:108,209` 的手动刷新亦自动生效（该页面无全局 Android 门——:101 的 isAndroid 只是 resumed 时重扫优化，PC 跳过无害；入口在我的页菜单 `profile_page.dart:76`，无平台过滤，PC 可达）。
3. **`.so` 形态例外（定案：PC 扫描直接跳过 .so，不留禁用态）**：Android 的 `.so` 源（ARM ELF）在 PC 架构不兼容永不可执行——`scanLocalSources`（`py_source_store.dart:185-209`）在 PC 跳过 `.so` 后缀（不入库，最小改）；`.pyc` 是 CPython 3.12 字节码（magic 与包内 3.12.10 同系）跨平台可用，保留。配套：`localSourcePath` 的三形态查找循环（:75）PC 不必改——`.so` 未入库则永远查不到，行为自洽。
4. **订阅直链导入**：`sub_link_import.dart` 的 `dirOf`（:100-108）default 分支写死 `/sdcard/dsplayer/spider/$lang` → py/hipy 分支 PC 改用 `PySourceStore.localDirPath`。**危害实证**：写入点 :83-84 `f.parent.createSync(recursive: true)` + `writeAsBytesSync` 在 Windows 上会把 `/sdcard/...` 解释为**当前盘符根**（如 `C:\sdcard\dsplayer\spider\hipy\`）且 recursive create 真会建成功——文件静默写错位置、PC 扫描目录里永远看不到，比报错更隐蔽。其余 lang（json/jx/ds/dr2/dr3）的桌面化属 PC-PLUGIN-DESIGN §4.7 既定范围，本设计只动 hipy/py，不扩散。
5. **外部「打开方式」导入**（`py_incoming_service.dart` intent 通道）：Android 专属机制，PC 无对应入口，**不做**——PC 用户经资源管理把 .py 拷进上述目录（资源管理树已可视化该目录）、或订阅直链、或 py 源管理页内引导。
6. **大载荷槽**：`py_source_store.dart:132` `Platform.isAndroid ? PyProxySlot.dir : ''` → PC 放开用 `PyProxySlot.dir`（桌面值已在 `LocalGateway._initDesktopRoots` 就位，`local_gateway.dart:176`）；worker 同机读写槽文件 + `file://` 引用由网关消费，链路与 Android 同构。

### 5.6 依赖管理入口修复（对标移动端）

1. `plugins_page.dart:2087`：`if (info.name == PyRuntime.pluginName)` → `if (BinaryPluginInfo.matchesRuntimeRole(info.name, PyRuntime.pluginName))`——Android `python` 卡与 PC `python-win` 卡同时命中，零行为回归。
2. `py_deps_sheet` 装卸成功回调处追加 `PyWorkerClient.restart()`（未运行则 no-op）。已查证（2026-10-10）：该弹层**无平台分支、无 musl 专属 UI 文案**（唯一 musl 提及是 :122 的代码注释），Windows 直接可用，零文案改动。
3. 检视 `py_deps_sheet` 在 Windows 的完整可用性（`PyRuntime.pipInstall` win 分支 :204-209 走系统 TEMP、OneShotRunner 环境继承 ：60）——预期零改动，验收时过一遍即可。

### 5.7 可用性闸与文案收敛

1. 检测页：`site_checker.dart:350-352` PC 分支改——不再秒回「仅 Android」，改为探测 `PyRuntime.locate()`：未装 →「未安装 Python 运行时插件（python-win），请到插件中心安装」；已装 → 放行走后续真实检测步骤。
2. `site_service.dart:426-428` 注释（「桌面不放开」）与 `plugin_descriptor.dart` 内 PC 边界注释同步改写为本设计口径。
3. python-win 包 `plugin.json` 的 desc（现文案「hipy 客户端源仅 Android，PC 请经 drpys 服务源使用 py 源」）随包升版更新为「PC 端 hipy/py 源本地执行引擎」。
4. **PC 的 Chaquopy 卡不渲染保持不变**（`plugin_descriptor.dart:400-413`）——那是 Android APK 卡，与 python-win 卡（binary-runtime 卡，已有）是两回事，勿混淆。
5. drpys 服务端用法（`service_model.dart:434` PyT4-demo 预设）**继续保留**，与本设计互补：worker 解决「客户端本地源」，drpys 解决「服务端聚合」。

### 5.8 本地网关代理

零改动（论证）：`local_gateway.dart:439-441` 的 `do=py` 分支 → `_callPyProxy`（:550-559）→ `PySpiderClient(site).proxyRaw(...)` → `PyPluginManager.call` → 分叉后自动走 worker；`envFor` 注入的 `proxyUrl/requestHost/mediaProxyUrl` 在 PC 由 `LocalGatewayPort` 正常产出（网关 PC 已运行）。仅 §5.5-6 的 slotDir 门需要放开。

### 5.9 包构建与材料同步

`plugins/python-win/build_zip_win.py` 扩展：

1. 新增拷贝段：从 `plugin_python/app/src/main/python/` 拷入 zip 的 `bin/` 下——`engine/manager.py`、`engine/__init__.py`、`engine/demo_source.py`（冒烟自测源）、`base/spider.py`、`base/htmlParser.py` 共 5 文件（§5.1 表格定案；**不拷** fs_guard.py/smoke.py/http_pool.py，`__pycache__` 恒排除）；拷贝后打印各文件 md5（构建日志可对账，防双源漂移）。**拷贝源是构建期单一事实源，禁止在 python-win 目录手抄副本**。
2. 新增 `bin/py_worker_server.py`（本仓维护，非拷贝件；位置铁律见 §5.1）。
3. 包内自检段（现有 :126-133）追加：`import engine.manager` + `get_manager()` 可实例化 + `load_source(demo_source.py)` → `call(key,'home',...)[1]` 返回固定 JSON 的全链 smoke（demo_source 是零网络自测源，离线可跑）。
4. **版本口径**：manager.py 内容随 plugin_python 演进，python-win 包升版时重新拷贝；worker `/ping` 的 `engine` 字段即 manager.py 硬编码引擎版本（"1.1.4"），`python` 字段为 CPython 版本——与移动端插件 pluginVersion 双处同步口径并行，python-win 自身版本号独立递增。
5. 上架三处同步（市场条目 / README / 本体文档）按插件发布惯例走（§十一）。

---

## 六、协议定义（worker HTTP API）

恒 `127.0.0.1`；端口**运行期动态**——候选段 57591~57610 探测递补（§5.2），对调用方透明（`PyWorkerClient._activePort` 统一持有，所有调用经它拼 URL）；请求/响应 body 均为 UTF-8 JSON；envelope 形态与移动端 AIDL 完全一致（`{"success":true,"result":...}` / `{"success":false,"error":...,"traceback":...}`，由 manager._wrap_resp 产出，Dart 侧 `_parseJson/decodeResult` 原样消费）。

| 路由 | 请求 | 响应 |
|---|---|---|
| `GET /ping` | — | `{"success":true,"role":"dsplayer-py-worker","python":"3.12.10","engine":"<manager引擎版本>","engine_md5":"<bin/engine/manager.py 指纹>"}`（engine_md5 供收养版本检查：插件升级后残留旧 worker 指纹不匹配即不收养，1.1.5 实施补） |
| `POST /load_source` | `{"path":"<本机绝对路径>"}` | `{"success":true,"key":"<sha256>"}` / `{"success":false,"error":"..."}` |
| `POST /call` | `{"key":"...","method":"home\|homeVod\|category\|detail\|search\|play\|proxy\|action\|init","env":"<env JSON 串>","args":"<args JSON 串>"}` | envelope JSON 串**原样**（manager.call 返回值直通） |
| `POST /unload_source` | `{"key":"..."}` | `{"success":true,"evicted":<逐出实例数>}`（对齐 `PySpiderService.kt` unloadSource 回包） |
| `POST /exec`（P2 可选） | `{"fileName":"...","code":"...","workDir":"..."}` | envelope（对齐 `manager.exec_code` :780-822） |

错误语义：worker 内部异常返回 `{"success":false,"error":...}`（HTTP 200，envelope 内表达）；进程级故障表现为连接失败，由 Dart 侧重启重试（§5.4）。`method` 值域即 `METHOD_MAP` 键集（`manager.py:143-153`），Dart 侧已按此传参，无需映射。

---

## 七、边界：本设计不做的事

- **不改 manager.py / PySpiderService.kt / AIDL**：移动端引擎零触碰；PC 需要的适配全部在 worker server 与 Dart 分叉层。
- **不做 Workspace py 档 PC 化**：pybin 已覆盖（§2.3）；worker `/exec` 仅留协议口子，是否接线看 P2 评估。
- **不做 worker idle 自杀 / 多 worker 池**：桌面单实例足够（manager 内部并发已足够，聚合搜索并发限 2 在调用方 `search_controller.dart:231`）；idle 自杀列为 P2 观察项。
- **不做端口用户配置 UI**：端口段 57591~57610 自动探测递补已覆盖冲突场景（2026-10-10 评审定稿：固定端口被占即废，改灵活探测），配置项无必要。
- **不做外部 intent 导入 PC 版**（§5.5-5）；不做 `.so` 源 PC 适配（架构不兼容，标禁用即可）。
- **不动 drpys 服务端链路**（PyT4-demo 预设、PYTHON_PATH 注入）。

## 八、风险与对策

| 风险 | 对策 |
|---|---|
| manager.py 存在未发现的 Chaquopy 隐含假设 | 包构建自检（import + get_manager smoke，§5.9-3）+ P0 冒烟源全六方法过一遍；适配只落在 worker 层 |
| 源脚本死循环占死 worker 线程 | ThreadingHTTPServer 多线程 + 实例锁 10s 快返（manager 既有）；连续超时 → 重启 worker（§5.4），比 Android 通道更强的恢复手段 |
| 端口被第三方占用 | 57591 起逐口自动探测递补（§5.2），极端全段占用才报错；loopback 绑定不触发防火墙弹窗 |
| 双 worker 并存（spawn 前漏检残留） | ensureStarted 先做全段收养扫描、再选口 spawn（§5.2 步骤 1/2 分离），单实例语义严格 |
| 双源漂移（manager.py 手抄副本） | 构建期单一拷贝源 + md5 对账（§5.9），设计明令禁止手抄 |
| worker 残留进程泄漏 | 退出挂 stopAll 同批清理 + 收养兜底 + idle 自杀（P2）；stdout banner 可辨认归属 |
| pip 装卸与运行中 worker 不一致 | 装卸成功强制重启（§5.6） |
| 用户误装 Android 版 python 插件 zip 到 PC | `installFromEntries` 平台魔数校验（win32=PE，`binary_plugin_model.dart:264-272`）本就拒绝；文案可见 |

## 九、实施分期（步骤化任务清单——长任务 agent 按序执行）

每步标注改动文件与验收标准；步骤间有依赖的按序，无依赖的可并行。每完成一步跑 `tools/dev.ps1 verify`（改动面测试），每期收尾过 `flutter analyze` 零问题。

### P0 · worker 全链（py-online 源跑通）

| # | 任务 | 改动 | 验收 |
|---|---|---|---|
| 0-1 | worker 脚本 | 新建 `plugins/python-win/py_worker_server.py`（§5.1 骨架；暂放包源目录，构建时拷入 zip 的 `bin/`——或直接维护在 `plugins/python-win/bin_templates/`，实施时按 build 脚本结构定，原则：脚本源文件进 git，zip 内副本是构建产物） | 本机 `python py_worker_server.py --port 57591` 起服务，curl `/ping` 返回 role/engine；`/load_source`+`/call` 用 `demo_source.py` 全链通 |
| 0-2 | 构建脚本扩展 | `plugins/python-win/build_zip_win.py`：拷贝段（§5.9 五文件清单）+ server.py 拷入 + 自检段追加 | `python build_zip_win.py --ver 1.1.0` 出包，自检全绿；zip 内 `bin/` 布局与 §5.1 位置铁律一致 |
| 0-3 | 出包上架 | `pack/dist/python-win-1.1.0.zip` → 市场仓（拷包/改 market.json 版本+size+url+md5+changelog/README 条目表/刷 updatedAt）→ md5 三处对账 + 拉远端 raw 复核 | 市场显示 1.1.0，PC 端市场可装 |
| 0-4 | Dart worker 客户端 | 新建 `lib/services/py_plugin/py_worker_client.dart`（§5.2：ensureStarted 两步端口法/callRaw 重启重试/shutdown/logsOf）；新建 `test/py_worker_client_test.dart`（HttpServer 桩三态：占用跳过/残留收养/全段报错 + 重启重试状态机） | `flutter test --no-pub test/py_worker_client_test.dart` 绿 |
| 0-5 | PyPluginManager 分叉 | `py_plugin_manager.dart` §5.3 的 1/2/3 三处（`_callRaw`/`ensureBound`/`isInstalled`；4 的 hasStoragePermission 留 P1） | analyze 零问题；Android 路径零回归（verify 含 py 相关测试） |
| 0-6 | 退出清理挂载 | `shell_page.dart:455` 旁 + `debug_automation.dart:1408` 旁各加 `PyWorkerClient.shutdown()`（Windows 条件内） | analyze 零问题 |
| 0-7 | **端到端验收** | — | Windows 开发机装 python-win 1.1.0：配 py-online 源（红果漫剧 hipy 类）→ 首页/详情/播放/搜索全通；二次进入毫秒级（init 缓存生效）；`action dump` 无异常；杀 worker 进程后再调用自动恢复（重启重试链）；网关 `do=py` 代理路径（影图系源图床）出图 |

### P1 · py-local 放开 + 依赖管理对标

| # | 任务 | 改动 | 验收 |
|---|---|---|---|
| 1-1 | 目录分叉 | `py_source_store.dart:33` const→getter（§5.5-1 路径口径） | analyze；`localDirPath` 平台分叉单测（如有 store 测试基座则加断言） |
| 1-2 | 扫描门放开 | `site_service.dart:430` 放开 + `py_plugin_manager.dart` §5.3-4 hasStoragePermission 分叉 + `scanLocalSources` PC 跳过 .so（§5.5-3） | `.py` 拷进 `%APPDATA%\com.dsplayer\sdcard\dsplayer\spider\hipy\` → 启动/进 py 源管理页即入库可播；`.so` 文件不出现 |
| 1-3 | 订阅导入修正 | `sub_link_import.dart` dirOf 的 py/hipy 分支 PC 用 localDirPath（§5.5-4） | PC 订阅导入 hipy 直链落对目录并被扫描；`C:\sdcard\` 不再被创建 |
| 1-4 | 槽门放开 | `py_source_store.dart:132` slotDir PC 分支（§5.5-6） | 影图系大图源 PC 出图（>64KB proxy 体走槽文件） |
| 1-5 | 依赖管理入口 | `plugins_page.dart:2087` 改 `matchesRuntimeRole`；`py_deps_sheet` 装卸成功回调加 `PyWorkerClient.restart()`（§5.6） | python-win 卡出现「依赖管理」；pip 装 `httpx` → worker 重启后源内 `import httpx` 可用；卸载同理 |
| 1-6 | 可用性闸与文案 | `site_checker.dart:350-352` PC 分支改探测 locate()（§5.7-1） | 检测页：未装 python-win 显示引导文案；已装则走真实检测 |
| 1-7 | 文档与包文案 | PC-PLUGIN-DESIGN §4.7 勘误+口径修订（含 `<appSupport>/dsplayer/` 旧口径→`sdcard` 段勘正）；`site_service.dart:426-428` 注释；python-win `plugin.json` desc 随下次包版本更新；本文档状态推进 `部分实施（P1 已完成，P2 未做）`；`docs/README.md` 地图登记本设计 | `tools/doc_check.ps1 -Mode enforce` 过 |

### P2 · 观察项（按需另立任务，不在本设计交付内）

worker `/exec` 接线 Workspace、worker idle 自杀、端口配置项、py 源管理页 PC 打磨（如「打开目录」按钮唤资源管理器）。

发版走三件事流程（§十一）；本设计全部落地后文档状态推进 `已实施`。

## 十、验收与测试

1. **离线单测**（`test/`，不吃网络）：`PyWorkerClient` 的请求封包/端口段收养扫描与逐口递补/重启重试状态机（本地 `HttpServer` 桩占住段内端口，模拟「第三方占用→跳过」「残留 worker→收养」「全段占用→报错」三态）；`localDirPath` 平台分叉；`matchesRuntimeRole` 依赖管理入口判定（防回归）。
2. **worker 冒烟**（真 CPython，本机/构建自检共用）：`/ping` + `/load_source`（`engine/demo_source.py`，零网络固定数据自测源）+ `/call('home')` 全链断言（§5.9-3 构建自检与 §九 0-1 验收同源）；Dart 侧另有 `PySourceStore` 的「本地测试源.py」stub 生成器（`py_source_store.dart:340-372`）可做 P1 端到端材料。
3. **真机级验收**（Windows 开发机）：P0/P1 验收清单实操 + `py_deps_sheet` 全操作 + 网关 `do=py` 代理（影图系源）+ 检测页文案。
4. **回归确认**：Android 全量 `flutter test`（分叉不得影响 Binder 路径）+ `dev.ps1 verify` 改动面集合。

## 十一、关联文档与发布义务

1. **PC-PLUGIN-DESIGN §4.7 边界修订**：删「PC 请通过 drpys 服务源使用 py 源」口径，改为指向本设计；`site_service.dart:426-428`、`site_checker.dart:350-352` 注释同步。
2. 本文档状态随实施推进：P0 落地 → `部分实施（P1 待做）`；全部落地 → `已实施`。
3. python-win 升版上架三件套（市场条目/README/本体 `docs/plugin/PLUGIN-MARKET-DESIGN.md` §十四版本现状）+ `docs/README.md` 地图登记本设计文档。
4. 发版时新建 `docs/changelog/v<版本>.md` 条目含「PC 端 py 源本地执行」小节，`tools/doc_check.ps1 -Mode enforce` 过闸。
