# 2026-09-17 需求批次设计（tmp/todo/todo1.md 11 项）

> 状态：已实施（11 项代码全量落地，analyze 0 issue + 单测全绿（基线既有失败 3 项与本批无关）+ py 插件/bundle 已出包；真机验收通过 2026-09-17） ｜ 最后更新：2026-09-17 ｜ 关联代码：lib/pages/detail · lib/pages/home · lib/pages/search · lib/pages/plugins · lib/services/binary_plugin · plugin_python · tools/build_bundle.ps1

需求来源 `tmp/todo/todo1.md`（11 项），2026-09-17 与用户逐项确认后定稿。批次主体是插件中心/服务/二进制插件（8/11 项），附端内四处小改动（IDM+/首页/搜索/WebView）。

**实施记录（2026-09-17）**：§一~§十一全部按方案落地，无方案偏差。产物：php 运行时包 `DsPlayer-PHP-runtime-plugin-1.1.0-arm64.zip`（tools/pack_runtime_zip.py 产出）、py 插件 `DsPlayer-Python-plugin-1.0.5-arm64.apk`（1.0.5/versionCode 10）、整合包 `DsPlayer-Plugin-Bundle-1.0.5-arm64.apk`（五插件版本双处校验通过）。fs_guard 模式门控自检：`python plugin_python/selfcheck_fs_guard.py`（audit/hard/off 三模式全过）。

## 〇、批次总览与实施顺序

| # | 需求 | 类型 | 依赖 |
|---|---|---|---|
| 1 | IDM+ 下载对接 | 新功能 | 无 |
| 2 | 首页分类错位修复 | bug（根因已实锤） | 无 |
| 3 | 搜索结果布局切换+对齐 | 改造 | 无 |
| 4 | py 插件回归修复 + 版本回收 1.0.5 | bug + 版本策略 | 无 |
| 5 | 内置 drpys 预置 + env 焦点填充 | 改造 | #6 #7（新路径） |
| 6 | 运行时插件路径统一 bin/ 布局 | 改造 | 无 |
| 7 | php7 单文件重做 + T4-PHP 预置 | 新功能 | #6（布局定稿） |
| 8 | 整合包重打 | 发版动作 | #4 完成 |
| 9 | 服务表单端口前置 + Web 按钮兜底 | 改造 | 无 |
| 10 | WebView 复制按钮 | 小功能 | 无 |
| 11 | PHP_PATH 环境变量统一 | 修复（根因已实锤） | #6 #7（路径定稿） |

**推荐实施顺序**：独立小项先行（#2 → #3 → #10 → #9 → #1）→ php 包重做链（#6 → #7 → #11 → #5）→ py 修复（#4）→ 整合包（#8）。#4 与 php 链无依赖可穿插。

**版本动作**：本体随批次发版升版（pubspec.yaml 唯一来源）；py 插件 **1.0.5**（versionCode 10，见 §四）；php 运行时包重做为 **1.1.0**（同 name 覆盖安装，不共存）；nodejs 包不动（已合规）；整合包版本随发版递增。

---

## 一、IDM+ 下载对接（需求 #1）

### 现状

- 播放直链与 headers 现成：`detail_controller.dart:165` 的 `currentPlayResult`（`T4PlayResult.url/qualities/headers`），实际播放 URL 口径与「播放地址」弹窗一致（`player_settings_sheet.dart:420-425` 同款取法：多画质取 `qualities[qualityIndex].url`，否则 `url`；headers 走 `resolvePlayHeaders()`，`lib/plugin/player_kernel/play_headers.dart`）。
- 海报下按钮排已有扩展位：`detail_page.dart:471`（注释「后续新按钮直接续排」），链接按钮（`Icons.link`，:476，`detail.link` → 播放链接弹窗）就在这排；`detail.download` id 已被**小说下载**占用（:70）。
- 外部调起：MainActivity 已有 `isPackageInstalled`（`MainActivity.kt:274-285`）与 ACTION_VIEW 先例，但没有「定向分享给第三方下载器」的方法。
- `share_plus` 13.3.0 已接入（系统分享面板兜底可用）。

### 方案（用户已拍板）

- **入口**：海报下按钮排续排一个下载按钮（24×24 同家族），新 UiActions id `detail.downloadVideo`。
- **交互链**：点击 → ①未起播/`currentPlayResult` 为空 → toast「请先播放获取视频直链」；②有直链 → `confirmAction` 二次确认弹窗（详情页已有同款用法）→ 调起 IDM+。
- **调起方式**：`kernel_plugin` MethodChannel 新增 `downloadViaIdm(url, headers)`：
  - 按 IDP/IDM+ 候选包名探测（`idm.internet.download.manager.plus`、`idm.internet.download.manager`，实施时以真机 `pm list packages | grep -i idm` 实证订正）；
  - 命中 → `ACTION_SEND text/plain` + `setPackage` + `FLAG_ACTIVITY_NEW_TASK` 定向分享链接（免系统分享面板直达）；
  - 未装 → 回落 `share_plus` 系统分享面板（用户选 IDM+/其他下载器），不拦截。
- **headers 预留**：`downloadViaIdm(url, headers)` 签名带 headers 参数（`resolvePlayHeaders()` 结果传入），native 侧一期**不消费**、留注释——IDM+ 分享接收链路不支持 headers 注入，防盗链源可能 403，属已知限制（见 §十二）。
- **整剧排队预留**：一期只做当前集；`downloadViaIdm` 按单条 URL 设计，后续整剧 = 遍历 episodes 逐条调用，无需改通道。

### 改动点

| 文件 | 改动 |
|---|---|
| `android/.../MainActivity.kt` | 新增 `downloadViaIdm(url, headers)`（包名探测 + 定向 ACTION_SEND） |
| `lib/services/kernel_plugin.dart` | 通道方法透传 |
| `lib/pages/detail/detail_page.dart` | 按钮排续排 + 二次确认 + UiActions 注册 `detail.downloadVideo` |
| `lib/pages/detail/detail_controller.dart` | 暴露「当前集直链+headers」取值方法（对齐播放地址弹窗口径） |

---

## 二、首页分类错位修复（需求 #2，根因已实锤）

### 根因

重构 `0047795` 上提 CategoryFilter 基座时，首页误用了**点播语义**的 chips 偏移原语（`lib/pages/common/category_filter.dart:37-40`）：

- 点播模型：`tabIndex` 恒含推荐头位（slot 0 = 推荐），`slotFromChip` 隐藏推荐时 +1 跳过 slot 0——对点播正确；
- 首页模型：`selectedCat=null`=推荐，`classes` 纯下标即 slot，**不含推荐头位**。

`home_controller.dart:87-94` 直接把 classes 下标当 slot 传入基座原语，两个方向各差 1：推荐可见时点 chip i 实际加载 `classes[i]`（右邻一位）、高亮停在显示左邻名字的 chip 上；`recommendHidden=true`（推荐空触发兜底）后偏移反向、选第一个分类得 -1 全程无高亮。右上角 trailing 小字（`home_page.dart:213-224`）与全部分类弹层（:331-348）共用同一映射，故「界面显示与右上角不一致」。

### 方案

- **恢复首页自己的映射语义**（即 `8b4fafb` 的原实现方向）：
  - `classes[i]` 的 chip 下标 = `recommendHidden ? i : i + 1`；
  - chip 下标 → classes 下标 = `recommendHidden ? chipIndex : chipIndex - 1`（chipIndex=0 且推荐可见 → 推荐）。
  - 基座原语（`category_filter.dart`）保持点播专用不动——最小 diff，不给基座加参数化抽象。
- **顺带修 reload 竞态**（用户拍板顺带）：`lib/pages/common/paged.dart:69-91` 的 `reload()` 无请求代数守卫，快速连点分类时慢的旧响应覆盖新响应。加 `_seq` 递增计数，响应回来比对代数、过期即丢弃。
- 分类弹层/筛选面板的选中高亮随映射修复自动归位（同一数据源），无额外改动。

### 改动点

`lib/pages/home/home_controller.dart`（映射恢复）、`lib/pages/common/paged.dart`（代数守卫）。补映射单测（推荐可见/隐藏 × 首尾 chip 四象限）。

---

## 三、搜索结果布局切换 + 卡片对齐（需求 #3）

### 现状

- 结果区仅 grid/list 二态，AppBar 图标按钮**直接翻转**（`search_page.dart:165-177`），`gridView` Rx 未持久化（`search_controller.dart:80-81`）。
- **热搜区已经是目标形态**：`showVodLayoutPicker` 按钮+弹窗（`search_page.dart:360-373`）+ `VodLayoutView` 七档布局 + Pref 持久化（`hotLayout`）。结果区迁移即复用同款组件，零新组件。
- 宽度实测：热搜区卡片左缘 = pageInset(0) + ListView padding 12 + 区段 padding 4 ≈ **16**，与 AppBar titleSpacing 16 天然对齐；结果区列表卡片左缘 = 侧栏 150 + 分隔线 1 + 自身 padding 10 = **161**。差的大头是源侧栏。

### 方案（用户已拍板）

- **布局切换**：结果区图标翻转改为按钮 + `showVodLayoutPicker` 底部弹窗（与热搜/点播/首页完全同方式），档位直接上**七档布局族**（用户点名至少普通列表/紧凑列表/2 列 VodCard，七档全给），卡片 subtitle=源名（`vodGridCardOf/vodListCardOf` 已支持）。渲染由 `_resultGrid/_resultList` 二态收敛为 `VodLayoutView`（`vod_grid.dart:228-295`，非 sliver 内嵌版，与热搜同款）。布局值独立持久化 `Pref.searchResultLayout`（与点播页/热搜互不干扰），图标显示当前布局 icon（同热搜钮样式）。
- **宽度对齐**：对齐基准 = 热搜区卡片（用户口径「搜索之前热搜 vodcard 布局对齐」）。结果区内边距从 `all(10)` 调整为与热搜区一致的 12 体系；**搜索后源侧栏存在的整体结构保持现状**（不强求与工具栏 16 对齐，用户已确认）。

### 改动点

`lib/pages/search/search_page.dart`（切换入口/渲染收敛/内边距）、`lib/pages/search/search_controller.dart`（`resultLayout` Rx + Pref 读写）、`lib/utils/storage_pref.dart`（新 key）。

---

## 四、py 插件回归修复 + 版本回收 1.0.5（需求 #4）

### 回归链（已实锤，全部出在 fs_guard 安全防护）

| 版本 | 提交 | 回归点 |
|---|---|---|
| 1.0.5 | 4f162af | fs_guard 落地：release=audit；但 **import 封堵（java/subprocess/multiprocessing 一律 ImportError）与 fs 模式无关**，源加载即挂 |
| 1.0.6 | 9842093 | **release 恒 hard**（写白名单外路径即 PermissionError）；白名单补 sources 区 |
| 1.0.7 | 29fcdab | grant 模式 + 写入开关「开」从 off（全放行）收紧为 grant（窄白名单且越界照抛）+ Manifest 加存储权限声明 |

网络层/base spider/manager 零变更，可排除。用户感知「1.0.7 坏」实为 1.0.6 埋雷、1.0.7 升级潮集中暴露。已装群体主体在 1.0.4。

### 方案（用户拍板：版本回收 1.0.5，安全修复自行裁量）

**版本策略**：`versionName="1.0.5"`、`versionCode=10`（**必须 >1.0.7 的 9**，否则已装 1.0.7 的设备无法覆盖升级）、`plugin.json pluginVersion="1.0.5"`。已发布的 1.0.6/1.0.7 版本号作废回收。

**行为回归目标 ≈ 1.0.4**（安全机制代码保留、默认全放行+审计日志）：

1. `PySpiderService.kt` install 默认模式：release 恒 hard → **恒 audit**（hard/audit/off 机制保留，debug 也回落 audit）。
2. **audit 语义统一为「全放行 + 日志」**：`fs_guard.py` 的 import 封堵（java/subprocess/multiprocessing）与 ctypes 防护同样纳入 `set_mode` 门控——仅 hard 拦截，audit/off 放行（否则「audit 只记日志」语义不成立，java 桥是 Chaquopy 合法能力）。
3. 写入权限开关语义：**开 = off（全放行）**（恢复 1.0.6 引入开关时的语义，撤销 1.0.7 的 grant 收紧）；绑定自动重推逻辑保持。
4. **撤销 1.0.7 的权限面扩张**：Manifest 删 `WRITE_EXTERNAL_STORAGE`/`MANAGE_EXTERNAL_STORAGE`/`requestLegacyExternalStorage` 声明（回零存储权限铁律）；删除 `GrantActivity` 与 fs_guard 的 grant 模式代码（删除优先于保留死代码）；AIDL 撤 `probeStorageWrite` 及宿主侧对应通道。
5. 白名单四项（cacheDir/codeCacheDir/chaquopy/sources）与 `_PROTECTED_PY` 保护保留——仅 hard 模式下生效，供今后严格模式使用，不影响默认行为。

**验证**（无真实坏源，用官方源抽样）：① `smoke.py` 自检全绿；② 真机装 hipy_py 类 py 源 3-5 个抽样（分类/详情/播放全链）；③ logcat `[PY-FS-GUARD]` 确认 audit 日志在记、无拦截抛错；④ 写入开关开→off 全放行、关→audit 放行+日志，两态切换回归；⑤ 1.0.4 时代可用的源回归对比。

**文档同步**：`docs/plugin/PY-FS-GUARD-DESIGN.md` 状态与方案修订（grant 模式删除、默认 audit 定稿）；实施记录回填本档 §四。

### 改动点

`plugin_python/app/build.gradle.kts`（1.0.5/10）、`assets/plugin.json`、`PySpiderService.kt`（默认 audit）、`python/engine/fs_guard.py`（门控统一+grant 删除）、`AndroidManifest.xml`（撤权限）、AIDL/宿主桥（撤 probe、开关推 off）、`docs/plugin/PY-FS-GUARD-DESIGN.md`。

---

## 五、内置服务预置重做：drpys + T4-PHP（需求 #5、#7）

### 现状

- 预置机制已是**按钮触发**（`services_tab.dart:554-608` `_addPresets`，空态按钮 + `services.presets` id，按名跳过已存在）——符合用户要求，机制保持，只换预置内容。
- 现有两条预置的问题：`drpy-node` 的 workDir 指向 `__sdcard__peekpro/drpy-node`（旧路径），executable 走包根裸布局 `__plugin:nodejs__/node24-arm64`；`php-sites2` 端口 9980 且用 `PATH` 键注入（key 级 merge 会顶掉系统 PATH，设计文档已注明此坑）。
- 表单「环境变量快速填充」落点错误实锤：env 的 KEY/VALUE 输入框**未注册 focusNode**，不在 `insertAtTarget` 焦点链（`service_sheets.dart:60-86`，缺省链 `to ?? lastFocused ?? execCtl`），点占位符 chip 永远落到可执行文件/启动参数框。

### 方案（用户已拍板）

**预置清单替换为两条**（旧 drpy-node / php-sites2 移除）：

**① drpys**（Node.js 跑 drpy-node 源仓库）

| 字段 | 值 |
|---|---|
| name | `drpys` |
| executable | `__plugin:nodejs__/bin/node24-arm64`（bin/ 统一布局） |
| params | 沿用现预置的 node 内存调优参数 + `index.js`（实施时照抄核对） |
| workDir | `__sdcard__dsplayer/server/node/drpy-node`（用户指定；源码在 sdcard、二进制在插件目录，已确认） |
| healthType/port | tcp / 5757 |
| env | `PHP_PATH=__plugin:php__/bin/php`、`LD_LIBRARY_PATH=__plugin:php__/libs`（见 §八；drpy-node 的 `utils/phpEnv.js` 读 `process.env.PHP_PATH \|\| 'php'`） |
| 自启/常驻 | 照旧 autoStart + keepAlive |

**② T4-PHP**（php7 单文件起的 sites2 web 服务示例）

| 字段 | 值 |
|---|---|
| name | `T4-PHP` |
| executable | `__plugin:php__/bin/php`（php7 静态单文件，无 LD 依赖） |
| params | `-S 0.0.0.0:19978 -t __plugin:php__/sites2` |
| healthType/port/path | http / 19978 / `/` |
| desc | 说明 web 服务示例用法（见下） |

T4-PHP 的消费形态（sites2 材料自带，无需新写代码）：打开 Web → `http://127.0.0.1:19978/`（index.php 状态页，证明 php7 可跑 web 服务）→ `http://127.0.0.1:19978/config.php` 动态扫描 sites2 目录输出 **type=4 的 T4 源列表**（每个 php 源文件本身即 T4 端点，api=自身 URL），把列表里的源 api 挂进 DsPlayer 源配置即可使用。sites2 源材料取自 php8 包 `php/sites2/`（道长 DZ 风格 php 源 + `_bridge.php` + `lib/spider.php`），随 php 运行时包重做一并内置（见 §六）。

**env 焦点填充修复**：`service_sheets.dart` 的 env KEY/VALUE TextField 各注册 focusNode，纳入 `lastFocused` 体系——占位符 chips 与 SAF 路径按钮点击时填充到**焦点所在输入框**（含 env 框），缺省链不变。

### 改动点

`lib/pages/plugins/widgets/services_tab.dart`（预置清单重写）、`lib/pages/plugins/widgets/service_sheets.dart`（env focusNode）。同步 `docs/plugin/SERVICES-DESIGN.md` 预置章节。

---

## 六、运行时插件路径统一 bin/ 布局（需求 #6）

### 现状（不统一的实锤）

- nodejs 包：zip 内 `bin/node24-arm64`，`binaries.android="node24-arm64"` → 安装落 `plugins/nodejs/bin/node24-arm64`。**已合规**。
- php 包：zip 内 `php/php`（+libs+sites2 平铺在 `php/` 子目录），`binaries.android="php/php"` → 安装后 bin 通道落 `plugins/php/bin/php/php`、runtime 整包解压另落包根 `plugins/php/php/php`——双份且 demo 引用的是包根布局（`ServiceDemo.buildConfig`，`service_model.dart:405-424`）。

### 方案（用户拍板：彻底统一 `plugins/nodejs/bin/node24-arm64`、`plugins/php/bin/php`）

1. **php 运行时包重做（1.1.0）**，制造材料已就位：
   - 二进制：`tmp/binary/php7/php`（Android arm64 **静态单文件**，9.2MB，NDK r16b，minSdk 21——无 libs 依赖，`LD_LIBRARY_PATH` 不再必需）；
   - 数据：从 `pack/dist/DsPlayer-PHP-runtime-plugin-1.0.0-arm64.zip` 提取 `php/sites2/`；
   - 新 zip 结构：`plugin.json + bin/php + sites2/`，`binaries.android="php"` → 安装落 `plugins/php/bin/php` + `plugins/php/sites2/`；
   - `plugin.json`：name=php（与旧包同名，覆盖安装不共存）、version=1.1.0、desc 更新（PHP 7 单文件 + sites2 源数据）。
2. **php-demo 配置改新路径**：`service_model.dart` php-demo executable `__plugin:php__/php/php` → `__plugin:php__/bin/php`；node-demo 已是 bin 布局不动。
3. **打包脚本**：`tools/pack_binary_zip.py` 是 mediaProxy 专用（单二进制），php 运行时包结构不同（bin/ + 数据目录），新做一个轻量打包脚本或参数化扩展（倾向：新脚本 `tools/pack_runtime_zip.py`，不动已固化的旧脚本）。
4. **覆盖安装清理**：实施时验证 `installFromEntries` 对同名插件覆盖安装是否清空旧目录——若残留旧 `php/php/` 目录需补清理，避免双布局并存回潮。
5. **存量手配服务兼容**：引用旧路径 `__plugin:php__/php/php` 的用户服务配置会报「可执行文件不存在」——不在启动层加 bin 兜底魔法（框架不兼容旧形态，按「改源适配」原则），报错文案提示新布局；demo/预置全部走新路径。

### 改动点

新 zip 产物（tmp/binary 材料 → pack/dist）、`lib/services/binary_plugin/service_model.dart`（php-demo 路径）、打包脚本、（视验证结果）`binary_plugin_manager.dart` 覆盖清理。

---

## 七、php7 单文件能力与风险（需求 #7 附属）

- php7 单文件由用户提供（已验证为 aarch64 ELF 静态链接），本批次不涉及交叉编译。
- **风险**：sites2 的 DZ 风格源开发环境是 PHP 8.x（readme 推荐 8.3），php7 语法/扩展差异可能导致个别源不可用（如箭头函数、8.x 新 API）。处置：T4-PHP 起来后逐源探活（config.php 列表 + 每源 api 首页接口），失败源在 desc/文档记录为已知限制，不修源。
- php7 的 `-S` 内置服务器 + `php.ini`：旧包带 `php/php.ini`，php7 单文件无 ini 时用默认配置，实施时验证 sites2 所需扩展（curl/mbstring/xml 等）是否编入（`php -m` 核对），缺失记入已知限制。

---

## 八、PHP_PATH 环境变量统一（需求 #11，根因已实锤）

### 根因

- drpy-node 找 php 读 **`PHP_PATH`**（`<drpy-node>\utils\phpEnv.js:12`：`process.env.PHP_PATH || 'php'`，无路径分隔符时按名字靠 PATH，而 Android app 进程 PATH 只有系统目录，永远找不到 php）。
- DsPlayer 侧注入的却是 **`PHP_BIN`**（demo 配置 `service_model.dart:411-417`）——变量名对不上，探针页（读 PHP_BIN）自然拿得到、drpy-node 的 `checkPhpAvailable` 拿不到。
- 服务进程 `includeParentEnvironment: true` 继承的是 app 进程环境，无法获取任何用户级 PATH——「全局 php 环境变量」在 Android 上根本不存在，必须显式注入。

### 方案（用户拍板）

**变量名统一为 `PHP_PATH` + `LD_LIBRARY_PATH`**，drpy-node 仓库侧零改动（它本来就认 PHP_PATH）：

| 场景 | env 注入 |
|---|---|
| drpys 预置 | `PHP_PATH=__plugin:php__/bin/php` + `LD_LIBRARY_PATH=__plugin:php__/libs`（php7 布局下 libs 不存在，注入无害、保留约定） |
| node-demo 配置 | `PHP_BIN` → 改 `PHP_PATH`，LD 同上 |
| php-demo / T4-PHP | 不需要（php 进程自身即目标） |
| 探针资产 `assets/services_demo/node_probe.js` | 读 `PHP_BIN` → 改优先读 `PHP_PATH` |

php7 单文件落地后路径不变（`__plugin:php__/bin/php` 即终态，php8→php7 覆盖安装不共存，用户已确认）。

### 改动点

`service_model.dart`（demo env）、`services_tab.dart`（drpys 预置 env）、`assets/services_demo/node_probe.js`。

---

## 九、服务表单端口前置 + 列表 Web 按钮兜底（需求 #9）

### 现状

- 端口字段（`healthPortCtl`）在基本段但排启动参数之后（`service_sheets.dart:268-282`），不显眼，易漏填。
- 列表卡「打开 Web」按钮显示条件 `resolvePort()!=null`（`services_tab.dart:350-355`）——没填端口（探活端口空且启动参数解析不出）时按钮**整个不出现**，即用户所见「列表没有 web 按钮」。

### 方案（用户拍板 A+A）

- **表单**：端口字段提到**名称下方第一行**（基本段首位区），保存时若为空弹确认：「未填端口，无法使用探活与打开 Web，确认保存？」（探活方式=仅进程存活时同样提示，软阻断不硬拦——保留高级用户只看进程态的自由）。
- **列表**：「打开 Web」按钮改为**恒显示**：无端口时置灰样式但可点击，点击 toast「未配置端口，请编辑服务补充端口」。

### 改动点

`service_sheets.dart`（字段位置+保存确认）、`services_tab.dart`（按钮恒显示+toast）。

---

## 十、WebView 导航栏复制按钮（需求 #10）

### 现状

`AppWebviewPage`（`lib/pages/common/webview_page.dart`）AppBar actions 仅后退+刷新（:217-228）；当前实时 URL **未存 state**（`onLoadStop` 只取 title）。

### 方案

- `onLoadStop` / `onUpdateVisitedHistory` 里 `controller.getUrl()` 存 `_currentUrl` state；
- AppBar actions 加复制按钮（`Icons.link` 家族），点击 `Clipboard.setData` + `SmartDialog.showToast('已复制链接')`（全仓统一模式）；`_currentUrl` 为空时置灰；
- UiActions 注册 `webview.copy`。

### 改动点

`lib/pages/common/webview_page.dart` 单文件。

---

## 十一、整合包重打（需求 #8）

- 前置：§四 py 插件修复验证通过。
- `tools/build_bundle.ps1` 重跑：py 插件（1.0.5）随四插件 `assembleRelease` → 拷入 assets → bundle → `pack/dist/DsPlayer-Plugin-Bundle-<新版本>-arm64.apk`。
- 顺带加固：`Find-ReleaseApk` 取第一个命中文件且**无版本校验**——补 plugin.json `pluginVersion` 与构建 versionName 一致性校验（不一致即失败），防再次打进错误版本。
- 现状备忘：bundle 内置 python.apk 实为 **1.0.4**（md5 与 pack/dist 1.0.4 一致）；本地 plugin_python 构建产物已是 1.0.7 源码——重跑前先确认工作区是修复后代码。

---

## 十二、验收清单

| 项 | 验收 |
|---|---|
| #1 IDM+ | 真机：未起播点击→toast；起播→确认弹窗→IDM+ 拉起并开始下载；未装 IDM+ →系统分享面板。防盗链源 403 记录为已知限制 |
| #2 首页 | 推荐 chip 与加载内容/右上角 trailing/弹层高亮四方一致；推荐空兜底后 chips 高亮正确；快速连点分类无旧响应覆盖 |
| #3 搜索 | 布局按钮→弹窗七档可选+持久化；各档渲染正常（含源名副标题）；热搜区与结果区卡片左缘观感一致 |
| #4 py | 抽样 py 源全链可用；`[PY-FS-GUARD]` audit 日志；开关两态回归；1.0.7 设备可覆盖升级到 1.0.5(versionCode 10) |
| #5/#7 服务 | drpys 一键生成→启动→5757 探活绿；`checkPhpAvailable` 日志显示 php 检测通过；T4-PHP 一键生成→19978 状态页→config.php 出源列表→至少一个源挂 T4 可用 |
| #6 路径 | 新 php 包安装后 `bin/php` 存在；php-demo 一键创建可跑；覆盖安装无旧目录残留 |
| #9 | 端口字段在名称下方；空端口保存弹确认；无端口服务「打开 Web」点击 toast |
| #10 | WebView 复制钮复制当前 URL，跳转后复制到新地址 |
| #8 | 新 bundle 内 python.apk md5 = 1.0.5 包；四插件+bundle 版本一致校验通过 |

验收环境：真机 K60 Ultra（arm64）为主，模拟器辅助；`flutter analyze` 0 error + `flutter test` 全绿为批次门禁。

## 十三、风险与已知限制

1. **IDM+ 防盗链**：分享链路不带 headers，需 Referer/UA 的源 IDM+ 侧 403——一期已知限制，headers 参数已预留接线位。
2. **IDM+ 包名**：候选包名需真机实证后钉死；IDM+ 未装时的分享面板回落保证功能不空转。
3. **php7 × sites2 兼容**：源开发基准 PHP 8.x，php7 下个别源可能不可用（§七），不修源记限制。
4. **版本回收**：1.0.6/1.0.7 从「可用版本」序列中作废，versionCode 10 > 9 保证覆盖链不断；若外部渠道已流传 1.0.7，用户侧覆盖升级即可。
5. **首页修复回归面**：`category_filter.dart` 基座被点播/首页共用，只动 home 侧映射，点播侧零改动——回归时点播 tab 分类切换需冒烟一遍。
