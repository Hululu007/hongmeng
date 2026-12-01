# 首页浏览器模式设计（HOME-BROWSER-DESIGN）

> 状态：部分实施（T0–T9 代码完成，真机 18 项待验） ｜ 最后更新：2026-10-20 ｜ 关联代码：lib/pages/browser/、lib/services/browser/、lib/services/browser_prefs.dart、lib/services/browser_downloader.dart、android/app/src/main/kotlin/com/dsplayer/ds_player/MainActivity.kt
> 配套原型：[prototype/28-home-browser.html](prototype/28-home-browser.html) ｜ 实施交接单：[HOME-BROWSER-IMPLEMENTATION-PROMPT.md](HOME-BROWSER-IMPLEMENTATION-PROMPT.md)（分层架构 + 批次表 + DoD）
>
> **实施记录（2026-10-20）**：T0–T9 代码已按分层落地（L0 `services/browser/` 纯逻辑 + `browser_prefs` 存储单点；L1 `pages/browser/browser_controller.dart` + data/find mixin；L2 widgets 单点创建 WebView；L3 `browser_page.dart` 装配）。**L0 目录严格只含纯函数**：依赖 storage_pref 的 `browser_prefs.dart` 与依赖平台通道的 `browser_downloader.dart` 上移到 `lib/services/` 根，`test/browser_layer_test.dart` 自动守卫 import/Pref 单点/WebView 单点/兄弟互引四条纪律。能力矩阵全部接通；真机 §十七 清单因无设备在线未执行，不得视为已验收。

## 一、背景与目标

首页内容源三选一（`ProCatalog.homeSourceModes`，open 版恒全部可选）：**浏览器（默认）/ 跟随点播 / 自定义源**。浏览器是**产品的中立门面**——它必须自己就是一个好用的浏览器，而不是「能打开一个网址的壳」。

现状（`home_browser_view.dart` 约 260 行）只覆盖了最小闭环：后退 / 地址输入 / 刷新 / 首页，单 WebView，无标签、无书签、无历史、无下载、无页内查找、无桌面版、无长按链接菜单、不处理 `window.open`。用户明确要求「媲美一般浏览器，基础功能对标 Via 浏览器，要包含新开窗口」。

**本期目标**：把首页浏览器做成一个**能力完整、可日常使用**的纯浏览器。

**明确不做**（用户拍板）：油猴脚本、广告拦截、扩展体系、无痕模式（无法兑现隐私承诺，不如不做）。

**产品口径**：浏览器属于**基础能力，全部用户可用全部浏览器功能（标签/书签/历史/下载）**。这与「壳靠浏览器 + 规则编辑器 + 运行环境管理存活」的定位一致，见 CLAUDE.md 产品定位红线。

## 二、能力矩阵（对标 Via）

| 能力 | Via | 现状 | 本期 | 批次 |
|---|---|---|---|---|
| 地址栏（URL/关键词判定） | ✅ | 仅补 `https://` | ✅ 搜索引掣回落 | B0 |
| 前进 / 后退 / 刷新 / **停止** | ✅ | 仅后退/刷新 | ✅ 四态齐全 | B0 |
| 加载进度 | ✅ | ✅ | 保留 + 地址条内嵌细条 | B0 |
| **多标签 / 新开窗口** | ✅ | ❌ | ✅ 上限 5（宽屏 8） | B1 |
| `window.open` 拦截 | ✅ | ❌ | ✅ 转入新标签 | B1 |
| 会话恢复（重启还原标签） | ✅ | ❌ | ✅ 只恢复 URL | B1 |
| 书签 | ✅ | ❌ | ✅ 增删 + 起始页入口 | B2 |
| 历史 | ✅ | ❌ | ✅ 按日分组 + 搜索 + 清空 | B2 |
| 下载 | ✅ | ❌ | ✅ 系统 DownloadManager | B2 |
| 页内查找 | ✅ | ❌ | ✅ 计数 + 上下跳 | B3 |
| 长按链接菜单 | ✅ | ❌ | ✅ 新标签/后台/复制/分享 | B3 |
| 电脑版网站（UA） | ✅ | ❌ | ✅ 全局 + 站点级 | B3 |
| 分享 / 复制链接 | ✅ | ❌ | ✅ | B2 |
| 清除浏览数据 | ✅ | ❌ | ✅ 勾选式 | B3 |
| 全屏 | ✅ | ❌ | ✅ 走壳全屏能力 | B3 |
| 脚本 / 去广 / 扩展 / 无痕 | ✅ | ❌ | ❌ 非目标 | — |

## 三、页面结构

浏览器始终占据首页 tab 的内容区（底栏由壳负责，不重复绘制）。

```
┌─────────────────────────────────────────────┐
│ [◀] [▶]  🔒 example.com/path…   [⟳] [▣3] [⋮] │  ← 工具栏（52dp）
├─────────────────────────────────────────────┤
│                                             │
│              WebView 内容区                  │
│                                             │
│   （加载中：工具栏下沿 2px 进度条）            │
│   （页内查找：内容区顶部浮条，不挤压布局）      │
└─────────────────────────────────────────────┘
```

三种内容形态，互斥：

| 形态 | 触发 | 内容 |
|---|---|---|
| **起始页** | 无标签 / 新标签 / 最后一个标签关闭 | 搜索框 + 最近访问宫格 + 书签/历史入口 |
| **网页态** | 有 URL 且加载成功 | InAppWebView |
| **错误态** | 主文档网络错误或 HTTP ≥400 | 错误说明 + 重试 + 编辑地址 |

覆盖层（不是新页面，全部覆盖在内容区上）：标签面板、主菜单、书签页、历史页、页内查找条、长按链接菜单。

## 四、地址栏

### 4.1 三态

```
idle      [ 🔒 example.com/article/123            ]   ← host 实色，路径 60% 透明
editing   [ https://example.com/article/123    ✕ ]   ← 全选，键盘弹起
loading   [ 🔒 example.com/article/123  ▁▁▁▁▁    ]   ← 底部 2px 进度
```

| 状态 | 交互 |
|---|---|
| idle | 单击 → editing（全选）；**长按 → 直接复制完整 URL**（toast 确认） |
| editing | 回车 = 前往；点 ✕ = 清空；失焦且输入为空 = 回 idle |
| loading | 右侧按钮由 ⟳ 变 ✕（停止）；地址可点，点了照常进入编辑 |

安全标识：`https` → 🔒（`Icons.lock_outline`）；`http` → ⚠（`Icons.warning_amber_rounded`，警示色）；`file://` / 本地 → 档案图标。

> ⚠️ 明确**不做「显示完整路径」的省略策略分歧**：idle 态只显示 host（宽屏显示 host + 首段路径）；editing 才展示完整 URL。这是 Via/Chrome 的共识，也避免长 URL 把工具栏挤爆。

### 4.2 输入判定（URL or 搜索）

```
输入 → 去首尾空白
  ├─ 空 → 忽略
  ├─ 以 http:// https:// file:// about: 开头 → 直接当 URL
  ├─ 含 "://" → 当 URL（交给 WebView，非法则错误页）
  ├─ 含 "." 且不含空格 → 补 https:// 当 URL
  └─ 其它 → 拼搜索引掣模板
```

搜索引掣可配（`browserSearchEngine`）：

| key | 名称 | 模板 |
|---|---|---|
| `baidu`（默认） | 百度 | `https://www.baidu.com/s?wd={q}` |
| `bing` | 必应 | `https://cn.bing.com/search?q={q}` |
| `google` | Google | `https://www.google.com/search?q={q}` |
| `custom` | 自定义 | 用户填 `{q}` 模板 |

关键词需 `Uri.encodeComponent`；自定义模板缺 `{q}` 时保存即报错。

### 4.3 错误态

主文档错误（`req.isForMainFrame == true`）或 HTTP ≥ 400 → 整页错误态。子资源失败**不**整页报错（现状已如此，保留）。

错误页构成：图标 + 标题（网络错误 / 服务器错误）+ 一行原因（`err.description` 或状态码）+ 两个按钮「重试」「编辑地址」。

> 🔴 仓库已知坑：错误态下 `InAppWebView` 已从树上移除，controller 打 `canGoBack`/`goBack` 无反应（`webview_page.dart` 2026-09-20 实锤注释）。因此错误态**不得依赖控制器历史**，只能「重载该 URL」或「编辑地址」。

## 五、工具栏布局

单行 52dp，固定常驻（不做滚动隐藏，P2 再议——需要注入 JS 监听滚动，收益不抵复杂度）。

| 位置 | 元素 | 尺寸 | 说明 |
|---|---|---|---|
| 左 | ◀ 后退 | 36×36 | 不可用 40% 透明禁用 |
| 左 | ▶ 前进 | 36×36 | 同上 |
| 中 | 地址胶囊 | flex（min 120） | 见 §四 |
| 右 | ⟳ / ✕ | 36×36 | 加载中切停止 |
| 右 | ▣ 标签 | 36×36 | 带数量角标（>1 时显示） |
| 右 | ⋮ 菜单 | 36×36 | 见 §七 |

宽度预算（390dp）：固定 5×36 = 180 + 左右 padding 16 = 196，地址栏剩约 194dp —— 足够放 `🔒 example.com`。

360dp 极窄屏：前进键内收为「长按后退 = 前进」（保留语义，节省 36dp）；由 `Breakpoints` 判定。

## 六、标签页（新开窗口）

### 6.1 数据模型

```dart
class BrowserTab {
  final int id;              // 自增，会话内唯一
  String url;                // 当前地址（onUpdateVisitedHistory 更新）
  String title;              // <title>，空则回落 host
  String? faviconUrl;        // 页面图标（无则用字母块）
  DateTime createdAt;
  int? windowId;             // window.open 派生窗口的 windowId（onCreateWindow 透传）
  final InAppWebViewController? controller;  // 首次激活后才有
}
```

### 6.2 上限与内存策略

| 场景 | 上限 | 策略 |
|---|---|---|
| 手机竖屏 | 5 | 达到上限时「新建」→ toast「最多 5 个标签，请先关闭」 |
| 宽屏 / 平板 / TV 横屏 | 8 | 同上 |

- v1：**全部标签保活**（`IndexedStack`），切换零重载——浏览器直觉优先。
- 真机实测基线（每标签常驻内存）写进验收清单；若单标签 > 120MB 或总数 > 600MB，B1 追加「后台标签丢弃」：保留 url/title，切回时重载（Chrome 同款）。
- 🔴 **后台标签媒体必须暂停**：切走标签时对旧标签执行
  `document.querySelectorAll('video,audio').forEach(m=>m.pause())`，否则后台标签继续出声（WebView 默认不随 Offstage 暂停）。

### 6.3 标签面板

从底部升起的全屏 sheet（`showAppSheetBox`，高度 85%），2 列卡片：

```
┌ 标签页 (3)                    ＋ 新建 ┐
├────────────────┬───────────────────────┤
│ [favicon] 标题  │ [favicon] 标题        │
│ host           │ host                  │
│              ✕ │                      ✕ │
├────────────────┴───────────────────────┤
│ [＋ 新建标签页]                          │
└────────────────────────────────────────┘
```

- 当前标签卡片：主色 2px 描边 + 左上「当前」小徽标
- 卡片点击 = 切换并关面板；✕ = 关闭该标签（关到 0 个时保留一个空白起始页）
- 长按卡片 = 底部小菜单：关闭 / 关闭其他 / 复制链接
- 新建卡片固定在网格末位

### 6.4 新建标签的五个入口

1. 标签面板「＋」
2. 工具栏标签按钮长按（快捷新建）
3. 主菜单「新建标签页」
4. 长按页面链接 →「在新标签页打开 / 后台打开」
5. `window.open` / `target=_blank` → `onCreateWindow` 回调

### 6.5 `window.open` 接入（新开窗口的关键）

`InAppWebViewSettings(supportMultipleWindows: true)` + 回调：

```dart
onCreateWindow: (controller, action) async {
  final url = action.request.url?.toString();
  // action.windowId 必须透传给新建的 InAppWebView，否则新窗口白屏
  _tabCtl.openInNewTab(url, windowId: action.windowId);
  return true;
}
```

新建的 `InAppWebView` 构造必须带 `windowId: tab.windowId`（fork 已支持，平台层 `PlatformWebViewCreationParams.windowId` 实锤）。未带 URL 的 `window.open('')`（先 open 再 `location=`）也允许：建空白标签，由页面自己导航。

### 6.6 会话恢复

`browserTabs` 存 `[{url,title}]` + `browserActiveTab`（索引）。冷启动时重建（**只恢复 URL，不恢复前进/后退栈与滚动位置**——WebView 状态跨进程恢复不可靠，不做虚假承诺）。最多恢复 5 个；超过截断。首页无标签时直接呈现起始页，不产生空 WebView。

## 七、主菜单（⋮）

底部 sheet，分组行（复用 `showAppSheetBox` + `sheetScrollBody` 防横屏溢出）：

```
┌──────────────────────────────┐
│ 新标签页                    ＋ │
│ 刷新                      ⟳  │
│ ──────────────────────────── │
│ 书签                    ★ 12 │
│ 历史                    🕘 86 │
│ 下载                    ⬇ 3  │
│ ──────────────────────────── │
│ 页内查找                  🔍 │
│ 分享本页                  ↗  │
│ 复制链接                  🔗 │
│ ──────────────────────────── │
│ 电脑版网站              [开关]│
│ 全屏                      ⛶  │
│ ──────────────────────────── │
│ 清除浏览数据              ⌫  │
│ 浏览器设置                ⚙  │
└──────────────────────────────┘
```

- 行项右侧显示计数（书签/历史/下载条目数）或当前态
- 「电脑版网站」为开关：当前站点已是桌面 UA 时显示为开；切换即改 UA + reload
- 「清除浏览数据」弹勾选对话框：浏览记录 / Cookie 与网站数据 / 缓存（默认三项全选）→ 二次确认 → 执行 + toast
- 「浏览器设置」= 设置页新增「浏览器」分组（搜索引掣 / 桌面版默认 / 起点页 / 下载前询问）

## 八、书签 / 历史 / 下载

### 8.1 书签

- 字段：`{url, title, createdAt}`，按 url 去重（重复添加 = 更新标题）
- 上限 200，超出淘汰最旧
- 列表页：顶部分段（书签 / 历史）+ 搜索框 + 列表；长按 → 编辑标题 / 删除；右滑删除（P1）
- 添加入口：主菜单「书签」（未收藏 → 添加；已收藏 → 进书签页并定位）
- 起始页显示前 8 个书签宫格

### 8.2 历史

- 字段：`{url, title, visitedAt}`；同一 URL 在 24h 内重复访问合并为一条（更新 visitedAt）
- 上限 1000，超出淘汰最旧
- 按「今天 / 昨天 / 更早」分组，组内按时间倒序
- 支持：搜索（URL + 标题）、单条删除、清空全部
- 写入时机：`onLoadStop` 且主文档成功（错误页不记）

### 8.3 下载

`onDownloadStartRequest(controller, request)` 拿到 `url / userAgent / mimeType / contentLength / suggestedFilename / contentDisposition`。

流程：

```
下载请求 → 弹确认框（文件名 · 大小 · 类型）
        → 确认 → Android DownloadManager 入队（通知栏进度）
        → 完成 → 系统通知点按打开
```

- 默认勾选「以后不再询问」（`browserDownloadAsk`）
- `blob:` / `data:` scheme 无法交给 DownloadManager → 提示「长按链接复制地址」
- 需要 `WRITE_EXTERNAL_STORAGE` 时按现有存储权限体系走（下载到公共 Downloads 目录用 DownloadManager 时 targetSdk 28 可直写）
- v1 不做应用内下载管理页（系统通知已够用）；P1 接 DownloadManager 查询补列表

## 九、页内查找

- 触发：主菜单「页内查找」或自动化 `homeweb.find`
- 形态：内容区顶部**浮条**（覆盖 WebView，不挤压布局），高 48dp：
  `[🔍 输入关键词____] 3/17  [∧] [∨]  [✕]`
- 输入 → `findAllAsync`；计数与结果由 `FindInteractionController.onFindResultReceived` 回填
- ∧/∨ → `findNext(forward:)`；关闭 → `clearAllFindHighlights()`
- 空输入不查找；面板随键盘上移（`viewInsets`）

## 十、长按链接菜单

`onLongPressHitTestResult` + `hitTestResult.type == HitTestResultType.SRC_ANCHOR_TYPE`：

| 项 | 行为 |
|---|---|
| 在新标签页打开 | 新建标签并激活 |
| 在后台打开 | 新建标签不激活，toast「已在后台打开」 |
| 复制链接 | 复制到剪贴板 |
| 分享 | `SharePlus.instance.share(ShareParams(text: url))`（既有依赖，见 detail_controller 同款） |

图片（`IMAGE_TYPE`）：复制图片地址 / 下载图片（P1：经网关代理下载，规避防盗链）。
纯文本：交给 WebView 自带选区（不接管）。

## 十一、电脑版网站（UA）

- 全局默认：`browserDesktopMode`（bool）
- 站点级覆盖：`browserSiteUa` = `{host: 'desktop'|'mobile'}`
- 生效 UA = 站点级 > 全局 > 平台默认（`BrowserUa.platform`）
- 切换 = `controller.setSettings` 改 UA + `reload`；桌面模式用 `BrowserUa.winChrome`
- 菜单项显示当前站点实际模式（避免「全局开了但站点覆盖成手机版」的困惑）

## 十二、生命周期与返回键

首页是常驻 tab，**不能吞掉系统返回**。分层处理（`PopScope(canPop: false)` + `onPopInvokedWithResult`，仓库既有范式）：

```
系统返回
 ├─ 有覆盖层（标签面板/菜单/书签/历史/查找条/长按菜单）→ 关层
 ├─ WebView 可后退 → goBack
 ├─ 多标签 → 关当前标签（回到上一个）
 └─ 都不满足 → 交回壳（壳的双击退出逻辑）
```

- 前后台：`AppLifecycleState.paused` → 暂停当前标签媒体；resume 不动（由页面自身恢复）
- 首页离开（切到 AI/实验室/我的）：标签**保活**，不销毁（复用 `LazyIndexedStack` 语义）
- 进程被杀：靠 §6.6 会话恢复

## 十三、与既有模块的边界（红线）

| 约束 | 原因 |
|---|---|
| **不注入 ds 桥 / booster** | 首页浏览器是纯网页浏览；ds 桥属于 Web 源运行时（`web/` 子系统），注入会与源页面全局名冲突 |
| **不复用 `WebWindowBridge` 的原生 Activity** | 它绑定 `T4Site` + ds 信封协议；浏览器标签是 Dart 侧 `IndexedStack`，两者语义不同 |
| **不依赖 SiteController / T4 客户端** | 独立浏览器，任何影视侧依赖都不该存在，保证首页始终可用 |
| **不挂授权门** | 标签/书签/历史/下载全部开放（产品定位：浏览器是中立门面） |
| **起始页零网络** | 除用户主动输入，起始页不发起任何请求（不给「偷偷联网」留口实） |
| **不复用 `AppWebviewPage`** | 它是路由型查看器（AppBar/返回键/白名单）；首页是常驻 tab 页，返回语义完全不同 |

## 十四、数据键（Hive `setting` box）

| 键 | 类型 | 默认 | 说明 |
|---|---|---|---|
| `homeBrowserUrl` | String | `''` | **复用**：起始页地址（现有键，出厂重置保留） |
| `browserTabs` | List\<Map\> | `[]` | 会话恢复：`{url,title}` |
| `browserActiveTab` | int | `0` | 上次激活标签下标 |
| `browserBookmarks` | List\<Map\> | `[]` | `{url,title,createdAt}` |
| `browserHistory` | List\<Map\> | `[]` | `{url,title,visitedAt}` |
| `browserSearchEngine` | String | `baidu` | 搜索引掣 key |
| `browserSearchTemplate` | String | `''` | 自定义模板（含 `{q}`） |
| `browserDesktopMode` | bool | `false` | 全局桌面版 |
| `browserSiteUa` | Map | `{}` | 站点级 UA 覆盖 |
| `browserDownloadAsk` | bool | `true` | 下载前询问 |

**出厂重置口径**：`homeBrowserUrl` / `browserBookmarks` / `browserHistory` / `browserSearchEngine` 属用户数据 → **保留**；`browserTabs` / `browserActiveTab` / `browserSiteUa` / `browserDesktopMode` 属 UI 状态 → **清空/回默认**（同步补进 `Pref._factoryKeepKeys` 与 `resetToFactory` 的清理段）。

## 十五、自动化通道（adb + MCP 双通道，仓库铁律）

**UiActions**（scope `homeweb`，全部走 id 点击，禁坐标）：

| id | 行为 |
|---|---|
| `homeweb.go` / `homeweb.back` / `homeweb.forward` / `homeweb.reload` / `homeweb.stop` / `homeweb.home` | 地址栏与导航 |
| `homeweb.tab.new` / `homeweb.tab.panel` / `homeweb.tab.close` / `homeweb.tab.<n>` | 标签 |
| `homeweb.menu` / `homeweb.find` / `homeweb.bookmark` / `homeweb.desktop` | 菜单与功能 |

**adb action**（新增 `browser`，同时登记 `actionCatalog`）：

```
browser open <url>        直接打开（新建/复用当前标签）
browser new [url]         新建标签
browser tabs              列出标签（lastData 结构化 + logcat）
browser tab <n>           切到第 n 个
browser close [n]         关闭当前/第 n 个
browser bookmark [url]    添加书签（无参=当前页）
browser history [n]       列出最近 n 条历史
browser find <关键词>     页内查找
browser clear [history|cookies|cache|all]
browser ua desktop|mobile 电脑版切换
```

**MCP 侧**：`app_action` 自动获得同名动作（与 adb 同链路）；`ui_tap` 可用上表 id；`settings_get` 暴露 `browserSearchEngine` 等键；`settings_set` 可改（走既有白名单，需扩展）。**MCP 不得弱于 adb**。

## 十六、实施批次

| 批次 | 内容 | 验收 |
|---|---|---|
| **B0 基座** | 工具栏重排（前进/停止/进度）、地址栏三态 + URL/搜索判定、错误态、起始页 | 单标签日常浏览可用 |
| **B1 标签** | TabController + IndexedStack + 标签面板 + `window.open` + 会话恢复 + 后台媒体暂停 | `window.open` 网站（如新闻站/论坛）能正常开新标签 |
| **B2 数据** | 书签 / 历史 / 下载 / 分享 / 复制链接 | 书签历史重启不丢；下载落系统通知栏 |
| **B3 增强** | 页内查找 / 长按链接菜单 / 电脑版 / 清除数据 / 全屏 / 浏览器设置分组 | 逐项真机过 |
| **B4 打磨** | 动效、空态、TV 焦点、横屏多列、自动化双通道、内存实测 | 全量门禁 + 小米/盒子双机验收 |

## 十七、验收清单

1. 输入 `example.com` → 补 https 且正常加载；输入「天气」→ 走百度搜索
2. `◀ ▶` 可用态正确；加载中点 ⟳ 变 ✕ 能停止；进度条随加载推进
3. `window.open` 页面（如带 `target=_blank` 的新闻列表）→ 新标签打开且**不白屏**（windowId 透传）
4. 标签上限 5：第 6 个提示；关闭到 0 个自动留一个起始页
5. 切标签：旧标签媒体停止出声；切回状态保持（不重载）
6. 杀进程重启 → 标签列表恢复（URL 级）
7. 长按链接 → 四个菜单项行为正确
8. 页内查找：计数正确，∧/∨ 定位，关闭后高亮清除
9. 计算机版：切换后 UA 生效（用 `whatismybrowser` 类页面核对），站点级覆盖优先于全局
10. 书签/历史：增删、去重、上限裁切、重启保留
11. 下载：确认框 → 系统通知栏进度 → 完成可打开
12. 清除数据：勾选项各自生效（清 Cookie 后需重新登录）
13. 系统返回分层：关层 → 后退 → 关标签 → 交壳
14. 未授权设备（无任何 license）上，上述 1–13 全部可用
15. 横屏/平板：工具栏不溢出；标签面板多列
16. TV：遥控可遍历工具栏与标签卡片，地址输入走 TV 键盘

## 十八、风险与已知坑

| 风险 | 说明与对策 |
|---|---|
| **多 WebView 内存** | 每标签一个原生 WebView。先测基线；超阈值启用「后台丢弃」（§6.2） |
| **后台标签出声** | `IndexedStack` 不会自动暂停媒体 → 切标签时显式注入 pause（§6.2） |
| **`window.open` 白屏** | 新建 WebView 必须带 `windowId`（源自 `CreateWindowAction.windowId`） |
| **SPA 地址不同步** | 必须同时订阅 `onUpdateVisitedHistory`（hash 路由不触发 `onLoadStop`） |
| **错误态控制器失效** | 错误态已移出 WebView，不可依赖 `canGoBack`（仓库实锤） |
| **非 http scheme** | `tel:` / `mailto:` / `intent://` 交系统打开（既有依赖 `url_launcher`），不得在 WebView 内加载 |
| **Cookie 与登录共享** | 所有标签共享同一 WebView 数据目录（符合浏览器直觉）；清除数据需同时 `clearAllCookies` + `clearLocalStorage` + `clearCache` |
| **横屏弹层溢出** | 标签/菜单/清除数据弹层一律 `sheetScrollBody()` 限高滚动（仓库铁律） |
| **常驻 tab 的返回键** | 必须 `PopScope` 分层，禁止在首页吞掉返回导致退不出 app |
| **下载 scheme 限制** | `blob:`/`data:` 交不了 DownloadManager，明确提示而非静默失败 |

## 十九、非目标与后续

**非目标**：脚本注入、广告拦截、扩展、无痕、账号同步、书签 HTML 导入导出。

**后续可选（不在本期）**：阅读模式、网页翻译、下载管理页、标签组、滚动隐藏工具栏、PWA 添加到桌面。

## 二十、与原型对应关系

`prototype/28-home-browser.html` 八屏，逐屏对应本文：

| 屏 | 内容 | 对应章节 |
|---|---|---|
| 1 | 起始页（搜索 + 最近访问 + 书签宫格） | §三、§八 |
| 2 | 浏览中（idle 地址栏） | §四、§五 |
| 3 | 加载中（进度 + 停止） | §四、§五 |
| 4 | 标签面板（3 标签 + 新建） | §六 |
| 5 | 主菜单 | §七 |
| 6 | 书签 / 历史 | §八 |
| 7 | 页内查找 | §九 |
| 8 | 长按链接菜单 | §十 |
