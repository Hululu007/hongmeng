# FILE-PROXY-DESIGN — 本地 file:// 接口配置适配（网关 /file 文件代理）

> 状态：部分实施（代码全量落地 + 单测/analyze/全量测试绿；真机验收与 dr2 local 回归待做） ｜ 最后更新：2026-09-26 ｜ 关联代码：lib/services/gateway/local_gateway.dart

## 一、背景与问题

2026-09-21 起「接口配置」支持 `file://` 指向 sdcard 上的 json 文件（SAF 选择 → `decodeSafPath` 回填物理路径，`T4Request.get` 短路直读，见 `test/t4_request_file_test.dart`）。但真实本地配置包（与 drpys 在线配置同构的 sites 格式，只是把 http 配置地址换成 file://）里大量使用**相对路径**：

```json
{
  "sites": [
    {"key": "py_x", "type": 3, "api": "./py/xx.py"},
    {"key": "dr2_y", "type": 3, "api": "./js/drpy2.min.js", "ext": "./json/yy.json"},
    {"key": "cat_z", "type": 3, "api": "./js/cat.js"},
    {"key": "cms_c", "type": 1, "api": "https://采集站/api.php/provide/vod"},
    {"key": "t4_t", "type": 4, "api": "http://127.0.0.1:5757/api"}
  ]
}
```

2026-09-26 排查确认的断点（相对路径全链）：

| # | 断点 | 位置 |
|---|---|---|
| ① | 相对 api/ext 归一不认 file:// 基座，`./py/xx.py` 原样入库 | `lib/utils/url_normalize.dart:18`（只认 http/https 基座） |
| ② | qjs 系（dr2/cat）模块解析按 `startsWith('http')` 分流，`file://` 前缀 api 走本地分支 `File('file://...')` 必坏 | `lib/services/qjs_plugin/qjs_worker.dart:263` |
| ③ | py-online 下载用裸 `HttpClient`，file:// URI 抛 Unsupported scheme | `lib/services/py_plugin/py_source_store.dart:470`（`_fetchBytes`） |
| ④ | ext 完全没有归一（http 配置同样受影响），相对 ext 传给引擎即废 | `lib/services/site_service.dart:885`（只归一 api/icon） |
| ⑤ | icon 走原生 http 下载通道，file:// 落占位图 | `lib/common/t4_image.dart` / `T4ImageCache` |

**方向拍板（2026-09-26 用户确认）**：不在每个消费点各自加 file:// 直读分支，而是**本地网关（9978 族）新增 `/file` 文件代理路由，把源条目字段消费时的 file:// 统一现拼成代理 http 地址**——一处转换买通全部 http-only 消费者（py 裸 HttpClient / qjs worker 同步下载 / CMS dio / icon 原生下载器 / 未来任何消费者）。

## 二、核心设计三原则

### 1. 入库存 file://，消费时现拼（永不持久化代理地址）

网关端口是**启动时动态探测**的：从 9978 起 `HttpServer.bind`，被占顺延到 9979…9998（`local_gateway.dart:105`；「顺延 9979」真机实锤）。TVBox 系壳子全用 9978，用户设备多壳共存时顺延是常态。因此：

- **Hive 里存的永远是 `file:///storage/emulated/0/...`**（稳定、可读、换设备语义不变）；
- **消费那一刻**（py 下载前 / qjs 装载前 / icon 加载前…）才用 `LocalGatewayPort.value` 现拼 `http://127.0.0.1:<当前端口>/file/...`。

这与网关既有实践同纪律：`LocalGatewayPort.proxyBase/siteKey`、`requestHost()` 的注入链（`envFor`）从来都是每次 call 现拼，从不落盘。

### 2. 路径段形态 `/file/<绝对路径>`，不是 query

必须 `http://127.0.0.1:<port>/file/storage/emulated/0/dsplayer/cfg/py/xx.py`，**不能** `/file?path=...`。原因：qjs 模块解析对相对名做 `Uri.parse(base).resolve('./yy.js')`——query 形态会把相对模块 resolve 成 `http://127.0.0.1:9978/yy.js`（query 与路径全丢）；路径段形态下相对解析天然正确，与在线源的相对依赖行为完全同构。也与现有 `/api/<siteKey>/` 路径段优先的路由哲学一致（2026-09-15 代理路由重设计）。

### 3. 三处既有直读短路保留，不经代理

| 保留直读的点 | 理由 |
|---|---|
| `T4Request.get` 的 file:// 短路（`http/init.dart:84`） | 配置 json 拉取发生在启动早期，网关未必已起；直读零开销 |
| `DartSyncHttpClient` 的 file:// 短路（`packages/tvbox_native/.../dart_sync_http.dart:99`） | qjs 引擎内 `request('file://...')` 的既有桥（dr2 规则直读在用） |
| `/mediaProxy` 的 file:// 直挂（`local_gateway.dart:360`） | py 槽文件（toBytes=4）既有语义 |

**分界线**：`file://` 的「内容消费」凡发生在**宿主 Dart 直读可达处**且已有短路的不动；凡要过 **http 栈**（裸 HttpClient / dio / worker 同步下载 / 原生下载器）的，转代理。

## 三、设计决策与权衡（评估重点）

### D1：为什么统一转代理，而不是各消费点加直读分支

| 维度 | 各点直读分支（备选） | 统一 /file 代理（采纳） |
|---|---|---|
| 改动形态 | 5-6 处，每处一套「判 file:// → 读字节/文本/File」分支，字节/文本语义各异 | 网关 1 路由 + 1 个共享转换 helper + 消费点各一行「转换或原样」 |
| 覆盖面 | 只覆盖改到的点（CMS/icon/lives 漏网） | 全部 http-only 消费者一次买通，含 icon/CMS/lives |
| 未来消费者 | 新增消费点还要再各加分支 | 零成本兼容 |
| qjs 相对依赖 | 裸路径走 worker 本地分支（另一套逻辑） | http 基座 `Uri.resolve`，与在线源同构 |
| dr2 引擎文件 | 直读用户原版 drpy2.min.js——无 DsPlayer 适配补丁，有 strict eval 裸赋值已知坑（DR2-OPT §二·五） | 转 http 后命中 `resolveApi` bundled 拦截（`qjs_runner_pool.dart:173`），用内置适配包，与在线 dr2 同款最稳路径 |
| 代价 | 无网关依赖 | 本地源消费新增网关依赖；回环 TCP 开销（KB 级脚本/图片，可忽略） |

网关依赖不算新增单点：源体系的代理链（`getProxyUrl` 注入、`/api/<key>/proxy`）本就命悬网关，网关死则源整体不可用，多这一个消费点不改变可用性边界。

### D2：dr2 本地源（sdcard 单文件）的 ext 统一转换 —— 回归项

本地 dr2 源现状 `ext = file://<路径>` 直传 init，由引擎 `request('file://')` 直读。本设计在 qjs 装载点统一转换后，其 ext 变代理 http → 走宿主预取成**规则内容**传 init。语义等价有实锤背书（2026-09-21：在线规则源预取内容形态 drpy2 直接 eval 等价），但动的是已真机验收链路——列入回归验证项（§八）。收益：dr2 本地/在线行为完全统一。

### D3：icon 走代理而非 FileImage 直读

直读 `File(path)` 理论上比过网关更快，但走代理可完整复用图片管线（缓存 key / LRU / 占位 / 离屏取消），且维持「file:// 消费唯一定式」的心智。本地文件回环拉取开销可忽略。**不为 icon 破例**；若未来实测有感知再单议。

### D4：ext 归一取保守判定（只认 `./` `../` 前缀）

ext 字段可能是 JSON 串 / 对象（`fromJson` 会 jsonEncode）/ 数字串 / 逗号串，与「裸相对路径」（`json/yy.json`）区分度太低。只归一显式 `./`、`../` 开头的 ext，宁可漏归一（源侧报错可见）不可误伤（把业务文本当路径改写）。api 无此问题（恒为 URL），维持全量归一。

### D5：Content-Type 按后缀识别，未知回退 octet-stream（2026-09-26 修订）

初版定死 `application/octet-stream`；用户实测需求「浏览器直开 /file 即预览而非弹下载」后改为后缀映射：文本类（json/txt/log/md/py/m3u8 → text/plain 或 application/json，js/mjs → text/javascript，css/xml/html/svg）附 `charset=utf-8`，图片（png/jpg/gif/webp/bmp/svg）与音视频（mp4/webm/mp3/m4a）按标准 mime——浏览器直接渲染页面/图片/播放器。既有消费方零影响：py 取原始字节、CMS `decodeBytes` 对带 charset 头走 utf8 codec（`_codecByName` 参数解析）、icon/引擎按魔数或 utf8，均不依赖具体值（单测锁定四形态：json/py/png/pyc）。

## 四、改动清单

| # | 文件 / 位置 | 改动 | 说明 |
|---|---|---|---|
| C1 | `lib/utils/url_normalize.dart` | 基座校验从 http/https 放宽为 http/https/file | `Uri.parse(base).resolve(raw)` 本身支持 file 基座（RFC 3986），只删基座类型守卫。`T4Client._uri` 运行时兜底自动受益 |
| C2 | `lib/services/site_service.dart` `_parseConfigMap` | api 归一后追加 **ext 保守归一**（原始串以 `./`/`../` 开头才归一）；`_createProfile` 对 file:// URL 取名改 basename | ext 归一产物为 `file://` 绝对地址入库 |
| C3 | `lib/services/gateway/local_gateway.dart` `_handle` | 新增 `path == '/file' \|\| path.startsWith('/file/')` 分支 → `_handleFile` | 路由本体，见 §五 |
| C4 | `lib/services/qjs_plugin/qjs_plugin_manager.dart` `LocalGatewayPort` | 新增 `static String gatewayUrlOf(String url)`：file:// 开头且网关已起 → `http://127.0.0.1:$value/file/<逐段编码路径>`；否则原样返回 | 唯一转换定式；放 `LocalGatewayPort` 与 `proxyBase/requestHost` 同族 |
| C5 | `lib/services/py_plugin/py_source_store.dart` `_fetchBytes` | 入口 `url = LocalGatewayPort.gatewayUrlOf(url)` | `downloadToCache`/`checkUpdate` 两调用一并覆盖；后续 sha/缓存/loadSource 链不变 |
| C6 | `lib/services/qjs_plugin/qjs_runner_pool.dart` `resolveApi` | **先转换后判拦截**：`final api = gatewayUrlOf(site.api)`，再走既有 `drpy2 → bundled` 拦截 | file:// 配置自带的 drpy2.min.js 转 http 后命中 bundled 拦截 → 用内置适配包（与在线同款，D1）；catvod 等 js 走 worker http 下载+缓存链 |
| C7 | `lib/services/qjs_plugin/qjs_runner_pool.dart` `_spawn` | `var ext = gatewayUrlOf(site.ext)` 后再走既有 http 预取分支 | file:// ext → 代理 http → 命中现有预取（`T4Request.get` 拉内容传 init）；非 file 形态（JSON 串等）原样不受影响 |
| C8 | `lib/services/t4/cms_client.dart` `_getText` | 入口转换同 C5 | t0 静态 xml「全量单文件」形态理论可通（静态文件忽略 ac 参数回全量），**待验证，非承诺**（§七·R3） |
| C9 | `lib/services/image_cache.dart` `fetchFile` 入口 | 转换同 C5 | icon/海报 file:// 经代理走原生下载管线；缓存 key 含端口，端口漂移后重拉（本地文件，无害） |
| C10 | lives 消费链（`live_service.dart`，实施时核对具体拉取点） | 同口径转换 | lives 组地址 file://（本地 m3u/txt）随代理可用；行过滤仍只认 http/rtp，代理形态恰好命中。低优先，随实施核对 |
| C11 | `lib/services/site_service.dart` `_parseConfigMap` + `lib/services/drpy3/drpy3_spider_client.dart` `_readSource` | **drpy3 分流**（2026-09-26 追补）：isJs 前先判 dr3——快判 `-dr3.js` 命名 / 路径含 `/dr3/` 段，兜底 file:// api 读内容嗅探 `defineSource(`（`sniffDrpy3File`，dr2 特征先排除；http 配置不嗅探避免导入期批量下载）→ `sourceType='drpy3-online'`；装载点 `_readSource` 入口 `gatewayUrlOf` 转代理（req 桥只认 http） | fjs 引擎跑声明式源、qjs 跑不了——漏判仅回落 qjs 与现状同，误判才是事故，故特征取 drpy3 独有 API |

C1/C2 是「归一」层（相对 → file:// 绝对），C3/C4 是「代理」层（file:// → http），C5-C10 是消费点（一行转换）。共 4 类 10 处，其中 C5-C10 六处是同一行代码的复用。

## 五、`/file` 路由规格

```
GET/HEAD http://127.0.0.1:<port>/file/<绝对路径>
```

- **路径还原**：`'/' + req.uri.pathSegments.skip(1).join('/')`（pathSegments 已解码，中文/空格路径经逐段 `Uri.encodeComponent` 编码后天然往返）。
- **前缀闸门**：仅放行 `/storage/emulated/0/` 前缀（sdcard 公共区）；其余（含 `/data/data` app 私有区、任意穿越）一律 **403**。网关绑 `anyIPv4`（非仅回环），`/file` 是局域网可达面，此闸门为硬约束——放行区即任何有存储权限 app 本来就可读的公共区，不扩大实际暴露。
- **响应**：文件存在 → 200 + `Content-Length` + `openRead` 流式 pipe（HEAD 只回头）；不存在 → 404；目录 → 403。Content-Type 恒 `application/octet-stream`（D5）。
- **不做**：目录列表、Range（一期消费方均为整文件读取，无断点续传需求；要时再补）、POST。

## 六、各源类型行为矩阵（适配后）

| 源形态 | 配置写法 | 归一产物（入库） | 消费链 | 结果 |
|---|---|---|---|---|
| t4 | `http://127.0.0.1:5757/api`（绝对） | 原样 | `T4Client._uri` → dio | ✅ 不变 |
| t0/t1 | 绝对 http（常态） | 原样 | `CmsClient` dio | ✅ 不变 |
| py t3 | `./py/xx.py` | `file:///.../py/xx.py` | C5 代理 → HttpClient 拉字节 → sha 缓存 → loadSource | ✅ 与在线 py 同链（含更新/checkUpdate） |
| dr2 t3 | `./js/drpy2.min.js` + `ext: ./json/yy.json` | api/ext 各归一 file:// | C6 转 http 命中 bundled 拦截（用内置适配包）；C7 ext 预取内容传 init | ✅ 与在线 dr2 同链 |
| cat t3 | `./js/cat.js` | `file:///.../js/cat.js` | C6 转 http → worker 同步下载缓存，相对依赖 `Uri.resolve` 同目录 | ✅ 与在线 cat 同链 |
| dr3 t3 | `./央视频-dr3.js` 或 `./dr3/xx.js` | `file:///...` | C11 分流（-dr3 命名/路径段/嗅探）→ drpy3-online → `_readSource` 转代理 → fjs 引擎 loadSource | ✅ 与 dr3-local 扫描源同引擎 |
| icon | `./icon/x.png` 或 http | file:// 或 http | C9 代理 → 原生下载管线 | ✅ |
| lives | `file://.../live.txt`（绝对） | 原样 | C10 代理 → 既有 http 拉取 | ✅ 随实施核对 |
| dr2 本地单文件（sdcard 扫描） | —（`ext=file://` 既有） | — | C7 统一转换（D2） | ✅ 回归项 |

## 七、风险与边界

- **R1 网关生命周期**：本地源装载新增网关依赖。评估：不改变整体可用性边界（§三·D1）。启动早期拉配置（`silentRefreshActive`）不经代理（原则 3），无时序问题。
- **R2 编码往返**：中文/空格路径逐段 `Uri.encodeComponent`，`pathSegments` 解码还原；单测覆盖中文名。
- **R3 CMS 静态文件**：t0/t1 相对 api 在 file:// 配置下归一成 file:// 本属语义可疑（静态文件应答动态协议）；C8 转换后「全量单文件 xml」形态可能恰好可用，作为 bonus 待验证，不作承诺。常规本地配置的 t0/t1 应写绝对 http。
- **R4 t4 相对 api**：归一成 file:// 后拉取必失败（单文件无法应答六方法）——报错可见即可，不特判。
- **R5 dr2 local 回归**：D2 所述，§八 配方覆盖。
- **R6 端口漂移后 icon 缓存 key 变化**：重拉一次本地文件，无害。

## 八、测试计划

**单测（离线，`flutter test`）**

1. `url_normalize_test.dart` 增组：file:// 基座 ×（`./` / `../` / 裸相对 / 绝对 http 透传）。
2. `/file` 路由：`/storage/emulated/0/` 内 200（含中文文件名）、私有前缀 403、目录 403、不存在 404、非 GET 拒绝。
3. `gatewayUrlOf`：file:// → 代理形态（含编码）、非 file 原样、网关未起原样。
4. `_parseConfigMap` ext：`./`/`../` 归一、JSON 串 / 对象 / 裸文本不归一；api 归一回归。
5. py/qjs 消费点转换：mock `LocalGatewayPort.value` 断言传给下载层的 URL 形态。

**真机验收（配方）**

1. 制作本地配置包 push 到 `/storage/emulated/0/dsplayer/test_cfg/`：`config.json` + `py/demo.py` + `js/cat.js` + `js/drpy2.min.js` + `json/rule.json` + `icon/a.png`（复用 `tool/` 既有测试源）。
2. 设置 → 接口配置 → 添加接口 → 「从 sdcard 选本地配置」→ 确认回填 `file://` 地址、名称取 basename。
3. 逐源验证：py 装载出分类（`action dump` / logcat `[py_source]`）、cat js 分类、dr2 出规则数据、icon 显示。
4. **dr2 本地回归**：`spider/dr2/` 单文件源照常可用（R5）。
5. **端口顺延韧性**：设备上占住 9978（如 `adb shell` 起监听）→ 启动 app → 网关落 9979（logcat `[gateway] port`）→ 上述源全部仍可用（消费时现拼的直接证据）。

## 九、明确不做 / 待拍板

- **php 型 t3 源**：框架无收录分支（`_parseConfigMap` 只认 .py/.js）也无 php 执行引擎。两条路线待用户给实际 php 源样本后拍板：①配置侧改写 type 4（若实为 http 端点，零改动）；②php-runtime（服务体系的 php CLI）把单文件包装成本地 t4 服务注入（中等工程）。**本设计不含**。
- **assets:// scheme**（TVBox apk 内置资源语义）：不支持，条目按现有规则跳过或报错。
- **file:// 配置地址本身的 UI 简化**（如相对配置目录的展示）：不做。

## 十、实施记录（2026-09-26）

按 §四 顺序全量落地，偏离项：

- **C10 零改动**：lives 组地址拉取走 `T4Request.get`（`live_service.dart:120`），其 file:// 直读短路已覆盖——比转代理更优（无网关依赖），原则 3 的第四处直读点。
- **serveFile 增两处宿主兼容/判形细节**：①`fileProxyRoot` 改为可注入静态字段（测试主机无 `/storage/emulated/0`，单测临时指向临时目录后还原，生产恒默认值）；②文件判形用 `FileSystemEntity.typeSync`（`File.existsSync` 对目录返回 false，先判 exists 会把目录误报 404）；③Windows 盘符形态 `/C:/…` 剥前导斜杠（仅测试主机命中，Android 不命中）。
- **gatewayUrlOf 双重编码坑（实锤）**：`Uri.path` 返回**编码态**（parse 时已规范化中文为 %XX），再 `encodeComponent` 即双重编码——必须走 `pathSegments`（解码态）逐段重编码，与 serveFile 的还原恰好往返闭合（契约测试覆盖）。

验证：`flutter analyze` 0 issue；`flutter test` 全量 873 通过（本批新增 44 用例：`test/file_proxy_test.dart` 路由×7 + 转换×3、`url_normalize_test.dart` file 基座×5、`cms_client_test.dart` ext 归一×1 + **drpy3 分流×1（C11 追补：-dr3.js 命名 / dr3 路径段 / defineSource 嗅探 / cat 与 http 不受影响）**、既有回归全绿）。

**tv34 冒烟（2026-09-26，模拟器）**：推送测试配置包（config.json + ./py + ./js + ./json + ./icon 相对结构）到 `/sdcard/dsplayer/test_cfg/` → `sitecfg` 广播导入 `file://…/config.json`：「接口已添加并启用」、sites=3 全导入、py 源脚本 877B 经代理链取回（logcat `[py_source]`，tv34 无 arm64 插件 loadSource 失败重试属预期）；`adb forward` + curl 活体测 /file 四态（sdcard 文件 200/70B、私有区 403、不存在 404、`../` 穿越 403）；icon 端到端：换源面板显示三条源，`cache/t4img/ea2e61d2…` 落盘恰 70 字节（= 测试 PNG 原尺寸）——C1/C2/C3/C4/C5/C9 全链实证。**未覆盖**（tv34 纯 x86_64 无 arm64 插件）：py/qjs 引擎级装载出数据、dr3 引擎级（C11 分流已单测覆盖，fjs 是桌面可验引擎但属引擎行为回归）、dr2 local 回归（D2）、9978 占位顺延韧性——留真机（小米）自验。

**待办**：真机验收（引擎级 py/dr2/cat/dr3 + dr2 local 回归 + 端口顺延韧性）；验收过 → 状态推进 `已实施`。

## 十一、实施顺序（原计划，留档）

C1+C2（归一层，独立可测）→ C3+C4（网关路由 + helper，独立可测）→ C5/C6/C7（py/qjs 主链）→ C8/C9（CMS/icon）→ C10（lives 核对）→ 单测全绿 → 真机配方（§八）→ 状态推进 `已实施`。
