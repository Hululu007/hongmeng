# PY / QJS / DR3 三引擎注入适配审计（本地代理 getProxyUrl 缺口专项）

> 状态：已实施 ｜ 最后更新：2026-09-20 ｜ 关联版本：v0.3.8
> 注：P2 已落地（2026-09-20）——T3 PyUtil 桩（engine/manager.py install_t3_stub）+ 网关未就绪诊断日志。
> 审计日期：2026-09-14。
> 触发场景：py 源在 DsPlayer 里 `getProxyUrl()` 返回空串，源内拼出 `pics://&url=...`
> （连 scheme 都没有）；而同一源在影图壳（T4 且注入 t4_api）里拿到完整地址
> `...proxy?do=py&siteKey=py_local_site_api_xxx&type=danmu` 正常工作。
> 基准：`<drpy-node>`（服务端参考实现）、`tmp/code/红果漫剧.py`（真实 py 源样本）。
> 2026-09-14 增补：按用户拍板新增 **§一 统一约定（铁律）**——所有本地源引擎的网关地址
> 注入必须动态、端口必须取实际绑定值，任何硬编码地址一律清零，**要改就一次性统一改齐**。

---

## 一、统一约定：网关地址动态注入铁律（用户拍板，全引擎适用）

> 本节是约定条款本身，优先级高于下文任何"暂不动/可接受"的表述；实施时按本节一次性改齐。

### 1.1 条款

1. **单一事实源**：网关三地址（代理基址 / `requestHost` / `mediaProxyUrl`）只允许在
   **一处** Dart 帮助函数组装（建议挂在 `LocalGateway` 或独立 `GatewayUrls`），
   py / qjs / drpy3 三引擎以及未来任何新本地源引擎**一律从它取值**，不得各自拼字符串。
2. **端口动态**：端口唯一来源 = `LocalGatewayPort.value`（网关实际绑定值，含
   9978→9998 顺延结果）。**任何引擎侧（Dart / JS / Python）禁止写死 9978 或任何具体端口**。
3. **兜底策略**：JS / Python 桩层的"宿主未注入"兜底**一律改为空串**（干净失败，
   源侧走自身的降级分支），**禁止保留可路由的硬编码地址兜底**。理由：硬编码兜底
   不仅功能错误（端口顺延后打到错误端口），还是**安全面**——9978 被其他 app 占用时
   会把源内媒体数据投递给陌生进程。正确性由宿主注入层唯一保证。
4. **宿主注入恒有值**：引擎启动/调用前必须保证网关就绪（`LocalGateway.start()` 已在
   `main.dart` 启动即调，bind 毫秒级；`LocalGatewayPort.value` 未写入视为网关不可用，
   注入层回落空串并让源功能降级，**不得编造地址**）。
5. **siteKey 编码**：所有拼进 URL 的 siteKey 必须 percent 编码（中文 key 未编码会让
   网关 `Uri` 解析抛 FormatException——qjs/drpy3 两侧同款实锤）。
6. **instance key 一致性**（py 特有）：`_instance_key = sha256(path|proxyUrl|ext)`，
   六方法 env 与网关 `/proxy` 转发 env 的 proxyUrl **必须同形**（固定 127.0.0.1 基址，
   勿用请求 Host 头——局域网设备访问会让 key 漂移、实例分裂）。
7. **新引擎准入**：新增本地源引擎/插件时，网关地址注入必须走 1.1-1 的统一帮助函数；
   验收含 `grep -rn "9978" --include 源码`（除 `local_gateway.dart` 的 basePort 定义
   与注释外应零命中）。
8. **三引擎统一路由形态（2026-09-15 用户拍板）**：
   `/api/<siteKey>/proxy?do=<引擎>&siteKey=<key>`——do 引擎标识 + siteKey 源 key
   **完整成对**，qjs 的 `proxy` 尾段升格为全引擎统一约定，py（envFor，siteKey
   紧跟 do、extend 殿后）/drpy3（fjs getProxy）/qjs（getProxy 补 siteKey、
   js2Proxy 源传空时回落宿主真 key）三路注入齐套；网关路由只看 `/api/<key>`
   前两段。源生态错误用法（影图系写死 `/proxy?do=py&siteKey=` 模板）改源适配，
   框架零兼容（CLAUDE.md 框架发展原则）。

### 1.2 硬编码清零清单（全仓库盘点，实施时逐条销账）

| # | 位置 | 现状 | 治理 |
|---|---|---|---|
| H1 | `assets/qjs/drpy2/drpy2.min.js:529`（getProxyUrl 兜底） | `127.0.0.1:9978/proxy?do=js` | 改空串；**双文件同步**（`packages/test/lib/drpy2.min.js` 同源，`dr2_assets_sync_test` 守卫） |
| H2 | drpy3 bundle `drpy3-fjs.bundle.js` **3 处**（405 getProxyUrl 兜底 / 2161 默认 getProxy 桩 / 18339 判空兜底） | 同上硬编码 | ✅ **已闭环（2026-09-28，走 fork+上游修复路径）**：drpy3 仓库源码 3 处（runtime.js BUILTINS 桩 / lib/utils.js getProxyUrl 判空 / hosts/fjs/glue.mjs bridge 判空）全部改空串并同步测试（w4-net）；本体 assets 换 `drpy3-qjs.bundle.js`（build-qjs.mjs 产物，qjs so 适配版 1.44MB→764KB），fjs bundle 退役 |
| H3 | `lib/services/drpy3/drpy3_host.dart:48` | 注释宣称"引擎兜底 127.0.0.1:9978" | 随 H2 同步修订注释 |
| H4 | `lib/pages/agent/agent_controller.dart:44` | `LocalGateway.instance.port ?? 9978` | 端口为 null 时按网关不可用语义处理（置灰/报错），不编造 9978 |
| H5 | `lib/services/gateway/local_gateway.dart:156,184` | `port ?? 9978` | server 在手时 port 必有值，兜底仅异常路径——随统一帮助函数抽取一并收敛 |
| H6 | `lib/pages/plugins/plugins_page.dart:933,987` | UI 文案写死 9978 | 文案改为展示 `LocalGatewayPort.value` 实际值 |
| — | `lib/services/gateway/local_gateway.dart:27` `basePort = 9978` | 网关起始端口定义 | **合法保留**（这是端口的定义处，不是硬编码消费） |

> 约束说明：H1/H2 属三方同步资产（docs/plugin/DR2-OPT-DESIGN.md W1 治理范围），改动必须
> 过 `dr2_assets_sync_test` 并留同步记录；drpy3 bundle 为 git 钉 commit 依赖，
> 原地改文件会在下次 pub 解析时被覆盖，**必须走本地资产覆盖或 fork**，勿直改缓存。

---

## 二、结论速览（TL;DR）

| 引擎 | 代理注入 | 状态 | 缺口 |
|---|---|---|---|
| **py**（plugin_python） | 六方法 env 的 `proxyUrl` **恒空** | ❌ **硬缺口** | 源内 `getProxyUrl()` 返回 `''`，代理类播放/封面/弹幕地址全部拼废 |
| **qjs**（dr2/dr2cat 源） | `getProxy`/`js2Proxy` → 网关 siteKey 路径基址 | ✅ 注入通 | ⚠️ 兜底硬编码（§一 H1，按统一约定必改） |
| **drpy3**（fjs） | bridge `getProxy` → 网关 siteKey 路径基址 | ✅ 注入通 | ⚠️ 兜底硬编码 ×3（H2）＋ `_activeKey` 并发串源（P1） |

**py 是唯一功能缺口**，且是历史遗留：`docs/plugin/PY-PLUGIN-DESIGN.md` §6.9 当年以「零端口」
约束为由有意降级（`proxyUrl 传空`，"localProxy 完整支持留待 V2"）。如今
`LocalGateway`（0.0.0.0:9978 起，端口顺延上限 9998）已建成并承载 qjs/drpy3 的 /proxy
路由，**V2 的基础设施早已就位，但 py 六方法的 env 组装还停在 V1**。

---

## 三、基准：drpy-node 服务端 env 契约（py 源期望的注入形态）

`drpy-node/utils/rule-env.js` `getEnv()`——服务端 **每个请求**（/api、/proxy、/parse 三路由）
都组装完整 env 传给 py 引擎（`libs/hipy.js` → `netCallPythonMethod(filePath, method, env, ...)` →
`t4_daemon.py`）：

```js
proxyUrl = `${protocol}://${hostname}/proxy/${moduleName}/?do=${query.do || 'ds'}&extend=${encodeURIComponent(moduleExt)}`
return {
    requestHost,      // http://<host>
    proxyUrl,         // 上式，恒有值
    publicUrl, jsonUrl, httpUrl, imageApi,
    mediaProxyUrl,    // http://<host>/mediaProxy
    webdavProxyUrl, ftpProxyUrl, hostUrl, hostname, wsName, wsScheme,
    getProxyUrl: function () { return proxyUrl; },   // env 侧同义函数
    ext: moduleExt,
}
```

py 侧消费（`t4_daemon.py` / 我方 `engine/manager.py` 同款）：
- `proxyUrl` → `Spider(t4_api=proxy_url)`（实例缓存键 = `sha256(script_path|proxyUrl|ext)`）；
- `ext` → `setExtendInfo(ext)`；
- `manager._parse_env` 对无 `&extend=` 的 proxyUrl 自动追加 `quote(ext)`。

**即：基准上 py 源的 `self.t4_api` 恒为带 moduleName 的完整代理地址，六方法与 proxy
调用拿到的形态一致。** `base/spider.py` 的 `getProxyUrl()` 在 T4 分支就是 `return self.t4_api`。

---

## 四、py 插件缺口根因链（实锤）

### 4.1 断点位置

```
PySourceStore.envFor()                        ← lib/services/py_plugin/py_source_store.dart:63
  return '{"proxyUrl":"","ext":...}'          ← proxyUrl 恒空（§6.7 写死的 V1 决策）
    → PyPluginManager.call(key, method, env, args)
      → engine/manager.py _parse_env → proxy_url = ''
        → Spider(t4_api='')                   ← _create_spider
          → BaseSpider.getProxyUrl()          ← plugin_python/.../base/spider.py:121
            T4 分支 return self.t4_api → ''   ← 用户看到的空串
              → 源内拼 'pics://&url=...' / 裸 'type=xxx&vid=xxx'
```

唯一**有值**的通路是网关回调方向：`LocalGateway._callPyProxy`（`lib/services/gateway/local_gateway.dart:180`）
在转发 `/proxy` 时才组装完整 env（`requestHost`/`proxyUrl: $host:$gwPort/proxy/$siteKey/?do=py&extend=$ext`/
`mediaProxyUrl`/`ext`）——但那只在「源已被请求打进来」时才有意义，源在
home/category/detail/play 里**主动拼代理地址**的场景全程拿不到。

### 4.2 真实源影响面（样本实证）

- **红果漫剧.py:254**（`tmp/code/红果漫剧.py`）：
  `'url': self._proxy_base() + 'type=' + PROXY_TYPE + '&vid=' + ...`，
  `_proxy_base()` = `getProxyUrl()` 空串 → 播放地址是裸相对串，播放器直接不可用。
  这类「解密后的媒体流必须经源内 localProxy 解密回吐」的源（红果/央视频系 wasm
  解密同构思路）在 py 引擎上**全军覆没**。
- 用户实测的 `pics://&url=...`（封面/图片经代理场景）：同根因，scheme 都拼不上。
- hipy 弹幕源（`getProxyUrl() + '&do=py&siteKey=...&type=danmu'` 家族）：空串同废。
  注：影图壳那条 `...proxy?do=py&siteKey=xxx&type=danmu` 能跑，是因为影图壳把
  自家带 siteKey 的完整地址注入了 t4_api——我们注入后有值即同样能跑。
- `base/spider.py` 的 `proxy_media_url()`（base 为空原样返回直链）与
  `rewrite_m3u8_to_proxy()`（退化为相对路径补全）是源侧内置的优雅降级：
  直链可播的源看不出问题，**直链带防盗链/需要解密的源才暴露**——这也是缺口
  一直没被优先发现的原因。

### 4.3 其余注入面盘点（py，均健康）

| 项 | 现状 | 位置 |
|---|---|---|
| METHOD_MAP（init/home/homeVod/category/detail/search/play/proxy/action） | 全 | `engine/manager.py:63` |
| localProxy 五元组协议（status/contentType/content/headers?/toBytes?） | 通，toBytes 1/2/3 语义对齐 drpy-node | 网关 `_writeProxyResult` |
| `__range` / `__mediaProxy` 能力注入 | 有（仅 proxy 转发链） | 网关 `_proxyParams:149` |
| `_parse_env` 自动补 `&extend=` | 有 | `manager.py:185` |
| T3 源兼容（`from com.github.tvbox.osc.util import PyUtil`） | try/except 兜进 T4 分支，继承基类的源安全 | `base/spider.py:30` |

---

## 五、qjs 插件注入面（dr2/dr2cat 源）——注入已通

链路：`QjsPluginManager.proxyBaseFor(siteKey)`（`qjs_plugin_manager.dart:200`）→
`http://127.0.0.1:$port/proxy/<siteKey编码>/`（siteKey 内嵌路径段，端口取
`LocalGatewayPort.value` 实际值——符合统一约定）→ worker `JsHostApi`
（`packages/tvbox_core/.../host_api.dart`）注册：

- `getProxy(local)` → `{base}proxy?do=js`（local=true 走 127.0.0.1；未传 localProxyBaseUrl 时同 base）；
- `js2Proxy(dynamic, siteType, siteKey, url, headers)` → `{base}proxy?do=js&from=catvod&siteType=&siteKey=&header=&url=`（与 TVBox `Global.java` 逐参对齐）；
- drpy2 适配包 `drpy2.min.js:525` 的 `getProxyUrl()`：宿主有 `getProxy` 则 `getProxy(true)`——qjs 下**取值正确**（含端口顺延场景，因为 proxyBaseFor 用实际端口）；
- lazy/play 内 `getProxyUrl() + '&url=' + encodeURIComponent(...)`（drpy2.min.js:2520-2523）→ 通；
- 回调方向：网关 `_callQjsProxy` → `js_spider.proxyLocal` 按 `from` 分流（proxy1 通用五元组 / proxy2 catvod `{code,buffer,content,headers}`）→ 通；`__range`/`__mediaProxy` 已注入。

**遗留问题**：适配包 JS 兜底 `http://127.0.0.1:9978/proxy?do=js`（仅宿主注入链失效时
触发）违反统一约定条款 3——按 §一 H1 必改（空串化 + 双文件同步）。
另注：`proxyBaseFor` 网关未启动返回空串时，`JsHostApi` 会拼出相对路径 `proxy?do=js`，
属废地址——统一约定条款 4 的"网关未启动不编造地址"语义下可接受（源功能降级），
但实施时建议在引擎调用入口对网关未就绪给出明确错误态而非静默废地址（可选）。

---

## 六、drpy3（fjs）注入面——注入已通，带一个并发风险

链路：`_ServiceHandlers.getProxy`（`lib/services/drpy3/drpy3_service.dart:196`）→
`http://127.0.0.1:$port/proxy/<siteKey编码>/?do=drpy3`（对齐 qjs proxyBaseFor，端口动态）→
bundle 包装 `getProxyUrl()`（`drpy3-fjs.bundle.js:402`）：bridge `getProxy` 有值用之。

**遗留问题**：
1. bundle 内 **3 处**硬编码兜底（§一 H2），违反统一约定，必改；
2. `Drpy3Service._activeKey` 是**进程级静态单例**（`drpy3_service.dart:39`），bridge 的
   `getProxy`/`loadAsset` 消息不携带源 key，用「最近活跃源」近似。而 `setActive` 只在
   `Drpy3SpiderClient._ensureLoaded`（首次装载）时调用，**六方法调用入口不刷新**——
   两个 drpy3 源并行（聚合搜索、首页多源、网关代理与详情交错）时，后装载的源覆盖
   `_activeKey`，前一个源运行中 bridge `getProxy` 拿到**别人的 siteKey**：拼出的代理
   地址路由到错误源的 proxy 钩子（数据错乱），`loadAsset` 读错源目录（wasm 源炸）。

回调方向：网关 drpy3 分支 → `Drpy3SpiderClient.proxyLocal` → `callDynamic('proxy', [params])`
五元组，120s 超时（wasm 解密源特批）→ 通。

---

## 七、修复方案（按优先级；**本文档不含实现**）

### P0：一次性统一改齐（用户拍板「要改就统一改」）

**P0-a 统一帮助函数**（§一条款 1/2 的落地物）：
Dart 侧一处组装 `proxyBase(siteKey)` / `requestHost` / `mediaProxyUrl`，端口取
`LocalGatewayPort.value`，siteKey 强制编码；三引擎 + 网关 `_callPyProxy`/`_proxyParams`
全部改为消费它（消灭 `local_gateway.dart:184` 的 `port ?? 9978` 等散装兜底，即 H5）。

**P0-b py 六方法 env 注入**：`PySourceStore.envFor()` 从恒空改为经 P0-a 帮助函数组装：

```json
{
  "requestHost": "http://127.0.0.1:<port>",
  "proxyUrl": "http://127.0.0.1:<port>/proxy/<siteKey编码>/?do=py&extend=<ext编码>",
  "mediaProxyUrl": "http://127.0.0.1:<port>/mediaProxy",
  "ext": "<站点 ext 原样>"
}
```

约束（逐条实锚）：
1. 网关未启动回落空串（条款 4），不编造端口；
2. **instance key 一致性**（条款 6）：`_callPyProxy` 与六方法共用同一帮助函数，杜绝
   双实例分裂；升级后全源实例 key 变化重 init 一次属预期，验收别误判回归；
3. `&extend=` 去重：注入已带 `&extend=`，`_parse_env:185` 不会重复追加；
4. URL query 兼容性：注入形态 `.../proxy/<key>/?do=py&extend=...` 与影图壳
   `...proxy?do=py&siteKey=...` 同为「带 ? 的完整 query 基址」，源自适应拼接
   （红果漫剧 `_proxy_base` 的 `rstrip('&?') + ('&' if '?' in base else '?')`、
   drpy2.min.js 的 `+ '&url='`、hipy 弹幕的 `+ '&do=py&siteKey=...'`）都能续上；
   网关侧 siteKey 路径段优先、query 兜底双识别（`_handleProxy:103`），两种拼法都能路由；
5. 同步修订 `docs/plugin/PY-PLUGIN-DESIGN.md` §6.7（`proxyUrl 传空`）与 §6.9（V2 降级条款）。

**P0-c 硬编码清零**：按 §一 1.2 清单 H1→H6 逐条销账。注意 H1 双文件同步守卫、
H2 走本地资产覆盖或 fork（勿直改 pub 缓存——下次解析即被覆盖）。

### P1（同批顺手，行级）

- `Drpy3Service.call/callDynamic` 入口统一 `setActive(key)`（见 §六-2）；
- `PySpiderClient.proxyRaw` 与六方法共用同一个 env 组装帮助函数（消灭
  `_callPyProxy` 里第二份 env 字面量）。

### P2（增强，可选）

- **T3 源 PyUtil 桩**：不经 try/except 直接 `import PyUtil` 的 T3 源在 T4 环境
  （Chaquopy）模块加载即崩。可在 `engine/manager.py` 装载源前向 `sys.modules`
  预注册 `com/github/tvbox/osc/util` 全级桩包（`LOG.e→print`、
  `PyUtil.getProxy(flag)→注入的 proxyUrl`），把 T3 源加载崩溃面也兜住。
  继承 `base.spider` 的源（绝大多数）已被 try/except 保护，此项覆盖剩余少数。
- qjs/drpy3 引擎调用入口的"网关未就绪"明确错误态（§五可选建议）。

---

## 八、验收清单（P0 实施后）

1. **静态**：`flutter analyze --no-pub` 0 error；`dr2_assets_sync_test` 通过（H1 双文件
   同步）；env 组装帮助函数有最小单测（siteKey 编码/空 ext/网关未启动回落空串）；
   **硬编码扫描**：`grep -rn "9978" lib/ assets/ packages/test/lib/`（排除
   `local_gateway.dart` basePort 定义、注释与 md 文档）应零命中——统一约定条款 7 的机检。
2. **真机 py 链路**（DebugAutomation，禁坐标）：
   - 红果漫剧源（`tmp/code/红果漫剧.py` 放入 `/sdcard/dsplayer/spider/hipy/`）→ 详情 →
     播放**出画面**（代理链路全程活：getProxyUrl 有值 → localProxy 五元组回吐 →
     播放器走 127.0.0.1 网关）；
   - logcat 断言 `getProxyUrl()` 产物含 `/proxy/<siteKey编码>/`；`[py_plugin.manager]`
     的 `New Spider instance` 在同源六方法 + proxy 转发交错下只出现一次（instance key 稳定）；
   - hipy 弹幕/封面代理类源按同法抽一验证 `&url=` 拼接结果为完整 http URL。
3. **端口顺延专项**：人为占住 9978 启动 app（网关顺延 9979+）→ 三引擎源内
   `getProxyUrl()`/`getProxy()` 产物端口全部为实际绑定值，无一处 9978 残留——
   统一约定条款 2 的行为验证。
4. **回归**：qjs dr2 源（lazy 代理链）与 drpy3 央视频源播放不回归；多 drpy3 源聚合
   场景 getProxy 不串源。

---

## 附：三引擎注入对照总表

| 能力 | 基准（drpy-node） | py | qjs | drpy3 |
|---|---|---|---|---|
| 六方法期 getProxyUrl | env.proxyUrl 恒有值 | ❌ 恒空（envFor，P0-b） | ✅ getProxy→网关 | ✅ getProxy→网关 |
| siteKey 路由信息 | 路径段 /proxy/&lt;module&gt;/ | ✅（仅 proxy 转发链 env 有） | ✅ proxyBaseFor 内嵌 | ✅ _ServiceHandlers 内嵌 |
| 端口动态（统一约定 2） | 服务端自持 | ✅（proxy 链） | ✅ LocalGatewayPort | ✅ LocalGatewayPort |
| mediaProxyUrl / __mediaProxy | env + params 双注入 | ⚠️ 仅 proxy 转发链（P0-b 补齐） | ✅ _proxyParams | ✅ _proxyParams |
| __range | params 注入 | ⚠️ 仅 proxy 转发链 | ✅ | ✅ |
| localProxy 回调协议 | 五元组 + toBytes 1/2/3 | ✅ | ✅（proxy1/proxy2 双协议） | ✅（120s 特批） |
| 兜底无硬编码（统一约定 3） | — | ✅（无 JS 桩；T3 PyUtil 桩缺失 P2） | ❌ H1 必改 | ❌ H2 ×3 必改 |
| 实例/引擎隔离 | sha256(path\|proxyUrl\|ext) | ⚠️ 修复时注意 key 一致性（P0-b-2） | ⚠️ maxIdle=1 互斥（性能面） | ❌ _activeKey 并发串源（P1） |
