# docs/reader/READER-UPGRADE-DESIGN.md — 小说阅读器专业级升级（对照竞品拆解）

> 状态：部分实施（P1a/P1b/P2 代码全量落地+全量测试绿+手机验收全过含 §8.2 DPAD 因果链铁证；TV 形态焦点视觉与字号长按连发待 TV 盒子） ｜ 最后更新：2026-10-02 ｜ 关联版本：未发版 ｜ 关联代码：`lib/pages/reader/` `lib/utils/reader_theme.dart`
> 基线文档：[READER-DESIGN.md](READER-DESIGN.md)（阶段 D 已实施定稿）。本文档是小说阅读器的**第二轮升级设计**，
> 与基线冲突处以本文档为准；漫画阅读器不在本轮范围。
> 竞品参照：用户提供的 7 张竞品截图（2026-10-02，Android 阅读器，设置面板四 tab 形态），拆解见 §一。

---

## 一、竞品拆解（7 图逐项）

竞品设置面板为**半屏底部抽屉 + 拖动条 + 四 tab（字体/排版/主题/其他）**，面板占据下半屏、
正文上半部保持可见（改设置即时看到排版效果，无预览窗）；顶栏为 返回 / 书名+章名副标 / 书签 / 三点菜单。

| # | 竞品功能 | 竞品形态细节 |
|---|---|---|
| 1 | 字号步进器 | `− 18 +` 步进行（非滑条） |
| 2 | 加粗开关 | 独立 Switch 行 |
| 3 | 阅读字体 | 卡片列表：系统默认（✓选中态）/ 霞鹜文档 8MB（描述"适合长时间阅读的楷体"+ 下载钮）；每项带样张「永远相信美好的事情即将发生」 |
| 4 | 行距滑条 | 默认 1.8 |
| 5 | 字间距滑条 | 默认 0.5 |
| 6 | 段间距滑条 | 默认 1.0 |
| 7 | 左右边距滑条 | 默认 20 |
| 8 | 上/下边距滑条 | 默认各 16 |
| 9 | 深色模式三态 | 跟随系统 / 始终浅色 / 始终深色 |
| 10 | 预设主题浅色 8 | 羊皮纸(✓)/纯白/护眼绿/淡粉/淡蓝/米黄/薄荷/夜间，色卡 Aa+名称，2 行 4 列 |
| 11 | 预设主题深色 4 | 墨绿/深蓝/深紫/纯黑 |
| 12 | 自定义背景色 | Switch + 背景纹理选择（无/牛皮纸/羊皮纸/宣纸/木纹/布纹） |
| 13 | 屏幕亮度 | 阅读器内独立亮度滑条（齿轮两端图标） |
| 14 | 翻页模式四选 | 滚动 / 左右滑动(✓) / 覆盖 / 仿真（带图标段选） |
| 15 | 屏幕常亮 | Switch，默认开 |
| 16 | 显示电量/时间/进度 | 三个独立 Switch，均默认开（正文页脚常驻信息） |
| 17 | 自动滚动速度 | 滑条 0–100（默认 50） |
| 18 | 本次阅读时长 | 只读信息行「0 分钟」（会话级统计） |

## 二、设计决策速览（做 / 不做 / 理由）

> 定位锚点：DsPlayer 是影视聚合壳子，阅读器是内容形态之一而非独立阅读 App。
> 取舍总原则——**排版自由度全量对齐竞品**（这是阅读器的立身之本），
> **装饰性/独立 App 化功能克制**（纹理、自定义背景色、仿真翻页），**差异化保留 adaptive 壳子联动**。

| # | 功能 | 决策 | 批次 | 理由 |
|---|---|---|---|---|
| 1 | 设置面板四 tab 重构（字体/排版/主题/其他） | **做** | P1a | 竞品验证过的成熟 IA；现有单列面板已到信息密度上限 |
| 2 | 字号 `−/+` 步进（14–32，默认 18） | **做** | P1a | 步进比滑条精确，TV 焦点天然适配（OK 步进）；范围扩到 32 适配平板/TV 三米视距 |
| 3 | 加粗开关 | **做** | P1a | 一行开关，`FontWeight` 直通 |
| 4 | 字间距（0–2.0 步进 0.1，默认 0） | **做** | P1a | `TextStyle.letterSpacing` 直通 |
| 5 | 段间距可调（0–3.0 步进 0.1，默认 0.6） | **做** | P1a | 现状固定 `fontSize*0.6` 转为可调，默认值不变 |
| 6 | 上/下边距独立（左右沿用现有 pageMargin） | **做** | P1a | 现有单一边距拆三向，默认 24/16/16 |
| 7 | 主题 5 → 13（adaptive + 浅 8 + 深 4） | **做** | P1a | 见 §五；存量落盘 index 兼容见 §四.3 |
| 8 | 阅读亮度（遮罩法 0–50%） | **做** | P1a | 零权限零冲突；播放器亮度手势走 `screen_brightness` 系统通道，阅读器**不得**碰它（双通道打架），用 Overlay 黑遮罩解耦 |
| 9 | 屏幕常亮 | **做** | P1a | `wakelock_plus` **已是现有依赖**（播放器在用），零新增 |
| 10 | 页脚信息行（时间/进度 + 电量） | **做**（电量 P2） | P1a/P2 | 常驻页脚随排版占位（版心扣高），时间/进度零依赖；电量需 `battery_plus` 新依赖，降级 P2 单独引入 |
| 11 | 自动滚动（滚动模式专属） | **做** | P1a | Timer 驱动 + 触摸即停，简单可控 |
| 12 | 本次阅读时长（会话级只读） | **做** | P1a | 前台累计秒表，几行代码 |
| 13 | 翻页模式：滚动 / 左右滑动 / 覆盖 | **做** | P1b | 核心工程 = 分页排版器（§六）；「覆盖」用水平 PageView + 出页钉住补偿实现（手势与左右滑动一致，§6.1），零依赖；**仅全屏沉浸生效，内嵌恒滚动（§6.1.1）** |
| 14 | 仿真翻页 | **不做** | — | 贝塞尔弯曲自绘成本 2-3 天起；低帧率盒子/TV 遥控场景是负资产；DsPlayer 主战场在 TV |
| 15 | 深色模式三态（跟随系统/始终浅色/始终深色） | **不做** | — | 与壳子外观页「亮色/系统/深色」语义完全重复；adaptive 主题已实现「跟随」，用户要固定深色直接选深色主题卡 |
| 16 | 自定义背景色 + 背景纹理 | **不做** | — | adaptive（壳子主题色/背景图联动）已覆盖个性化诉求；6 种纹理是纯装饰且与 APK 体积纪律冲突 |
| 17 | 可下载字体（霞鹜文楷） | **做** | P2 | 基线文档预留的 fontFamily 接口兑现；运行时下载 + `FontLoader` 动态注册，不进 APK（体积纪律）；走 GitHub 代理链路（市场同款） |
| 18 | 书签 / 划线笔记 | **不做**（维持基线不做清单） | — | 竞品仅顶栏图标入口、无详情页佐证；与阅读器核心排版体验正交，远期再说 |

**竞品顶栏对照**：竞品顶栏 = 书名大字 + 章名副标 + 书签 + 三点；我方维持现状
（返回 / 章节名 / 章节列表 / 设置 / 下载 / 全屏切换）——信息密度等效，不动。

---

## 三、设置面板信息架构（四 tab）

### 3.0 面板形态

- 宿主：`showAppSheetBox`（现有底部抽屉基座，`isScrollControlled` + 拖条已内置），**面板总高上限 = 视口 62%**；
- **面板结构（勿直接套 `sheetScrollBody`——它是「内容自适应、上限 80%」语义且 0.8 硬编码，承载不了固定 tab 行）**：

  ```dart
  showAppSheetBox(context, backgroundColor: AppColors.bgSurface, builder: (_) =>
    ConstrainedBox(maxHeight: MediaQuery.sizeOf(context).height * 0.62,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        _PanelTabBar(),                              // 固定不被滚走
        Flexible(child: SingleChildScrollView(...)),  // tab 内容，超高内部滚
      ])));
  ```

  （备选：给 `sheetScrollBody` 加可选 `heightFactor` 参数改共享层一行，调用方默认不变——实施时二选一，倾向后者，符合「修复找共享层根因」。）
- 面板底色走 chrome 色系（`AppColors.bgSurface`，跟随日夜场），**不用阅读主题色**（竞品用主题色系面板，我方 chrome 与内容分色的既有纪律不变）。
- 即时预览：面板只占下半屏，正文上半部原样可见——拖动滑条/切主题立即生效（现有 `Obx` 直连已支持），无需预览窗。
- tab 行：`字体 ｜ 排版 ｜ 主题 ｜ 其他`，下划线式选中态（对齐竞品）；TV 上 tab 行可聚焦，左右键切 tab（`DsFocusScope` 焦点陷阱是基座 `showAppSheet` 的能力，`showAppSheetBox` 路径需自行包一层——实施时对照 `tv_menu_anchor` 先例）。

### 3.1 字体 tab

| 控件 | 形态 | 范围/默认 | 落点 |
|---|---|---|---|
| 字号 | `− 18 +` 步进行（长按连发） | 14–32 步进 1，默认 18 | `fontSize` |
| 加粗 | Switch 行 | 默认关 | `bold` |
| 阅读字体 | 卡片列表（P1a 仅「系统默认」一行 + P2 追加可下载字体卡） | 默认系统 | `fontFamily`（P1a 恒 `''`） |

- 字体卡片：标题行（名称 + 选中✓ / 大小徽标 + 下载钮）+ 样张一行「永远相信美好的事情即将发生」（用目标字体渲染——已下载生效，未下载用系统字体灰显）。
- P2 可下载字体清单（首批 1 个即可，后续可扩）：
  - **霞鹜文楷 LXGW WenKai**（SIL OFL 开源，~9MB TTF）：楷体、长时间阅读舒适，与竞品「霞鹜文档」同源；
  - 下载落位：`<应用支持目录>/fonts/lxgw-wenkai.ttf`；加载：`FontLoader('LXGW WenKai').addFont(ByteData)..load()` 后 `fontFamily: 'LXGW WenKai'` 全局生效（免重启）；
  - 下载源：GitHub Release 资产，走 `applyGithubProxy` 现有代理链路；失败重试 + md5 校验（市场同款纪律）。

### 3.2 排版 tab

六个滑条统一形态 = 现有 `_slider`（TvSlider 已适配 TV 焦点）：

| 滑条 | 范围/步进 | 默认 | 说明 |
|---|---|---|---|
| 行距 | 1.4–2.4 / 0.1 | 1.8 | `TextStyle.height` |
| 字间距 | 0–2.0 / 0.1 | 0 | 逻辑像素 |
| 段间距 | 0–3.0 / 0.1 | 0.6 | 段间附加高 = `fontSize × 值`（现状固定 0.6 的推广） |
| 左右边距 | 8–48 / 1 | 24 | 现有 `pageMargin` 沿用 |
| 上边距 | 8–48 / 1 | 16 | 新增 |
| 下边距 | 8–48 / 1 | 16 | 新增 |

### 3.3 主题 tab

- **首卡「跟随壳子」**（adaptive，DsPlayer 差异化保留）：底/字色随壳子日夜场、强调色随壳子主题色、启用背景图时透出壳子背景层——排在最前，默认选中。
- **浅色组 8 色卡**（2 行 4 列，色卡 = 底色填充 + `Aa` 样字 + 名称，选中态主色描边加粗）：
  纸白 / 纯白 / 护眼绿 / 羊皮纸 / 淡粉 / 淡蓝 / 米黄 / 薄荷；
- **深色组 4 色卡**：夜间 / 墨绿 / 深蓝 / 纯黑（AMOLED）。
- **阅读亮度**滑条：0%（跟随系统）–50%，步进 5%；0 = 无遮罩。遮罩层堆叠序：正文 < **遮罩** < 顶/底栏 < 面板（chrome 不受压暗，正文与页脚一起压暗）。

### 3.4 其他 tab

| 控件 | 形态 | 默认 | 说明 |
|---|---|---|---|
| 翻页模式 | 四段带图标段选：滚动 / 左右滑动 / 覆盖 / 仿真(置灰+「暂不支持」角标) | 滚动 | 仿真置灰展示是**知情性灰显**（告知形态存在），点击 toast「仿真翻页规划中」；见 §二#14 |
| 屏幕常亮 | Switch | 关 | `WakelockPlus.enable()/disable()`；仅阅读路由内生效，dispose 恢复 |
| 显示时间 | Switch | 开 | 页脚左侧 `HH:MM`（每分钟刷） |
| 显示进度 | Switch | 开 | 页脚右侧章内进度（滚动=百分比 / 翻页=`页/总页`） |
| 显示电量 | Switch（P1a 隐藏，P2 随 battery_plus 上） | 开 | 页脚中部 |
| 自动滚动 | Switch + 速度滑条 1–100（默认 50） | 关 | 仅滚动模式生效；翻页模式下开关置灰；见 §七.4 |
| 本次阅读时长 | 只读行 | — | 「N 分钟」，挂 ReaderController 会话累计（§7.5） |
| 恢复默认 | 文字按钮（尾行） | — | **保留现有面板能力勿丢**（reader_settings_sheet 现有「恢复默认」在四 tab 重构中的归宿）：重置全部排版参数为默认值（theme/开关类不动，竞品无此键、我方历史功能回退保护） |

---

## 四、设置模型升级与迁移

### 4.1 模型扩展（`NovelReaderSettings`）

```dart
class NovelReaderSettings {
  final ReaderThemeMode theme;    // 存量
  final double fontSize;          // 14–32（原 14–24），默认 18
  final bool bold;                // 新，默认 false
  final String fontFamily;        // 新，'' = 系统默认（P2 接入下载字体）
  final double lineHeight;        // 1.4–2.4，默认 1.8
  final double letterSpacing;     // 新 0–2.0，默认 0
  final double paraSpacing;       // 新 0–3.0，默认 0.6
  final double pageMargin;        // 存量字段语义收窄为「左右边距」，默认 24
  final double vMarginTop;        // 新 8–48，默认 16
  final double vMarginBottom;     // 新 8–48，默认 16
  final ReaderPageMode pageMode;  // 新 scroll / horizontal / cover，默认 scroll
  final bool keepAwake;           // 新，默认 false
  final bool showClock;           // 新，默认 true
  final bool showProgress;        // 新，默认 true
  final bool showBattery;         // 新（P2），默认 true
  final bool autoScroll;          // 新，默认 false（触摸即停，见 §七.4）
  final double autoScrollSpeed;   // 新 1–100，默认 50
  final double dimLevel;          // 新 0–0.5，默认 0
}
```

全部新字段 `fromJson` 缺失回退默认值（现有模式照抄）；数值字段 clamp 到新范围。

### 4.2 枚举追加铁律

```dart
enum ReaderPageMode { scroll, horizontal, cover }   // 新增，顺序即落盘 index

enum ReaderThemeMode {
  // 存量 0–4 顺序【不可动】——历史落盘是 theme.index
  paper, parchment, green, night, adaptive,
  // 追加 5–12（UI 展示按浅/深分组重排，与枚举序解耦）
  pureWhite, lightPink, lightBlue, cream, mint, inkGreen, deepBlue, pureBlack,
}
```

### 4.3 落盘迁移

`readerNovelSettings` key 不变，JSON 增量字段自然兼容。唯二风险点：

1. **theme 溢出**：旧版本读到新 JSON（index 5–12）时 `clamp(0, 4)` 会错映射到 night/adaptive——
   单向升级（同包降级场景少）可接受，但 `fromJson` 的 clamp 上界改为 `values.length - 1`（现有写法已是动态上界，天然安全）。
2. **pageMargin 语义**：旧值 16–48 原样作为左右边距，上/下边距取默认 16——无需迁移代码。

---

## 五、主题系扩展（5 → 13）

`kReaderPalettes` 常量表扩充（色板结构不变：background/text/subText/accent）。
新色板取色对照竞品色卡截图 + 现有四主题的对比度基线（正文/背景对比度 ≥ 7:1）：

| 组 | 主题 | background | text | accent | 备注 |
|---|---|---|---|---|---|
| 浅 | 纸白（存量） | `#F7F2E9` | `#2B2620` | `#C0392B` | |
| 浅 | 纯白 | `#FFFFFF` | `#1A1A1A` | `#C0392B` | |
| 浅 | 护眼绿（存量） | `#CBE6D0` | `#24382B` | `#3D7A52` | |
| 浅 | 羊皮纸（存量） | `#EFE3C8` | `#4A3B26` | `#B4552D` | |
| 浅 | 淡粉 | `#F7E8EA` | `#3D2A2E` | `#B4552D` | |
| 浅 | 淡蓝 | `#E3EEF9` | `#243242` | `#2C6E9E` | |
| 浅 | 米黄 | `#F5EFDF` | `#3C3629` | `#B4552D` | |
| 浅 | 薄荷 | `#E0F0EA` | `#233830` | `#3D7A52` | |
| 深 | 夜间（存量） | `#141414` | `#B8B2A6` | `#E06550` | |
| 深 | 墨绿 | `#1A2620` | `#A8C0B2` | `#E06550` | |
| 深 | 深蓝 | `#10192B` | `#A8B8D0` | `#E06550` | |
| 深 | 纯黑 | `#000000` | `#9E9E9E` | `#E06550` | AMOLED |

- UI 分组展示：主题 tab 按 跟随壳子 → 浅色组 → 深色组 三段排布，与枚举序解耦（§4.2）。
- 深浅判定辅助 `ReaderPalette.isDark`（按 background 亮度）供页脚/状态栏图标明暗推导（替代现有 `theme == night` 散判断，`novel_reader_page._overlayStyle` 顺手收敛）。
  **边界**：adaptive 主题启用背景图时 background 是全透明，亮度判定失效——isDark 判定链必须是
  `theme == adaptive ? 壳子 isDark（AppColors.isDark，与 _overlayStyle 现判断同源） : 按 palette.background 亮度`，透明色勿进亮度公式。

---

## 六、翻页模式与分页排版器（核心工程）

### 6.1 三模式矩阵

| 模式 | 手势（触摸） | 手势（TV 遥控） | 进度语义 | 实现 |
|---|---|---|---|---|
| 滚动（默认） | 上下滚动；底部续滑 72px 翻章（现状）；单击任意处 = chrome | ↑↓ 滚动 / ←→ 翻章 / OK chrome（现状） | 滚动比例 0–1 | 现有 `CustomScrollView + SliverList` 原样保留 |
| 左右滑动 | 左右翻页；首/末页越滑翻章（同续滑语义）；**点击左 1/3 = 上一页、右 1/3 = 下一页、中 1/3 = chrome** | ←→ 翻页（章边界自动跨章）/ OK chrome | 页码比 0–1 | `PageView.builder` horizontal |
| 覆盖 | **手势与点击分区和「左右滑动」完全一致**，仅转场不同：新页自屏幕右侧滑入**盖过**旧页，旧页钉在原地 | 同上 | 同上 | `PageView` horizontal + **出页钉住补偿** |

> ⚠️ 覆盖模式**禁止**用 vertical PageView 实现——段选里「左右滑动 / 覆盖」并列，用户预期两者
> 手势相同（左右滑）、只差动画；vertical 会把手势变成上下滑，与并列语义直接矛盾。

- **覆盖转场**：水平 PageView 默认是「推挤」（两页一起动）；覆盖 = 给**离场页**包一层
  `AnimatedBuilder`，按页面滚动偏移反向 `TranslateX` 补偿，使其视觉钉在原位、被入场页自右侧盖住（经典 parallax 补偿，~40 行，零依赖）。
- **仿真不做**（§二#14），段选置灰。

### 6.1.1 内嵌形态恒滚动（pageMode 仅全屏沉浸生效）

内嵌阅读区是**16:9 视频位**（`detail_page._playerArea`：竖屏 `w*9/16` ≈ 219dp 窄条、横屏两列
400×225）——这个高度下「一页」只装得下几行字，翻页无意义；且内嵌↔全屏 viewport 剧变（219dp ↔
800dp）会导致同章页数从上百页跌到十几页的整章重排闪烁。决议：

- **内嵌预览恒滚动模式**（无视 pageMode 设置），全屏沉浸按用户 pageMode 渲染；
- 全屏退出回内嵌：按当前 ratio 恢复滚动位置（模式切换保位同一公式，§6.3）；
- 排版器指纹含 viewport，天然隔离两套排版结果（互不污染缓存）。

### 6.2 分页排版器 `PageCompositor`（`lib/pages/reader/page_compositor.dart`，纯逻辑可单测）

```
输入：paragraphs: List<String>（\n 切分后的段）
      style: fontSize/bold/fontFamily/letterSpacing/lineHeight/paraSpacing
      viewport: Size（版心宽高 = 屏 - 三向边距 - 页脚占位高）
输出：List<ReaderPage>；ReaderPage = List<LineBox>
LineBox = { text, isBlank }（单行文本 / 空行占位）
```

贪心逐行填充算法：

```
y = 0; pages = [[]]
for para in paragraphs:
  tp = TextPainter(text: para, style, maxLines: null)..layout(maxWidth: 版心宽)
  for i in 0..tp.lineMetrics.length:
    lineH = lineMetrics[i].height
    if y + lineH > 版心高: 开新页（y=0）
    当前页.add(LineBox(tp.getLineBoundary(i) 切出的行文本))
    y += lineH
  当前页尾部追加段间距盒（y += fontSize * paraSpacing）
```

工程约束：

- **排版参数指纹**：`hash(fontSize, bold, fontFamily, letterSpacing, lineHeight, paraSpacing, 三向边距, viewport, 章内容 hash)` → 分页结果。指纹变化（拖滑条/旋转/翻章）即失效重排；LRU 缓存 3 章。**翻页模式仅全屏沉浸运行（§6.1.1），viewport 即全屏视口**；内嵌窄条（219dp）不进排版器。
- **性能口径**：5000 字章 ≈ 10–30 页，`TextPainter` 同步排版 < 50ms（中端机实测口径），**首版同步排版**（`ponytail:` 若真机实测拖滑条卡帧，再迁 `compute` isolate，接口预留 `async` 签名）。
- 预排版：预取命中下 2 章正文后顺带排版下一章（翻页模式下到章尾即翻即显）。
- **行盒渲染取舍**：逐行独立 `Text` 渲染会失去西文 justify（中文 CJK 满行无影响）；源生态以中文为主，接受此取舍并文档留痕。
- 翻页模式下正文页脚在每页版心底固定占位（排版时扣高，正文最后一行永不藏进页脚）。

### 6.3 章内进度统一与模式切换

- **统一 ratio 语义**（复用现有 `readerScrollRatio` 字段与历史记录结构，**零历史数据迁移**）：
  - 滚动 = `pixels / maxScrollExtent`（现状）；
  - 翻页 = `(pageIndex + 0.5) / pageCount`；
  - 恢复：`pageIndex = (ratio * pageCount - 0.5).round().clamp(0, pageCount - 1)`。
- **切模式保位**：记录当前 ratio → 重建排版 → 按上式恢复到近似位置（与「字号变化后比例恢复」同一容差语义）；全屏退出回内嵌（恒滚动形态）同按 ratio 恢复滚动位（§6.1.1）。
- 底栏 chrome 的「12 / 3702」翻页模式下追加页码「12-3/14」（章-页/章总页数），滚动模式维持现状。

### 6.4 翻章衔接

- 翻页模式到末页继续后翻 → `nextChapter()`（复用翻章链路：预取 → resolve → 渐显），首页继续前翻同理；
- 续滑阈值/冷却复用现有 72px + 2s（`_onPointerMove` 逻辑横向移植到 PageView 的越界手势）。

---

## 七、阅读增强件（P1a）

### 7.1 页脚信息行

- 位置：版心底部固定 overlay（不随滚动），`subText` 色小字（fontSize-4），三元素：
  左 = 时间 `HH:MM`（`showClock`，Timer 每分钟刷）｜ 中 = 电量（`showBattery`，P2）｜ 右 = 章内进度（`showProgress`：滚动 `42%` / 翻页 `3/14`）。
- 排版占位：版心高度扣除页脚行高（正文永不与页脚重叠）；三开关全关时不占位。
- 全关时页脚区消失，纯沉浸（对齐竞品三开关语义）。

### 7.2 阅读亮度（遮罩法）

- 阅读器 Stack 内正文层之上插 `IgnorePointer` 黑色遮罩，opacity = `dimLevel`（0–0.5）；
- **禁止**走 `screen_brightness`（那是播放器亮度手势的系统通道，双入口互相覆盖实锤风险）；
- 退出阅读路由遮罩随路由销毁自然消失，无恢复动作。

### 7.3 屏幕常亮

- `keepAwake` 开 → 进入阅读路由 `WakelockPlus.enable()`，dispose `disable()`（异常兜底 try/catch）；
- 仅 Android/桌面有意义，无平台分支（wakelock_plus 全平台自带 no-op）。

### 7.4 自动滚动

- 语义：`autoScroll` 开且 `pageMode == scroll` 时，Timer（16ms tick）按 `speed` 线性推进 `scrollController.jumpTo(pixels + v*dt)`；
- 速度映射：`speed 1–100` → `40–400 逻辑像素/秒`（指数插值，低速段细腻）；
- **任何触摸/遥控键 = 自动滚动关**（一次性语义：关闭开关本身，不静默暂停）——可预期、无状态机；
- **滚到章底**：`jumpTo` 被 `maxScrollExtent` clamp 住不动 → 检测到「连续 N tick 无位移且在底部」即自动 `nextChapter()` 继续连读（翻章渐显后从新章顶部续滚）；已是最后一章 → 停止自动滚动 + toast「已是最后一章」；
- 翻页模式下开关置灰 + 副文案「仅滚动模式可用」。

### 7.5 本次阅读时长

- 会话级秒表：挂 `ReaderController`——`accept()`（在线接管）/ `enterOffline()`（书架直开）启动，
  `onClose()` / `exitOffline()` 停止并清零；内嵌预览与全屏沉浸共享同一实例（内嵌阅读同样累计，符合「同一会话」语义）；
- `AppLifecycleState.paused` 暂停、`resumed` 恢复累计；
- 仅展示（设置面板其他 tab 尾行「本次阅读时长 N 分钟」），**不持久化**、不进历史。

---

## 八、TV / 桌面形态

### 8.1 焦点可达性总表（每个控件遥控器可达）

| 控件 | 焦点载体 | 遥控键位 | 备注 |
|---|---|---|---|
| 顶栏按钮（返回/章节/设置/下载/全屏） | `DsFocusable`（IconButton 焦点视觉走全局 focusColor 兜底 + focusRing 核验） | 方向遍历 + OK | **依赖 §8.2 焦点移交，现状不可达（实锤）** |
| 底栏（上一章/下一章） | 同上 | 同上 | 同上 |
| 设置面板 tab 行 | tab 项 `DsFocusable` | ←→ 移动焦点**且即时切 tab**（焦点移动即生效，radio 语义） | OK 无独立动作 |
| 字号 −/+ 步进 | 按钮 `DsFocusable` | OK = 步进 1；**长按连发自行计时**（按下 400ms 进连续、每 200ms 步进——`KeyRepeatEvent` 盒子碎片化不可靠，TV-FOCUS-NAV §七坑 2） | 触摸长按同一 Timer |
| Switch 行（加粗/常亮/时间/电量/进度/自动滚动） | 整行 `DsFocusable` | OK 切换 | 设置页开关先例 |
| 排版六滑条 + 亮度 + 自动滚动速度 | `TvSlider`（onKeyEvent 四键调值，现有） | ←→ 调值 / ↑↓ 移出焦点 | 现成组件 |
| 13 主题色卡 Grid | 卡格 `DsFocusable` | ←→↑↓ 2D 几何遍历（SDK 免费）+ OK 选中 | focusRing 描边；分组标题行不抢焦点 |
| 翻页模式段选 | 段选项 `DsFocusable` | 与 tab 行同语义：←→ 移动焦点即切换；「仿真」置灰项跳焦（`ExcludeFocus`） | 触摸点选同效 |
| 字体卡（P2） | 卡体 `DsFocusable`（OK = 应用字体）+ 卡内下载钮独立 FocusNode（OK = 下载） | 嵌套焦点，父不拦子（`tv_menu_anchor` MenuItemButton 直注入先例） | P1a 仅系统默认卡无嵌套 |
| 恢复默认 | 文字按钮 `DsFocusable` | OK | |
| 本次阅读时长（只读行） | **不可聚焦**（无交互） | — | TV 惯例：无动作项不进焦点链 |
| 设置面板整体 | `DsFocusScope`（`showAppSheetBox` 路径**自行包**，对照基座 `showAppSheet` 的陷阱实现）+ autofocus 首个可交互项 | BACK pop 面板 + 焦点回打开者（`ModalRoute.restoreFocus` 自带） | 全局弹层铁律第三条 |
| 正文阅读区 | `_readerFocus` 收键 | 见 §8.3 键位矩阵 | |
| 页脚信息行 / 亮度遮罩 | 无交互（`IgnorePointer`） | — | 不挡焦点链 |

- 面板内容滚动跟随：`SingleChildScrollView` 内焦点遍历由 `FocusNode.ensureVisible` 自动滚（Flutter 免费能力）；验收核对最深 tab（其他 tab 尾部控件）可达且可见。
- 横屏 TV（540dp 视口）：面板 62% ≈ 335dp，四 tab 内容全部内部滚动（§3.0 结构），焦点可达性不受滚动影响。

### 8.2 chrome 焦点移交（修复现状不可达缺陷，P1a 一并做）

**现状实锤**：`_onKey` 对 ←→↑↓ OK 全量 `handled`，焦点恒在 `_readerFocus`——chrome 唤出后
顶/底栏按钮遥控**不可达**（TV-FOCUS-NAV §六只定案了「OK 唤出上下栏」，未定义焦点去向；
P3 验收也只验了唤出，未验按钮可达）。设置面板升级后这是 TV 可用性的死穴，随本升级修：

- **OK 唤出 chrome → 焦点移交**：`_readerFocus` 之外，请求焦点到顶栏首个可聚焦按钮
  （`FocusNode.requestFocus`）；焦点移走后 `_onKey` 不再触发，方向键自然落入 SDK 默认遍历；
- **OK（焦点在正文时）= toggle chrome**：可见性切换与焦点进出同步（唤出 = 焦点进 chrome
  首项；焦点在正文且 chrome 可见时按 OK = 收起 + 焦点留正文）；
- **BACK 分层**：焦点在 chrome 按钮 → 收起 chrome + 焦点回 `_readerFocus`；chrome 不可见
  （焦点在正文）→ 现有分层返回（退全屏 → 退页面）；
- **焦点抑制自动隐藏**：焦点位于 chrome 内时不触发 3s/8s 自动隐藏——否则焦点挂在已隐藏
  的按钮上，BACK/OK 行为错乱（«焦点挂空»实锤预防）；
- chrome 收起（BACK 或超时）时焦点强制归位 `_readerFocus`（`autofocus` 兜底 + 显式 requestFocus）。

### 8.3 TV 遥控键位矩阵（阅读区，chrome 收起态）

- 滚动模式：现状不变（↑↓ 滚动 / ←→ 翻章 / OK chrome）；
- 翻页模式：←→ 翻页（章边界自动跨章）/ OK chrome / ↑↓ 同 ←→（TV 用户没有「方向=滚动」的预期，上下也映射翻页）；
- 自动滚动开启时：任何键 = 关（§7.4）。

### 8.4 桌面

零专门接线（冻结条款）；翻页/滚动/面板均为纯 Flutter 自绘天然可用；不做桌面专属适配。

---

## 九、DebugAutomation / UiActions

UiActions `reader` scope 增补（自动化验收驱动面）：

| id | 行为 |
|---|---|
| `reader.tab.font` / `reader.tab.layout` / `reader.tab.theme` / `reader.tab.misc` | 打开设置面板并直达对应 tab |
| `reader.page.next` / `reader.page.prev` | 翻页模式前/后翻页（滚动模式映射翻章） |
| `reader.autoscroll` | 自动滚动开关切换 |
| `reader.dim_cycle` | 亮度遮罩 0→25%→50%→0 循环（验收用） |
| `reader.pagemode_next` | 滚动→左右滑动→覆盖 循环 |

DebugAutomation action 增补：`action reader --es arg pagemode|font|dim`（直达设置面）。

---

## 十、实施批次与验收

### P1a 排版与面板（约 1 天）【已实施 2026-10-02】

1. [x] `NovelReaderSettings` 扩展 + 枚举追加 + `kReaderPalettes` 扩 13（含 `isDark` 辅助）；
2. [x] 设置面板重构四 tab（字体/排版/主题/其他全部控件）+ §3.0 面板结构（62% 封顶 + 固定 tab 行 + 内容内滚，**勿套 sheetScrollBody**）+ §8.1 焦点体系（DsFocusable/TvSlider/DsFocusScope）；
3. [x] 渲染接线：正文样式全量消费新参数（`novel_reader_view._ChapterBody`）；页脚信息行；亮度遮罩；常亮；自动滚动；阅读时长；
4. [x] **chrome 焦点移交**（§8.2，修复现状 TV 不可达）：OK 唤出即移交焦点、BACK 分层收起、焦点抑制自动隐藏；
5. [x] 单测：settings 迁移兼容（旧 JSON → 新模型默认回退/clamp）、主题表完整性（13 项色板 + 对比度断言）。

验收（标杆源「阅读助手[书]」真机）：拖动每个滑条正文即时变化；切 13 主题即时换色且状态栏图标明暗正确；亮度遮罩只压暗正文；常亮开关生效；页脚时间/进度正确显示与隐藏；自动滚动触摸即停。**TV（TV 盒子）**：OK 唤出 chrome → 方向键遍历顶/底栏 → 遥控打开设置面板 → §8.1 矩阵逐控件遍历（四 tab 全部控件 OK 可达/可调，最深 tab 尾部控件滚动可见）→ BACK 逐层回退到正文阅读。

### P1b 翻页模式（约 2–3 天）【已实施 2026-10-02】

1. [x] `PageCompositor` + 指纹缓存 + 单测（分页边界：段内跨页/空段/长段超页高/参数指纹失效）；
2. [x] `PageView` horizontal + 覆盖转场（出页钉住补偿）+ 点击三分区 + TV 键位；
3. [x] 进度换算与模式切换保位；底栏页码展示；章边界跨章衔接。

验收：三种模式往返切换章内位置近似保持；左右滑动/覆盖到末页越滑翻下一章；恢复历史进度翻页模式落到近似页；TV 遥控 ←→ 翻页、章边界自动跨章；滚动手感无回归；**内嵌预览恒滚动不受 pageMode 影响、退出全屏回内嵌位置近似保持**（真机验收待做）。

### P2 字体与电量（约 1 天）【已实施 2026-10-02】

1. [x] 霞鹜文楷下载（GitHub 代理链路）+ `FontLoader` 动态注册 + 字体卡列表 UI；（md5 清单未做，以 TTF magic + 体积下限作完整性基线，见 `reader_font_service.dart` 注记）
2. [x] `battery_plus` 引入（弱网三步铁律）+ 页脚电量。

验收：下载霞鹜文楷后正文/样张切楷体且免重启；断网下载失败有重试入口；页脚电量百分比正确（真机验收待做）。

### 回归门禁【已过 2026-10-02】

`flutter analyze` 0 error（0 issues）+ 全量 `flutter test` 绿（1092 通过）+ `tools/dev.ps1 verify` 绿（75 受影响集）；
真机验证遵守设备优先级，TV 焦点行为以 TV 盒子 为准（待做）。

### 验收实录（2026-10-02，小米 K60 Ultra，DPAD/UiActions 驱动 + 截图 + [DSDEBUG] 日志）

- 手机项全过：滑条即时生效、13 主题即时换色且状态栏图标明暗正确、亮度 25% 遮罩只压正文与页脚、
  页脚三元素（时间/电量/进度）、自动滚动触摸即停、**到底自动翻章**（ch=2 滚到章底 stuck 0.5s →
  自动 nextChapter → ch=3 ratio=0.0 日志铁证）、三种翻页模式保位往返、**霞鹜文楷下载（gh-proxy）
  → apply → 正文/样张免重启切楷体**、电量显示；
- **§8.2 chrome 焦点移交修复确认（DPAD 因果链铁证）**：OK 唤出 chrome → 再按 OK 激活顶栏首按钮
  （内嵌态 = 章节列表钮 → 打开章节列表，而非收起 chrome——焦点确已移交）；
- **§8.1 面板焦点遍历（DPAD 实测）**：tab 行 radio（焦点移动即切 tab）、DsFocusable OK 激活
  （霞鹜卡未下载 toast 提示、加粗行 OK 切换）、最深「恢复默认」ensureVisible 滚动可见 + OK 激活
  toast、BACK 逐层回退；仿真置灰跳焦（段选 DPAD 右移越过仿真位无 toast 无停焦）；
- **待 TV 盒子（adbd offline，TCP 半通无法握手，四轮探测未恢复）**：TV 形态焦点视觉/焦点矩阵终验、
  字号 −/+ 长按连发（步进器 OK 焦点包装仅 TV 分支挂载，手机 DPAD 不可达，触摸长按属坐标操作禁用）；
- **滑条逐条拖验（2026-10-02 三轮补验）**：行距滑条 DPAD 全闭环（1.8→2.4 正文实时拉开 →
  LEFT 拉回 1.8，双向实调）、亮度滑条 dim_cycle 实时生效——两条实证覆盖 `_SliderRow`/TvSlider
  同组件同 update2→Obx 链路；其余五滑条（字间距/段间距/三向边距）的非 TV DPAD 遍历被
  原生 Slider「四键全消费为调值」行为阻断（TvSlider 组件注释在案，TV 上由
  isTvKeyboardSemantics gate 解决）——其逐条拖验归入 TV 盒子 TV 专项（触摸拖动属坐标操作禁用）；
  面板六滑条值渲染与持久化正确有截图（排版 tab 基线帧）；
- **tvkb 模拟尝试（2026-10-02 四轮）**：`action tvkb 1`（Pref.debugTvKb）在小米上开启 TvSlider
  gate——gate 生效实证（DOWN 不再被滑条消费为调值，值保持不动），但 `focusInDirection` 从
  TvSlider 节点出发在 tvkb 模拟环境几何查找失败（真 TV 上滑条间遍历是 TV-FOCUS-FIX #4 实测
  行为）——滑条间遍历的模拟验证到顶，归 TV 盒子；防叠层 tab 通道曾两次疑似失效，面板
  `_handleTabRequest`/`show` 加 `[DSDEBUG] readerSheet` 诊断日志后复测连续多次正常
  （open fresh / channel hit / handle mounted=true 三段齐），判定偶发不可复现、日志留追溯。

## 不做清单（本轮明确不做）

仿真翻页 · 深色模式三态开关 · 自定义背景色 · 背景纹理（牛皮纸/宣纸/木纹/布纹）· 书签/划线笔记 ·
自动翻页（翻页模式的自动滚动对位物）· 首行缩进设置项（尊重源文本自带缩进）· 阅读统计持久化。

## 风险与已知坑

- **PageCompositor 行切分**：`TextPainter.getLineBoundary` 对含 emoji/代理对的中文文本边界安全（按字素簇），但**换行符不落行盒**；单测须覆盖中英混排 + emoji 段。
- **PageView 章切换 key**：`PageView.builder` 的 page index 是章内页号，翻章时必须换 `PageController` 或 `key` 强制重建，防复用旧章页缓存（`_ChapterBody` 的 `ValueKey(content)` 同款纪律）。
- **模式切换时 ScrollController 与 PageController 互斥**：两套控制器不共存（按 pageMode 单例持有），切换时彻底 dispose 旧控制器再建新——与「双弹幕层 attach 竞态」同型教训：**同一时刻只允许一个活滚动体系**。
- **遮罩与 chrome 层序**：遮罩必须插在正文与顶/底栏之间；放错到 chrome 之上会把面板一起压暗（可读性事故）。
- **`showBattery` 前置隐藏**：P1a 面板不渲染电量行（避免「开了没显示」的假 bug 反馈），P2 随依赖一起亮出。
- **降级场景范围溢出**：新版落盘 `fontSize=32 / lineHeight=2.4 / letterSpacing 等` 后，用户**降级安装旧版**——旧版 `fromJson` 无 clamp 且旧 Slider max=24/2.2，value 超范围直接 assert 崩阅读页。与 theme index 溢出（§四.3）同属「单向升级」接受面：侧载降级罕见，不为此加兼容层（框架发展原则——不为旧版本保双轨）；发版说明注明「降级前请重置阅读设置」。
- **novel 内嵌实例无回同步机制（现有行为确认，非本轮引入）**：comic 有 `comicPageSync`/`fullscreenCloseTick` 全屏→预览一次性页码对齐（comic_reader_view.dart:234-239），**novel 没有同构机制**——全屏内同章滚动/翻页后退出，内嵌预览停留在进入全屏前的位置（翻章因 content 变化触发重建会同步）。翻页模式按 ratio 语义继承同一行为；如需补齐，照 comic 双通道同构加 `novelRatioSync`（P1b 顺手，一行判断是否加由实施时定）。
- **字体动态注册**：`FontLoader.load()` 必须在字体文件完整下载并 md5 校验后调用；半截文件注册会导致后续渲染 Fallback 混乱（下载中断文件先落 `.part` 后缀，完成后原子 rename）。
