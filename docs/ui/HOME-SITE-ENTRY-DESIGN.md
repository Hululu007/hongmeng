> 状态：已实施 ｜ 最后更新：2026-09-19 ｜ 关联代码：lib/pages/home/home_page.dart

# 首页换源入口常驻设计（todo4#2）

## 一、问题

首页右上角换源入口（「为你推荐」行 trailing 的源名区）绑死在推荐流模式：
当源无推荐数据时，`HomeController.reload` 自动隐藏推荐并跳第一个分类
（`recommendHidden=true` + `selectedCat=classes.first`）→ `recommending=false`
→ 整个「为你推荐」行不再渲染 → **换源入口随之消失**，用户「明知道有别的源
却换不了」，只能绕道设置 → 源管理。

## 二、方案对比

| 方案 | 说明 | 取舍 |
|---|---|---|
| A. AppBar 常驻图标 | 首页加 AppBar 放换源 icon | 首页无 AppBar（全透明背景滚动页），为此单加 AppBar 破坏「放映手册」头部视觉，放弃 |
| B. 分类行 trailing 常驻入口 | 「分类」SectionHeader 恒渲染（两种模式都在），把 trailing 从「分类名」改为「首页源入口」 | 改动最小、头部视觉不变、入口恒显；分类模式下原 trailing 的分类名与 chips 选中态信息重复，可安全替换 |
| C. 推荐 chip 行常驻 | chips 首部插入源 chip | chips 属滚动内容邻接区，且 CategoryChipsBar 语义为分类，混入源切换破坏组件语义，放弃 |

**选定 B**。原型见 [home-site-entry-prototype.html](home-site-entry-prototype.html)。

## 三、交互与视觉（与点播页换源对齐）

- 入口形态与「为你推荐」行完全同款：`SourceIcon(18) + 源名(12) + chevron_right(18)`，
  主题色，整区可点。
- 点击唤起 `showSitePicker(applyCurrent: false, title: '选择首页源')`——与
  点播页换源弹层**同款组件**（布局面板/搜索/tag/刷新/统计全套能力随组件继承），
  选中即 `setHomeSiteKey`，首页数据按首页源快照失效重拉。
- 未配置源时显示「未配置源」文案（仍可点击进弹层）。
- 「为你推荐」行的入口保留：推荐模式下两处入口并存（行为一致，无冲突）；
  分类模式下分类行是唯一入口。

## 四、实施点

1. `_HomeSiteEntry` 小组件：从推荐行 trailing 抽出（含 Obx 读 `homeSite`），
   两处复用防漂移。
2. 「分类」SectionHeader trailing 接入 `_HomeSiteEntry`（原 `cat.name` 移除）。
3. 弹窗调用与数据链路零改动（复用既有 `_pickHomeSite`）。

## 五、验收标准

- 源无推荐（推荐空自动跳分类）时，分类行右上角仍显示源入口，可换首页源。
- 推荐模式下推荐行入口不回退；两处入口唤起同一弹层，选中后首页数据刷新。
- 换源弹层布局/搜索/刷新/统计与点播页一致（同一组件自然一致）。
