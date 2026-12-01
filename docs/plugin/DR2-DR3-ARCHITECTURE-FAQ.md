# DR2/DR3 架构与链路 FAQ

> ⚠️ **本文部分过时（2026-09-27）**：drpy3 已换核 qjs_ultra——「双 so / fjs
> Rust 执行器」相关问答（〇速览表 dr3 列、spawn 对比中的 fjs 部分）以
> **DR3-QJS-ULTRA-MIGRATION.md** §二 为准；dr2 侧（worker isolate/同步模型）仍然有效。
> 查阅文档：遇到 dr2/dr3「为什么这样跑/为什么慢/为什么报错」先查本文，再查
> docs/plugin/DR2-OPT-DESIGN.md（优化与实施记录）、docs/reference/quickjs-android-api-docs.html（so 能力）。
> 本文是概念与链路解释，不含待办。

## 〇、一页速览

| | dr2（QJS） | dr3（fjs） |
|---|---|---|
| so | `libquickjs_bridge.so`（魔改 QuickJS，C），插件_qjs | `libfjs.so`（quickjs-ng 执行器，Rust），插件_fjs |
| 加载方式 | dart:ffi `DynamicLibrary.open` 跨包 dlopen | flutter_rust_bridge 加载器跨包 dlopen |
| 执行位置 | **独立 worker isolate**（`Isolate.spawn`） | Rust 线程（引擎全 app 单例，**无 spawn**） |
| 源写法 | drpy2 规则（`var rule`）/cat 型 js | drpy3 声明式（`export default {meta, rule}`） |
| JS `req()` | 同步阻塞（worker isolate 承受阻塞） | `await req()` 异步桥 |
| 宿主函数回调 | 同步 FFI trampoline（JS 栈内） | 异步桥消息（bridge_call → Dart handlers） |
| 多源管理 | Dart 池（QjsRunnerPool，maxIdle=1 硬约束） | fjs 引擎内 LRU（Rust 侧） |
| HTML 解析 | so 内置 cheerio = **Lexbor（C）** | bundle 内 cheerio = parse5/htmlparser2（纯 JS） |
| 源装载 | pool spawn 时：求值引擎+源 → 级联 init(ext) | 首方法调用时：loadSource → init 钩子（`_loaded` 标记去重） |
| 本地源目录 | `/sdcard/dsplayer/spider/js/`（qjs）、`spider/dr2/`（dr2 规则源） | `/sdcard/dsplayer/spider/dr3/` |

## 一、spawn 是什么

Flutter 应用只有一个 **UI isolate**（独立内存堆 + 事件循环的执行单元，不是线程）。
`Isolate.spawn(entry, msg)` 创建新的 isolate：独立堆、独立事件循环，isolate 间
**不共享内存**，只能靠 SendPort 传可序列化消息；底层由 Dart VM 调度 OS 线程
（**会迁移线程**——dr2 假爆栈的根因，见 §七）。

dr2 必须 spawn 的原因：JS 源里的 `req()` 是**同步 HTTP**（阻塞直到返回），跑在
UI isolate 会冻结界面。所以 dr2 的执行模型是：

```
UI isolate ──SendPort:"调 home()"──→ worker isolate（同步执行 JS，req 阻塞无所谓）
           ←──SendPort: JSON 结果──
```

dr3 **不需要 spawn**：fjs 的 Dart 接口是 frb 生成的 async 函数，JS 在 Rust 侧
独立线程执行，`await` 期间 UI isolate 正常转。代价是每次数据过桥要序列化。

## 二、dr2 完整链路（Flutter 怎么执行魔改 so）

```
UI isolate：点播页 → T4Client → site.isQjs → QjsSpiderClient → QjsRunnerPool
   │ QjsRunnerPool._ensure：按 siteKey 复用/创建 entry；spawn + 发协议 init 消息
   ▼
worker isolate（qjs_worker.dart qjsWorkerMain）：
   1. QuickjsEngine.createWith(cfg)
      └─ QjsBridge.open(libPath) → DynamicLibrary.open("libquickjs_bridge.so")
   2. JsHostApi.install() → 注册 req/local/getProxy/js2Proxy/pdfh… 宿主函数
   3. evaluateModule(drpy2.min.js + 依赖树) → 源函数对象挂 globalThis
   ▼ dart:ffi（同进程直调，JS 源码字符串进 native 内存）
C 层（libquickjs_bridge.so）：
   qjs_new_runtime / qjs_eval / qjs_call …（QuickJS C 解释器 + 桥 trampoline）
   内置 C 全局：cheerio(Lexbor) / WebAssembly / Buffer / crypto / zlib /
   TextDecoder(GBK) / URL / fs / SQLite（docs/reference/quickjs-android-api-docs.html §23）
```

**双向通信**（理解 dr2 一切怪象的钥匙）：
- 正向 Dart→JS：`callFunction('__w_home', args)`，FFI 进 C 解释器跑 JS；
- 反向 JS→Dart：JS 调 `req()`/`pdfh()` 时命中 so 里的宿主函数桩（trampoline），
  **同步回调**进 Dart（真正发 HTTP / 读存储），返回值写回 C 栈，JS 继续跑。
- trampoline 是 so 的**全局单点注册**（setCallbacks 静态）→ 两个引擎实例并存时
  回调错路由 → SIGABRT。这就是 `maxIdle=1`、切源前互斥杀全部 worker 的由来。

**pdfh 的来源**：drpy2.min.js 顶部（vercode 判定前）`const _jsoup = new Jsoup('')`
+ `var pdfh/pdfa/pd/pdfl = defaultParser.*.bind(defaultParser)`——Jsoup 类来自
htmlParser.js（drpy 选择器语义适配层），DOM 解析全走 so 的 cheerio（C）。
`var` 词法绑定是 strict module eval 下源规则钩子 `pdfh = jsp.pdfh` 裸赋值的前提。

## 三、dr3 完整链路

```
UI isolate：点播页 → T4Client → Drpy3SpiderClient
   │ Drpy3Service.call(key, 'detail', [...])   ← await
   ▼ flutter_rust_bridge（frb）异步接口
Rust 层（libfjs.so）：
   fjs 执行器 = quickjs-ng 引擎 + 多源实例管理（LRU/水位）+ 任务泵 + 桥
   引擎全 app 单例；bundle（drpy3-fjs.bundle.js）在引擎内求值，
   提供 ctx.lib.net / ctx.lib.parse / ctx.lib.wasm 等库
   ▼ 桥回调（异步消息 bridge_call，不是同步 FFI）
Dart handlers（Drpy3IoHandlers/_ServiceHandlers，drpy3_service.dart）：
   req() → dart:io HttpClient；loadAsset() → 源目录胶水/wasm；
   getProxy() → LocalGatewayPort；store 快照 → setting box
```

要点：
- **无 spawn、无 worker isolate**：frb 接口是 async，JS 在 Rust 线程跑，
  UI isolate 不受阻塞（dr3 卡死时 dump 广播仍响应的原因）；
- **多源实例在 Rust 内管理**（LRU/水位），Dart 侧只有「最近活跃源 key」近似上下文；
- **宿主函数是异步契约**：`await req(...)`，桥回调也 await——JS 阻塞不传染 Dart，
  但每步过任务泵 + 序列化（性能代价，见 §六）。

## 四、init 的生命周期保证（每源一次，后续复用）

### dr2：init 跟 worker 生命周期走

`spider_runner.dart` worker 协议：

```dart
case 'init':   // ← 只在 spawn 后由 pool 发一次
  spider = factory(key, api, ext, config)  // 建引擎 + 宿主 API + 求值源
      ..init(ext);                         // 级联调 JS init 钩子（rule 装载）
  break;
case 'homeContent':
  answer(spider?.homeContent(...));        // 后续页面直接调方法
```

保证链：UI 侧 `QjsRunnerPool._ensure`（entry 复用，starting future 并发去重）
→ worker init 命令一次性完成「建引擎+求值源+init(ext)」→ 后续 home/detail/play
是**同一引擎闭包内的函数调用**，天然继承 init 设置的 `rule`/`fetch_params`/`MY_URL`。

**init 重跑的唯一场景**（语义上必须重跑）：worker 被杀——调用超时、栈溢出中毒、
切源互斥杀、空闲 10 分钟逐出、进程重启。引擎死了 JS 状态就没了，新 spawn 必然
重新 init 重建 rule。真机日志特征：每次 worker 重建一对 `init_test_start/end`，
期间几十次业务调用不再出现。

### dr3：进程内标记 + 引擎实例注册

`Drpy3SpiderClient._ensureLoaded`（每个六方法入口）：

```dart
static final _loaded = <String>{};
if (_loaded.contains(site.key)) return;    // 后续页面直接跳过
await Drpy3Service.loadSource(code, key);  // fjs 引擎内注册源实例
await Drpy3Service.call(key, 'init', ['']); // init 钩子（失败不阻断）
_loaded.add(key);
```

`rule`/`ctx` 状态活在 fjs 引擎（Rust 侧）的源实例里，持续有效。热更 =
`invalidate(key)` 清标记 → 下次重装载+init。

**不对称点**：dr2 的复用条件是「引擎存活」（状态与引擎同生共死，永不错位）；
dr3 的复用条件是「Dart 进程 Set 标记」，而 JS 实例受 fjs LRU/水位治理——
理论上存在「Dart 认为已装载、Rust 侧实例已逐出」的错位窗口（store 快照
storeImport/storeExport 兜底）。dr3 源长时间跑行为突然像未初始化，优先查这条。

## 五、本地代理路由与 getProxy 注入

### 5.1 路由演进（2026-09-15 拍板：收敛短路由，旧形态删除不兼容）

旧形态（已废弃，双 proxy 叠加观感差、siteKey 编码路径长）：

```
/proxy/<siteKey编码>/proxy?do=js&url=<enc>     路径代理
/proxy?do=js&siteKey=<enc>&url=<enc>           参数代理
```

新形态（唯一，2026-09-15 二稿——用户拍板 siteKey 明文保留，放弃 hash8 短 id）：

```
http://127.0.0.1:9978/api/<siteKey编码>/proxy?do=js&url=<enc>
```

设计要点：
- **两个 proxy 的历史成因**：第一个 proxy 是网关路由前缀（承载 siteKey 路由），
  第二个是 TVBox 生态的拼接锚点（源代码写死 `getProxyUrl() + '&url=' + enc(x)`，
  base 必须以 query 起始结尾）。新形态把路由前缀 `/proxy/` 改为 **`/api/`**——
  只剩尾段一个 `proxy`（生态锚点），语义清晰：`/api/<源>/proxy` = 「调 <源> 的
  代理 API」。
- **siteKey 明文保留在路径**（编码后）：可读——诊断弹窗/日志一眼定位源；
  网关解析零改动（`segs.first == 'api'` → `siteKey = segs[1]`，与现状同构）。
- **三引擎统一路由形态（2026-09-15 用户拍板终稿）**：
  `/api/<siteKey>/proxy?do=<引擎>&siteKey=<key>`——do 引擎标识 + siteKey 源 key
  **完整成对**，py/drpy3 补齐与 qjs 同构（envFor →
  `.../proxy?do=py&siteKey=<key>&extend=<ext>`，qjs getProxy →
  `.../proxy?do=js&siteKey=<key>`，fjs getProxy → `.../proxy?do=drpy3&siteKey=<key>`；
  qjs js2Proxy 源传 siteKey 为空时回落宿主真 key）。网关只看 `/api/<key>` 前两段，尾段有无
  proxy 均可路由；统一的价值在「一个格式心智」而非网关行为。影图系源的写死
  模板（`/proxy?do=py&siteKey=`）属源的错误用法，**改源适配，框架零兼容**
  （CLAUDE.md 框架发展原则）。
  曾评估 hash8 短 id：URL 更短但完全不可读 + 需反查遍历，负优化，弃。
- **siteKey 必须百分号编码**：中文 key 未编码会让网关 Uri 抛 FormatException
  （真机实锤）；`proxyBaseFor` 的 `Uri.encodeComponent` 保留。
- **js2Proxy 的 `&siteKey=` query 字段保留**——它是源生态的自识别字段（透传），
  网关路由靠路径 siteKey。
- **py 侧 siteKey query 兼容（2026-09-15 补，真机实测源拼空 siteKey 后补）**：
  影图系 py 源从注入地址 `split('siteKey=')` 提取后写死影图壳模板
  （`http://127.0.0.1:<port>/proxy?do=py&siteKey=<key>&url=...`）自拼代理——
  注入不提供 query siteKey 则提取置空成死链。对策两件：envFor 的 proxyUrl
  追加 `&siteKey=<编码>`（提取兼容字段）；网关 `_handleProxy` 恢复 query
  兜底（**仅路径段缺失且 query 非空**——路径段优先，源追加的透传字段如
  哔哩哔哩.py 的 hipy_py_哔哩哔哩 永不覆盖真 key；空值快速失败）。
- **旧 URL 不做兼容**（用户拍板 2026-09-15）：上线此变更需清空播放历史/收藏中
  含 `/proxy/` 的地址（重新 play 即重新生成）。

### 5.2 getProxy 注入链路（真注入，两侧都有）

**dr2**（`host_api.dart` install）：

```
engine.registerFunction('getProxy', _getProxy)   // 对齐原版 Global.getProxy
  └─ 'http://127.0.0.1:<port>/p/<sid>?do=js'
     proxyBase = pool._spawn → QjsPluginManager.proxyBaseFor(siteKey)
```

`js2Proxy` 同款 base + `&from=catvod&siteType=&siteKey=&header=&url=`（参数序
对齐原版；siteKey 字段是生态自识别透传，非路由依据）。

**dr3**（桥回调式）：`Drpy3BridgeHandlers.getProxy` →
`http://127.0.0.1:<port>/p/<sid>?do=drpy3`。

**py**：envFor 注入的 proxyUrl 同款 base（统一约定见
docs/infra/PY-QJS-DR3-PROXY-INJECTION-AUDIT.md，H1-H6 硬编码已清零，注入跟随）。

### 5.3 实施清单（✅ 2026-09-15 已完成，真机回归全过）

1. `local_gateway.dart`：`/proxy/` 分支（路径/参数两形态）替换为
   `/api/<siteKey>/` 分支（`segs.first == 'api'` → `siteKey = segs[1]`，
   解析逻辑与现状同构），查无此源 404；
2. `qjs_plugin_manager.proxyBaseFor`：产出改
   `http://127.0.0.1:<port>/api/<encoded siteKey>/`；
3. dr3 `_ServiceHandlers.getProxy` / `LocalGatewayPort.proxyBase`：同改；
4. py envFor 的 proxyUrl 产出：同改；
5. 回归矩阵：dr2 央视频 wasm 段、dr3 央视频 wasm 段、py 源代理各验一段；
   旧 `/proxy/` URL 确认 404；清空播放历史/收藏（含旧地址）。

## 六、为什么 dr3 比 dr2 慢（parse5 vs Lexbor）

| 层 | dr2 | dr3 | 差距 |
|---|---|---|---|
| HTML 解析 | cheerio→**Lexbor（C）** | cheerio browser→**parse5（纯 JS）** | 10-100 倍（主因） |
| HTTP 桥 | FFI 共享内存直通 | JS→Rust(frb)→Dart 多轮序列化 | 每请求 ms 级 |
| JS 引擎 | QuickJS（魔改） | quickjs-ng | 同量级 |

**已打补丁**（2026-09-15）：`<drpy3>/hosts/fjs/assets/drpy3-fjs.bundle.js`
的 `defaultOpts2._useHtmlParser2: false → true`——切到 htmlparser2（纯 JS 里最快，
比 parse5 快 5-10 倍）。该文件经 pubspec_overrides 的 path override（本地
<drpy3>）持久生效；**重打 bundle 时需重打此补丁**（defaultOpts 在
node_modules 闭包里，只能 patch 产物）。
注意：DsPlayer 实际加载的是**本体资产覆盖版** `assets/drpy3/drpy3-fjs.bundle.js`
（H2 审计机制），两份都要保持补丁。残留差距 = Lexbor(C) vs htmlparser2(JS) +
frb 序列化，属引擎层。

## 七、常见现象 → 架构根因速查

| 现象 | 根因 | 出处 |
|---|---|---|
| dr2 切源闪退 SIGABRT | so 桥 trampoline 全局单注册，跨 isolate 回调错路由 | QJS-PLUGIN-DESIGN |
| dr2 随机 stack overflow（函数体一行未执行） | isolate 迁移 OS 线程 × quickjs 栈检查基线（stackSize 512MB） | DR2-OPT-DESIGN §二·五 |
| dr2 源钩子全挂但无报错 | strict eval 裸赋值 ReferenceError 被 `__w_*` 包装器吞 | 同上（包装器已加 [sp-wrap] 日志） |
| dr3 播放器报「wasm 运行时就绪超时」 | spider/dr3/ 缺 `_lib.cctv.worker.new.js`（loadAsset 按源目录相对路径读） | DR2-OPT-DESIGN §二·七 |
| dr3 央视频全屏花屏 | 移植版 UpdatePlayer 被外提（有状态状态机，每 NAL vmpTag 不同） | 同上（已修回循环内） |
| dr3 央视频周期性缓冲/底部绿纹 | fjs wasm 解释执行 25-50s/段 vs 播放 10s/段（引擎天花板） | 同上 |
| dr3 引擎 wasm 装载后 console 失效 | fjs 已知缺陷；源内诊断用 proxy headers 的 X-Timing 键带出 | drpy3-fjs-integration |
| dr2 源「列表可见点了报错」 | 三层注入缺层：so C 层 / 适配包 JS 层 / 宿主 Dart 层 | CLAUDE.md QJS 条目 |
| dr2 vercode 判成 drpy2 | pdfl 词法绑定未在 vercode 判定前生效（重构后已显式） | 3f9280a |

## 八、关键文件索引

**dr2**：
- 池/isolate：`lib/services/qjs_plugin/qjs_runner_pool.dart`、`qjs_worker.dart`
- so 绑定：`packages/tvbox_native/lib/src/quickjs/`（qjs_bindings、quickjs_engine）
- 宿主语义：`packages/tvbox_core/lib/src/host/host_api.dart`、`.../spider/js_spider.dart`
- 适配包：`assets/qjs/drpy2/`（开发源 `packages/test/lib/`，sync 脚本 `tools/sync_dr2_assets.ps1`）
- dr2 规则源：`lib/services/qjs_plugin/dr2_source_store.dart`

**dr3**：
- 服务/宿主：`lib/services/drpy3/drpy3_service.dart`、`drpy3_host.dart`、`drpy3_spider_client.dart`
- 引擎封装：pub 依赖 `drpy3_fjs_host`（path override → `<drpy3>/hosts/fjs`）
- 胶水 bundle：`assets/drpy3/drpy3-fjs.bundle.js`（**本体资产覆盖版**，优先于依赖包资产）
- 本地源：`lib/services/drpy3/drpy3_source_store.dart`

**标杆源**：`packages/test/百忙无果[官].js`（dr2 规则）、`packages/test/央视频.js`（dr2 本地 js）、
`tool/drpy3_benchmarks/百忙无果1.js`、`tool/drpy3_benchmarks/央视频-dr3.js`（dr3 声明式）。
真机部署：spider/js/（dr2 本地 js + `_lib.*` 胶水）、spider/dr2/（dr2 规则源）、
spider/dr3/（dr3 源 + `_lib.cctv.worker.new.js` 必须随源带齐）。
