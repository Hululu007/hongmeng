# Web 源设计（HTML UI 自由源）

> 状态：部分实施（P0 已落地——T0 源接入 / T1 DsBridge+WebPane / T2 网关 /webResource+data: 落盘 / T3 批次 webresolve 播放链 / T4 全屏路由 / T5 收尾件，tv34 实测 + 小米真机播放链全绿；遗留 = TV 真机验收、Windows WebView2 PoC、#10 MPV 选核真机验证；逐项结果见 tmp/t3-implementation/REPORT.md） ｜ 最后更新：2026-10-11 ｜ 关联代码：lib/services/web/、lib/pages/web/、lib/services/site_service.dart ｜ 原型：[web-source-prototype.html](web-source-prototype.html)

## 〇、一句话定位

**Web 源 = api 指向一个 HTML 页面的「UI 即源」**。选中后，首页/点播页的分类区与内容区整体让位给 WebView 渲染；页面内 JS 通过壳子注入的 `window.ds` 桥调用壳子全部后端能力（免跨域请求、持久存储、打开点播详情页、拉起播放器、全屏接管……）。HTML 拿到 UI 自由，壳子拿到生态多样化——源作者可以完全自定义一个「比壳子原生 UI 漂亮十倍」的首页。

---

## 一、需求转译

原始诉求逐条落地为设计约束：

| # | 原始诉求 | 设计落点 |
|---|---|---|
| 1 | api 可以是在线 html / 本地 file:// html / 任意网页链接；type 类型在 TVBox 体系里就是 3 | TVBox type=3 家族 html 分支：`type==3 && html形态` 判定（§3.1），`sourceType='web'` |
| 2 | 像其他源一样在首页和点播页可选择 | 走现有 SiteController/site_picker 体系，新增 `web` 家族 tag |
| 3 | 选中后分类区+内容区全部让位给网页渲染 | HomePage/VodPage 的 `_content` 按 `isWeb` 整体替换为 WebPane（§五） |
| 4 | 支持全屏：占据换源位+底部导航，可取消 | 全屏=路由页方案 + `ds.fullscreen()` 桥（§六） |
| 5 | 注入全局 window 桥，HTML JS 可打开壳子点播详情页 | `window.ds` 桥协议（§四），`ds.openVod()` |
| 6 | 已有 webview 动作、文本预览 html 打开的页面也注入桥 | AppWebviewPage 统一 `DsBridge.attach()`（§八） |
| 7 | 桥封装 req 避免原生 fetch 跨域 | `ds.req()` 走壳子 Dart 侧 HTTP（§四 L1） |
| 8 | 目标：源多样化、UI 自由、社区生态 | 桥能力分层 + 市场分发 + 示例源 + 分期路线（§十、§十二） |

**命名说明（重要，2026-10-11 用户拍板正名）**：本源类型一律叫 **Web 源**——代码命名 `web_` 前缀（lib/services/web/、WebPane/WebStore/WebSourceStore 等）、源 key 前缀 `local_web_`、`sourceType='web'`。它归属 **TVBox 源配置 `type=3` 家族**（与 hipy `type==3 && api 含 .py` 同家族不同分支，判定同构：py 先判，未命中的 type=3 再判 html 形态——`isPy = type=='3' && api.contains('.py')` 旁边并列 `isWeb = type=='3' && html形态`），但对外叙述不再使用「T3」称谓（plugin_python 老注释把 hipy 叫「T3」的历史俗称与本文档无关）。本地/在线由 api 形态运行时区分，不做二元组——`web://` 可指向任意网页，形态判定留给运行时。

---

## 二、现有基建盘点（设计依据，均已核实）

| 基建 | 位置 | 对 Web 源的复用 |
|---|---|---|
| 源模型 `T4Site.sourceType` | `lib/models/t4/t4.dart:67`（取值表 ：59-66，引擎 getter :86-104） | 新增 `'web'` 取值 + `isWeb` getter |
| 源解析判定 | `lib/services/site_service.dart:1060-1124`（`_parseConfigInto`） | 新增 Web 源判定分支 |
| 换源弹层家族 tag | `lib/pages/common/site_picker_sheet.dart:22-71`（`matchSiteFamilyTag`） | 新增 `'web'` 家族 |
| WebView 封装 | `lib/pages/common/webview_page.dart`（flutter_inappwebview，Auth/错误页/host 白名单/PopScope 历史回退齐全） | WebPane 与 AppWebviewPage 共用注入工厂 |
| WebView 插件 | fork 版 `flutter_inappwebview`（pubspec.yaml:93，Android+Windows WebView2 双端）；嗅探 Windows 已用 headless（sniff_runner.dart:92-159） | 双端统一载体；Windows JS handler 完备性是 P1 验证点 |
| 本地网关 file 通道 | `lib/services/gateway/local_gateway.dart:325-378`（`serveFile`，fileProxyRoot 放行根 ：300/:170-184，Content-Type 映射 :385-409） | 本地 Web 源经 `gatewayUrlOf(file://)` 转 http 加载，相对资源同源直解 |
| mediaProxy | `lib/services/gateway/media_proxy_isolate.dart`（query `url/headers`） | `ds.res()` 资源代理直接包装 mediaProxy URL，零新通道 |
| req 注入范式 | `packages/tvbox_core/lib/src/host/host_api.dart:77-134`（qjs `_http`：method/headers/data/postType/timeout/redirect/buffer + `{code,headers,content}` 返回） | `ds.req` 参数/返回对齐此契约，源作者心智一致 |
| 详情页打开 | `lib/pages/common/vod_entry.dart:60-129`（`openVod`）+ `lib/pages/action/action_entry.dart:146-182`（`__detail__` 特殊动作先例） | `ds.openVod()` 最终汇入 `openVod` |
| 动作 webview 类型 | `lib/pages/action/action_page.dart:90-100` → `Routes.actionWebview` | 打开即注入桥（§八） |
| 文本预览 html | `docs/t4/TEXT-PREVIEW-ACTION-DESIGN.md` §2.3：html → type=webview 走 AppWebviewPage | 同上，天然收编 |
| 壳子结构 | `lib/pages/shell/shell_page.dart:469-479`（`_pages` + LazyIndexedStack）、home_page.dart:208-317 / vod_page.dart:149-198（内容区） | WebPane 插入点 |
| 安全区/全屏 | `fullscreen.dart` 的 hide/showSystemBar 对（CLAUDE.md 已知坑条目） | 全屏页系统栏管理复用 |

**不做的事（YAGNI 前置声明）**：不做 iOS；不做权限细分系统（P2 观察）；不复刻 FongMi WebHome 全量 API——fm 兼容层只实现**标杆源实际用到的触点子集**（§十四矩阵），ds 才是规范 API；不新增图片/分片代理通道（mediaProxy + /webResource 别名够用）。

---

## 三、源接入规范

### 3.1 api 形态与判定

```text
type=3 && api 以 .html/.htm 结尾        → Web 源（在线 https?:// 或本地 file://）
type=3 && api 为 web:// 前缀            → Web 源（显式声明，任意网页链接，含无后缀 API 站点）
```

- **判定与现有 `isPy` 完全同构**：`site_service._parseConfigInto` 里 `typeStr=='3' && api.contains('.py')`（:1071）命中 py；未命中 py 的 type=3 再进 html 形态判定（`.html/.htm` 后缀或 `web://` 前缀）——**py 先判**，防 `.html.py` 之类极端文件名误判。
- 手动添加源：api 直接填 `web://…` / `file://…` / `https?://…/xxx.html`，type 缺省按 3 处理（addManualSite 补 `sourceType='web'`）。
- 判定函数独立成 `isWebApi(String api)` 纯函数（site_service 内），供导入自动路由（`import-auto-route`）、手动添加与 spider/html 扫描复用；新格式接入须同时登记自动路由与 manifest MIME 两处（既有铁律）。
- 导入 TVBox 配置：`type=3 + html 形态` → 自动路由为 Web 源（import-auto-route 新分支，与 py→hipy / js 嗅探 cat 的自动路由同款地位）。

### 3.2 本地源目录与自动扫描

```text
/sdcard/dsplayer/spider/html/<源名>.html           ← 单文件源（自动扫描）
/sdcard/dsplayer/spider/html/<源名>/index.html     ← 目录包源（自动扫描，css/js/img 同目录）
<appSupport>/sdcard/dsplayer/spider/html/          ← Windows（PC 扁平数据根，PC-paths 口径）
```

- **自动扫描加载**（dr3-local 扫描入库同款机制，`Drpy3SourceStore` 为范式）：启动/进入源管理时扫描目录，单 html 文件与含 `index.html` 的目录包各注册为一个源；key 前缀 `local_web_`（对齐 `local_drpy3_*` 惯例）；文件删除 → 源自动移除（软删回收站语义沿用 source-check 体系）。
- **手动添加**：api 填 `web://` / `file://` / `https?://` 任意网页路径，不经扫描、key 独立。
- 网关 `fileProxyRoot`：Android 默认 `/storage/emulated/0/`、Windows `appSupport/sdcard/dsplayer/`——`spider/html/` 天然在放行根内，**零网关改动**。
- 加载时 `gatewayUrlOf(file://…)` → `http://127.0.0.1:<port>/file/<逐段编码路径>`：绕开 WebView 对 file:// 的同源限制，相对路径 css/js/img 同源直解（目录包形态的相对资源因此必须走目录包约定）。
- 市场分发的 zip 包：解包落 `spider/html/<pkg>/`，**包根必须有 `index.html`**；api 声明为目录路径（目录形态自动补 `/index.html`）。
- 手动导入单 html 文件：拷入 `spider/html/manual/<md5>.html` 再引用（文件直接 file:// 引用也可以，但相对资源会断——导入时检测同目录资产并提示打包为目录/zip）。

### 3.3 在线源

直接加载原始 URL（WebView 自有网络栈）。源配置 `headers` 里的 `User-Agent` 注入 WebView UA（iaw `initialSettings.userAgent`）；其余 headers 一期忽略（Cookie 场景 P2 经 `ds` 侧 CookieManager 桥补）。

### 3.4 换源 UI 接入

- `site_picker_sheet.matchSiteFamilyTag` 新增 `'web'` 家族（`sourceType=='web'` 或 api 形态命中）；`kSitePickerFixedTags` 追加 `'web'`。
- Web 源在弹层中的可用性恒为 true（无引擎依赖——qjs/dr3/cat 需要 qjs 已装，Web 源只依赖 WebView，Android 恒有，Windows WebView2 缺失时标记不可用并给 reason）。
- 首页源（homeSite）与点播源（current）互相独立，与现有语义一致：可以首页用 Web 源、点播用 T4，或两边都是不同 Web 源。

---

## 四、桥协议（`window.ds`）

### 4.1 传输层

- 载体：`InAppWebView.addJavaScriptHandler('dsBridge', …)` **单 handler + 信封**。注入侧 JS（`ds.js`，`initialUserScripts` @ `AT_DOCUMENT_START`，早于页面任何脚本）把信封包装成 Promise API。
- 信封：`{seq, ns, method, args}` → 返回 `{seq, ok, data?, error?}`。handler 侧 async 直接支持（iaw Android 返回 Future 即 Promise）。
- 注入工厂：`DsBridge.attach(InAppWebView, {siteKey, scope})`——WebPane / AppWebviewPage / 未来任何 WebView 共用；scope 取 `home / vod / action / preview`。
- 兼容别名：**`window.fm` 与 `window.fongmiBridge`** 与 `window.fongmiClient` 由 ds.js 在 `AT_DOCUMENT_START` **同步**定义（标杆源的 head polyfill 第一行就探测它们，注入晚了会整页掉进浏览器降级分支）。别名不是`window.ds` 的简单代理，而是一层带适配的 FongMi 语义壳——**完整规格见 §十四**（由标杆源 `tmp/todo/bilibili.html` 全部触点反推驱动，验收基准见 §十五）。
- 就绪事件：`ds.js` 末尾同步 `dispatchEvent(new Event('dsready'))` 与 `new Event('fmsdk')`（后者是 FongMi 生态页的 boot 信号，标杆源在等它）；页面规范写法 `window.addEventListener('dsready', boot)` + 兜底 `if (window.ds?.ready) boot()`。

### 4.2 API 分层总览

```text
L0 环境   ds.env（同步只读快照）  ds.on/off(evt,cb)  CSS 变量 --ds-*
L1 网络   ds.req(url, opt) → Promise<resp>          ds.res(url, opt) → 代理URL(string)
L2 存储   ds.store.get/set/remove/keys(key, val, ns?)
L3 导航   ds.openVod(vod)  ds.play(spec)  ds.tab(name)  ds.back()  ds.search(kw)  ds.external(url)
L4 能力   ds.toast(msg)  ds.clipboard.get/set(text)
L5 UI    ds.fullscreen(bool)  ds.setTitle(str)
L6 数据   ds.currentSite()  ds.sites()            ← P1
```

### 4.3 L0 环境与主题

`ds.env`（同步对象，注入时生成 + `dstheme`/`dsviewport` 事件携带增量）：

```js
{
  version: '0.9.6',            // Constants.appVersion
  platform: 'android'|'windows',
  isTv: false,                 // FormFactor.isTv
  isDesktop: false,
  theme: { mode:'dark'|'light', primary:'#FF512F', isDark:true },
  safeInsets: { top:34, bottom:24, left:0, right:0 },   // 逻辑像素
  viewport: { width:392, height:783 },
  source: { key:'bili_demo', name:'哔哩示例', scope:'home' },  // 当前源 + 宿主作用域
  fullscreen: false,
}
```

CSS 变量（宿主在 WebView 根元素上维护，页面直接消费，`dsviewport` 事件通知变化）：

```css
--ds-safe-top / --ds-safe-bottom / --ds-safe-left / --ds-safe-right
--ds-theme-primary / --ds-dark(0|1) / --ds-font-scale
```

事件总线：`ds.on('dstheme'|'dsviewport'|'dsforeground'|'dsbackground'|'dsfullscreen', cb)`。宿主 Flutter 侧在 `AppLifecycleListener`、主题切换、窗口尺寸变化时 `evaluateJavascript` 派发。页面默认亮暗跟随壳子主题（文档建议源用 `prefers-color-scheme` + `dstheme` 双轨）。

### 4.4 L1 网络（核心卖点：免跨域）

`ds.req(url, options)` — 参数对齐 qjs `http` 契约（源作者一套心智两处用）：

```js
const r = await ds.req('https://api.example.com/list', {
  method: 'GET',                    // GET/POST/PUT/DELETE
  headers: { 'User-Agent': '…', Referer: '…', Cookie: '…' },
  data: { page: 1 },                // 非 GET body；配 postType
  body: 'raw=string',               // 原始 body 直传（不序列化，标杆源/fm 兼容用；与 data 同现时 body 优先）
  postType: 'json',                 // json | form | form-data
  responseType: 'json',             // text | json | base64
  timeout: 20,                      // 秒，默认 20
  redirect: 1,                      // 0=不跟随
});
// r = { ok, status, headers, body, error? }   body 按 responseType；error 为失败描述文本（fm 兼容层消费）
```

- Dart 侧实现：桥 handler 内独立 `HttpClient`（复用壳子 UA 常量与代理配置），**不走全局 Dio**——与 qjs `_http` 同构，天然绕过 WebView 同源策略（请求由 Dart 原生栈发出）。
- `responseType:'json'` 失败不抛（返回 text + ok=true），由页面自行 parse——qjs 范式「B 站 gson 严格模式会炸」的经验直接继承。
- 并发/超时上限：单 WebView 并发 16、单请求 60s 硬顶（防页面失控）。
- `ds.res(url, {headers})` → 返回 string：`http://127.0.0.1:<port>/mediaProxy?url=<enc>&headers=<b64json>`。图片/音频防盗链场景 `<img src=ds.res(pic,{Referer:…})>`；mediaProxy 已支持 headers 注入与 302，**零新网关通道**。

### 4.5 L2 存储

```js
await ds.store.get('watchlist', 'bili')          // ns 缺省=当前 siteKey
await ds.store.set('watchlist', JSON.stringify(x), 'bili')
await ds.store.remove('watchlist', 'bili')
await ds.store.keys('bili')                       // 列命名空间下全部 key
```

- 落 Hive `webStore` box（key = `<siteKey>::<ns>::<k>`），**自动进备份恢复体系**（GStorage/备份链路现成）。
- 网关 http 域下的 localStorage 端口耦合易丢，桥 store 是唯一推荐；`ds.js` 不拦截 localStorage（页面拿到的就是网关域原生 localStorage，可用但文档标注「不跨端口、不进备份」）。

### 4.6 L3 导航（打通壳子全部 UI）

```js
// ① 打开壳子点播详情页（全功能：选集/收藏/历史/换源/阅读器）
await ds.openVod({
  vod_id: 'bili_BV1xx', vod_name: '视频标题', vod_pic: 'https://…/cover.jpg',
  vod_remarks: 'UP主 · 12:34',                       // 可选角标
  vod_play_from: '最高画质',                          // 线路名
  vod_play_url: '1080P$https://…/1.m3u8#720P$https://…/2.m3u8',   // 集$URL#集$URL，多线路 $$$ 分隔
  headers: { Referer: 'https://bilibili.com/' },      // 可选，注入播放
  initialEpisode: '01 标题',                          // 可选，预选集名（fm 兼容层由 mark 字段映射来）
});
// URL 支持 webresolve:// 播放期惰性解析（§14.5）：'第1集$webresolve://<token>#第2集$webresolve://<token>'
// ② 轻播放：不进详情页，直接拉起播放器浮层（电视/单集场景）
await ds.play({ url:'https://…/live.m3u8', title:'电视', pic:'', headers:{…}, format:'hls' });
// ③ 壳子 tab 导航
ds.tab('home'|'vod'|'live'|'search'|'shelf'|'profile');
// ④ 宿主返回（等效遥控 BACK：WebView history 优先，否则退宿主）
ds.back();
// ⑤ 聚合搜索
ds.search('关键词');
// ⑥ 外部打开（系统浏览器），WebView 内不做跨域导航时用
ds.external('https://www.bilibili.com/video/BV…');
```

- `openVod` 最终走 `openVod()` 统一入口（DetailArgs），`vod_play_url` 格式与 T4 协议一致（`名$url` `#` 连接、`$$$` 分线路）——源作者已是 T4 源作者时零学习成本。
- `ds.play` 走 DetailController 宿主层之外的轻量播放通道：新建 `PlayerSheetRoute`（复用 kernel_view + 控制层），一期若嫌重可直接 `Get.toNamed(Routes.detail)` 包一个单集 vod（**一期简化实现**，P2 出独立轻播放面板）。
- 返回值统一 `{ok}`；打开详情页成功后宿主自动将 WebPane 压栈（返回时回来，状态保留）。

### 4.7 L4/L5 能力与 UI

```js
ds.toast('已加入书架');
await ds.clipboard.set('text');  const s = await ds.clipboard.get();
await ds.fullscreen(true);       // 请求进入全屏（§六）；false 退出
ds.setTitle('哔哩示例 · 热门');   // 同步宿主标题（WebPane 浮层/AppWebviewPage AppBar）
```

### 4.8 事件与安全

见 §七（安全模型）、§九（TV）。桥 handler 闭包绑定**当前 WebView 实例 + siteKey**：A 源的页面拿不到 B 源的 store，也无法在未注入桥的 WebView 里调用任何能力——桥的作用域天然是「每个 WebView 一个沙箱」。

---

## 五、宿主架构

### 5.1 组件与落点

```text
lib/services/web/
  web_source_store.dart  ← spider/html/ 目录扫描入库（范式=Drpy3SourceStore，key 前缀 local_web_）
  web_bridge.dart        ← DsBridge：handler 注册表 + ds.js 脚本常量 + attach() 工厂 + fm 兼容层（§十四）
                         + WebResolveRegistry：webresolve:// token → 源 WebView/ep 句柄（§14.5）
  web_host_controller.dart ← GetxController：rxFullscreen/rxTitle/rxProgress + 实例注册表
lib/pages/web/
  web_pane.dart          ← WebPane(StatefulWidget)：源信息头（源名换源+三点菜单）+ InAppWebView + 全屏入口
  web_fullscreen_page.dart ← 全屏路由页（独立 WebView，#fs=1）
```

挂载点（内容区整体替换）：

```text
home_page._content  → 首页源.isWeb ? WebPane(scope:home)  : 原「推荐+分类+网格」
vod_page._content   → 点播源.isWeb ? WebPane(scope:vod)   : 原「源头部+分类chips+分页网格」
```

- **替换粒度 = 整个内容区**（含分类区），与需求原文一致；壳子的底部导航/Rail 在 normal 态保留，全屏态让位（§六）。
- LazyIndexedStack 天然保活两处 WebPane；**实例策略**：每页各自一个 WebView（首页/点播独立状态），切换离开 Web 源时销毁实例释放内存，切回重建（HTML 规范要求 boot() 可重建，见 5.3）。不做跨页单实例迁移（WebView reparent 风险高、收益小）。

### 5.2 页面状态与生命周期

```text
onWebViewCreated   → DsBridge.attach + initialUserScripts(ds.js)
onLoadStart        → rxProgress=0
onProgressChanged  → rxProgress
onTitleChanged     → rxTitle + ds.setTitle 回显
onLoadStop         → evaluateJavascript('ds._emitEnv()') 环境补发
android/窗口回退    → PopScope 分层（§6.3）
onExitWindow?/离开源 → dispose（实例销毁，桥随 WebView 生命周期）
```

### 5.3 页面规范（写给源作者，文档+示例源落地）

1. **boot() 可重建**：页面必须支持无状态全量重建，跨会话状态经 `ds.store` 持久化——宿主会在「切换源回来」「全屏进出」「内存回收」时重建 WebView。
2. **透明背景可选**：`<html data-transparent>` 或 meta 声明时宿主 WebView 不设底色（壳子壁纸透出，参考半成品的 `background:transparent` 实践）；默认给主题底色防白闪。
3. **不要裸 fetch 跨域**：同源资源随意，跨域数据一律 `ds.req`。
4. **TV 焦点自管理**：见 §九。

### 5.4 源信息头与菜单（2026-10-11 用户拍板改版）

非全屏态：普通源 `_sourceHeader` 同位形态的头部导航——源名（点击换源，home scope 换首页源/vod scope 全局切换）+ 副行页面标题回显 + **右侧三点菜单按钮在栏内**（原悬浮浮钮收敛进 header，不侵入 WebView——HTML 内容区完整让位给页面）。菜单内容不变：

- 菜单：刷新 / 全屏 / 源信息（名称+api+桥版本）/ 退出源（切回上一个非 Web 源）。
- UiActions 注册：`web.menu / web.reload / web.fullscreen / web.exit`（自动化与 TV 遥控入口，遵守「发现不好自动化的地方先注册 id」铁律）。
- 全屏路由页保留右上悬浮三点（全屏态无 header，浮钮是唯一常驻安全阀——页面把用户「困住」时永远有物理出口）；TV 上 header 菜单钮与全屏浮钮参与 D-pad 遍历（Flutter 层控件，天然支持）。

---

## 六、全屏设计

### 6.1 语义

```text
normal    ：WebPane 占据首页/点播页内容区，壳子底栏/Rail/状态栏照常
fullscreen：Web 源独占整屏（底栏/Rail/状态栏全部让位），页面自身决定一切 chrome
```

进入通道三条：`ds.fullscreen(true)`（页面主动）/ header 菜单与全屏浮钮 `web.fullscreen` / `debug_automation action webfs`（自动化）。退出三条对称 + **BACK 分层**。

### 6.1b 按源「默认全屏打开」（2026-10-19）

**需求**：用户希望「从别的源切到某个 Web 源时，它自己就进全屏」——免每次手动按全屏钮。

**存储**：`SiteController.webFullscreenKeys`（按源 key 的独立键集，落 site box
`webFullscreenDefaultKeys`，自动进 SiteBackup 快照）。**刻意不进 `T4Site`**——
与 `disabledSiteKeys` 同理由：接口源 `refreshProfile` 会整体覆盖站点字段、
合成视图 `_rebuildSites` 重建频繁，字段化必丢；键集按 key 存天然跨刷新稳定。
删源进回收站时同步清标志（恢复回来是默认关，不制造「莫名全屏」迷惑态）。

**触发点**：`WebPane` 的 post-frame 一次性判定 + 壳 tab 切换监听（补冷启动
场景——IndexedStack 会构建全部 tab 页，点播/特化 tab 的 WebPane 在后台就
initState 了，此时不可见不弹，用户之后切过来才补触发）。两者最终都调
`shouldAutoOpenFullscreen(isWeb, flagOn, hostVisible, currentRoute, shellRoute,
fullscreenRoute)`——**五条同时成立**才推 `/web-fs`：

1. 该源 `isWeb`（非 Web 源即便误入键集也不生效）；
2. 该源勾了默认全屏；
3. **本 pane 所在 tab 是当前可见 tab**——首页/点播两个 WebPane 在壳
   `LazyIndexedStack` 里同时常驻（冻结的是 widget 实例，Element 仍在），
   少了这条两个 pane 会各推一次全屏、并把用户正在看的别的 tab 顶掉；
4. 当前路由是壳页 `/`（启动期免责声明/更新日志等弹层占路由时不算）；
5. 当前不在 `/web-fs`（防叠栈）。

不满足④时按 120ms 步进有限重试（上限 12 次 ≈1.5s）兜「启动期路由未就绪」；
可见性不满足则**不重试**（交给 tab 监听，避免迟到定时器二次弹全屏）。

**一次性语义**（`_autoFsDone`）：每个 pane 实例最多自动进一次。用户从全屏
退出后停留在小窗、反复切 tab 回来，都不会再被弹进去——符合「切源进去才
全屏」而非「永远离不开全屏」。反过来，开关在本次停留中才打开时也不会立刻
弹（需重新切源），与菜单文案「切到本源时自动全屏」一致。

**设置入口四处**：
- Web 小窗 header 链接钮（语言图标）菜单 → 「默认全屏打开」开关
  （`site` 参数传入时才显示）；
- Web 全屏浮钮菜单 → 同一开关（体验后当场决定更贴合决策场景）；
- **换源长按菜单**（`site_actions_sheet`）→ 「默认全屏打开」（切源那一刻
  就能决定「这个源以后全屏用」）；
- 设置-源管理 → 源条目 ⋮ 菜单（手动源卡与接口源行都已接）；
- 自动化：`action webautofs [on|off]`（无参 toggle，作用对象 = 当前活跃
  Web 源：点播 current 优先、回退首页源）；MCP 侧另有结构化工具
  `site_web_fullscreen`。

**不做**：同一源在「首页/点播」两个位置不区分（标志按源 key 唯一）；不做
「每次都强制全屏」（那会让用户无法停留在小窗布局，与 6.1 的 normal 语义冲突）。

### 6.2 实现：全屏路由页（一期）

- `Get.toNamed('/web-fs')`：Scaffold 黑底 edge-to-edge + 独立 InAppWebView 加载同一 URL（带 `#fs=1`），ds.js 注入时 `env.fullscreen=true`；页面读 hash 自行进入全屏布局。
- **状态重建成本由 HTML 规范消化**（5.3 第 1 条）——这是刻意的取舍：WebView widget 迁移/reparent 在 iaw 双端行为不一致，路由重建是零风险方案；参考 FongMi WebHome 全屏同样是 Activity 级重建。
- 小窗实例：全屏期间 keepAlive 冻结（不 dispose），退出全屏即回。
- P2 优化项：Overlay 提升方案（WebPane 以 OverlayEntry 常驻壳根，全屏只放开约束）实现无感切换；在 P0 验证桥/生命周期稳定后再做。

### 6.3 BACK 分层（TV/手机一致）

```text
全屏中：
  1. 桥征求：页面监听 'dsback' 且 preventDefault → 交给页面（TV 页面自消化）
  2. WebView canGoBack → goBack()
  3. 全屏态 → 退出全屏（pop 路由）
非全屏：
  1. 桥征求（同上）  2. canGoBack → goBack()  3. 壳子既有返回语义
```

实现 = WebPane/全屏页 `PopScope(canPop: 条件)`（BACK 管线铁律：只消费 KeyDown 放行 KeyUp 会被引擎兜底 popRoute——一律走 PopScope）。`dsback` 征求通过 `evaluateJavascript` 异步询问 + 250ms 超时兜底（TV 低端机防挂死）。

### 6.4 系统栏

全屏页进入时 `hideSystemBar()`、退出 `showSystemBar()`（fullscreen.dart 现成对，禁止裸调 SystemChrome——已知坑）；挖孔屏左缘避让交给 WebView 全幅布局（shortEdges 已在 styles.xml 配好）。

---

## 七、安全模型

| 面 | 策略 |
|---|---|
| 桥作用域 | handler 闭包绑定 WebView 实例+siteKey：未注入桥的 WebView 无 `window.ds`；A 源页面无 B 源 store |
| 导航白名单 | 主 frame 同域自由导航；跨域 → 内联确认条（「离开源页面？」），记住选择存 store；iframe 不限（页面自决）。复用 webview_page 的 allowedHosts 机制 |
| 网络信任级别 | `ds.req` 不设目标白名单——与 py/qjs/dr3 引擎同级信任（能装源 = 信任该源发请求），一致且不做双标 |
| store 隔离 | key 强制 `<siteKey>::` 前缀，桥参数 ns 仅作二级命名空间 |
| 文件面 | 本地源只经网关 file 通道（放行根闸门现成），页面拿不到任意路径读 |
| 困住兜底 | 宿主浮钮不可被 HTML 隐藏（5.4）；加载失败页给「刷新/退出源」双钮 |
| 明确不做 | 不做权限细分/授权弹窗（P2 观察）；不覆写页面 CSP；不做 JS 白名单审计 |

---

## 八、webview 动作与文本预览的桥注入

用户明确要求「已有的 webview 动作、文本预览 html 也要注入桥」：

- `action_page` type=webview/browser → `Routes.actionWebview` → `AppWebviewPage`：initState 时 `DsBridge.attach(controller, siteKey: 源上下文, scope: action)`。siteKey 来源：站源动作=该源；全局动作=当前源。
- 文本预览 html（TEXT-PREVIEW-ACTION-DESIGN §2.3 已定走 AppWebviewPage）：同上自动获得桥——**源作者可以用 action 打开自己的 html 工具页（说明文档/控制台/配置向导）并直接复用 `ds.req` 免跨域**。
- AppWebviewPage 桌面（Windows）降级链不变（外链浏览器）；桥注入仅在内嵌 WebView 生效时可用。

---

## 九、TV 与焦点

- WebView 获焦后方向键进 HTML：**D-pad 焦点导航由源自实现**（`tabindex` + focus 样式，参考半成品的 `.sug-hit:focus` 实践）；宿主不抢焦点（WebPane 外层 Focus 仅拦截 BACK，`canRequestFocus: false` 铁律不适用——WebView 本身需要焦点）。
- 壳子浮钮（5.4）是 Flutter 控件，天然参与遥控遍历——TV 用户永远能按到「退出源/全屏」。
- `dsback` 征求协议（6.3）让 TV 页面可以自消化 BACK（如关闭页面内弹层）。
- 性能预算（写进源作者文档）：TV 盒子（RK3566）上 WebView 软渲，建议首屏 DOM ≤ 300 节点、图片懒加载、避免大面积 backdrop-filter。
- 验收机：当贝 MAX1（TV 判定真机）+ tv34（布局）。

---

## 十、平台矩阵

| 能力 | Android 手机/TV | Windows |
|---|---|---|
| WebView 内嵌 | ✅ iaw Android | ⚠️ WebView2（fork 已带，嗅探 headless 在用）；**可视内嵌+JS handler PoC 是 P1 第一件事** |
| ds 桥 | ✅ addJavaScriptHandler（Promise 直返） | PoC 通过则同 Android；不通则降级 console 通道（DSSNIFFER 同款前缀协议 + evaluateJavascript 回执），封装在 DsBridge 内部对 API 层透明 |
| ds.req / store / 导航 | ✅ | ✅（Dart 侧实现，平台无关） |
| 全屏 | ✅ | ✅（窗口原生全屏双底，PC 全屏路由根修已就位） |
| 市场分发 | zip source 包 | 同左（数据根已扁平化） |

---

## 十一、与现有体系联动清单

| 体系 | 接入 |
|---|---|
| 导入自动路由 | `isWebApi` 登记（type=3 + html 形态 → Web 源；新格式两处铁律：autoRoute + manifest MIME） |
| 本地扫描 | `spider/html/` 目录自动扫描入库（dr3-local 同款），key 前缀 `local_web_`，软删/回收站沿用 |
| 批量源检测 | source_checker 新 web 通道：HTTP GET api → 200 且 Content-Type text/html 即绿（一期），P1 升级为 headless 加载+桥 ping 计时 |
| 市场 | zip source 包（type=source 通道现成），落 `spider/html/`；market.json 无新字段 |
| debug_automation | `action site <名>`（按名切源，Web 源天然生效）/ `webfs`（全屏开关）/ `webapi <url>`（快捷配 Web 源）；WebPane 注册 UiActions id |
| 备份恢复 | webStore box 进 GStorage 备份链路；源 api 本身随 site box 走 |
| 示例源 | demo-sources 内置官方示例 Web 源（`demo-web/`：迷你影视墙 + 桥 API 演示面板），上架市场当「Web 源教程」 |

---

## 十二、分期实施

### P0 — Android 可用闭环（先点亮；**出口条件 = §十五标杆验收 #2/#3/#4/#6/#7 全绿**）
1. `sourceType='web'`：isWebApi 判定（type=3 + html 形态，py 先判）+ T4Site.isWeb + `_parseConfigInto` 分支 + matchSiteFamilyTag `'web'` + `spider/html/` 自动扫描入库（web_source_store）。
2. `lib/services/web/web_bridge.dart`：信封协议 + ds.js（L0-L5 全量注入，L6 留空桩）+ **fm 兼容层全量（§十四 14.1/14.2/14.6：全局对象/方法映射/CSS 变量与事件）**。
3. 网关两小项（§十四 14.3）：`/webResource` 别名路由 + `.mpd` MIME 确认。
4. `webresolve://` 播放期解析协议（§十四 14.5：哨兵 URL + play_resolver 钩子 + 注册表 + __dsResolver/__fmWebHomeInlineResolver 双查 + dash 预判选核 Exo）。
5. `data:` URL 落盘改写（§十四 14.4：.cache/web + LRU）。
6. `WebPane` + `WebHostController`：首页/点播内容区替换、本地网关加载、浮层工具条、UiActions、PopScope 分层。
7. 全屏路由页 `/web-fs`（§6.2）。
8. `ds.store`（Hive webStore box + 备份接入）。
9. AppWebviewPage 桥注入（§八）。
10. 标杆源入库跑通（bilibili.html 零改动拷入 spider/html/，§十五逐项）；demo-sources 示例 Web 源（开发期狗粮）。

### P1 — 生态与双端
1. Windows WebView2 PoC（JS handler 通不通定桥模式）+ 可视内嵌落地。
2. 源检测 web 通道升级（headless 加载 + 桥 ping）。
3. 市场 zip source 包链路走通 + 官方示例源上架。
4. TV 实测：MAX1 D-pad/BACK 分层/浮钮遍历 + 性能预算校准。
5. L6 数据 API（ds.sites/currentSite）+ dstheme 主题联动打磨。
6. `ds.play` 独立轻播放面板（若一期简化实现反馈不够用）。

### P2 — 展望（社区驱动后再排）
- Overlay 无感全屏；权限声明模型（源 meta `@ds-perm` + 首次授权）；ds.favorites/history 只读 API；Cookie 桥；Web 源市场专区与模板仓库。

---

## 十三、风险与开放问题

| 风险 | 处置 |
|---|---|
| Windows iaw fork 的 addJavaScriptHandler/initialUserScripts 完备性未知 | P1 第一件事 PoC；降级案已备（console 通道） |
| type=3 家族双分支（py/html）判定顺序 | `.py` 先判再判 html 形态，防 `.html.py` 类极端文件名误判；`isWebApi` 纯函数单点维护 |
| WebView 内存（双实例各 ~40MB） | 切源即销毁 + LazyIndexedStack 上限 2 实例；低端 TV 提示性能预算 |
| 恶意源用桥骚扰（弹 toast 循环/狂开详情页） | openVod/tab 节流（1s 窗口去重）；toast 速率限制 |
| HTML 源质量参差（白屏/死链） | 源检测通道 + 失败页「刷新/退出源」双钮 + 浮钮安全阀 |
| MPV 内核不支持 DASH（B 站正是 DASH） | resolver/format 判定 dash → **一次性预判选核 Exo**（persistPref:false，RTMP 同款机制）；桌面恒 MPV = Windows 上标杆源浏览可用、视频播放为已知限制 |
| 源页面被切走/销毁后详情页点 webresolve 集 | 注册表随 WebView dispose 失效 → 明确报错「源页面已关闭，请回到源页重试」；不做 resolver 快照持久化（P2 观察） |

**开放问题（实施前拍板）**：① 全屏路由页与壳子 RouteBackdrop 的组合（WebView 转场期黑帧可接受性）；② `ds.play` 一期是否直接简化为单集 openVod（倾向是）；③ webStore 是否纳入「清除缓存」的用户可见入口（倾向跟随现有数据管理页）。

---

## 十四、fm 兼容层完整规格（标杆源驱动，实施必须逐项落地）

> 本节由标杆源 `tmp/todo/bilibili.html` 的**全部桥触点反推**得出（行号为该文件实锚点）。实施完成的定义 = §十五验收清单全绿。触点矩阵：

### 14.1 全局对象（注入时机 = AT_DOCUMENT_START，同步可用）

| 触点（标杆源锚点） | 兼容行为 |
|---|---|
| `window.fongmiBridge \|\| window.fm`（:115，head polyfill 首行探测） | ds.js 定义两者为同一对象；存在即让页面进 `fm-native` 分支 |
| `window.fongmiClient.isLeanback`（:116/:2770） | `fongmiClient = { isLeanback: ds.env.isTv }`（TV 形态页走 `fm-tv` 大焦点样式） |
| `window.fm.req` 存在性（isNative 判定 :1409/:1569/:2766） | fm.req 必须为函数（哪怕内部转发 ds.req）——它是「是否原生环境」的探针 |
| boot 信号：`fmsdk` 事件 / 1200ms 兜底（:2785-2786） | ds.js 安装完同步 dispatch `fmsdk` + `dsready`；1200ms 兜底前必须就绪 |

### 14.2 方法映射

| 触点 | 标杆源用法 | 兼容实现 |
|---|---|---|
| `fm.req(url, opt)` :1474 | `{method, headers, body, responseType:'text', timeout:20}` → `{ok, status, error, body}` | 直转 `ds.req` 同名参数（body 原样传）；返回补 `error` 字段 |
| `fm.cache.get(k, ns)` / `set(k, v, ns)` :1605-1606 | ns='bili' 二级命名空间 | 参数序与 ds.store 完全一致（key, [val,] ns），直转 |
| `fm.res(u, {headers})` :1623/:1996/:2003 | **同步**返回代理 URL string；并当探测器用（见 14.3） | 直转 ds.res（本就同步）；**但返回的 URL 必须走 `/webResource` 路径形态**（14.3） |
| `fm.play(uri, title, {pic, wallPic, headers})` :2243/:2249/:2352/:2389 | uri 可能是 `data:application/dash+xml;base64,…` | 转 ds.play；**data: URL 先落盘改写**（14.4）；headers 注入播放 |
| `fm.vodInline({vod_id, vod_name, vod_pic, wallPic, vod_play_from, mark, episodes:[{name, url, resolve, pageUrl}]})` :2103/:2241/:2343/:2385/:2404 | **标杆源主播放路径**；episodes.resolve=true 表示 URL 是回传给 resolver 的提示（页面 URL 或 `meep://N` 索引），不是直链 | 转 ds.openVod：episodes 拍平 `名$url#名$url`；`resolve:true` 的集 → url 替换为 `webresolve://` 哨兵（14.5）；`mark` → `initialEpisode`；`wallPic`/`pageUrl` 忽略（无对应概念，日志记录） |
| `fm.ui.setChrome({mode:'edge', statusBarStyle, startup})` :2777 | 页面请求 edge 融合形态 | **no-op**：接受并 resolve（不拒绝，防页面 catch 报错刷 toast）；DsPlayer 无 chrome 模式概念，安全区已由 CSS 变量提供 |

### 14.3 `/webResource` 网关别名（硬需求，缺了 B 站分片全 403）

标杆源的 `gwUrl()`（:1995-2007）逻辑：B 站 CDN 分片强制校验 Referer，**分片必须经网关带头转发**；它用 `fm.res('https://example.com/probe.bin')` 返回的 string `indexOf('/webResource')` **探测网关基址**，命中才信任 fm.res 的代理 URL，否则手拼 `origin + '/webResource?url=…&headers=…'`。因此：

1. **网关新增 `/webResource` 路由 = mediaProxy 的别名**（`local_gateway._handle` 加一行分派；接受 `url` + `headers`(JSON 字符串) 查询参数，语义与 mediaProxy 完全一致，302 转发 isolate）。
2. **fm.res 返回的 URL 用 `/webResource` 路径**（`http://127.0.0.1:<port>/webResource?url=<enc>&headers=<enc>`），使探测命中；ds.res 自有 API 保持 `/mediaProxy` 路径（两路径同后端，无双轨）。
3. `serveFile` 后缀表确认/补齐 `.mpd → application/dash+xml`（data: 落盘后的 MPD 经 /file 通道分发，MIME 影响个别内核探测）。

### 14.4 `data:` URL 落盘改写（标杆源的 MPD 是 base64 内联的）

标杆源把自拼 DASH MPD 以 `data:application/dash+xml;base64,…` 直接当播放 URL（:2233/:2372/:2037）。Exo/video_player 对无后缀 data: URI 的内容类型推断不可靠，MPV 更不认。**桥侧统一改写**：

- `fm.play` / `fm.vodInline` / resolver 返回值中凡 `data:` 开头的 URL → 解码落盘 `<放行根>/dsplayer/.cache/web/<uuid>.mpd`（Android `/storage/emulated/0/dsplayer/.cache/web/`，Windows `<appSupport>/sdcard/dsplayer/.cache/web/`，天然在 fileProxyRoot 内）→ 返回网关 `/file/` URL（真后缀 `.mpd` 触发 `exo_kernel._formatHintOf` 的 DASH 提示）。
- 缓存目录 LRU（上限 64 文件 / 100MB，进 WebPane dispose 清扫）；MPD 内部 BaseURL 是绝对 gwUrl 网关地址，落盘不影响分片。

### 14.5 `webresolve://` 播放期惰性解析协议（标杆源核心播放语义，P0 必做）

标杆源推多集列表时每集只给 `{name, url:页面URL或meep://N, resolve:true}`，真正的流地址在**用户点集那一刻**由页面里的 `window.__fmWebHomeInlineResolver(ep)`（:2011，**async**，内部现请求 B 站 playInfo + 拼 MPD + warming 去重）返回 `{url, format?, headers?}`。协议设计：

1. **哨兵 URL**：`vodInline` 兼容层把 `resolve:true` 的集映射为 `名$webresolve://<token>#…`；token 即 (siteKey, 原始 ep 对象) 的注册句柄。
2. **播放路径钩子**：`play_resolver`/DetailController 播放链识别 `webresolve://`（与 `webview://`/`video://` 嗅探前缀同一挂点、同一出口 retag 范式）→ 委托 `WebResolveRegistry.resolve(token, ep)`：
   - 注册表持有源 WebView 实例引用（含全屏路由页期间被冻结的小窗实例——evaluateJavascript 对冻结但未 dispose 的 WebView 依然有效）；
   - 执行 `window.__dsResolver?.(ep) ?? window.__fmWebHomeInlineResolver?.(ep)`，await Promise（iaw evaluateJavascript 天然返回 Promise 结果）；返回 null → 报错「该集无可用流」；20s 超时；
   - 返回 `{url, format, headers}` → data: 落盘改写（14.4）→ format 判定 dash → **一次性预判选核 Exo**（persistPref:false）→ 起播。
3. **规范名 `window.__dsResolver = async (ep) => ({url, format?, headers?})`**：ds 生态源的正规注册方式（`ds.openVod` 直接写 `webresolve://` 时回查它）；`__fmWebHomeInlineResolver` 是 fm 兼容回退名。两个都查，先 ds 后 fm。
4. **生命周期**：WebView dispose（切源/退出页面）→ 注册表摘除 → 详情页再点 webresolve 集报「源页面已关闭，请回源页重试」（明错，不静默转圈）。

### 14.6 CSS 变量与事件（与 ds 命名双轨注入，值同源）

| 触点 | 兼容注入 |
|---|---|
| `--fm-safe-top/bottom/left/right`（:150-160/:928） | 与 `--ds-safe-*` 同值双注入（clampSafeTop :2741 直接消费） |
| `--fm-status-bar-height`、`--fm-chrome-mode`（:2748-2750） | 前者=真实状态栏高；后者恒 `edge`（WebPane 本就是 edge-to-edge 形态，页面 clampSafeTop 走对分支） |
| `--fm-web-height`（:178） | WebView 实际 CSS 高度 px；随 `fmviewport` 事件更新 |
| `fmviewport` 事件（:2768） | 与 `dsviewport` 同时机双派发 |

---

## 十五、标杆源验收（tmp/todo/bilibili.html，P0 出口条件）

把 `tmp/todo/bilibili.html` 原样拷入 `/sdcard/dsplayer/spider/html/bilibili.html`（**零改动**），扫描入库后逐项验收。全绿 = Web 源 P0 完成：

| # | 验收项 | 触点锚点 | 预期 |
|---|---|---|---|
| 1 | 入库与展示 | §3.2 扫描 | 换源弹层 web 家族见到「bilibili」，图标/名称正常 |
| 2 | 原生态识别 | :115/:2785 | `root.className` 含 `fm-native`（head polyfill 同步探测命中）；boot 走 native 分支不落 1200ms 兜底 |
| 3 | 首屏数据 | fm.req :1474 | 推荐流 20 条真实数据（非浏览器降级的 CORS 白板）；WBI 签名 md5 走通 |
| 4 | 图片防盗链 | fm.res :1623/:2003 | 封面全部出图（经 /webResource 代理带头） |
| 5 | 偏好持久化 | fm.cache :1605 | 设置 cookie/画质 → 杀进程重开仍在（t3_store + 备份链路） |
| 6 | 单视频推送播放 | vodInline :2241 | 打开壳子详情页，单集 DASH 落盘 .mpd 起播（Exo），mark 预选集生效 |
| 7 | 推送全部（多集惰性解析） | pushList :2081 + resolver :2011 | 「推送全部」→ 详情页 200 集；点任意集 → resolver 现解析起播；连续快点两集不重复解析（warming 生效） |
| 8 | 电视 | playLive :2335 | 电视 tab 点卡片起播（HLS/FLV，headers 注入） |
| 9 | 网关探测 | gwUrl :1995 | logcat 确认 gwUrl 走 fm.res 分支（`/webResource` 探测命中），非手拼 origin 分支 |
| 10 | DASH 选核 | play_resolver 钩子 | MPV 内核全局设置下点 B 站视频 → 本次播放自动切 Exo（一次性，不改全局设置） |
| 11 | 安全区 | clampSafeTop :2741 | 顶栏不与状态栏重叠（`--fm-safe-top` 生效）；全屏进出后仍正确 |
| 12 | BACK/导航 | :2330 注释语义 | 详情页返回回 WebPane 状态保留；Web 源内搜索建议/设置面板开合正常 |
| 13 | UiActions/自动化 | §5.4 | `action site <名>` 切源、`webfs` 全屏、`web.menu/reload/exit` 可驱动 + 截图核对 |
| 14 | Windows 现状 | §十 | 浏览/列表/封面/详情页全通（WebView2）；视频播放标灰为已知限制（恒 MPV 无 DASH），记录进 RELEASE 已知问题 |

**实施提示（给后续 agent）**：标杆源里 `--fm-web-height`、`fongmiClient.isLeanback`、`fm.ui.setChrome` 都是「有则用、无则降级」的渐进增强，标杆验收的硬门槛是 #2/#3/#4/#6/#7（缺一即兼容层不完整）；#10/#14 是已知限制项不是 blocker。若某触点行为与本文档描述不符，以标杆源实际代码为准回改本文档（本节锚点即证据链）。


---

## 十六、页面增强器与「提取本页播放」（2026-10-11 定稿）

**两个入口，一套协议**：第三方 CMS 站零改造变 Web 源。

### 16.1 页面增强器（Booster，ext 注入脚本）

源配置：`api=web://https://站/` + `ext=JS 脚本`（本地路径 / http URL）。
框架侧 `WebBooster`（web_booster.dart）在 onProgressChanged≥40（挑战站
onLoadStop 可能永不来——wbbb1 进度卡 <100 实锤）与 onLoadStop/
onUpdateVisitedHistory 注入；脚本自幂等（`window.__dsBooster` 守卫），
可用全套 ds/fm 桥。脚本职责自由（注入按钮/提取推送/注册 resolver）。

**分发形态 `*.web.json`**（spider/html/ 下）：`{"name","api","ext"}` 清单
= 一个注入型源；ext 空且同目录存在 `<同名>.js` 自动挂（零路径耦合）。

### 16.2 「提取本页播放」（WebPane 头部三点菜单，通用兜底通道）

壳子层按钮 100% 可靠、免 ext 免注入——**手动添加的任意 web://CMS 站
可用**。点击后 Dart 侧在当前 WebView 执行 `kCmsExtractPlayJs`
（web_extractor.dart）：页面已有 `__dsBoosterPush`（booster 定制）优先
调它，否则跑内置通用提取器——选择器家族按命中集数取最优（MacCMS V10
module-play-list / stui 海螺 / playlist 泛兜底），提取线路+选集 →
`fm.vodInline` 推壳子详情页（多线路 `lines` 拍平 `$$$`）。

### 16.3 resolver 三段式提流（`__dsResolver`，页内执行）

1. **直链**（.m3u8/.mp4）→ direct
2. **页内 fetch 快路径**（无挑战站一发即中；fetch 带 WebView 会话 cookie）
3. **`webview://播放页` 兜底** → play_resolver retag 进既有嗅探链
   （SniffRunner 劫持 fetch/XHR 抓流，parse:1 同款基建；嗅探 WebView
   已放开 requiresUserGesture）

### 16.4 已知限制（2026-10-11 实测）

- **wbbb1.com 嗅探兜底暂不通**：站自研 403 挑战（首载 403 + JS 跳转），
  嗅探 WebView 首载 403 后挑战 JS 未产生导航（onNavigationRequest 零触
  发实锤，30s 超时取消）；提取/推送/详情页链路全通，站内播放正常——
  嗅探器对挑战站的首载处理待专项（[SNIFF] nav 诊断日志已就位）。
- 无挑战/明文 player_aaaa 类 CMS 站全链路可用（fetch 快路径直提）。

### 16.5 lazy 解析规则（站点定制直链，2026-10-11）

**约定**：booster/注入脚本注册 `window.__dsLazy = async (pageUrl) =>
({url, headers}) | null`——resolver 链**最优先**尝试（直链 → lazy → 页内
fetch → webview:// 嗅探四段式）。移植自站点 py 源的完整解密链可全 JS 化：
挑战纯算法解算（正则提 key/value → md5(ord+1) → yanzheng 端点换 cookie，
同源 fetch credentials 自动带）/ RC4+MD5 签名调解析 API（跨域 POST 走
`fm.req` 代理——Dart 侧无 CORS）/ crypto.subtle AES-CBC 解密直链。

**wbbb1 实证**：fetch 快路径（会话 cookie 已落）1.2s 直链起播；lazy 全链
作为冷会话/加密线路增强在位（`wbbb1.js` 内置，含 md5/rc4/enplay/deplay
纯 JS 实现——bilibili.html 的 md5 同源移植）。
