# DR2（drpy2/QJS）适配优化方案

> 状态：已实施 ｜ 最后更新：2026-09-15 ｜ 关联版本：v0.3.8
> 前置阅读：`docs/plugin/QJS-PLUGIN-DESIGN.md`（架构）、`docs/reference/quickjs-android-api-docs.html`（**so 能力文档，§23 全局速查表**）、CLAUDE.md「QJS 引擎（dr2）三层注入模型」条目。
> 关联历史：commit `9bb1a7d`（拍平+黑名单+单实例化的实锤背景）、`1a3a6f5`（joinUrl 修复 + native module 开关）。

## 〇、目标与验收标准（用户拍板，硬性）

1. **百忙无果[官]（真实 dr2 规则源，`packages/test/百忙无果[官].js`）各接口完美运行**：
   - **home**：静态分类（class_name 7 分类）+ 筛选出齐（filter 字段是 base64+gzip 压缩串 `H4sIAAAA…`，引擎 `ungzip` 解压——正好压 so zlib 链路）；
   - **category**：一级规则 `'json:data.hitDocs;title;img;updateInfo||rightCorner.text;playPartId'` 出真实影片列表（JSONPath + json: 前缀解析链路）+ 筛选参数生效；
   - **detail**：二级 `$js` 钩子跑通（两次 request + `window.location` 重定向跟进 + pdfh DOM 解析 + 分页 fetch），VOD 字段（名称/封面/简介/集列表）真实完整；
   - **search**：引擎执行**无异常即通过**——搜索 v2 接口可能无数据，属源站问题，不算适配失败（用户拍板豁免）；
   - **play**（硬断言）：`play_parse: true` 且无 lazy → 引擎默认 playParse → `tellIsJx()` 对 mgtv.com（是否正版域名表命中）→ **playerContent 返回 JSON 必含 `"jx":1`**。播放后续解析流程不测（用户豁免）。
2. **央视频（dr2 本地 js 源，wasm TS 解密）能播放**：频道列表 → 播放**出画面**（验证这套 dr2 集成的 wasm 能力）。
3. crypto-d2 / jsencrypt-d2 真正用起来（它们本就是适配这个 so 与这版 drpy2 的，黑名单必须移除或查明真卡点）。
4. pako / JSON5 真实可用（不再是 undefined 桩）。
5. `pdfl` 注入后 drpy2.min.js 顶层 `vercode = typeof pdfl === "function" ? "drpy2.1" : "drpy2"` 判定必须生效（判出 drpy2.1）。
6. HttpClient 复用（连接 keep-alive）与适配包 bytecode 缓存落地。
7. **一个源对应一个 dr2 引擎上下文，避免串数据**（现有隔离模型保持并固化）。
8. **本地 dr2 规则源链路打通**：`spider/dr2/` 目录的规则文件（导入路由已落盘，`ImportGateActivity.kt:37` `"dr2" to "/sdcard/dsplayer/spider/dr2"`，`:219` 按 `var rule` 特征嗅探）要能进源列表并跑通——现状是**孤儿文件**：Dart 侧无 spider/dr2 扫描器，且引擎 `request()` 无 file:// 分支（见 W10）。

验收环境：Redmi K60U 真机（无线 adb `192.0.2.20:37649`，IP 变了去无线调试页看新端口；**多设备在线时 adb 一律 `-s <serial>`**）。语义化驱动用 DebugAutomation 通道（`adb shell am broadcast -a com.dsplayer.DEBUG ...`），禁止坐标点击。调试包 `com.dsplayer.ds_player.debug`。

回归底线：`flutter analyze --no-pub` 0 error、`flutter test --no-pub` 全绿（SDK 铁律：`export PATH="/f/flutter-3.47.2/bin:$PATH"; unset PUB_HOSTED_URL FLUTTER_STORAGE_BASE_URL`）；多源来回切 10 轮压测无闪退（9bb1a7d 的回归场景）。

## 一、现状全景（已核实，实施者可直接信）

### 1.1 执行链

```
UI isolate: QjsRunnerPool（lib/services/qjs_plugin/qjs_runner_pool.dart）
  ├─ 每源一个 worker isolate（qjsWorkerMain，lib/services/qjs_plugin/qjs_worker.dart）
  │    ├─ QuickjsEngine（libquickjs_bridge.so，plugin_qjs 提供，魔改版 C 引擎）
  │    ├─ JsHostApi.install()（packages/tvbox_core/lib/src/host/host_api.dart）
  │    │    注入：_http / cancelByTag / getProxy / js2Proxy / local.{get,set,delete}
  │    │    + http.js shim（req/http/global/window/self）
  │    ├─ JsSpider.initialize()（packages/tvbox_core/lib/src/spider/js_spider.dart）
  │    │    求值通路：useNativeModuleEval=true → evaluateModule 原样主模块
  │    │              false → bundle 拍平（_installSpiderByBundle，script evaluate）
  │    │    两路都把 pdfh/pdfa/pd/pdfl 绑到 globalThis（见 W3：这是冗余且有害的）
  │    └─ DartSyncHttpClient（packages/tvbox_native/lib/src/http/dart_sync_http.dart）
  │         共享内存握手 + 辅助 isolate，每请求 new HttpClient + close(force)（见 W6）
  └─ 在线 dr2 拦截：api 含 "drpy2" → 改走 assets/qjs/drpy2/ 本地适配包
       （qjs_runner_pool.dart `_spawn` + qjs_plugin_manager.dart `ensureBundledDrpy2`，
        解压到 <appSupport>/js_cache/qjs_bundled/drpy2/）
```

### 1.2 so（C 层）提供的能力——**适配包已全程基于它，勿在 JS 重造**

so 启动即注入 globalThis：`cheerio`(Lexbor) / `URL` / `URLSearchParams` / `TextEncoder` / `TextDecoder`（含 GBK）/ `Buffer` / `crypto`（createHash/createHmac + WebCrypto subtle）/ `fs` / `zlib` / `DataBase`(SQLite) / `path` / `WebAssembly`（**含同步 `new WebAssembly.Module/Instance`**）/ `atob` / `btoa` / `performance` / `console` 增强 / `Uint8Array.toBase64/fromBase64/toHex/fromHex`。

现役 `assets/qjs/drpy2/drpy2.min.js` 的 md5→`crypto.createHash('md5')`、base64→`Buffer`/`Uint8Array.fromBase64`、gzip→`zlib`、encodeStr/decodeStr(GBK)→`TextEncoder/TextDecoder`，全部走 so C 实现。**本方案所有改动维持该纪律**。

### 1.3 关键实锤（git 历史与本轮审计结论）

- **黑名单的来历**：9bb1a7d 时代「crypto-d2/jsencrypt-d2 求值必栈溢出/挂死」是在 **bundle 拍平 IIFE + 1MB 默认 JS 栈**的配置下实锤的。现在 worker 栈已提 64MB（qjs_worker.dart `stackSize: 64MB`）且默认走 native module 通路（不经拍平），**黑名单从未在新配置下复测过**——这是 W2 的核心依据。
- **三份 drpy2.min.js 漂移**（W1 的核心依据）：
  - `assets/qjs/drpy2/drpy2.min.js`（**运行时真身**，113229B，md5 `8407b7ef…`）：已修 joinUrl 笔误（980 行 `return urljoin(...)`）。
  - `packages/test/lib/drpy2.min.js`（开发同源副本，113215B，md5 `3ebae814…`）：joinUrl 已修 + 1365 行删掉无效比较 `|| obj === {}`。**比 assets 多这一处**。
  - `tmp/plugins/qjs_packages/test/lib/drpy2.min.js`（基准副本，勿动，md5 `f619b5be…`）：joinUrl **未修**（`return joinUrl(...)`，joinUrl 未定义，调用即 ReferenceError）。
  - 其余 7 个适配包文件（htmlParser/jinja/模板/crypto-d2/jsencrypt-d2/jsonpathplus/url_join）三方逐字节一致。
- **pdfh 注入冗余**（W3 的核心依据）：drpy2.min.js 用**直接 eval** 执行源规则 js 片段（`eval(rule.图片替换...)`、`eval(homeObj.class_parse...)` 等十余处），直接 eval 的作用域链含 drpy2.min.js 模块作用域——源规则里的 pdfh/pdfa/pd/pdfl 解析到**模块内部的 defaultParser/_jsoup 包装版**（正确处理 MY_URL），**根本不查 globalThis**。js_spider 里 `_bindDrpyGlobalsScript`（bundle 路）与 native 路内联绑定把 `Jsoup.pdfh.bind(Jsoup)` 挂上 globalThis：既冗余，又因 bind 到**类**（非 `_jsoup` 实例）导致 PARSE_CACHE 属性挂类对象、`pd()` 的 `this.MY_URL` fallback 失效，还在 bundle 通路下覆盖了 drpy2.min.js 内置的 `function pdfl`（script 顶层函数声明会挂 globalThis）。
- **vercode 判定**：`function pdfl(...)`（drpy2.min.js 内部）在 module 通路下凭函数声明 hoisting 使第 13 行 `typeof pdfl === "function"` **恒真**——理论上判定本就该生效；bundle 通路（script 求值）同样 hoisting 生效。若真机观察到判成 "drpy2"，按 W3 的排查步骤定位（最可疑：黑名单桩或改写把 pdfl 声明移位）。
- **pako/JSON5**：基准与现役的 `_emptyModuleCode`（js_spider.dart）都把 pako/JSON5 导出为 empty——**基准里它们同样不可用**，这不是移植遗漏，是从来就没做。so 有 zlib（pako 可 shim），JSON5 无 so 对应（带单文件实现）。
- **央视频 wasm**：`_lib.cntvParse.js` import `_lib.cctv.worker.new.js`（3MB emscripten 产物，尾部 `globalThis.CNTVModuleFactory = CNTVModule`）。drpy3 侧已把同款文件打了**同步实例化补丁**（`tool/drpy3_benchmarks/_lib.cctv.worker.new.js`，比 dr2 版大 183B：`WebAssembly.instantiate(...).then(...)` → `new WebAssembly.Module(wasmByteArray)` + `new WebAssembly.Instance(syncModule, e)`，so 支持同步构造）——**dr2 侧还是异步版**。这是央视频能否出画面的关键补丁，见 W5。
- **引擎隔离现状**（W8 固化）：每源独立 worker isolate + 独立 QuickjsEngine + 独立 cacheDir（`js_cache/<siteKey>/`），`_FileKeyValueStore`（local 存储）per cacheDir。**现状不串数据**；maxIdle=1 是 so 桥 trampoline 全局单注册的限制（多引擎并存 SIGABRT 实锤），**本方案不碰它**。

### 1.4 dr2 规则源形态（百忙无果[官].js 解剖，验收的引擎能力映射）

`packages/test/百忙无果[官].js` 是**规则型 dr2 源**（`var rule = {...}` + `$js.toString(() => {...})` 钩子），与央视频（自包含 js 源，直接当主模块 evaluate）**形态不同**：它必须由 drpy2.min.js 引擎加载——引擎 `init(ext)` 拉取规则文本后 `eval("(function(){" + js.replace("var rule", "rule") + "})()")` 装配（drpy2.min.js 2723 行附近）。因此**它的 site 形态必须是 `api = drpy2 引擎（在线 URL 或本地适配包路径，含 "drpy2" 触发拦截）+ ext = 规则文件`**，不能像普通 js 源那样单独作 api。

源文件依赖的引擎能力（每条都是验收时的隐含断言）：

| 接口 | 源内写法 | 引擎/so 能力链 |
|---|---|---|
| home | `class_name/class_url` 静态分类 + `filter` 字段（`H4sIAAAA…` base64+gzip） | `ungzip()` = `Buffer.from(b64)` + `zlib.gunzip`（**so zlib C 实现**，drpy2.min.js:351,2903） |
| category | 一级 `'json:data.hitDocs;title;img;…'` | `json:` 前缀 JSON 解析 + jsonpathplus（纯 JS，so 无对应）+ `setResult` |
| detail | 二级 `$js` 钩子：两次 `request` + `pdfh(html,"meta[http-equiv=refresh]&&content")` 跟重定向 + 分页 `fetch` + `getRjpg` 封面处理 | `request/fetch`（drpy2 包装 req → 宿主同步 HTTP）、`pdfh/pd`（htmlParser Jsoup → **so cheerio**）、`MOBILE_UA`/`fetch_params` 头装配、`log/print` |
| search | `搜索: $js` 钩子，`json.data.contents` 遍历 | 同上；**接口可能无数据，引擎无异常即通过** |
| play | `play_parse: true`，lazy 已注释 → 引擎默认 playParse | `tellIsJx(url)`：非媒体后缀 + `是否正版()`（域名表含 mgtv.com）→ **输出 `"jx":1`**（drpy2.min.js:2425,2492） |
| 全局 | `$js.toString`（drpy2.min.js:90）、`jsp.pdfh/pdfa/pd`、`VOD`、`input`、`setResult`、`rule` | 全部由引擎 eval 装配进规则作用域（直接 eval 闭包链，**不经 globalThis**，见 W3） |

## 二、工作项

> 实施顺序即编号顺序（W1 → W5 → W2 → W3 → W4 → W10 → W6 → W7 → W9 收尾验收）。每项含改动点/验证/回退。**改完 Dart 只允许 analyze+test+热重载验证；涉及 assets 变更必须全量重装 debug 包**（热重载不更新 assets）。

---

### W1 适配包三方同步治理（先做，5 分钟级，解锁后续所有验证）

**问题**：assets（真身）落后 packages/test/lib 一处修改（1365 行 `|| obj === {}` 无效比较清理），三方无同步机制，历史已实际漂移过（joinUrl 差点只修一半）。

**改动**：
1. 以 `packages/test/lib/` 为开发源，把 8 个文件（drpy2.min.js / htmlParser.js / jinja.js / template.js→落盘名`模板.js` / crypto-d2.min.js / jsencrypt-d2.min.js / jsonpathplus.min.js / url_join.js）原样覆盖到 `assets/qjs/drpy2/`（注意 assets 侧避免中文文件名，`模板.js` 对应 assets 的 `template.js`，映射见 `qjs_plugin_manager.dart ensureBundledDrpy2` 的 files 表）。
2. 新增 `tools/sync_dr2_assets.ps1`：从 packages/test/lib 拷贝到 assets/qjs/drpy2（含模板.js→template.js 映射），完成后打印两侧 md5 对照表。
3. 新增单测 `test/dr2_assets_sync_test.dart`：逐文件断言 `assets/qjs/drpy2/*.js` 与 `packages/test/lib/*.js` 内容一致（按 ensureBundledDrpy2 的 files 映射表比对），防止再漂移。

**验证**：单测绿；`ensureBundledDrpy2` 的 `.bundled` marker 逻辑注意——**升级 assets 后要使旧解压缓存失效**：marker 文件改为写入适配包内容的联合指纹（8 文件 size+md5 拼接的 hash），指纹不一致即重解压（现在 marker 恒为 "1"，assets 更新后老设备永远用旧包——这是个潜伏 bug，顺手修掉）。

**回退**：git revert 即可。

---

### W5 央视频 wasm（风险最大，提前做；与 W1 无依赖冲突）

**问题 A**：dr2 侧 `_lib.cctv.worker.new.js` 还是异步 `WebAssembly.instantiate(...).then(...)`；drpy3 侧同款文件已验证同步实例化补丁可出帧（2026-09-13 央视频 2000 线 wasm 解密模拟器真实出帧）。
**问题 B**：worker 引擎内存配额 `QjsWorkerConfig.memoryLimitMb` 默认 64MB（`qjs_runner_pool.dart _spawn` 未显式传），wasm 解密 MB 级 TS 分段大概率不够（fjs 侧同源经验：栈 64MB/内存 512MB）。

**改动**：
1. **补丁移植**：diff `tool/drpy3_benchmarks/_lib.cctv.worker.new.js` vs `packages/test/_lib.cctv.worker.new.js`（共 3 处差异），把 wasm 同步实例化主补丁（`new WebAssembly.Module(wasmByteArray)` + `new WebAssembly.Instance(syncModule, e)`，含 `[GTRACE] sync instance ok` 日志与 sync instantiation failed 错误分支）应用到 packages/test 侧文件。**以 drpy3 修好版为准逐处对齐**（第三处差异在 27598 行附近，同样对齐）。
2. W1 的 sync 脚本/测试范围扩展到这两个运行时文件？——**不**：`_lib.*` 是源生态文件不进 assets，仅存在于 packages/test 与真机 sdcard，同步靠人工 + 本文档提示。真机部署见 W9。
3. **内存配额**：`qjs_runner_pool.dart _spawn` 里 `QjsWorkerConfig(..., memoryLimitMb: 256)` 显式传入（256 起步，真机央视频实测不够再 512；fjs 侧配额先例 512MB）。注意 worker 的 `JsEngineConfig(memoryLimit: cfg.memoryLimitMb * 1024 * 1024)` 自动跟随。
4. **确认 async init 链兼容忙等模型**（只读分析，不必改码）：`initWasmModule()` 的 `await wasmInitPromise`、`await new Promise(resolve => ... onRuntimeInitialized)` 均为纯微任务 Promise，js_spider 包装器的 `executePendingJobs()` 忙等可驱动；同步实例化补丁落地后无异步 wasm 编译依赖。若真机发现 `onRuntimeInitialized` 时序问题（calledRun 分支），对照 drpy3 侧 `央视频-dr3.js` 的同款处理（`tool/drpy3_benchmarks/央视频-dr3.js` 有 noInitialRun/同步实例化先例）。

**验证**：真机 sdcard `/storage/emulated/0/dsplayer/spider/js/` 放三文件：`央视频.js` + `_lib.cntvParse.js` + `_lib.cctv.worker.new.js`（`_lib.` 前缀不成源，QjsSourceStore 扫描已排除；`import './_lib.cntvParse.js'` 相对引用走同目录）。装 debug 包 → 点播 tab → 源列表选「央视频(JS)」→ 分类出频道 → 播放**出画面**。worker 日志（`js_cache/<siteKey>/worker.log`）应见 `[GTRACE] sync instance ok`。
**回退**：还原 worker.new.js（git 管着 packages/test）；memoryLimitMb 回 64。

---

### W2 crypto-d2 / jsencrypt-d2 解黑名单（用户拍板必须用起来）

**根因判断**：黑名单实锤于「bundle 拍平 IIFE + 1MB 栈」时代（9bb1a7d 注释），现役配置已变（64MB 栈 + native module 通路），且这两个库**本就是适配本 so 写的**（crypto-d2 顶层用 `globalThis.crypto.getRandomValues`，so 的 Node crypto 有；jsencrypt-d2 是 WebCrypto RSA 封装，so 的 crypto.subtle 有）——大概率直接就能求值通过。

**改动**：
1. **桌面对拍测试先行**（不依赖真机）：新增 `test/qjs_crypto_eval_test.dart`——用真 QuickjsEngine（Windows 走 tvbox_native 的 dll 链路，参考 packages/tvbox_core 既有测试如何建引擎；若桌面 dll 存在 module 求值缺陷（历史 memory：桌面 dll module 场景堆崩，**不可用作 module 测试**），则改用 script 方式求值单文件做算子级对拍，**通路差异记录清楚，最终以真机为准**）：
   - 求值 crypto-d2.min.js 后 `CryptoJS.MD5('abc').toString() === '900150983cd24fb0d6963f7d28e17f72'`；
   - `CryptoJS.enc.Base64` / `CryptoJS.AES` 加解密 roundtrip；
   - jsencrypt-d2：`new JSEncrypt()` 可构造（RSA 长运算不进桌面 CI，真机验）。
2. **移除两处黑名单**：
   - `js_spider.dart` `_depLoadExpr` 里的 `crypto-d2/jsencrypt-d2` skip 分支（Proxy 桩表达式 + 注释）；
   - `_GuardedModuleLoader._isBlocked` 与整个 `_GuardedModuleLoader` 装饰器（连同 `_stubModuleSource`、`__sp_stub` 桩）——没有黑名单就没有桩。
   - `_emptyModuleCode` 里的 `JSEncrypt` 导出占位可留（对完全缺失依赖的兜底语义不变）。
3. **真机矩阵复测**（若桌面受限）：native module 通路（useNativeModuleEval=true）真机求值 drpy2.min.js 全树含 crypto-d2 → 百忙无果 home；若 native 通路因 quickjs-ng module 缺陷挂（历史实锤：求值根 job 被静默丢弃/永久等待），切 `useNativeModuleEval=false` 走 bundle 拍平 + 64MB 栈复测。**两通路都挂才允许保留黑名单**，并把「卡死点」精确定位记录（worker.log 的 console 输出 + 复现步骤）回填本文档，Plan B = CryptoJS shim（globalThis.CryptoJS 用 so crypto.createHash 实现 MD5/SHA、subtle 实现 AES，DES/RC4 留白）——**未走到这步不做 shim**。

**验证**：含 CryptoJS 依赖的源规则片段能正常解析（百忙无果 rule 不用 CryptoJS，可用 `packages/test/drpy2-[t3]热片.js` 或本地构造带 `CryptoJS.MD5` 的测试源验证）；引擎无栈溢出中毒日志（worker.log 无 `__sp_poison__`）。
**回退**：git revert 恢复黑名单（ isolating 一处 commit 提交，便于单独 revert）。

---

### W3 pdfh/pdfa/pd/pdfl 全局绑定清理 + vercode 生效确认

**问题**：见 §1.3「pdfh 注入冗余」。绑定是冗余的（源规则 eval 走闭包链），且 bind(Jsoup) 到类造成语义劣化 + bundle 通路下覆盖内置 pdfl。

**改动**：
1. 删除 `js_spider.dart` 中两处绑定：
   - `_bindDrpyGlobalsScript` 常量及 bundle 路径的 `_engine.evaluate(_bindDrpyGlobalsScript, ...)` 调用；
   - `_installSpiderByNativeModule` 尾部内联的 `globalThis.pdfh/pdfa/pd/pdfl` 四行绑定。
2. **保守化替代**（防极少数全局求值场景）：在 JsHostApi.install() 之后、主模块求值之前，evaluate 一段守卫脚本，**仅在全局无值时**挂载，且语义对齐 drpy2 内部包装（拿不到 _jsoup 实例，直接绑 `Jsoup` 的类方法并 `bind` 到一个专用实例 `new (globalThis.Jsoup||Jsoup)()`？——**不做**。ponytail：eval 装配机制已覆盖全部已知调用路径（直接 eval 十余处、无 new Function、无间接 eval），守卫脚本是给不存在的场景加戏。**直接删，不加守卫**；若真机验证发现某源依赖全局 pdfh 再按需补（补的时候也必须 bind 到实例）。
3. **vercode 确认**：真机跑百忙无果，worker.log 抓 drpy2.min.js 内部日志（init 流程有 `当前版本号:` 输出，需 drpy2.min.js 的 init_test 被调用才打——不一定触发）。更直接：实施时在 worker 建引擎后、主模块求值后，于 `js_spider` 加一行诊断：`console.log('[dr2-vercode] ' + globalThis.__sp_vercode)`？——vercode 是模块作用域 const，外部拿不到。**可操作的验证法**：临时在适配包开发源 drpy2.min.js 第 14 行后加 `console.log('[dr2] vercode=' + vercode)`（packages/test/lib + sync 到 assets），真机 worker.log 确认输出 `drpy2.1`，确认后**保留**该日志（一行的诊断价值大于噪音，或确认为 console.debug 降噪）。
4. 若确认 vercode 判成 "drpy2"（即 typeof pdfl !== 'function'）：按通路排查——native 通路检查 `_installSpiderByNativeModule` 的源码改写是否吞了 983 行 function pdfl 声明（改写仅应动 export 语句）；bundle 通路检查 `_depLoadExpr`/主模块改写正则是否误伤。

**验证**：百忙无果 home 海报墙的图片/链接 URL 拼接完整（pd 的 MY_URL fallback 生效的反向验证：对比改动前后某个相对路径封面能否出图）；`[dr2] vercode=drpy2.1`。
**回退**：git revert。

---

### W4 pako / JSON5 真实化

**问题**：`_emptyModuleCode`（js_spider.dart）把 pako/JSON5 导出 undefined；源 `import pako from 'pako'` 或直接引用 `pako.inflate` / `JSON5.parse` 拿到 undefined。

**改动**（全部在 worker 侧注入 + loader stub 两层，互为兜底）：
1. **pako shim**：`qjs_worker.dart` `_factory` 里 `JsHostApi.install()` 之后 evaluate 一段注入脚本（或直接 `engine.setGlobalProperty`）：
   ```js
   globalThis.pako = {
     inflate: (d, opts) => _u8(zlib.inflateRawSync ? ... ) // 见下
   };
   ```
   实现要点：so 的 zlib API 以 `docs/reference/quickjs-android-api-docs.html` §11 实际签名为准（`zlib.gzipSync/gunzipSync/deflateRawSync/inflateRawSync` 或回调式，**实施时先读文档 §11 确认同步形态再写**）；pako 侧签名对齐 `inflate(bytes)`→Uint8Array、`deflate(bytes)`、`gzip`/`ungzip`、`inflateRaw`/`deflateRaw`；入参兼容 Uint8Array/ArrayBuffer。Buffer↔Uint8Array 转换利用 so 的 Uint8Array 扩展。
2. **JSON5**：适配包新增单文件实现（推荐 `json5.min.js` 官方 UMD ~30KB，下载后进 `packages/test/lib/` 并经 W1 脚本同步进 assets；**新增依赖文件需过弱网铁律吗——不需要，这是源码文件不是 pub 包**），实现 `JSON5.parse/stringify`。若体积顾虑，可写 60 行级简化版（仅支持源实际用的：注释/单引号/无引号键/尾逗号），**优先官方 min**。
3. **module loader stub**：`js_spider.dart` `_GuardedModuleLoader`（W2 若已删则新建一个轻量 `PresetModuleLoader` 装饰器或直接在 `TvBoxModuleLoader.getModuleBytecode` 里）对模块名 `pako`/`pako/dist/*`/`json5` 返回一个导出全局的桩模块：
   ```js
   export default globalThis.pako; export const inflate = globalThis.pako.inflate; /* ...按需 */
   ```
   （JSON5 同理。）同时 `_emptyModuleCode` 清单中 pako/JSON5 两行可删（已有真实现）。

**验证**：新单测（桌面可跑，无网络）：注入脚本后 `pako.inflate(pako.deflate(new Uint8Array([1,2,3])))` deep-equal；`JSON5.parse("{a:'1',/*c*/}")`；loader stub 路径 `import pako from 'pako'` 在引擎内求值拿到对象。
**回退**：git revert；loader stub 与全局注入独立成两层，可单独回退。

---

### W6 HttpClient 复用（keep-alive）

**问题**：`dart_sync_http.dart` `_doRequest`（packages/tvbox_native/lib/src/http/dart_sync_http.dart）每请求 `HttpClient()` + `finally { client.close(force: true); }`——dart:io 自带的连接池/keep-alive 完全被浪费，HTTPS 源每个 req 一次完整 TCP+TLS 握手（100-300ms/次）。

**改动**：worker isolate 级单例：
```dart
final _sharedClient = HttpClient()
  ..connectionTimeout = const Duration(milliseconds: 5000)
  ..idleTimeout = const Duration(seconds: 30);   // 复用窗口
```
放在 `_workerMain` 作用域（或顶层 lazy per-isolate 静态），`_doRequest` 签名加 client 参数，**删掉 per-request new/close**。注意：
- per-request 的 `connectTimeoutMs` 语义降级为 client 级 5s（请求级总超时已有外层 `timeout()` 兜底，语义不变）；
- dart:io 对被服务端关闭的 keep-alive 连接会自动重建，无需处理；
- **不影响引擎隔离**：client 是 worker isolate 内对象，不跨 isolate。

**验证**：新单测：同 host 连续两次请求，第二次耗时显著低于首次（或用 `HttpOverrides`/本地 HttpServer 计连接数：本地 server 断言只 accept 一次 TCP 连接）；真机百忙无果翻页耗时对比（[qjs] http 日志已带 ms 计时，host_api.dart 的 logger）。
**回退**：git revert（一个独立 commit）。

---

### W7 适配包 bytecode 预编译缓存

**问题**：dr2 拦截后主模块 = 本地文件（`js_cache/qjs_bundled/drpy2/drpy2.min.js`），每次 spawn 全量解析编译 ~210KB 依赖树（drpy2.min.js 113KB + jinja 22KB + 模板 20KB + htmlParser 14KB + jsonpathplus 33KB + url_join 7KB）。现有 `.bb` 机制只对 cheerio.min.js/crypto-js.js 文件名触发保存，且 `_CacheModuleSource.loadBytecode` 对非 http 路径 `return null`。

**改动**：
1. `_CacheModuleSource.loadBytecode`（qjs_worker.dart）放开本地路径限制（`_cachePath` 对本地路径已返回原路径，`.bb` 落同目录/缓存目录均可写）。
2. `TvBoxModuleLoader.getModuleBytecode`（tvbox_core js_spider.dart）保存条件从「文件名含 cheerio.min.js/crypto-js.js」放宽为**全部模块成功编译即保存**（体积小，量少）。
3. **版本指纹（硬性要求）**：quickjs bytecode 无跨版本兼容保证，so/插件升级后旧 `.bb` 反序列化可能 **native 崩溃**（不是 Dart 异常，try-catch 救不了）。因此：
   - `QjsWorkerConfig` 增加 `libVersion` 字段（UI 侧从 QjsPluginManager 的 pluginVersion 填充，桌面填 "dll"）；
   - `.bb` 缓存路径键入版本：`$cachePath.bb.$libVersion`（或目录 `bb/$libVersion/<sha>.bb`）；
   - 适配包内容也参与指纹：对 `qjs_bundled` 树用 W1 的联合指纹拼进键。
4. **共享与隔离的边界**：`.bb` 是只读编译产物，允许跨源共享（建议放 `js_cache/_bb_cache/<libVersion>/<内容hash>.bb`）；**引擎/globalThis/local 存储严禁共享**（见 W8）。预编译时机：首次某源 spawn 命中编译后自然写入即可，不做启动预热（YAGNI）。

**验证**：单测（建引擎→编译→存→新引擎从 `.bb` 载入→执行结果一致）；真机切源冷启动日志计时（spawn→init 完成的耗时，改动前后对比，预期百 ms 级改善）。
**回退**：git revert；版本指纹保证缓存失效路径安全。

---

### W8 引擎上下文隔离（固化条款，无代码改动或仅注释）

**现状已满足**：每源独立 worker isolate + 独立 QuickjsEngine + 独立 cacheDir（local 存储也 per source）。**固化纪律**（写入相关类头注释 + 本文档）：
1. 任何优化**不得**共享引擎实例、globalThis、KeyValueStore；
2. 允许共享的只有：只读编译产物（W7 的 `.bb`）、so 本体；
3. maxIdle=1 与 spawn 前互斥杀是 so 桥 trampoline 全局单注册的硬约束，**本方案不触碰**；放宽的前提是 so 桥支持 per-runtime 回调注册（QJS-PLUGIN-DESIGN 附录待办，属 so 层改造）。

---

### W10 本地 dr2 规则源链路（百忙无果[官] 本地跑通的前置，在 W4 后、W6 前实施）

**问题**（两个缺口，缺一不可）：
1. **引擎 `request()` 无 file:// 分支**：`init(ext)` 明明有 `ext.startsWith("file://")` 的本地文件分支（drpy2.min.js 2719 行），但拉取文本的 `request()` 最终调宿主 `req` → `DartSyncHttpClient` → dart:io HttpClient **不支持 file scheme** → 本地规则文件永远拉不到。
2. **`spider/dr2/` 目录是孤儿**：导入路由把 `var rule` 特征文件落到 `/sdcard/dsplayer/spider/dr2/`（`ImportGateActivity.kt:37,219`），但 Dart 侧**没有任何该目录的扫描器/装配器**——文件进了就永远不进源列表。

**改动**：
1. **file:// 桥接**（`packages/tvbox_native/lib/src/http/dart_sync_http.dart` 或 `packages/tvbox_core/lib/src/host/host_api.dart`，二选一取更靠宿主的层——推荐 `JsHostApi._http` 入口处分流，改动最小）：
   - url 以 `file://` 开头时走本地文件读取：剥 scheme 得绝对路径（`file:///storage/...` → `/storage/...`），`File(path).readAsBytesSync()` 包成 `SyncHttpResponse(status: 200, content: 按 buffer 模式解码)`；文件不存在 → status 404 空内容（对齐 Connect.error 语义，不抛）。
   - 查询串处理注意：ext 形如 `file:///sdcard/.../百忙无果[官].js`（引擎 `init` 已自行 `ext.split("?")[0]` 剥 query，宿主侧同样容忍尾随 `?...`）。
   - 同步实现合规性：`_http` 在 worker isolate 的 FFI 栈内被调，`readAsBytesSync` 阻塞当前 isolate 线程可接受（本地文件毫秒级）。
2. **spider/dr2 扫描装配器**（新文件 `lib/services/qjs_plugin/dr2_source_store.dart`，形态仿 `qjs_source_store.dart`）：
   - 扫描 `/storage/emulated/0/dsplayer/spider/dr2/` 的 `.js` 文件（排除 `_lib.` 前缀）；
   - **装配规则**：`T4Site(key: 'drpy2_<文件名>', name: '<文件名>(dr2)', api: <drpy2 引擎标识>, ext: 'file://<文件绝对路径>', sourceType: 'qjs-online')`——api 的取值两选一（实施时定并写注释）：
     a. **本地适配包路径**（`QjsPluginManager.ensureBundledDrpy2()` 的落盘路径）——离线可用、不依赖在线引擎站，**推荐**；注意 `useNativeModuleEval` 通路的拦截判定在 `_spawn` 里是 `api.startsWith('http') && api.contains('drpy2')`——本地路径不触发拦截，直接就是适配包本身，无需拦截，行为等价；
     b. 在线引擎 URL（`site.api` 含 drpy2 触发现有拦截）——退路。
   - ext 需带 `file://` 前缀（引擎 init 的 is_file 分支按此识别）；
   - `sourceType` 用 `qjs-online`（`isQjs` 覆盖 t4_client 路由，且 pool `_spawn` 的 api 为本地适配包路径时正常走 worker）——**实施时验证 `t4_client` 对 `isQjs` 源的 api 处理无 http 假设**（grep 核对，若有 `api.startsWith('http')` 类假设则放宽）；
   - key 前缀 `drpy2_` 与 `site_picker_sheet.dart matchSiteFamilyTag` 的 `'dr2'` tag 匹配规则（`key.startsWith('drpy2')`）对齐，自动归入 dr2 源家族筛选；
   - 挂进 `SiteController` 的扫描入口（与 qjs_source_store 同位置，site_service.dart 里 grep `QjsSourceStore.scanLocalSites` 照抄装配点）。
3. **init 的 ext 透传链核对**：pool `_spawn` 把 `site.ext` 原样透传给 worker `runner.init(ext:)` → `JsSpider.init` → `_call('init', [ext])` → 引擎 `init(ext)`——file:// 字符串原样到达引擎 ✓（只读核对，预期无改动）。

**验证**：
- 单测：file:// 响应构造（存在/不存在/带 query 三态）；
- 真机：`adb push packages/test/百忙无果[官].js /sdcard/dsplayer/spider/dr2/` → 重进源列表出现「百忙无果[官](dr2)」→ 走 §W9 全接口验收。

**回退**：扫描器与 file 桥接独立 commit，可分别 revert。

---

### W9 真机验收 SOP（收尾，全项完成后执行）

准备：
```bash
# 设备（优先级铁律：数据线 > 无线 > 雷电）
adb connect 192.0.2.20:37649
adb devices

# 部署：改了 assets/packages/lib → debug 包全量重装（热重载不更新 assets）
# dev.ps1 run（会话式）或 flutter build apk --debug + adb install -r

# 百忙无果[官]（dr2 规则源）上机——W10 扫描器消费 spider/dr2/
adb -s <serial> push "packages/test/百忙无果[官].js" /sdcard/dsplayer/spider/dr2/

# 央视频本地源三文件上机（_lib. 前缀不成源，与央视频.js 同目录）
adb -s <serial> push packages/test/央视频.js  /storage/emulated/0/dsplayer/spider/js/
adb -s <serial> push packages/test/_lib.cntvParse.js /storage/emulated/0/dsplayer/spider/js/
adb -s <serial> push packages/test/_lib.cctv.worker.new.js /storage/emulated/0/dsplayer/spider/js/
```

百忙无果[官]（dr2 规则源，经 W10 扫描器入列表；源文件 = `packages/test/百忙无果[官].js`）：
1. 点播 tab → 源列表出现「百忙无果[官](dr2)」（dr2 家族 tag 可筛）→ 切源 → **home** 出 7 分类（电视剧/电影/综艺/动漫/纪录片/教育/少儿）+ 各分类筛选条件正常（filter 的 gzip 解压链路，so zlib）+ 影片列表出真实数据；
2. 任一分类 → 列表翻页正常（一级 `json:data.hitDocs` 链路）；
3. 任一影片 → **detail**：影片信息（名称/封面/导演演员/简介）+ 播放列表（mgtv 正片集数，分页 fetch 生效——`window.location` 重定向跟进 + pdfh 解析链路）；
4. **search**：任一关键词搜索——**引擎执行无异常即通过**（v2 接口可能无数据，源站问题不算适配失败，用户拍板豁免；worker.log 无未捕获异常/中毒标记）；
5. **play（硬断言）**：任一集数点播放 → DetailController 拿到 playerContent 结果 → **返回 JSON 必含 `"jx":1`**（`tellIsJx` 对 mgtv.com 正版域名的判定链路；dump 状态或 logcat `[qjs:site]` 侧 play 结果日志核对）。播放后续解析流程**不测**（用户豁免）。

央视频（dr2 本地 js 源，wasm）：
1. 源列表出现「央视频(JS)」→ 分类出频道；
2. 播放任一频道 → **出画面**（wasm TS 解密链路通）；worker.log 见 `[GTRACE] sync instance ok`；
3. 画面持续 ≥30s 无花屏/黑屏（解密正确性）。

诊断与日志：
```bash
adb -s <serial> shell am broadcast -a com.dsplayer.DEBUG --es action dump    # 状态转储 → logcat [DSDEBUG]
adb -s <serial> logcat -d | grep -E "\[qjs:|\[qw\]|__sp_poison__|GTRACE|dr2" # worker 侧
# worker.log 落盘兜底：<appSupport>/js_cache/<siteKey>/worker.log
adb -s <serial> shell run-as com.dsplayer.ds_player.debug ls files/... # 或 cat 全路径
```

回归：多源（百忙无果 ↔ 央视频 ↔ 任一 exo 在线源）来回切 10 轮无闪退；`flutter analyze --no-pub` / `flutter test --no-pub` 全绿。

交付物：本文档勾选实施记录 + 各工作项独立 commit + CLAUDE.md「已知坑」区回填新实锤（若有）。

## 二·五、实施记录（2026-09-14 真机验收完成，勿重做）

全部工作项已实施并真机验收通过（Redmi K60U，debug 包 + plugin_qjs 1.0.0）：

| 项 | 状态 | 验收结果 |
|---|---|---|
| W1 同步治理 | ✅ | 9 文件两侧一致守卫（含 json5.umd.js）；marker 指纹化 |
| W2 解黑名单 | ✅ | _GuardedModuleLoader/_depLoadExpr 桩全删，crypto-d2/jsencrypt-d2 正常求值 |
| W3 绑定清理 | ✅ | 见下方「strict eval 实锤」——删绑定 + drpy2.min.js 顶部词法绑定方案 |
| W4 pako/JSON5 | ✅ | worker 预置全局（pako→so zlib）+ UMD JSON5 入适配包 + loader preset 桩 |
| W5 央视频 wasm | ✅ | 同步实例化版 worker.new.js + memoryLimitMb 256 → **真机出画面** |
| W6 HttpClient 复用 | ✅ | worker isolate 级共享 client（keep-alive） |
| W7 bytecode 缓存 | ✅ | 全模块 .bb + so 版本指纹键（模拟器 spawn 从 40s 级显著回落） |
| W10 本地 dr2 链路 | ✅ | file:// 桥接 + Dr2SourceStore 扫描（真机「百忙无果[官](dr2)」入列表） |
| W6' callTimeout | ✅ | 30s→60s（模拟器转译 spawn 40s+ 的必要余量，真机无感） |

验收硬断言全过：
- 百忙无果[官]：home vodList=80 classes=7、detail lines=1 error 空、play 返回
  `{"parse":1,"url":"...mgtv.com...","flag":"mgtv","jx":1}`（硬断言 ✓）、搜索引擎无异常（豁免）
- 央视频：home 50 部 / detail 30 集 / play **wasm 解密 TS 分段持续下载、出画面**（CCTV-8 在播截图）
- 3 轮冷启动双源交替压测无失败

**实施中发现的新实锤（重要，勿回退）**：

1. **strict eval 裸赋值**（W3 修正案）：drpy2 规则钩子经直接 eval 在 module
   （强制 strict）内执行，`pdfh = jsp.pdfh` 等裸名赋值要求**作用域链上的词法
   绑定**——globalThis 属性不算（typeof 能查到、赋值却抛 ReferenceError），
   包装器 catch 静默吞掉表现为「获取详情失败」无任何报错。修法 =
   drpy2.min.js 顶部 `const _hookJsoup = new Jsoup(''); var pdfh = _hookJsoup.pdfh.bind(_hookJsoup), ...`。
   **勿把绑定挂回 globalThis**：quickjs-ng module 里 `var pdfh` 声明会与
   globalThis 既有属性冲突（"invalid redefinition of global identifier"，
   真机实锤）。
2. **__w_* 包装器 catch 已加 console.error 日志**（js_spider 两处）：drpy2
   钩子异常不再静默，worker.log/logcat 可见 `[sp-wrap] <method> failed: <msg>`。
3. **isolate 线程迁移 × quickjs 栈检查基线（重大，解释历史怪象）**：
   quickjs 的栈检查基线 stack_top 在引擎创建线程记录，Dart isolate 会迁移
   OS 线程——跨线程栈地址差随机超过许可线 → **假 stack overflow**（调用瞬间
   爆、函数体一行未执行、日志无痕）。64MB 偶发、1MB 必发、512MB 实测 3 轮
   冷启动双源压测零误触（qjs_worker.dart stackSize: 512MB，注释详述）。
   9月12日「drpy2 深递归提 64MB」实为误诊同一根因；历史「drpy2 源随机
   stack overflow」怪象同源。**勿改回 64MB/1MB**。
4. **json5.umd.js 的分发路径**：worker 侧从 drpy2.min.js 同目录找（qjs_bundled
   解压目录 ✓ / qjs-local 源目录会「缺失」跳过——qjs-local 不依赖 JSON5 无碍）。
5. **模拟器可用但慢**：x86_64 转译 arm64 so 的 spawn+init 40s+（60s 超时窗口
   内能完成），验收以真机为准。

## 二·七、dr3 双标杆源修复（2026-09-15 真机完成，勿回退）

dr3 标杆源 = `tool/drpy3_benchmarks/` 的 百忙无果1.js + 央视频-dr3.js（drpy3 声明式）。
真机（K60U + plugin_fjs）验收：

- **百忙无果(D3)**：home 80/7、detail 101 集（`all()` 并发分页）、播放器出 mgtv 画面。
  **jx 断言**：fjs 引擎对无 play 钩子源返回 `{parse:1, jx:0, url: mgtv 详情页}`——
  修复 = **PlayResolver 正版页升级 jx**（`play_resolver.dart` parse==1 分支：url 非
  媒体后缀（_mediaSuffixRe）且 OfficialPlatforms.matchFlag 命中 → 升级走 jx 解析器池，
  对齐 drpy2 引擎 tellIsJx 语义；drpy2 已标 jx:1 的在其之前分流不受影响）。
- **央视频-dr3(D3)**：从「播放器报错」修到「持续出画面」（wasm 解密 TS 代理流出）。
  三个实锤：
  1. **UpdatePlayer 状态机回归**：移植版把 UpdatePlayer 外提到 NAL 循环外只调一次
     （注释称省耗时）——_CNTV_UpdatePlayer 是有状态推进的状态机，每 NAL 的 vmpTag
     都不同，外提 = 除首 NAL 外全部用错密钥流选择器 → **全屏花屏**。已移回循环内；
     解密加速不能动它，只能走 wasm 引擎/流式优化。
  2. **wasm 构建统一**：`_lib.cctv.worker.new.js` 存在两个不同构建——drpy3
     benchmarks 旧构建（2993517/7aed911d）与 dr2 验证成功的新构建（2997806/47ffdfba，
     含同步实例化补丁 + noInitialRun + GTRACE）。**dr3 与 dr2 统一用 47ffdfba**
     （tool/drpy3_benchmarks 已同步覆盖）。部署注意：`spider/dr3/` 必须带齐
     源 js + `_lib.cctv.worker.new.js`（wasm 胶水经 loadAsset 按源目录相对路径
     `./_lib.cctv.worker.new.js` 读取，**缺失即「CNTV wasm 运行时就绪超时」**）。
  3. **gateway drpy3 proxy 段解密缓存 + inflight 去重**（local_gateway.dart）：
     wasm 解密 25-50s/段（fjs wasm 解释执行天花板）而播放器读超时 ~5s，重试各自
     从头解密会引擎队列堆积 + CPU 空烧；缓存命中后重试零成本。
- **遗留（fjs 引擎性能天花板，非适配缺陷）**：解密 25-50s/段 vs 播放 10s/段，
  起播后追不上进度会周期性缓冲；画面底部偶发绿纹（段边界截断残留）。根治 =
  解密下沉 Dart/Rust 或 fjs wasm 流式优化（AGENTS.md drpy3 已知待办）。
- **诊断通道**：fjs 引擎 wasm 装载后 console 桥失效（已知缺陷）——源内诊断数据
  用 proxy 返回 headers 的 **X-Timing 键**带出（gateway 日志自动打印该键）。

## 二·八、dr3 vs dr2 性能差距根因（2026-09-15 分析，补丁待真机验证）

**现象**：dr3 百忙无果进详情页明显慢于 dr2 源。根因按影响排序：

1. **HTML 解析器差 10-100 倍（主因）**：dr2 魔改 so 的 cheerio = **Lexbor（C 实现）**；
   dr3 fjs bundle 的 cheerio 是 **browser 构建，默认 `_useHtmlParser2: false` → 走
   parse5（纯 JS 的 WHATWG 解析器，最慢的一档）**。百忙无果 detail 要对几百 KB 的
   mgtv HTML 做 1 次 load + 约 10 次 pdfh 选择器查询——dr2 在 C 层完成（几十 ms），
   dr3 在 quickjs-ng 解释器里跑 parse5（秒级到十秒级）。
   **补丁（已打）**：`<drpy3>/hosts/fjs/assets/drpy3-fjs.bundle.js` 的
   `defaultOpts2._useHtmlParser2: false → true`——切到 **htmlparser2**（纯 JS 里
   最快，比 parse5 快 5-10 倍；drpy 选择器场景完全够用）。该文件经
   pubspec_overrides 的 path override（<drpy3>）持久生效；重打 bundle
   时需重打此补丁（cheerio browser 构建的 defaultOpts 在 node_modules 闭包里，
   只能 patch 产物）。
2. **req 桥序列化（次因）**：dr3 每次 HTTP = JS→Rust(frb)→Dart→网络→Dart→Rust→JS，
   几百 KB HTML 过 frb 序列化多轮拷贝；dr2 是 FFI 共享内存握手。属 fjs 包层，
   宿主侧已无可做。
3. **异步任务泵**：dr3 的 async/await 挂起/恢复走 Rust 调度，每次钩子调用比
   dr2 的同步包装器多固定开销。

**验证方式**：真机 A/B（补丁前后进同一详情页耗时）；模拟器不可用（x86_64 转译
跑 fjs 太慢，掩盖一切差异）。

## 三、风险矩阵

| 风险 | 概率 | 缓解 |
|---|---|---|
| W2 黑名单移除后真机仍卡死 | 中 | 两通路矩阵复测定位；poisonMarker 强杀链路已有兜底；黑名单 commit 独立可 revert；Plan B= CryptoJS shim（仅走到才做） |
| W7 旧 .bb 跨 so 版本反序列化 native 崩 | 高（若不做指纹） | 版本指纹进缓存键，硬性要求，测试覆盖 |
| W5 wasm 内存 OOM（256MB 不够） | 中 | 真机实测调 512（fjs 先例）；worker.log 有分配报错 |
| W3 删绑定后个别源依赖全局 pdfh | 低 | eval 装配机制已覆盖全部已知路径（无 new Function/间接 eval）；个案再按「bind 到实例」补 |
| assets 与 test/lib 再漂移 | 高（历史惯犯） | W1 的 sync 脚本 + 一致性单测 + marker 指纹化 |
| W10 file:// 桥接被引擎二次包装（ext 尾随 query/中文文件名/`[官]` 括号路径） | 中 | 响应构造覆盖 存在/缺失/带query 三态单测；真机用「百忙无果[官].js」原文件名验收（路径含中文+方括号就是测试点） |
| W10 本地适配包路径作 api 撞 t4_client/pool 的 http 假设 | 中 | W10 改动点 2 已注明实施时 grep 核对 `isQjs` 链路；有假设则放宽判断而非绕路 |
| 桌面 dll 求值通路与真机不一致导致误判 | 中 | 桌面测试只做算子对拍，**通路/稳定性结论一律以真机为准** |

## 四、明确不做（防过度发挥）

- 不碰 trampoline 单实例约束 / maxIdle=1 / 互斥杀（so 层）；
- 不做 CryptoJS shim（除非 W2 走到 Plan B）；
- 不动 fjs/drpy3 侧（`lib/services/drpy3/`、plugin_fjs）；
- 不动 ext 透传与「api 含 drpy2」拦截路由；
- 不为桌面加任何 `isDesktop` 分支（桌面冻结条款）；
- 不升级 Flutter/不新增 pub 依赖（JSON5 走源码文件，不走 pub）。
