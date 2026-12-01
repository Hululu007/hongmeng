# 服务（Services）：插件中心内的用户自定义进程服务

> 状态：部分实施（拖动排序与导入导出的真机交互验收待做；Windows 桌面端未验收） ｜ 最后更新：2026-10-07 ｜ 关联代码：lib/services/binary_plugin/service_model.dart、lib/services/binary_plugin/service_manager.dart、lib/pages/plugins/widgets/services_tab.dart、lib/pages/plugins/widgets/service_sheets.dart、android/…/ServiceHostService.kt

## 一、需求与定位

插件中心顶部新增 Tab 页（**插件 ｜ 服务**），默认停在插件页，可右滑切到服务页。「服务」= 用户可自定义添加的**后台进程服务**，配置能力与 mediaProxy 二进制插件的「编辑配置」同款（启动参数 / 环境变量 / 工作目录 / PID），定位：

- 一个服务 = 一条进程启动配置：**可执行文件 + 启动参数 + 工作目录 + 环境变量 + PID 文件 + 日志**。
- 典型用法：安装 nodejs / php 二进制插件后，在服务页添加 `node index.js` 之类的服务，跑 drpy-node 源仓库、php sites2 本地源等。
- 支持服务级 **生命周期策略**（每服务可配）、**自启动**、**探活**，以及**导入/导出 JSON**（整库 + 单条双粒度）。

### 1.1 与二进制插件的关系（边界声明）

| 维度 | 二进制插件（现状） | 服务（本次新增） |
|---|---|---|
| 来源 | 插件包（zip/apk）导入，plugin.json 声明 | 用户手动添加 / JSON 导入 |
| 定义者 | 包作者（包内默认参数，用户可覆盖） | 用户本人（全部字段用户填写） |
| 数量 | 一个插件一个进程实例 | **多实例**：一个二进制可拉起 N 个服务 |
| 配置存储 | `<files>/plugin/<name>/config.json` | 服务仓库 `xx_services.json`（Hive） |
| 生命周期 | 跟 app 共存（现状） | 每服务可配：跟 app / 常驻前台 |

服务复用二进制插件的**进程管理底座**（`binary_plugin_manager.dart` 的 Process.start / 环境变量注入 / PID 文件 / 探活 / 日志环形缓冲），仅把「配置来源」从包内 plugin.json 换成用户配置仓库。**不做**：服务间依赖编排、定时任务、远程管理。

### 1.2 单服务插件 vs 运行时插件（插件卡动作边界，2026-09-16 用户定稿）

二进制插件按「承载服务数」分两类，**插件卡动作随类别收敛**：

| 类别 | 形态 | 插件卡动作 |
|---|---|---|
| **单服务插件**（mediaProxy） | 一插件即一服务，配置在插件 config.json | 保留现状：编辑配置 / 查看日志 / 启动服务 / 停止服务 / 卸载 |
| **运行时插件**（nodejs / php） | 本身不启动服务；一个运行时承载 N 个服务实例 | **收归服务页**：插件卡仅保留「服务承载概况（N 个服务 · M 运行中）+ 查看服务（跳服务 Tab）+ 卸载」；不再有编辑配置/日志/启停 |

- runtime 插件的 plugin.json 以 `runtime == "binary-runtime"`（或等价声明）与单服务 binary 区分；卸载运行时插件前若仍有引用它的服务，需二次确认并列出受影响服务。
- 服务卡的「引用插件」字段（如 `引用插件 nodejs`）回链到插件卡；删除运行时插件不删服务配置，仅置为「插件缺失」不可启动态。

## 二、插件中心 Tab 化

### 2.1 结构改动

`plugins_page.dart` 改为 `DefaultTabController` + `TabBar`（两 tab：`插件` `服务`）+ `TabBarView`，默认 index 0（插件页）；服务页支持手势右滑进入。原插件列表整体下移进第一个 tab，AppBar 保持现有视觉（商务蓝 #1677ff 主题，亮色 SaaS）。

### 2.2 服务页布局（自上而下）

1. **头部摘要条**：`运行中 N · 共 M`（Obx，启停即时联动）+ 「导入」「导出」两个文字按钮。
2. **服务列表**（ReorderableListView 可长按拖动排序）：每张卡片 = 状态点（绿=运行中 / 灰=已停止 / 橙=探活超时 / 红=异常退出）+ 服务名 + 可执行摘要 + 端口徽标（探活配置了端口才显示）+ 启动/停止主按钮 + 右侧「⋮」菜单（编辑 / 复制 / 日志 / 删除）。
3. **FAB「+」**：添加服务（底部弹层表单）。

空态插画 + 「添加第一个服务」引导按钮。

## 三、服务数据模型

### 3.1 ServiceConfig（Hive 持久化，服务仓库）

```dart
class ServiceConfig {
  final String id;          // UUID，导入冲突/复制时重新生成
  final String name;        // 显示名，唯一约束（重名导入时处理，见 §六）
  final String executable;  // 可执行文件路径，支持占位符四件套
  final String params;      // 启动参数，空白切分直传 Process.start（防注入同现状）
  final String workDir;     // 工作目录，支持占位符
  final Map<String, String> env;   // 环境变量（VALUE 支持占位符）
  final String pidFile;     // PID 文件路径，支持占位符；空 = 不记录
  final bool autoStart;     // app 冷启动自动拉起
  final bool keepAlive;     // true=常驻前台服务承载，app 退后台仍存活
  final String? healthType; // http / tcp / null(仅进程存活检测)
  final String healthPath;  // http 探活路径
  final int? healthPort;    // 探活端口；空 = 从 params 里 portField 解析
  final String portField;   // 端口参数名（如 --port），用于解析实际端口
  final String desc;        // 备注
}
```

字段与 `BinaryConfig` 的映射关系：params/env/autoStart/desc 同语义直接复用；`executable/workDir/pidFile/keepAlive/health*` 为服务新增（binary 插件这几项由包内 plugin.json + 安装目录推导，服务改为显式配置）。

### 3.2 占位符四件套（前缀替换式）

启动前统一展开，对 `executable` / `params` / `workDir` / `pidFile` / `env.value` 全字段生效：

| 占位符 | 展开为 | 示例 |
|---|---|---|
| `__sdcard__` | 外部存储根（现状已实现） | `__sdcard__dsplayer/server/node/drpy-node` → `/storage/emulated/0/dsplayer/server/node/drpy-node` |
| `__filesDir__` | app files 根目录 | `/data/user/0/<pkg>/files` |
| `__plugin:<id>__` | 指定插件安装目录 | `__plugin:php__` → `/data/user/0/<pkg>/files/plugin/php` |
| `__pkg__` | 当前包名（debug/release 各自展开） | `__pkg__` → `com.dsplayer.ds_player(.debug)` |

实现：启动前对每个字段做字符串前缀替换，`__plugin:<id>__` 按已安装插件目录实时查表，插件未安装则启动报错提示「依赖插件 php 未安装」。占位符仅做**前缀替换**（`startsWith` 判定后拼接），不做通用模板渲染，避免注入面扩大。

### 3.3 启动编排（复用 + 增量）

```
展开占位符 → 写 PID 文件占位 → Process.start(executable, params, workDir, env)
  → PID 写入 pidFile → 状态机 starting → 探活（http/tcp/进程存活）
  → running / unhealthy / crashed
```

- 环境变量注入策略与 binary 插件一致：**merge 到系统 env 之上**（不清空 PATH，保证能找到动态库加载器等系统工具）。
- `keepAlive=true` 的服务改由 Android 前台服务（`ForegroundService` + 常驻通知「DsPlayer 服务运行中 · N 个」）承载进程句柄，app 退后台/Activity 销毁不杀；`keepAlive=false` 保持现状（跟 app 进程共存）。实现层新增 `service_host` 平台通道。
- 停止 = 读 PID 文件 → `Process.kill`（SIGTERM，宽限 3s 后 SIGKILL）；常驻服务停止时同步降级前台服务通知。
- 探活策略：`http` = GET healthPath 连通即健康；`tcp` = socket 连通；均未配置 = PID 进程存活即健康。探活超时不杀进程（同 binary 现状 unhealthy 语义）。

## 四、生命周期策略（每服务可配）

| 策略 | 行为 |
|---|---|
| `autoStart=true` | app 冷启动完成 → 服务页初始化时逐个拉起；启动失败不阻塞其他服务，失败项列表标红 |
| `keepAlive=true` | 进程句柄移交前台服务；app 划掉后台，服务进程存活，下次打开 app 服务页显示运行中（PID 复验存活） |
| 两者叠加 | 冷启动自动拉起 + 常驻；拉起成功即挂到前台服务 |

常驻通知点击跳转插件中心服务页；通知含「全部停止」action。

## 五、nodejs / php 运行时插件适配

两个二进制按现有 binary 插件机制打包（BUNDLE 流程同 `BINARY-PLUGIN-DESIGN.md`），**以运行时插件形态落地**（§1.2）：插件卡无配置/日志/启停动作，服务侧通过「添加服务」引用它们，一个运行时可并存多个服务实例：

### 5.1 nodejs 插件

- 包内 `plugin.json`：`runtime: "binary-runtime"`，`binaries: { android: "node24-arm64" }`，无探活声明（端口由服务侧配置）。
- 安装后二进制落位 `plugins/nodejs/bin/node24-arm64`（bin/ 统一布局，批次 #6）。
- **预置服务 drpys**（批次 #5 重做，按钮触发；旧 drpy-node 预置废除）：

| 字段 | 值 |
|---|---|
| 名称 | drpys |
| 可执行 | `__plugin:nodejs__/bin/node24-arm64` |
| 启动参数 | `--max-old-space-size=1536 --max-semi-space-size=48 --stack-size=1280 --experimental-vm-modules --experimental-wasm-modules --memory-reducer --gc-interval=2000 --incremental-marking --concurrent-marking --parallel-scavenge __sdcard__dsplayer/server/node/drpy-node/index.js` |
| 工作目录 | `__sdcard__dsplayer/server/node/drpy-node`（源码在 sdcard、二进制在插件目录） |
| 环境变量 | `HOME=__sdcard__dsplayer/server/node/drpy-node`、`PHP_PATH=__plugin:php__/bin/php`、`LD_LIBRARY_PATH=__plugin:php__/libs` |
| PID 文件 | `__filesDir__/services/drpys.pid` |
| 探活 | tcp · 端口 5757 |
| 自启/常驻 | 开 |

> node 参数为调优项全量收录，实施不做参数合法性校验（node 自己拒绝无效 flag）。
> `PHP_PATH` 是 drpy-node 侧 `utils/phpEnv.js` `checkPhpAvailable()` 的唯一识别变量
> （批次 #11：原 `PHP_BIN` 与之脱节致 php 桥不可用）；`LD_LIBRARY_PATH` 为 php8
> 动态库布局保留约定，php7 静态单文件下 libs 目录不存在时无害。

### 5.2 php 插件

- **v1.1.0 重做**（批次 #6/#7）：zip 结构 `plugin.json + bin/php + sites2/`——
  `bin/php` 为 **PHP 7 静态单文件**（aarch64，无 libs/ini 依赖），`binaries: { android: "php" }`；
  `sites2/`（index.php 状态页 / _bridge.php / config.php / lib/ + DZ 风格本地源）整包解压落
  `plugins/php/sites2/`。覆盖安装与旧 PHP 8 包（v1.0.0，`php/php` 裸布局+libs）同名替换、
  二者不共存；升级时旧布局目录由 installFromEntries 清理（保 config.json）。
- **预置服务 T4-PHP**（批次 #7 新增，按钮触发）：

| 字段 | 值 |
|---|---|
| 名称 | T4-PHP |
| 可执行 | `__plugin:php__/bin/php` |
| 启动参数 | `-S 0.0.0.0:19978 -t __plugin:php__/sites2` |
| 巡检模式 | http · `http://127.0.0.1:19978/`（sites2/index.php 状态页） |
| 端口 | 19978，`portField` 留空、healthPort 手填（php -S 端口内嵌单 token） |
| PID 文件 | `__filesDir__/services/t4-php.pid` |

> 消费形态：打开 Web 看状态页；`/config.php` 动态扫描 sites2 目录输出 **type=4 的 T4 源列表**
> （每个 php 源文件即 T4 端点，api=自身 URL），把列表里的源 api 挂进 DsPlayer 源配置即可。
> 已知限制：sites2 源开发基准 PHP 8.x，php7 下个别源可能不可用（不修源，记录为限制）。

## 六、导入 / 导出

### 6.1 文件格式

**整库文件** `dsplayer-services.json`：

```json
{
  "format": "dsplayer-services",
  "version": 1,
  "exportedAt": "2026-09-16T05:57:00",
  "services": [ { ...ServiceConfig... } ]
}
```

**单条文件**：同一格式但 `services` 数组只有 1 条（导入端不区分，按数组长度自然兼容），导出单条时文件名 `dsplayer-service-<name>.json`。

### 6.2 交互

- **导出**：头部「导出」→ 系统分享面板（SAF 写入用户选的目录）。整库导出默认；单条走卡片「⋮ → 导出」。
- **导入**：头部「导入」→ SAF 选文件 → 解析校验（format/version/字段完整性，坏文件报错不入库）→ **预览清单**（逐条复选，默认全选）→ 重名服务出现时逐条让用户选**跳过 / 覆盖**（默认跳过）→ 确认入库。

## 七、页面与交互（原型对照 `services-prototype.html`）

| 区块 | 交互 |
|---|---|
| Tab | 插件中心顶部 TabBar，默认「插件」，右滑/点击切「服务」 |
| 摘要条 | 「运行中 N · 共 M」+ 导入/导出；数字 Obx 联动 |
| 服务卡片 | 状态点四色、启停按钮（运行中→停止，停止→启动）、⋮ 菜单（编辑/复制/日志/导出/删除）、长按拖动排序 |
| 添加/编辑弹层 | 分「基本配置」与「高级选项（默认折叠）」两段（2026-09-16 小白友好改版）：基本段 = 名称*/运行时插件点选（自动生成可执行路径 + 参数示例联动）*/启动参数*/服务端口（选填，填了即 TCP 探活）/描述（选填）+ 自启·常驻两开关；高级段 = 可执行文件/工作目录/环境变量/PID 文件（留空自动生成）/探活方式 + 占位符 chips。必填标「必填」、其余标「选填」 |
| 删除 | 二次确认弹窗（含服务名），运行中先停再删 |
| 日志 | 复用 binary 插件运行日志 sheet（环形缓冲最近 500 行） |

## 八、任务拆解与验收清单

| # | 任务 | 验收 |
|---|---|---|
| 1 | ServiceConfig 模型 + Hive 仓库 + 占位符展开器（纯模型可单测） | 单测：四件套展开、重名检测、params 拆分 |
| 2 | ServiceManager（复用 binary_plugin_manager 底座抽公共进程管理） | 启停/PID 复验/探活状态机流转单测 |
| 3 | 插件中心 TabBar 化 + 服务页（列表/摘要/FAB/空态） | 真机：右滑切 tab、启停状态点联动、拖动排序持久化 |
| 4 | 添加/编辑表单弹层 + ⋮ 菜单 + 日志 sheet 复用 | 表单校验：可执行必填、重名校验 |
| 5 | 前台服务通道（keepAlive） | 真机：app 划掉后台后 curl 服务端口仍通；通知栏展示与「全部停止」 |
| 6 | 导入导出（整库+单条，预览+重名处理） | 往返导出→导入一致性；坏文件不入库 |
| 7 | nodejs / php 插件包制作 + 示例服务预置导入 | 安装插件 → 添加 §五 示例服务 → 启动成功探活绿点 |
| 8 | 文档/闸门收尾 | ROADMAP 勾选、changelog、doc_check enforce 通过 |

## 九、开放问题（实施前确认）

1. **端口冲突预检**：添加服务时是否对已配置探活端口做重复检测并警示？（建议：软提示不阻断）
2. **服务最大并发数**：建议上限 8（前台服务通知聚合 + 内存），超出 FAB 置灰提示。
3. **Windows 桌面端**：服务页是否同步支持（占位符 `__plugin:__` 已跨平台，前台服务仅 Android 生效，桌面端 keepAlive 自动降级为跟 app 共存）？

## 十、实施记录（2026-09-16）

**已落地**（任务 1-6 全量 + 任务 7 的机制面）：

| 任务 | 落点 |
|---|---|
| 1 模型/仓库/占位符 | `service_model.dart`（ServiceConfig + PlaceholderRoots + ServiceLaunchPlan + 导入信封/决策，纯逻辑离线单测 `test/services_model_test.dart` 22 例）；仓库 = Hive setting box `servicesRepo` 键（JSON 数组，顺序即展示序） |
| 2 ServiceManager | `service_manager.dart`：复用 binary 底座（`splitArgs`/`probeHealth`/`portBusy`/`ensureExecutable`），启停/探活/PID 复验/日志环形缓冲（内存 500 行 + `files/services/<id>.log` 256KB 滚动） |
| 3 TabBar + 服务页 | `plugins_page.dart` Tab 化（插件｜服务，默认插件）+ `services_tab.dart`（摘要条/长按拖动排序 `onReorderItem`/FAB/空态/示例预置）；语义 id `plugins.services`/`services.*`/`svc.<id>.*` |
| 4 表单/菜单/日志 | `service_sheets.dart`（表单含占位符 chips——已装 binary 插件动态生成 `__plugin:<名>__`，探活 ChoiceChip 三选，自启/常驻开关）；⋮ 菜单（编辑/复制/日志/导出/删除）；日志经 `binary_sheets.showProcessLogSheet` 参数化复用 |
| 5 前台服务通道 | `ServiceHostService.kt` + `com.dsplayer/service_host` 通道：通知「DsPlayer 服务运行中 · N 个」+「全部停止」action（**原生杀 pid 列表**——engine 可能已销毁，同时补发 DEBUG 广播同步 UI）；桌面端通道不存在静默跳过 |
| 6 导入导出 | 整库/单条同一信封（`dsplayer-services.json`）；Android 分享面板 / Windows saveFile；导入 SAF 选文件 → 预览复选（默认全选）→ 重名逐条跳过/覆盖（默认跳过）→ 坏文件整包拒收 |
| 7 nodejs/php 包 | ✅ 已制作（2026-09-16，用户提供二进制 `tmp/binary/`）：`BinaryPluginInfo` 支持 `runtime:"binary-runtime"` 类别、runtime 包整包解压落位（php 的 libs/sites2 随包就位）、运行时插件卡（服务承载概况 + 查看服务 + 卸载列受影响服务）；示例服务预置内置（空态「导入示例服务」/`services.presets`） |
| 8 收尾 | ROADMAP 快照行 + 本节；doc_check 通过 |

**插件包与双运行时真机验收（2026-09-16 补）**：`pack/dist/DsPlayer-NodeJS-runtime-plugin-1.0.0-arm64.zip`（bin/node24-arm64，22MB）与 `DsPlayer-PHP-runtime-plugin-1.0.0-arm64.zip`（用户 php.zip 原样追加 plugin.json，71MB，中文条目名 UTF-8 完好）。导入暴露并修复两个真 bug：①`PluginMeta.runtimeBinary` 只认 `binary`，binary-runtime 包会掉进 so 解包通道报「未找到 arm64 .so」；②`installFromEntries` 写 `bin/<rel>` 未建父目录（php 的 rel=`php/php` 带子目录，mediaProxy 裸文件名从未暴露）。真机双服务并跑：node-test（`__plugin:nodejs__/bin/node24-arm64` + tcp 5757）与 php-sites2（`php -S 0.0.0.0:9980`）同时 running，curl 实证 `:5757` 返回 node-svc-ok、`:9980/index.php` 返回 PHP 8.2.6 状态 JSON；插件卡「服务承载：1 个服务（1 运行中）」联动正确。

**真机验收实录（Redmi K60 Ultra，debug 包）**：Tab 切换/空态/示例预置出卡/依赖插件未装启动拦截/引用 mediaProxy 服务 http 探活 running 绿点 + 摘要条「运行中 1 · 共 3」联动/停止后 PID 文件清理 + 通知降级/表单弹层全字段/chips 动态生成。**keepAlive 硬核链路**：启动 → 优雅退出（非 keepAlive 全停）→ 子进程存活（`ps` 验证 mediaProxy-android 存活）+ FGS 通知驻留 → 重启 app → **PID 复验收养为 running**。

**实施偏差（对设计的修正与澄清）**：

1. **params 占位符按 token 级前缀替换**：§3.2 的「前缀替换」若作用于整个 params 串，§5.1 示例（`--max-old-space-size=… __sdcard__dsplayer/.../index.js`）末尾占位符无法展开——实现为先空白切分再逐 token `startsWith` 替换，仍是前缀语义不做通用模板渲染。
2. **`__sdcard__` 展开值带尾分隔符**（`/storage/emulated/0/`）：设计示例 `__sdcard__dsplayer/...` 为直接粘连形态，根值不含尾斜杠会丢 `/`。
3. **孤儿处置边界**：keepAlive 服务 PID 复验存活即收养（无进程句柄，停止走 PID 杀）；**非 keepAlive 服务的遗留孤儿进程在加载时清杀**（「跟 app 共存」边界的落实，设计未明说）。
4. **插件卡开关对服务的实义**：运行时插件停用后，引用它的服务跳过 autoStart（手动启动仍允许）；单服务插件开关语义不变。
5. **常驻通知点击**：落 app 主任务（恢复用户所在位置），未做深链直达服务 Tab（engine 存活性不可假设，从通知 action 原生路径出发收益低）。
6. **表单小白友好改版（2026-09-16 用户反馈「编辑配置界面太复杂」）**：原单屏 11 字段对无基础用户劝退。改版为两段式——基本段仅 5 项且运行时插件**点选即自动生成可执行路径**（`__plugin:<id>__/bin/<rel>`，无需理解占位符），参数框 hint 按所选运行时联动示例；PID 文件**留空自动生成**（`__filesDir__/<名>.pid`，自启/常驻的复验依赖它，小白零填零知）；「服务端口」选填，填了即按 TCP 探活（对 node/php 服务足够），HTTP/仅进程收进高级段；高级段默认折叠，编辑含高级字段的配置时自动展开。模型与管理器零改动（纯表单层）。
