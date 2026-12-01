# VOD-PAGING-DESIGN — 点播页翻页健壮性与分类选择面板

> 状态：已实施 ｜ 最后更新：2026-09-15 ｜ 关联代码：lib/pages/common/paged.dart
> 问题：① 触底自动翻页「下面一直转圈」不丝滑——脏源行为（空页/重复页）未被壳子识别为
> 翻页终止，或一次失败被永久判死；② 分类 chips 只能无脑横向滑动，缺一个「展开全部分类」的
> 快速入口。

## 一、问题①：翻页终止判定与 footer 状态机

### 1.1 协议层现状（已尽力，不动）

脏数据的**单条过滤**已有防线：
- `lib/models/t4/t4.dart:202-205`：`no_data` 哨兵条目过滤（`vodId != 'no_data'`）；
- `lib/services/t4/t4_client.dart:141-155` `_resolveHasNext`：`pagecount` → `total/limit` →
  空 list，逐级归一；全部缺失时乐观 `return true`，注释明言「由空列表翻页终止兜底」。

### 1.2 壳子层缺口（本次要修的）

`lib/pages/common/paged.dart:69-87` `loadMore()`：

| 脏源行为 | 现状 | 后果 |
|---|---|---|
| 下一页**空列表** | `items.isEmpty → hasNext = false` | ✅ 已终止 |
| 下一页**与本页一模一样**（重复页/恒回第一页） | 去重后**追加 0 条**，但 `hasNext = res.hasNext` + `_page++` 照走 | ❌ **hasNext 恒 true → 每次触底都发请求、追加 0 条、footer 永转——正是用户主诉的「一直转圈」** |
| 翻页**请求失败**（一次网络抖动） | `catch (_) { hasNext = false }` 静默判死 | ❌ 分页永久终止且 UI 无任何提示，用户误以为内容就这么多 |

`LoadMoreFooter`（`lib/pages/common/vod_grid.dart:104-128`）只有两态：
`hasNext=true` 常驻转圈（**不论是否正在请求**）/ `hasNext=false` 无提示——
「空闲」「加载中」「失败」「到底」四种状态被压成两种，观感「不丝滑」的直接来源。

### 1.3 方案设计

**A. 重复页判定为翻页到底**（`paged.dart` `loadMore` 内，追加逻辑前）：

```dart
final known = list.map(keyOf).toSet();
final fresh = res.items.where((e) => !known.contains(keyOf(e))).toList();
if (fresh.isEmpty) {
  // 新页零新增：脏源重复页（恒回第一页/循环重复），视为翻页到底
  hasNext = false;
  return; // 不 _page++，保持状态可诊断
}
list.addAll(fresh);
hasNext = res.hasNext;
_page++;
```

- 判定口径按需求原文：**一次零新增即终止**。部分重复 + 部分新增的正常源不受影响
  （fresh 非空照常追加）。若实测出现「重复页夹少量新内容」的怪源，再放宽为
  「连续 2 次零新增才终止」——本期不做，见 §四风险。
- 与现有去重天然共用一次 `known` 计算，无额外开销。

**B. loadMore 失败可恢复**：

- `catch` 不再 `hasNext = false`；改为置失败状态（见 C），`_loadingMore` 复位，
  分页位置（`_page`）不动。
- 连续失败不自动重试（避免弱源风暴），由用户点击 footer 重试触发。

**C. footer 三态化**：

- `PagedController` 增加字段：`final loadMoreState = 0.obs`（0 空闲 / 1 加载中 / 2 失败），
  `reload()` 时复位为 0；`hasNext=false` 即「到底」态（无需新枚举）。
- `LoadMoreFooter` 改为接收控制器状态（或四值枚举参数）：

  | 状态 | 展示 |
  |---|---|
  | 加载中 | 转圈（**仅此时转圈**，空闲不再常驻转圈——观感修正的大头） |
  | 失败 | 「加载失败，点击重试」文字按钮（tap → `loadMore()`） |
  | 到底（hasNext=false 且列表非空） | 一行小灰字「没有更多了」（替代现状的沉默） |
  | 空闲（hasNext=true 未触底） | 留白 |

- 调用点同步：`vod_page.dart` 的 `LoadMoreFooter(hasNext: ...)` 改传控制器；
  该组件同时被其他分页页复用（搜索/收藏/历史若有），改参数签名时全量 grep `LoadMoreFooter(`。

## 二、问题②：分类栏「展开全部分类」底部面板

### 2.1 现状

`vod_page.dart:229-259` `_categoryTabs`：横向 `ListView` + `ChoiceChip`，装在
`_PinnedTabsDelegate`（pinned，高 40，`vod_page.dart:263-291`）内。分类多时只能无脑滑。

### 2.2 方案设计

**A. pinned header 右侧固定小按钮**：

```
_PinnedTabsDelegate(child: Row(
  Expanded(横向 chips ListView),
  SizedBox(width: 36, IconButton( Icons.expand_more / grid_view, _showCategorySheet )),
))
```

- 按钮随 header pinned 常驻，右缘加一层背景渐隐（`ListTileTheme` 无关，用
  `DecoratedBox` + 水平渐变到 scaffold 背景色）避免 chips 从按钮下穿过时重叠脏。
- chips ListView 传 `ScrollController`（问题②的定位滚动要用）。
- 按钮两端（移动/桌面）都显示——桌面分类同样可能很长。

**B. 底部面板**（风格对齐现有 `showFilterSheet`，`filter_panel.dart:136-143` 的
`showModalBottomSheet` 形态：圆角 + 拖拽 handle + 最大高度约束）：

- 内容：该源全部分类的流式 `Wrap` + `ChoiceChip`（含「推荐」tab，与 chips 行同源数据
  `controller.classes`），选中态读 `controller.tabIndex`，点选即
  `controller.switchTab(i)` 并关闭面板。
- 筛选入口不并入本面板（筛选已有独立入口与面板），保持单一职责。

**C. 选中后 chips 定位跟随**：

- 每个chip 包 `GlobalKey`（或按 index 取 context）；
- 面板选完关闭后 `Scrollable.ensureVisible(chipContext, duration: 200ms, alignment: 0.3)`
  ——chips 行自动滚到选中项附近，两入口视觉一致。
- 实现注意：sheet 关闭动画期间调用 ensureVisible 可能拿到已卸载的 context，
  在 `await sheet` 返回后调用即可。

## 三、实施清单

1. [ ] `paged.dart`：重复页零新增判定 → `hasNext=false`（1.3-A）；失败不再判死，改置状态（1.3-B）。
2. [ ] `paged.dart`：新增 `loadMoreState` Rx；`reload()` 复位。
3. [ ] `vod_grid.dart`：`LoadMoreFooter` 三态化（加载中转圈 / 失败重试 / 到底小字 / 空闲留白），
   全量排查其他调用点同步改签名。
4. [ ] `vod_page.dart`：pinned header 加右侧按钮（含右缘渐隐）+ chips ScrollController。
5. [ ] `vod_page.dart`：`_showCategorySheet` 底部面板（风格对齐 `showFilterSheet`），
   选分类 + 关面板 + `Scrollable.ensureVisible` 定位。
6. [ ] 回归：首页/分类/搜索/收藏/历史等全部分页页的触底加载；换源后 chips 与面板数据刷新；
   筛选变化后翻页（filterSelection 参与 fetchPage，终止判定不受影响）。
7. [ ] 质量门：`flutter analyze --no-pub` 0 error；`flutter test --no-pub`（`paged_controller_test.dart`
   补三个用例：重复页终止 / 失败可重试 / 部分重复正常追加）。

## 四、验收标准

- 对「恒回第一页」的脏源分类：触底一次后 footer 显示「没有更多了」，不再反复请求（logcat/日志确认）。
- 对正常源：翻页追加行为与现在一致；触底时才出现转圈，加载完成即消失。
- 断网翻页：footer 显示「加载失败，点击重试」，恢复网络点击后正常续页；已有列表不丢。
- 分类面板：pinned 栏右侧按钮常驻；面板内点选分类后 chips 高亮正确且自动滚到可见位置；
  「推荐」tab 也在面板内可选。

## 五、风险

- 「一次零新增即终止」对「重复页夹新内容」的怪源会提前判到底——概率极低；若实测出现，
  放宽为连续 2 次零新增（配置常量，一行改动）。
- `LoadMoreFooter` 签名变更波及其它分页页——实施时全量 grep，逐个核对状态来源。
- 底部面板与筛选面板同时打开的互斥：`showModalBottomSheet` 自身模态排队，无需额外处理；
  若观感冲突，打开分类面板前关闭已有 sheet（SmartDialog/modal 栈检查）。
