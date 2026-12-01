# 编程调试（Playground / Workspace）设计稿

> 状态：部分实施（js/php/py 实跑与 py 死循环 60s 超时重启已在小米 K60U 真机全验通过；**编辑器二期已实施 `8b338fd`（2026-10-01）：re_editor + re_highlight 内置（方案 B 定案，arm64 实测 +186KB 红线内），js/php/py 语法高亮真机实证**；**终端 tab 已实施（2026-10-03）：控制台双 tab + 带参执行 + shell 回落（`sh -c` 管道/重定向 + cd 持久），见 §十六**；**py 双引擎已实施（2026-10-04）：Python 3.12 运行时插件接入（musl 加载器方案），见 §四·F**；仅 node 通道实跑未验——设备未装 nodejs 运行时插件，参数拼装逻辑有单测覆盖） ｜ 最后更新：2026-10-04 ｜ 关联代码：lib/services/workspace/、lib/pages/workspace/、lib/services/binary_plugin/one_shot_runner.dart、lib/services/binary_plugin/node_fuse_bypass.dart、lib/services/py_plugin/py_plugin_manager.dart

## 一、背景与目标

用户诉求：在壳子内做一个**编程调试界面**——工作目录 `/sdcard/dsplayer/workspace`（含 `js/`、`php/`、`py/` 三个子目录，各带 hello world 示例），可打开文件编辑、选择运行时执行（不选则按文件后缀自动判定），下方终端式控制台打印日志与执行结果。核心增值点：**各运行时插件与 DsPlayer 适配时注入的环境全局（如 py 的 `from base.spider import Spider`）在调试执行时同样可用**，让用户在此完成写源前的常规语言练习与小段逻辑验证。

目标：

1. 工作区播种与文件管理（新建 / 编辑 / 重命名 / 删除，用户文件是领地，壳子只补缺不覆盖）。
2. 代码编辑器 + 运行条（运行时选择，默认「自动」）+ 终端式控制台（stdout / stderr / 退出码 / 耗时）。
3. 四运行时通道打通：js→QuickJS（优先）/ Node.js（回落），php→php 运行时，py→py 插件。
4. 注入环境对齐各源生态的现行档位（不新造统一 API，遵守框架「零兼容、各引擎原生环境」原则）。

非目标（一期不做）：

- 语法高亮 / 行号 / 代码补全（编辑器一期为纯多行输入（+0 体积），高亮与增强编辑器的技术选型与包体积核算见 §十）。
- TV/遥控下的编辑（编辑器天然不适用 D-pad，TV 验收仅覆盖入口可达；见 §六·六）。
- 桌面（Windows）入口（桌面冻结条款：只修崩不新增，一期 Android-only，桌面不显示入口）。
- 调试器（断点 / 单步）、包管理（pip install / npm install）。

## 二、现状盘点（2026-09-30 调研）

四运行时的「执行任意代码」通道现状与缺口：

| 运行时 | 现有执行通道 | 任意脚本 | stdout 回传 | 缺口 / 改造量 |
|---|---|---|---|---|
| **QuickJS**（dr2 源引擎） | `QjsRunnerPool.evalScript(code)`（`lib/services/qjs_plugin/qjs_runner_pool.dart:354`）→ one-shot 全新引擎 eval → `executePendingJobs` → dispose，返回 `{result, log}` / `{error, stack, log}`（`qjs_worker.dart:169-233`）；agent 工具 `runJs` 已在消费（`lib/services/agent/tool_executor.dart:96-125`） | ✅ 现成 | ✅ console sink 随结果回流（`qjs_worker.dart:207-208`） | **零改造可复用**。顺手修一处既有 bug：eval 路径 `_installPresetGlobals` 传的是 cacheDir，JSON5 预置实际缺失（`qjs_worker.dart:206`） |
| **Node.js**（node24 运行时插件） | 仅常驻服务模型（`ServiceManager`，`lib/services/binary_plugin/service_manager.dart:190-317`），无按次执行 API | ❌ | stderr/stdout 有 `[SVC:]` 三通道镜像可参考 | 新增 one-shot runner（`Process.start` + 流式输出 + 超时 kill）；**必须套 FUSE 绕行**（见 §四·B） |
| **php**（php-runtime 运行时插件） | 二进制落位 `<appSupport>/plugins/php/bin/php`，`Process.start` 无任何插件层拦截；现成 CLI 桥 `_bridge.php`（`plugins/php-runtime/t4_demo/_bridge.php`）实现「文件+方法+env → stdout JSON」 | ✅ 天然可跑 | ✅ 子进程 stdout 直接可读 | 仅需 one-shot 封装（与 node 共用）；裸脚本无注入，注入靠播种 `lib/spider.php`（§五） |
| **Python**（plugin_python，Chaquopy，AIDL 绑定服务） | `loadSource`（任意 .py/.pyc/.so 落盘为 sha key）+ `call(key, method, env, argsJson)` ——method 透传但**必须定义 `class Spider`**（`engine/manager.py:329` 硬检查），只能调实例方法；`callBigFile` 大输出走 fd 二通道 | ❌ 无 exec/eval 动作 | ❌ print 只进 logcat（`manager.py:129`，tag `python.stderr`），不回 Binder | **最大缺口**。需 AIDL 末尾 append 新动作 + manager 新入口 + stdout 捕获（§四·D） |

注入环境各档位（照抄现行，不新造）：

| 运行时 | 调试执行时可用的注入 |
|---|---|
| QuickJS eval 档 | ① so C 层全套：cheerio(Lexbor) / URL / Buffer / crypto / fs / zlib / DataBase(SQLite) / path / TextDecoder(GBK) / WebAssembly 等（`docs/reference/quickjs-android-api-docs.html` §23 速查表）；② 宿主 Dart 层 `JsHostApi.install()`：`req` / `http` / `local` / `cancelByTag`（`getProxy`/`js2Proxy` 在 eval 档降级，`qjs_runner_pool.dart:405`）；③ 预置 `pako`（→ so zlib）。**没有 drpy2 协议全局**（pdfh/pdfa/jsp 不在 eval 档，见 §十可扩展项） |
| Node.js | 纯 Node 24（require / fetch / fs / process 全可用），无 drpyS 服务端注入 |
| php | 裸 CLI 无注入；`require lib/spider.php` 后获得 `BaseSpider` 全家（pdfh/pdfa/pd/fetch/fetchJson/pageResult，`plugins/php-runtime/t4_demo/lib/spider.php`） |
| Python | Chaquopy 环境原样：`base.spider` 包随插件内置（`from base.spider import Spider` 直接可用）、pip 预装 requests / lxml / pycryptodome / pyquery / beautifulsoup4 / jsonpath / json5 / jinja2 / cachetools、T3 兼容桩 `LOG`/`PyUtil`；脚本目录插入 `sys.path[0]`（同源加载语义，同目录工具模块可 import）；`t4_api` 注入为空（无 site 上下文，见 §八） |

## 三、总体设计

```
┌──────────────────────────────────────────────┐
│ 我的页 → 「编程调试」入口（Android only）        │
└──────────────┬───────────────────────────────┘
               ▼
┌──────────────────────────────────────────────┐
│ WorkspaceService（新）                        │
│  · 播种 /storage/emulated/0/dsplayer/workspace│
│  · 文件 CRUD（workspace 根整树白名单，§五）      │
│  · RunLogBuffer（环形 2000 行 + revision 通知） │
└──────────────┬───────────────────────────────┘
               ▼
┌──────────────────────────────────────────────┐
│ WorkspacePage（IDE 单页，§六）                 │
│  左：目录树（VSCode 式，增删改查）               │
│  右：Tab 编辑器 + 运行条 + 控制台三态            │
├──────────────────────────────────────────────┤
│ PlaygroundRuntime.dispatch(file, runtimeId)   │
│  .py  → PyPluginBridge.execCode（§四·D 新通道）│
│  .php → OneShotRunner(php, [file])            │
│  .js  → qjs 可用? QjsRunnerPool.evalScript    │
│        : OneShotRunner(node24, [file])        │
└──────────────────────────────────────────────┘
```

- **运行时判定（自动）**：按后缀映射（**与目录层级无关**，嵌套子目录内同样生效）；`.js` 在 qjs 可用（`Pref.qjsPluginEnabled && QjsPluginManager.resolveLibPath() != null`）时走 qjs，否则回落 node，都不可用报错并给引导。手动下拉：`自动 / QuickJS / Node.js（仅 .js）/ Python（仅 .py）/ PHP（仅 .php）`——与所选语言不匹配的档位置灰。
- **可用性判定**（复用现行统一口径）：
  - qjs：`Drpy3Service.availability()` 同闸（`lib/services/drpy3/drpy3_service.dart:44-59`：`Pref.qjsPluginEnabled` + `resolveLibPath()` 非空）；
  - py：`PyPluginManager.isInstalled()` + 存储授权（`lib/services/py_plugin/py_plugin_manager.dart:71-106`）；
  - php / node：`BinaryPluginManager.scan()` 结果含对应 runtime 插件。
  - 未装 → 控制台输出引导文案 + 一键跳插件中心对应条目。
- **单任务模型**：全局同时最多一个运行任务。运行中「运行」按钮置为「停止」；php/node 退出页面即 kill 子进程；qjs/py 为同步等待型，页面退出后任务在后台跑完、输出写入全局 RunLogBuffer（回来仍可见）。
- **运行前自动保存**：dirty 文件先落盘再执行（IDE 惯例，避免「改了没保存跑出旧结果」）。

## 四、各通道执行方案

### A. js → QuickJS（零改造主路径）

- 读文件全文 → `QjsRunnerPool.instance.evalScript(code)`（60s 硬超时 `callTimeout`，超时强杀重建）。
- 结果映射：`{result, log}` → 控制台先逐条上屏 `log`，再上屏 `⇒ <result>`；`{error, stack, log}` → log + `[error] ...` + stack。
- **已知副作用（接受并明示）**：eval worker 与 dr2 源 worker 因 FFI trampoline 全局单注册**互斥拉锯**——跑一次调试 JS 会杀掉当前所有 qjs 源引擎（`qjs_runner_pool.dart:107-119` 与 `:381` 双向互杀），用户回到源列表时按现行机制自动重建（重编译，不丢数据）。控制台在任务启动时输出一行提示「已暂停 QJS 源运行引擎，返回源页面自动恢复」。
- 环境即 §二 表中 eval 档；文件执行语义 = 顶层 eval（`evaluate` + `executePendingJobs`），顶层非 async 代码同步可见 `req` 返回值（与 dr2 源内 `req()` 同步用法一致）。

### B. js → Node.js（回落）与 php（共用 OneShotRunner）

新增 `OneShotRunner`（建议落 `lib/services/binary_plugin/one_shot_runner.dart`，与 ServiceManager 同层共享占位符展开）：

- **php**：`Process.start(<appSupport>/plugins/php/bin/php, [fileAbsPath], workingDirectory: 脚本所在目录)`。php CLI 不做入口 realpath（与 `php -S` 同款幸免），无 FUSE 问题。
- **node**：`Process.start(<appSupport>/plugins/nodejs/bin/node24-arm64, args, ...)`，**必须套 FUSE 绕行**——工作区在 `/storage/emulated/0/...`，node 主模块解析逐段 realpathSync 对 FUSE 中间段 lstat=ENOENT，症状为「spawn 成功、零输出、~1.4s exit 1」（实锤见 CLAUDE.md 已知坑）。复用 `ServiceManager._rewriteNodeFuseEntry` 的三件套语义：CJS 入口生成 files 引导器；ESM 入口注入 `--preserve-symlinks --preserve-symlinks-main` 双 flag（`_isEsmEntry` 判定：`.mjs`/`.cjs` 后缀优先 → package.json type → 头部粗判）。实现上把该逻辑从 ServiceManager 提取为可复用函数（共享层根因修法，禁止复制粘贴两份）。
- 输出：stdout/stderr 各自 `Utf8Decoder(allowMalformed) + LineSplitter` 逐行流式追加 RunLogBuffer（stderr 行加 `[stderr]` 前缀），完成上屏 `退出码 N · 耗时 X.Xs`。
- 超时 60s → `proc.kill()`，控制台标 `✗ 超时`。
- 与常驻服务（drpys 的 node / T4-PHP 的 `php -S`）互不干扰：one-shot 独立进程，不占服务端口。

### C. OneShotRunner 通用约束

- 单飞行（与 §三 单任务模型一致）；
- 二进制存在性前置检查（`BinaryPluginManager.scan()`），缺失即报错引导；
- 输出环形上限 2000 行 + 单行 UI 截断（对齐 `LogRecord.clipForUi` 口径），内存不设无界缓冲（防 maxBuffer 类崩溃，py 侧曾有 10MB stdout 上限实锤）。

### D. py → 插件新增 execCode 通道（唯一动插件本的改造）

三件套，全部遵守「AIDL 新方法只能追加在接口末尾（事务码按声明序分配）」与「AIDL 双份维护」铁律：

1. **AIDL**（本体侧 `android/app/src/main/aidl/com/dsplayer/plugin/python/IPySpiderService.aidl` + 插件侧 `plugin_python/.../IPySpiderService.aidl` 末尾同步追加）：

   ```aidl
   String execCode(String fileName, String code, String workDir,
                   in ParcelFileDescriptor output);
   ```

   传**内容**而非路径：插件进程不直接读 sdcard（不与 fs_guard 白名单纠缠）；`workDir` 仅用于 `sys.path[0]` 与 `os.chdir`（同目录工具模块可 import）；`fileName` 进 `compile(filename)` 与 `__file__`（traceback 可读）。输出走 fd（复用 `callBigFile` 通道形态），无 Binder 1MB 限制。**env 注入已裁剪**（playground 无 site 上下文，`proxyUrl` 无从构造——YAGNI；后续真需要时在 AIDL 末尾再追加带 env 的新方法）。
2. **插件侧** `PySpiderService.kt`：在 `callBigFile` 之后照抄其实现形态——校验后 Binder 线程降权 → `engine.callAttr("exec_code", fileName, code, workDir, envJson)` → envelope 写 fd → 恒回 `{"success":true,"file":true}`。
3. **Python 层** `engine/manager.py` 新增 `exec_code(file_name, code, work_dir, env_json)`：

   ```python
   saved = os.getcwd()
   sys.path.insert(0, work_dir); os.chdir(work_dir)
   buf_out, buf_err = io.StringIO(), io.StringIO()
   try:
       with contextlib.redirect_stdout(buf_out), contextlib.redirect_stderr(buf_err):
           g = {"__name__": "__main__", "__file__": file_name}
           exec(compile(code, file_name, "exec"), g)
       envelope = {"success": True, "result": repr(g.get("__return__", "")),
                   "stdout": buf_out.getvalue(), "stderr": buf_err.getvalue()}
   except Exception:
       envelope = {"success": False, "stdout": ..., "stderr": ...,
                   "traceback": traceback.format_exc()}
   finally:
       os.chdir(saved); sys.path.pop(0)
   ```

   环境语义与源加载完全一致：`base.*` 可 import（Chaquopy 自动路径）、pip 预装包可用、`Spider()` 可实例化（`t4_api` 无注入，`__init__(None, None)` 合法）。
4. **本体侧** `PyPluginManager`：`execCode()` 经 `callSmart` 同款 fd 通道调用；**超时保护**——MethodChannel 调用外层 60s Timer，超时后 `unbind` → 延迟 `rebind`（插件 `onDestroy killProcess` 已有，重启插件进程是当前唯一可靠的 py 中断手段；代价是期间其它 py 源调用短暂不可用，可接受并提示）。控制台标 `✗ 超时（已重启 Python 插件进程）`。
5. fs_guard 不受影响：execCode 不读插件侧文件系统；用户脚本内自行的文件读写按现行 fs_guard 模式审计/拦截（与 py 源同权，hard 模式同样受限）。

### E. 运行结果统一 envelope

四通道在控制台收敛为统一形态：

| 段 | 形态 |
|---|---|
| 过程输出 | `[console]` / `[stdout]` / `[stderr]` 前缀逐行（qjs/py 为完成后批量上屏，php/node 为真流式——如实展示不伪装） |
| 结果值 | `⇒ <result>`（qjs 最后表达式值 / py `__return__` 约定 / php·node 无） |
| 终态 | `✓ 完成 · 1.2s · exit 0` / `✗ 超时` / `✗ 未装 QuickJS 插件 → 去安装` |

### F. py 双引擎（2026-10-04，Python 3.12 运行时插件接入）

市场新增 binary 运行时插件 `python`（Python 3.12 musl，name='python'，
`runtime="binary-runtime"`），py 文件从单引擎扩为双引擎手动可选：

| 档 | 档值 | 引擎 | 取参 | 适用 |
|---|---|---|---|---|
| 自动 | `auto` | chaquopy 优先，binary 兜底 | — | 默认 |
| Python 引擎 | `cha` | plugin_python（Chaquopy AIDL execCode） | §16.2 包装 sys.argv | hipy 源生态（base.spider + pip 预装） |
| Python 3.12 运行时 | `bin` | `python` binary 插件独立进程 | **原生 argv 零包装** | 纯脚本调试（~120ms vs cha ~2s） |

- **包结构消费**：`pyRuntime.pythonBin`（如 `bin/python3.12`）才是解释器；
  `binaries.android`（ld-musl）是**动态加载器**——musl 链接 ELF 的 interp 指向
  `/lib/...` 在 Android 不存在，**直接 exec python3.12 报 ENOENT**，必须经加载器
  执行：`ld-musl-aarch64.so.1 python3.12 <script> <args>`（插件 py.sh 同款）。
  `_pythonCommand()` 返回 `[loader, python]`（无 loader 时 `[python]` 静态链接兜底）
- BinaryPluginInfo 新增 `pyBin` 字段（pyRuntime.pythonBin 解析）；复用
  OneShotRunner（停止/超时同 php/node/sh）；auto 解析签名加 `pyBinOk`
- 选择记忆 `Pref.playgroundRuntimePy`（auto/cha/bin，一期预留键位直接复用）；
  UiActions：`editor.runtime.py.auto|cha|bin`、`editor.runtime.pick`（弹层）
- 小米 K60U 真机：bin 档 args_demo.py exit 0（119ms）；终端
  `python py/args_demo.py --help x 2` → 原生 `sys.argv` 全对（182ms）

## 五、工作区与播种

- 根目录：`/storage/emulated/0/dsplayer/workspace/`（`ServiceManager.resolveRoots()` 口径；用户感知路径 `/sdcard/dsplayer/workspace`）。**白名单 = workspace 根整树**：`js/`、`php/`、`py/` 三个种子目录之下（及根上）允许任意**嵌套子目录**（IDE 树形态），文件 CRUD 一律限 workspace 前缀内，归一后校验，拒绝 `..` 与符号链接逃逸；**新建文件后缀限 `.js/.php/.py`**（运行时按后缀判定），盘上已存在的其它文本文件可打开查看/编辑但不提供新建入口。
- **播种策略（与 `_seedT4Demo` 的差异点）**：逐文件「**只补缺失，绝不覆盖**」——种子文件存在即跳过（哪怕内容被用户改过）。理由：t4_demo 的壳文件是程序组件需随版本升级，而 workspace 的种子是用户代码起点，覆盖会毁用户修改；示例被删除后下次进入会补回，符合「示例」语义。触发：进入编程调试页时懒播种（异步，不卡 UI）。
- 种子清单：

  | 文件 | 来源 | 内容要点 |
  |---|---|---|
  | `js/hello.js` | APK assets（`assets/workspace/`） | console.log 演示 + so C 层能力演示（Buffer/URL/crypto）+ `req()` 注释示例 |
  | `js/hello_node.js` | 同上 | Node 24 演示：`process.version` / `fetch` 可用性（选 Node 运行时执行） |
  | `php/hello.php` | 同上 | `echo` + 循环演示（纯 CLI） |
  | `php/demo_spider.php` | 同上 | 源形态模板：`require __DIR__.'/lib/spider.php'` + `class DemoSpider extends BaseSpider`，演示 pdfh/fetch |
  | `php/lib/spider.php` | **php 插件包**内 `t4_demo/lib/spider.php`（`BinaryPluginManager.pluginDir('php')/t4_demo/lib/`） | php 未装则跳过播种并在文件列表标提示 |
  | `py/hello.py` | APK assets | print + `from base.spider import Spider` 实例化 + `requests` 版本打印（pip 预装演示） |

- 存储权限：播种依赖现行三件套（WRITE 运行时授权 + MANAGE_EXTERNAL_STORAGE + legacy），未授权时页面提示并引导授权（复用 py 源扫描的授权判定）。

## 六、UI 设计

原型图：[playground-prototype.html](playground-prototype.html)（三屏：竖屏·文件抽屉+CRUD 菜单 / 竖屏·运行态 / 横屏·固定侧栏分栏）。

### 一、页面流（手机宽度优先：竖屏抽屉式 / 大屏固定侧栏）

**核心决策——竖屏绝不用固定侧栏**：390dp 竖屏里一个 158px 固定侧栏会把编辑区压到每行 ~35 字符，代码没法写。参照移动端 IDE（Acode / Spck）的成熟形态：**竖屏侧栏 = 覆盖式抽屉（overlay + scrim），编辑区恒吃满屏宽；大屏（≥600dp，横屏/平板/TV）才用固定侧栏分栏**。

```
竖屏（视口宽 <600dp）——编辑区全宽是第一优先级
  ┌────────────────────────────────┐
  │ ☰  ｜ ⚡自动 ▾ ｜     ▶运行  ⋮  │ 顶栏 44px：抽屉/运行时/运行/更多
  │ hello.js • ｜ demo_fetch.js ×  │ 文件 Tab 条（多开 + ×关闭）
  │                                │
  │        编辑区（全宽）            │ 每行 ~55 字符，竖屏可用上限
  │                                │
  │ ▁▁▁ 控制台 · 上次 ✓ 0.8s ▁▁▁   │ 三态：收起 40px / 半屏 / 全屏
  └────────────────────────────────┘
  文件抽屉：☰ 唤出，overlay ~78% 宽（~300px）+ scrim 滑出，不挤压编辑区；
  「工作区」头（新建文件/新建文件夹/刷新）+ 嵌套目录树 + 选中行 ⋮ CRUD 菜单
  （重命名/删除有确认，删文件夹递归确认；空目录/空工作区给空态引导）；
  点文件 → 打开 Tab 并自动收抽屉；点 scrim / 返回键 → 收起。

横屏 / 平板 / TV（视口宽 ≥600dp）
  ┌────────┬──────────────────┬───────────┐
  │ 工作区   │  Tab 条 + 顶栏    │           │
  │ 目录树   │  编辑区           │  控制台    │
  │ (可折叠) │                  │           │
  └────────┴──────────────────┴───────────┘
  固定侧栏（折叠钮 « 收成 44px 图标条或完全收起）+ 编辑左 + 控制台右。
```

- **顶栏**：`☰` 抽屉开关（横屏时为侧栏折叠钮）｜ 当前运行时 chip（点开 §四选择弹层）｜ `▶运行 / ■停止` ｜ `⋮` 更多（保存 / 软换行 / 字号 / 清空日志 / 导出）。运行入口与运行时选择收进顶栏——竖屏不再单设运行条，纵向省一行给代码。
- **文件 Tab 条**：多文件同开（内存上限 8 个 Tab，超出 LRU 关闭最早未 dirty 的），dirty 文件名带 `•`，`×` 关闭 dirty 时确认保存/丢弃；Tab 状态会话内保留（不持久化，一期）。
- **控制台**：竖屏横跨底部、横屏占右栏，拖拽手柄三态。

### 二、编辑器（一期）

- 复用多行输入：`ClearableTextField` 变体或裸 `TextField(maxLines: null)` + monospace（等宽）+ 关软换行（行号与高亮依赖它，一期无行号则保持关闭以对齐日志列）。
- 打开文件 >2MB 拒载并提示（对齐 `text_file_loader.dart` 的 `kTextPreviewMaxBytes` 口径）。
- 保存：`⋮` 菜单 + 运行前自动保存；重命名/删除有确认。
- **手机宽度适配**：默认字号 12sp 等宽（设置项 10–16sp）；软换行默认关（横向滚动），`⋮` 可切换；**软键盘弹出时控制台自动收起、编辑区缩至键盘上缘，顶栏保持可达**（运行钮可点：先收键盘→自动保存→执行）。

### 三、控制台

- 视觉：终端风格（深色底、等宽、浅字），与亮色主题反差是刻意的（终端惯例）。
- 缓冲：`RunLogBuffer` 全局单例——环形 2000 行 + `revision` ValueListenable 合批通知 + `snapshot()` 拉取（照抄 LogBus 模式，`lib/services/log/log_bus.dart`），与 App 全局 LogBus **不合并**（运行输出不进悬浮日志）。
- 工具行：清空 ｜ 复制 ｜ 导出 txt（写 `dsplayer/workspace/.log/` 或沿用 log_exporter 落盘口径）。
- 状态行常驻：当前任务（文件 / 运行时 / ● 运行中 / 终态 + 退出码 + 耗时）。

### 四、运行时选择器

- 顶栏常驻当前档位 chip（如 `⚡自动`）；点开底部弹层（`app_sheet.dart` 风格）列出该语言可用档位，不可用档位置灰 + 副标题原因（「未安装」「已禁用」）。
- 记忆用户上次选择（按语言维度，`Pref`）。

### 五、UiActions 注册（自动化铁律）

新页面全部注册语义 id（`bindScope`，范式 `lib/services/ui_actions.dart`）：

```
workspace.drawer.toggle                    （竖屏抽屉开/收；横屏=侧栏折叠）
workspace.tree.refresh                      workspace.newfile / workspace.newfolder
workspace.rename / workspace.delete         （作用于树中当前选中项）
workspace.tab.<n> / workspace.tab.close     （Tab 切换 / 关闭）
editor.save / editor.run / editor.stop
editor.runtime.auto|qjs|node|php|py
editor.console.toggle / editor.console.clear / editor.console.copy
```

### 六、横屏与 TV

- 横屏/平板（≥600dp）：固定侧栏 + 编辑左 + 控制台右；侧栏折叠钮可收成图标条或完全收起（折叠态点击图标展开）。
- TV：一期触屏专属——入口在 TV 形态（`UiForm` 遥控模式）显示但点击后提示「请在触屏设备使用」；不投入 D-pad 焦点遍历适配。TV 支持列为观察项（可行方向：固定侧栏只读浏览 + 遥控运行）。

### 七、入口与返回导航

- **入口 = 我的页菜单列「编程调试」**：`profile_page` 菜单列，与「py 源」相邻聚簇为开发工具组，注册 `profile.menu.playground`，路由 `Routes.workspace`。不放快捷 grid（一行 5 项已满，加项挤压宽度）；插件中心一期不加入口（运行时管理在那里，但「用运行时干活」属工具场景，菜单列一级直达更顺），列为观察项。
- **返回 = 顶栏最左 `←`**：竖屏顶栏顺序 `← ｜ ☰ ｜ ⚡运行时 ▾ ｜ ⋮ ｜ ▶运行`（约 280dp，390dp 宽内可容下），横屏同构。点击 `Get.back()` 回来源页。
- **系统返回键/手势分层（`PopScope`）**：抽屉开着 → 先收抽屉；存在 dirty Tab → 弹确认（保存并退出 / 丢弃 / 取消）；否则直接返回。与壳级「返回键分层」惯例（ShellPage 先例）一致。

## 七、风险与边界

| # | 风险 | 处置 |
|---|---|---|
| 1 | qjs 调试与源引擎互斥拉锯（trampoline 单注册实锤） | 接受 + 启动时控制台明示副作用；不尝试放宽 so 约束（改 so = 改 ABI 大工程，无必要） |
| 2 | py 死循环阻塞 Binder | 60s Timer → unbind/rebind 重启插件进程（唯一可靠中断手段）；控制台明示 |
| 3 | node FUSE realpath 坑（静默 exit 1） | OneShotRunner 强制走 `_rewriteNodeFuseEntry` 同款绕行（提取共享，不复制两份） |
| 4 | 输出洪流（死循环 print / MB 级响应） | 环形 2000 行 + 单行截断 + qjs log / py fd 输出设行数上限（5000）；杜绝无界缓冲 |
| 5 | Binder 1MB | py 结果全走 fd（callBigFile 通道形态），规避 |
| 6 | AIDL 事务码错位 | 新方法**只允许 append** 在 6 个既有方法之后；本体/插件双份同改同发版 |
| 7 | workspace 逃逸（`../`、symlink） | 文件 CRUD 白名单 = workspace 根整树前缀校验（归一路径后比对），拒绝逃逸；新建后缀白名单 `.js/.php/.py` |
| 8 | 播种覆盖用户修改 | 只补缺失，绝不覆盖（与 t4_demo 升级语义刻意不同，§五） |
| 9 | 单飞行并发（qjs 互杀 / py 实例锁） | 全局单任务模型，运行中禁止第二个任务 |
| 10 | `install -r` 类场景工作区丢失 | 工作区在 sdcard，卸载/重装不清（仅用户手动清数据 + 系统清理会动）——符合「用户领地」定位 |

## 八、已知局限（如实告知用户）

- py 的 `t4_api` / 代理上下文为空：调试脚本里 `getProxyUrl()` 无意义，涉及代理播放链路的逻辑需在真实源环境验证（编程调试只覆盖「语言 + 注入环境」层）。
- qjs eval 档无 pdfh/pdfa/jsp（drpy2 协议全局为源协议专用）；调试 dr2 选择器逻辑暂需走「真源 + debug 日志」路径（§十·可扩展项 2）。
- qjs / py 的过程输出为**完成后批量上屏**（引擎模型决定），php / node 为真流式。
- 裸 php / node 无任何注入（纯语言运行时），注入演示靠播种的 `lib/spider.php`。

## 九、实施拆解

| 阶段 | 内容 | 验收 |
|---|---|---|
| **P0 壳子 + 两通道** | WorkspaceService（播种/CRUD/RunLogBuffer）+ IDE 主页（抽屉/目录树/多 Tab/控制台三态/PopScope 分层返回）+ 我的页入口 + 路由 + EditorHost（TextField 实现，埋 §十抽象）+ OneShotRunner(php) + qjs evalScript 接线（顺手修 JSON5 预置 bug） | 真机：hello.js（qjs）与 hello.php 跑通，控制台流式输出正确 |
| **P1 py 通道** | AIDL 双份 append execCode + PySpiderService 实现 + manager.exec_code + 本体超时重启 | 真机：hello.py 跑通（print 上屏、Spider 可实例化）；死循环 60s 被杀且插件进程恢复 |
| **P2 node 通道** | OneShotRunner(node) + FUSE 绕行共享提取 | 真机：hello_node.js 跑通（CJS 与 ESM 各验一例）；sdcard 路径不静默 exit 1 |
| **P3 打磨** | UiActions 全量注册 / 导出 / 横屏分栏 / demo_spider.php / 未装引导 / 记忆运行时选择 | 自动化脚本全程 id 驱动；真机全语言 hello 矩阵回归 |

门禁：`flutter analyze` 0 error + 相关测试文件（播种 / 判定 / OneShotRunner 参数拼装 / envelope 映射各留最小单测）；py 通道另需插件侧 `assembleRelease` 双处版本号同步 + 市场三件套（升版本 / 上架 / 文档）。

## 十、技术栈与包体积（编辑器实现选型）

Android arm64 基线 17.6MB（v0.7.5 出包口径），本节回答「编辑器用什么技术栈、包体涨多少、要不要拆成插件」。

### 一、候选对比

| 方案 | 体积增量（下载包） | 高亮 | 移动端适配 | 关键风险 |
|---|---|---|---|---|
| **A. 原生 `TextField` + mono**（一期采用） | ≈0 | 无 | 完美（原生 IME/手势/无障碍/键盘避让） | 无行号/高亮；数万行大文件 rebuild 偏慢（调试场景文件 <50KB，可忽略） |
| B. `re_editor`（纯 Flutter，highlight 内核） | ~0.3–0.6MB（AOT+词表，以实测为准） | 有 | 好（仍走原生 IME） | 新增依赖走弱网三步铁律 |
| C. WebView + Monaco（VSCode 内核） | +1.5–3MB（资产） | 最强 | **差——Monaco 官方不支持移动浏览器**：软键盘 IME/组合输入与触屏滚动适配缺失，硬上会出「键盘弹起错位、组合输入丢字」类硬伤 | 桥接复杂、WebView 冷启 1s 级、运行时内存 +30–60MB、桌面 WebView 已知 native 崩溃（桌面正好隐藏入口） |
| D. WebView + CodeMirror 6 | +0.2–0.5MB | 强（次 Monaco） | 好（为移动浏览器而生，IME/触屏处理三者最佳） | JS↔Dart 桥（内容同步/undo/主题）；WebView 形态共通成本同 C 但量级小 |

### 二、结论（三步走）

1. **一期 = 方案 A**（已由方案 B 取代）：编辑区收敛为 `EditorHost` 抽象 widget，内部 `TextField` 实现——+0 体积先行落地四运行时通道主体。
2. **二期 = 方案 B（re_editor 内置，✅ 2026-10-01 定案实施）**：实测 arm64 增量 **+186KB**（17,796,864 → 17,987,620 B，红线 ≤0.5MB 内），re_editor 0.10.0 + re_highlight 0.0.3（自带内核，js/php/py 三语言 mode），`EditorHost` 接口面向后兼容（调用点仅多传 `lang`/`wordWrap`），高亮主题跟随亮暗（atom-one-light/dark），`Pref.playgroundSoftWrap` 键位二期生效。js/py 高亮 K60U 真机截图实证。**弹层已知坑**（随本条入库）：fork 的 showModalBottomSheet 内查 fork 自己的 Material/MaterialLocalizations 类型——测试环境必须 fork+官方 delegates 双注册（真机 main.dart 天然双注册）；弹层内裸 InkWell/Slider 禁用（GestureDetector 或局部 Material 包裹，回归闸 test/app_sheet_material_test.dart）。
3. **体积红线否掉 B 时 = 方案 D 做成「编辑器增强包」插件**（即用户提议的插件化拆分，但组件选 CM6 而非 Monaco，原因见上表）：
   - 形态：市场资源条目（zip：`index.html + cm6 bundle`，约 0.3MB），下载解压到 `files/plugins/editor_cm6/`；`EditorHost` 探测到该包即切换 WebView 实现（`loadUrl(file://…)`，file:// 通道已有文本直通预览的实锤先例），未装回落方案 A——base 包体积恒为 0。
   - 桥接面刻意收窄（~百行）：`JavascriptChannel`（编辑器→Dart：onChanged / Ctrl+S 保存）+ `runJavaScript`（Dart→编辑器：setText / setTheme / setFontSize）；主题色从 `AppColors` 日/夜双轨映射进 CM6 CSS 变量。
   - 市场类型为二期设计点：现有 apk / zip(source/server/live) / binary-runtime 之外需新增「资源包」语义（或复用 zip 条目加 manifest 字段），落地前对照 `PluginImportKind` 分流实现。
- **Monaco（方案 C）明确否决**：「VSCode 同款」在手机上不成立——移动端软键盘与触屏是官方不支持的硬伤，体积还是 CM6 的 5 倍以上；桌面（Windows）因 WebView 已知崩溃与桌面冻结条款本来就不涉及。

### 三、包体核算口径

- 上述增量均指 **arm64 拆分包下载体积**；Dart 依赖进 `libapp.so`（受 AOT 与混淆影响），JS/HTML 资产按 deflate 原样进 APK，两者口径不同、不能混算。
- 评估动作固定：改动前后各跑一次 `flutter build apk --release --split-per-abi --obfuscate --split-debug-info=build/symbols --no-pub`，对比 `pack/dist` 产物字节数（基线 17.6MB）。
- 运行时内存增量不进包体但同属体验成本：Monaco +30–60MB / CM6 +20–40MB（WebView 进程），低端盒子（TV 盒子 / RK3566）需真机验证后才可放开。

## 十二、实施规格（代码级，单会话全量实施依据）

> 本节为实施 agent 的唯一对接事实源：所有新文件、类签名、既有代码改造点均在此定死。
> 现状摘录的行号以 2026-09-30 工作区为准，实施时以内容定位（行号可能漂移）。

### 十二.0 新增/改动文件清单

```
新增 lib/services/workspace/workspace_service.dart      播种 + 文件 CRUD + 防逃逸
新增 lib/services/workspace/run_log_buffer.dart          控制台环形缓冲
新增 lib/services/workspace/playground_runtime.dart      运行时分发（四通道）
新增 lib/services/binary_plugin/one_shot_runner.dart     php/node 按次执行
新增 lib/services/binary_plugin/node_fuse_bypass.dart    FUSE 绕行（自 service_manager.dart 提取）
新增 lib/pages/workspace/workspace_controller.dart       GetX controller
新增 lib/pages/workspace/workspace_page.dart             IDE 单页（竖屏/横屏分叉）
新增 lib/pages/workspace/widgets/file_tree.dart          目录树 + CRUD 菜单 + 抽屉壳
新增 lib/pages/workspace/widgets/editor_host.dart        编辑器抽象（一期 TextField 实现）
新增 lib/pages/workspace/widgets/console_panel.dart      控制台三态
新增 lib/pages/workspace/widgets/runtime_sheet.dart      运行时选择底部弹层
新增 assets/workspace/hello.js|hello_node.js|hello.php|demo_spider.php|hello.py   种子（内容见 §十三）
新增 test/workspace_seed_test.dart / workspace_runtime_dispatch_test.dart
     test/one_shot_args_test.dart / run_log_buffer_test.dart
改   lib/services/binary_plugin/service_manager.dart     FUSE 函数族改为调 NodeFuseBypass（行为零变化）
改   lib/router/app_pages.dart                           Routes.workspace + GetPage（:39/:95 附近照 pySources 模式）
改   lib/pages/profile/profile_page.dart                 菜单列加「编程调试」行 + bindScope 'profile.menu.playground'
改   lib/services/py_plugin/py_plugin_manager.dart       execCode() + 超时 unbind/rebind
改   android/.../aidl/.../IPySpiderService.aidl（两份）    末尾 append execCode（§十二.6）
改   plugin_python/.../PySpiderService.kt                execCode 实现（§十二.6）
改   plugin_python/.../engine/manager.py                 exec_code 入口（§十二.6）
改   android/.../PyPluginBridge.kt                       execCode handler（§十二.6）
改   lib/services/qjs_plugin/qjs_worker.dart             顺手修 JSON5 预置传参 bug（:206 cacheDir → bundle 目录）
```

### 十二.1 WorkspaceService（`GetxService`，`Get.put` 常驻）

```dart
class WorkspaceNode {
  final String rel;          // 相对 workspace 根，如 'js/hello.js'、'php/lib'
  final String name;         final bool dir;
  final int size;            final DateTime mtime;
  final List<WorkspaceNode> children;   // dir 时非空（已排序：目录先、名称升序）
}

class WorkspaceService extends GetxService {
  /// 懒播种 + 列目录合一入口（页面 initState 调一次）。
  /// [seeded]=false 时 [reason] 为可展示文案（存储权限未授等）。
  Future<({bool seeded, String? reason, List<WorkspaceNode> tree})> ensureReady();

  Future<String> readFile(String rel);
  Future<void> writeFile(String rel, String content);     // 保存
  Future<void> createFile(String rel, {String? template}); // template = 种子模板名或 null（空文件）
  Future<void> createDir(String rel);
  Future<void> rename(String rel, String newName);         // 同目录内改名
  Future<void> delete(String rel);                          // 文件或目录（递归）

  /// 后缀→语言目录：.js→'js' .php→'php' .py→'py'，其余 null（新建后缀白名单校验用）
  static String? langOf(String fileName);
  /// 路径归一（posix join + realpath 语义）后必须以 workspace 根为前缀——CRUD 全部经此校验，拒绝 `..` 与逃逸
  String? normalizeRel(String rel);
}
```

- 工作区根：`${ServiceManager.resolveRoots() 的 sdcard}dsplayer/workspace/`（Android=`/storage/emulated/0/dsplayer/workspace/`）；`resolveRoots()` 见 `service_manager.dart:665-672`。
- 播种规则（§五）：**逐文件只补缺失，绝不覆盖**；`php/lib/spider.php` 的源 = `BinaryPluginManager.pluginDir('php')/t4_demo/lib/spider.php`（php 未装则跳过该项，不视为播种失败）。种子文本从 `assets/workspace/` 经 `rootBundle.loadString` 读。
- `delete` 后须刷新 UI 树并关闭对应 Tab；被删的是当前打开文件时切到下一个 Tab。

### 十二.2 RunLogBuffer（全局单例，照 LogBus 模式）

```dart
enum RunLogLevel { out, err, result, system, status }  // stdout / stderr / ⇒结果 / ※系统提示 / 状态行

class RunLogLine { final DateTime ts; final RunLogLevel level; final String text; }

class RunLogBuffer {
  RunLogBuffer._();
  static final instance = RunLogBuffer._();
  final ValueNotifier<int> revision = ValueNotifier<int>(0);   // 合批通知（帧级去重：同一事件循环内多次 append 只 notify 一次）
  List<RunLogLine> snapshot();                                  // UI 拉取
  void append(RunLogLevel level, String text);                  // 多行文本按 \n 拆行逐条入
  void clear();
  // 环形上限 2000 行（FIFO 淘汰）+ dropped 计数；单行 >4000 字符截断（clipForUi 同口径）
}
```

### 十二.3 PlaygroundRuntime（四通道分发）

```dart
enum PlaygroundRuntimeId { auto, qjs, node, php, py }

class PlaygroundRunResult {
  final bool success;          final bool timedOut;
  final int? exitCode;         // php/node 有；qjs/py 无
  final String? result;        // qjs 最后表达式 / py `_result` 约定（repr 后）
  final String? error;         final Duration elapsed;
}

/// [onLine] 仅 php/node 逐行回调（真流式）；qjs/py 由实现批量 append 后一次回调完成
Future<PlaygroundRunResult> runPlaygroundFile({
  required String absPath,            // workspace 内绝对路径
  required PlaygroundRuntimeId id,    // auto 已在调用前解析为具体档位
  required void Function(RunLogLevel, String) onLine,
});
```

- **auto 解析**（在 controller 内做，产出具体档位 + 可用性）：`.py→py`、`.php→php`、`.js→`（qjs 可用 ? qjs :（node 可用 ? node : 报错））。可用性判定：
  - qjs：`Pref.qjsPluginEnabled && await QjsPluginManager.instance.resolveLibPath() != null`（与 `Drpy3Service.availability()` 同闸，文案自写：`'未安装/已停用 QJS 引擎插件，可在「插件」页处理'`）；
  - py：`await PyPluginManager.instance.isInstalled()` + 存储授权（`py_plugin_manager.dart:71-106` 模式）；
  - php / node：`BinaryPluginManager.instance.scan()` 结果存在 id 为 `'php'` / `'nodejs'` 的 runtime 插件（占位符口径 `__plugin:php__`/`__plugin:nodejs__`，`service_model.dart:155-173`）。
- **qjs 通道**：`final r = await QjsRunnerPool.instance.evalScript(code);`（签名见 §附录 A.4；`r` = `{result, log:[...]}` 或 `{error, stack?, log:[...]}`，log 为 String 列表）。映射：log 逐条 `out` → `result` 上屏 `⇒ `（`result` 行）→ error/stack 上屏 `err`。**运行前 append 一条 system 提示**：`※ 已暂停 QJS 源运行引擎，返回源页面自动恢复`。`QjsException`（含超时）→ `error` + `timedOut`（消息含「超时」时）。evalScript 已含 60s callTimeout 与互杀逻辑，壳子不重复处理。
- **php 通道**：`OneShotRunner.run(executable: '<appSupport>/plugins/php/bin/php', args: [absPath], workingDirectory: dirname(absPath), onLine: ...)`。
- **node 通道**：`OneShotRunner.run(executable: '<appSupport>/plugins/nodejs/bin/node24-arm64', args: await NodeFuseBypass.rewriteArgs([absPath], sdcardRoot: roots.sdcard), workingDirectory: dirname(absPath), onLine: ...)`。
- **py 通道**：`PyPluginManager.instance.execCode(fileName: name, code: text, workDir: dirname(absPath))`（§十二.6），envelope 的 stdout/stderr 逐行 append，`result` → `⇒`。
- 单飞行互斥在 controller（`_running` 标志），不在 runtime 层。

### 十二.4 OneShotRunner

```dart
class OneShotResult { final int? exitCode; final Duration elapsed; final bool timedOut; }

class OneShotRunner {
  /// 逐行流式（stdout 与 stderr 分序回调，stderr 行由调用方标 level=err）；
  /// UTF-8 解码 allowMalformed + LineSplitter；timeout 到点 kill 进程并返回 timedOut=true。
  /// 环形缓冲由调用方（RunLogBuffer）承担，这里不缓存全文——无 maxBuffer 类风险。
  static Future<OneShotResult> run({
    required String executable,
    required List<String> args,
    String? workingDirectory,
    Map<String, String> environment = const {},   // includeParentEnvironment 保持 true
    required void Function(String line, bool isStderr) onLine,
    Duration timeout = const Duration(seconds: 60),
  });
}
```

- 二进制存在性由调用方（availability 判定）保证，runner 内 `File(executable).existsSync()` 兜底抛可读异常。
- `Process.start` + `stderr` 合并等待：`stderr` 行也走 `onLine`；进程退出码取 `proc.exitCode`。

### 十二.5 NodeFuseBypass（自 ServiceManager 提取，行为零变化）

把 `service_manager.dart:722-854` 的以下静态成员**原样搬移**至 `node_fuse_bypass.dart` 并公开（私有名去下划线）：`_rewriteNodeFuseEntry→rewritePlan`（保留原签名吃 `ServiceLaunchPlan`+`PlaceholderRoots`，ServiceManager 原调用点改一行委托）、`_injectPreserveSymlinks→injectPreserveSymlinks(List<String> args)`、`_isEsmEntry→isEsmEntry`、`_resolveCjsDirEntry→resolveCjsDirEntry`、`_looksLikeEsm→looksLikeEsm`、`_ensureNodeFuseBootstrap→ensureBootstrap`、`_nodeFuseBootstrap→bootstrapScript`。另加供 OneShotRunner 用的新入口：

```dart
class NodeFuseBypass {
  /// 对「参数列表里指向 sdcard 的 .js/.mjs 入口」做绕行改写，返回改写后的参数列表
  /// （ESM 注双 flag / CJS 生成 files 引导器）。非 sdcard 入口原样返回。
  static Future<List<String>> rewriteArgs(List<String> args, {required String sdcardRoot});
}
```

搬移必须零语义改动（现有 drpys 服务链路回归靠既有全量测试兜底）；`_rewriteNodeFuseEntry` 保留为 ServiceManager 内对共享层的薄包装，ServiceLaunchPlan/PlaceholderRoots 类型不改。

### 十二.6 py 通道三件套（现状摘录 + 目标代码）

**A. AIDL 末尾 append**（两份同改：本体 `android/app/src/main/aidl/com/dsplayer/plugin/python/IPySpiderService.aidl`、插件 `plugin_python/app/src/main/aidl/com/dsplayer/plugin/python/IPySpiderService.aidl`；现状全文见附录 A.1，新方法**只能 append 在 callBigFile 之后**——事务码按声明序分配）：

```aidl
    // 编程调试通道（docs/plugin/PLAYGROUND-DESIGN.md §十二.6，engine>=1.1.4）：
    // 执行任意 Python 代码片段。传内容而非路径（插件进程不读 sdcard，与
    // fs_guard 无涉）；work_dir 注入 sys.path[0] 并临时 chdir（同目录模块可
    // import）。完整 envelope {"success","result","stdout","stderr","error",
    // "traceback"} 写入 output fd，恒返回 {"success":true,"file":true,"size":n}。
    String execCode(String fileName, String code, String workDir,
        in ParcelFileDescriptor output);
```

**B. 插件侧 `PySpiderService.kt`**（在 `callBigFile` 实现 :165-183 之后照抄其形态追加）：

```kotlin
        override fun execCode(
            fileName: String?, code: String?, workDir: String?,
            output: ParcelFileDescriptor?,
        ): String {
            if (code.isNullOrEmpty()) return """{"success":false,"error":"code required"}"""
            if (output == null) return """{"success":false,"error":"output pfd required"}"""
            // 压权兜底同 call（幂等，Binder 线程复用后持续生效）
            Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
            // envelope 由 Python 层全 catch 构造（成功/异常均含 stdout/stderr），
            // Kotlin 只透传写 fd——不经 Binder 回包，无 1MB 上限
            val resp = try {
                engine.callAttr(
                    "exec_code", fileName ?: "<playground>", code, workDir ?: "",
                ).toString()
            } catch (e: Exception) {
                Log.w(TAG, "execCode failed: $e")
                """{"success":false,"error":"${e.message?.replace("\"", "'")}"}"""
            }
            val bytes = resp.toByteArray(Charsets.UTF_8)
            return try {
                ParcelFileDescriptor.AutoCloseOutputStream(output).use { it.write(bytes) }
                """{"success":true,"file":true,"size":${bytes.size}}"""
            } catch (e: Exception) {
                Log.w(TAG, "execCode write failed: $e")
                """{"success":false,"error":"${e.message?.replace("\"", "'")}"}"""
            }
        }
```

**C. Python 层 `engine/manager.py`**（`exec_code` 与 `call` 同级追加；import 区 :15-29 需补 `import contextlib`、`import io`；现有 `call`/`_wrap_resp` 形态见附录 A.2）：

```python
def exec_code(file_name: str, code: str, work_dir: str) -> str:
    """编程调试通道：执行任意代码，stdout/stderr 捕获进 envelope。
    与源加载同环境：base.* 可 import（Chaquopy 自动路径）、pip 预装包可用、
    work_dir 进 sys.path[0] 并临时 chdir（同目录模块可 import）。
    结果值约定：脚本内给 _result 赋值 → envelope.result = repr(_result)。
    """
    out_buf, err_buf = io.StringIO(), io.StringIO()
    saved_cwd = None
    added = False
    try:
        if work_dir and os.path.isdir(work_dir):
            saved_cwd = os.getcwd()
            os.chdir(work_dir)
        if work_dir:
            work_dir = os.path.abspath(work_dir)
            if work_dir not in sys.path:
                sys.path.insert(0, work_dir)
                added = True
        globs = {"__name__": "__main__", "__file__": file_name}
        with contextlib.redirect_stdout(out_buf), contextlib.redirect_stderr(err_buf):
            exec(compile(code, file_name, "exec"), globs)
        return json.dumps({
            "success": True, "result": repr(globs.get("_result")),
            "stdout": out_buf.getvalue(), "stderr": err_buf.getvalue(),
        }, ensure_ascii=False)
    except Exception as e:
        return json.dumps({
            "success": False, "error": str(e),
            "stdout": out_buf.getvalue(), "stderr": err_buf.getvalue(),
            "traceback": traceback.format_exc(),
        }, ensure_ascii=False)
    finally:
        if added:
            try:
                sys.path.remove(work_dir)
            except ValueError:
                pass
        if saved_cwd is not None:
            try:
                os.chdir(saved_cwd)
            except Exception:
                pass
```

**D. 本体侧 `PyPluginBridge.kt`**（MethodChannel handler 区追加 `"execCode"` 分支，临时文件生命周期完全复用 `callViaFile` 的范式——现状见附录 A.3）：

```kotlin
"execCode" -> {
    val fileName = call.argument<String>("fileName") ?: "<playground>"
    val code = call.argument<String>("code") ?: ""
    val workDir = call.argument<String>("workDir") ?: ""
    // 编程调试的 stdout 理论无界：恒走 fd 通道，不经普通 Binder 回包
    val s = requireService()
    val dir = File(appContext!!.cacheDir, "py_big").apply { mkdirs() }
    sweepStaleBigFiles(dir)
    val tmp = File(dir, "py_big_${System.nanoTime()}.json")
    var handed = false
    try {
        val pfd = ParcelFileDescriptor.open(tmp, ParcelFileDescriptor.MODE_CREATE
            or ParcelFileDescriptor.MODE_TRUNCATE or ParcelFileDescriptor.MODE_WRITE_ONLY)
        val resp = try { s.execCode(fileName, code, workDir, pfd) }
                   finally { runCatching { pfd.close() } }
        if (resp.isNullOrEmpty()) {
            throw IllegalStateException("插件版本过旧，不支持编程调试（请升级 Python 引擎插件 ≥1.1.4）")
        }
        val json = org.json.JSONObject(resp)
        if (json.optBoolean("file") != true || json.optBoolean("success") != true) return@invokeMethod resp
        handed = true
        """{"success":true,"bigFile":"${tmp.absolutePath.replace("\\", "\\\\")}",""" +
            """"size":${json.optInt("size")}}"""
    } finally {
        if (!handed) tmp.delete()
    }
}
```

（若 handler 结构非 lambda 直返形态，以 `call` 分支的现有写法对齐，语义不变：恒走 fd、旧插件报「版本过旧」。）

**E. Dart 侧 `PyPluginManager.execCode`**：

```dart
class PyExecResult {
  final bool success; final String? result, error, traceback;
  final String stdout, stderr;   // 完整文本（批量上屏由调用方拆行）
}

Future<PyExecResult> execCode({
  required String fileName, required String code, required String workDir,
}) async {
  // 1) channel.invokeMethod('execCode', {...}) → {bigFile, size}
  // 2) File(bigFile).readAsString(utf8) → JsonUtils.parse → 删临时文件
  // 3) envelope → PyExecResult（缺字段容错）
  // 超时：整体 .timeout(60s)，onTimeout 时 unbind() + 延迟 500ms rebind（复用
  // 现有 bind/wake 通道；插件 onDestroy killProcess 已有，重启插件进程是唯一
  // 可靠的 py 中断手段）→ 抛 TimeoutException('已重启 Python 插件进程')
}
```

### 十二.7 Pref 键（`lib/utils/storage_pref.dart` 照现有模式追加）

| 键 | 默认 | 语义 |
|---|---|---|
| `playgroundRuntimeJs` | `'auto'` | .js 运行时（auto/qjs/node） |
| `playgroundRuntimePhp` / `playgroundRuntimePy` | `'auto'` | 固定档位（现仅 auto，留键位） |
| `playgroundFontSize` | `12.0` | 编辑器字号（10–16） |
| `playgroundSoftWrap` | `false` | 软换行开关 |

### 十二.8 入口与路由接入点

- `lib/router/app_pages.dart`：`:39` 附近加 `static const String workspace = '/workspace';`，`:95` 附近照 `GetPage(name: pySources, ...)` 模式注册 `WorkspacePage`。
- `lib/pages/profile/profile_page.dart`：菜单列「Py 源管理」行（`:871-876`，`_menuRow(icon: Icons.code_outlined, ...)`）之后插一行「编程调试」（icon 建议 `Icons.terminal_outlined`，subtitle「js / php / py 运行沙盒」），`onTap: () => Get.toNamed(Routes.workspace)`；`initState` 的 `bindScope('profile', ...)` 内加 `'profile.menu.playground'`。

### 十二.9 测试与门禁

- 新增四个测试文件（§十二.0 清单）：播种只补缺失/防逃逸/`langOf`、auto 解析与未装文案、OneShotRunner 参数拼装（含 `rewriteArgs` 对 sdcard 入口的 ESM 双 flag / CJS 引导器两分支）、RunLogBuffer 环形上限与合批 revision。
- 收尾门禁一次性过：`flutter analyze --no-pub` 0 error + 全量 `flutter test --no-pub`（提交/发版前才跑，中途迭代只跑相关文件）。

## 十三、种子文件内容（`assets/workspace/`，全文照抄）

`js/hello.js`：

```js
// DsPlayer 编程调试 · JS 示例（QuickJS 运行时）
// console 输出到下方控制台；脚本内最后一个表达式的值会作为结果显示（⇒ 行）。
console.log("Hello from DsPlayer QuickJS!");

// so 内置 C 能力：cheerio(Lexbor) / URL / Buffer / crypto / fs / zlib
// 开箱即用（速查表见 docs/reference/quickjs-android-api-docs.html §23）。
const u = new URL("https://example.com/a?b=1");
console.log("query b =", u.searchParams.get("b"));
console.log("md5 =", crypto.createHash("md5").update("dsplayer").digest("hex"));

// 宿主注入：req / http / local（与 dr2 源同款；getProxy 在调试档降级）
// const r = req("https://httpbin.org/get");
// console.log(r.content);
```

`js/hello_node.js`（切「Node.js」档运行）：

```js
// DsPlayer 编程调试 · Node.js 运行时示例
// 完整 Node 24：require / fetch / fs / process 全可用（无 drpy 注入）。
console.log("Hello from Node", process.version);
console.log("fetch 可用:", typeof fetch === "function");
_result = 6 * 7;   // Node 档不经 evalScript，_result 约定仅 py 生效；此处演示注释
```

（node 通道无 `_result` 语义——上文件末行注释仅作说明，实施照抄即可。）

`php/hello.php`：

```php
<?php
// DsPlayer 编程调试 · PHP 示例（php CLI，裸运行时无注入）
echo "Hello from DsPlayer PHP!\n";
for ($i = 1; $i <= 3; $i++) {
    echo "tick $i\n";
}
```

`php/demo_spider.php`（源形态模板，php 插件装好后 lib/spider.php 由播种补齐）：

```php
<?php
// 源脚本形态示例：与 t4_demo 源同构。require lib/spider.php 获得 BaseSpider
// （htmlParser/pdfh/pdfa/pd/fetch/fetchJson/pageResult）。
require_once __DIR__ . '/lib/spider.php';

class DemoSpider extends BaseSpider {
    public function name() { return 'demo'; }
    // homeContent/categoryContent/detailContent/playerContent/searchContent ...
}

echo "BaseSpider 可用: ", get_class(new DemoSpider()), "\n";
```

`py/hello.py`：

```python
# DsPlayer 编程调试 · Python 示例
# print 输出到下方控制台；给 _result 赋值 → 控制台 "⇒" 行显示其 repr。
print("Hello from DsPlayer Python!")

# hipy 源同款环境：base.spider 随插件内置，直接 import
from base.spider import Spider
s = Spider()
print("Spider 实例:", type(s).__name__)

# pip 预装可直接用：requests / lxml / pycryptodome / pyquery /
# beautifulsoup4 / jsonpath / json5 / jinja2 / cachetools
import requests
print("requests:", requests.__version__)

_result = s   # ⇒ <base.spider.Spider object at 0x...>
```

（`php/lib/spider.php` 不入 assets——播种时从 php 插件包 `t4_demo/lib/spider.php` 拷贝，见 §十二.1。）

## 十四、实施顺序与验收清单（单会话全量）

> 依赖顺序排列；每步的「验证」是继续下一步的前置条件。改动面验证只跑相关测试文件，analyze + 全量 test 收尾跑一次。

| # | 步骤 | 内容 | 验证 |
|---|---|---|---|
| 1 | FUSE 提取 | `node_fuse_bypass.dart` 搬移（§十二.5） | analyze + 既有全量测试不红（行为零变化） |
| 2 | 基建 | `run_log_buffer.dart` + `one_shot_runner.dart` + 单测 | `flutter test --no-pub test/run_log_buffer_test.dart test/one_shot_args_test.dart` |
| 3 | 工作区 | `workspace_service.dart` + assets 种子（§十三全文）+ 播种/防逃逸单测 | 同上 `workspace_seed_test.dart` |
| 4 | 运行时层 | `playground_runtime.dart`（qjs/php 两通道先接）+ dispatch 单测 | `workspace_runtime_dispatch_test.dart` |
| 5 | UI | controller + page + file_tree/editor_host/console_panel/runtime_sheet + 路由 + 我的页入口 + UiActions 全表（§六·五） | analyze；真机：入口可达 → 播种出现 → 抽屉/Tab/控制台可操作（`adb shell ls /storage/emulated/0/dsplayer/workspace` 确认播种） |
| 6 | qjs+php 真机验收 | hello.js（qjs）与 hello.php 跑通 | 控制台输出正确（qjs 有互杀提示；php 流式） |
| 7 | py 通道 | AIDL 两份 append → PySpiderService.kt → manager.py → PyPluginBridge.kt → PyPluginManager.execCode；插件双处版本 1.1.3→1.1.4（`versionName/versionCode` + `assets/plugin.json` 的 `pluginVersion`） | 插件 `assembleRelease` 成功（`checkPluginVersion` 闸过）；真机 hello.py：print 上屏、`Spider()` 实例化、`_result` ⇒ 行 |
| 8 | py 死循环 | 真机跑 `while True: pass` | 60s 超时被杀、控制台提示已重启插件进程、再跑恢复正常 |
| 9 | node 通道 | OneShotRunner(node) + rewriteArgs | 真机 hello_node.js（CJS）+ 新建 `.mjs` 文件验 ESM 双 flag 分支；sdcard 路径不静默 exit 1 |
| 10 | CRUD/状态打磨 | 新建/重命名/删除/防逃逸/空态/未装引导/dirty 确认/横屏分栏 | UiActions 全链 `action tap` 驱动 + 截图 |
| 11 | 收尾门禁 | `flutter analyze --no-pub`（0 error）+ 全量 `flutter test --no-pub` | 全绿 |
| 12 | 交付物 | py 插件 release 包拷 `pack/dist/DsPlayer-Python-plugin-1.1.4-arm64.apk`；本体会话另行发版（若用户要求） | 三处 md5 对账（pack/dist = 市场 = 索引）仅当同步市场时 |

- 真机验证遵守设备优先级（数据线 K60 Ultra > 无线 > 模拟器），调试走 `tools/dev.ps1` 热重载会话 + UiActions id 驱动，**禁坐标盲点**；py 插件改动的真机验证需 `adb install -r` 新插件 APK 后重进页面。
- 老本体 × 新插件兼容：`execCode` 是新事务码，旧插件收到会 null/异常 → 统一报「插件版本过旧（需 ≥1.1.4）」（§十二.6 D）；新本体不调用旧插件以外的任何新通道，无启动期风险（**非** qjs so 那类启动即崩的 ABI 耦合）。

## 十五、后续可扩展（按需立项，非本稿范围）

1. **编辑器高亮/增强**：按 §十 选型路线推进——先试评 re_editor 内置，体积红线否掉则做 CM6「编辑器增强包」市场条目。
2. **drpy2 预载档**：eval 消息协议加 `flags=preload_drpy2`，eval worker 先 evaluate drpy2.min.js 再执行用户代码——调试 pdfh 选择器。改造点在 `qjs_worker.dart` cmd:'eval' 分支，量小，可随第一个真实需求一起做。
3. **TV 只读运行**：文件列表 + 运行 + 控制台可用 D-pad 完成（编辑除外）。
4. **node 常驻 REPL / php -a 交互模式**：真交互式终端（流式 stdin/stdout），量大，当前「编辑-运行」循环已覆盖主场景。

## 十六、终端 tab（带参执行，2026-10-03 已实施）

> 动机（用户）：「运行」按钮恒等价 `python hello.py`，没法 `python hello.py --help`。
> 方案 = 控制台双 tab：**输出 / 终端**（§十五.4 的「真交互式终端」仍留后续，本节是
> 「命令行式带参执行」，单飞行/停止/超时/日志缓冲全复用现有机制）。

### 16.1 命令格式与边界

```
<解释器别名> <工作区文件> [参数...]
```

- 别名：`python`|`py`→py 通道；`node`|`js`→js 通道（按当前 js 运行时偏好，与运行按钮一致）；`php`→php 通道
- 内建：`help`（用法）、`clear`（清屏）；空输入忽略
- 文件：工作区相对路径，经 `normalizeRel` 白名单（拒 `..`/绝对路径），后缀必须与解释器匹配
- 参数：引号感知切分（`splitQuotedTokens`，成对单/双引号内空白保留、剥引号、`""` 产出空参数）——`splitArgs` 是纯空白切分会把 `"a b"` 拆碎，故不复用
- **明确不做**：管道/重定向/裸系统命令/交互式 stdin（§十五.4 的范围）

### 16.2 argv 各通道语义（qjs/py 本体侧包装，零插件改动）

| 通道 | 实现 | 脚本内取参 |
|---|---|---|
| php | `php file.php args...` 原生透传 | `$argv` |
| node | `node file.js args...` 原生透传（FUSE 绕行含全部 args） | `process.argv` |
| py | 包装代码：`sys.argv = [...]` 后 `exec(compile(open(file).read(), file, "exec"), globals())` | `sys.argv` |
| qjs | 脚本头前缀：`globalThis.process = {argv:[...]}` + `globalThis.scriptArgs`（globalThis 赋值不与用户声明冲突） | `process.argv` / `scriptArgs` |

- py 包装的 `globals()` 透传是关键：`_result` 约定落回 exec_code 读得到的 globs，⇒ 行不失效；
  `exec_code` 是直接 `exec(code)` 不落盘（manager.py:780），故本体侧包装零风险
- **普通「运行」按钮与终端两入口行为统一**：args 恒注入（空表也注入），qjs/py 脚本可无条件读
  `process.argv` / `sys.argv`；构造器 `qjsArgvPrelude` / `pyArgvWrapper` 为纯函数（单测覆盖，
  jsonEncode 产物直接内嵌 = JSON 字面量 Python 全兼容、天然防注入）

### 16.3 UI 与状态（console_panel / workspace_controller）

- 工具行标题位换双 tab（输出/终端）；日志共用 `RunLogBuffer`——终端执行的输出切回输出 tab 仍在
- 终端输入行：`$` 前缀 + TextField（回车/发送钮/`editor.term.run` 三通道同入口）+ 运行中变停止钮；
  历史 chips 行（会话内存 20 条去重置尾，点按回填）
- 终端执行 echo `$ <命令>`（system 级）后走共享骨架 `_runResolved`（与 `run()` 同一段：运行时解析/
  qjs 互杀提示/终态）；错误（未知命令/缺文件/后缀不符/路径越界/文件不存在）全走日志区红行 + 状态行
- **键盘豁免**：竖屏「键盘弹出自动收起控制台」仅在输出 tab 生效——终端 tab 打字时控制台必须留在屏上；
  切入终端 tab 时收起态（0）自动抬半屏（1）
### 16.4 shell 回落（未知命令 → sh -c，2026-10-03 二期拍板方案 A）

- 动机：终端不止要跑脚本，还要 `ls`/`grep`/管道这类 shell 日常。方案 A = **未知命令自动回落
  `/system/bin/sh -c`**——解释器+文件的合法形态已被解析器全部拦截，走到「未知命令」的输入即
  shell 意图，无需前缀、无需白名单。
- 能力：管道/重定向/`&&` 由 sh 原生承接（零解析成本），toybox 工具链全可用；**仅 Android**
  （桌面另套 shell，冻结条款不做，`Platform.isAndroid` 闸）。
- `cd` 内建：每条 `sh -c` 都是新进程，目录持久在 Dart 侧记（`_shellCwd`）；无参/`/`/`~` 回
  工作区根；`..` 上跳经 `resolveCdTarget` 纯函数归一（越出根 = null 报错）；status 行显示
  `● 运行中 · sh -c · <cwd>/`。
- 停止/超时/单飞行与 php/node 同为 OneShotRunner（`PlaygroundRuntimeId.sh` 入枚举，stop 分支
  同杀）；实现 `PlaygroundRuntime.runShell`（独立入口，不走 `runPlaygroundFile`）。
- controller 终态段重构为 `_executeWithLifecycle(label, task)`（脚本通道/shell 通道共享）。
  **Dart 实锤坑：被闭包捕获的局部变量不保持类型提升**（`id` 经 if 再赋值后传入
  `() => runPlaygroundFile(id: id, ...)` 即报可空不匹配）——final 局部固化（`rid`）。
- 真机（小米 K60U）：`ls php` exit 0 ✓；`echo dsplayer | tr a-z A-Z` → `DSPLAYER` exit 0 ✓
  （失败管道 stderr 红行 + exit 1 终态同验）；`cd php` 持久 + 后续 `ls` 列目录 ✓。
  自动化注入注意：`input text` 对 `|` 元字符传递不稳（一次截断一次成功），用户软键盘手输无碍。

- UiActions 增补：`editor.term.run` / `editor.mode.out` / `editor.mode.term` / `editor.term.focus`
- 测试：`test/workspace_terminal_test.dart`（解析/切分/两个包装构造器/shell 回落/cd 归一）

## 附录 A、关键对接点现状摘录（2026-09-30 工作区）

> 实施时以内容定位为准；摘录仅含对接必需的区段。

### A.1 IPySpiderService.aidl 全文（本体侧，插件侧同文）

```aidl
// AIDL 契约（docs/plugin/PY-PLUGIN-DESIGN.md §五）：与 plugin_python 工程同名同包，
// 两端各持一份（仅 String/ParcelFileDescriptor 基础类型，无自定义 parcelable）。
package com.dsplayer.plugin.python;

interface IPySpiderService {
    String ping();
    String loadSource(in ParcelFileDescriptor pfd, String fileName);
    String call(String key, String methodName, String env, String argsJson);
    String unloadSource(String key);

    // 切换 fs_guard 模式（宿主写入开关）：off=全放行（开关开）/ audit=写删
    // 只记日志放行（默认）/ hard=拦截（严格诊断）。返回 {"success":true,"mode":..}
    String setFsGuardMode(String mode);

    // 大响应二通道（插件 engine>=1.1.0）：…（注释略）新方法只能追加在接口末尾
    String callBigFile(String key, String methodName, String env, String argsJson,
        in ParcelFileDescriptor output);
}
```

`execCode` append 在 `callBigFile` 之后（§十二.6 A）。

### A.2 `engine/manager.py` 对接区段

- import 区（:15-29）：`hashlib/importlib/importlib.util/json/base64/logging/os/sys/threading/time/traceback/uuid + OrderedDict/Path/quote`——**无 io/contextlib，exec_code 落地时补**。
- `call`（:761-775）：全 catch 构造 envelope（`{"success","result"}` / `{"success":false,"error","traceback"}`）——exec_code 同款容错语义。
- `_wrap_resp`（:747-758）、`ping` 返回 engine 版本 `1.1.3`（升 1.1.4 时**同步改此字面量**）。

### A.3 `PyPluginBridge.kt` fd 通道范式（:634-686）

`callSmart` 两阶段（call → 失败落 `callViaFile`）+ `callViaFile` 临时文件生命周期（`cacheDir/py_big/py_big_<nanoTime>.json` + PFD 写方向 + `handed` 标记 finally 删 + `sweepStaleBigFiles` 1h 兜底）——execCode handler（§十二.6 D）复用同款临时文件路径与清理函数。

### A.4 `QjsRunnerPool.evalScript`（`qjs_runner_pool.dart:354-368`）

```dart
/// 求值一次：返回 `{result, log}` / `{error, stack?, log}`；
/// 插件停用或未安装抛 [QjsException]。
Future<Map?> evalScript(String code)   // 内含 60s callTimeout，超时强杀重建
```

### A.5 FUSE 函数族（`service_manager.dart:722-854`，搬移清单见 §十二.5）

`_rewriteNodeFuseEntry` / `_injectPreserveSymlinks` / `_isEsmEntry`（.mjs/.cjs 后缀优先 → 向上最近 package.json type → 头部 512 字节粗判）/ `_resolveCjsDirEntry` / `_looksLikeEsm` / `_ensureNodeFuseBootstrap` + `_nodeFuseBootstrap`（Module._load hook 引导器模板）。搬移零语义改动。

### A.6 可用性与运行时探测

- `Drpy3Service.availability()`（`drpy3_service.dart:46-60`）：`Pref.qjsPluginEnabled` → `QjsPluginManager.resolveLibPath()`，两段 reason 文案可直接照抄改写。
- `BinaryPluginManager.pluginDir('php')`（`binary_plugin_manager.dart:48-52`）→ `<appSupport>/plugins/php`；runtime 插件 id：`'php'` / `'nodejs'`（占位符 `__plugin:<id>__`，`service_model.dart:155-173`）。
- `ServiceManager.resolveRoots()`（`service_manager.dart:665-672`）：Android = `'/storage/emulated/0/'`（带尾分隔符）。
