# 服务 Demo 引导 + 「打开 Web」：零基础用户的服务上手闭环

> 状态：已实施（真机 K60 Ultra 双 demo 全链路验收） ｜ 最后更新：2026-09-16 ｜ 关联代码：lib/pages/plugins/widgets/services_tab.dart、lib/services/binary_plugin/service_manager.dart、lib/pages/plugins/widgets/service_sheets.dart

## 一、需求与定位

服务功能虽然已做两段式表单（SERVICES-DESIGN §七），但对零基础用户门槛仍高：不理解「服务是什么」「配了能得到什么」。本设计提供**内置 demo 引导**，把服务价值闭环压缩到三次点击：

```
点「一键创建演示服务」 → 选运行时（Node/PHP）+ 填端口 → 自动生成探针页脚本 + 建好服务配置
  → 点「启动服务」 → 卡片亮起「打开 Web」
  → 内置 WebView 打开 http://127.0.0.1:<端口> → 看到环境探针页（node 版本 / 架构 / php 版本…）
```

用户从此明白：**服务 = 在后台跑的一个程序，配了端口就能在手机上打开它的网页**。之后自己配 drpy-node / php-sites2 时，心智模型已经建立。

### 1.1 决策记录（2026-09-16 与用户确认的五个定稿点）

| 问题 | 定稿 |
|---|---|
| 引导形态 | **一键全自动**：不设分步教学向导；一个迷你弹层完成（运行时单选 + 端口输入，默认随运行时） |
| 「打开 Web」范围 | **通用能力**：任何配置了探活端口且运行中的服务卡都出现该按钮——demo 是第一个受益者，drpy-node / php-sites2 同样受益（符合「往正确机制精简」发展原则） |
| 对方运行时未装 | **优雅降级**：node demo 只硬依赖 nodejs 插件、php demo 只硬依赖 php 插件；探针页里对方运行时未装则该栏显示「未安装（可选）」，装好后重建 demo 即显示 |
| 打开方式 | **Android 内置 WebView**（webview_flutter，嗅探同依赖）；Windows 桌面端隐藏该按钮（桌面冻结条款） |
| demo 范围 | **node + php 双 demo**（Node 探针服务 + PHP 内置 server 探针服务），一键弹层里单选 |

### 1.2 服务脚本目录约定（新，固化）

demo 引入「服务脚本落 sdcard 的标准目录树」，**按运行时分子目录、按用途再分子目录**，未来一切脚本型服务（官方 demo 或用户自装）照此归位：

```
sdcard/dsplayer/server/
├── node/
│   └── demo/            ← 本次：node 探针 demo（index.js）
└── php/
    └── demo/            ← 本次：php 探针 demo（index.php）
```

- 通用形态：`server/<运行时>/<用途>/…`（如未来 `server/php/demo/index.php`、用户自建 `server/node/drpy-node/` 等）
- 官方 demo 资产随 app 内置（`assets/services_demo/`），创建时**覆盖写**到对应目录（用户改动会被重建覆盖，demo 内容以 app 版本为准）

## 二、demo 组成

### 2.1 Node 探针 demo（`server/node/demo/index.js`）

- 资产：`assets/services_demo/node_probe.js` → 落位 `__sdcard__dsplayer/server/node/demo/index.js`
- 职责：HTTP 服务返回单页探针 HTML；`--port` 参数定端口；探测 PHP 版本（`execFile(PHP_BIN, ['-v'])`）
- 服务配置（一键创建自动构造）：

| 字段 | 值 | 说明 |
|---|---|---|
| 名称 | `node-demo` | 重名自动 `-2` 序号 |
| 可执行 | `__plugin:nodejs__/bin/<resolveBinary('android')>` | 与运行时点选自动填充同口径 |
| 启动参数 | `__sdcard__dsplayer/server/node/demo/index.js --port 10000` | **端口值来自弹层输入** |
| portField | `--port` | 框架既有机制：探活/端口徽标从参数解析，**改参数里的数字探活自动跟随**（单一事实源） |
| 工作目录 | `__sdcard__dsplayer/server/node/demo` | |
| env | php 已装：`PHP_BIN=__plugin:php__/php/php` + `LD_LIBRARY_PATH=__plugin:php__/php/libs`；未装：空 | php 是动态链接，LD_LIBRARY_PATH 指向 libs 才能 exec；**不覆盖 PATH**（merge 是 key 级覆盖，会顶掉系统 PATH；PHP_BIN 绝对路径方案不受影响） |
| PID 文件 | 空（表单保存时自动生成） | |
| 探活 | tcp · 端口从 portField 解析（healthPort 留空） | |
| 自启 / 常驻 | 均 false | demo 手动启停，减少变量 |
| 描述 | `内置演示：环境探针页` | |

关键逻辑草案（完整版以资产文件为准）：

```js
const http = require('http'), os = require('os');
const { execFile } = require('child_process');

let port = 10000;
const i = process.argv.indexOf('--port');
if (i > -1 && +process.argv[i + 1] > 0) port = +process.argv[i + 1];

// PHP 探测：PHP_BIN 由 demo 服务 env 注入（__plugin:php__ 展开产物）；
// 未注入 = 未装 php 插件 → 探针页该栏显示「未安装（可选）」
function phpVersion(cb) {
  const bin = process.env.PHP_BIN;
  if (!bin) return cb(null);
  execFile(bin, ['-v'], { timeout: 3000, env: process.env },
    (err, out) => cb(err || !out ? null : (out.match(/PHP ([\d.]+)/) || [])[1] || null));
}

http.createServer((req, res) => phpVersion(php => {
  const info = {
    // Android 上 os.cpus() 可能返回空数组 → 渲染层降级不显示核数
    node: process.version, arch: process.arch, cpus: os.cpus().length || null,
    mem: Math.round(os.totalmem() / 1048576) + ' MB',
    php, uptime: Math.round(process.uptime()), time: new Date().toISOString(),
  };
  res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
  res.end(render(info)); // 内联 CSS 探针卡片页，移动端友好，零外部资源
})).listen(port, '127.0.0.1', () => console.log('probe on 127.0.0.1:' + port));
```

### 2.2 PHP 探针 demo（`server/php/demo/index.php`）

PHP 内置 server 形态（`php -S`，与 php-sites2 修正同口径）：

- 资产：`assets/services_demo/php_probe.php` → 落位 `__sdcard__dsplayer/server/php/demo/index.php`
- 探针内容：`PHP_VERSION`、SAPI（cli-server）、`php_uname('m')` 架构、已加载扩展（截取）、内存占用、**Node 版本**（`exec(NODE_BIN . ' -v')` 优雅降级——对称设计）；
- 服务配置：

| 字段 | 值 | 说明 |
|---|---|---|
| 名称 | `php-demo` | |
| 可执行 | `__plugin:php__/php/php` | |
| 启动参数 | `-S 0.0.0.0:10001 -t __sdcard__dsplayer/server/php/demo` | `-t` docroot 指向 demo 目录，`/` 自动命中 index.php |
| 工作目录 | `__sdcard__dsplayer/server/php/demo` | |
| env | nodejs 已装：`NODE_BIN=__plugin:nodejs__/bin/<rel>`（node 静态链接，无需 LD_LIBRARY_PATH）；未装：空 | |
| PID 文件 / 自启 / 常驻 | 同 node demo | |
| 探活 | **http · healthPort=10001 手填** | php -S 语法把端口内嵌在 `-S addr:port` 单 token 内，portField 机制不适用（那是「flag 后跟独立整数」形态）；**改端口需同步改参数与探活端口两处**，表单两处均可见 |
| 描述 | `内置演示：环境探针页` | |

### 2.3 端口约定

- node-demo 默认 **10000**、php-demo 默认 **10001**——错开端口，两 demo 可并存互不干扰；弹层端口框可改
- **端口校验 = toast 硬拦（2026-09-16 用户拍板）**：创建时端口不在 1024-65535 区间直接拦截不放行。下限 1024 的原因：Android 非 root 进程无法绑定 <1024 的特权端口（实测 port=1000 时 bind EACCES 被既有 portBusy 误报为「端口已被占用」——start 报错文案已按端口值细分特权提示）

## 三、交互设计（原型对照 `service-demo-prototype.html` v2）

原型与 `services-prototype.html` 同一设计语言（M3 亮色 + 动态主题四档可切 / 手机壳 + TabBar 双页 / SVG 内联图标 / M3 Switch·弹层·确认弹窗全套组件），页面结构对照 §3.0，交互对照 §3.1-3.3。

### 3.0 页面结构

| 区块 | 说明 |
|---|---|
| AppBar + TabBar | 同 SERVICES-DESIGN §二（插件 ｜ 服务）；原型默认停「服务」页（demo 闭环主场），真实实现默认停「插件」页 |
| 插件 Tab | 原型仅放 Node.js / PHP 两张运行时卡（demo 前置条件）：「服务承载：N 个服务（M 运行中）」随 demo 创建/删除实时联动，「查看服务」跳服务 Tab |
| 服务 Tab | 摘要条（运行中 N · 共 M + 导入/导出，有服务后显示）+ 空态 + demo 卡列表 + FAB |

### 3.1 入口与创建流程

1. **服务页空态**：「一键创建演示服务」按钮（主按钮「添加第一个服务」下方，钻石图标）
2. **添加服务表单**顶部：一条「不熟悉配置？一键创建演示服务试试」文字入口（同一弹层）
3. 点击 → **demo 弹层**（`showAppSheet` 骨架）：
   - 「将为你做两件事」：① 生成探针页脚本到 `server/<运行时>/demo/` ② 创建服务并配好可执行/工作目录/探活
   - **运行时单选 chips**：`Node.js` / `PHP`（默认 Node.js；未安装的运行时置灰 + 副文案「未安装」）
   - **端口输入框**：跟随运行时切换默认值（Node→10000 / PHP→10001）
   - **探针页预告行**：动态显示对方运行时状态（如选 Node 时：PHP 插件已装 → 「探针页将显示 PHP 版本」；未装 → 「PHP 一栏将显示未安装（可选）」）
   - 「取消 / 创建」
4. 创建成功 → 列表出现 demo 卡片 → toast「已创建，点『启动服务』试试」

### 3.2 demo 卡与引导补强

- demo 卡 = **普通服务卡同构**（与 `services-prototype.html` 服务卡同一套动作语言）：动作行「编辑配置 · 查看日志 · 打开 Web · 导出 · 卸载（固定最右）」+ 第二行启停；头部「演示」高亮小徽标（渲染 desc 时识别 `内置演示` 前缀）+ 自启动 M3 Switch（demo 默认关）——**demo 就是一条普通 ServiceConfig**，不做特殊卡类型，删了随时一键重建
- demo 卡状态行示例：`来源：一键创建 · 引用插件 nodejs · tcp 探活 :10000 · 手动启动`；可执行摘要以 mono 块展示占位符（`__plugin:nodejs__/bin/…` 高亮）

### 3.3 「打开 Web」按钮（通用能力）

- **出现条件**：服务配置解析出探活端口（healthPort 或 portField 解析）——与端口徽标同口径；demo 卡因此天然具备
- **可用条件**：`running` / `unhealthy` 态可点；`stopped` / `crashed` 态置灰显示，点击 toast「服务未启动，请先启动」；`starting` 态置灰
- 位置：卡片动作行「编辑配置 · 查看日志」之后、导出之前，地球图标 + 「打开 Web」
- 点击 → Android 路由页 `AppWebviewPage`（2026-09-16 晚收敛为 `pages/common/webview_page.dart` 全局共用 WebView 页，T4 action browser 与服务「打开 Web」同页同能力）：AppBar 标题 = 页面 `<title>`（失败回退服务名）+ 副标题 `127.0.0.1:<端口>`；加载失败（服务刚停）显示内置错误页 + 「重试」（服务重启后点重试即恢复，真机闭环验证）；同页继承 Basic Auth（host 持久化凭证）/ 刷新 / 进度条 / web 历史返回（PopScope 接管系统返回）；本机外跳转按 allowedHosts 白名单拦截；自动化 id `webview.back` / `webview.reload`
- Windows 桌面：按钮不渲染（`Platform.isAndroid` 分支，桌面冻结条款）
- UiActions：`svc.<id>.web`（自动化语义 id 铁律）
- 端口数据源是 `resolvePort()`（portField/healthPort 统一口径），用户改端口后按钮地址自动跟随，零额外状态

## 四、任务拆解与验收清单

| # | 任务 | 验收 |
|---|---|---|
| 1 | 探针资产 `assets/services_demo/node_probe.js` + `php_probe.php` + 落 sdcard 覆盖写工具 | 单测：脚本含 `--port` 解析 / PHP_BIN / NODE_BIN 降级分支；真机生成文件存在且内容正确 |
| 2 | 一键创建链路（demo 弹层：运行时单选 + 端口 + 自检；配置构造；env 按对方运行时安装态注入） | 真机：未装对方运行时创建成功且探针页该栏降级；装好后重建显示版本 |
| 3 | 「打开 Web」通用按钮 + 共用 `AppWebviewPage` + 失败错误页 | 真机：node/php demo 各自启动后打开探针页；停止后错误页「重试」+ 服务恢复后重试即恢复；drpy-node 类端口服务同样出现按钮 |
| 4 | 收尾：文档状态推进 + ROADMAP | demo 全链路真机截图（弹层/双卡/两份探针页） |

## 六、实施记录（2026-09-16）

任务 1-4 全量落地，真机 K60 Ultra 双 demo 并跑验收：node-demo（tcp :10000）与 php-demo（http :10001）同时运行，「打开 Web」WebView 渲染探针页——node 页显示 Node v24.12.0 / arm64 / **PHP 8.2.6**（PHP_BIN+LD_LIBRARY_PATH 注入后 `php -v` 探测成功，即用户预期的「env 配对 php -v 就能拿到」）；php 页显示 PHP 8.2.6 cli-server / aarch64 / 44 扩展 / **Node v24.12.0**（NODE_BIN 对称探测）。

实施中的实锤修正：
- **特权端口**：默认端口初版取 1000/1001，实测 bind EACCES（<1024 特权端口 Android 非 root 不可绑）且被 portBusy 误报「端口已被占用」——默认改 **10000/10001**，弹层 <1024 toast 硬拦，start 报错文案按端口值细分特权提示（用户拍板：错误端口创建一律 toast 阻止）。
- **php-demo env**：php 二进制自身动态链接（CANNOT LINK libldap.so 退出码 1 实锤），env 必须恒带 `LD_LIBRARY_PATH=__plugin:php__/php/libs`，NODE_BIN 仅在 nodejs 已装时追加。
- **os.cpus()**：Android 返回空数组 → 探针页核数降级隐藏（只显示内存）。
- **动作行溢出**：加「打开 Web」后 Row+Spacer 溢出 35px 实锤 → 动作行改 Wrap 自适应换行。
- 自动化通道：`services demo:<node|php>[:端口]`（绕过弹层直建，真机验收主力）。

## 五、开放问题（实施前确认）

1. 探针页是否追加「请求头回显」区块（展示 User-Agent 等，教学价值 vs 页面复杂度）？（建议：一期不做）
2. demo 探针脚本是否扩展为「最小源服务」形态（node 挂 `/api` 模拟 drpy-node）？（建议：等真实需求，YAGNI）
3. Windows 端「打开 Web」若未来要支持，走系统浏览器一行代码即可（当前按桌面冻结条款不实现）。
4. demo 卡片是否提供「重建」快捷动作（删除并按当前插件态重新生成 env）？（建议：删除 + 一键重建已足够，不单独做）
