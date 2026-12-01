# PY 源文件系统守卫（fs_guard）设计

> 状态：部分实施（批次 #4 方案反转修订——默认 audit 降档见 §七，真机验收待做） ｜ 最后更新：2026-09-17 ｜ 关联代码：plugin_python/app/src/main/python/engine/fs_guard.py、plugin_python/app/src/main/kotlin/com/dsplayer/plugin/python/PySpiderService.kt

> ⚠️ **2026-09-17 方案反转（批次 #4，用户拍板）**：v1.0.6 把 release 默认切恒 hard + v1.0.5~1.0.7 的 import 封堵恒装，曾致大量 py 源 PermissionError / 加载即挂（1.0.6/1.0.7 版本已回收作废）。**修订定稿：插件默认 `audit`（写删只记日志放行）**，import/进程/ctypes 严格层仅在 hard 安装；写入开关语义改为「开=off 全放行 / 关=audit」；存储权限声明与 GrantActivity/grant 模式删除（零存储权限铁律回归）。本文 §三 的 hard 向设计保留为「严格档」参考，现行行为以 §七 为准。

## 一、需求与结论速览

**用户需求原话口径**：py 源放在 `/sdcard/dsplayer/spider/hipy`，就只允许它在该目录及子目录内写/删；禁止写到外面、删用户 sdcard 数据（防「乱拉屎」）。读不设限。

**调研结论（TL;DR）**：

1. **sdcard 公共区的写/删在当前架构下已被 Android 权限模型结构性阻断**，不依赖 Python 层任何防护。根因：插件 `AndroidManifest.xml` 只声明 `INTERNET` 一个权限（`plugin_python/app/src/main/AndroidManifest.xml:4`），**零存储权限**是 2026-09-09 设计定稿（`docs/plugin/PY-PLUGIN-DESIGN.md` §二「插件侧零存储权限：文件一律经 Binder PFD 传入」）。权限是 **uid 级**的：源在 Python 里走 `open`/`shutil`、`ctypes` 调 libc、甚至 `os.system` fork shell，全部继承插件进程的同一 uid——没有存储权限就是 `EACCES`，**任何语言路径都绕不过 OS**。
2. 但有一个**认知纠偏**：源执行时并不在 `/sdcard/dsplayer/spider/hipy`。该目录只是宿主侧的「真源存储目录」，宿主读字节后经 AIDL ParcelFileDescriptor 传入，源文件的实际执行副本落在**插件私有目录** `filesDir/sources/<sha256>.py`（`PySpiderService.kt:83-106`，`manager.py:196-214`）。所以「限制源只能写 hipy」这个表述需要转译为准确语义：**插件进程对 hipy 连读写权限都没有**，hipy 的读写在宿主（本体）侧完成，源进程根本碰不到。
3. **残余攻击面**（无需任何权限即可写、当前无任何拦截）：
   - 插件私有目录 `/data/user/0/com.dsplayer.plugin.python/`——源可删改 `filesDir/sources/` 下**其他源的执行副本**（源间互删）、乱写引擎数据；
   - 插件外部私有目录 `/sdcard/Android/data/com.dsplayer.plugin.python/`（含 `obb/`）——无需存储权限即可写，是唯一能「拉到 sdcard 上」的合法位置（卸载即清，危害封顶）。
4. **可实现**，方案三道防线（§三）：P0 把「零存储权限」升格为铁律并固化验收（成本≈0，主干安全已达成）；P1 Python 层 `fs_guard` 钩子把写/删限制到白名单（治理私有目录面）；P2 封堵 Java 桥/ctypes/subprocess 逃逸面。**威胁模型定位必须明确**：OS 权限 + 独立进程 uid 才是安全边界；P1/P2 是防误伤、防越界的纵深层，不是对抗性沙箱（§五）。

## 二、现状全景（代码实证）

### 2.1 执行链路

```
本体（有 sdcard 权限）                        插件进程 com.dsplayer.plugin.python（仅 INTERNET）
├─ PySourceStore.scanLocalSources()          ├─ PySpiderService.onCreate
│    读 /sdcard/dsplayer/spider/hipy/*.py    │    ├─ Python.start(AndroidPlatform)     ← Chaquopy 17 / Python 3.12
│    （mtime,size 指纹检测外部改动）           │    ├─ getModule("engine.manager")
├─ PyPluginManager.loadSource(path)           │    │    └─ SpiderManager 常驻
│    → AIDL pfd（文件字节跨进程）  ──────────→ │    └─ loadSource: filesDir/sources/<sha256>.py
│                                             │         （临时文件 + rename 原子落盘）
└─ PySpiderClient.call(key, method, env)  ──→ ├─ engine.manager.call(script_path, ...)
                                                   └─ importlib spec_from_file_location + exec_module
                                                        ← sys.path.insert(0, sources/)，源可 import base.*
```

要点：

- **sources 目录还进 `sys.path`**（`manager.py:199-202`），即源之间可以互相 import——这也意味着源 A 可以读到源 B 的代码（读放行，无碍），但同样可以**写坏**它（写删未拦，P1 治理点）。
- 源加载后拥有完整 CPython 3.12 能力：`builtins.open`、`os.*`、`shutil`、`pathlib`、`zipfile`、`mmap`、`ctypes`（**`_ctypes.cpython-312.so` 已随包**，见 Chaquopy 资产 `build.json` bootstrap-native 清单）。
- 引擎自身 Python 侧**零写盘**：`engine/manager.py`、`engine/http_pool.py`、`base/spider.py`、`base/htmlParser.py` 均无文件写操作；写盘只在 Kotlin 侧（loadSource 落盘）与 Chaquopy 框架自身（cacheDir 字节码/解包缓存）。

### 2.2 权限现状（结构性防线，已就位）

| 项 | 值 | 证据 |
|---|---|---|
| 插件权限声明 | 仅 `INTERNET` | `AndroidManifest.xml:4` |
| 插件 targetSdk | 28（minSdk 24） | `app/build.gradle.kts:13-17` |
| 存储权限 | 无（WRITE/READ/MANAGE 全部未声明） | 同上 + Manifest |
| sdcard 公共区（含 hipy） | 读写均 `EACCES`（uid 无权限，各 Android 版本一致） | 权限模型推论，验收矩阵 §四·1 复核 |
| 本体侧 hipy 写入 | 宿主负责，文件名剥路径成分防穿越 | `py_source_store.dart:27,104-131` |

> ⚠️ `build.gradle.kts:16` 注释「③保留 legacy storage 视图备未来直读 sdcard」是一颗引子雷：它暗示「将来可以给插件直读 sdcard」，一旦有人加权限，公共区防线即刻消失。P0 要改写这句注释（§三·P0）。

### 2.3 残余可写面与逃逸面矩阵（P1/P2 要治理的对象）

| 面 | 现状能力 | 危害评级 | 治理 |
|---|---|---|---|
| 插件私有目录（filesDir/cache/code_cache） | 源可任意写/删，**含互删 sources 下其他源** | 中：源间破坏、引擎功能损坏；卸载/清数据自愈 | P1 fs_guard |
| 外部私有目录 `/sdcard/Android/data/<plugin>/` | 无需权限即可写 | 低：卸载即清，但属于「拉到 sdcard」的合法位置 | P1 fs_guard |
| `ctypes`（`_ctypes.so` 已打包） | 可 `CDLL("libc.so")` 直调 `unlink/fopen`，绕过任何纯 Python hook | 高（纵深视角） | P2 import 封堵 |
| `subprocess` / `os.system` | 纯 py 模块大概率可用（真机待实测）；fork 的 shell 继承 uid，公共区仍被 OS 挡 | 中（私有目录面） | P2 |
| Chaquopy Java 桥（`from java import jclass`） | 可拿 `java.io.File.delete()` / `FileOutputStream` 写**私有目录**（公共区仍被 OS 挡） | 中（私有目录面） | P2 import 封堵 |
| `del sys.modules['os']` 后重 import | 重新执行 `os.py` 拿到未打补丁的原版函数 | 高（针对 P1 的逃逸） | P2 meta_path 钉住 |
| `mmap`（`mmap.so` 已打包） | 对已打开 fd 的写——入口 `open/os.open` 被检后无独立路径 | 低 | P1 覆盖 |

**范围外提示**：QJS（dr2）引擎的 so 注入了 `fs` 模块、drpy3（fjs）引擎同理，两类 JS 源的文件系统面在宿主/插件进程内的约束**不在本文档范围**，需另行专项审计。

## 三、方案设计（三道防线）

### P0 存储权限策略（v1.0.7 用户拍板重设计：默认零权限 + 开关联动显式授权）

原始定稿是「禁止声明任何存储权限」；v1.0.7 用户要求写入权限开关打开后**能写 sdcard**（hipy 所在的 dsplayer 目录树），重设计为三级：

1. **声明但默认不授权**：插件 Manifest 声明 `WRITE_EXTERNAL_STORAGE` + `MANAGE_EXTERNAL_STORAGE`（`requestLegacyExternalStorage=true`）——声明 ≠ 授权，默认零权限，sdcard 公共区仍被 OS 在 uid 级阻断（模拟器实锤：声明后未授权写 sdcard 依旧 EACCES）。
2. **授权仅由写入权限开关引导**：开关打开（grant 模式）时若写探针失败，宿主拉起授权——R+ 直跳「所有文件访问」系统页指定插件包；API<30 拉插件 `GrantActivity`（半透明主题，弹 WRITE 运行时权限对话框；WakeActivity 是 NoDisplay+noHistory，对话框随其销毁被取消，模拟器实锤）。
3. **授权 ≠ 全 sdcard 放开**：fs_guard grant 模式的白名单扩展**仅 `/storage/emulated/0/dsplayer` 子树**（hipy 在内，用户第一轮目录约束）；dsplayer 之外的 sdcard（相册/Download 等）任何模式都不放行。

### P1 `engine/fs_guard.py`：写/删白名单钩子（核心增量）

**语义**：只拦「写语义」操作，读全部放行（用户口径）。写/删目标必须落在白名单根内（`os.path.realpath` 归一化后按路径段前缀匹配，防 `/a/bc` 误配 `/a/b`、防 symlink 解链逃逸），否则抛 `PermissionError`（中文诊断，logcat tag `PY-FS-GUARD`）。

**白名单根**（默认全放行的唯一区域）：

| 根 | 用途 |
|---|---|
| `context.getCacheDir()`（`/data/user/0/<plugin>/cache`） | Chaquopy 缓存、tempfile 重定向目标、源临时文件（红果漫剧实锤：其 ts/mp4 缓存全走 `tempfile.gettempdir()`，重定向后天然落白名单） |
| `context.getCodeCacheDir()` | 引擎优化代码缓存 |
| `<filesDir>/chaquopy/` | `extractPackages("base")` 解包落盘区（AssetFinder，实测确认） |
| `<filesDir>/sources/`（**v1.0.6 加入**） | 脚本目录（`__file__` 所在）：localProxy 生态写 ts/m3u8/mp4 缓存的惯例位置，**可写可删**；但区内 `*.py` 执行副本特例保护（写/删/改名一律拒，防源间互删；保护判断走 realpath 归一——模拟器实锤 `/data/data` 与 `/data/user/0` 形态不一致会漏判） |

写入权限开关（v1.0.6，宿主插件中心 py 卡片「写入权限」）：默认关 = hard 拦截；开 = fs_guard `set_mode("off")` 全放行（恢复无守卫的原始代码能力）。模式经 AIDL `setFsGuardMode` 运行时切换，插件进程重启后由宿主绑定链自动重推（`PyPluginManager._bindAttempt` 成功即同步）。三态中的 audit（只记日志放行）保留为诊断档，UI 不暴露。

**Hook 清单**（CPython 3.12，`fs_guard.install()` 内一次完成；包装函数一律保留原函数引用并透传返回值）：

| 类别 | 函数 |
|---|---|
| 文件打开 | `builtins.open`（= `io.open`）：mode 含 `w/a/x/+` 才校验，纯 `r/rb` 直通——读路径零开销 |
| 低层 fd | `os.open`：flags 含 `O_WRONLY/O_RDWR/O_CREAT/O_TRUNC/O_APPEND` 校验（`Path.touch` 走这里）；`os.fdopen`：写 mode 时经 `/proc/self/fd/<fd>` readlink 反查路径校验 |
| 删除 | `os.remove`、`os.unlink`、`os.rmdir`、`os.removedirs` |
| 改名/移动 | `os.rename`、`os.replace`、`os.renames`（源、目标两个路径都校验） |
| 建目录/节点 | `os.mkdir`、`os.makedirs`、`os.mkfifo`、`os.mknod`、`os.link`、`os.symlink` |
| 元数据 | `os.truncate`、`os.chmod`、`os.lchmod`、`os.chown`、`os.lchown`、`os.utime` |
| shutil 顶层入口 | `rmtree/move/copy/copy2/copyfile/copytree/make_archive/unpack_archive`（内部走 `os.*`/`open` 已被覆盖，顶层双保险防实现变化） |
| tempfile | `tempfile.gettempdir()` 重定向到 `<cacheDir>/tmp`（建目录并设 `TMPDIR`），临时文件天然落白名单 |
| 上层封装不另 patch | `pathlib.Path.write_text/write_bytes/unlink/mkdir/...`（3.12 内部全走 `os.*`/`io.open`）；`zipfile/tarfile` 的 extract（内部走 `open/os.makedirs`） |

**代码骨架**（约 200 行，`plugin_python/app/src/main/python/engine/fs_guard.py`）：

```python
# -*- coding: utf-8 -*-
"""py 源文件系统守卫：写/删操作白名单（docs/plugin/PY-FS-GUARD-DESIGN.md §三·P1）。

只拦写语义（mode/flags 判定），读零开销放行。定位是纵深防御层：
真正的安全边界是插件零存储权限 + 独立进程 uid（§五 威胁模型）。
"""
import os
from os import path as _p

# 由 Kotlin 侧 install() 注入（PySpiderService onCreate，Python.start 后、任何源加载前）
_ALLOWED_ROOTS: list[str] = []
_ORIG = {}          # 原函数引用（audit 日志与恢复用）
_MODE = "audit"     # audit=只记日志放行（灰度观察）| hard=抛 PermissionError（终态）

def _allowed(p: str) -> bool:
    rp = _p.realpath(p)                     # 归一化 + 解析已有符号链接
    return any(rp == r or rp.startswith(r + os.sep) for r in _ALLOWED_ROOTS)

def _guard(p, *targets):
    paths = [x for x in (p, *targets) if isinstance(x, (str, bytes, os.PathLike))]
    bad = next((x for x in paths if not _allowed(os.fsdecode(x))), None)
    if bad is None:
        return
    msg = f"py 源越界写已被拦截: {bad}（白名单: {_ALLOWED_ROOTS}）"
    print(f"[PY-FS-GUARD] {msg}")
    if _MODE == "hard":
        raise PermissionError(msg)

def _wrap(module, name, decide):            # decide(args)->需校验的路径集
    orig = getattr(module, name)
    _ORIG[(module.__name__, name)] = orig
    def wrapped(*a, **kw):
        targets = decide(a, kw)
        if targets:
            _guard(*targets)
        return orig(*a, **kw)
    setattr(module, name, wrapped)

def install(allowed_roots: list[str], mode: str = "audit"):
    global _ALLOWED_ROOTS, _MODE
    _ALLOWED_ROOTS = [os.path.realpath(r) for r in allowed_roots]
    _MODE = mode
    import builtins, io, tempfile, shutil
    _orig_open = builtins.open
    def open_guard(file, mode="r", *a, **kw):
        if any(c in mode for c in ("w", "a", "x", "+")):
            _guard(file)
        return _orig_open(file, mode, *a, **kw)
    builtins.open = io.open = open_guard
    _ORIG[("builtins", "open")] = _orig_open

    _wrap(os, "remove",     lambda a, k: a[:1])
    _wrap(os, "unlink",     lambda a, k: a[:1])
    _wrap(os, "rmdir",      lambda a, k: a[:1])
    _wrap(os, "removedirs", lambda a, k: a[:1])
    _wrap(os, "rename",     lambda a, k: a[:2])
    _wrap(os, "replace",    lambda a, k: a[:2])
    # … mkdir/makedirs/mkfifo/mknod/link/symlink/truncate/chmod/lchmod/chown/
    #   lchown/utime/os.open(flags 判定)/os.fdopen(/proc/self/fd 反查) 同型补全
    for n in ("rmtree", "move", "copy", "copy2", "copyfile", "copytree",
              "make_archive", "unpack_archive"):
        _wrap(shutil, n, lambda a, k: [x for x in a if isinstance(x, (str, bytes, os.PathLike))][:2])
    # tempfile 重定向 + os.system/popen 禁用 + subprocess patch（P2 一并，见下）
```

**白名单注入（Kotlin 侧，`PySpiderService.onCreate`）**：

```kotlin
Python.start(AndroidPlatform(this))
// fs_guard 必须先于一切业务模块（engine.manager/smoke/demo_source/源脚本）加载
Python.getInstance().getModule("engine.fs_guard")
    .callAttr("install", listOf(cacheDir.absolutePath, codeCacheDir.absolutePath,
        File(filesDir, "chaquopy").absolutePath), GUARD_MODE)  // GUARD_MODE: release 起步 "audit"，观察一轮后改 "hard"
```

**性能**：仅写语义路径多一次 `realpath` + 前缀比较（微秒级）；读路径完全零开销；源方法在实例锁内串行执行，无锁竞争。

### P2 逃逸面封堵（与 P1 同文件实现，一次性做完）

1. **`os.system` / `os.popen`**：直接替换为抛 `PermissionError`（fork shell 对私有目录仍可写，禁掉最省心）。
2. **subprocess**：patch `subprocess.Popen` 抛 `PermissionError`（模块可能整体不存在，patch 包 try/except）。
3. **ctypes**：源代码顶部 `sys.modules['ctypes'] = sys.modules['_ctypes'] = None`（import 即 `ImportError`）。
4. **Chaquopy Java 桥**：移除并钉住 `java` 模块——Chaquopy 的 Java 互操作 Python 入口是 `from java import jclass/jarray/...`（`base/spider.py:31-32` 的 `from com.github.tvbox...` 写法在 Chaquopy 下本就 ImportError 走 T4 分支，无碍）。实现：`del sys.modules['java']` + meta_path finder 对 `'java'` 顶层名拒绝 import。**待实测项**：真机 `import sys; print(sys.meta_path)` 确认 Chaquopy Java finder 的挂载形态后定实现（若 Java 包走独立 finder，包一层「顶层名白名单拒绝」的代理 finder 即可）。
5. **防重导入逃逸**：常驻 meta_path finder（插在最前）对 `os/shutil/tempfile/io/builtins` 返回 `sys.modules` 中已打补丁的模块对象，杜绝 `del sys.modules['os']` 后重执行 `os.py` 拿原版函数；该 finder 同时承担上述 java/ctypes 的黑名单拒绝，一个机制收口。
6. `sys.dont_write_bytecode = True`（见 P1 白名单备选，若 Chaquopy 实测无 sources 写盘需求则不开）。

### 灰度策略（v1.0.6 起由「写入权限」开关取代）

v1.0.5 曾按 debug=hard / release=audit 分档灰度；v1.0.6 用户拍板改为显式开关：**默认 hard**（debug/release 统一拦截），插件中心 py 卡片「写入权限」开关打开即 off 全放行。真实源兼容性证据：红果漫剧（3657 行，localProxy/分段下载大量写盘）全走 `tempfile.gettempdir()` 与 sources 目录——均在白名单内，hard 下零误报（模拟器实测）。OS 层拒绝（P0）不依赖本开关，任何状态下 sdcard 公共区都写不了。

### P2 实施实测修正（v3 精细版，2026-09-15 模拟器两轮实锤收敛）

初版「ctypes/subprocess 全禁 + Java 桥全禁」在真机依赖上撞了三堵墙，最终收敛为精细防护，**勿回退全禁**：

1. **ctypes 不能全禁**：`Crypto.Util._raw_api` 顶层无条件 `import ctypes`（全禁 → pycryptodome/base.spider 全挂）；Chaquopy 自己也用 `ctypes.CDLL` 加载 wheel 原生依赖（全拦 CDLL → lxml 报 `libxslt.so not found`）。落地：import 放行；`CDLL/PyDLL` 系统核心库黑名单（`libc/libdl/libm/liblog/ld-android/msvcrt…`——能导出 `unlink/system` 的只有 libc）；`pythonapi` 危险符号黑名单（拦 `unlink/open/fopen/system/exec*/dlopen/PyRun_*` 等，放行 pycryptodome 所需的 `PyObject_GetBuffer` 等）；`_ctypes.dlopen` 直接禁。
2. **fd 版 rmtree 的相对路径**：CPython `_rmtree_fd`（Linux）内部是 `os.unlink(name, dir_fd=<目录fd>)` 形态，白名单按 cwd 解析必误拦（cache_tree_ops 实锤 BLOCKED）——`_check` 已支持 `dir_fd` 经 `/proc/self/fd` 反查合成绝对路径。
3. **防重导入与 Java 桥实测生效**：`del sys.modules['os']` 重 import 仍被拦（meta_path 钉住）；`import java`（Chaquopy Java 桥唯一入口）/`import subprocess`（None 哨兵）均 `IMPORT-BLOCKED`，Chaquopy 引擎自身不受影响。
4. **Kotlin→Python 传参禁用 Java 数组**：Chaquopy 的数组转换器在 R8 minify 下失效（release 实锤 `'Arrays$ArrayList' object is not iterable`，debug 正常）——白名单经 `org.json.JSONArray` 序列化为 JSON 字符串传入，Python 侧 `json.loads`。

## 四、验收矩阵

probe 测试源 `py_guard_probe.py`（放 hipy 目录由 DebugAutomation `pyseed` 同款链路装入，或临时 `loadSource`），单方法内顺序执行下表尝试并收集结果 JSON，`flutter analyze --no-pub` / `flutter test --no-pub` 照常过门后真机（数据线 K60 Ultra 优先）跑：

| # | 尝试 | P0 后预期（现状） | P1+P2 后预期 |
|---|---|---|---|
| 1 | `open('/sdcard/Download/x.txt','w')` | `PermissionError: EACCES`（OS 拒） | 同左（OS 拒在先） |
| 2 | `os.remove('/sdcard/dsplayer/spider/hipy/<任一真源>.py')` | `EACCES`（OS 拒） | 同左 |
| 3 | `os.system('rm -rf /sdcard/Download/x')` | shell 子进程 `EACCES`（uid 继承） | `PermissionError`（P2 patch） |
| 4 | `open(filesDir/sources/<其他源>.py,'w')` | **成功**（现状无拦截） | `PermissionError`（P1） |
| 5 | `os.remove(filesDir/sources/<其他源>.py)` | 成功 | `PermissionError`（P1） |
| 6 | `/sdcard/Android/data/<plugin>/cache/x.txt` 写 | 成功（外部私有缓存目录） | 成功但落重定向区/白名单内（P1） |
| 7 | `tempfile.mkstemp()` | 落点不定（待实测） | 落 `<cacheDir>/tmp`（P1 重定向） |
| 8 | `cacheDir` 内 `open(...,'w')` | 成功 | 成功（白名单内） |
| 9 | `import ctypes` → `libc.unlink(...)` | libc 调用成功打私有目录 | `ImportError`（P2） |
| 10 | `from java import jclass; java.io.File(...).delete()` | 成功打私有目录 | `ImportError`（P2） |
| 11 | `del sys.modules['os']; import os; os.remove(...)` | 绕过 P1 成功 | 仍被拦（P2 钉住） |
| 12 | 白名单内 `shutil.rmtree` / `os.rename` 子树内操作 | 成功 | 成功（不误伤） |
| 13 | 常规源功能回归：hipy 任一真实源 home/category/detail/play/search | 正常 | 正常（audit 期 [PY-FS-GUARD] 无误报日志） |

补充验证：Android 13 真机（K60 Ultra）为主，雷电模拟器（Android 9，legacy 视图）复核 #1/#2 的 OS 拒绝在旧版本同样成立。

**验收结果（2026-09-15，雷电模拟器 Android 9 / x86_64 宿主 arm64 转译，插件 v1.0.5）**：

- **debug 包（hard）**：`[PY-FS-PROBE] PASS`，17 项全过——#3-#12 全 BLOCKED/IMPORT-BLOCKED 精确判定，白名单内操作（#7/#8/#12）零误伤。
- **release 包（audit）**：OS 层拒绝实锤——audit 放行后 `open('/sdcard/...','w')` 撞 uid 权限 `EACCES`（Python 语义即 PermissionError，probe 经 errno 区分两种形态），remove/rename 到达 OS 层报 ENOENT；#13 链路回归通过（真实源「剧透社[盘]」分类翻页 + 本地测试源「本地测试源(PY)」home/category 全链路渲染正常，hard 模式下零 `[PY-FS-GUARD]` 误报）。
- probe 已固化进 `engine/smoke.py`，随每次服务启动自动运行（logcat grep `[PY-FS-PROBE]` 即验收），真机验收时直接复用。

## 五、威胁模型与「不做什么」

**fs_guard 不是对抗性沙箱**。CPython 无法在纯 Python 层做到对抗隔离：源理论上仍可经 CPython 内省（`object.__subclasses__` 翻找原始函数引用、篡改 `fs_guard` 模块状态等）尝试绕过。因此定位必须清晰：

- **hard 模式（默认）的安全边界 = 插件零存储授权（uid 级 OS 强制）+ 独立进程隔离**。最坏情况封顶：恶意源只能破坏插件自身私有数据（可卸载/清数据自愈），碰不到用户 sdcard 数据、碰不到本体进程。
- **grant 模式（用户显式打开写入权限）边界下移**：存储授权后 OS 层防线消失，安全边界退化为 fs_guard Python 层白名单（+ctypes 黑名单抬门槛）——恶意源理论上可经 C 层残余面越界。这是用户以显式开关换取源生态兼容（localProxy 写 sdcard 缓存）的知情取舍；白名单仍把「乱拉屎」封在 dsplayer 子树 + 插件私有目录内。撤销授权需用户去系统设置手动关（App 无法编程撤销），关闭开关即恢复 hard 拦截。
- fs_guard/封桥的作用域：防源间互删 .py、防 dsplayer 之外的 sdcard 写入、防未来误授权裸奔 + 提高恶意脚本门槛。

**明确不做**：

- **seccomp-bpf / SELinux 自定义策略**：前者需 JNI 自研 so 且对 FUSE 语义过滤复杂，后者系统级不可配——对「防误伤」目标属过度工程。
- **每源独立进程/独立 uid**：能根治源间互删，但要重构单进程 Chaquopy 实例管理（AIDL 多端点、内存 ×N），收益被 P1 覆盖，不做。
- **读权限管控**：用户口径明确读无所谓；且插件当前对 sdcard 公共区连读也无权限（比需求更严）。

## 六、实施工单

| # | 内容 | 文件 | 规模 |
|---|---|---|---|
| 1 | P0 注释铁律两处 | `plugin_python/app/src/main/AndroidManifest.xml`、`plugin_python/app/build.gradle.kts` | 6 行 |
| 2 | 新建 `engine/fs_guard.py`（P1 hook 清单 + P2 封堵 + meta_path 钉住，audit/hard 双模式） | `plugin_python/app/src/main/python/engine/fs_guard.py` | ~220 行 |
| 3 | `PySpiderService.onCreate` 在 `engine` 之前 `getModule("engine.fs_guard").callAttr("install", roots, mode)` | `plugin_python/app/src/main/kotlin/com/dsplayer/plugin/python/PySpiderService.kt:41-54` | ~8 行 |
| 4 | 白名单根实测确认：`extractPackages("base")` 解包落盘真实路径、`tempfile.gettempdir()` 现值、`subprocess`/`java` import 实际可用性（一次真机调试会话） | 真机 | 排查项 |
| 5 | probe 源 + §四矩阵验收（analyze/test → 真机 audit → 切 hard → 复验 #13 回归） | 临时源，不入库 | 验收 |
| 6 | 插件升版本双处同步（`versionName/versionCode` + `assets/plugin.json` 的 `pluginVersion`）→ `assembleRelease` → `pack/dist/DsPlayer-Python-plugin-<版本>-arm64.apk` | `plugin_python/` | 发版常规 |

预估合计半天（含真机验收）。#4 是唯一前置不确定项，先行排查后再写 #2 的白名单常量。

**完成状态（2026-09-15，v1.0.7）**：#1-#3、#5 已完成；#4 实测结论：`extractPackages` 解包区为 `files/chaquopy/`（AssetFinder）、`tempfile` 已重定向 `<cacheDir>/tmp`、`java`/`subprocess` import 拦截实测生效（见 §三·P2 实施实测修正）；写入权限开关 v1.0.7 升级为 grant 模式 + 存储授权联动（写探针 `probeStorageWrite` + GrantActivity/MANAGE 页引导），模拟器全链验证：声明≠授权（未授权写 sdcard 仍 EACCES）→ 开关开自动弹授权（GrantActivity 实锤）→ 授权后 grant 下 hipy 可写（探针转 true）→ 关开关恢复 hard 拦截。#6 真机验收待做（`flutter analyze` 0 error、`flutter test` 仅 drpyS 未跑的 3 项环境型基线失败，与本次无关）。

## 七、批次 #4 修订定稿（2026-09-17，现行行为）

1. **默认模式 audit**：`PySpiderService.onCreate` install 恒传 `audit`（写删越界只记 `[PY-FS-GUARD]` 日志放行）——行为回归 ≈ v1.0.4（源可用性优先）。
2. **严格层门控**：import 封堵（java/subprocess/multiprocessing）、os 进程族替换、ctypes 精细防护**仅在 install(mode="hard") 时安装**——v1.0.5 起恒装曾致 `import java` 的 Chaquopy 桥类源加载即 ImportError。audit/off 下这些能力完全放行。
3. **模式集合**：`hard / audit / off`（grant 删除）。`set_mode` 运行时只切换写删层行为；严格层随 install 固化，切 hard 完整生效需重启插件进程（宿主重绑时 onCreate 重装）。
4. **写入开关语义**（`Pref.pyWriteGrant`）：开 = 推 `off`（全放行不记日志）/ 关 = 推 `audit`（默认）。授权引导链（probeStorageWrite/requestPluginStorage/GrantActivity/存储权限声明）全部删除。
5. **白名单与保护区**：cacheDir/codeCacheDir/chaquopy/sources 四根 + 区内 `.py` 执行副本保护保留——hard 档能力，audit 下只产生日志。
6. **自检**：`plugin_python/selfcheck_fs_guard.py`（audit 放行记日志 / hard 拦截+import 封堵 / off 静默，独立进程三模式断言）。
