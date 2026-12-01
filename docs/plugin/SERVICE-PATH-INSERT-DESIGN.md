# 服务表单路径插入：SAF 选文件/目录一键回填启动参数

> 状态：已实施（真机验收通过） ｜ 最后更新：2026-09-16 ｜ 关联代码：lib/pages/plugins/widgets/service_sheets.dart、lib/services/binary_plugin/service_model.dart、android/…/PyPluginBridge.kt、lib/services/py_plugin/py_plugin_manager.dart
> 原型：`docs/plugin/service-path-insert-prototype.html`（与 services-prototype.html 同一设计语言，动态主题四档）

## 一、需求与定位

node / php 服务普遍靠启动参数指定程序文件入口（`node index.js --port 10000`、`php -S 0.0.0.0:9980 -t 目录`）。现在路径全靠手输——路径长、易打错、`__sdcard__` 占位符对小白不友好。本设计在服务表单的「启动参数」「工作目录」字段加**选文件 / 选目录按钮**：点按拉起系统选择器，选中 sdcard 上的文件/目录后自动把路径**归一成占位符形态**插到参数里。

```
点「启动参数」旁 📁文件 / 🗀目录 按钮 → 系统选择器（初始定位 sdcard/dsplayer）
  → 选中 index.js → 参数框自动追加 `__sdcard__dsplayer/server/node/demo/index.js` + toast
```

## 二、现状与复用审计（关键结论）

| 既有实现 | 底层 | 返回 | 复用判定 |
|---|---|---|---|
| T4 action `[folder]`（action_views.dart） | `FilePicker.getDirectoryPath()` | **物理路径**（SAF tree 转换） | 思路可复用，但无法指定初始目录（file_picker 该 API 仅桌面支持 initialDirectory）→ **改用自家通道更优** |
| T4 action `[file]` | `FilePicker.pickFiles()` | **应用缓存拷贝路径**（`/data/user/0/…/cache/file_picker/<随机名>`，file_picker 把 content URI 拷贝落地） | ❌ **不可直接复用**——服务启动参数要传给子进程的是 sdcard 原文件路径；拷贝路径丢原名/扩展名、与原文件不同步 |
| `PyPluginBridge.openTreePicker`（存储授权用） | 原生 SAF `ACTION_OPEN_DOCUMENT_TREE`，`EXTRA_INITIAL_URI` 已定位 `primary:dsplayer` | **tree URI 字符串**（如 `content://com.android.externalstorage.documents/tree/primary%3Adsplayer%2Fserver%2Fnode`） | ✅ **目录选择直接复用**——URI 纯 Dart 可解码出物理路径（见 §3.2）；初始定位 dsplayer 与「服务脚本约定都在 sdcard/dsplayer」天然契合 |
| 文件选择 | ——无现成物理路径通道—— | | ⚠️ **需新增**：原生 `openDocumentPicker`（SAF `ACTION_OPEN_DOCUMENT`，~15 行 Kotlin，对齐 REQ_TREE 模式）+ Dart 解码 |

**核心洞察**：SAF 不给物理路径，但 sdcard 文件/目录的 externalstorage URI 本身就编码了物理路径（`primary:<相对路径>`）——**纯 Dart 字符串解码**即可拿到 `/storage/emulated/0/...`，无需任何原生路径查询 API。

## 三、方案设计

### 3.1 入口与交互

| 字段 | 按钮 | 说明 |
|---|---|---|
| 启动参数（基本段，主诉场景） | label 行尾 📄「文件」+ 🗀「目录」两个小图标钮 | 主入口 |
| 工作目录（高级段） | label 行尾 🗀「目录」 | 选服务根目录 |
| PID 文件 / 可执行文件 | 不加 | PID 留空自动生成；可执行在插件目录内（占位符 chips 已覆盖） |

- 插入目标 = 表单既有 `lastFocused` 机制（最后聚焦的路径字段），缺省**启动参数**；插入点 = 参数尾部 + 空格分隔（复用 `insertChip` 同款行为）
- 选中后归一为占位符形态插入 + toast「已插入路径」；Android 专属按钮（`Platform.isAndroid`，桌面冻结条款，桌面保持手输）

### 3.2 SAF URI → 物理路径解码（纯 Dart 工具）

```
tree URI:      …/tree/primary%3Adsplayer%2Fserver%2Fnode
document URI:  …/document/primary%3Adsplayer%2Fserver%2Fnode%2Fdemo%2Findex.js
解码：取 /tree/ 或 /document/ 之后整段 → urldecode → `primary:dsplayer/server/node`
     → `primary:` 换成 `/storage/emulated/0/` → 物理路径
```

- 仅 `com.android.externalstorage.documents` authority 可解码（sdcard 文件/目录都走它）；用户从「下载 / 最近文件」等其他 provider 选择时解码失败 → toast 引导「请在选择器中从『内部存储』进入选择 sdcard 上的文件」并放弃插入
- 工具函数 `decodeSafPath(uri)` + `toSdcardPlaceholder(path)`（`/storage/emulated/0/` 与 `/sdcard/` 前缀 → `__sdcard__`，注意该占位符展开自带尾分隔符，后接相对路径不再加 `/`）——纯逻辑放 service_model.dart，可单测

### 3.3 原生通道（文件选择，新增一处）

- `PyPluginBridge` 增加 `openDocumentPicker`：`ACTION_OPEN_DOCUMENT`，`type: */*`，`EXTRA_INITIAL_URI` 同样定位 `primary:dsplayer`，`onActivityResult` 新 requestCode 分支原样返回 `uri.toString()`（**不做** takePersistableUriPermission——一次性选择无需占用授权槽位）
- Dart 侧经 `PyPluginManager.openDocumentPicker()` 暴露（channel 沿用现有 SAF 工具通道）

### 3.4 边界与防呆

| 场景 | 处理 |
|---|---|
| 选中路径含空格 + 插入目标是**启动参数** | **阻止插入** + toast「路径含空格：参数按空格分词会断裂，请重命名后重试」（用户既定偏好：防呆硬拦；exec 参数不经 shell，引号是字面量救不了） |
| 含空格 + 其他字段（工作目录/PID） | 正常插入（整字段值不受分词影响） |
| 无存储权限 | 不预检——SAF 选择器本身零权限；选 sdcard 原路径跑服务本来就是服务功能前提（启动失败会报权限原因） |
| 用户取消选择器 | 静默返回 |

### 3.5 目录选中的 package.json 探测提示（2026-09-16 用户拍板：只提示不阻止）

背景：用户选的目录可能不是单文件入口而是一个**标准 Node 项目文件夹**——`node <目录>` 是 Node 内建行为（`tmp/node-entry-test` 本机实证三级解析：package.json `main` → 失效回落 `index.js` → 无 package.json 直跑 `index.js`），**框架零识别逻辑**，把目录原样传给 node 即可。PHP 侧 `-t docroot` 天然以目录为单位，无此问题。

- 选目录确认时探测 `<目录>/package.json`（`dart:io` `existsSync` 一行，存储权限服务场景天然具备）：
  - 存在 → toast「检测到 package.json：node 将按其 main 字段启动（缺失时回落 index.js）」
  - 不存在 → **静默**，零打扰
- **纯信息提示**：任何结果都不拦截、不改写插入值（与端口/空格路径的「防呆硬拦」是两类语义，用户明确拍板此处不阻止）
- 依赖边界（提示文案不展开，文档留档）：内置裸 node 无 npm install 能力，项目 node_modules 须随目录自带；main 指向 `dist/` 的 TS 项目需先构建不适用 sdcard 场景

## 四、任务拆解与验收清单

| # | 任务 | 验收 |
|---|---|---|
| 1 | `decodeSafPath` + `toSdcardPlaceholder` 纯逻辑工具（service_model.dart） | 单测：tree/document URI 解码、`__sdcard__` 归一、非 externalstorage authority 返回 null |
| 2 | 原生 `openDocumentPicker`（PyPluginBridge + MainActivity onActivityResult 分支 + Dart 封装） | 真机：拉起文件选择器且初始定位 dsplayer；取消返回 null |
| 3 | 表单按钮（启动参数 📄 + 🗀 / 工作目录 🗀）+ 插入链路（lastFocused 目标、占位符归一、空格硬拦） | 真机：选 demo/index.js 后参数自动为 `__sdcard__dsplayer/server/node/demo/index.js`，启动 node-demo 成功即端到端证明；空格路径被拦 |
| 4 | 目录选中探测 package.json 提示（existsSync + toast，不阻止） | 真机：选含 package.json 的项目目录出提示；选普通目录静默 |
| 5 | 收尾：文档状态推进 + ROADMAP + UiActions（按钮注册 `svcform.pickfile` / `svcform.pickdir`） | analyze 0 error；doc_check 通过 |

## 五、开放问题（实施前确认）

1. **备选方案**：应用内文件浏览器页（dart:io 列目录、默认定位 sdcard/dsplayer、路径面包屑全程可见、可新建目录）——体验更可控、零 SAF 解码，但约 200 行新页面。建议：一期用系统 SAF（复用 + 少代码，YAGNI），真机若体验差（MIUI 选择器定位失效等）再升级方案 B。
2. 「目录」按钮在启动参数上是否必要（node 场景参数一般传文件；php -S 的 `-t 目录` 场景需要）——建议保留，成本为零。
3. 解码失败的 toast 文案是否需要直接跳转「授权管理」入口——建议不做，文案说清即可。
4. 选目录插入启动参数后是否**顺带自动填工作目录**（同目录，项目相对路径读取的基准）——自动填可能出乎用户意料，建议不做、仅在 package.json 提示文案里带一句「建议工作目录填同目录」。

## 六、实施记录（2026-09-16，真机验收通过）

- **落点**：`service_model.dart` 顶层纯函数 `decodeSafPath` / `toSdcardPlaceholder`（+10 单测含互逆性）；`PyPluginBridge` 增 `REQ_DOC=0x7003` + `openDocumentPicker`（OPEN_DOCUMENT，initial URI=primary:dsplayer，不持久化授权）+ `onDocResult`；`MainActivity.onActivityResult` 对应分支；`PyPluginManager.openDocumentPicker()` Dart 封装；`service_sheets.dart` 表单：启动参数下方「选择文件路径/选择目录路径」+ 工作目录 label「选择目录路径」（`_pickBtn`，Android 专属），`insertAtTarget` 支持 `to` 显式目标，`pickPath` 串解码/归一/空格硬拦/pkg 探测，UiActions `svcform.pickfile`/`svcform.pickdir`（sheet 关闭 finally unbind）。
- **真机验收**（Note 12 Turbo / TLS 无线，K60U 会话同流程）：picker 打开初始定位 dsplayer ✓；选 demo/index.js → 参数尾部自动追加 `__sdcard__dsplayer/server/node/demo/index.js`（截图 + len 日志 57→102）✓；选 `my app.js`（含空格）→ 阻断不插入 ✓；BACK 取消 → `uri=null` 静默 ✓；目录选 proj-demo（含 package.json）→ 插入目录路径 + pkg 提示分支日志命中 ✓。MIUI/AOSP 两套 DocumentsUI 均实测（MIUI 接管与 google documentsui 随机，解码两者通吃）。
- **实施 bug 修正**：初版 `insertAtTarget` 内部缺省链（`lastFocused ?? execCtl`）与 pickPath 判定目标（`lastFocused ?? paramsCtl`）不一致，路径插进了不可见的可执行字段——改为 `to` 显式传参后修复（hot reload 不更新已开表单闭包，验证须重开表单）。
- 质量门：analyze 0 error；`flutter test` 600 过（3 失败均为存量环境性基线）。
