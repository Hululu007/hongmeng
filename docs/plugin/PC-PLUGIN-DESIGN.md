# PC 端插件机制设计（Windows 桌面插件体系）

> 状态：部分实施（本体代码面 P0/P1/P2 已落地 2026-10-09——0a504210/d931e88d/后续 P2 提交；§八 PC 端到端验收 8 条待 Windows 安装包装机） ｜ 最后更新：2026-10-09 ｜ 关联代码：lib/pages/plugins/ + lib/services/plugin_center.dart + lib/services/binary_plugin/ + lib/services/qjs_plugin/

## §一 背景与目标

Android 端已建成完整插件生态（插件中心三 Tab：插件/服务/市场，8 个内置条目 + 市场在线安装）。但插件中心在桌面被三处 `Platform.isAndroid` 硬门整体关闭（`plugins_page.dart:714` FAB、`:748` 插件 Tab、`:761` 市场 Tab），非 Android 直接渲染 `_desktopNote`（"桌面端内置 MPV 内核，无需插件"）——这句文案只对「播放内核插件」成立，对源引擎/运行时类插件不成立：**PC 端目前 dr2/dr3/cat 引擎源与 drpys/T4-PHP 服务源全部不可用**。

本设计目标：把 Android 插件生态中**可移植的部分尽可能搬到 PC**：

- **换思路装官方运行时**：nodejs/php/python 运行时不再打 musl/ELF 交叉产物，PC 端直接采用官方 Windows 发行版——做成 binary-runtime 插件包（binaries.win32），或探测使用系统已安装的运行时；
- **QJS 用编译的 DLL**：qjs_ultra CI 产出的 `quickjs_bridge.dll` 随本体安装包内置分发；
- **编译型工具走 binary 服务插件**：binaries 声明 win32 键（PE 魔数校验机制已就绪），mediaProxy 同款；外部可编译 exe 的工具（如 MediaGo 类下载器）按此形态做市场条目即可，本体零改动（注：仓库当前无 mediago 条目，此处仅指形态路线）；
- **APK 直装形态不移植**：mpv/ijk/ffmpeg/py(Chaquopy)/bundle 在 PC 无意义，明确放弃。

## §二 现状盘点

### 2.1 已就绪的机制面（无需新造）

| 机制 | 位置 | 现状 |
|---|---|---|
| binary 平台键 | binary_plugin_model.dart:137-144 | `platformKeyOf('windows')='win32'`，PE(MZ) 魔数校验（:225-229）已实现 |
| binary 扫描/probeLocal | binary_plugin_manager.dart:57-78、market_manager.dart:431 | 均已含 Windows 分支 |
| binary 运行时包整包解压 | binary_plugin_manager.dart:151-241 | binary-runtime 形态跨平台，升级保留 config.json |
| ensureExecutable | binary_plugin_manager.dart:246-257 | Windows 无执行位概念直接跳过（已实现） |
| 服务进程底座 | service_manager.dart:227-354 | `Process.start` 不经 shell + 端口预检 + tcp/http 探活，全部跨平台 |
| 占位符根 | service_manager.dart `resolveRoots()`（:708-716） | 桌面 `__sdcard__`→appSupport、`__plugin:x__`→`<appSupport>/plugins/x`，已实现 |
| 本地网关 | main.dart:279-281、local_gateway.dart | Windows 已随启动拉起（9978 顺延），自启钩子 autoStartAll 同样执行 |
| QJS files 通道探测 | qjs_plugin_manager.dart:104-118 | 已探测 `<appSupport>/plugins/qjs/quickjs_bridge.dll`（"桌面 dll 后置形态"注释在案） |
| FFI 默认加载链 | qjs_bindings.dart:399-408 | `DynamicLibrary.open('quickjs_bridge.dll')`（exe 同目录/PATH）平台分支已实现 |
| exe 目录工具 | lib/utils/asset_utils.dart:12+ | `path.dirname(Platform.resolvedExecutable)` 现成，勿新写 |
| 市场纯数据条目 | market_manager.dart | live/source 类型安装逻辑纯 Dart，落盘经 resolveRoots 桌面同构，PC 天然可用 |
| agent_ui 资源壳 | plugin_center.dart:152-155、agent_gateway.dart | files 通道无平台守卫；网关静态托管在 Windows 已活 |
| minApp 门 | market_model.dart:146-150 | 条目级最低本体版本，按钮置灰"需升级"——PC 新条目复用它挡旧版本体 |

### 2.2 不可用的四因（本设计要根修的缺口）

1. **UI 硬门**：插件中心三处 `Platform.isAndroid`（§四.2）；市场官方 seed 仅 Android 预置（market_manager.dart:124-125 `if (sources.isEmpty && Platform.isAndroid)`）。
2. **QJS 闸门假活 + dll 不在构建链**：`Drpy3Service.availability()` 以 `QjsPluginManager.resolveLibPath()` 非空为唯一前提，而 `_probe()` 候选只有 appSupport/plugins/qjs 与 Android APK 两条——**exe 同目录的分发 dll 不在候选内**，PC 端判定恒「未安装 QJS 引擎插件」。且经核实（2026-10-09）：**Release 产物里的 quickjs_bridge.dll 是构建链之外手动拷入的**——来源为 `<qjs_ultra>\native\windows\x64\`（7144448 字节，09-30 CI 产物）；tvbox_native 是纯 Dart 包（无 windows/ 平台声明、无 hook），windows/ CMake 树无任何 quickjs install 规则，**clean build 与安装包不带 dll**。另有隐患：仓内 vendored 源件 `packages/tvbox_native/native/windows/x64/quickjs_bridge.dll`（7080960 字节，09-10）**已落后于 qjs_ultra 现行产物**——若直接拿它做 install 源会发出旧版 dll。
3. **运行时无 win32 产物**：nodejs/php/python 官方包 binaries 只声明 `android` 键（validatePackage 对 Windows 报「包内未声明 win32 平台的二进制」）；且 `resolveBinary('android')` 硬编码共 **4 处**——services_tab.dart:669/677/697 服务预设、service_sheets.dart:126 `pickRuntime`（表单点选运行时回填）、service_manager.dart:495 `createDemo`（demo 引导）、playground_runtime.dart:324/:354（php/node one-shot 与 python loader）。`pickRuntime` 的 fallback `binaries.values.firstOrNull` 在双平台包下按 JSON 键序取值，**可能回填错误平台的二进制名**。
4. **py 源执行链路是 Binder 专属（已推翻，2026-10-10）**：原判定「装了 win32 Python 运行时也不会让 py-online/py-local 客户端源可用」随 python-win worker 落地失效——`PyPluginManager` 已内部分叉 HTTP worker 通道（`lib/services/py_plugin/py_worker_client.dart`），py-online/py-local 客户端源 PC 可用，详见 `docs/plugin/PC-PY-EXEC-DESIGN.md`（§4.7 表格已同步修订）。

### 2.3 逐插件可行性判定

| 条目 | Android 形态 | PC 判定 | PC 形态 |
|---|---|---|---|
| QJS 爬虫引擎 | APK so 载体 + files 通道 | **可用（P0）** | 内置 dll 随安装包（dr2/dr3/cat 三源同闸共用）；appSupport files 导入保留为「换 dll」通道 |
| Node.js 运行时 | binary-runtime（node24-arm64 静态 ELF） | **可用（P1）** | win32 包（官方 win-x64 zip 打包）或系统 PATH 探测；驱动 drpys 服务源 + playground |
| PHP 运行时 | binary-runtime（php7 静态单文件） | **可用（P1）** | win32 包（windows.php.net 官方 zip）或系统探测；驱动 T4-PHP 服务 + drpys 服务端 PHP_PATH + playground |
| Python 运行时 | binary-runtime（musl CPython + loader） | **可用（P1）** | win32 包（官方 embeddable zip + 预置 pip 依赖）或系统探测；定位 = **py 源本地执行引擎（PC-PY-EXEC-DESIGN，2026-10-10 起）** + PyT4 服务 + drpys 服务端 PYTHON_PATH + playground |
| AI 助手界面 | APK 纯资源壳 + files 通道 | **可用（P0 机制 / P2 验收）** | 形态原样（无 native 代码，`supportedAbis={}` 全平台） |
| 二进制服务插件 | binary（android ELF，如 mediaProxy） | **可用（P1）** | 同一 plugin.json 声明 `binaries.win32`（Go 交叉编译/官方 exe）；外部编译型工具同形态上架 |
| 电视源包 / 源码包 | 市场 live/source 类型 | **已可用** | 纯 Dart，P0 放开市场 seed 即生效 |
| MPV 内核插件 | APK so 跨包 dlopen | 不移植 | 桌面恒 MPV，media_kit 桌面库随包（kernel_factory.dart:38-44 既定设计） |
| IJK 内核插件 | APK dex+so 桥接 | 不移植 | 播放内核桌面无第二内核诉求 |
| FFmpeg 软解 | APK so（Exo 扩展） | 不移植 | Exo 是 Android 专属内核，桌面无消费方 |
| Python 爬虫引擎（Chaquopy） | APK + Binder/AIDL | 不移植 | Android 进程模型专属；py 源在 PC 经 drpys 服务端执行（hipy_py 类），不走本地客户端 |
| fjs 引擎 | APK so | — | 已退役（dr3 换核 qjs_ultra），无 PC 适配对象 |
| 插件整合包 | APK 安装器壳 | 不移植 | PC 无系统安装器概念，插件全部 zip/内置形态 |
| mediago 等 external 工具 | — | 归 binary 形态 | 市场条目（binaries.win32），本体零改动 |

## §三 总体设计

### 3.1 五种 PC 插件形态

```
形态 A  内置运行时     quickjs_bridge.dll 随安装包（构建链 install，exe 同目录）
                      —— 定位是「内置组件」不是「可安装插件」，无市场对账
形态 B  binary-runtime 包  node/php/python 官方 Windows 发行版 zip 打包，
                      plugin.json binaries.win32 + PE 魔数校验，市场分发
形态 C  系统运行时探测  PATH 探测 node.exe/php.exe/python.exe，服务配置
                      直接引用绝对路径（免下载，版本由用户系统管理）
形态 D  binary 服务插件 Go/编译型 exe（mediaProxy 及外部工具），既有机制
形态 E  资源/数据包    agent_ui（www 壳）、source（源码包）、live（电视包）
                      —— 既有机制，PC 原样可用
```

### 3.2 原则

- **机制复用 > 新建**：binary 平台键、占位符、探活、导入预检全部现成，本设计不新增插件形态，只补「win32 产物 + 平台分叉 + 硬门放开」。
- **对齐「桌面最小化」条款**：不写 `if (isDesktop)` 兼容层救 Android——所有平台分叉以「平台键」表达（`BinaryPluginInfo.platformKey()` / 既有 `Platform.isAndroid ? A : B` 三元先例），与 `KernelId.platformDefault()` 同哲学。
- **apk 条目在 PC 恒「仅移动端」**：不做任何 APK 解析/安装的桌面近似。
- **B/C 双通道互不绑定**：服务配置落的是具体 executable 路径（占位符或绝对路径），探测只是配置辅助，不引入「运行时引用」间接层。
- **PC 能力边界诚实表达**：不可用的（hipy 客户端源、APK 形态）在 UI 与文案上明示，不用"装了就能跑"的暗示。

## §四 机制改造详设

### 4.1 QJS 内置化（P0 核心）

1. **构建链**：`windows/CMakeLists.txt` 在既有 install 段（:78-109，`INSTALL_BUNDLE_LIB_DIR` 变量已被 :88 使用）追加一条
   `install(FILES "${CMAKE_SOURCE_DIR}/../packages/tvbox_native/native/windows/x64/quickjs_bridge.dll" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}")`
   ——INSTALL_BUNDLE_LIB_DIR 即 exe 同目录，FFI 默认链 `DynamicLibrary.open('quickjs_bridge.dll')` 命中；Debug/Release 两种构建都经 CMake install，`flutter run` 调试同样生效。
   **dll 源件以仓内 vendored 路径为规范源**：qjs_ultra CI 发布时回拷更新该文件（与 Android 侧 `build_so.py` 回拷 plugin_qjs jniLibs 是同一次升 so 动作的两落点，勿只更新一头）——当前 vendored（09-10）已落后 qjs_ultra 现行产物（09-30），P0 实施时先回拷对齐。
2. **探测链**（qjs_plugin_manager.dart `_probe()`）：候选顺序改为
   `appSupport/plugins/qjs/{libquickjs_bridge.so, quickjs_bridge.dll}`（files 导入，显式换 dll 通道，优先）→ **exe 同目录 `quickjs_bridge.dll`**（内置兜底；exe 目录用 asset_utils 的 `dirname(Platform.resolvedExecutable)`，勿新写）→ Android APK 通道（不变）。
   内置命中时 `_filesLibPath` 保持 null、新增 `_bundledLibPath` 字段，卡片区分「内置 / 应用内目录」两种来源。
3. **版本指纹**（`libVersionForCache()`，:145-161）：**废除 dll 恒 `'dll'` 的分支**——内置与 files 的 dll 统一走 size+mtime 口径（quickjs bytecode 无跨版本兼容保证，dll 升级（安装器覆盖 → mtime 变）后旧 .bb 缓存必须失效，恒值分支会让 dr2/dr3 源拿到错乱字节码）。
4. **files 导入通道补 dll 识别**（plugin_center.dart）：`inspectImport` 新增识别——zip 根或 `win32/`、`x86_64/` 目录下的 `*.dll` → soPack 桌面分支，落 `plugins/qjs/`（现行为 arm64-v8a so 专属，:199-241，dll zip 今天导入必被拒「包内未找到 arm64-v8a 的 .so」）；版本无元数据，指纹同样走 size+mtime。
5. **闸门文案**：`Drpy3Service.availability()` 不可用文案桌面化（桌面语境下「可在插件页导入插件包」不成立——内置形态缺 dll 属安装包损坏，改为「QJS 引擎不可用（quickjs_bridge.dll 缺失）」）。
6. 顺带清理：build 目录的 `fjs.dll`（41MB，2026-09-13 fjs 时代残留，无消费方）删除。

### 4.2 插件中心 UI 放开（P0）

`plugins_page.dart`：

| 位置 | 改造 |
|---|---|
| :748 插件 Tab / :761 市场 Tab | `!Platform.isAndroid ? _desktopNote : ...` → 桌面走与 Android 同构的卡片列表（渲染集不同，见下） |
| :714 FAB | 三 tab 全平台启用（导入插件包 / 添加服务 / 添加市场） |
| :579-642 AppBar actions | `授权管理`（filledTonal）与 `文件夹授权（SAF）` 仅 Android 渲染；`端口占用清理` / `重新检测` / `本地网关` / `刷新市场` 桌面保留 |
| 卡片渲染集（PC） | ① QJS 卡（内置态）；② **运行时三槽位常驻**——nodejs/php/python 固定槽，各槽三态（插件包版本 / 系统探测路径 / 未安装+去市场引导），**这是 PC 对 Android「仅渲染已装卡」的唯一刻意偏离**（三个槽位是预设/表单的已知依赖，常驻才有发现性）；③ binary 扫描动态卡（mediaProxy 等，装了才出）；④ agent_ui（装了才出）；⑤ fjs 存量卡（如残留） |
| 不渲染 | Android 专属卡：mpv / ijk / ffmpeg / py(Chaquopy) / 整合包横幅 |
| 导入预检 | `inspectImport` 桌面分支：APK 形态与 arm64 so 包提示「仅移动端」；dll soPack 走 §4.1-4 新分支；binary 包 validatePackage 原样生效 |

卡片语言完全复用 `widgets/plugin_card.dart` 模板（头图标+开关 / 状态行 / hints / desc / 文字按钮行），不新造组件。

### 4.3 市场 PC 化（P0）

1. **seed 放开**：market_manager.dart:124-125 官方市场预置条件放宽为 `Platform.isAndroid || Platform.isWindows`（与 probeLocal 门 :431 同口径）。
2. **条目平台语义**（不破坏现有索引）：
   - `type=apk` 条目：PC 端按钮恒置灰 + 「仅移动端」徽标（替代 Android 端的「需系统安装」warn 徽标），详情页不展示安装按钮；
   - zip 类条目：条目级**可选**新增 `platforms` 字段（词表对齐 platformKey：`android` / `win32`，预留 `linux`），缺省视为不限平台——安装时以包内 plugin.json 的 binaries 平台键终判（validatePackage 已有），索引字段只做 UI 预判与徽标，防「下载完才报不支持」；
   - `live/server/source` 条目视为全平台（server 条目注意 §4.6-1 的 executable 分叉）；
   - **存量 android-only 的 import 条目（mediaProxy 等）补 `platforms:["android"]` 标注**——不补则 PC 用户下载后 validate 才失败，浪费流量。
3. **新条目命名与版本门定稿**：三个运行时 win32 包用**独立 id**（`nodejs-win` / `php-win` / `python-win`）而非合并双平台包（Android 用户下载双平台包要多拉 ~30MB 死重），且**必须设 `minApp` = 支持本设计的版本**——旧版本体（已在用户手里）不识 platforms 字段，minApp 让其按钮直接灰「需升级」，否则旧 Android 端点安装会下载后 validate 失败。
4. **安装分支**：`install()` 的 apk 分支桌面入口不可达（UI 已拦），防御性加 `Platform.isAndroid` 断言提示；import/zip 分支原样可用（md5 校验 + validatePackage + 落盘全跨平台）。
5. `installServerPackage`（:664-725）落盘根经 `resolveRoots()` 已桌面同构，但 **executable 硬编码 `'__plugin:nodejs__/bin/node24-arm64'`（:712）**——改为按 `BinaryPluginInfo.platformKey()` 分叉（win32 → `bin/node.exe`），并要求服务包 manifest 的 server.json 允许声明相对可执行名（新包按 win32 布局发布）。

### 4.4 运行时 win32 包规范（P1）

复用 binary-runtime 形态（runtime=="binary-runtime" 整包解压），三个官方运行时包：

| 包 | 官方源 | 包内布局（binaries.win32 指向） | 体积参考 |
|---|---|---|---|
| nodejs-win | nodejs.org 官方 win-x64 zip | `bin/node.exe` + 随包 dll 等 | ~30 MB |
| php-win | windows.php.net 官方 zip（NTS 即可，`php -S` 场景无需线程安全版） | `bin/php.exe` + `php8ts.dll` 等同目录依赖 | ~30 MB |
| python-win | python.org embeddable amd64 zip | `bin/python.exe` + `python312._pth` 等 | ~11 MB（含依赖 ~40 MB） |

- plugin.json 示例（nodejs-win）：`{"name":"nodejs-win","version":"22.14.0","runtime":"binary-runtime","binaries":{"win32":"bin/node.exe"},"desc":...}`。
- validatePackage 的 PE 魔数校验（binary_plugin_model.dart:225-229）对 win32 键已生效，无需改。
- **python embeddable 的 pip 依赖**：embeddable zip 无 pip——打包脚本（`plugins/python-runtime/build_zip_win.py`，照 build_zip.py 惯例）在 Windows 出包机上跑 get-pip + `pip install`（爬虫必备清单复用 py_runtime.dart 的 requests/lxml/pycryptodome/pyquery/bs4/jsonpath/json5/jinja2/cachetools）后整包再打；免执行方案（`pip download --platform win_amd64 --only-binary=:all:` 后直接解 wheel 进 site-packages）作备选。`python312._pth` 需解开 `import site` 并追加 site-packages 行。
- **win32 的 pythonCmd 无 loader 段**：`[pythonBin]` 直跑（py_runtime.dart:105-110 的 loader 前缀是 musl 专属，§4.6 统一分叉）；env 模板 win32 仅注入 `PYTHONPATH`（site 目录），LD_LIBRARY_PATH/PYTHONHOME 不注入。
- 打包工具链：Python zipfile 打包（7-Zip 中文文件名 GBK 坑既定纪律），产物登记 `plugins/README.md` 条目表 + 官方市场上架（「插件改动三件事一起做」约定）。

### 4.5 系统运行时探测（P1）

新文件 `lib/services/binary_plugin/system_runtime_probe.dart`（单例静态，~80 行）：

```dart
/// Windows 系统运行时探测：在 PATH 目录中找 node.exe / php.exe / python.exe。
/// 结果按 (name → 绝对路径) 缓存会话期；运行时卡「使用系统 XX」与服务表单消费。
```

- 实现即「遍历 PATH 环境变量目录 + File.existsSync」，不 spawn `where`（免子进程与编码坑）。
- **必须排除 WindowsApps 存根**：`...\WindowsApps\python*.exe` 是 Microsoft Store 别名（0 字节存根，执行只会拉起商店页面）——命中该目录直接跳过，否则探测"成功"但服务永远起不来。
- 消费点：服务表单（service_sheets.dart）可执行输入框旁「使用系统运行时」菜单项——回填探测到的绝对路径；运行时三槽位卡状态行展示「系统运行时 · <路径>（PATH 探测）」。
- **探测本身不产生安装态**（`installed` 仍以 binary 扫描为准），只影响可用性展示与配置引导。

### 4.6 服务预设与底座补齐（P1）

1. **预设平台分叉**——全部 `resolveBinary('android')` 调用点统一改为 `resolveBinary(BinaryPluginInfo.platformKey()) ?? binaries.values.firstOrNull`（fork 后的 fallback 仍保留，双平台包键序不稳问题顺带根治），共 4 处：
   - services_tab.dart:669/677/697（drpys/T4-PHP 预设的 executable/env：`node24-arm64`→`node.exe`、`bin/php`→`bin/php.exe`）；
   - service_sheets.dart:126 `pickRuntime`（表单点选回填）；
   - service_manager.dart:495 `createDemo`（demo 引导）；
   - playground_runtime.dart:324/:354（php/node one-shot 与 python loader）。
2. **demo 种子落盘补桌面分支**：service_manager.dart:525-534 的探针/t4_demo 落盘 `if (Platform.isAndroid)` → 桌面落 `<appSupport>/dsplayer/server/...` 同构路径（不补则 PC 上 demo 服务建了配置没文件，必失败）。
3. **PID 存活探测**（service_manager.dart:659-666 `_pidAlive`）：桌面分支用 `Process.run('tasklist', ['/FI', 'PID eq $pid', '/FO', 'CSV', '/NH'])` 兜底 stop 死亡确认（:401-407）；常态状态刷新维持 tcp/http 探活主导。`ponytail:` tasklist 每次 spawn ~百 ms，仅 stop 确认与手动刷新调用，不做缓存。
4. **PYTHON_PATH env**（drpy-node 守护进程约定）：桌面分叉为插件包 python.exe 或系统探测路径。
5. keepAlive 前台服务桌面不适用（:674-698 已 isAndroid 早退），服务存活与 app 共存——文档口径不变。

### 4.7 本地源目录桌面化与 py 边界（P1）

桌面同构映射到 appSupport（先例 = `resolveRoots()` / `assetLibDirs()` 的三元写法）：

| 常量（Android） | 桌面等价 | 改造点 |
|---|---|---|
| `/storage/emulated/0/dsplayer/spider/js` | `<appSupport>/dsplayer/spider/js` | qjs_source_store.dart + site_service.dart `syncQjsLocalSources` 早退（:275） |
| `.../spider/dr2` | 同构 | dr2_source_store.dart + `syncDr2LocalSources`（:320） |
| `.../spider/dr3` | 同构 | drpy3_source_store.dart + `syncDr3LocalSources`（:364） |
| `.../spider/hipy` | `<appSupport>/sdcard/dsplayer/spider/hipy`（**已放开**，2026-10-10） | `PySourceStore.localDirPath` getter 平台分叉 + `syncPyLocalSources` 扫描门放开（**py-local 客户端执行已由 python-win worker 落地，见下方修订**） |

- 三个 js 系 SourceStore 路径常量改 getter（Android 恒 sdcard / 桌面 appSupport）；扫描入口（site_service）守卫同步放宽。
- **py 边界修订（2026-10-10，推翻本节原「不做」定稿）**：原评审否决理由「重实现子进程版 spider 框架成本高」前提已失效——`manager.py` 就是现成的纯标准库 Python 引擎（源自 drpy-node t4_daemon，与移动端 Chaquopy 插件同一份代码），随 python-win 包分发即得。**py-online/py-local 客户端源在 PC 已可用**：python-win 包内置常驻 HTTP worker（127.0.0.1 端口段 57591~57610 探测递补，`bin/py_worker_server.py`），`PyPluginManager` 内部分叉到 `PyWorkerClient`（HTTP 适配），T4Client/页面/网关全链零改动。完整设计 = `docs/plugin/PC-PY-EXEC-DESIGN.md`。drpys 服务端路径继续保留（服务端聚合场景与本设计互补）。
- 桌面无 SAF，「外部导入」文件入口走系统文件选择（FilePicker 已跨平台），落盘同构目录。

### 4.8 网关与 Android 残留清理（P2）

| 位置 | 问题 | 改造 |
|---|---|---|
| local_gateway.dart:259/285 | `/file` 前缀闸门 `fileProxyRoot='/storage/emulated/0/'` 恒 403，Windows 的 file:// 源（qjs api/ext、drpy3-online）被网关拦死 | **桌面 fileProxyRoot = `<appSupport>/dsplayer/`**（与 Android 的 sdcard/dsplayer 同构语义——网关绑 0.0.0.0，开 `/` 等于全盘文件对局域网裸奔，**禁止**）；闸门 startsWith 比较需归一分隔符（`\`↔`/`）与盘符大小写（Windows 路径不敏感）；§4.7 的 spider 目录都在该根下，自洽 |
| local_gateway.dart:80 | PyProxySlot.dir 写死 sdcard | 桌面落 `<appSupport>/dsplayer/cache/py_slot` |
| local_gateway.dart:157 | gwLog 写 sdcard（Windows 静默失败） | 桌面落 appSupport |
| playground_runtime | php/node/py 三命令统一 platformKey 分叉（已并入 §4.6-1） | 编程调试工作区三通道 PC 随 win32 包生效 |

## §五 UI 设计（对应原型 pc-plugin-prototype.html）

桌面窗口形态（横屏 + 左 Rail，与现网桌面壳一致），插件中心页面结构与手机版同构：AppBar（返回 + 标题 + 桌面保留 actions）+ 三 Tab。

**插件 Tab**（卡片自上而下，对应 §4.2 渲染集）：

1. **QJS 爬虫引擎**（内置）——开关（`qjsPluginEnabled`）；状态行「内置组件 · quickjs_bridge.dll（随应用分发）」；hint「本地网关已启动（端口 N）」；desc 注明驱动 drpy2/drpy3/cat 三类源。无市场对账、无固化按钮。
2. **Node.js 运行时槽位**——插件包态：状态行「插件包 · v22.14.0 · bin/node.exe」+ hint「服务承载：N 个服务」+ 按钮「查看服务」「卸载」。
3. **PHP 运行时槽位**——未装态：状态行「未安装」+ hint「可安装 Windows 运行时包，或使用系统已安装的 PHP」+ 按钮「去市场安装」「使用系统 PHP」；开关禁用。
4. **Python 运行时槽位**——系统探测态：状态行「系统运行时 · C:\Python312\python.exe（PATH 探测）」+ 按钮「依赖管理」「查看服务」；desc 注明 PC 定位（PyT4 服务 / drpys 服务端 / 编程调试），hipy 源引导至 drpys。
5. **AI 助手界面**（装了才出）——「应用内目录 · 已安装」+「打开 AI 助手」。
6. **mediaProxy（binary 动态卡，装了才出）**——状态机文案「服务运行中 · 端口 N · PID M」+「编辑配置」「查看日志」「打开 Web」「停止服务」。

FAB「导入插件包」常驻。不渲染：MPV/IJK/FFmpeg/Python(Chaquopy)/fjs/整合包横幅。

**服务 Tab**：原样（摘要条 + ReorderableListView 服务卡 + FAB）；服务卡可执行行展示桌面占位符展开结果；系统探测引用的服务带「系统」小徽标。

**市场 Tab**：原样（摘要条 + 过滤 chips + 条目卡）；apk 条目「仅移动端」置灰徽标；zip 条目按 `platforms` 字段显示「Windows / Android」徽标；minApp 不满足的条目沿用「需升级」置灰。

## §六 分发与市场

- **官方市场条目新增**（hjdhnx/dsplayer-plugin）：`nodejs-win` / `php-win` / `python-win` 三个独立 id 的 binary-runtime 包（**设 minApp = 支持版本**，词表见 §4.3）；存量 android-only import 条目（mediaProxy）补 `platforms:["android"]`；README 条目表同步（「插件改动三件事一起做」约定）。
- **Release 产物**：Windows 安装包自 P0 起内置 quickjs_bridge.dll（CMake 构建链保证，windows_installer.iss 整目录打包自动带上，无需改）。
- **版本对齐**：qjs dll 与 Android plugin_qjs so 同源（qjs_ultra）——升 so 一次动作**双落点**（plugin_qjs jniLibs + 仓内 vendored dll），随本体发版；bytecode 缓存按 size+mtime 失效（§4.1-3）。

## §七 实施分期

| 期 | 内容 | 收益 |
|---|---|---|
| P0 | §4.1 QJS 内置化（vendored dll 回拷对齐 + CMake install + exe 探测 + 指纹 + dll 导入识别）＋ §4.2 插件中心放开 ＋ §4.3 市场 PC 化（seed/apk 置灰/platforms 标注/服务包 executable 分叉） | PC 端 dr2/dr3/cat/qjs 源、电视包/源码包市场立即可用；插件中心三 Tab 上线 |
| P1 | §4.4 三运行时 win32 包＋上架 ＋ §4.5 系统探测 ＋ §4.6 预设分叉/demo 落盘/tasklist ＋ §4.7 js 系本地源目录桌面化 | drpys/T4-PHP/PyT4 服务源、js/dr2/dr3 本地源、playground 三通道在 PC 可用 |
| P2 | §4.8 网关残留清理（/file 闸门收窄同构）＋ agent_ui PC 验收 ＋ 市场 platforms 徽标 ＋ py 可用性文案 | 长尾收口 |

依赖关系：P1 的服务源依赖 P0 的插件中心放开；P2 独立可穿插。

## §八 验收口径（PC 端到端场景）

1. **clean build** 的 Windows 安装包装机后：插件页可见 QJS 卡（内置态）+ 三运行时槽位；添加任一 dr2/dr3/cat 源可 home/详情/播放。
2. 市场安装 nodejs-win 包 → 服务页一键创建 drpys 预设（executable 已是 `bin/node.exe`）→ 启动探活 5757 → 添加 T4 源（127.0.0.1:5757）全链播放。
3. 系统已装 Python（不装插件包）→ 运行时槽位显示「系统运行时 · 路径」→ 服务表单「使用系统运行时」回填 → PyT4 服务起；**WindowsApps 存根场景**（仅 Store 别名、无真实 Python）探测不命中、不误报。
4. php-win 包 → T4-PHP 演示服务（`php.exe -S 0.0.0.0:19978`，种子文件已落盘）→ 源可用。
5. appSupport 同构目录放 dr3 本地源文件 → 重进源管理出现本地源并可用。
6. 市场 apk 条目（如 IDM+）与 platforms=["android"] 条目 PC 端置灰「仅移动端」；live/source 条目正常安装；旧版本体（无 platforms 识别）对 win 条目显示「需升级」。
7. file:// api 的 qjs 源（文件位于 appSupport/dsplayer 下）经网关 /file 可加载；同网关请求 appSupport/dsplayer 之外的路径仍 403。
8. 导入 dll zip（win32/quickjs_bridge.dll）→ QJS 卡变「应用内目录」来源且优先于内置；Android 全量回归不受影响（分叉全以平台键表达，Android 分支行为零变化；`flutter test` 全量绿）。

## §九 风险与开放问题

- **SmartScreen/Defender**：市场下载解压出的 node.exe/php.exe 无数字签名，首次启动可能触发本机安全策略拦截（Dio 下载不经浏览器无 Mark-of-the-Web，风险低于浏览器下载；Mark 即便有也只影响 Explorer 双击，不影响 CreateProcess）；安装失败文案给出「允许运行」指引。
- **php VC++ 运行库**：php8 官方 zip 依赖 VC++ Redistributable，未装的机器 php.exe 起不来——demo/服务失败文案提示安装；Python embeddable/node 自带不受影响。
- **官方运行时版本漂移**：PHP 官方 zip 仅保留近期版本；长期可下载性靠市场仓库自身留档（包进 packages/ 即固化）。
- **python 依赖体积**：lxml 等含二进制 wheel，整包 ~40MB；可接受（Android musl 包同量级），必要时拆「python-core + 依赖包」两档再议。
- **双实例端口**：系统已装 node 与插件包 node 并存时端口冲突——沿用现有端口占用预检（portBusy）与 PortReaper，不新增机制。
- **qjs_ultra 双仓同步**：vendored dll（本体仓）与 qjs_ultra 仓产物存在滞后窗口（当前已滞后一版）——升 so 流程双落点漏一头发旧版 dll（bytecode 指纹按 mtime 失效不至于错乱，但能力落后）；P0 实施时以 CI Release 的 SHA256SUMS 对账。
- **开放问题**：① macOS/Linux 是否跟进——机制面（platformKeyOf 已支持 linux，ELF 魔数已有）天然兼容，按「桌面最小化」条款本期不做、不留兼容层；② py 源 PC 客户端执行（子进程版 spider 框架）明确不做，若未来 hipy 源 PC 诉求强烈，优先评估 drpys 服务端覆盖面而非重写客户端引擎。
