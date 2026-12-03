# 鸿蒙小程序（ant 式）包格式与桥子集定版

> 状态：部分实施（S1 骨架已落：清单/安装/本地服务/SDK 注入/桥骨架/容器页/已装列表；S2 数据桥、S3 生命周期与导航、S4 变身挂接、S5 市场消费待续） ｜ 最后更新：2026-12-04 ｜ 关联代码：lib/services/miniapp/、lib/pages/miniapp/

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
| `entry` | 否 | 缺省 `index.html`，须为包内相对路径且文件真实存在于包内。http(s) 地址 = 在线站型包，**S1 拒装并明示**（S3 段支持）；`file:`/`data:`/`javascript:`/协议相对/绝对路径拒 |
| `permissions` | 否 | 调用面必须逐项声明，未声明调用回 `PERMISSION_DENIED`。词表见 §三 |
| `network.allowlist` | 否 | 嵌套形 `{"network":{"allowlist":[...]}}` 与扁平 `networkAllowlist` 字符串表**双读合并**（魔蚁只读嵌套、上游只写嵌套，双读保证两边实物包都能装）。S1 尚无消费面（request/导航在 S2/S3 接），先落账 |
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
| `miniapp` | `ant.miniApp.open` |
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
- `ant.onShow/onHide`：`onHide` 在 S1 只注册不发射（魔蚁同），S3 补齐；不要靠它停轮询。

## 五、桥子集（S1 现状，逐面如实）

`window.ant`（与 `window.jhminiapp` 同一对象）公开面与魔蚁逐字一致，未接的面函数存在但调用被桥显式拒绝——包靠错误形态分诊：未声明权限回 `PERMISSION_DENIED`，未提供回 `NOT_IMPLEMENTED`（文案注明补齐段），未知接口回 `UNKNOWN_API`。

| 面 | S1 状态 |
|---|---|
| `env.getSystemInfo` / `log` | ✅（info 含 platform/appName/appId/permissions/version=4/sdkVersion=4/devMode/isTV；上游的 osVersion/appVersion 等字段未给，包靠 catch 降级） |
| `storage.get/set/remove/clear/keys`、`getJSON/setJSON`（SDK 侧封装） | ✅（立项书子集表记 clear/keys「不存在」是旧版魔蚁，本壳底本实物已实现，以实物为准） |
| `ui.toast/loading/hideLoading/actionSheet` | ✅ |
| `ui.confirm` | ✅（同上，底本实物已实现） |
| `request` / `requestJson` / `resolveService` | ❌ S2 数据桥段补齐 |
| `source.list/home/category/detail/play/search` | ❌ S2 |
| `player.open` | ❌ S2；`player.getState` S1 恒回 `{opened:false}`（无播放会话） |
| `navigateTo/redirectTo/navigateBack/exitMiniApp` | ❌ S3 导航组（S1 容器页返回键走 WebView 历史/退出页的宿主行为，不经桥） |
| `clipboard.*` / `file.*` / `miniApp.open` / `serve` / `python.call` | ❌ 无对应运行时（`miniApp.getLaunchOptions` ✅ 回启动参数） |
| 事件 `on/off/once/onShow` | ✅；`onHide` 注册可、永不发射（S3 补）；`tv.onKey` 订阅在、投递未验 |

错误信封：`{callId, ok:false, code, message, api}`，JS 侧 reject 的 Error 带 `code` 与 `api`。

## 六、安装与数据

- 安装渠道（S1）：已装列表页导入 zip 文件或文件夹。市场 JSON 协议消费在 S5 段，顶层「小程序」区域是可选段 Z（未裁前宿主挂实验室入口）。
- 升级：versionCode 变大才装；换目录时存储分区不动（数据保留）。卸载：安装目录与存储分区一起删。
- 已装账 = 磁盘实况折算（逐目录读清单），不另建账。

## 七、已知差异（与上游/魔蚁，登记不欠账）

- 服务型（`ant.serve`/`miniapp://`）与 Node 型小程序：上游有、魔蚁没有、本壳也不做（无 Node 运行时；QJS 爬虫引擎不是 Node）。这类包能装（限功能标记），服务面调用被拒。
- `ant.request` 的域名口径（无 allowlist 时是否限域）留 S2 接通时定版，本文件先只登记 allowlist 的落账口径。
- 魔蚁内置小程序资产（emby、cms_t4_bridge 等）是魔蚁资产，S1 未播种；本壳首期靠自备样包验收（tools/miniapp_sample/hello）。
