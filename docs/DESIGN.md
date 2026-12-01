# AI 多功能智能规则聚合壳子 · 设计文档

> 状态：持续维护 ｜ 最后更新：2026-10-20
> 全新独立项目 **DsPlayer**（`<repo>`）。作为**全新自研工程**，功能与规则协议参考业界成熟做法（T4/drpyS 生态多家实现、DrPlayer 等），实现规则源的首页 / 分类 / 搜索 / 详情 / 播放链路。目标效果参考 `<DrPlayer>`（Web 版）。

---

## 1. 项目定位

| 维度 | 决策 |
|---|---|
| 形态 | Flutter 跨平台应用：Android / iOS / Windows / Linux / macOS（无 Web） |
| 定位 | 通用**智能规则聚合壳子 + 运行环境管理工具**——不含任何特定内容平台业务，也不针对特定内容形态；内容完全来自用户自行配置的规则源。可存活形态 = 浏览器 + 规则编辑器 + 运行环境管理器 |
| 核心能力 | 源管理 → 首页推荐 → 分类筛选浏览 → 单源/聚合搜索 → 详情（多线路/选集）→ 播放（直链/多画质/嗅探/解析） |
| 技术栈 | Flutter 3.47.2 + GetX + Hive(hive_ce) + dio + media_kit（MIT，自研播放器内核构建的底座；media_kit/canvas_danmaku/audio_service 等沿用既有 fork 依赖） |
| 代码策略 | **全新 Flutter 工程**。业务代码（T4 协议、页面、服务）全新编写；基建代码（MPV 播放器内核、通用组件 common/widgets、存储/主题/平台工具）参考业界成熟做法**自研实现**（播放器内核详见 §6.6）；平台工程（android/ios/…）按 Flutter 标准脚手架精简重建 |

License 说明：本项目代码自研实现，media_kit（MIT）等依赖随其各自 License。DrPlayer 为 MIT，仅参考功能设计与协议行为，不复制其代码。

---

## 2. 参考分析结论

### 2.1 DrPlayer（Vue3 Web，功能与协议参考）

- **架构本质**：前端不做爬虫解析，每个源就是一个 drpyS T4 HTTP 端点（`site.api` 即完整 URL），全部业务是「六个 GET + 一个 POST」的拼参与解析（`dashboard/src/api/modules/module.js`）。
- **功能清单**（本壳子对应实现）：源配置管理、换源、首页仪表盘、点播（分类 tabs + 筛选 + 海报网格无限滚动）、单源/聚合搜索、详情（线路/选集/收藏）、播放器（倍速/画质/选集面板/跳过片头片尾/自动连播/进度记忆）、电视（可后期）、收藏/历史、设置。
- **UI 风格**：Arco Design 专业 SaaS 风——紧凑高信息密度、克制留白、暗色优先、PC 侧边栏 + 移动底部导航双壳，设计令牌体系 `--dp-*`（`dashboard/src/styles/design-system.css`）。

### 2.2 基建组件要求（自研清单）

播放器内核与通用基建按以下需求**自研实现**：

| 模块 | 落点 | 要求 |
|---|---|---|
| 播放器内核（PlayerKernel 抽象 + Exo / MPV / IJK 三实现） | `lib/plugin/player_kernel/`、`lib/plugin/mpv_kernel/` | 基于 media_kit（MIT）自研 MPV 内核（`MpvKernel`/`MpvVideoView`），封装 Exo（video_player）；统一 KPI：渲染/手势/字幕/控制栏/全屏/PiP/shader 超分 |
| 桌面全屏/横竖屏 helper | `lib/plugin/mpv_kernel/utils/fullscreen.dart` | 自研 |
| 弹幕渲染 | canvas_danmaku（git 依赖） | 沿用第三方库；数据源层自写「任意来源弹幕列表 → 适配器」（T4 `danmaku` 字段返回弹幕文件 URL 时加载） |
| dio 组装（http2/代理/重试/解压） | `lib/http/init.dart` + `retry_interceptor.dart` | 自研，无 baseUrl、无签名；`LoadingState` sealed class 自建 |
| 分页基座 | `lib/pages/common/paged.dart` | 自研，分类/搜索/收藏/历史列表复用 |
| common/widgets 组件库 + 骨架屏 | `lib/common/` | 自研：network_img_layer、custom_toast、dialog、loading_widget、scroll_behavior、grid/waterfall delegate、sliver 系列、scaffold 系列、gesture 识别器（播放器硬依赖）、progress_bar |
| GStorage/Pref 存储模式 | `lib/utils/storage*.dart` | 自研机制 |
| 主题系统 | `lib/utils/theme_utils.dart` + `scale_app.dart` + dynamic_color | 自研（Material 3 + 动态取色 + 全局 UI 缩放） |
| 平台适配 | `platform_utils` / `max_screen_size` / window_manager 初始化 / jnigen 绑定 | 自研（Android jnigen 连同 `lib/utils/android/`、`tool/jnigen.dart`） |
| **不保留** | `lib/http/` 特定平台 api 全家、accounts、签名算法、具体站点页面 | 一律不引入 |

---

## 3. 总体架构

### 3.1 分层

```
┌────────────────────────── UI 层（lib/pages/*） ──────────────────────────┐
│  Shell(桌面侧栏/移动底导航) · Home · Vod(分类) · Search · Detail · Player │
│  Favorite · History · Settings          （view.dart + controller.dart）  │
├────────────────────────── 状态层（GetX Rx） ────────────────────────────┤
│  SiteController(全局源) · 列表基类 CommonListController · Obx           │
├────────────────────────── 领域层（lib/services/t4/） ───────────────────┤
│  T4Client(协议) · PlayResolver(播放状态机) · Sniffer(嗅探) · Parser(解析) │
├────────────────────────── 数据层 ───────────────────────────────────────┤
│  T4Request(dio) · models/(T4 POJO) · GStorage/Pref(Hive)                │
├────────────────────────── 基建层（自研） ────────────────────────────────┤
│  player_kernel · mpv_kernel · common/widgets · theme · platform utils  │
└─────────────────────────────────────────────────────────────────────────┘
```

### 3.2 目录结构（目标）

> 全部模块自研；`【新】` = 新建，`【自研】` = 参考业界做法自研。无任何「搬运」来源标注。

```
lib/
├── main.dart                    # 【新】启动流程：binding→GStorage→Pref→平台分支→GetMaterialApp
├── build_config.dart            # 【新】
├── router/app_pages.dart        # 【新】全新路由表
├── http/
│   ├── init.dart                # 【自研】T4Request：无 baseUrl、无签名拦截器的 dio 单例（adapter/重试/解压）
│   ├── loading_state.dart       # 【自研】
│   └── retry_interceptor.dart   # 【自研】
├── models/
│   └── t4/                      # T4 数据模型（手写 fromJson，见 §5）
├── services/
│   ├── t4/
│   │   ├── t4_client.dart       # 六大接口（§4.2）
│   │   ├── play_resolver.dart   # 播放状态机（§4.3）
│   │   ├── sniffer.dart         # 嗅探（WebView 内置 + 外部服务双实现）
│   │   ├── parser_service.dart  # jx JSON/WebView 解析器
│   │   └── play_url_codec.dart  # $$$/#/$ 三层编解码
│   ├── site_service.dart        # 源管理（§6.1）
│   ├── history_service.dart     #
│   └── favorite_service.dart    #
├── pages/
│   ├── shell/                   # 桌面 NavigationRail + 移动底导航壳（【新】）
│   ├── home/  vod/  search/  detail/  favorite/  history/  settings/   # 【新】
│   └── common/                  # paged.dart 等分页/共享组件（【自研】）
├── plugin/
│   ├── player_kernel/           # PlayerKernel 抽象基类 + kernel_view（【自研】）
│   └── mpv_kernel/              # 基于 media_kit 自研 MPV 内核 MpvKernel/MpvVideoView（【自研】§6.6）
├── common/                      # 【自研】通用组件（清单见 §2.2）
└── utils/                       # storage*.dart、platform_utils、theme_utils、grid/waterfall 等【自研】+ app_colors.dart（令牌）
```

---

## 4. T4 (drpyS) 协议规格

### 4.1 源配置模型

配置来自 drpyS 站点的 `/config/...?pwd=...` JSON（`sites` 数组），本壳子只需处理 T4：

```jsonc
{
  "sites": [
    {
      "key": "drpyS_大象影视",           // 模块标识（唯一）
      "name": "大象影视(DS)",
      "type": 4,                          // 只启用 type===4
      "api": "http://127.0.0.1:5757/api/大象影视?pwd=dzyyds",  // 完整 T4 端点
      "searchable": 2,                    // 0=不可搜
      "quickSearch": 0,
      "filterable": 1,                    // 0=无筛选
      "ext": ""                           // extend 透传参数（对象则 JSON 序列化）
    }
  ],
  "lives": [...], "spider": "...", "wallpaper": "..."   // 其余字段忽略
}
```

用户可通过「配置 URL」导入（壳子定期/手动刷新），也可手动添加单个源。每个源请求一律带 `extend` 参数（值为源的 `ext`，空则不带）。

### 4.2 六大接口（全部 GET，直接对 `site.api` 拼参）

| 用途 | 参数 | 响应关键字段 |
|---|---|---|
| **首页** | `?filter=1&extend=` | `class:[{type_id,type_name}]`、`filters:{tid:[{key,name,value:[{v,n}]}]}`、`list:[vod]`（推荐） |
| **分类** | `?ac=category&t=<type_id>&pg=<1起>&ext=<b64(JSON)>&extend=` | `list:[vod]`、`total|recordcount`、`pagecount|totalPages`、`limit|pagesize` |
| **详情** | `?ac=detail&ids=<vod_id>&extend=` | `list:[vod完整结构]`（见下） |
| **搜索** | `?wd=<关键词>&pg=&extend=` | 同分类响应 |
| **播放** | `?ac=play&play=<选集URL>&flag=<线路名>&extend=` | 见 §4.3 |
| **动作** | POST `{ac:"action", action, value, extend}` | 通用 JSON（P2 期可选） |
| **刷新** | `?refresh=1&extend=` | 通用 JSON（P2 期可选） |

vod 通用结构（首页/分类/搜索的精简项 + 详情的完整项）：

```jsonc
{
  "vod_id": "123", "vod_name": "片名", "vod_pic": "https://...",
  "vod_remarks": "更新至第x集",           // 卡片角标
  // 详情完整项：
  "vod_content": "简介", "vod_year": "", "vod_area": "", "vod_lang": "",
  "vod_actor": "", "vod_director": "", "vod_class": "类型", "vod_score": "8.5",
  "vod_play_from": "线路A$$$线路B",       // $$$ 分线路
  "vod_play_url": "第01集$url1#第02集$url2$$$第01集$urlA#第02集$urlB",
  "vod_tag": ""                           // "action" 为特殊动作条目
}
```

**通用约定**：
- 分页终止：`pagecount` 优先；缺失时以 `vod_id === 'no_data'` 哨兵或空 list 判定无下一页；各处解析必须过滤 `no_data` 条目。
- `ext` = `Base64(JSON.stringify({筛选key: 选中v}))`（标准 Base64，CryptoJS 兼容）。
- 请求超时默认 30s；请求头 `Accept: application/json`；封面图加载**不加 Referer**（等价 no-referrer 防盗链规避）。

### 4.3 播放状态机（`ac=play` 响应，核心）

```
响应 JSON { parse, jx, url|play_url, headers|header, danmaku, js, parse_extra }
    │
    ├─ jx === 1            → PlayType.parse    交给解析器（§4.5），url 为待解析页/接口
    ├─ parse === 0         → PlayType.direct   直链播放
    │     url 为数组 [名称,URL,名称,URL,...] → 解析为多画质列表，默认第一个
    │     url 为字符串 → 单画质
    ├─ parse === 1         → PlayType.sniff    嗅探（§4.4），携带 js 脚本与 parse_extra
    └─ 其他/响应为字符串    → PlayType.direct   当直链
（全部分支：headers = headers|header 双字段名兼容，可为对象或 JSON 字符串）
```

**选集 URL 特殊前缀**：
- `push://...` → 找 `key === 'push_agent'` 的源，把内容当 `ids` 请求其 detail，替换当前线路/选集（P2）。
- `novel://`（JSON 小说）、`pics://`（`&&` 分隔图片）→ 阅读/漫画模式（P3，可砍）。

**播放地址治理**：
- T4 返回的 `headers` 注入到播放器请求（media_kit `httpHeaders`）。
- 可选「代理播放」：把 url 与 headers Base64 后填入 drpyS 模板
  `http://<host>:5757/unified-proxy/proxy?form=base64&auth=drpys&url=<b64url>&headers=<b64headers>&type=<type>`（设置页可配模板开关）。

### 4.4 嗅探（PlayType.sniff）

双实现，设置页可选：
1. **外部嗅探服务**（默认，drpyS 自带）：`GET <snifferUrl>?url=<页面>&mode=0&is_pc=<0|1>&timeout=<ms>&script=<js>`，响应 `{code:200, data:[{url}]}；`parse_extra` 存在时直接追加参数。
2. **应用内 WebView 嗅探**：flutter_inappwebview（移动）/ desktop_webview_window（桌面）加载页面，拦截首个视频媒体请求（.m3u8/.mp4/.flv Content-Type 或 URL 特征）。P1 先实现外部服务，WebView 兜底 P2。

### 4.5 解析（PlayType.parse，jx=1）

解析器列表随配置（`parses` 数组）或手动添加，类型两种：
- `json`：`GET <parser.url><encodeURIComponent(待解析url)>`，按配置的 `urlPath`（如 `url`）取直链；
- `web`：WebView 打开，走 §4.4 嗅探。

---

## 5. 数据模型（`lib/models/t4/`）

手写 fromJson（self-contained，不用 json_serializable）：

```dart
class T4Site {  key, name, api, ext, searchable, quickSearch, filterable; fromJson(配置sites项) }
class T4Category { typeId, name; }                      // class[]
class T4FilterGroup { key, name, List<T4FilterOption> options; }   // filters[tid][]
class T4FilterOption { value, label; }                  // {v, n}
class T4Vod {                                           // 统一卡片/详情模型
  vodId, vodName, vodPic, vodRemarks;
  // 详情扩展（late final，详情时填充）
  content, year, area, lang, actor, director, vodClass, score;
  List<T4PlayLine> lines;                               // 解析自 play_from/play_url
}
class T4PlayLine { name; List<T4Episode> episodes; }
class T4Episode { name, url; }
class T4Page { List<T4Vod> list; int page; bool hasNext; }  // 分页归一（no_data 处理）
class T4PlayResult {                                    // play 状态机输出
  PlayType type;                                        // direct/parse/sniff
  String url; List<T4Quality> qualities;
  Map<String,String> headers; String danmakuUrl;
  String? sniffScript; Map<String,String>? parseExtra;
}
enum PlayType { direct, parse, sniff }
class T4Quality { name, url; }
```

解析失败容忍策略：所有字段空安全，单集 `name$url` 缺 name 时用「第N集」兜底。

---

## 6. 核心模块设计

### 6.1 源管理（site_service.dart）

- 数据源三种：配置 URL 导入（校验含 `sites` 数组）、手动增删改单源、导入/导出 JSON。
- 全局当前源：`SiteController`（GetX 全局 `Get.put`，持久化 `key+api+ext` 三元组——**详情/收藏/历史必须携带该三元组**，换源回跳不污染当前源）。
- 换源交互：点播页顶栏「片源」按钮 → 弹层列表（名称搜索 + `(DS)` 等 tag 过滤 + 当前源高亮）。
- 源连通性测试：`ac=detail&ids=1` 空跑测活，列表显示延迟徽标（P2）。

### 6.2 首页（home）

请求 `?filter=1` 后：
- 顶部横向分类 chips（`class[]`，点击跳点播页定位该分类）；
- 「推荐」海报网格（`list[]`，复用 CommonListController 翻页——首页推荐多数源支持 `ac=category` 同参数翻页，不可翻页时隐藏加载更多）；
- 布局：PC 多列响应式网格；移动端 3 列瀑布/网格。

### 6.3 点播/分类（vod）

- 分类 tabs（横向滚动 TabBar：推荐 + class[]，右侧「全部」弹窗列出全部分类）。
- 筛选面板（`filters[tid]`）：每组一行「组名 + 横向滚动可勾选 chips」，选中项合成 `ext` Base64；筛选状态持久化到 Get 参数，返回恢复。
- 海报网格：复用 `Grid.videoCardHDelegate` + waterfall；卡片 = 封面（network_img_layer，圆角、 remarks 角标浮层）+ 两行内标题；无限滚动 + 底部 loading/没有更多/空态 + 骨架屏（skeleton/video_card_v）。
- 列数：手机 3、横屏平板 4–5、桌面按宽度自适应 5–10（SliverGridDelegateWithExtentAndRatio 已支持）。

### 6.4 搜索（search）

- 单源搜索：点播页内搜索框，复用分类网格，`wd` 参数。
- 聚合搜索（独立页）：并发对所有 `searchable!==0` 源执行 `Promise.allSettled` 等价（`Future.wait` + 每源独立错误捕获），左侧源列表（名称+结果数+加载态/错误重试），右侧当前源结果网格，每源独立翻页。并发上限 6（ponytail：简单信号量即可）。

### 6.5 详情（detail）

- 上半部：播放器（进详情自动播放第一集或记忆集）；下半部 Sliver：信息卡（封面 + 标题/年份/地区/类型 tags + 简介 expandable + 收藏按钮）→ 线路按钮组（带集数 badge）→ 选集网格（正/倒序切换、智能列数、当前集高亮）。
- 移动端：详情页为独立路由（沉浸式，无底导航）；选集面板在播放器页用 bottom sheet + 详情页双入口。
- 播放状态记忆：history box 记录 `{siteKey, api, ext, vodId, lineIndex, episodeIndex, position}`。

### 6.6 播放器内核（player_kernel + mpv_kernel，自研，核心工作量）

自研播放链路：`PlayerKernel` 抽象基类（`lib/plugin/player_kernel/player_kernel.dart`，含 KPI UI/手势平台层）→ `MpvKernel`（基于 media_kit MIT 自研）/ `ExoKernel`（video_player）/ `IjkKernel`（桥接式插件）。内核继承自研，无特定平台业务残留：

| 抽象层 | 职责 |
|---|---|
| `PlayerKernel.setDataSource` | 仅收 `DataSource` + 元数据，`onPositionChanged` 回调由宿主自行记历史 |
| 内核 API | seek/倍速/音量亮度/全屏（桌面原生+移动方向）/PiP（Android jnigen + 桌面窗口）/shader 超分/字幕/手势层/弹幕挂载 |
| 弹幕 | `danmuWidget` 注入机制，壳子自写 `T4DanmakuWidget`：加载 `danmaku` URL（json/xml 弹幕文件）→ canvas_danmaku，适配任意来源弹幕列表 |
| 进度条 | 支持跳过片头片尾分段标记 |

播放器页功能（对齐 DrPlayer）：倍速（长按 2x）、多画质切换（换 URL 重播 seek 保持）、选集面板、自动下一集（播完倒计时弹窗，可关）、跳过片头/片尾（设置秒数，进度条标记 + 自动 seek）、进度记忆（进入时 `seekTo` 上次位置并 toast）。

### 6.7 收藏 / 历史

- 各一个 Hive box：收藏 `{site三元组, vod 精简字段, 时间}`；历史 `{site三元组, vod, line/episode index, position, 时间}`。
- 页面：分类 tabs（按源名分组）+ 海报网格 + 搜索过滤 + 导入/导出 JSON + 清空；历史卡片显示「线路-集名」与继续观看进度条。
- 详情页按 `siteKey+vodId` 判断已收藏；历史去重同键覆盖。

### 6.8 设置

分组卡片：源配置（配置 URL / 手动源管理 / 导入导出）、播放器（默认倍速、跳过片头片尾、自动连播、渲染后端、超分 shader）、网络（超时、HTTP2、代理播放模板开关、嗅探方式与地址）、外观（主题模式、种子色、动态取色、UI 缩放、亮暗）、数据（备份恢复 JSON）、关于。

---

## 7. UI / UX 设计规范

### 7.1 设计原则（对标 DrPlayer SaaS 质感）

专业、紧凑、高信息密度、克制；不要玩具感。Material 3 为基础，叠加以「密度」为核心的调整：紧凑卡片间距（8/12/16 栅格）、小号圆角（卡片 10–12、弹窗 16–20）、去大面积留白；中文操作文案；亮暗双主题全量对比度校验；空态/加载态/错误态三态齐备（loading_widget + skeleton + http_error）。

### 7.2 App Shell

```
桌面 (>900px)                          移动 (≤900px)
┌──┬──────────────────────────┐   ┌──────────────────┐
│S │  TopBar(返回·搜索·主题)   │   │ TopBar           │
│i ├──────────────────────────┤   ├──────────────────┤
│d │                          │   │                  │
│e │      Content             │   │     Content      │
│b │   (独立滚动, 内容不整页滚) │   │                  │
│a ├──────────────────────────┤   ├──────────────────┤
│r │  StatusBar(版本/源状态)   │   │ ▣Home ▣点播 ▣搜索 ▣我的 │
└──┴──────────────────────────┘   └──────────────────┘
侧栏 NavigationRail: 首页/点播/搜索/收藏/历史/设置
  展开带文字 200dp，收起仅图标 56dp，状态持久化
「我的」→ bottom sheet：收藏/历史/设置/导入导出
```

- 详情/播放路由标记 `immersive`：隐藏底导航，顶栏只留返回（`simple_scaffold` + route meta 思路）。
- 断点：`LayoutBuilder` + `PlatformUtils`；桌面宽 ≥1100 时部分页（详情）双栏。

### 7.3 设计令牌（--dp-* → Dart）

| Token | Light | Dark | 用途 |
|---|---|---|---|
| bg-app | `#F6F7F9` | `#0F1115` | 页面底 |
| bg-surface | `#FFFFFF` | `#171A21` | 卡片/弹窗 |
| bg-hover | `#EFF1F4` | `#1F2430` | hover/按压 |
| border | `#E3E6EB` | `#2A2F3A` | 分隔线 |
| text-1 / 2 / 3 | `#1A1D24` / `#5A6072` / `#9AA1B0` | `#E8EAF0` / `#A8AEBD` / `#6B7280` | 三级文字 |
| primary | 种子色（默认 `#3B82F6`，可动态取色/自选） | 同左 | 主操作/选中态 |
| success/warning/danger | `#22C55E/#F59E0B/#EF4444` | 提亮 10% | 状态 |
| shadow-1/2/3 | 0/1/2 档 | 暗色用更高亮度描边替代阴影 | 层级 |

实现：常量表 `lib/utils/app_colors.dart` + `ThemeUtils.getThemeData`（自研 Material 3 主题）；卡片统一 `CardTheme(radius 12, elevation 0, border)` 保证「扁平+描边」质感。

### 7.4 页面线框

**点播页**（最核心）：

```
┌ 片源▾ 大象影视(DS) ┃ 🔍片内搜索┐        ← 顶栏：换源 + 搜索
├──────────────────────────────┤
│ 推荐 电影 剧集 综艺 动漫 …  ⚙筛 □全部 │  ← 分类 TabBar
│ [筛选面板(展开时): 类型|剧情 动作 科幻…  年份|2024 …] │
├──────────────────────────────┤
│ ┌────┐ ┌────┐ ┌────┐ ┌────┐ │
│ │海报│ │海报│ │海报│ │海报│ │   ← 网格 vod_remarks 角标
│ │名称│ │名称│ │名称│ │名称│ │
│ └────┘ └────┘ └────┘ └────┘ │   ← 无限滚动 + 骨架屏
└──────────────────────────────┘
```

**详情页**：

```
┌ ← 返回 ──────────── ⭐收藏 ┐
│ ┌────────播放器─────────┐ │
│ │   (16:9, 沉浸)         │ │
│ └───────────────────────┘ │
│ 封面  片名 [年份][地区][类型]│
│  ▣    ★8.5 简介(可展开)    │
├───────────────────────────┤
│ 线路: (线路A·32集) (线路B·30集) │
│ ┌──┬──┬──┬──┬──┬──┐  ↑↓排序 │
│ │01│02│03│04│05│06│  选集网格 │
│ └──┴──┴──┴──┴──┴──┘        │
└───────────────────────────┘
```

**播放器控制层**（自研 MPV 视图 + 共享控制层）：顶栏（返回/标题/换源/选集）；底部（播放/暂停·进度条(片头片尾标记)·下一集·画质▾·倍速▾·弹幕开关·全屏）；左侧滑亮度、右侧滑音量、水平滑 seek（控制层统一组件，见 `CONTROL-BAR-UNIFY-DESIGN`）。

---

## 8. 存储设计（Hive）

| Box | Key | 内容 |
|---|---|---|
| `setting`（沿用） | SettingBoxKey.* | 全部设置项 + Pref 同步读 |
| `site`（新） | — | `sites` 列表（T4Site 适配器）、`currentSite` 三元组、`configUrls` |
| `history`（新） | `siteKey:vodId` | 历史记录（含进度） |
| `favorite`（新） | `siteKey:vodId` | 收藏 |
| `searchHistory`（新） | — | 搜索词列表 |
| 删除 | 特定平台 userInfo / accounts 相关 box | — |

---

## 9. 平台适配要点

- **平台工程**：`flutter create` 生成五端工程后按 Flutter 标准脚手架精简：android（Manifest 权限、jnigen 配置）、macos/windows/linux runner（窗口配置、entitlements）。
- **Android**：横竖屏/折叠屏（max_screen_size + jnigen，见 `lib/utils/android/`、`tool/jnigen.dart` 并运行 `dart run tool/jnigen.dart`）；PiP；audio_service 后台播放（仅 mobile/macos 初始化）。
- **桌面**：window_manager 初始化（窗口位置记忆 `calc_window_position`）、Esc 返回 BackDetector、原生全屏、桌面 PiP（窗口化）、鼠标手势（view 已含）。
- **构建**：自研构建脚本（`tools/dev.ps1`）生成版本号与出包，无需平台补丁。
- 图片防盗链：`cached_network_image_ce` 请求头不带 Referer；个别源需要 Referer 时在源扩展配置里支持 `header` 字段（P2）。

---

## 10. 里程碑（供安排后续开发）

| 期 | 内容 | 验收标准 |
|---|---|---|
| **P0 骨架**（~4 天） | `flutter create` 新工程 + pubspec（按 §2.2 清单裁剪依赖）→ 自研基建（player_kernel/mpv_kernel、common/widgets、storage/theme/platform utils）→ T4Request、新路由与 Shell 双壳、主题令牌 | 五端可编译运行；analyze 通过；空白壳 + 主题 + 播放器 demo 播本地流 |
| **P1 核心链路**（~5 天） | T4Client 六接口 + 模型 + 源管理 + 首页/分类筛选/单源搜索/详情/直链播放（含多画质、headers、进度记忆、收藏历史） | 配置真实 drpyS 站点完成：浏览→搜索→详情→直链播放全流程 |
| **P2 播放增强**（~4 天） | 嗅探（外部服务+WebView 兜底）、jx 解析器、代理播放模板、自动下一集、跳过片头片尾、聚合搜索、换源、导入导出、设置全量 | parse=1/jx=1 的源可播；聚合搜索可用 |
| **P3 打磨**（弹性） | 弹幕适配层（T4 danmaku URL）、电视（lives）、push://、小说/漫画阅读、源测活、桌面双栏详情、动效打磨 | 对齐 DrPlayer 完整体验 |

### 关键风险

1. **播放器内核自研**（PlayerKernel/三内核统一）是 P0 最大单项工作量，建议先定内核抽象基类与回调接口，逐步 analyze 驱动。
2. **Flutter SDK 版本耦合** 3.47.2——保持 Flutter 版本不动。
3. License 传染性：第三方依赖（media_kit MIT、canvas_danmaku 等）随其各自 License，本项目代码自研发布。
4. 嗅探/解析依赖外部服务（drpyS 5757/57573），应用内 WebView 嗅探是 P2 的兜底关键，桌面端 desktop_webview_window 能力需提前验证。