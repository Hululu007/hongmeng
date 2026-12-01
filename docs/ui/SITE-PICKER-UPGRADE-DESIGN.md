# 换源弹层升级：布局盒子面板化 + 刷新源列表 + 源数量统计

> 状态：已实施 ｜ 最后更新：2026-09-16 ｜ 关联代码：lib/pages/common/site_picker_sheet.dart
> 关联文档：docs/ui/UI-DESIGN.md §二.1（换源弹层）、docs/ui/SOURCE-PROFILE.md（接口刷新语义，见 docs/t4/SOURCE-PROFILE.md）

## 一、背景与目标

换源弹层 `SitePickerSheet`（`lib/pages/common/site_picker_sheet.dart`）当前存在三个体验断点：

| # | 现状 | 问题 | 目标 |
|---|---|---|---|
| 1 | 布局切换是**单个 IconButton 循环**（`_cycleLayout`，点一下换下一档） | 想从「列表」直接到「纯图标」要连点 3 次；看不到当前在哪一档、有哪些档位 | 改为与点播/搜索页一致的**布局盒子**：按钮打开底部选择面板，四档带图标+文案+对勾，一次选中 |
| 2 | 无刷新入口 | 配置站新增/下线源后，只能重启或去源管理页刷新才能看到 | 搜索框右侧新增**刷新按钮**，重新拉取当前接口配置 + 重扫本地源 |
| 3 | 无源数量展示 | 源很多时不知道总量；筛选后不知道剩多少，容易误以为「没匹配到」 | 标题行右侧常驻统计，筛选后实时显示「共 N · 匹配 M」 |

交互规范对齐点播页 `_pickCardLayout`（`lib/pages/vod/vod_page.dart`）与共享面板 `showVodLayoutPicker`（`lib/pages/common/vod_layout_sheet.dart`）。

## 二、UI 设计

### 2.1 弹层结构总览（改动点标注）

```
┌──────────────────────────────────────┐
│         选择片源        共 81 个源   │ ← 标题行：左侧标题，右侧统计（新增 ①③）
├──────────────────────────────────────┤
│ ┌──────────────────────────┐ 🔄  ▦ │
│ │ 🔍 搜索源...              │    ⌄ │ ← 搜索行：Expanded(搜索框) + 刷新按钮（新增②）
├──────────────────────────────────────┤    + 布局盒子按钮（原循环按钮改为开面板）
│ (全部) ([AFX]) ([AF]) ([AG⁺]) …  ⌄ │ ← tag 行（不变）
├──────────────────────────────────────┤
│  剧  剧透社[盘](hipy)                │
│  4   4KVM(hipy)                     │ ← 源列表（不变，四种布局照旧）
│  …                                   │
└──────────────────────────────────────┘
```

> 旧版搜索行右侧只有 1 个布局循环按钮；新版为**刷新 + 布局盒子**两个按钮。
> 若后续感觉一行两按钮拥挤（窄屏 <360px），布局盒子可与 tag 行「全部标签」展开按钮互换位置，本期不做。

### 2.2 布局盒子（改动点 ①）

- **按钮**：沿用现按钮位（搜索框右侧），图标改为**固定** `Icons.grid_view_outlined`（布局盒子的「格子」隐喻，不随当前布局变化——与点播页顶栏「布局」按钮同语义）；点击不再循环，改为打开底部面板。
- **面板**：新建共享函数 `showSiteLayoutPicker`（仿 `vod_layout_sheet.dart` 的 `showVodLayoutPicker`），四档 ListTile：

| 布局 | 名称 | 图标 | 列数 |
|---|---|---|---|
| `list` | 列表 | `Icons.view_list_outlined` | — |
| `grid` | 网格 | `Icons.grid_view_outlined` | 3 列 |
| `compact` | 紧凑 | `Icons.calendar_view_month_outlined` | 4 列 |
| `icons` | 纯图标 | `Icons.circle_outlined` | 5 列 |

- 选中项 leading 图标与 title 着 `cs.primary`，trailing 对勾，`Navigator.pop(context, layout)` 返回。
- 选中即写入 `Pref.setSitePickerLayout`，持久化语义不变（`kSitePickerLayouts` 顺序不变，兼容旧存量值）。
- 删除 `_cycleLayout` / `_nextLayoutChip`；`UiActions` 的 `site.layout_toggle` 改绑「打开布局面板并自动选中下一档」（保持真机自动化无障碍循环语义，规避面板等待），实现见 §三.2。

### 2.3 刷新按钮（改动点 ②）

- **位置**：搜索框右侧、布局盒子左边（`刷新` 在 `布局` 之前，因为刷新作用于列表内容、布局只作用于展示形态，符合「先有数据再看形态」的操作顺序）。
- **图标**：`Icons.refresh_rounded`；刷新中（`_refreshing == true`）旋转动画 + 禁点。
- **点击行为**：调用 `SiteController.refreshActiveWithLocal()`（§三.1 新增），完成后按结果反馈：

| 场景 | 反馈 |
|---|---|
| 源数量不变 | toast「已刷新，共 N 个源」 |
| 数量变多 | toast「已刷新，新增 X 个源」（如 +3） |
| 数量变少 | toast「已刷新，减少 X 个源」（如 -5；不暗示哪些源被删，避免误导） |
| 刷新失败（无网/配置 URL 失效） | toast「刷新失败，请检查网络或接口配置」 |

- **数量联动**：`sites` 是 `RxList`，弹层列表已在 `Obx` 内，重建后自动更新；统计文本（§2.4）同在 `Obx` 内同步刷新。刷新期间弹层不遮罩不转菊花，仅在按钮本体转圈——源列表仍可浏览、可选中，选中旧源被下线时由既有 `setCurrent` 语义兜底。
- **本地源重扫**：`syncPy/Qjs/Dr2/Drpy3LocalSources` 均为幂等入库（已存在跳过），重复调用无副作用；sdcard 被删文件对应条目**不自动删除**（既有约定，各 sync 函数注释已声明），刷新不会导致本地源消失。

### 2.4 源数量统计（改动点 ③）

- **位置**：标题「选择片源」同行右侧（`Spacer` 分隔），`Ds.fsCaption` 小字、`cs.outline` 色。
- **两段式显示**：
  - 未筛选（tag == 全部 且关键字为空）：`共 81 个源`
  - 筛选中（tag 或关键字任一生效）：`共 81 个源 · 匹配 12`
- **实时性**：统计放在列表区同一个 `Obx` 内（统计行与列表都依赖 `_filtered(...)` 与 `SiteController.to.sites`），刷新后数量变化与筛选增减均即时生效。
- **联动样例**：输入「月亮」→ 列表只剩匹配项、统计变「共 81 个源 · 匹配 1」；清空恢复。
- **边界**：`sites.isEmpty`（全部源被删/接口返回空）显示 `共 0 个源`，列表区空态文案不变（「没有匹配的源」仅在筛选无结果时出现；完全无源时文案为「暂无片源」——两种空态区分见 §四）。

### 2.5 视觉规格摘要

| 元素 | 规格 |
|---|---|
| 统计文本 | `Ds.fsCaption`，`cs.outline`，标题行垂直居中 |
| 刷新按钮 | `IconButton` 40×40，图标 22，`Icons.refresh_rounded`；旋转动画 800ms/圈（`AnimationController.repeat()`） |
| 布局盒子按钮 | `IconButton` 40×40，图标 22，固定 `Icons.grid_view_outlined` |
| 布局面板 | 复用 `showModalBottomSheet` + `AppBackground.glassSheet` 玻璃化语言，ListTile 高度同 `showVodLayoutPicker` |

## 三、逻辑设计

### 3.1 `SiteController` 新增组合刷新

```dart
/// 换源弹层手动刷新：重新拉取当前启用接口配置 + 重扫各类本地源。
/// 返回刷新前后的源数量差（新-旧），供 toast 文案；-1 表示刷新失败。
Future<int> refreshActiveWithLocal() async {
  final before = sites.length;
  final ok = await silentRefreshActive();        // 复用：refreshProfile(active)
  await Future.wait([
    syncPyLocalSources(),
    syncQjsLocalSources(),
    syncDr2LocalSources(),
    syncDrpy3LocalSources(),
  ]);
  if (!ok) return -1;
  return sites.length - before;
}
```

- 复用现有 `silentRefreshActive`（内部即 `refreshProfile(activeProfileId)`，成功后 `_rebuildSites()` 重建 `sites`）。
- 失败传播：`refreshProfile` 失败返回 false → 本函数返回 -1 → 弹层 toast「刷新失败」。
- 并发防护：弹层 State 侧用 `_refreshing` 布尔挡重入（刷新中按钮禁点），不污染 controller。

### 3.2 `site_picker_sheet.dart` 改动清单

| 位置 | 改动 |
|---|---|
| `_SitePickerSheetState` | 新增 `bool _refreshing = false` 与 `AnimationController`（旋转动画，SingleTickerProviderStateMixin） |
| initState | `UiActions.bindScope` 的 `site.layout_toggle` 由 `_cycleLayout` 改为「静默切下一档」（不走面板，自动化脚本无 UI 等待成本） |
| `_cycleLayout` / `_nextLayoutChip` | 删除；新增 `_openLayoutPicker`（调 `showSiteLayoutPicker`）与 `_doRefresh` |
| build 标题行 | `Row(children: [Text(title), const Spacer(), _CountText(...)])`；`_CountText` 在 Obx 内读 `sites.length` 与当前筛选态 |
| build 搜索行 | 搜索框右侧改为 `刷新 IconButton + 布局 IconButton` 两个按钮（间距 4） |
| build 列表 Obx | 统计与空态判断共用一份 `_filtered` 结果，避免重复计算 |

### 3.3 状态与持久化

- 布局值：仍走 `Pref.sitePickerLayout` / `Pref.setSitePickerLayout`，跨次打开记忆不变。
- 搜索词/tag：不变。
- 刷新：**不持久化**任何状态，纯动作。

## 四、空态与边界

| 场景 | 表现 |
|---|---|
| 全部源为空（`sites.isEmpty` 且无筛选） | 统计「共 0 个源」；列表区「暂无片源」+ 提示「点右上角刷新试试」 |
| 筛选无结果 | 统计「共 N 个源 · 匹配 0」；列表区「没有匹配的源」（现状文案保留） |
| 刷新中重复点击 | 按钮禁点 + toast 忽略（不排队） |
| 刷新中用户选中某源 | 允许：`_pick` 不依赖刷新完成，`setCurrent` 用旧数据兜底；刷新完成后若该源已被下线，播放侧报错路径已有（与源管理页手动刷新行为一致） |
| 本地源文件在 sdcard 被删 | 刷新**不会**移除对应条目（既有 sync 语义，对齐源管理页） |
| 接口超时 | `refreshProfile` 内部 `T4Request.get` 抛异常 → 返回 false → toast「刷新失败」；本地源同步仍执行完成 |

## 五、验收清单

- [x] 布局盒子：点击弹四档面板，选中即生效并持久化；重开弹层记住选择
- [x] 布局面板视觉与点播页 `showVodLayoutPicker` 一致（玻璃化、对勾、主色高亮）
- [x] 刷新按钮：点击转圈，期间禁点；完成后 toast 按增/减/不变三态给文案
- [x] 刷新后源列表与统计数字即时更新（Obx 联动）
- [x] 刷新失败 toast「刷新失败，请检查网络或接口配置」
- [x] 统计：未筛选显示「共 N 个源」；tag/关键字筛选后追加「· 匹配 M」
- [x] 真机自动化 `site.layout_toggle` 仍可用（循环语义保留）
- [x] `flutter analyze` 0 error；现有测试（site 相关）全绿

> 2026-09-16 真机验收记录：Redmi K60 Ultra（无线 TLS 通道）热重载会话逐项过——
> 面板四档呈现/对勾跟随当前布局（toggle 切网格后重开面板对勾在「网格 3 列」）、
> 刷新 toast「已刷新，共 310 个源」（数量不变态）、统计「共 310 个源 · 匹配 60」
> （tag 筛选态两段式）、`site.layout_toggle` 循环语义正常。另补注册自动化 id
> `site.layout_open` / `site.refresh`（设计遗漏，按「新增控件必注册 id」铁律补齐）。

## 六、涉及文件

| 文件 | 动作 |
|---|---|
| `lib/pages/common/site_picker_sheet.dart` | 主改动：布局面板、刷新按钮、统计、UiActions 调整 |
| `lib/pages/common/site_layout_sheet.dart` | 新增：`showSiteLayoutPicker` 布局选择面板（仿 vod_layout_sheet） |
| `lib/services/site_service.dart` | 新增：`refreshActiveWithLocal()` 组合刷新 |
