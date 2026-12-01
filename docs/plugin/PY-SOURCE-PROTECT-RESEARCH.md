# Py 源代码保护研究（编译 so/pyc 与兼容加载）

> 状态：部分实施（路线 A 全量落地：加载/编译脚本/角标；路线 B Cython so 未做） ｜ 最后更新：2026-09-20 ｜ 关联代码：lib/services/py_plugin/、tools/pack_py_source.py

> 需求：「研究 py 源编译成 so，且在当前 py 源兼容加载的情况下，实现 so 版本的 py 源能正常，保护核心代码。」
> 本文是决策研究稿：对比三条技术路线，给出分阶段推荐与落地改动面，不附实施。

---

## 一、现状与威胁模型

### 1.1 源的明文形态与三处落盘

py 源（hipy 体系）是**明文 Python 脚本**（`class Spider:` + 六方法 + `@header` docstring 元数据），当前全链路无任何加密/混淆，三处落盘全部可读：

| # | 位置 | 链路 | 形态 |
|---|---|---|---|
| ① | `/storage/emulated/0/dsplayer/spider/hipy/<name>.py`（本地源真源） | 用户 SAF 导入/外部打开落盘/手动放置 | **明文 .py，sdcard 上任何有存储权限的 app/文件管理器可复制** |
| ② | 本体 `filesDir/py_cache/<sha256>.py`（在线源缓存） | `PySourceStore.downloadToCache` GET 条目 api URL 后原样落盘 | 明文，adb backup/有 root 或同 uid 上下文可提取 |
| ③ | 插件 `filesDir/sources/<sha256>.py`（运行时缓存） | AIDL `loadSource` PFD 原样字节落盘（`PySpiderService.kt` loadSource） | 明文，同上 |

装载链（现状，与本文方案强相关）：

```
扫描/下载（明文校验）→ loadSource(PFD) → 落盘 $sha256.py → manager._import_spider_module
    └─ 后缀 == ".py" → importlib.util.spec_from_file_location(随机模块名, path) → exec_module → getattr(module, "Spider")
```

### 1.2 被保护对象与威胁分级

**被保护对象是源作者的核心规则代码**，不是壳子侧代码：站点 API 结构与反爬对策（请求头/签名/host:key:iv 加密参数，常 hard-code 在源里）、解析选择器逻辑、`.py` 源独有的播放地址解密算法。壳子侧（manager.py/base）随插件 APK 分发且无秘密，不在保护范围。

| 威胁等级 | 攻击者画像 | 现状成本 |
|---|---|---|
| T1 随手复制 | 普通用户用文件管理器/MT 管理器把 sdcard 上的 .py 拷走，换壳子即用 | **零成本**（明文就在共享存储） |
| T2 有心提取 | 会 adb 的用户拉 `py_cache/`/`sources/`，或解包别人的整合包拿源 | 近零（明文落盘） |
| T3 专业逆向 | 逆向工程师还原算法逻辑 | 无门槛（Python 源码即最终形态） |

明文 .py 对 T1/T2 的防护为**零**，这是需求的本因；T3 的防护取决于路线选择（见 §二）。

### 1.3 与保护方案纠缠的既有机制（改动时不可破坏）

- **key = sha256(文件字节)**：loadSource 幂等键、实例缓存键成分、在线缓存索引键（`pyCacheIndex`）全依赖它——对二进制产物天然成立，机制零改动。
- **本地源指纹 = (mtime, size)**：外部替换 .so/.pyc 后自动重灌，机制零改动。
- **`@header` 文件头元数据**：`PyFileHeader.parse`（`py_file_header.dart`）读源脚本 docstring 取 searchable/quickSearch/filterable/title/类型/logo——**二进制化后 docstring 不可读，本地源三开关/图标声明会全部丢失**，必须有替代承载（见 §四.4）。
- **「源脚本应为纯文本」防御**：`installFromBytes` 与 `_fetchBytes` 均以「含 null 字节 → 拒绝」防坏文件——**pyc/so 必含 null 字节，此校验是二进制分发的第一道坎**，需按 magic number 分流而非简单放开。
- **targetSdk = 28（本体与插件一致）**：Android 10 W^X 限制按 targetSdk≥29 生效，28 是「app 数据目录 dlopen 自产 so」的硬前提——so 路线可行性直接挂在这颗钉子上，**勿随任何模板升级**。

---

## 二、三条技术路线对比

| 维度 | 路线 A：pyc 字节码 | 路线 B：Cython 编译 .so | 路线 C：PyArmor / 混淆 |
|---|---|---|---|
| 保护强度 | 低-中（逻辑结构可被反编译工具还原，但 Python 3.12 生态的反编译器普遍不成熟） | **强**（源码转 C 编译成机器码，只能逆向汇编/伪 C；字符串常量如 host:key:iv 仍可 `strings` 提取） | 中（字节码加密+运行时解密，可被运行时 dump；纯改名混淆则≈无保护） |
| Chaquopy 兼容性 | **原生零风险**：加载 .pyc 是 CPython 标准行为（SourcelessFileLoader），Chaquopy 自身构建 DSL 就支持源码/字节码二选一打包（pyc.src 配置），运行时能力即证 | 可行但**无先例**：需要 NDK 交叉编译 arm64 CPython 3.12 扩展 + Chaquopy 运行时符号兼容验证，原型阶段定生死 | **风险最高**：PyArmor runtime 是平台专用 C 扩展，官方宣称支持 android/arm64，但与 Chaquopy 3.12 运行时组合无公开案例 |
| 实现成本 | 极低（半天内：编译一行 `py_compile`，加载改动集中在 2 处后缀判断） | 高（搭建交叉编译链 + import hook + 多轮真机调试；构建机需 NDK/Cython 工具链固化） | 中（工具是现成的，调通 Chaquopy 组合为主） |
| 构建产物约束 | pyc 与 Python 版本强绑定（magic number）：必须用与插件一致的 3.12.x 编译，插件升级 Python 即全量失效重发 | so 与 NDK 版本/Chaquopy 运行时版本绑定；**arm64 单 ABI**（插件 abiFilters 已单出 arm64 包，约束天然满足） | runtime so 版本绑定 + license 体系 |
| 维护成本 | 低：源更新 = 重新编译（可脚本化一键 `compileall`） | 高：每次源更新都要重编译；hipy 源作者生态基本不会 Cython，现实模式是「平台方代编译」，人工/流水线成本长期存在 | 中：PyArmor 商业 license 费用 + 版本跟随 |
| 调试/排障 | 中：traceback 保留行号，但源码行内容丢失；dis 反汇编可自查 | 差：异常堆栈是 Cython 桩（`__pyx_` 前缀），行号残缺，真机排障成本显著上升 | 差：报错被 runtime 包装，难定位 |
| 对现有源生态的侵入 | 低：作者侧零感知（平台收 .py 代编译成 .pyc 分发） | 高：作者侧完全不可自助 | 中：作者需装 PyArmor 工具 |

### 路线 A 展开（pyc）

- 编译：`python -m compileall -b <src>.py`（`-b` 产出与源同目录的 `.pyc`，非 `__pycache__` 布局），或 `py_compile.compile(file, cfile=...)`。构建机 Python 必须 3.12.x（magic number 一致，插件 componentVersion 现钉 3.12.12）。
- 加载：`importlib.util.spec_from_file_location(name, 'x.pyc')` 会按后缀自动选 `SourcelessFileLoader`——**manager.py 的 `_load_module_from_file` 主体零改动**，唯一改动是 `_import_spider_module` 的 `p.suffix == ".py"` 硬编码放宽；模块名仍可用「时间戳随机名」（pyc 对模块名无约束，模块状态隔离机制原样保留）。
- 保护强度评估（务实）：uncompyle6/decompyle3 止步 Python 3.8/3.9，**3.12 的成熟反编译器仅 pycdc（Decompyle++，输出质量一般）与 pylingual（在线工具）**，普通 T1/T2 攻击者拿工具一键还原的路径不存在；但字节码可用 `marshal`+`dis` 被专业人员还原控制流，且 **docstring（含 @header）在 pyc 里明文可见**。结论：防 T1/T2 足够，防 T3 不足——这正是「A 先行、B 后续」的分界线。

### 路线 B 展开（Cython .so）

- 原理：`cythonize` 把 .py 转 C（保留 Python 语义，走 CPython C-API），NDK clang 编成 `PyInit_<stem>` 导出的共享库；`importlib.machinery.ExtensionFileLoader` 加载，符号由进程内已加载的 `libpython3.12.so`（Chaquopy 运行时）解析。
- 构建链：NDK（aarch64-linux-android24，minSdk 对齐插件 24）+ Python 3.12 头文件 + 以 Chaquopy 运行时 `libpython3.12.so` 为链接输入。构建产物是普通 CPython 扩展 so，**不进 APK assets，走既有源分发链**（loadSource 落盘 filesDir/sources 后 dlopen）。
- 关键约束：**模块名必须 = 文件名 stem = `PyInit_` 后缀**——pyc/py 的「随机模块名」隔离技巧对 so 不可用；若 LRU/重灌机制依赖唯一 module_name，需在实例管理上以 key（sha256）隔离而非模块名。
- dlopen 合法性：插件 targetSdk 28 + 自家数据目录，Android 10 W^X 不拦（本体钉 28 的同一理由）；若未来插件 targetSdk 升 29+，**so 路线整体报废**，这是方案级单点依赖。

### 路线 C 展开（PyArmor/混淆）

- PyArmor 8：脚本编译为加密字节码 + 平台专用 runtime C 扩展 + license。runtime 需 android/arm64 版且与 Chaquopy 的 Python 3.12 ABI 逐版本对齐；随插件 APK 分发 runtime 有 license 合规问题（商业版按年付费），且加密产物可被运行时 dump（保护强度并不显著优于 B，成本与风险却更高）。
- 纯改名混淆（python-minifier 类）：对 T1 无效提升，不构成方案。

---

## 三、推荐路线与理由

**结论：分阶段。路线 A（pyc）先行落地，验证「二进制源兼容加载」全链路机制；路线 B（Cython .so）作为强保护后续项，以 A 建好的加载骨架为基础做原型；路线 C 不采用。**

理由：

1. **需求的真正瓶颈不是编译，而是加载链**。Dart 扫描/下载校验、Kotlin loadSource 落盘、manager 动态导入三处的「.py 明文」假设是横在所有路线前面的共同门槛。A 以最低成本把这扇门推开（且 Chaquopy 对 pyc 原生兼容，几乎无失败风险）；A 建成后 B 只是换加载器（SourcelessFileLoader → ExtensionFileLoader），增量极小。反过来先做 B 则把「机制风险」和「构建链风险」叠在一起，调试面大。
2. **保护强度需求是分层的**：T1/T2（随手复制/有心提取）占现实威胁的绝大多数，pyc 已覆盖；T3（专业逆向）不是首发目标。用 A 快速止血，B 作为对核心源（作者明确要求的强保护源）的增强选项跟进。
3. **生态可运维性**：pyc 的「平台收 .py 代编译」模式对源作者零侵入、零新增工具；Cython 编译链需要固化 NDK+构建机环境，放在 A 验证完加载机制后再投入，避免沉没成本。
4. C 的 Chaquopy 组合无先例、license 有成本、保护上限不高——三条全占，不选。

---

## 四、落地改动面清单

> 按推荐路线 A 展开（B 的增量在每条后注明）。原则：装载优先级 **so > pyc > py**（同 stem 多形态并存时取最强保护），明文 py 永远兜底，任意一环失败回落明文重下/重导。

### 4.1 本体 Dart：`lib/services/py_plugin/py_source_store.dart`

| 位置 | 改动 |
|---|---|
| `scanLocalSources()` | 后缀过滤从 `.py` 放宽为 `.py/.pyc/.so`（保留 `.tmp` 排除）；同 stem 多形态时只报一条（装载优先级在 store 侧归并） |
| `isInstallablePyName()` / `installFromBytes()`（外部打开安装） | 后缀接受 `.pyc/.so`；**null 字节校验改为 magic 分流**：`\x7fELF` → so 合法、`\xcb\x0d\x0d\x0a`（3.12 pyc magic）→ pyc 合法、其余含 null 字节仍拒绝 |
| `localSourcePath(key)` | 现硬编码拼 `.py` 后缀——改为按 key 反查目录内实际形态（scan 一次建 stem→path 表），`_ensureLocal`/`deleteLocal` 同步消费 |
| `_ensureLocal()` | 指纹机制 (mtime,size) 原样；`loadSource(path)` 不感知内容形态，零改动 |
| `_ensureOnline()` / `downloadToCache()` / `checkUpdate()` | `_fetchBytes` 的 null 字节拒绝同样改 magic 分流；落盘文件名 `<sha256>` 后缀按 magic 判定（`.py`/`.pyc`/`.so`）；缓存索引结构（sha256/cachedAt/size/url）不变；`downloadToCache` 的 utf8 日志 decode 对二进制无害但可按形态静音 |
| `parseLocalSource()` / `siteFromLocalFile()` | stem 去后缀逻辑支持 `.pyc/.so`；`PyFileHeader.parse` 对二进制字节自然解析不出（utf8 allowMalformed 不崩），元数据改读侧车文件（见 4.4） |

`py_spider_client.dart`：**零改动**（`ensureReady` 返回 key，方法调用与形态无关；结果缓存/忙冷却/预取全不感知源形态）。

### 4.2 在线源判定与导入路由

| 位置 | 改动 |
|---|---|
| `site_service.dart`（约 :829 `typeStr == '3' && api.contains('.py')`） | 判定保持 URL 形态不动的策略：**api URL 仍以 `.py` 结尾，内容由 magic 嗅探定形态**——判定逻辑与 `_rebuildSites` 自愈过滤（`api.contains('.py')`）零改动，编译版在线源直接复用既有配置接口分发 |
| `lib/services/sub_link_import.dart`（`'hipy' => '.py'` 补后缀 + `.py` 尾缀判定） | 深链分发的编译版源走同名同 stem 约定；如需显式分发 `.pyc/.so` 链接，在 `SUB_LANGS`/后缀映射同步放宽（一处常量两处同步的既有约定） |

### 4.3 插件侧（`plugin_python/`）

| 位置 | 改动 |
|---|---|
| `PySpiderService.kt` `loadSource` | 落盘名 `$sha.py` 硬编码 → 按 magic 嗅探后缀（`$sha.pyc` / `$sha.so`）；幂等逻辑（同 sha 命中秒回）原样 |
| `engine/manager.py` `_import_spider_module` | 后缀分发：`.py`/`.pyc` → 现 `spec_from_file_location` 路径（pyc 自动选 SourcelessFileLoader）；`.so` → `ExtensionFileLoader(stem, path)`，**模块名用文件 stem**（PyInit_ 约定）；`Spider` 类符号检查与 `TypeError` 回退构造（红果漫剧兼容）两路共用 |
| `engine/manager.py` 实例隔离 | pyc 随机模块名隔离原样；so 路径的模块级状态隔离退化为「同 stem 覆盖加载」，LRU 逐出键仍以 sha key 为准（B 阶段验证） |
| （B 阶段）构建工具链 | `tool/` 下固化 `cythonize + NDK aarch64` 编译脚本，产物校验 `PyInit_<stem>` 导出符号后按 §五 步骤上真机 |

### 4.4 `@header` 元数据承载（A/B 通用）

二进制源丢失 docstring，采用**侧车元数据文件**：编译工具链在产出 `.pyc/.so` 时顺带产出同名 `<stem>.json`（内容 = `PyFileHeader.parse` 结果的 JSON 序列化，本就是公开站点元数据，无保护诉求）。`siteFromLocalFile` 读侧车 json（`JsonUtils.parseMap` 直读，比现在的括号平衡扫描还简单），缺侧车回退默认元数据（三开关全关）。在线源不受影响（元数据照抄接口条目）。

### 4.5 管理页与 UI（增量极小）

本地源区条目形态显示（py/pyc/so 角标）；「编译版源」说明文案。在线源缓存区零改动（索引字段不变）。

---

## 五、原型验证步骤（可执行清单）

> 目标：验证「二进制源在现有插件链路兼容加载 + 五环节跑通」。先 A 后 B，A 通过是 B 的前置。

**准备**
1. 选真实源：从 `<drpy-node>\spider\py\` 挑一个带 `@header` 且五环节齐全的源（建议带加密参数的 hipy 源，最能暴露常量/初始化问题）。
2. 构建机装 Python 3.12.x（与插件 componentVersion 3.12.12 对齐）；确认插件 APK 为当前 release 包（真机已装、能跑明文该源作对照组）。

**A 组：pyc 原型**
3. `python -m py_compile <源>.py`（产 `__pycache__/<名>.cpython-312.pyc`）→ 取出改名 `<名>.pyc`；校验头 4 字节为 `\xcb\x0d\x0d\x0a`。
4. 本地源路径验证：`adb push <名>.pyc /storage/emulated/0/dsplayer/spider/hipy/`（先授权存储）。
5. 改代码（§四 4.1/4.3 最小集：扫描过滤 + magic 分流 + Kotlin 落盘后缀 + manager 后缀分发），`flutter analyze` + `flutter test` 过门后热重载会话装上。
6. 管理页扫描出现该源 → 载入无标红；`adb logcat -s python.stderr` 确认 import 无 `SourcelessFileLoader` 报错。
7. 五环节验收（DebugAutomation，不碰坐标）：`tab 1` 进点播 → 切到该源 → 首页渲染（home）→ `play` 动作进详情自动播放（detail+play）→ 分类页翻页（category）→ 全局搜索命中（search）；对照明文源结果逐项比对 JSON 形态一致。
8. 在线链路补验：本地起静态服务托管 .pyc 改名 `.py` 的 URL → 配置接口 type=3 指向 → 首用下载（验证 magic 分流不误杀）→ 五环节复跑。

**B 组：Cython so 原型（A 通过后）**
9. 构建机：`pip install cython`；`cythonize -3 -i` 在**桌面**先编译跑通逻辑（Windows pyd 验证 Spider 语义无损），再切 NDK 交叉编译：`aarch64-linux-android24-clang -shared -fPIC`，以 Chaquopy 运行时 `libpython3.12.so` 为链接输入，导出符号核对 `llvm-nm -D` 含 `PyInit_<stem>`。
10. so push 到 hipy 目录（或外部打开安装），重复 6-7 验收；重点观察：dlopen 是否报 linker namespace 拒绝（targetSdk 28 应放行）、`from base.spider import Spider` 在 so 内 import 是否解析到 APK 内 base、异常堆栈可读性记录留档。

**验收口径**：五环节返回 JSON 与明文对照组结构一致；`loadSource` 幂等（同文件二次载入秒回）；源文件外部替换（重编译版）经指纹检测自动重灌。

---

## 六、风险与回退

| 风险 | 等级 | 缓解 / 回退 |
|---|---|---|
| pyc magic 与插件 Python 版本错配（插件升级 3.13 后存量 pyc 全失效） | 中（一次性迁移成本） | 装载失败按 `bad magic` 错误明示「源需重编译」；在线源回退重下明文（api URL 不变时服务端可双形态共存）；**插件升 Python 前必须全量重编译存量编译版源**写入发版清单 |
| pyc 被工具还原（T3） | 确定存在（预期内） | 定位就是「防 T1/T2」；T3 诉求由 B 承接 |
| so 的 linker namespace / W^X 拒载 | 中 | targetSdk 28 硬前提（本体+插件双钉）；若拒载即终止 B（`ponytail:` 级别的方案级单点，原型第 10 步第一时间验证） |
| so 模块名约束与实例隔离退化 | 低 | stem 命名约定 + LRU 键走 sha key；B 原型显式验证「同 stem 重灌后类变量不串源」 |
| `@header` 丢失导致三开关/图标静默变默认 | 低 | 侧车 json 强制随编译产出；缺侧车仅回退默认元数据，不阻断载入 |
| 既有「null 字节=坏文件」防御被误放开 | 低 | 必须 magic 分流而非删检查：ELF/pyc 白名单，其余含 null 字节照拒（防误下载二进制响应的原始目的保留） |
| 明文 py 与二进制形态并存双轨混乱 | 低 | 装载优先级 so > pyc > py 单点归并在 store 扫描处；同一 stem 只暴露一个条目 |
| Chaquopy 大版本升级破坏二进制加载路径 | 低 | `flutter test` 补一个 pyc/so 加载 manager 级单测（构建机 Python 直跑，无需真机）作防腐检查 |

**整体回退**：任何形态载入失败 → 回落明文 py 兜底；二进制分发全线下线时，明文链路原样保留（无删除面），零迁移成本。
