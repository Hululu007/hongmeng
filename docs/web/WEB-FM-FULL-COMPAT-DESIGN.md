# Web 源 ds 桥全量升级设计（webhtv WebHome / fm 对象完整对标）

> 状态：已实施（P0+P1+P2 全落地；真机自验页 28PASS/0FAIL/1SKIP + GM 探针 8/8 + stat·ctrl 往返全过；残余人工项见 tmp/fm-full-compat/REPORT.md） ｜ 最后更新：2026-10-14 ｜ 关联代码：lib/services/web/web_bridge.dart、lib/services/web/web_ds_js.dart

## 〇、口径修订（先行声明）

WEB-SOURCE-DESIGN.md §一 YAGNI 前置声明中「**不复刻 FongMi WebHome 全量 API——fm 兼容层只实现标杆源实际用到的触点子集**」的口径，自本文档起**部分废止**：

- **废止部分**：fm 兼容层从「标杆源（bilibili.html）触点子集」升级为「webhtv WebHome 开发套件公开 API 全集」对标——目标是 webhtv 生态的首页应用（`examples/homepages/`、`templates/homepages/`）与站点扩展脚本**零改动**跑在 DsPlayer 的 Web 源里。
- **维持部分**：**ds 仍是规范 API 主体**（fm 层只做映射/别名）；DsPlayer 无对应概念的能力（wallPic、网盘驱动、chrome 形态）一律诚实 no-op / 降级，不为迁就对标扭曲框架（框架发展原则）。

**对标基准文档**（能力面与字段名的唯一事实源）：

1. `webhtv/webhtv` 仓 `webhome-devkit/docs/应用完整开发文档.md`（fm.* 全 API 规格）
2. `webhtv/webhtv` 仓 `webhome-devkit/README.md`（架构、GM API、接入方式）

## 一、现状盘点与差距矩阵

已有（WEB-SOURCE-DESIGN §十四，标杆源驱动）：`fm.req / fm.res(/webResource) / fm.play / fm.vodInline / fm.cache.get·set / fm.ui.setChrome(no-op) / fongmiBridge / fongmiClient{isLeanback} / fmsdk·fmviewport 事件 / --fm-safe-*·--fm-chrome-mode·--fm-status-bar-height·--fm-web-height CSS 变量 / __fmWebHomeInlineResolver resolver 回退名`。

| webhtv API | 现状 | 动作 |
|---|---|---|
| `fm.req` opt.`credentials:'include'`、resp.`url`/`cookies` | 缺 | **补**（§4.1） |
| `fm.res` | 已有（/webResource 路径，gwUrl 探测命中） | 不动 |
| `fm.play`（wallPic/credentials） | 已有（wallPic 忽略已定案） | credentials 并入 §4.1 |
| `fm.vod(siteKey, vodId, title, pic, opt)` | **缺** | **新增**（§4.2.1） |
| `fm.vodInline(payload)` | 已有（episodes/lines/mark/resolver 双名） | 不动 |
| `fm.preloadArtwork(pic, wallPic)` | 缺 | **新增**（§4.2.3，P1 轻量） |
| `fm.ctrl(action)` / `fm.stat()` | **缺** | **新增**（§4.2.2，播放会话域） |
| `fm.search(kw, {direct})` | 部分（ds.search→搜索页预填，direct 语义天然等价） | **补 fm 别名** |
| `fm.openVod()/openLive()` | 部分（=ds.tab('vod'/'live')） | 补 fm 别名 |
| `fm.openKeep()/fm.openSetting()` | **缺** | **新增**（§4.3） |
| `fm.history()`（60 天） | **缺** | **新增**（§4.5） |
| `fm.pan.check(items)` / `fm.pan.play({...})` | **缺** | **新增降级实现**（§4.6） |
| `fm.cache` `.del` | 缺（get/set 已有） | **补**（§4.8） |
| `fm.ui.restoreChrome()/setToolbar()` | 缺 | no-op 补（§4.7） |
| `fm.ui.getViewport()` | 缺 | **新增**（§4.7） |
| `fm.device()/site()/config()` | **缺** | **新增**（§4.4） |
| `fm.back()` | 部分（ds.back 已有） | 补 fm 别名 |
| `fm.reload()`（`_fm_reload={ts}` 重载） | **缺** | **新增**（§4.3） |
| `fm.ext.info()/log()/toast()` | 缺 | **新增**（§4.9，P2） |
| `GM_addStyle/GM_log/GM_get·set·deleteValue/GM_xmlhttpRequest` | 缺 | **新增**（§4.9，P2 booster 包装层） |
| `fmresume` / `fmpause` 事件 | 部分（dsforeground/dsbackground 已有，未双发） | **补双发**（§4.10） |
| `fmurlchange` 事件 | 缺 | **新增**（§4.10，纯 JS hook） |
| `fongmiClient.mode`（`"mobile"|"leanback"`） | 缺（只有 isLeanback） | **补**（§4.10） |
| CSS 变量 `--fm-web-width` `--fm-navigation-bar-height` `--fm-keyboard-bottom` `--fm-gesture-*` `--fm-system-bars-hidden` | 缺 | **补**（§4.11） |
| 返回值 >12000 字符分片协议 | — | **不做**（§八：iaw MethodChannel 无此限制） |

## 二、设计总则

1. **双轨不变**：新能力先落 **ds 规范名**，fm 层只挂映射（`fm.history() → call('info','history')` 与 `ds.history()` 同一信封）。信封协议（单 handler `dsBridge` + `{seq,ns,method,args}`）零改动。
2. **零新依赖、零新基建**：播放会话复用 `Get.isRegistered<DetailController>()` 既有通道（debug_automation.dart:163 范式）；历史复用 HistoryService；设备信息复用 device_info_plus + PlatformUtils。不新建全局注册表。
3. **可调用短别名红线**（webhtv 明文）：`fm.device()` 等是函数，**禁止挂子方法**；分组保留 `fm.ui.* / fm.pan.* / fm.cache.* / fm.ext.*`。
4. **ES5 语法基线**：现有 ds.js 本就 ES5（比 webhtv 的 ES2017 更严），新增 JS 一律不用箭头函数/`?.`/`??`。
5. **降级不报错**：无对应概念的方法（setChrome/restoreChrome/setToolbar/preloadArtwork P0 档）接受调用并 resolve（防页面 catch 刷 toast）；能力缺失的（pan.check）按协议返回 `unsupported` 状态而非抛错。

## 三、Dart 侧分发表扩展（web_bridge.dart `_dispatch`）

新增/扩展 ns 一览（全部走既有信封）：

| ns | method | 实现 |
|---|---|---|
| `player` | `stat` / `ctrl` | §4.2.2 播放会话 |
| `info` | `device` / `site` / `config` / `history` | §4.4 / §4.5 |
| `nav`（扩展） | `reload` / `openKeep` / `openSetting` / `openVod` | §4.3 |
| `ui`（扩展） | `getViewport` / `restoreChrome` / `setToolbar` | §4.7 |
| `pan` | `check` / `play` | §4.6 |
| `ext` | `info` / `log` / `toast` | §4.9（P2） |
| `store`（已有） | `remove` 补 fm.cache.del 转发 | §4.8 |

## 四、分域设计

### 4.1 网络域（fm.req 增强）

- **`credentials:'include'`**：opt 值为 `'include'` 时，Dart 侧经 iaw `CookieManager.getCookies(url:)` 取该 URL 域 WebView 会话 cookie，拼 `Cookie: k=v; …` 头注入；与显式 `headers.Cookie` 同现时**显式优先**（webhtv 同语义）。booster 的「fetch 快路径带会话 cookie」由此在 fm.req 通道对齐。
- **resp 补字段**：`url`（回显请求 URL，一期不含重定向终值——dart:io 自动跟随不暴露 final URL，页面用它做缓存键不受影响）；`cookies`（响应 `set-cookie` 值列表，`_doRequest` 现把多值 join 进 headers，改为额外单列数组）。
- webhtv「不支持 br 编码」的约束不存在于 Dart HttpClient，天然超集，不声明。

### 4.2 播放域

#### 4.2.1 `fm.vod(siteKey, vodId, title, pic, opt)` → `ns=fmvod, method=vod`

进原生 T4 详情链路：

1. siteKey 在 SiteController 站点表命中（精确 key；未命中尝试名称匹配）→ 构造占位 `T4Vod(vodId, vodName:title, vodPic:pic)` → `Get.toNamed(Routes.detail, DetailArgs(siteKey, vod))`——DetailController 的 detail 链按 vodId 现拉全量（T4 基本功，搜索/收藏入口同款形态）。
2. 未命中 → 返回 `{ok:false, error:'unknown site: <key>'}`（明错不静默）。
3. `opt.wallPic` 忽略（§〇 维持部分）。web 源自身的 siteKey 传自己时同样可用（进 web 详情页占位形态）。

#### 4.2.2 `fm.ctrl(action)` / `fm.stat()` → `ns=player`（P1）

**会话解析**（静态优先级，零新注册表）：

```
DetailController（Get.isRegistered 才 find）> MusicController（音乐后台会话）> 空态
```

- `stat()` 字段映射：`state`（playing→`3`、paused/ready→`2`、buffering→`6`、无会话及其它→`1`）、`speed`（当前倍速）、`duration`/`position`（秒）、`url`（当前流地址，可得时）、`title`（片名+集名 / 歌名）、`artist`（音乐源歌手，点播空串）、`artwork`（封面）。
- `ctrl(action)` 映射：`play`/`pause`→playPause；`stop`→点播停播退场/音乐 stop；`prev`/`next`→点播上/下一集、音乐上/下一曲；`loop`→循环模式轮换（repeat 三态）；`replay`→seek(0)+play。无会话时 resolve `{ok:true, noop:true}`（不抛）。

#### 4.2.3 `fm.preloadArtwork(pic, wallPic)`（P1）

Dart 侧对 pic 发一次低优先 HTTP GET 落图片缓存目录（命中即短路），`wallPic` 忽略；失败/空参静默 resolve。不引 Glide 级预热基建（YAGNI），LRU 上限复用 §14.4 data: 落盘目录策略（独立子目录 `.cache/web/art`，64 文件/50MB）。

### 4.3 App 入口域（ns=nav 扩展）

| fm 调用 | 落法 |
|---|---|
| `fm.openVod()` | `ShellController.switchTab(vodTabIndex)`（=ds.tab('vod')） |
| `fm.openLive()` | `switchTab(liveTabIndex)` |
| `fm.openKeep()` | `Get.toNamed(Routes.favorite)`（**新增**） |
| `fm.openSetting()` | `Get.toNamed(Routes.settings)`（**新增**） |
| `fm.search(kw, opt)` | 转既有 nav.search（搜索页 arguments=kw 预填自动搜，`direct:true` 语义天然等价；`pic/wallPic` 忽略） |
| `fm.back()` | 转既有 nav.back（WebView canGoBack 优先，保持现行为不收紧到 webhtv 的同源判定——WebPane 自带浏览器条历史语义） |
| `fm.reload()` | **新增**：取当前 URL → 剥旧 `_fm_reload` 参数 → 拼 `_fm_reload={epoch秒}` → `controller.loadUrl`；`_fm_reload` 命中的导航在 booster 注入判定中视为首载（重新跑增强脚本） |

路由类动作（openKeep/openSetting/openVod/tab）共享 `_lastOpenVod` 同款 1s 窗节流（§六）。

### 4.4 信息域（ns=info）

- **`fm.device()`** → `{ uuid, name, ip, type, serial:'', eth:'', wlan:'', time }`：
  - `uuid`：**app 级持久随机 id**（首调生成，存 WebStore 全局 ns）——刻意不回 AndroidId/IMEI 等硬件标识（隐私面比 webhtv 收紧，接口形态不变）；
  - `name`：设备型号（device_info_plus）；`ip`：`NetworkInterface.list()` 首个 IPv4；`type`：`isTv→0 / 桌面→2 / 手机→1`（DLNA 语义借位桌面，文档括注）；`time`：epoch 秒。
- **`fm.site()`** → `{ key, name, homePage, type, header }`：env.source 扩展——`homePage`=WebPane 实际加载 URL（web:// 剥后形态）、`type`=站点 sourceType（web 家族给 `3` 对齐 webhtv 语义）、`header`=源配置 header（web 源恒 `{}`）。
- **`fm.config()`** → `{ id: siteKey, url: homePage, desc: 站点名, driveCheck:false }`（driveCheck 恒 false——无网盘驱动，供页面判 pan.check 前置，正对应 webhtv「调用前必须检查 driveCheck」的协议）。
- **ds 对应名**：`ds.device()` / `ds.site()` / `ds.config()` 同信封。

### 4.5 历史域（ns=info, method=history）

`HistoryService.histories` → 过滤 60 天 → time 降序 → **上限 500 条**（防巨响应）。字段映射：

| DsPlayer 记录 | fm.history 元素 |
|---|---|
| box key（`siteKey$vodId`） | `key` |
| `vodPic` / `vodName` / `vodRemarks` | 同名 |
| tuple.sourceType | `vodFlag` |
| `time`(ms) | `createTime`(ms) |
| `headSkip` / `tailSkip`(秒) | `opening` / `ending` |
| `position` / `duration`(秒) | 同名 |
| —（未存） | `episodeUrl:''`、`revSort:false`、`revPlay:1`、`speed:1`、`scale:1`、`cid:''` |
| **增益字段**（DsPlayer 特有，页面可选消费） | `siteKey` / `episodeIndex` / `lineIndex` |

点进回放：webhtv 未定义 history 元素的点击协议（页面自行调 `fm.vod`/`fm.play`），DsPlayer 同样只供数据不代跳——`siteKey+vodId` 增益字段即为此设计（页面可拼 `fm.vod(siteKey, vodId)` 复原）。

### 4.6 网盘域（ns=pan，降级实现）

- **`fm.pan.check(items)`**：无网盘驱动，**协议级诚实降级**——每项原样返回 `{ type, url, normalized_url:url, state:'unsupported', cache_hit:false, checked_at, expires_at:0, summary:'DsPlayer 未内置网盘检测' }`。配合 `fm.config().driveCheck=false` 双保险，页面按 webhtv 协议展示「不支持」而非报错。
- **`fm.pan.play({type, url, password, title, pic})`**（含别名 `fm.check`——注意 webhtv 文档自身将 `fm.check` 同时描述为 check/play 两处别名，DsPlayer 统一按 **play 短别名**落，与「统一推送入口」主描述一致）：
  - `type:http` 或裸 http(s) 直链 → 转 `fm.play` 链路（openVod 电视，headers 代理同款）；
  - `magnet:` / `ed2k:` → IDM+ intent 拉起（复用既有协议：`extra_filename`=title；未装 IDM+ → toast「未安装 IDM+」明示）；
  - 网盘类型（quark/aliyun/baidu/uc/xunlei/tianyi/123/115/mobile）与 thunder/jianpian → `{ok:false, error:'unsupported pan type'}` + toast 一次。

### 4.7 UI 域（ns=ui 扩展）

- `fm.ui.getViewport()` → `{ width, height, safeInsets{top,bottom,left,right}, gestureLeft:0, gestureRight:0, statusBarHeight, navigationBarHeight, keyboardBottom, chromeMode:'edge' }`（ENV 快照直读，Promise）。
- `fm.ui.restoreChrome()` / `fm.ui.setToolbar(visible)`：**no-op resolve**（与 setChrome 同理由：WebPane 恒 edge-to-edge，无 chrome 形态可切；接受调用防页面 catch）。setToolbar TV 语义按 webhtv legacy 定义降级为 no-op。
- **ds 对应名**：`ds.viewport()`。

### 4.8 缓存域（fm.cache 补全）

- 补 `fm.cache.del(k, ns)` → `store.remove`；补 `ds.store.clear(ns)`（可选，低优先）。
- 语义差异（记录不做代码动作）：webhtv 实际 key 形态 `cache_<rule>_<key>`、只存字符串；DsPlayer 直转 `ds.store(key, value, ns)` 命名空间隔离——**行为等价**（隔离+字符串），key 物理形态不同不影响页面逻辑（页面永远经 fm.cache 访问）。

### 4.9 扩展域（fm.ext / GM_*，P2）

- `fm.ext.info()` → `{ siteKey, siteName, homePage, enabled, matched, ready }`：`matched/enabled`=该源是否挂 booster ext（`*.web.json` 的 ext 非空）、`ready=true`。DsPlayer 无 Registry 三层扩展系统，info 如实反映单层 booster 状态。
- `fm.ext.log(msg, data)` → `sys.log` 同路（前缀 `[Web/ext]`）；`fm.ext.toast(msg)` → `ui.toast`。
- **GM 包装层**（booster 脚本注入时包裹，页内直跑源不注入）：`GM_addStyle`（同步插 `<style>`，幂等守卫）；`GM_log`；`GM_getValue/GM_setValue/GM_deleteValue`（Promise，store ns 固定 `webhome_ext_<siteKey>`）；`GM_xmlhttpRequest`（适配 `ds.req`：`onload/onerror` 回调桥 + `details{method,url,headers,body,timeout,responseType}` 映射）。webhtv 的 GM 值按扩展 id 隔离 ⇒ DsPlayer 按源 key 隔离，粒度差异（无多扩展共存）记录为已知限制。

### 4.10 事件域

- **`fmresume` / `fmpause`**：WebPaneLifecycle 的 `_emitForeground/_emitBackground` 在 `dsforeground/dsbackground` 之外**双发**（payload 带 `time`；resume 补 `pausedMs`——WebPane 侧记上次 background 时间戳算差值）。
- **`fmurlchange`**：**纯 JS**（ds.js 内 hook `history.pushState/replaceState` + 监听 `popstate/hashchange` → `fireLocal('fmurlchange', {url: location.href})`），零 Dart 参与，SPA 路由变化精确对齐 webhtv。
- **`fongmiClient`** 补 `mode`：`isTv ? 'leanback' : 'mobile'`（保留 isLeanback）。`__fmExt`（扩展运行态标记）随 GM 包装层注入，P2。

### 4.11 CSS 变量域（applyCss 补齐）

| 变量 | 值 |
|---|---|
| `--fm-web-width` | `window.innerWidth`（与 height 同步维护） |
| `--fm-navigation-bar-height` | safeInsets.bottom（手势导航避让高度） |
| `--fm-keyboard-bottom` | 键盘遮挡高（WebPane 加 viewInsets 监听 → `dsviewport/fmviewport` 事件带 `keyboardBottom`，applyCss 消费；P1） |
| `--fm-gesture-left/right` | `0`（无全屏手势区概念） |
| `--fm-system-bars-hidden` | `'0'`；全屏态（dsfullscreen）翻 `'1'` |

## 五、JS 侧 fm 对象挂接总表（ds.js）

```
fm.req / fm.res / fm.play / fm.vodInline / fm.cache.{get,set,del} / fm.ui.setChrome   ←已有/微补
fm.vod(siteKey, vodId, title, pic, opt) → call('fmvod','vod',{siteKey,vodId,title,pic})
fm.preloadArtwork(pic, wallPic)        → call('player','preloadArtwork',{pic})
fm.ctrl(action)                        → call('player','ctrl',{action})
fm.stat()                              → call('player','stat')
fm.search(kw, opt)                     → call('nav','search',{keyword:kw, direct:opt&&opt.direct})
fm.openVod()/openLive()/openKeep()/openSetting() → call('nav','openVod'|'openLive'|'openKeep'|'openSetting')
fm.back()                              → ds.back()
fm.reload()                            → call('nav','reload')
fm.history()                           → call('info','history')
fm.device()/site()/config()            → call('info',…)   ← 函数式，禁挂子方法
fm.pan.check(items)/pan.play(spec)/check=pan.play → call('pan','check'|'play')
fm.ui.restoreChrome()/setToolbar()     → Promise.resolve()（no-op）
fm.ui.getViewport()                    → call('ui','getViewport')
fm.ext.{info,log,toast}                → call('ext',…)（P2）
```

## 六、安全与节流（恶意源防护沿用并扩展）

| 面向 | 闸 |
|---|---|
| req 并发 16 | 已有，不动 |
| openVod 1s 去重 / 32 条上限 | 已有；**路由类动作（tab/openKeep/openSetting/openVod）纳入同一节流器**（防路由轰炸弹层叠加） |
| toast | **新增速率闸：1s 窗 3 条，超出丢弃**（设计 §十三曾立项未落，本次一并） |
| history | 60 天窗 + 500 条/次截断 |
| device 隐私 | uuid 为 app 级随机 id，不回硬件标识；serial/eth/wlan 恒空 |
| pan.play 磁力外发 | 仅已装 IDM+ 时拉起，未装明示 toast |

## 七、分期与验收

### 分期

- **P0（页面应用零改动闭环）**：fm 全方法挂接（含 no-op 族）/ fongmiClient.mode / fmresume·fmpause·fmurlchange / CSS 变量补齐 / info 域（device/site/config/history）/ nav 域（openKeep/openSetting/openVod/reload/search 别名）/ fm.vod / fm.cache.del / fm.req 补 credentials·url·cookies / pan 降级 / toast+路由节流。
- **P1（播放会话域）**：fm.ctrl / fm.stat / preloadArtwork / keyboard viewport（--fm-keyboard-bottom）。
- **P2（扩展生态域）**：fm.ext / GM 包装层 / `__fmExt`。

### 验收清单（P0 出口条件）

| # | 项 | 预期 |
|---|---|---|
| 1 | webhtv `templates/homepages/basic-homepage.html` 拷入 `/sdcard/dsplayer/spider/html/` **零改动** | 扫描成源；识别 `fm-native`（fongmiBridge 探测命中）；`fmsdk` 先于 1200ms 兜底 |
| 2 | `fm.device()/site()/config()` | 字段名与 webhtv 文档逐字一致；driveCheck=false |
| 3 | `fm.search/openVod/openLive/openKeep/openSetting/back/reload` | 全链可达；reload 后 URL 带 `_fm_reload` |
| 4 | `fm.history()` | 60 天内记录字段映射正确，含增益字段 siteKey/episodeIndex |
| 5 | `fm.pan.check` / `fm.pan.play(http 直链)` / `pan.play(magnet)` | unsupported 降级不报错；http 起播；磁力 IDM+ 拉起/未装明示 |
| 6 | `fm.req` credentials/cookies | WebView 会话 cookie 注入生效；resp 含 url/cookies 字段 |
| 7 | 事件 | 后台/前台触发 fmpause/fmresume（含 pausedMs）；SPA pushState 触发 fmurlchange；`fongmiClient.mode` TV='leanback' |
| 8 | CSS 变量 | §4.11 全清单注入（webeval/日志核对），日夜切/全屏切换值正确 |
| 9 | 红线 | `fm.device` 等无可枚举子属性；ds.js 仍 ES5；analyze 零问题 |
| 10 | 恶意源 | toast 速率闸、路由节流、history 截断生效（构造恶意页验证） |
| 11 | P1 补充 | 播放中 `fm.stat()` 状态枚举往返正确；`fm.ctrl('pause'/'next')` 立即生效 |

## 八、已知限制与不做的事

- **>12000 字符分片协议不做**：webhtv 分片是其 JS↔Native 通道限制；iaw `callHandler` 走 MethodChannel 无上限（B 站大 JSON 已实证），SDK 侧「自动还原」无从谈起——适配说明，非能力缺口。
- **webhtv 本地 HTTP 端点族（:9978-9998 的 /device /media /action /cache /manage …）不对标**：那是 FongMi 的 HTTP bridge 实现形态；DsPlayer 全能力走 JS 桥等价映射，页面应用消费的 `fm.*` 全集已覆盖。唯一交叉点 `/webResource` 网关路径已实现（§14.3 gwUrl 探测）。
- **wallPic / chrome 形态 / driveCheck 网盘引擎 / Registry 三层扩展系统**：无对应概念，降级口径见各节；`local://` 资源协议不做（file:// + 网关已覆盖同需求）。
- **`_fm_reload` 参数与站内缓存的交互**：一期仅 URL 参数重载（booster 重注入已由 onLoadStart/onProgressChanged 链保证），不做 shouldClearCache 强清（观察项）。
- **fm.vod 的 vodId 传 web 源自身**：进占位详情页（无 T4 detail 可拉时显示已有字段），体验边界记录在案。

## 九、实施锚点（给实施 agent）

| 改动 | 文件 | 备注 |
|---|---|---|
| ds.js：fm 全方法挂接/fongmiClient.mode/fmurlchange hook/CSS 补齐 | `lib/services/web/web_ds_js.dart` | ES5；可调用别名禁子方法 |
| Dart 分发：player/info/pan/ext ns + nav/ui 扩 method + req credentials/cookies + toast 节流 | `lib/services/web/web_bridge.dart` | 会话通道抄 debug_automation.dart:163 |
| fmresume/fmpause 双发 + pausedMs | `lib/pages/web/web_pane.dart` | WebPaneLifecycle 既有挂点 |
| viewInsets→viewport 事件（P1） | `lib/pages/web/web_pane.dart` | 与 dstheme 派发同构 |
| 单测：history 映射/pan 降级/reload URL 重写/req cookie 注入 | `test/` | envelope 直入 `_dispatch` 范式 |
