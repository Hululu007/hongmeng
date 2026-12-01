# 实验室·壳转 T4 服务设计

> 状态：已实施（2026-10-14 小米真机端到端验证：UI 全链 / t4.json 405 源含 parses·lives / 协议六方法 × t4·py·drpy2 引擎 / play 重写全过；对端 TVBox/FongMi 实机验收待用户）
> ｜ 最后更新：2026-10-14 ｜ 关联代码：lib/services/gateway/t4_export.dart、lib/services/gateway/local_gateway.dart、lib/pages/lab/shell_t4_page.dart、lib/pages/lab/shell_t4_site_picker.dart
> 配套原型：[shell-t4-prototype.html](shell-t4-prototype.html)

## 一、是什么

把壳子内已配置的站点源（T4 / qjs(drpy2) / drpy3 / Python / CMS 采集）打包导出为**标准 T4 配置接口**——本地网关动态生成 `t4.json`，其他设备/壳子（TVBox / FongMi / 另一台 DsPlayer…）把这个地址当普通配置 URL 订阅，即可直接使用本机引擎执行的全部源。

用户例子：`http://127.0.0.1:9978/t4.json`。

**核心价值**：qjs / drpy3 / py 这类引擎源在其他壳子上没有对应执行引擎，根本无法配置——本功能让本机成为**局域网源服务器**，对端只需要会标准 T4 协议。

```
对端壳子（TVBox/FongMi/DsPlayer…）
    │ ①导入配置 http://<LAN-IP>:9978/t4.json
    ▼
本地网关 :9978 ── GET /t4.json ──► 动态生成 sites[]（api 指回 /t4/<key>）
    ▲
    │ ②按标准 T4 协议请求 api=http://<LAN-IP>:9978/t4/<siteKey>
    ▼
/t4/<key> 协议适配端点 ──► T4Client(site) 六方法 ──► 引擎矩阵（qjs/drpy3/py/cms/t4 直连）
    ▲
    └── ③播放地址回写：/api/<key>/proxy… 的 127.0.0.1 前缀重写为请求 Host（对端可达）
```

## 二、网关侧两个端点（全部挂在现有 9978 网关上）

### 2.1 `GET /t4.json` —— 配置生成（动态、零落盘）

每次请求现算，不生成文件、无同步问题。按 `Pref.shellT4Keys`（选中的 siteKey 集合）输出 TVBox 系兼容配置：

```jsonc
{
  "spider": "",
  "sites": [
    {
      "key": "aa",                        // 原样复用 siteKey（消费端收藏/历史稳定）
      "name": "源名",
      "type": 4,                          // 统一 T4（tvboxType 已有映射但导出一律 4）
      "api": "http://192.0.2.16:9978/t4/aa",
      "searchable": 1, "quickSearch": 0, "filterable": 1,   // 透传原值
      "ext": "", "icon": "https://…"     // icon 仅 http(s) 直链透传，assets:// 本地资产省略
    }
  ],
  "lives": [], "parses": [], "wallpaper": ""
}
```

- **api 地址以请求 Host 头为基址**（网关已有 `_requestHost` 同款手法）：对端从哪个 IP 访问 t4.json，拿到的 api 就指向那个 IP——LAN 设备访问得到 LAN 地址，本机访问得到 127.0.0.1，天然正确，规避 LAN IP 漂移问题。
- **web 源条目直出重写地址**（不走 `/t4/<key>` 端点，无协议层）：`type=3` + 重写后的 api + 显式 `sourceType:"web"`——消费端 DsPlayer 导入时 `isWebApi`（web:// 前缀 / .html 后缀）与 sourceType 双判据都命中（见 §四）。
- 端口顺延（9978 被占 → 9998）：全部地址读运行时 `LocalGatewayPort.value`，不写死。
- 总开关 `Pref.shellT4Enabled` 关闭时端点 404（默认开）。

### 2.2 `GET /t4/<siteKey>?…` —— T4 协议翻译端点（核心）

接收对端壳子发来的**标准 T4 六接口请求**，翻译成 `T4Client(site)` 调用，把 Dart 模型序列化回 T4 JSON：

| 对端请求形态（按键存在性判定，容错多写法） | 内部调用 | 响应 |
|---|---|---|
| `?play=<url>&flag=<线路>`（drpyS 约定不带 ac） | `playRaw` | 引擎原始 map + **url 重写**（§三） |
| `?wd=<关键词>&pg=` | `search` | `{list, page, pagecount, total, limit}` |
| `?ac=detail&ids=` 或 `?ids=` | `detail` | `{list:[vod 完整结构]}` |
| `?ac=videolist&t=&pg=` / `?ac=list` / `?ac=category`（三种 ac 一律归分类） | `category(tid, pg, ext 解码)` | 同搜索响应 |
| 无参 / `?filter=1` | `home` | `{class, filters, list}` |

**请求判定优先级**（对齐 drpyS api.js 分发顺序）：`play` 键 > `wd` > `ids` > 分类 ac > home。容错口径：对端发 `ac=videolist`（TVBox XML 惯例）与 `ac=category`（DESIGN.md 口径）都走分类分支——本壳子自己发的是 `ac=list`，三者等价收。

**序列化器**（新写，模型无现成 toMap）：`T4Vod→vod_*` 全字段、`T4Category→type_id/type_name`、`T4FilterGroup→key/name/value[{v,n}]`、`T4Page→page/pagecount(hasNext ? pg+1 : pg)/total/limit`。首页/分类/搜索响应对 `no_data` 哨兵条目照透（对端壳子按协议自滤）。

## 三、播放地址回写（对端可达性的命门）

引擎源/t4 源产出的播放地址可能引用**本机回环**——对端拿到 127.0.0.1 必挂。`/t4/<key>` 的 play 响应在输出前按三条规则重写（`rewriteLoopback`）：

1. **本网关路由前缀**（`/api/`、`/mediaProxy`、`/webResource`、`/fixad`、`/file`）的 `http://127.0.0.1:<任意端口>` → `http://<请求Host>/<原路径>`（网关自身，全量换含端口）；
2. **其余回环地址**（如 t4 源 play 返回的 `http://127.0.0.1:5757/proxy/…` 指本机 drpyS）→ **host 段换为请求 Host 的主机段、端口保留**——drpyS 等本机服务监听 `0.0.0.0`（2026-10-14 用户实证：电脑直连手机 `http://<手机IP>:5757/` 可用），请求方拿到的正是它可达的本机地址；
3. 外部直链原样保留。

- 多画质数组形态（`[名,url,名,url…]`）的奇数位 url 同样处理；
- `novel://`、`pics://`、`push://` 特殊前缀**原样透传**（对端不识别会当直链失败；消费端是 DsPlayer 自己时全语义闭环）。

> 实施注记：曾短暂引入 `/relay/<port>/` 网关透传通道兜底「服务仅绑回环」的假设，当日经用户实证 drpyS 本就监听 0.0.0.0 局域网直达而**撤销**——回环重写恢复为换 host 段保端口（少一跳转发），relay 代码已删除。边界：若用户自装服务只绑回环，则该服务地址对端天然不可达（如实如此，不做网关代劳）。

## 四、源类型适配矩阵

| sourceType | 导出方式 | 说明 |
|---|---|---|
| `t4` | ✅ | 端点内即纯 HTTP 转发（`T4Client._get`），pwd/ext query 合并逻辑复用；**中转而非直通**——原 api 若是 127.0.0.1:5757 本机 drpyS，对端根本不可达，经网关中转即可用 |
| `qjs-online` / `qjs-local`（drpy2） | ✅ | 引擎在本机执行，协议翻译 + 代理地址重写，**核心受益源** |
| `drpy3-online` / `drpy3-local` | ✅ | 同上 |
| `py-online` / `py-local`（hipy） | ✅ | 同上 |
| `cms0` / `cms1` | ✅ | `CmsClient` 已把 CMS XML/JSON 归一到 T4Vod——端点直接序列化输出，对端以 type=4 消费（CMS→T4 语义由本机承担） |
| `web` | ✅ 地址重写直出 | 无协议层不进 `/t4/<key>` 端点，把 api 里的回环地址重写为局域网可达地址后按原类型直出（§4.1）；**仅 DsPlayer 系消费端识别**（web 源是本壳子方言，TVBox/FongMi 对该条目忽略/报错，不影响其他条目） |
| `isFolder`（vod_tag 含 folder） | ⚠ 照常导出 | **实施修正**：vod_tag 是 vod 级属性，站点级（T4Site）无判定——不做 UI 角标与默认不勾，照常导出；folder 行为对端不识别（列表/详情仍可用） |

### 4.1 web 源地址重写规则（`webRewrite(api, reqHost)`）

按存储态 api 形态分四路（`normalizeWebApi` 口径，2026-10-11 定稿）：

| 存储态 api 形态 | 导出为 | 说明 |
|---|---|---|
| `web://http(s)://127.0.0.1:<port>/…`（含 `localhost`） | `web://http://<请求Host的host段>:<port>/…`（服务监听 0.0.0.0 局域网直达）——用户核心场景 `web://http://127.0.0.1:7888` 对端直达该服务 |
| `web://http(s)://<非回环域名/IP>/…` | 原样透传 | 对端本就可达 |
| `file:///sdcard/…`（本地文件形态） | `http://<请求Host>/file/storage/emulated/0/…` | 借网关 `/file` 端点伺服（sdcard 公共区在 fileProxyRoot 闸门内）；对端以「在线 web 源」形态加载——`.html` 后缀命中 `isWebApi`，sourceType 双保险 |
| `web://file://…` | 先剥外层前缀（normalizeWebApi 同款）再走上条 | — |

- **可达性边界**：回环地址重写为「请求 Host 的 host 段 + 原端口」——指向的本机服务须监听 `0.0.0.0`（drpyS 默认如此，用户实证；仅绑回环的服务对端天然不可达，属服务自身配置域）。
- web 页内的相对资源引用：http 形态下相对路径按网关 `/file/` 基解析，同目录资源同样可达；引用绝对本地路径或调用 ds 桥私有能力的页面不保证（写入 UI 提示文案）。

不支持的请求一律 JSON 错误体 + 合适状态码（源不存在 404、引擎不可用 503 + 文案），对端壳子按源错误展示。

## 五、UI 设计（详见原型图）

### 5.1 实验室入口卡（改造现有 `_stubCard` 占位）

「壳转 T4 服务」卡从「设计中」占位改为真入口：说明文案 + 「进入配置」按钮 → `Routes.shellT4`。注册 UiActions id：`lab.t4`。

### 5.2 配置页 `lib/pages/lab/shell_t4_page.dart`

单页三区（自上而下）：

1. **说明卡**：一句话功能说明 + 安全水位提示（局域网内可见）。
2. **地址卡**：
   - 本机地址 `http://127.0.0.1:<port>/t4.json`（mono 字体 + 复制钮）
   - 局域网地址 `http://<LAN-IP>:<port>/t4.json`（`LocalGatewayPort.lanUrl()`，复制钮；无 LAN 时隐藏）——**给别的设备用的主地址**，视觉主位
   - 网关状态行（运行中 :9978 / 未启动）
   - 「预览 t4.json」按钮（2026-10-14 用户需求：**优先拉局域网地址**——api 按请求 Host 自适应，LAN 视角才是对端实际收到的形态；`encodePretty` 美化 → 深色全屏弹层 `ListView.builder` 逐行惰性渲染 + 键名着色 + 复制全文；UiActions id `t4.preview`）
   - **不提供「在本机导入」**（2026-10-14 用户裁决撤销）：本机导入=自食自转接口——引擎本就本机直连执行，绕网关中转零收益且形成自引用（原源删改联动影响导入的 profile）；本机地址仅作排障用，导入消费方恒为**其他设备**
   - 二维码 P2（`barre` 类零依赖生成可后补，见 §八）
3. **源选择入口卡**（**不内嵌源列表**——用户可能有 999+ 源，长列表塞配置页既卡又难操作）：
   - 入口行：`参与转换的源 · 已选 N / 共 M` + ›（`showShellT4SitePicker` 打开选择器弹层，见 §5.3）
   - **已选摘要 chips 流**：已选源名以小 chips 展示（截断 2 行 + 「等 N 个」），chip 点 × 即移除——不看弹层也能快速微调；「看不见也删不掉」防线在弹层侧（勾选集独立于过滤视图，§5.3）
   - 勾选落盘语义：弹层内累积、「确定」时整体写 `Pref.shellT4Keys`（与自定义标签页指定源弹层同范式，可取消）；入口卡 chip × 即时落盘

### 5.3 源选择器弹层 `showShellT4SitePicker`（999+ 源的批量选择主场）

**复刻点播换源弹层（site_picker_sheet）的完整筛选体系 + 自定义标签页多选弹层（_SiteMultiPicker）的多选语义**，两者代码资产直接搬：

```
┌ 选择参与转换的源            共 396 源 · 匹配 87 ┐
│ 🔍 搜索源名称 / key…                            │
│ [全部 396] [T4 210] [JS 96] [dr3 41] [PY 28] [CMS 21]   ← 引擎 chips（带计数）
│ [全部] [电影] [连续剧] […展开]                   ← [xx] 标签 chips（换源弹层同款提取）
│ 全选可见(87)   反选   清空                       ← 批量行（作用域=当前过滤集）
│ ┌─────────────────────────────────────────────┐ │
│ │ ☑ ◉ 大米天堂        [T4]                     │ │ ListView.builder
│ │ ☐ ◉ 哔嘀影视        [JS]                     │ │ 惰性构建（999+ 红线）
│ │ ☐ ◉ 黑木耳          [dr3]                     │ │
│ │ ☑ ◉ 某挑战站        [Web] 仅DsPlayer端       │ │
│ │ …                                            │ │
│ └─────────────────────────────────────────────┘ │
│            [ 确定（已选 12 个） ]                 │
└─────────────────────────────────────────────────┘
```

- **三层过滤器串联（AND）**：关键词（名称 + key 双匹配）→ 引擎 chips → [xx] 标签 chips。引擎 chips 是本功能专属维度（「把全部 qjs 源导出」是高频动作，各 chip 带命中计数）；[xx] 标签行整段复用换源弹层的动态提取 + 固定 tag 联动收窄逻辑。
- **批量行三动作，作用域 = 当前过滤结果集**（对齐自定义标签页「全选/取消」的可见集语义）：
  - `全选可见(N)`：过滤集全部勾选（N 实时联动）；
  - `反选`：**过滤集内翻转**（勾变不勾、不勾变勾）——配合过滤即为「排除某类」；
  - `清空`：全部清空（不受过滤限制）。
- **勾选集 `Set<String>` 独立于过滤视图**：搜索/筛选切走后已选项保持勾选，回到视图仍可见（自定义标签页「看不见也删不掉」同款防线）。
- **行结构**：SourceIcon + 名称 + 引擎徽标 + Checkbox（folder 是 vod 级属性无站点级角标，见 §四）；**web 源可勾**（徽标「Web·仅DsPlayer端」提示——地址重写直出，见 §4.1），默认不预勾。
- **999+ 性能**：ListView.builder 惰性构建；勾选 Set O(1) 判定；过滤在输入/切 chip 时对 activeSites 全量算一次（千级 filter 毫秒级，实测环境 393 源全量检测同量级无压力）。
- **State 化红线（自定义标签页实锤坑）**：搜索词/引擎 chip/勾选集全部放弹层 State（StatefulWidget），键盘 inset 触发的弹层重建不得重置。
- **布局四档沿用**（list/grid/compact/icons，site_picker 的 delegate 与步长函数直接复用，item 加勾选态）——icons 图标墙在批量勾选场景反而最高效；P1 先 list + grid，compact/icons 随手补。
- UiActions id：`t4pick.all` / `t4pick.invert` / `t4pick.clear` / `t4pick.confirm` + 行级 `t4pick.row.<key>`。

TV 适配：配置页以触屏为主（同编程调试/沙盒口径，实验室入口对 TV 弹 toast 拦截）；端点本身 TV 无关（对端消费）。

## 六、数据与持久化

| 键 | 类型 | 默认 | 说明 |
|---|---|---|---|
| `Pref.shellT4Enabled` | bool | true | 总开关（关=两个端点 404） |
| `Pref.shellT4Keys` | List\<String\> | 空 | 选中的 siteKey 集合；源删除/回收时容错（生成时按现存 sites 交集） |

实现落点：新建 `lib/services/gateway/t4_export.dart`（端点 handler + t4.json 生成 + 序列化器 + url 重写，纯函数可单测），`LocalGateway._handle` 加两个路由分支（`/t4.json`、`/t4/` 前缀），UI 一个页面。**不新增服务、不新增进程、不动引擎层**。

## 七、安全水位

与现有 `/api/<key>/proxy`、网关首页同水位（9978 无鉴权、绑 anyIPv4 的既定暴露面）：t4.json 暴露的是源名称/结构化清单（低敏，不含 token/配置 pwd 明文——api 指向 /t4/ 路由而非原 api，**原 api 的 pwd 参数被封在网关中转内部不下发**）。总开关供在意者关闭。与 GATEWAY-HOME-DESIGN 的安全口径一致，不新增鉴权机制。

## 八、边界与非目标

- **action（POST）/ refresh**：不透传（对端壳子普遍不发；P2 若有真实消费再补）。
- **嗅探/解析（parse=1/jx=1）**：play 响应原样透出 `parse/jx/js/parse_extra/headers` 字段——**由对端壳子自带的解析器与嗅探器消费**，本机不代劳（跨壳子的 sniff 脚本执行环境差异大，代劳是伪需求）。
- **`parses` / `lives` 随配置导出**（2026-10-14 用户补充需求）：对端壳子遇到 jx/parse 官源没有解析器就播不了——`parses` = 生效解析池（`ParseManager.resolvePool`：用户手动 + profile 携带的启用集，与壳内 jx 消费同口径，`toDbMap` TVBox 形态序列化）；`lives` = 启用的手动电视源优先（`customLiveUrl` 非空 → 单条 `{name,type:0,url}`，与壳内「覆盖」语义一致），否则透传 profile 配置原文的 lives（site box）。`wallpaper` 仍恒空。
- **LAN IP 漂移**：api 以请求 Host 为基址动态生成，t4.json 每次访问自适应；但对端**已缓存**的旧地址在 IP 变化后失效，需重新导入（写进 UI 说明文案）。
- **二维码**：P2 可选（局域网扫码导入体验补强）。
- **性能**：每次请求经 T4Client 全链（无本地缓存）——对端壳子自有刷新节奏；首页/分类结果不做网关级缓存（与壳内自用同水位，避免双写失效复杂度）。
- **同名源**：sites 以 key 唯一，name 重复不影响（key 已天然隔离）。
- **web 源的边界**（§4.1 已述，此处汇总）：①回环地址换 host 段保端口（服务监听 0.0.0.0 可达）；②TVBox/FongMi 不识别 web 条目（方言），只有 DsPlayer 系消费端可用——选择器徽标与 UI 文案如实提示，不承诺跨壳子；③web 页面内部引用绝对回环地址的资源不由重写覆盖（页面内事，边界）。

## 九、实施拆分

| 阶段 | 内容 | 量级 |
|---|---|---|
| **P0** | `t4_export.dart`（序列化器 + url 重写 + `webRewrite` + 两端点 handler）+ 网关路由挂载 + 单测（序列化/重写/请求判定/web 四形态重写） | 核心，~350 行 |
| **P1** | 配置页 UI + 实验室入口卡改造 + 源选择器弹层（筛选体系/批量行/勾选集搬 site_picker 与 _SiteMultiPicker 资产）+ Pref 持久化 + UiActions id | ~400 行 |
| **P2**（弹性） | 二维码、门户页快速入口、action 透传 | 按需 |

## 十、验收清单

1. 本机浏览器 `GET /t4.json`：选中源全部出现、api 指向请求 Host、icon 规则正确；
2. 另一台设备/模拟器上的 TVBox 或 FongMi 导入该地址：分类/搜索/详情/播放四链全通（重点 qjs 引擎源 + play 代理地址重写后对端可拉流）；
3. 另一台 DsPlayer 导入局域网地址：整套源集合（含 qjs / dr3 / py）跨设备复现（本机导入已按用户裁决撤销，见 §5.2）；
4. web 源置灰不可选；总开关关闭后两端点 404；
5. 源删除后 t4.json 容错（不出现死条目）；
6. TV 上入口被拦截弹 toast（与编程调试同口径）；
7. **999+ 源压力**（实测环境 393 源即可代验）：选择器滚动流畅（builder 惰性）、搜索/切 chip 过滤即时、`全选可见/反选/清空` 计数与结果正确（重点：过滤后已选项不丢）；
8. **web 源导出**：`web://http://127.0.0.1:<port>` 形态与 `file:///sdcard/…` 形态各选一个，t4.json 里地址已重写；在另一台 DsPlayer 导入后 WebPane 能打开页面（TVBox/FongMi 导入时该条目被忽略且不影响其他源）。
