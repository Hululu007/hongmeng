# 外部导入的返回导航与任务栈隔离设计（IMPORT-BACK-NAV）

> 状态：已实施 ｜ 最后更新：2026-09-15
> 关联：docs/plugin/PY-PLUGIN-DESIGN.md §6.4（外部打开 py 文件）、docs/DEEP-LINK-SUB（dsplayer://sub，本设计不动它）。

## 一、背景与问题实锤

### 1.1 用户场景还原

用户正在使用 DsPlayer（看片/听歌/浏览），临时切到 QQ，把一个 py 源文件
「用 DsPlayer 打开」→ DsPlayer 弹出导入确认 → 用户点「安装」→ 按返回键
**想回到 QQ**。现状：返回触发的是主壳 `ShellPage` 的「双击退出」逻辑，
第一次提示「再按一次返回键退出」，2 秒内再按 → `SystemNavigator.pop()`
把整个 app 退掉。用户被迫以「退出 app」的方式结束一次文件导入；若此前的
DsPlayer 正在播放/使用，现场直接被杀（Flutter route 栈销毁，重进回首页）。

### 1.2 复现实录（雷电模拟器 Android 9，2026-09-14）

1. debug 包前台运行中（模拟「正在用」），`am start` 投递
   `VIEW file:///sdcard/import_probe.py` → 日志确认 `onNewIntent` 命中
   **正在运行的主实例**（`intent has been delivered to currently running
   top-most instance`）→ SmartDialog 弹出导入确认框。
2. 点「安装」→ 文件落盘 `/sdcard/dsplayer/spider/py/` 成功。
3. 按返回 → SmartDialog 先吃掉一次 back（关弹窗）；再按 → ShellPage 拦截
   toast「再按一次返回键退出」；节奏内再按 → `SystemNavigator.pop()`，
   activity finish，用户此前的使用现场一并销毁。全程**不存在「回到来源
   app」的路径**。

### 1.3 根因链（三层叠加）

| 层 | 事实 | 后果 |
|---|---|---|
| 组件层 | VIEW/SEND 的 intent-filter 直接挂在 `MainActivity`（`singleTop` + `taskAffinity=""`） | 外部文件导入与「正常启动 app」共用同一个 Activity/任务栈，导入请求直接接管主界面 |
| 任务栈层 | 外部 NEW_TASK 启动按 affinity 匹配 → 复用用户正在用的主任务（或新建一个以导入意图为根的任务） | 一次性导入操作的返回语义被锚定在主任务上 |
| 返回语义层 | `ShellPage` 根级 `PopScope(canPop:false)` 双击退出 + `SystemNavigator.pop()` | 导入完成后的返回 = 退出整个 app，正在使用的现场被杀 |

本质上：**「外部打开文件导入」是一次性任务（finish 即应回到来源），
现状却让它寄生在常驻主任务上**，返回键只能落在主任务的退出语义上。

## 二、业内调研

### 2.1 场景分类学：两类外部进入，两种正确语义

分类标准是**完成动作后的用户意图**，不是「链接 vs 文件」的入口形式：

| 类型 | 用户意图 | 正确返回语义 | 例子 |
|---|---|---|---|
| **一次性导入任务** | 「把这个文件/链接交给 app 处理」，处理完即走 | 完成/取消/返回 → **回来源 app**，app 主现场不受打扰 | 文件管理器/QQ 分享 py 文件；`dsplayer://sub` 订阅导入外链（lang 枚举含 py，下载落盘即终结，无后续内容消费——2026-09-14 用户拍板归此类） |
| **深链导航任务** | 「进 app 看这个内容」，本身就是要用 app | back 沿 app 内返回栈退出 → 回来源 app，允许 app 接管主任务 | B 站视频分享链接（未来若有） |

现状把第 1 类做成了第 2 类的形态，而 DsPlayer 的页面状态（Flutter route
栈）不像微信/B 站那样天然持久化，被打断的损失感远大于内容型 app——这正是
用户抱怨「正常在用的 DsPlayer 被迫停止」的原因。**`dsplayer://sub` 初版
曾按「链接=导航」留在 MainActivity，实为误判：它是订阅导入（校验→确认→
下载→落盘→toast），完成即终结，与文件导入同类，2026-09-14 起同样走 gate。**

### 2.2 各家实践

- **Telegram**：外部分享进来的是独立的 `ShareActivity`（独立 UI、独立任务栈），
  完成/取消即 finish 回来源，主 task 完全不动。是「导入类」操作的标准范本。
- **Clash 系（`clash://install-config` / `cmfa://`）**：动作型深链（导入
  配置）的代表。拉起 app → 确认 → 导入 → 停留 app；**back 通常直接退出
  app**（无 synthetic back stack，官方文档明确 back 不保证回来源）——
  工具类 app 容忍此缺陷，但对「正在用被打断」敏感的 app 不可接受。
  DsPlayer 的 gate 模式（完成/取消/返回均精确回来源 + 主任务零打扰）
  是对此的明确超越。
- **微信/QQ 接收文件**：打开后是独立预览页，back 退出即回来源；即便落在
  主任务（聊天页），其页面状态全量持久化，损失可控。
- **MT 管理器/文件管理器类**：打开文件直接进功能页，back 退出回来源——
  工具型 app 无「正在用被打断」痛点。
- **B 站/网易云音乐**：分享深链拉起后直接进内容页，back 沿返回栈退出回
  来源（深链导航语义）。
- **Chrome**：外链直接进主任务——因为「打开网页」本身就是要用浏览器，
  属深链导航语义，不适用导入场景。

### 2.3 政策边界（Android 12/15 相关限制均不命中）

- Android 12 的 **notification trampoline 禁令**：针对「通知 → 中转
  Activity → 跳目标」模式。本方案是外部 intent 的**直接接收方**，非通知
  中转，不受限。
- Android 15 的 **Safer Intents**：限制「隐式 intent 解析到自家 app 的
  non-exported 组件」。ImportGateActivity 作为外部 VIEW/SEND 的接收方必须
  且天然是 `exported="true"`，外部隐式 intent 打 exported activity 是标准
  路径，不受限。

## 三、方案选型

### 3.1 候选对比

| 方案 | 思路 | 结论 |
|---|---|---|
| A. **独立导入中转 Activity（ImportGateActivity）** | VIEW/SEND intent-filter 迁到独立的透明 gate Activity（独立 taskAffinity + excludeFromRecents），原生完成「确认 → 拷贝落盘 → 通知 Dart 刷新 → moveTaskToBack」 | ✅ 采用。主任务零打扰，back/取消语义天然正确（task 退后台 → 显示来源 app） |
| B. moveTaskToBack 止血 | ShellPage 感知「本次会话由外部导入拉起」，back 时 `moveTaskToBack(true)` 最小化整个任务 | ❌ 只修一半：主任务仍被拉前台打断；冷启动导入会让 app 驻留后台行为怪异 |
| C. 原地修补双击退出 | 导入弹窗存在时屏蔽双击退出 | ❌ 返回仍回不到来源；主任务被复用的打断问题原样保留 |

### 3.2 方案 A 总览

```
QQ/文件管理器 ── VIEW/SEND(py) ──▶ ImportGateActivity（独立 task，透明）
浏览器/聊天工具 ─ dsplayer://sub?┘
                                     │ 读流（文件名/字节）/ 解析深链参数
                                     │ .py 守卫 / sub 参数校验
                                     │   （非 py → toast 拒绝 → 退后台）
                                     │ 权限？─ 无 ─▶ 转发 MainActivity 走旧链路 → 退后台
                                     ▼
                              确认卡片（取消/安装·下载）
                                     │ 文件：null 字节校验 + 幂等落盘
                                     │      sdcard/dsplayer/spider/py/<name>.py
                                     │ sub：HttpURLConnection 下载 → 落盘
                                     │      dirOf(lang)/fileNameOf 规整路径
                                     │      → channel 通知 Dart syncPyLocalSources
                                     ▼ toast 结果 → moveTaskToBack → 显示来源 app
主任务（正在用的 DsPlayer）：全程 paused，零打扰；SiteController 启动时
本就自动扫描 py 目录（site_service.dart microtask(syncPyLocalSources)），
进程不在时 channel 通知丢弃亦无损失。
```

关键性质：

1. **主任务零打扰**：gate 独立 taskAffinity（`<pkg>.importgate`），外部
   NEW_TASK 启动永不复用主任务；用户正在用的 DsPlayer 连 resume 都不会
   发生，后台听歌/播放不受影响。
2. **返回语义天然正确**：gate 完成/取消/返回键统一 `moveTaskToBack(true)`
   ——task 退后台（excludeFromRecents 下对用户不可见），系统显示下一个
   任务 = 来源 app。不经过 Flutter 返回栈，与「双击退出」彻底解耦。
   不用 finish 的原因：finish 后的实例在 AMS 复用竞态下会收到新 intent
   却不再显示窗口（toast 未消时用户连续导入第二个文件即可触发，导入静默
   失败，模拟器实测）；moveTaskToBack 保留实例，onNewIntent 复用永远安全。
3. **最近任务不留痕**：`excludeFromRecents`，导入是瞬时操作。
4. **UI 用原生轻量卡片**：透明主题 scrim + 圆角白卡片 + 朱红安装按钮，
   色值对齐设计令牌（#E23E2B / 纸白）。导入确认属「系统级中断 UI」，原生
   风格是业内常态（Telegram 分享页同为原生形态）；gate 里不引 appcompat/
   material 依赖，framework `Activity` + shape drawable 实现。
5. **无权限兜底**：gate 检测存储权限缺失时，把原 intent 转发
   MainActivity（NEW_TASK）后 finish——主任务被拉起、走既有 Dart 全流程
   （弹窗 + 授权 + SAF 兜底），行为不劣于现状。已授权场景（绝大多数，用过
   本地源功能即已授权）全程 gate 内闭环。

### 3.3 不动的部分（回归边界）

- MainActivity 的 `PyPluginBridge.handleIncomingIntent` 读流转发链路、
  Dart `_confirmAndInstall`（SmartDialog 弹窗）、Dart
  `SubLinkImport.confirmAndFetch` 全量保留——作为 gate 无权限时的
  fallback 通路继续服务（gate 把原 intent 转发 MainActivity）。
- `PySourceStore.installFromBytes` / `syncPyLocalSources` 逻辑不动；
  gate 原生拷贝对齐其规则（.py 守卫 / 剥路径 / 空内容拒 / null 字节拒 /
  同名同内容幂等）。`SubLinkImport` 的校验/落盘规则同样在 gate 原生复刻
  （lang 白名单 / 文件名规整 / 目录映射），对齐点见 §4.3。

## 四、详细设计

### 4.1 Manifest

```xml
<activity
    android:name=".ImportGateActivity"
    android:exported="true"
    android:launchMode="singleTask"
    android:taskAffinity="${applicationId}.importgate"
    android:theme="@style/DsImportGateTheme"
    android:excludeFromRecents="true"
    android:configChanges="orientation|screenSize|keyboardHidden|uiMode">
    <!-- 原 MainActivity 的 VIEW(py MIME) + SEND(*/*) 两个 filter 原样迁入 -->
</activity>
```

MainActivity 保留：MAIN/LAUNCHER（sub 深链与文件导入的 fallback 接收方）。
`singleTask`：重复导入复用实例走 `onNewIntent`，防叠加；独立 affinity 使
其永不落入主任务。

### 4.2 Gate 流程（ImportGateActivity.kt）

```
onNewIntent/onCreate
  ├─ intent.scheme == "dsplayer" → 走 sub 分支（§4.3）
  ├─ 其余：解析 URI：VIEW → intent.data；SEND → EXTRA_STREAM（取第一个，与旧链路一致）
  ├─ 无 URI → toast「无效的导入请求」→ 退后台
  ├─ 权限 = PyPluginBridge.hasStoragePermission(this)
  │    └─ false → 显式 intent 转发 MainActivity（附原 intent，NEW_TASK）→ 退后台
  ├─ 异步读流（contentResolver.openInputStream，displayName 经 OpenableColumns 查询）
  │    └─ 失败 → toast「py 源「$name」读取失败：$err」→ 退后台
  ├─ .py 守卫（大小写不敏感，剥路径）→ 不符 toast「仅支持导入 .py 源文件」→ 退后台
  ├─ 呈现确认卡片（文件名 + 人类可读大小 + 目录说明；取消/scrim/back = 退后台）
  └─ 「安装」→ 防抖 → 字节校验（空/null 字节拒）→ 幂等落盘
        → PyPluginBridge.notifySourceInstalled(name)   # engine 活着才发，静默容错
        → toast「已安装为本地源「<stem>」」→ 退后台
```

- 大小格式化与 Dart `PySourceStore.humanSize` 同规则（B/KB/MB）。
- 落盘目录 `/storage/emulated/0/dsplayer/spider/py/` 与
  `PySourceStore.localDirPath` 保持同源常量。
- back 键覆写为 moveTaskToBack（同取消语义，见 §3.2 关键性质 2）。

### 4.3 sub 深链分支（dsplayer://sub，同属一次性导入任务）

```
解析 data：lang / name / url 三参数
  ├─ 校验（复刻 Dart SubLinkImport.resolve，非法即 toast「订阅链接无效：<原因>」→ 退后台）：
  │    lang ∈ {ds,dr2,catvod,php,hipy,py,json,jx}
  │    fileNameOf(name)：剥路径、拒空/./..、点后 ≤4 字符视为已有后缀否则按 lang 智能补齐
  │    url 以 http:// 或 https:// 开头
  ├─ 权限检查 → 无则转发 MainActivity（fallback，同文件分支）
  ├─ 呈现确认卡片：标题「检测到订阅源」、内容「下载地址\n<url>\n\n存储位置\n<target>」
  │    + 同名已存在时追加「⚠ 同名文件已存在，保存将覆盖。」；按钮文案「下载」
  └─ 「下载」→ 防抖 → HttpURLConnection 下载（UA DsPlayer/0.1、连接 15s、
        读取 30s 超时）→ 落盘（目录不存在自动创建）
          ├─ 成功：toast「已保存：<dir>/<fileName>（<size>）」
          │        → notifySourceInstalled（lang=py 时让前台 app 实时入库）→ 退后台
          └─ 失败：toast「订阅源下载失败：<原因>」→ 停留 gate（按钮恢复可重试，
                   取消/scrim/back 随时离开）
```

- 目录映射 `dirOf`：json → `/sdcard/dsplayer/json`、jx →
  `/sdcard/dsplayer/jx`、其余 → `/sdcard/dsplayer/spider/<lang>`；
  后缀补齐 `extOf`：json/jx → `.json`、py → `.py`、php → `.php`、
  其余 → `.js`（与 `SubLinkImport` 逐条对齐，两处同步改）。
- 落盘后不改变 app 即时状态（与 Dart 版行为一致）：非 py 类文件由各自的
  消费端（QJS/插件源列表）在下次使用/扫描时发现；py 类经
  `notifySourceInstalled` 实时刷新。

### 4.4 跨层改动

| 文件 | 改动 |
|---|---|
| `PyPluginBridge.kt` | `hasStoragePermission`/`queryDisplayName` 由 private 开放为 internal；新增 `notifySourceInstalled(name)`：`messengerRef != null && dartReady` 时经既有 `com.dsplayer/py_plugin` 通道 invokeMethod(`externalInstalled`)，任何异常静默（进程/引擎不在时丢弃，启动自扫兜底） |
| `AndroidManifest.xml` | filter 迁移（VIEW/SEND/sub 三个 filter 全部归 gate）+ gate 声明 |
| `res/` | `values/styles.xml` 加 `DsImportGateTheme`（Translucent）；`layout/activity_import_gate.xml`（标题/文案/按钮文案由代码按分支填充）；`drawable/bg_import_gate_card.xml`、`bg_import_gate_btn_primary.xml` |
| `py_incoming_service.dart` | `_handle` 新增 `externalInstalled` case → `SiteController.to.syncPyLocalSources()`（已注册才调），让前台正在用的 app 实时看到新源 |

### 4.5 行为矩阵（改后）

| 场景 | 改后行为 |
|---|---|
| 正在用 DsPlayer，QQ 分享 py → 安装 → 返回 | gate 弹窗（主界面只被半透明 scrim 罩住）→ 安装 → 回 QQ；切回 DsPlayer 现场原样（页面/播放都在） |
| 正在用 DsPlayer，浏览器点 dsplayer://sub 链接 → 下载 → 返回 | 同上：gate 弹窗 → 下载落盘 → 回浏览器；正在用的 DsPlayer 不被打扰 |
| 正在用 DsPlayer，分享 py → 取消/返回 | 直接回 QQ，主任务无任何感知 |
| DsPlayer 未运行，分享 py / 点 sub 链接 → 安装 → 返回 | gate 独立完成导入（不拉起主界面）→ 回来源；下次打开 DsPlayer 源已在列表（启动自扫） |
| 分享非 .py 文件 / sub 参数非法 | toast 原因 → 回来源，不拉任何界面 |
| sub 下载失败 | toast 原因，停留 gate 可重试（取消/back 随时离开） |
| 存储权限缺失 | 转发主 app 走旧链路（弹窗 + 授权流程），行为与现状一致 |

## 五、验收清单（2026-09-14 雷电模拟器 Android 9 全部通过）

- [x] 热启动（正在用）导入 → gate 独立 task 弹窗，安装后回来源（launcher），主任务现场原样保留；源经 externalInstalled 通知实时入库
- [x] 冷启动导入 → 主 app 界面从未拉起（无 MainActivity task），gate 独立完成导入回来源；重开 app 启动自扫入库（scanned 3 ✓）
- [x] 取消 / 返回键 → task 退后台显示来源 app，无残留
- [x] 非 .py（SEND text/plain 分享 txt）→ toast「仅支持导入 .py 源文件」→ 回来源
- [x] 无权限 fallback（pm revoke）→ gate 转发 MainActivity，Dart 链路接管引导授权（与旧链路行为一致）
- [x] dsplayer://sub 深链 → gate 确认卡片（下载地址/存储位置）→ 下载落盘 → 回来源（lang=py 落盘 spider/py/、lang=json 落盘 json/ 均实测）
- [x] sub 参数非法（不支持 lang/坏文件名/坏 URL）→ toast 原因 → 回来源
- [x] 连续导入竞态（moveTaskToBack 修复目标）：第一单完成后立即发第二单，gate 复用实例正常弹新卡片——finish 版在此场景窗口不再显示、导入静默失败（模拟器实测），moveTaskToBack 根治
- [x] `flutter analyze` 0 error；`flutter test` 493 通过（3 个失败为本地 drpyS 未运行的已知基线失败，与本改动无关）

## 六、风险与对策

| 风险 | 对策 |
|---|---|
| 厂商 ROM 对独立 affinity + NEW_TASK 的 task 归宿有差异（回不到来源而回桌面） | task 退后台后的显示顺序由系统 recent 顺序决定，QQ 在其下即回 QQ；即便部分 ROM 回桌面，「不毁主任务」的核心收益不受影响 |
| gate 弹窗期间用户按 HOME | gate 是 excludeFromRecents 的一次性任务，丢失即取消，无残留 |
| 原生拷贝/下载与 Dart 规则漂移 | §4.2/§4.3 已列对齐清单（py 落盘、sub 目录映射/文件名规整/超时参数）；两处都以 sdcard 目录为唯一事实源，扫描入库路径唯一 |
| sub 下载大文件占用 gate（无进度 UI） | 源文件均为 KB 级文本；30s 读取超时 + 失败可重试兜底，后续有需要再加进度 |
| Android 12+ 窗口触摸/透明限制 | gate 是普通全屏窗口（scrim 自绘），无 FLAG_NOT_TOUCHABLE 等穿透 hack，无此风险面 |

## 七、Phase 2 备选（本轮不做）

- 无权限场景在 gate 内闭环（requestPermissions + 系统页 + SAF picker 全套
  原生化）——当前转发主 app 已覆盖，真机反馈复杂再上。
- 多文件 SEND（ACTION_SEND_MULTIPLE）批量导入。
- sub 下载进度条（当前按钮态「下载中…」已够用）。
