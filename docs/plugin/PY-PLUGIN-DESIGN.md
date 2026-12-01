# Py 爬虫源插件设计（PY-PLUGIN）

> 状态：已实施 ｜ 最后更新：2026-09-28 ｜ 关联版本：v0.3.1
> 目标：DsPlayer 通过**独立插件 APK**（方案 C）获得执行本地 Python 爬虫源（drpy-node `spider/py` 体系）的能力。
> Python 3.12，预装 requirements.txt 全部依赖（pympler 除外）。
> **硬约束：不占任何网络端口**——桥接走 Binder/AIDL，不走 socket/HTTP。
> 前置调研：tmp/CHAQUOPY-RESEARCH.md（Chaquopy 17.0.0 兼容性已验证；该调研推荐的
> HTTP 127.0.0.1:5758 方案已废弃——用户硬约束不占端口，改为 Binder/AIDL）。
>
> **需求定稿**：
> - **2026-09-09 第一轮**：① 懒绑定；② 元数据来自已配置接口 sites 的 type=3 条目；③ V1 含 action 透传 + SAF 批量导入（含批量编辑）；④ 源文件真源落盘 sdcard（详见 §九）。
> - **2026-09-09 第二轮（缓存能力）**：⑤ 在线源自动进列表 + 首用自动缓存；⑥ 手动检查更新；⑦ 缓存放本体内置存储；⑧ sdcard 本地源目录扫描自动发现（详见 §九）。

---

## 一、参考实现分析（drpy-node spider/py）

> 参考源码：`<drpy-node>\spider\py\`（45+ 源脚本）。

### 1.1 三份关键代码的职责
| 文件 | 职责 | 对本设计的意义 |
|---|---|---|
| `base/spider.py` | `BaseSpider` 抽象基类：init/homeContent/homeVideoContent/categoryContent/detailContent/searchContent/playerContent/localProxy 十接口 + fetch/post/html/aes 等工具集。启动时探测 `com.github.tvbox.osc.util` → T3（Java 壳）否则 T4（服务端） | 源脚本直接继承它，插件里原样打包；**无 tvbox 类 → 自动落入 T4 分支**，`_log=print`（Chaquopy 重定向到 logcat），`getProxyUrl()` 返回 `t4_api`（见 §六 降级） |
| `base/htmlParser.py` | 提供 `jsoup` 类（css 选择器/jsonpath 混合取值器），**大量爬虫源 `from base.htmlParser import jsoup`**，是仅次于 base.spider 的公共依赖。内部只依赖 `pyquery` + `jsonpath`（均已在预装清单）+ 标准库 | 与 spider.py 一起原样打进 `base/`；冒烟测试必须显式 `from base.htmlParser import jsoup` 验证 |
| `core/t4_daemon.py`（完备版） | `SpiderManager`：按 `sha256(script_path\|proxyUrl\|ext)` 缓存实例、`importlib` 从文件动态加载模块、`METHOD_MAP`（init/home/homeVod/category/detail/search/play/proxy/action → Spider 方法）、init 协调（inflight 占位 + 超时）、并发 init 信号量、OrderedDict LRU、实例资源回收、metrics 统计、结果 `json2str` 统一成 JSON 字符串 | **核心移植对象（用户指定用完备版，勿用 lite 版）**：砍掉 socket/pickle/长度前缀传输层，保留 SpiderManager 全部实例管理逻辑，改由 Kotlin 经 Chaquopy PyObject 直接调用 |
| `libs/hipy.js` | Node 侧翻译层：`home(filter)` / `homeVod()` / `category(tid, pg, filter, extend)` / `detail(ids)` / `search(wd, quick, pg)` / `play(flag, id, flags)` / `proxy(params)` / `action(action, value)`，返回值 `json2Object`（JSON 字符串或对象皆收） | **PySpiderClient 协议映射的蓝本**（§6.7 映射表照此写） |
| `core/bridge.js` | Node→daemon 请求契约 `{script_path, method_name, env, args}` → 响应 `{success, result, error, traceback}` | **AIDL 契约的蓝本**：AIDL 方法参数/返回值与此 JSON 结构一一对应 |

### 1.2 env 契约
`env` 为 JSON 字符串或普通字符串，解析出 `proxyUrl`（注入 `Spider(t4_api=proxy_url)`）与 `ext`（注入 `setExtendInfo`）。实例缓存键 = `sha256(script_path | proxyUrl | ext)`——**ext 变了就是新实例**，移植时必须保留。

### 1.3 requirements 预装清单（pympler 除外）
| 包 | 用途 | Chaquopy Android wheel |
|---|---|---|
| requests | HTTP 客户端（spider.py fetch/post 全依赖） | 纯 Python ✅ |
| lxml | xpath 解析（`html()` → etree） | **有预编译 wheel** ✅（Chaquopy 官方仓库） |
| pycryptodome | AES/RSA 解密（Crypto.Cipher） | **有预编译 wheel** ✅ |
| pyquery | css 选择器 | 纯 Python ✅ |
| jsonpath | json 路径取值 | 纯 Python ✅ |
| json5 | 宽松 JSON 解析 | 纯 Python ✅ |
| jinja2 | 模板渲染 | 纯 Python ✅ |
| cachetools | 缓存工具 | 纯 Python ✅ |
| ~~pympler~~ | 仅 daemon 内存统计用（`_deep_sizeof` 有无皆可，代码里 try/except 降级） | **不装**（用户指定） |

> **依赖覆盖度已验证（2026-09-09 实测统计）**：对 `<drpy-node>\spider\py\` 全部 45+ 源脚本
> 做 import 统计，第三方依赖仅 Crypto(37 处)/requests(9)/pyquery(7)/jinja2(1)/urllib3(requests 传递依赖)，
> 其余全为标准库——**8 包清单完整覆盖现存源，无缺包风险**。
> `base/requirements.txt` 注释亦确认：「壳子必装 = 前 8 包，pympler 为 ds 运行用壳子不用装，jpype1 可弃用」。
>
> **jsonpath 无 wheel（构建实测）**：PyPI 只有 sdist、chaquo 仓库无构建（404），
> 17.0.0 强制 `--only-binary` 下唯一出路 = 构建机预构建 universal wheel
> （`plugin_python/app/wheels/jsonpath-0.82.2-py3-none-any.whl`，随仓库分发）+
> pip `--find-links` 本地消费；pip 镜像用阿里源（清华源包下载 403 实测）。

> 注：17.0.0 起 pip 强制 `--only-binary`，lxml/pycryptodome 必须依赖 Chaquopy 仓库预编译 wheel——两者均在支持列表内，构建期若缺 wheel 会直接报错，不存在静默失败。

---

## 二、总体架构

```
┌────────────────────────────────────┐          Binder/AIDL（无端口）          ┌────────────────────────────────────┐
│ DsPlayer 本体（Exo-only，不膨胀）     │ ◀──────────────────────────────────  │ plugin_python APK                    │
│                                    │   IPySpiderService.aidl                │ applicationId: com.dsplayer.plugin   │
│ lib/services/py_plugin/            │ ──────────────────────────────────▶   │   .python                            │
│  ├─ py_plugin_manager.dart         │   bindService(隐式 intent+setPackage)  │                                      │
│  │   探测插件/懒绑定/自动重灌          │                                        │ 前台 Service（常驻通知，懒启动）        │
│  ├─ py_spider_client.dart          │   loadSource(pfd, fileName)            │  └─ Python 3.12 (Chaquopy 17.0.0)    │
│  │   与 T4Client 同构的源客户端       │   call(key, method, env, args)         │      ├─ src/main/python/base/        │
│  └─ py_source_store.dart           │                                        │      │    (spider.py, htmlParser.py) │
│      在线源缓存/本地源目录/元数据       │   ◀── JSON string 结果 ──               │      ├─ src/main/python/engine/      │
│                                    │                                        │      │    manager.py (SpiderManager  │
│ 文件位置（三类，语义不同）：            │                                        │      │    移植版，无 socket）          │
│  ① 在线源缓存（本体内置存储）          │                                        │      └─ pip 预装 8 包（§1.3）          │
│     filesDir/py_cache/<sha256>.py  │                                        │                                      │
│  ② 本地源真源（sdcard，直接读）        │                                        │                                      │
│     /sdcard/dsplayer/spider/py/    │                                        │                                      │
│  ③ 插件运行时缓存（可丢可重建）         │                                        │                                      │
│     插件 filesDir/sources/<sha>.py │                                        │                                      │
└────────────────────────────────────┘                                        └────────────────────────────────────┘
```

**为什么不做成"本体嵌 Chaquopy"**：本体 +15~30MB 击穿 20MB 红线；插件 APK 独立发版，装/卸/升级不动本体（同 plugin_mpv 范式，docs/plugin/PLUGIN-DESIGN.md 通道①）。

**为什么不是"插件 APK 起本地 HTTP 服务"**：用户明确不占端口。Binder 是 Android 进程间调用正道，插件进程与本体进程分属两个 app，天然隔离（Python 崩溃不拖垮本体）。

**文件存储模型（2026-09-09 两轮定稿）**——三类位置、三种语义，**严禁混用**：

| # | 位置 | 承载 | 语义 |
|---|---|---|---|
| ① | 本体 `filesDir/py_cache/<sha256>.py` | **在线源缓存**（接口 type=3 条目的 .py） | 纯缓存：本体卸载/清数据/系统「清除缓存」即整体消失，无残留；可单个/批量清理；更新=重新下载比对替换 |
| ② | `/sdcard/dsplayer/spider/py/<name>.py` | **本地源真源**（SAF 导入/手动放置） | 不是缓存：直接读，用户改动实时生效；本体卸载不丢；无清理概念（删除=删文件+删站点条目） |
| ③ | 插件 `filesDir/sources/<sha256>.py` | **运行时缓存**（loadSource 落盘） | 可随时丢弃：绑定成功后本体自动 diff 重灌（§6.6），插件清数据/重装无损 |

- 本体持 sdcard 权限直接读写 ②；①在沙箱内无需权限；③经 Binder PFD 写入。
- **插件侧零存储权限**：文件一律经 Binder PFD 传入（规避 scoped storage 全套麻烦）。

---

## 三、插件 APK 规格（`plugin_python/`）

### 3.1 Gradle 配置
```kotlin
// plugin_python/build.gradle.kts（独立 Gradle 工程，同 plugin_mpv 模式）
plugins {
    id("com.android.application")
    id("com.chaquo.python") version "17.0.0"
}
android {
    namespace = "com.dsplayer.plugin.python"
    compileSdk = 36
    defaultConfig {
        applicationId = "com.dsplayer.plugin.python"
        minSdk = 24
        targetSdk = 28           // 2026-09-09 定稿改 28（原 34）：①Android 12+ 的前台服务
                                 //   后台启动限制按 targetSdk≥31 生效，插件被本体 bind 冷启动
                                 //   时 onCreate 调 startForeground 必须无障碍；②侧载分发无
                                 //   Play 政策压力，与本体 28 对齐；③未来若改插件直读 sdcard
                                 //   （备选项）自动获得 legacy storage 视图
        ndk { abiFilters += listOf("arm64-v8a") }   // Python 3.12 起仅 64 位，插件单出 arm64 包
    }
}
chaquopy {
    defaultConfig {
        version = "3.12"
        // Windows 构建机钉 managed python，版本主次必须与 app 一致（17.0.0 新规）
        buildPython("D:/Program Files/Python312/python.exe")   // 本机已验证：Python 3.12.3 ✅
        pip {
            // ★ 国内源加速（2026-09-09 用户实测：不指定源时依赖拉取极慢）
            // --index-url 指清华镜像：纯 Python 包（requests/pyquery/jsonpath/json5/jinja2/cachetools）
            //   的 wheel 全有，走镜像秒拉；可换阿里源 https://mirrors.aliyun.com/pypi/simple/
            // --extra-index-url 保留 Chaquopy 官方仓库：lxml/pycryptodome 的 Android wheel
            //   （含 .so）**只在此仓库存在，国内无镜像**，必须保留，不能只配国内源
            options("--index-url", "https://pypi.tuna.tsinghua.edu.cn/simple")
            options("--extra-index-url", "https://chaquo.com/pypi-13.1/")
            install("requests")
            install("lxml")
            install("pycryptodome")
            install("pyquery")
            install("jsonpath")
            install("json5")
            install("jinja2")
            install("cachetools")
        }
        extractPackages("base")   // 源脚本需以真实文件 import base.*，见 §四
    }
}
```

> **targetSdk 28 的连带简化**：不需要 `foregroundServiceType="specialUse"` 属性（API 34 概念）；
> ~~普通前台服务 + `FOREGROUND_SERVICE` 权限即可~~ **2026-09-10 起无常驻前台服务**（FGS 抬权卡 UI，见 §3.3 压权记录），清单只剩 `INTERNET`。

> **镜像边界（重要）**：国内 PyPI 镜像只加速纯 Python 包；Android wheel（带 so 的 native 包）国内无任何镜像，唯一来源 `chaquo.com/pypi-13.1/`。17.0.0 的 `--only-binary` 下 pip 在两个 index 里按包找 wheel：native 包命中官方仓库，纯 py 包命中清华镜像。
> 理论边界：若某 native 包在镜像里有 manylinux wheel 被 pip 误选（Chaquopy 17.0.0 起"不再偏向旧 Android wheel"，但 manylinux wheel 本就无法在 Android 加载，import 即报错可明确发现），退路是把该包改为从官方仓库锁定安装，或干脆只给纯 py 包走镜像。实际本插件 native 包只有 lxml/pycryptodome 两个，整体耗时以它们为准，镜像收益有限但聊胜于无。
>
> **Gradle 依赖加速**：插件工程 `settings.gradle.kts` 的 `pluginManagement.repositories` / 依赖仓库在国内可前置腾讯云 Maven 镜像（`https://mirrors.cloud.tencent.com/nexus/repository/maven-public/`），Chaquopy 的 Gradle 插件（`com.chaquo.python:gradle`）与运行时 AAR（`com.chaquo.python:android`）均在 Maven Central 上，镜像可代理；Chaquopy 官方 maven 仓库（`https://chaquo.com/maven`）保留在镜像之后兜底。

### 3.2 Python 源码布局
```
plugin_python/src/main/python/
├── base/
│   ├── spider.py        # 原样拷贝 drpy-node/spider/py/base/spider.py
│   └── htmlParser.py    # 原样拷贝
└── engine/
    ├── __init__.py
    └── manager.py       # t4_daemon.py（完备版）的 SpiderManager 移植（见 §四）
```

### 3.3 Service 与清单
```xml
<!-- AndroidManifest.xml -->
<uses-permission android:name="android.permission.INTERNET" />
<application android:name=".PyPluginApp">
    <service android:name=".PySpiderService"
             android:exported="true">
        <intent-filter>
            <action android:name="com.dsplayer.plugin.python.BIND_PY_SPIDER" />
        </intent-filter>
    </service>
</application>
```
- `PyPluginApp.onCreate()`：**不**立即 `Python.start()`（Chaquopy 启动 1~2s），延到 Service 首次 onCreate。
- `PySpiderService`：普通 Service（**无常驻 FGS**）；onCreate 里 `Python.start(AndroidPlatform(this))`，然后实例化 Binder。
- **懒启动（2026-09-09 定稿）**：插件 Service 只在本体**首次实际使用 py 源**时被 bindService 拉起（§6.6），插件自身零自启逻辑、无 receiver；不用 py 源的用户（装了插件也不点）零常驻、零通知、零耗电。
- **调度压权（2026-09-10，v1.0.2）**：曾用前台服务保活，实锤副作用——FGS 把插件进程抬进前台调度类，py 爬虫（lxml/pyquery CPU 密集）与本体 UI/Raster 线程**平权抢核**卡 UI。撤 FGS 后三层压权：①无常驻 FGS（保活靠本体绑定提升 + `NOT_BOUND` 重绑自愈）；②本体 bindService 加 `BIND_NOT_FOREGROUND`（绑定提升不进前台调度类）；③`call()` 入口把 Binder 线程压 `THREAD_PRIORITY_BACKGROUND`（移入 background cgroup，py 让路 UI）。**抗杀保活开关（2026-09-28，py 1.1.0，默认关）**：激进 ROM（荣耀/华为冻结、MIUI 清理）会在 `BIND_NOT_FOREGROUND` 把插件进程压在后台重要性的状态下中途冻杀。本体插件页 py 卡片开关（`Pref.pyKeepAlive`，自动化 `pykeepalive`）开启后绑定 flags 换 `BIND_IMPORTANT`（进程重要性≥宿主前台，不被冻杀）；执行线程仍被 ③ 压 background，让路 UI 的语义保留，仅进程调度身份抬升——低端机真机回归流畅度后再考虑默认化。配套可见性（2026-09-28）：py 卡片状态行显示引擎运行态与会话内被清理计数（`notBoundStrikes`，NOT_BOUND 进入重绑即 +1 不清零）；被清理 ≥3 次仍未开保活时 toast 引导一次（会话级一次性）；小米系机型卡片常驻提示（manufacturer=XIAOMI 且未开保活）；自动化 `pystate` 转储 装/版本/绑定/ping 存活/被清理计数/保活开关/宿主重要性（`hostImportance` 通道，BIND_IMPORTANT 下插件档位=宿主档位）。
- 版本探测：插件 `versionName` 单调递增；本体读取 `PackageManager.getPackageInfo` 展示。

---

## 四、Python 引擎：manager.py（t4_daemon.py 完备版移植）

**移植基准：`t4_daemon.py`（完备版），不是 lite 版**。移植原则：只砍传输层，实例管理层逻辑不变，保证与 drpy-node 服务端行为一致：

| 保留（原样移植，完备版全部能力） | 砍掉 | 替换为 |
|---|---|---|
| ① 实例缓存 + `sha256(script_path\|proxyUrl\|ext)` 键；② inflight init 协调（含 **timed_out 僵尸防护**：等待超时标记后，后台 init 完成时放弃 commit）；③ **并发 init 信号量** `MAX_CONCURRENT_INITS=8`（超限返回 "init resource busy"）；④ **OrderedDict LRU**（move_to_end 标记最近使用 + 超阈值淘汰最旧，上限 100/空闲 30min）；⑤ **实例资源回收** `_evict_instance_resources`（调 `spider.close()`、卸载模块、内存估算扣减）；⑥ **模块状态隔离**：`_load_module_from_file` 每次以 时间戳+路径 生成唯一 module_name 实时导入，不注册 sys.modules（防类变量跨实例共享）；⑦ **严格 `_parse_env`**：仅从 JSON ext 字段读 ext，且 proxyUrl 无 `&extend=` 时自动追加 `quote(ext)`；⑧ metrics 统计 + `stats()`；⑨ `_invoke` args JSON 解析、METHOD_MAP、结果 `json2str`；⑩ `stop()`（停 cleaner + 全量回收，供 Service onDestroy 调用） | `socketserver`/`TCPServer`/`StreamRequestHandler`/`pickle`/长度前缀协议（recv_exact/send_packet/recv_packet）/环境变量配置/日志文件与 PID 文件 | Kotlin 侧经 Chaquopy `PyObject.callAttr()` 直调：`manager = Python.getInstance().getModule("engine.manager").getattr("get_manager")` → `manager.call(script_key, method, env, args_json)` / `manager.stats()` / `manager.stop()`。args 以 JSON 字符串传入、manager 内部 `json.loads`，返回 JSON 字符串 |

**常量在移动端的取值调整**（移植时改默认值，逻辑不动）：
| 常量 | 服务端默认 | 插件取值 | 理由 |
|---|---|---|---|
| `INIT_TIMEOUT` | 100s | 30s | 移动端没有 100s 级初始化场景；与本体 AIDL 调用 30s 超时对齐 |
| `MAX_CACHED_INSTANCES` | 100 | 30 | 手机上同时装的 py 源数量级小 |
| `MAX_CONCURRENT_INITS` | 8 | 3 | 控制移动端内存峰值（每实例 = Python 模块树 + 网络缓存） |
| `IDLE_EXPIRE` / `CLEAN_INTERVAL` | 30min / 5min | 不变 | 合理 |
| `MAX_MSG_SIZE` | 60MB | 由 Binder 1MB 事务上限取代（§五） | 传输层已砍 |

`_load_module_from_file` 的改动点：
1. `script_path` 指向插件自身 `filesDir/sources/<sha256>.py`（§二 存储模型 ③：运行时缓存），目录加入 `sys.path`——保持与原版一致。
2. `from base.spider import Spider`：`base` 打包在 APK 内（Chaquopy importer 从 asset 加载），而 `extractPackages("base")` 保证 base 以真实文件形态解压存在，`sys.path` 里的源脚本目录与 APK 内 base 互不冲突（**注意验证**：若源脚本自带同名 base 目录会遮蔽，属已知边界，文档记录即可——drpy 生态源不带 base）。
3. pympler 依赖在原版 try/except 内，插件不装 → `_deep_sizeof` 自动退化 `sys.getsizeof`，无需改动。

**调用入口（manager.py 末尾新增）**：
```python
_manager = SpiderManager(_plugin_logger)

def call(script_key: str, method_name: str, env: str, args_json: str) -> str:
    """Kotlin via Chaquopy 调用；args_json 是 JSON 数组字符串。
    返回 JSON 字符串：{"success": bool, "result"|"error"|"traceback"}"""
    args = json.loads(args_json) if args_json else []
    result = _manager.call(script_key, method_name, env, args)
    # 与 t4_daemon.py T4Handler 相同的 success/error 组装逻辑
    ...
    return json.dumps(resp, ensure_ascii=False)
```

**可构建机直测**：manager.py 砍传输层后不依赖 Android——在 Windows 构建机用本机
Python 3.12.3 即可跑 SpiderManager 单测（实例缓存/LRU/并发 init/timed_out 防护），
不必等真机。写进实施清单第 3 步。

**日志**：Chaquopy 自动把 `sys.stdout/stderr` 重定向到 logcat（tag `python.stdout` / `python.stderr`），源脚本里 `_log=print` 的输出在 `adb logcat -s python.stdout` 全可见，调试零成本。

---

## 五、AIDL 契约（本体 ↔ 插件）

```java
// plugin_python/src/main/aidl/com/dsplayer/plugin/python/IPySpiderService.aidl
package com.dsplayer.plugin.python;

interface IPySpiderService {
    String ping();                       // → {"success":true,"python":"3.12.12","engine":"1.0.0"}

    // 本体把源 .py 以 PFD 传入——在线源从 filesDir/py_cache/ 打开、本地源从
    // sdcard 真源目录打开，无需 grantUri，PFD 跨进程直读。插件读取后落到自己
    // filesDir/sources/<sha256>.py（运行时缓存），返回 {"success":true,"key":"<sha256>"}。
    // 幂等：key 相同（内容未变）时插件侧直接命中已有文件秒回。
    String loadSource(in ParcelFileDescriptor pfd, String fileName);

    // 调用：key=loadSource 返回值（=源内容 sha256）；method ∈ METHOD_MAP；
    // env 同 bridge.js 契约；argsJson = JSON 数组字符串。返回 JSON 字符串（同 §四 call 返回）。
    String call(String key, String methodName, String env, String argsJson);

    String unloadSource(String key);     // 删缓存文件 + 逐出实例缓存（真源/在线缓存不受影响）

    // 大响应二通道（engine>=1.1.0，2026-09-28 追加）：与 call 参数一致，额外传
    // 宿主创建的写方向 PFD。完整 envelope 写入该 fd，恒返回 {"success":true,
    // "file":true,"size":n}。宿主仅在 call() 回包失败（Binder 1MB 上限）时走
    // 此通道。**新方法只能追加在接口末尾**（AIDL 事务码按声明序分配）。
    String callBigFile(String key, String methodName, String env, String argsJson,
        in ParcelFileDescriptor output);
}
```

**Binder 1MB 事务上限的对策（2026-09-28 已落地）**：返回值默认走 `call` 的 String 直传（分类/详情/搜索 JSON 一般 < 200KB）。回包超 1MB 事务上限时（客户端拿到空 parcel/异常），宿主 Kotlin `callSmart` 自动二阶段换 `callBigFile` 通道：宿主建 cacheDir/py_big/ 临时文件 → 写方向 PFD 传入 → 插件把完整 envelope 写入 → 宿主回路径给 Dart 直读后删除（残留 1h 兜底清扫）。上限=进程内存，与 T3 壳子同语义；不再设 10MB 一类人工闸。旧插件无此方法（AIDL 未知事务码 → null）自动落"插件版本过旧"报错，自适应降级、无需版本门控。

**生命周期**：本体 `bindService`（隐式 intent `setPackage("com.dsplayer.plugin.python")` + `BIND_AUTO_CREATE`）；插件 Service 自带前台通知可常驻，unbind 不杀（保留实例缓存），插件被系统杀 → 本体重绑即可，实例缓存重建 + 自动重灌属正常路径（§6.6）。

---

## 六、本体侧接入（DsPlayer）

### 6.1 新增 `lib/services/py_plugin/`
```
lib/services/py_plugin/
├── py_plugin_manager.dart   # 插件探测（queries 包可见性）/懒绑定封装/AIDL 通道/版本展示/自动重灌
│                            #   Dart 侧经 MethodChannel → Kotlin host 模块转发 AIDL
├── py_spider_client.dart    # 与 T4Client 同构：home/category/detail/search/play/action 六方法，
│                            #   内部转 AIDL call(key, mappedMethod, env, args)，映射表见 §6.7
└── py_source_store.dart     # 两类源的文件与元数据面：在线源缓存目录（下载/更新比对/清理）/
                             #   sdcard 本地源目录（扫描发现/SAF 导入落盘/删除）/元数据持久化
```
- **Android 侧桥**：Flutter MethodChannel → `android/app/src/main/kotlin/.../PyPluginBridge.kt`（一个 ~150 行的 Kotlin 文件：绑定插件服务、转发 call、loadSource 的 PFD 打开——在线源从 py_cache 打开、本地源从 sdcard 打开）。本体 build.gradle **零 Python 依赖**，Chaquopy 只存在于插件工程。
- 本体 `AndroidManifest.xml` 加 `<queries><package android:name="com.dsplayer.plugin.python"/></queries>`。

### 6.2 存储权限门（sdcard 本地源目录的前提）
- 本体 targetSdk=28：manifest 已声明 `requestLegacyExternalStorage="true"`（勿改 false——
  真机实锤 false 时 FUSE scoped 视图看不到非媒体目录里其他 uid 的文件，本地源扫描恒空）。
- 权限声明三件套（真机实锤，缺一不可）：
  1. `WRITE_EXTERNAL_STORAGE` 运行时授权——**勿加 maxSdkVersion**：Android 13+ 设备上
     maxSdk<设备API 会被视为「未声明」，运行时授权与 pm 授权全部失效；
  2. `MANAGE_EXTERNAL_STORAGE` 声明 + 授权（系统「所有文件访问」或 appops）——
     MIUI/HyperOS 的 FUSE 把传统 WRITE/READ 降级为「仅媒体文件」，非媒体目录
     （/sdcard/dsplayer/spider/py）的 listSync 报 errno 13，只有所有文件访问能解锁扫描；
  3. MIUI「自启动」见 §6.10 WakeActivity 绕行。
- **未授权 → py 源功能整体置灰**（插件中心卡片与 py 源入口给出「授权文件访问」引导按钮）。
  用户明确定稿：「不给授权不给用 py 源功能」。
- 插件/本体重装会清授权：检测到授权失效时回到置灰引导态即可，数据不丢。

### 6.3 站点模型与元数据（2026-09-09 两轮定稿）
站点来源三类：`t4`（现状）| **`py-online`**（接口 type=3 条目，走缓存）| **`py-local`**（sdcard 文件，直接读）。

- **py-online：自动进站点列表（用户定稿，取消显式导入）**——`site_service.dart` 现状仅启用
  type===4、type=3 被直接跳过；解析层改为把 type=3 条目**直接生成 py-online 站点条目**（PY 角标），
  接口配置刷新时列表自动跟随（新增/删除条目同步增减）。条目形态示例：
  ```json
  { "key": "hipy_py_看客联盟[AS]", "name": "看客联盟[AS](hipy)", "type": 3,
    "api": "http://drpys.nokia.press/py/AppSk.py?pwd=dzyyds",
    "searchable": 1, "filterable": 1, "quickSearch": 1, "title": "AppSk",
    "lang": "hipy", "ext": "{\"host\":\"https://kankelm.cn:2024/appdomain.txt\",\"key\":\"...\",\"iv\":\"...\"}" }
  ```
- **py-online 元数据严格照抄条目**（用户定稿），不提供编辑（要改就改接口配置）。
- **⚠ type=3 混有三类源（真机实锤）**：实测 drpys 接口的 41 条 type=3 中——`drpy2_*`
  条目 api 指向 `drpy2.min.js`（drpyS 的 JS 引擎运行时，非 py 脚本）、`catvod_*` 指向
  `.js`、只有 `hipy_py_*` 的 api 是 `.py` 脚本。**判定标准 = type=3 且 api 含 `.py`**，
  其余 type=3 维持现状跳过；`_rebuildSites` 对旧持久化数据做同规则自愈过滤。
- **py-local 元数据**：扫描/导入时默认生成，可编辑（§6.5 批量编辑）。
- 字段规范：
  | 字段 | py-online（接口条目） | py-local（sdcard 文件） |
  |---|---|---|
  | key | **保留条目原 key**（如 `hipy_py_看客联盟[AS]`）——接口刷新时按 key 对账增减，天然与 T4（type=4）站点 key 空间隔离 | `local_py_<文件名去 .py>`（用户定稿前缀，与线上 `hipy_*` 分开） |
  | name | 条目 `name` | 文件名去 `.py`（可在批量编辑改名） |
  | searchable / quickSearch / filterable | **逐字段照抄条目** | **批量编辑界面，默认全关** |
  | ext | 条目 `ext` 原样透传 | 编辑界面选填 |
  | icon | 条目 `icon`（如有） | 无 |
  | category（内容类型） | 默认「影视」 | 默认「影视」 |
- py 站点 `api` 字段存 **sha256**（源内容哈希 = 插件侧缓存键；在线源在缓存写入时记录、本地源在使用前重算——本地文件改动 → sha256 变 → 新 key 新实例，**实时生效**）。
- ext 原样透传（含 drpyS gzip 加密形态）进 `env.ext`，由源自身消费；服务端 hipy.js 的 ungzip+SitesMap 校验属服务端机制，本地执行不做（已知边界，个别源 ext 解不开再补）。

### 6.4 在线源：首用自动缓存（用户定稿）
- **首次切换到某 py-online 源**时：查缓存记录（元数据含 url/sha256/cachedAt）→ 无缓存则本体 GET 条目 `api` URL 下载 .py 文本（带 pwd query）→ 算 sha256 → 写 `filesDir/py_cache/<sha256>.py` + 更新记录 → loadSource → 执行。**之后使用直接读缓存，不再下载**。
- 下载时机在懒绑定之后（下载是本体 HTTP 的事；loadSource/call 才需要插件）：完整顺序 = 确保绑定 → （按需）下载 → loadSource → call。下载失败 → 源进入明确 error 态（toast + 重试入口），不影响其他源。
- 在线源不参与 sdcard 扫描，两种源在管理界面分区展示。

### 6.5 缓存管理与本地源管理（用户定稿：设置里的 py 源管理页）
插件中心「Python 爬虫引擎」卡片进入，**两个分区**：

**在线源缓存区**（每个条目：名称 / 缓存状态 / 大小 / 缓存时间）：
| 操作 | 行为 |
|---|---|
| 搜索 | 顶部搜索框，按名称/key 过滤 |
| 单个清理 | 删缓存文件 + `unloadSource` 逐出实例；**站点条目保留在列表**（下次使用自动重新下载） |
| 批量多选清理 | 多选模式 + 一键清理所选 |
| 检查更新（单个/批量多选） | GET 远程比对 sha256：有变 → 替换缓存文件 + `unloadSource`(旧) + `loadSource`(新)；无变 → 跳过。完成后汇总「N 已更新 / M 已是最新 / K 失败」。平时零额外请求 |
| （隐含）首次使用 | §6.4 首用自动缓存 |

**本地源区**（每个条目：名称 / 三开关状态 / 文件改动时间）：
| 操作 | 行为 |
|---|---|
| 扫描自动发现 | 进管理页（及每次绑定重灌前）扫描 `/sdcard/dsplayer/spider/py/`，未入库文件以默认元数据（名称=文件名去 .py，三开关全关）自动出现在列表，可再编辑——adb push/文件管理器放的文件即插即用，**目录即唯一事实源** |
| 编辑 | 改名称 / 三开关 / ext |
| SAF 批量导入 | SAF 多选 .py → 拷贝进 sdcard 目录 → 批量编辑确认（三开关默认关、可改名、ext 选填）→ 入库（同名不同内容标红要求改名，同名同内容幂等跳过） |
| 删除 | **删 sdcard 文件** + `unloadSource` + 删站点条目（与在线源「清理」语义不同：本地源删了就是真没了） |
| 改动实时生效 | 已入库文件在 sdcard 上被外部修改 → 下次使用前重算 sha256 → 新 key 新实例自动生效，无需任何手动操作 |

### 6.6 懒绑定与自动重灌
- **懒绑定（用户定稿）**：app 启动不碰插件；首次实际使用 py 源（切到 py 站点 / py 源详情 / py 源参与的全局搜索）才 `bindService`。绑定成功后前台通知出现；unbind 不杀服务，杀进程交给系统。全程不用 py 源则插件进程根本不启动。
- **绑定后自动 diff 重灌**：每次绑定成功（ping 通）后，对全部 py 站点逐一 `loadSource`：
  - py-online：读 `py_cache/` 缓存文件；**缓存不存在则跳过**（等首次使用时按 §6.4 下载，不在这里触发网络）。
  - py-local：读 sdcard 真源文件（**先重算 sha256**——外部改动在此生效）。
  - sha256 相同则插件侧命中缓存秒回，成本近零。某源 loadSource 失败（文件被删/不可读）→ 该站点标红显示原因，其余不受影响。

### 6.7 协议映射（PySpiderClient ↔ Spider 方法，hipy.js 基准）
| T4Client 同构方法 | Spider 侧调用（bridge 契约名） | 参数与返回对齐要点 |
|---|---|---|
| `home()` | `home(1)` + `homeVod()` **两次 call 合并** | homeContent 返回 `{class, filters}`，homeVideoContent 返回 `{list}`；合并成 T4 home 的 `{classes, filters, list}` 同构三元组 |
| `category(tid, pg, ext)` | `category(tid, pg, 1, extend)` | `extend` 传**对象**（本地调用不走 HTTP，无需 base64 编解码）；返回 `{list, pagecount...}` 按 T4Page 解析（hasNext 逻辑复用 `_resolveHasNext`） |
| `detail(vodId)` | `detail(ids)` | ids **映射层 split 成数组再传**（服务端 api.js 同款 `query.ids.split(',')`；源内 `array[0]` 取下标——传原样 str 会取到首字符，真机实锤）；返回 `{list:[vod]}`，vod_id 缺失回填同 T4Client |
| `search(keyword, pg)` | `search(wd, 0, pg)` | quick 恒 0（quickSearch 站点开关只影响是否参与全局搜索聚合） |
| `playRaw(playUrl, flag)` | `play(flag, id, [])` | vipFlags 传空数组；返回 `{url, jx, parse, header...}` 与 T4 play 同构，**直接进既有 PlayResolver 管线**（直链/嗅探/jx 池复用，不做第二套） |
| `action(action, value)` | `action(action, value)` | **V1 透传（用户定稿）**：py 源「设置中心」类动作条目复用既有 vod_tag=action + dispatchActionResult 体系 |
| `ping()` | `ping()`（AIDL 层） | 引擎健康检查，兼插件版本展示 |
- `localProxy` 经本地网关 `/proxy` 完整映射（2026-09-14 起取消 V1 降级，见 §6.9）。
- `env` 组装（2026-09-14 起对齐 drpy-node rule-env.js getEnv 基准，docs/infra/PY-QJS-DR3-PROXY-INJECTION-AUDIT.md §一）：`PySourceStore.envFor(site)` 统一组装 `{"proxyUrl":"http://127.0.0.1:<动态端口>/proxy/<siteKey编码>/?do=py&extend=<ext编码>","requestHost":...,"mediaProxyUrl":...,"ext":"<站点 ext 原样>"}`；proxyUrl 由 `LocalGatewayPort` 单一事实源产出（端口动态，网关未启动回落空串），六方法与网关 /proxy 转发共用同形 env（instance key 一致性硬约束）。

### 6.8 UI 呈现
- py-online / py-local 源与 T4 源在站点切换器**混排**，py 条目加「PY」角标区分。
- 插件中心「Python 爬虫引擎」卡片，状态机：未授权存储 → 授权引导；未安装插件 → 复制 Releases 链接引导（同 MPV 插件范式，docs/plugin/PLUGIN-DISTRIBUTION.md：不做应用内下载器）；已安装 → 版本 + 引擎状态 → 进入 **§6.5 管理页**（在线源缓存区 + 本地源区）。

### 6.9 localProxy 完整支持（2026-09-14 实施，V1 零端口降级已废止）
V1 曾以"零端口"约束降级（proxyUrl 传空，本节旧文已存档 git）。LocalGateway 建成后
本节升级为完整支持，方案与实锚见 docs/infra/PY-QJS-DR3-PROXY-INJECTION-AUDIT.md：
- **env 注入**：`PySourceStore.envFor` 恒产出带 siteKey 路径段的 proxyUrl（端口取
  `LocalGatewayPort` 动态值），源内 `getProxyUrl()`（T4 分支 → `t4_api`）拿到可路由地址；
- **网关路由**：`/proxy/<siteKey>/`（路径段优先）与 `?siteKey=`（query 兜底）双识别，
  py 源转发 AIDL call('proxy') 五元组回写（toBytes 1/2/3 对齐 drpy-node api.js）；
- **instance key 一致性**：六方法与 /proxy 转发共用 envFor（proxyUrl 同形），杜绝
  sha256(path|proxyUrl|ext) 键分裂双实例；
- **统一约定铁律**：网关地址单一事实源（LocalGatewayPort 工厂），全引擎禁硬编码
  端口，JS/桩兜底空串化（详见审计文档 §一 1.1 条款与 §1.2 清零清单）。

### 6.10 降级与边界表
| 场景 | 行为 |
|---|---|
| 存储权限未授权 | py 源入口整体置灰 + 授权引导（§6.2；在线源缓存虽不依赖 sdcard，权限门统一收口，避免两套状态） |
| MIUI/HyperOS 自启动拦截 bindService 拉起插件 | **WakeActivity 绕行（已实装实测）**：bindService 立即失败（stopped state）或等待超时（异步拦截）时，本体前台 startActivity 拉起插件无界面 WakeActivity（前台拉起不受 WakePathChecker 管控），其同进程 startService 让服务就位（前台 Activity 内调用合法；不走 startForegroundService——服务已无常驻 FGS，用它触发「5s 内未 startForeground」崩溃）后重绑即活进程连接；仍失败提示用户在安全中心开「DsPlayer Python 引擎」自启动（插件中心 py 卡片有「自启动设置」按钮，直达插件应用详情页——应用详情页含自启动开关，全机型稳定入口） |
| 插件未安装 | 插件中心复制 Releases 链接引导；py 源入口置灰 |
| 在线源下载失败 / api URL 失效 | 源 error 态 + 重试入口；管理页缓存条目提供清理，失败源不阻塞其他源 |
| Python.start 失败 / 引擎崩溃 | Service 重启（START_STICKY）；AIDL 调用抛 DeadObjectException → 本体重绑 + 自动重灌 + 明确 toast |
| 源脚本 import 缺依赖 | manager 捕获 → `{"success":false,"error":"No module named xxx"}` → 源条目标红显示 error |
| Binder 1MB 超限 | 返回 error（V1），提示该源响应过大；V2 走 callToFile |
| localProxy 类源 | §6.9 降级，直链可播则播 |
| ext 为 drpyS 加密形态且源不自助解 | 已知边界：原样透传解不开的源标红，V2 视情况补服务端等价解密 |
| Windows 桌面端 | 不支持 py 源（Chaquopy 是 Android-only）；桌面继续用 drpyS T4 源，UI 上 py 源仅 Android 平台显示 |

### 6.11a 插件存储读权限（2026-09-29，py 1.1.3 修订批次 #4）

文件浏览器式本地源（资源管理.py 等）在**插件进程**内 listdir/stat 共享存储——
插件 Manifest 此前仅声明 INTERNET（批次 #4 零存储权限决定），对他人属主文件
stat 全部 EACCES，目录恒「0 项」（能钻目录层是因为 is_dir 不取 mtime）。
1.1.3 恢复**只读**三件套：READ_EXTERNAL_STORAGE（运行时，装机后需授权）+
MANAGE_EXTERNAL_STORAGE（声明后设置页「所有文件访问」开关才可点，targetSdk 28
legacy 应用通常 READ 已够）+ requestLegacyExternalStorage。**写侧零权限维持**：
无 WRITE 声明，写删约束仍由 fs_guard 承载。源侧配套单条目容错（demo-sources
1.0.4：单文件 stat 失败跳过，不再整层清空）。MIUI 注意：未声明 MANAGE 时设置页
开关呈灰色不可点（非故障）。

插件中心 py 卡片配套入口「所有文件权限」（宿主 39ef22f 后续提交）：经
PyPluginBridge `openPluginAllFilesAccess` 通道拉起插件定向授权页；带版本门控
（插件 < 1.1.3 未声明 MANAGE 时系统页开关灰色不可点，先提示市场更新）；UiActions
`plugins.py.allfiles`。既有「授权文件访问」入口查的是宿主权限（`_pyStorageGranted`
= 宿主 isExternalStorageManager），与插件权限互不相干，勿合并。

### 6.11 并发模型与超时自愈（2026-09-29，py 1.1.2 实施定稿）

- **锁层次**：manager 全局锁（`_lock`）只护实例表/索引等短临界区；同源业务调用经
  **实例锁串行**（T10，防翻页乱抢 GIL），跨源天然并行（每源一把锁 + 各自 Binder 线程）。
- **实例锁带上限**（`LOCK_WAIT_TIMEOUT=10s`）：同源被长任务占锁时后续调用快速返回
  `source instance busy`，Dart 侧转译「源忙：上一个请求还在执行」——替代无上限排队
  （曾实锤把 30s 单次超时放大成全源连环瘫痪 + 排队白烧 CPU）。
- **`_create_spider` 全局锁外执行**：占位 inflight 先行、创建（模块 import 秒级）在锁外，
  等待方走 inflight event——持锁创建曾堵死其他源的缓存命中路径。
- **宿主超时自愈链**（配套 Dart）：调用超时 → `markEngineBusy`（同源 5s 冷却）+
  `PySourceStore.evictInstanceOnce`（单飞）→ 插件 `evict_script` 逐出该源实例 →
  下次 ensureReady 重新 loadSource（模块名带时间戳，必然全新模块类/实例锁）→ 源立即
  恢复；失控旧任务孤儿化后台自然结束。「繁忙很久救不回」根治。
- **`unloadSource` 通道存量 bug（1.1.2 修复）**：Kotlin 曾对**模块对象**调
  `evict_script`（SpiderManager 实例方法）恒 AttributeError 被 runCatching 吞掉——
  deleteLocal/超时自愈的逐出自设计起从未真正生效（被 IDLE_EXPIRE 30min 空闲过期掩盖）。
  已补模块级包装打通。
- **宿主 bridgePool 固定 8 线程**：单源连环超时（各占一线程等 30s）不再挤占其他源的
  分发并发。
- 真机回归锚点：楔死场景（整盘扫描源）切其他 py 源 home 429ms 不受拖累；超时逐出后
  切回楔死源 home 229ms 秒恢复。

---

## 七、实施清单（按序）

1. **插件工程骨架**：`plugin_python/` 独立 Gradle 工程，Chaquopy 17.0.0 + Python 3.12 + 8 包 pip 配置，`gradlew assembleRelease` 验证 lxml/pycryptodome wheel 拉取成功（第一道风险门）。
2. **base/ 打包**：拷贝 spider.py + htmlParser.py，写一个 smoke Python 脚本 `engine/smoke.py`（import base.spider + `from base.htmlParser import jsoup` + import lxml + import Crypto 全通过），Service onCreate 跑一次并写通知。
3. **manager.py 移植**：t4_daemon.py（完备版）的 SpiderManager 砍传输层（含信号量/LRU/资源回收/timed_out 防护/stats）；`call()` JSON 入出；**构建机 Python 3.12 直跑单测**（实例缓存/LRU/并发 init/timed_out 防护）。
4. **AIDL + Service**：IPySpiderService.aidl、loadSource（PFD→filesDir/sources 运行时缓存）、call、前台通知（懒启动语义：无 bind 不起）。
5. **插件单机自测**：临时 debug Activity 或 `adb shell` 触发 ping/call 内置 demo 源（manager 内置 `engine/demo_source.py` 返回固定 homeContent，作为插件健康检查源）。
6. **本体桥接**：PyPluginBridge.kt + py_plugin_manager.dart（探测/懒绑定/ping/自动重灌）。
7. **py_source_store + 站点模型**：sdcard 权限门、本地源目录扫描发现、在线源缓存目录（下载/sha256/元数据记录）、site_service 解析改造（type=3 → py-online 站点条目）、三类 key 规范。
8. **py 源管理页**：在线源缓存区（搜索/单个清理/批量多选清理/单个+批量检查更新）+ 本地源区（扫描/编辑/SAF 批量导入+批量编辑/删除）。
9. **py_spider_client + 播放链路联调**：§6.7 映射表实现；**映射层离线单测**（mock call 返回，不依赖设备）；真机在线源首用下载/更新/清理、本地源改动实时生效、action 全链路验证（热重载会话 + `adb logcat -s python.stdout`）。
10. **出包验收**：本体 APK 体积不变（diff 确认）；插件 APK 体积记录（预期 35~50MB：python 运行时+stdlib ~25MB + lxml/pycryptodome ~10MB + 包余量）；Releases 同页发布 + SHA256SUMS（命名 `DsPlayer-Python-plugin-<ver>-arm64.apk`，同 docs/plugin/PLUGIN-DISTRIBUTION.md 范式）。

## 八、风险表
| 风险 | 等级 | 缓解 |
|---|---|---|
| lxml/pycryptodome 无 3.12 Android wheel | 低（3.12 是 Chaquopy wheel 生态最全的版本，两者均在官方支持列表；已选用 3.12 规避 3.13 新版本 wheel 缺失风险） | 实施第 1 步 gradlew assembleRelease 即验证 |
| 源脚本用了未预装包 | 极低（45+ 源 import 统计全落在 8 包内，§1.3 已验证） | error 明示缺包名；预装清单可随插件版本增补 |
| Chaquopy importer 与 sys.path 文件加载的模块遮蔽（base 同名） | 低 | extractPackages("base") + 文档记录边界 |
| 源脚本多线程/网络阻塞占死 Binder 线程 | 中 | manager 的线程模型照搬原版（RLock + inflight）；AIDL oneway 不用——本体侧调 call 放 Dart isolate，30s 超时（同 BRIDGE_TIMEOUT 默认） |
| 插件进程内存（Python + 实例缓存上限） | 低 | LRU 空闲 30min 逐出已内置；LRU 上限下调到 30（移动端实情） |
| sdcard 本地源被用户/清理工具误删 | 低 | 站点标红显示 loadSource 失败原因；SAF 导入可重新放入 |
| 在线源 api URL 失效/远程下线 | 低 | 源 error 态 + 重试；缓存清理入口兜底；不影响其他源 |
| 在线源缓存堆积 | 极低（单文件几十 KB 量级） | 管理页展示大小 + 批量清理 |
| 存储权限被 auto-revoke 撤销 | 低 | 回到授权引导态，数据无损；引导一次重新授权 |
| ext 加密形态本地解不开 | 低 | 原样透传为 V1 基线；个别源标红，V2 补服务端等价解密 |

## 九、需求确认记录（2026-09-09，苏格拉底问答定稿）

**第一轮（四项基础决策）**：
| # | 问题 | 用户决策 |
|---|---|---|
| 1 | 引擎服务启动时机 | **懒绑定**：首次使用 py 源才 bindService，常驻通知随之出现；不用 py 源零常驻 |
| 2 | py 源元数据从哪来 | **严格取自已配置接口 sites 数据**：drpyS 配置里 type=3 条目即 py 源（hipy 体系），name/searchable/quickSearch/filterable/ext 逐字段照抄 |
| 3 | V1 范围增量 | **action 透传 + SAF 批量导入都进 V1**；SAF 导入缺元数据 → 导入过程弹**批量编辑界面**（可筛选/可搜索/可快搜三开关，**默认全关**；名称=文件名去 .py；本地源 key=`local_py_<名>`，与线上 `hipy_*` 分开） |
| 4 | 源文件存储位置 | **本地源真源落盘 sdcard**：`/sdcard/dsplayer/spider/py/`，不用插件 filesDir；本体加文件访问授权门，未授权不给用 py 源功能；插件侧 filesDir/sources/ 仅为运行时缓存 + 绑定后自动重灌 |

**第二轮（缓存能力四项）**：
| # | 问题 | 用户决策 |
|---|---|---|
| 5 | 在线 T3 源如何进列表 | **自动进站点列表（PY 角标）+ 首次使用自动下载缓存**，取消显式导入流程；接口刷新列表自动跟随 |
| 6 | 远程源更新策略 | **手动检查更新**（管理页单个/批量多选，GET 比对 sha256，有变替换+逐出旧实例）；平时零额外请求 |
| 7 | 在线源缓存位置 | **本体内置存储** `filesDir/py_cache/`（缓存语义：清数据/卸载即消失；与本地源目录物理隔离） |
| 8 | 本地源如何入库 | **扫描目录自动发现**（管理页进入/重灌前扫描，未入库文件默认元数据自动出现，目录即唯一事实源）；SAF 导入仍保留（拷进目录+批量编辑确认）；已入库文件外部改动实时生效 |
