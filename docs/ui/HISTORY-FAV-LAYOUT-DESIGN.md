# HISTORY-FAV-LAYOUT-DESIGN — 历史/收藏页布局切换设计

> 状态：已实施 ｜ 最后更新：2026-09-15
> 进度胶囊 + 列表类卡下进度条 / Q3 统一长按删除（去滑动）/ Q4 历史、收藏、
> 点播三者独立记忆 / Q5 收藏显示源名。真机验证：网格形态（EP 进度胶囊 +
> 源名副标题）与列表形态（图文卡 + 进度条 + 全量元数据 subtitle）均正常；
> 选择器 7 项全量弹出。
> 需求：观看历史 AppBar（清空按钮前）加布局切换，复用点播页 7 布局体系，
> **布局记忆独立于点播全局**；收藏页同款设计。

## 一、现状分析（2026-09-07）

### 1.1 点播布局体系（可复用基建，全部现成）

| 部件 | 位置 | 说明 |
|---|---|---|
| `VodCardLayout` 7 布局枚举 | `vod_card.dart:12` | grid 海报网格 / posterLarge 大海报 / still 横向剧照 / list 图文列表 / compact 紧凑列表 / text 无图文字 / wide 宽幅卡片，label+icon 齐全 |
| `showVodLayoutPicker<T>` | `vod_layout_sheet.dart` | 通用底部面板选择器（泛型，点播/首页/搜索共用） |
| `vodLayoutDelegate(layout, width)` | `vod_grid.dart:31` | 各布局的 SliverGrid 参数 |
| `vodGridCardOf` / `vodListCardOf` | `vod_grid.dart:63/84` | 单卡构建（入参 `T4Vod + subtitle`，副标题可自定义） |
| `VodGridSliver` | `vod_grid.dart:159` | 参考实现：网格类 3 种 → SliverGrid，列表类 4 种 → SliverList；读全局 `Pref.vodCardLayout` |

### 1.2 历史/收藏页现状

| 页 | 渲染 | 删除交互 | 元数据 |
|---|---|---|---|
| 历史 | 自绘 Card（封面 64x88 + 源名/片名/第N集·时间 + 进度条） | **滑动删除**（Dismissible） | site/vodId/vodName/vodPic/vodRemarks/episodeIndex/position/duration/time |
| 收藏 | `VodGrid`（固定海报网格，旧注释明确「收藏不参与布局切换」）+ VodCard | **长按删除** | site/vodId/vodName/vodPic/vodRemarks/time |

两页数据都是 Map（原始 box 条目），可零成本构造 T4Vod 喂给标准卡片家族；
历史额外有集数/进度字段（VodCard 家族的 `subtitle` 参数可承载文字化进度）。

## 二、设计

### 2.1 AppBar 布局切换按钮

历史/收藏 AppBar actions：**清空按钮之前**插入布局切换 IconButton
（`Icons.grid_view` 或与点播一致的布局图标），点击弹 `showVodLayoutPicker
<VodCardLayout>`（复用通用面板，7 项全量）。当前布局图标态可省（面板内有
选中勾）。

### 2.2 布局记忆（独立）

新增 `Pref.historyCardLayout` / `Pref.favCardLayout`（默认 grid 海报网格），
互不影响、也不影响点播全局 `Pref.vodCardLayout`。

### 2.3 渲染改造

历史/收藏 body 改为 `LayoutBuilder` + `vodLayoutDelegate` +
`vodGridCardOf/vodListCardOf` 同构渲染（ListView/GridView 按 layout 分流，
对齐 VodGridSliver 的 switch 结构）：

- **列表类布局**（list/compact/text/wide）：subtitle = 
  `源名 · 看到第N集 · m:ss · M/d`（历史）/ `源名 · remarks · M/d`（收藏）；
- **网格类布局**（grid/posterLarge/still）：subtitle = `源名 · 第N集`（历史）/
  `源名`（收藏），简短以适配卡片底部。

### 2.4 历史「看到第N集 + 进度」保留策略

历史的核心价值是进度。方案：**列表类布局**在卡片条目下方保留现有
`LinearProgressIndicator` 细进度条（Stack 叠底）；**网格类布局**在封面
左下角叠加小型进度胶囊（如「EP12 · 43%」）——不改动公共 VodCard 家族
组件（点播页共用，避免回归面），叠加层在历史页内实现。

### 2.5 删除交互

- 历史：列表类布局保留滑动删除；**网格类布局滑动删除与页面滚动易冲突**，
  统一改为**长按删除**（与收藏现状一致），AppBar 清空保留。
- 收藏：维持长按删除（VodCard 主卡已有 onLongPress；compact/wide/text/
  still 家族卡若无 onLongPress 参数则包 GestureDetector 补齐）。

## 三、实施清单

1. `storage_pref.dart`：`historyCardLayout` / `favCardLayout` + setter；
2. `history_page.dart`：AppBar 布局按钮 + 7 布局渲染（含进度叠加层）+
   长按删除统一；
3. `favorite_page.dart`：AppBar 布局按钮 + 7 布局渲染（subtitle 带源名）；
4. UiActions：`history.layout` / `fav.layout`（可自动化）；
5. 验收（§六）。

## 四、验收标准

- [ ] 历史/收藏 AppBar 出现布局切换按钮（清空前），7 布局可选且独立记忆
      （历史/收藏/点播三者互不影响）；
- [ ] 历史：列表类布局显示 源名+集数+进度条；网格类布局显示进度胶囊；
- [ ] 收藏：网格/列表均正常渲染，长按删除可用，源名可见；
- [ ] 点播页全局布局切换不受影响（回归）。

## 五、待裁决问题（苏格拉底问答）

Q1 7 种布局全量开放，还是历史/收藏只开放子集（如仅 海报网格/图文列表/紧凑列表 三种）？全量 = 与点播一致的学习成本为零，但无图文字等布局对「进度信息」展示较弱。
Q2 网格类布局下历史进度：封面角进度胶囊（我的方案）可以吗？还是网格下干脆不显示进度（点干净海报）？
Q3 历史删除交互统一为长按（放弃滑动），可以吗？（网格下滑动删除与翻页手势冲突是行业通病）
Q4 布局记忆独立确认：历史、收藏、点播三者各自记忆（三个 Pref 键）。
Q5 收藏是否也要显示源名（与历史一致，我默认是）。

## 六、踩坑预留

- RxMap 读取必须经 `.value`（收藏页「删两次才生效」实锤，见 favorite_page 注释）；
- 布局 Pref 变更后局部 setState 即可（页面级，无需 Get.forceAppUpdate——
  点播页那个是因为首页推荐区共享布局）。
