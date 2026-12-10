# 多源合映小程序（ant 式）包格式与桥子集定版

> 状态：部分实施（S1 骨架、S2 数据桥已落；S3 已落：导航组、onShow/onHide 真发射、权限全口径审计、在线站型包、启停开关；S4 变身挂接、S5 市场消费待续） ｜ 最后更新：2026-12-04 ｜ 关联代码：lib/services/miniapp/、lib/pages/miniapp/

本文件是本壳小程序宿主的格式定版：包怎么写、清单字段采哪套口径、桥哪些面能调、失败长什么样。底本是魔蚁现行实现（用户自家树，跨线移植），上游规范与魔蚁实物冲突处按下文「定版口径」执行，逐项注明。设计与分段见立项书（仓外：REPORT_MINIAPP_HOST_PROPOSAL）。

## 一、包形与限额

- zip 包（或文件夹导入），`manifest.json` 必须在包根；单层包裹目录自动剥离（manifest 在唯一子目录里时以该目录为包根，包外文件忽略）。
- 限额（装包时真查）：单文件 ≤20MB、解开总量 ≤100MB、文件 ≤2,000 个；符号链接条目拒装；条目路径含绝对路径/盘符/`..` 拒装。
- 资产一律相对路径引用（包挂在宿主本地 HTTP 源下，绝对路径即 404 白屏）；容器 WebView 透明，页面必须自设 `body` 背景。
- 包不得自引 ant-sdk.js：SDK 由宿主注入（见 §四）。

## 二、清单字段（定版口径）

| 字段 | 必填 | 定版 |
|---|---|---|
| `appId` | 是 | 反域名形态：小写字母开头的至少两段（段内字母/数字/下划线）。`id`/`app_id` 两个别名同样认，落盘统一 `appId`。发布后不可改：改 appId 等于新应用，数据不迁移、权限重授 |
| `name` | 是 | 显示名，非空 |
| `versionCode` | 实质必填 | 正整数，**更新判定只看它**：装同 appId 时必须比已装大，否则拒装并明示。缺省按 1；写了非正整数拒装 |
| `version` | 否 | 仅显示 |
| `renderer` | 否 | 只收 `webview`（缺省即是），写其它值装包期拒 |
| `entry` | 否 | 缺省 `index.html`。本地包型：包内相对路径且文件真实存在于包内。在线站型（S3 起支持）：http(s) 地址且带合法 host，包内无页面文件、打开时直拉远端；`file:`/`data:`/`javascript:`/协议相对/绝对路径拒 |
| `permissions` | 否 | 调用面必须逐项声明，未声明调用回 `PERMISSION_DENIED`。词表见 §三 |
| `network.allowlist` | 否 | 嵌套形 `{"network":{"allowlist":[...]}}` 与扁平 `networkAllowlist` 字符串表**双读合并**（魔蚁只读嵌套、上游只写嵌套，双读保证两边实物包都能装）。消费面：request 于 S2 接通按 §七定版校验；导航于 S3 接通——**仅在线站型**以它＋entry 宿主为原地放行集（导航不认 `*`，见 §七），本地包型的页面导航沿 S1 口径（令牌基址内放行、其余离站确认） |
| `icon` | 否 | 网络地址（http/https）才用；缺失/包内相对/坏链回落名称首字 |
| `description` | 否 | 一行说明 |
| `minHostVersion` | 否 | 高于宿主 SDK 版本（当前 4）拒装 |
| `pages` | 否 | 保留字段，现无效果 |
| `node` | 否 | Node 服务块：本宿主无 Node 运行时，声明只记限功能标记、不拒装（见 §三） |
| `python.entry` | 否 | 魔蚁扩展：包内 python 服务入口。只登记，`python.call` 未接（§五） |

## 三、权限面

归一：清单里的 `navigate` 归一为内部 `navigation`。已知词 10 个：`ui`、`storage`、`network`、`navigation`、`miniapp`、`player`、`source`、`service`、`node`、`python`（魔蚁扩展）。不认识的词记警告、不拒装。

| 权限 | 罩住的调用 |
|---|---|
| `ui` | `ant.ui.*`、`ant.clipboard.*` |
| `storage` | `ant.storage.*`、`ant.file.*` |
| `network` | `ant.request`、`ant.resolveService` |
| `navigation` | `ant.navigateTo/redirectTo/navigateBack/exitMiniApp` |
| `miniapp` | `ant.miniApp.open`（`ant.miniApp.getLaunchOptions` 按上游表**免权限**——启动参数是包自己的入参；S1/S2 曾误挂此词，S3 权限审计已改正） |
| `player` | `ant.player.*` |
| `source` | `ant.source.*` |
| `service` | `ant.serve` |
| `node` | Node 服务块 |
| `python` | `ant.python.call` |

`service`/`node`/`miniapp` 三词声明了也用不了（本宿主无对应运行时）：装包不拒、列表页标「限功能」、调用回 `NOT_IMPLEMENTED`。`ant.env.getSystemInfo()` 与 `ant.log()` 免权限。

**验法纪律**：权限声明错误只在正式装包时暴露——不存在「调试模式全放行」的近路，验包必须按清单真装一遍。

## 四、注入与生命周期

- SDK 注入三层：①本地包由逐应用本地服务在服务端把 SDK 写进 HTML 的 `<head>` 最前（主路径，不依赖 WebView 注入时机）；②容器页以 `AT_DOCUMENT_START` 用户脚本预注册同一份脚本（创建期生效，脚本自带 `window.ant` 幂等卫）；③页面加载完成再补注一次，并补发 `ready` 与 `app.show` 事件（幂等重发，包须容忍收到两次 show）。
- 本地服务：逐应用一个，只绑回环、端口系统分配、URL 带逐实例随机令牌段。**包内持久化禁用 localStorage**（源逐启可变），必须走 `ant.storage`（按 appId 分区，升级保留、卸载清除）。
- `ant.onShow/onHide`（S3 补齐真发射）：`app.hide` 在 App 退后台、宿主打开播放面（详情页压盖容器页）、容器页退出时真发；`app.show` 在回前台、播放面关闭回位时真发。发射经容器页可见态状态机去重（只在真转换时发）；首屏加载完成的首发 `ready`/`app.show` 仍无条件（包须容忍 show 两次）。魔蚁 `onHide` 永不发射是其缺陷，本壳按规范真发——靠 onHide 停轮询在本壳可用，在魔蚁上不可用，跨壳包须知。

## 五、桥子集（S2 现状，逐面如实）

`window.ant`（与 `window.jhminiapp` 同一对象）公开面与魔蚁逐字一致，未接的面函数存在但调用被桥显式拒绝——包靠错误形态分诊：未声明权限回 `PERMISSION_DENIED`，未提供回 `NOT_IMPLEMENTED`（文案注明补齐段），未知接口回 `UNKNOWN_API`。

| 面 | 状态 |
|---|---|
| `env.getSystemInfo` / `log` | ✅（info 含 platform/appName/appId/permissions/version=4/sdkVersion=4/devMode/isTV；上游的 osVersion/appVersion 等字段未给，包靠 catch 降级） |
| `storage.get/set/remove/clear/keys`、`getJSON/setJSON`（SDK 侧封装） | ✅（立项书子集表记 clear/keys「不存在」是旧版魔蚁，本壳底本实物已实现，以实物为准） |
| `ui.toast/loading/hideLoading/actionSheet` | ✅ |
| `ui.confirm` | ✅（同上，底本实物已实现） |
| `request` / `requestJson`（SDK 侧封装） | ✅ S2：dart:io 引擎，全方法（GET/POST/PUT/DELETE/HEAD/PATCH）；`responseType` 四态 text/json/bytes/base64（bytes 与 base64 在 JSON 桥面上同为 base64 串＋`byteLength`，见 §七）；结果 `{statusCode, headers, data, responseType, url, byteLength}`，url 为重定向后最终地址；超时默认 10 秒、上限 30 秒；响应体上限 10MB；allowlist 定版见 §七 |
| `resolveService` | ❌ 无对应运行时（miniapp:// 服务寻址在本壳没有 serve 运行时，与 `serve` 同款拒绝；S1 曾误标 S2 段，S2 改正登记） |
| `source.list/home/category/detail/play/search` | ✅ S2：落本壳 T4 站点体系（`T4MiniAppSourceProvider` 走 T4Client 同一条链，不另起数据账）。`list` 枚举用户可选源全集（禁用站不列），type 词表 py/js/jar/idj/hiker/xbpq/legado/cms/web/fanqie/t4；web 网页源 `available=false`，数据面调用回 `SITE_UNAVAILABLE`；番茄虚拟站不进站点表、不在此列。`home` 回 `{class, classes, filters, list}`（filters 为 TVBox 形态 `{key, name, value:[{n, v}]}`）；`category/search` 回 `{list, page, hasMore}`（T4Page 无 pagecount/total，不编）；`detail` 回单个 vod 对象（`vod_play_from/vod_play_url` 按 `$$$` 切数组；列表行同名字段保持 `$$$` 字符串原形）；`play` 回归一结果 `{url, header, parse?, jx?, playUrl?, jxFrom?, key?, flag?}`（header 三形态收成 Map，parse/jx 归一 `'1'/'0'`）。py 站 `proxy://` 封面经本地服务 `/pyproxy` 改写（py/jar 五元组通道；qjs/drpy3 无 client 级 proxy 面，不改写不编通道）。单调用 60 秒超时、并发上限 3 |
| `player.open` | ✅ S2：走宿主播放门面——source.play 的结果地址先认回最近一次播放上下文（站点/作品/分集），开现行详情页定位分集，取流走详情页现行解析链，不另起播放账；参数自带 siteKey 同路；裸地址走 push_agent 站详情页（无 push_agent 站时回 `opened:false` 并 toast 明示）。`player.getState` 改为如实会话态 `{opened, url?, title?, siteKey?, episode?}`：只报打开与否，不编 playing/进度（播放面在详情页内、桥拿不到播放器内状态）；详情页关闭经 `player.stateChange`/`player.close` 事件广播。已知边界：详情页按集名定位分集，桥认出的线路名带不过去，多线路同名集落点以详情页自身定位为准 |
| `navigateTo/redirectTo/navigateBack/exitMiniApp` | ✅ S3：落容器页（判定与页面导航拦截共用 `mini_app_navigation` 纯函数）。`navigateTo` 地址相对应用根解析（本地包挂令牌基址、在线包相对 entry），原地加载；`redirectTo` 以 `location.replace` 替换当前历史条目（魔蚁底本是 navigateTo 别名，差异见 §七）；`navigateBack` 有历史真回退、无历史退出容器页，回 `{moved: true/false}`；`exitMiniApp` 退出容器页回 true。目标为站外 http(s) 时先确认再转壳内网页页（不原地加载）；协议相对/非 http(s) scheme 拒并中文提示。容器页未接导航面时回 `NOT_IMPLEMENTED` |
| `clipboard.*` / `file.*` / `miniApp.open` / `serve` / `python.call` / `requestStream` / `requestSSE` / `requestBytes` / `readLines` | ❌ 无对应运行时（`miniApp.getLaunchOptions` ✅ 回启动参数且免权限，见 §三） |
| 事件 `on/off/once/onShow/onHide` | ✅ S3 起 onHide 真发（发射面见 §四）；`tv.onKey` 订阅在、投递未验；`player.stateChange`/`player.close` S2 起真发 |

错误信封：`{callId, ok:false, code, message, api}`，JS 侧 reject 的 Error 带 `code` 与 `api`。

## 六、安装与数据

- 安装渠道：已装列表页导入 zip 文件或文件夹（S1）；在线站型另有「导入在线清单」（S3）：贴 manifest.json 网址，宿主拉取清单本体（≤1MB、30 秒）校验后落账（manifest-only 安装，与本地包型共用同一安装账与升级门）；zip/文件夹里装在线站型清单同样可（不查包内 entry 文件）。市场 JSON 协议消费在 S5 段，顶层「小程序」区域是可选段 Z（未裁前宿主挂实验室入口）。
- 升级：versionCode 变大才装；换目录时存储分区不动（数据保留）。卸载：安装目录与存储分区一起删。
- 启停开关（S3）：列表页菜单可停用/启用单个小程序——停用集落安装根 `.disabled.json`（升级不伤、卸载摘除），停用不删任何数据；执法在运行时：停用应用 `ensureRunning` 拒启（中文原因），列表页点行另有前置拦截提示。
- 已装账 = 磁盘实况折算（逐目录读清单），不另建账。
- 按包分账（S4 变身挂接）：变身包清单 `subEcosystems` 声明 `miniapp` 时，编排子生态步把宿主露出面对齐到该包——已装应用按归属包分账（归属账落安装根 `.pack_accounts.json`，装时按当前生效包盖印、卸载摘账；没记账的存量应用归内置包账），列表只露本账应用、运行时只放行本账应用，别账的只隔离不删除；包未声明 `miniapp` 时露出面整体收起（列表收起态、启动一律拒），恢复内置即回本家账、S1–S3 行为逐字不变。归属只记「归谁」，装没装仍以磁盘实况为准，不建第二份安装账。

## 七、已知差异（与上游/魔蚁，登记不欠账）

- 服务型（`ant.serve`/`miniapp://`）与 Node 型小程序：上游有、魔蚁没有、本壳也不做（无 Node 运行时；QJS 爬虫引擎不是 Node）。这类包能装（限功能标记），服务面调用被拒。
- `ant.request` 的域名口径 S2 定版：manifest `network.allowlist` **为空＝不限域**（上游规范口径）；一旦声明则强制校验——`*` 全通、`*.d` 覆盖 d 与 *.d、`d` 覆盖 d 与 *.d，不匹配回 `PERMISSION_DENIED`。魔蚁实物代码是空表拒绝（与其自家文档相左），本壳按规范取空表不限并在此登记分歧。不设内网/环回禁令（魔蚁实物同款；emby 类包要连局域网；上游 jsapi 表的「禁内网」条与实物不一，以实物为准）。
- `ant.request` 的 `responseType: 'bytes'|'base64'`：桥信封是 JSON 文本，两者在桥面上同为 base64 串＋`byteLength`（JS 侧拿到同一种可解码形态），差异只剩包内用法约定，不假装两路。
- 魔蚁内置小程序资产（emby、cms_t4_bridge 等）是魔蚁资产，未播种；本壳样包验收：tools/miniapp_sample/hello（S1 三面＋失败形态）、tools/miniapp_sample/watch（S2 数据桥全链）、tools/miniapp_sample/navlife（S3 导航组＋生命周期＋storage 标记）、tools/miniapp_sample/online（S3 在线站型 manifest-only 样例）。
- 导航组三处与底本/上游的差异（S3 登记）：①`navigateBack` 返回——上游表记「无历史回 false」、魔蚁底本回 null、本壳回 `{moved: bool}`（包可分诊回退与退出两种结局）；②`redirectTo`——魔蚁底本与 navigateTo 同路（别名），本壳按词义做历史替换（location.replace）；③导航白名单 `*` 不认（上游原意）——与 request 数据面 `*` 全通的口径不同，两面分开不是笔误。
- 在线站型的 SDK 注入只有两层（AT_DOCUMENT_START 预注册＋onLoadStop 补注）：远程页面没有本地服务端可写 `<head>`，注入时机弱于本地包型——页面若在文档起始前就同步读 `window.ant` 可能落空，须按 `ready` 事件后再用（本地包型三层齐全无此限）。
- `miniApp.getLaunchOptions` 的权限：上游表为 None（免权限），魔蚁底本挂 navigate、本壳 S1/S2 曾误挂 miniapp——S3 审计按上游改正为免权限，格式文档 §三表同步。
