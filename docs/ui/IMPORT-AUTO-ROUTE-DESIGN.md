# 外部导入自动路由设计（IMPORT-AUTO-ROUTE）

> 状态：已实施 ｜ 最后更新：2026-09-15 ｜ 关联版本：v0.3.1
> 前置：docs/ui/IMPORT-BACK-NAV-DESIGN.md（ImportGateActivity 独立任务栈与返回导航，本设计在其确认卡片上扩展路由能力）。
> 原型：docs/ui/import-route-prototype.html（导入确认弹窗含自动识别勾选与目录单选的可交互原型）。

## 一、背景与目标

外部导入入口现有两类：

1. **文件导入**（QQ/MT 管理器「用 DsPlayer 打开」/ 分享，VIEW/SEND）：
   现状只收 `.py` 且固定落 `spider/py/`；
2. **订阅深链**（`dsplayer://sub?lang=xx&name=xx&url=xx`）：lang 枚举
   ds/dr2/catvod/php/hipy/py/json/jx。

目标：

- 支持多格式源文件（.py/.js/.json/.php 及其他）从 QQ/MT 打开导入；
- 按内容/扩展名**自动识别归属目录**，识别不出的归集 `spider/txt/`；
- 确认弹窗提供「自动识别」勾选（默认勾上、跨次记忆），去勾后出现
  **目录单选列表**由用户手选；
- 新增 dr3 类型（drpy3 源），drpy3 本地源扫描目录更名为 `spider/dr3/`。

## 二、用户拍板决策记录（2026-09-14）

| 决策点 | 结论 |
|---|---|
| dr3 目录 | 新建 `spider/dr3/`；drpy3-local 扫描目录由 `spider/drpy3` **更名为** `spider/dr3`，**不管存量**（旧目录不再扫描，用户自己迁移） |
| py 目录 | **取消**。所有 py 源落 `spider/hipy/`（hipy 是 py 源）；旧 `spider/py/` 存量用户自己迁移；py-local 源类型标识与 (PY) 显示后缀保留（内部概念不动） |
| dr2 风格 js | `var rule` 风格落 `spider/dr2/`；`spider/js/` **预留**给将来的 nodejs ds 源，不参与自动识别 |
| .json 分流 | 默认落 `dsplayer/json/`（jx 手选可达） |
| 弹窗交互 | 勾选时展示识别结果（如「识别为：drpy3 源 → …」）；勾选状态 Pref 持久化记忆 |
| 手选目录列表 | ~~9 个不含 ds~~ → 2026-10-02 增补：**ds 加入手选**（识别不准时手选落 drpyS 服务源目录），现共 10 个：ds / dr2 / dr3 / js / hipy / catvod / php / json / jx / txt，仍不含 py |

## 三、目录总表（改后）

| 手选项 | 落盘目录 | 默认后缀 | 本端消费端 | 变化 |
|---|---|---|---|---|
| hipy | `/sdcard/dsplayer/spider/hipy/` | .py | py-local（启动自扫，带 (PY) 标识） | **接替 spider/py** |
| dr3 | `/sdcard/dsplayer/spider/dr3/` | .js | drpy3-local（启动自扫，fjs 引擎） | **由 spider/drpy3 更名** |
| dr2 | `/sdcard/dsplayer/spider/dr2/` | .js | 无（预留） | 新增识别目标 |
| js | `/sdcard/dsplayer/spider/js/` | .js | qjs-local（启动自扫） | 预留给 nodejs ds 源，不参与自动识别 |
| catvod | `/sdcard/dsplayer/spider/catvod/` | .js | 无（目录约定） | 新增手选项 |
| php | `/sdcard/dsplayer/spider/php/` | .php | 无（目录约定） | 新增手选项 |
| json | `/sdcard/dsplayer/json/` | .json | T4 drpyS 配置 | 不变（自动识别默认） |
| jx | `/sdcard/dsplayer/jx/` | .json | 解析接口 | 手选可达 |
| txt | `/sdcard/dsplayer/spider/txt/` | — | 无，**识别失败兜底归集** | 新增 |
| html | `/sdcard/dsplayer/spider/html/` | .html | web-local（syncWebLocalSources，名称带 (WEB)） | 2026-10-08 新增：.html/.htm 单文件与 *.web.json 清单 |

## 四、自动识别规则（文件导入，gate 内实现）

对读入的字节按**顺序**判定，产出 `(langKey, 目标目录, 识别名)`：

| 序 | 条件（按序短路） | 识别名 | 目标目录 |
|---|---|---|---|
| 1 | 扩展名 `.py` | hipy py 源 | spider/hipy/ |
| 2 | 扩展名 `.php` | php 源 | spider/php/ |
| 3 | `.web.json` 双后缀（先于 .json 判定防误吞） | web 清单源 | spider/html/ |
| 4 | 扩展名 `.html`/`.htm` | web html 源 | spider/html/ |
| 5 | 扩展名 `.json`（不含 .web.json，已拦） | json 配置 | dsplayer/json/ |
| 6 | `.js` 且（含 `export default new Spider` 或含 `__jsEvalReturn`） | cat 源 | spider/catvod/ |
| 5 | `.js` 且（含 `@header` + `lang:'ds'` 自声明，或 `var rule` + `async`/`await`） | ds 源 | server/node/drpy-node/spider/js/ |
| 6 | `.js` 且内容含 `export default` 且（含 `defineSource` 或含 `meta:`） | drpy3 源 | spider/dr3/ |
| 8 | `.js` 且内容含 `var rule`（无 async 特征） | drpy2 源 | spider/dr2/ |
| 9 | 其余一切（.txt、无扩展名、识别不出的 .js 等） | 未能识别 | spider/txt/ |

html 档（2026-10-08）：Web 源本地目录消费端 syncWebLocalSources 现成
（名称带 (WEB) 后缀）；externalInstalled 分发 lang=html → syncWebLocalSources。

cat 特征（2026-10-02 用户补充）：cat 直连源强特征置顶，防 cat 源同时含
var rule/async 甚至 meta: 时被 ds/dr3 误吞。

ds 特征说明（2026-10-02 用户口径）：`@header lang:'ds'` 为 ds 工具自动生成
（drpy-node 191 样本 100% 带，但他人分享的源可能不含）；`var rule` +
`async`/`await` 是 ds 源基本特征（样本 82%）。ds 判定必须先于 dr2（ds 源
同样含 `var rule` 字段）。误判由手选 ds 兜底纠正。

说明：

- 内容嗅探为**包含匹配**（不做正则，源文件 KB 级、误判由手选兜底纠正）；
  嗅探只读已读入的字节，无额外 IO。
- `.py` 不做 py/hipy 内容细分（py 目录已取消，全部归 hipy）。
- 识别失败不是错误：toast/卡片明确显示「未能识别 → txt」，用户可去勾手选纠正。

## 五、确认弹窗交互（原型见 docs/ui/import-route-prototype.html）

### 多选批量分享（ACTION_SEND_MULTIPLE，2026-10-08）

MT 管理器等文件管理器**多选源文件 → 分享**发 `SEND_MULTIPLE`
（EXTRA_STREAM 为 URI 列表，py/js 混合）。缺此 filter 时多选分享的目标
列表根本选不到 DsPlayer（用户实锤）。设计：

- **入口**：manifest 加 SEND_MULTIPLE + `*/*` filter（分享方对混合类型
  给的 MIME 不定，通配兜底）；
- **读取**：gate 逐个读流，失败/空内容的文件单独记名（含原因），不影响
  其余；全部失败才 toast 退出；
- **识别**：每个文件独立 autoRoute——py/js 混合各自归位（自动路由价值
  场景）；卡片明细逐行展示「文件名 → 识别名」+ 总大小；
- **勾选语义**：勾选自动识别 = 各归各位；去勾 = **全部落到单选目录**
  （多文件无单一默认目录，去勾未手选时 dirline 提示「请选择保存目录」，
  点安装同款校验拦下）；
- **同名覆盖**：逐文件规范名检测，命中数量以「⚠ M 个文件与已有源同名，
  确认后将覆盖」汇总提示，安装时各自收敛；
- **落盘反馈**：toast「已导入 N 个源文件」/「已导入 N 个，失败 K 个：
  名单（前 3 + 等）」；按涉及 lang 去重通知 Dart 刷新（py+js 混合各刷
  一次对应源列表）。

```
┌────────────────────────────────────┐
│ 检测到可用的源                        │
│                                    │
│ 「百忙无果1.js」（18.3KB）            │
│                                    │
│ ☑ 自动识别保存位置       ← 默认勾上，Pref 记忆 │
│ 识别为：drpy3 源                     │
│ 存储位置 sdcard/dsplayer/spider/dr3/ │
│                                    │
│            （去勾 ☐ 后，下方变为：）    │
│ 保存到                              │
│ ○ dr2    ○ dr3    ○ js              │
│ ○ hipy   ○ catvod ○ php             │
│ ○ json   ○ jx     ○ txt             │
│ 存储位置 sdcard/dsplayer/spider/dr2/ │ ← 跟随选中项实时刷新 │
│                                    │
│                 取消  [ 安装 ]       │
└────────────────────────────────────┘
```

- 勾选「自动识别」：展示识别结果 + 存储位置；识别失败显示
  「未能识别 → sdcard/dsplayer/spider/txt/」。
- **同名覆盖（2026-10-02）**：QQ/网盘下载缓存对同名文件自动加序号后缀
  （xxx(1).js），gate 落盘前做**规范名匹配**——剥 (n) 后缀后在目标目录
  找到同名文件即视为版本更迭：卡片红色提示「⚠ 已存在同名源「xxx.js」，
  确认后将覆盖为本次版本」，确认后写回规范名并**清掉全部旧版本变体
  文件**，不再堆积同一源的多份历史版本。sub 深链导入已有同名义提示
  （链接名不经下载缓存，无 (n) 变体问题）。
- 去勾：出现 9 目录单选列表（三列网格），存储位置行跟随选中项实时刷新；
  默认选中跟随识别结果（识别失败默认 txt）。
- 勾选状态 `SharedPreferences`（原生）持久化，key
  `import_gate_auto_detect`，跨次导入记忆；识别结果本身不记忆。
- sub 深链弹窗**不出现**勾选/单选（lang 已由链接明确），仅展示下载地址与
  存储位置（现状不变）。

## 六、sub 深链 lang 枚举更新

- 新枚举：`ds / dr2 / dr3 / js / hipy / catvod / php / json / jx / txt`
  （与手选列表一致；**删除 py**；`ds` 经真机实测回补——2026-10-02 用户反馈
  存量 ds 订阅链接被拒，恢复支持）。
- 兼容：存量链接 `lang=py` 作别名映射到 `hipy`（零成本，防外部已分发的
  链接失效）。
- 目录映射增量：`dr3 → spider/dr3`、`js → spider/js`、`hipy → spider/hipy`、
  `txt → spider/txt`、`ds → server/node/drpy-node/spider/js`（drpyS T4 node
  服务的源目录，由服务端扫描消费，非 spider/<lang> 模式）；其余沿用现表。
- 后缀补齐：`dr3 → .js`（走默认分支）、`js → .js`、`hipy → .py`（原 py 规则
  迁移）、`txt → .txt`；其余不变。

## 七、Manifest MIME 扩展

VIEW filter 在现有 py 三 MIME + octet-stream 基础上增加：

- `application/javascript`、`text/javascript`（.js）
- `application/json`（.json）
- `text/plain`（.txt 及一切纯文本兜底；QQ/MT 对未知文本常给 text/plain）

SEND filter 已是 `*/*` 不动。注：text/plain 会让 DsPlayer 出现在所有纯文本
的「打开方式」里，符合「其他格式归集 txt」的产品意图。

## 八、跨层改动清单

### Kotlin（ImportGateActivity + 布局）

| 项 | 内容 |
|---|---|
| 识别函数 | `autoRoute(name, bytes)`：§四规则表，返回 (langKey, dir, 识别名)；嗅探用 `String(bytes, UTF-8)` 包含匹配 |
| 布局 | 卡片内容区改 ScrollView；新增 CheckBox（自动识别）+ 识别结果行 + RadioGroup（3 列网格 9 项）+ 存储位置行 |
| Pref | `SharedPreferences("import_gate")` 记忆勾选状态 |
| 安装动作 | 落盘目录不再固定 PY_DIR，取当前路由结果；目录不存在自动创建 |
| sub 分支 | lang 枚举/目录映射/后缀表按 §六 更新；py→hipy 别名 |
| 通知 | `externalInstalled` payload 增加 `lang` 字段 |

### Dart

| 文件 | 内容 |
|---|---|
| `py_source_store.dart` | `localDirPath` → `spider/hipy`；`seedLocalTest` 跟随；注释同步 |
| `drpy3_source_store.dart` | `localDirPath` → `spider/dr3` |
| `py_incoming_service.dart` | `externalInstalled` 按 lang 分发刷新：hipy→syncPyLocalSources、js→syncQjsLocalSources、dr3→syncDrpy3LocalSources、其余不通知（无本端消费端） |
| `sub_link_import.dart` | lang 枚举/目录映射/后缀表按 §六 更新（fallback 链路与 gate 保持同一套表） |
| `py_sources_page.dart` / `plugins_page.dart` | 目录文案 spider/py → spider/hipy、spider/drpy3 → spider/dr3 |

### 内部标识不动（明确不改）

- 源类型标识 `py-local` / `drpy3-local` / `qjs-local`、站点名 (PY) 后缀、
  fjs/QJS 引擎装载逻辑——仅目录路径变化，消费语义不变。

## 九、验收清单（2026-09-14 雷电模拟器 Android 9 全部通过）

- [x] .py → spider/hipy/（页面文案同步显示新路径）；旧 spider/py 不再扫描
- [x] drpy3 特征 .js → spider/dr3/（export default+defineSource/meta: 实测命中）；扫描目录已更名，spider/drpy3 旧目录不再扫描（存量按拍板不管）
- [x] var rule .js → spider/dr2/；无特征 .txt → spider/txt/（红色「未能识别」提示）
- [x] .json → dsplayer/json/；.php 走扩展名路由（同规则）
- [x] 勾选默认勾上且 Pref 跨次记忆（去勾后再次导入保持去勾、单选默认跟随识别结果）
- [x] 去勾出现 9 目录单选（3×3），存储位置行跟随选中项实时刷新；手选 catvod 落盘一致
- [x] sub：lang=dr3 → spider/dr3/；lang=py 别名 → spider/hipy/；弹窗无勾选区
- [x] externalInstalled 分发：lang=hipy/dr3/js 分别触发 syncPy/syncQjs/syncDrpy3（logcat 实测 `[PyIncoming]外部导入完成 lang=dr3`）
- [x] `flutter analyze` 0 error；`flutter test` 494 通过（3 个失败为本地 drpyS 未运行的已知基线）
- [x] **launchMode 定稿 standard**（两轮实测否决替代方案）：singleTask 复用垂死实例在连续导入时收 onNewIntent 不显示窗口（竞态静默失败）；moveTaskToBack 退后台 task 被 ROM 拉不前台（导入永久失效）。standard 每 intent 新建实例，连续导入实测无竞态

## 十、风险与对策

| 风险 | 对策 |
|---|---|
| 内容嗅探误判（如 drpy2 源里引用了 "meta:" 字样） | 规则按序短路：drpy3 特征要求 `export default` 同时出现，drpy2 源不含；误判可去勾手选纠正 |
| text/plain 使 DsPlayer 出现在一切文本的打开方式 | 符合「归集 txt」意图；确认弹窗给予用户取消/手选控制 |
| 目录改名后旧路径存量失效 | 用户拍板「不管存量、自己迁移」；文档 §二 记录 |
| spider/txt 无消费端无限堆积 | 产品意图即杂物箱；后续可加管理页清理（Phase 2） |
