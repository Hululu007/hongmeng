# VOD-REFRESH-DESIGN — 点播页分类切换局部刷新

> 状态：已实施 ｜ 最后更新：2026-09-15
> 问题：点播页切换分类时整页（分类栏 + 源信息头 + 网格）被骨架屏整体替换，白屏等待后全部重建。
> 预期：顶部分类 chips 行与源信息头保持稳定可见，仅视频卡片网格区域响应刷新。

## 一、问题现象

切分类 → 整个页面瞬间变为全页骨架屏 → 数据回来后整页重建（滚动位置丢失、pinned 分类栏闪烁）。
同类软件（peekpro / 主流点播页）的做法：分类栏常驻，仅卡片网格区域出现加载态。

## 二、现状定位（根因）

### 2.1 loading 响应域过大（主因）

`lib/pages/vod/vod_page.dart:78-81`：

```dart
Widget _content(BuildContext context, BoxConstraints constraints) {
  if (controller.loading.value) {
    return VodSkeletonGrid.fromWidth(constraints.maxWidth);   // ← 整个内容列被替换
  }
  return Stack(... CustomScrollView(pinned 分类栏 + 源信息头 + 网格) ...);
}
```

- `_content` 是「分类栏 + 源头 + 网格」的共同父级，loading 一翻 **三者一起消失**。
- `_PinnedTabsDelegate`（pinned 头）挂在被替换掉的 `CustomScrollView` 内部，自然连带消失。

### 2.2 外层 Obx 订阅了 loading

`vod_page.dart:42-48`：顶层 `Obx` 闭包读了 `controller.loading.value`（防短路注释），loading 翻转
导致 `LayoutBuilder → Row(FilterPanel + content)` 整体重建，侧栏筛选面板也跟着闪。

### 2.3 触发链

`switchTab()`（`vod_controller.dart:97-103`）→ `reload()`（`paged.dart:47`，`loading.value = true`）→ 全页骨架。
`setFilter` / `resetFilters` / 下拉刷新同链路，同一症状。

## 三、Flutter / GetX 相关知识调研

1. **Obx 订阅粒度 = build 闭包中实际读取的 Rx**。收窄响应域的方法是把读 Rx 的表达式
   下沉到最小的子组件里各自 `Obx`，而不是在一个大 Obx 里读多个状态。本页正确形态：
   - 外层 Obx 只读 `error`（错误时整页 ErrorRetry 是合理的）；
   - 分类 chips 的选中态读 `tabIndex`，已有独立 Obx（`vod_page.dart:230`），保留；
   - 网格区域单独 Obx 读 `loading/list`。
2. **CustomScrollView 的 sliver 粒度**：`SliverPersistentHeader(pinned: true)` 的钉住与重建
   归属其自身 element；只要 slivers 列表中该 sliver 的 **位置与类型不变**，其它 sliver 因数据
   变化重建不会卸载它。因此「网格 sliver 单独切换骨架/内容」不影响 pinned 分类栏。
3. **加载态的三种形态对比**（点播页场景）：

   | 形态 | 观感 | 成本 | 适用 |
   |---|---|---|---|
   | A. 网格 sliver 换骨架 | 分类栏常驻，卡片区域整体换骨架 | 最低（本方案） | 首选 |
   | B. 保留旧内容 + 顶部 2px 线性进度 | 最平滑，旧分类内容可滚动浏览 | 中（需缓存每 tab 列表） | 二期增强 |
   | C. 整页骨架（现状） | 白屏感强、状态丢失 | — | 废弃 |

   方案 B 需要按 tab 缓存列表 + 每分类独立刷新态，涉及 `paged.dart` 基座扩展，**本期不做**，
   在 §六 留接口。
4. **滚动位置**：slivers 列表结构不变时 `CustomScrollView` 保留 offset。切分类后数据高度变化，
   若保留 offset 会落在中间位置，与「新分类从头浏览」的预期不符 → 切分类/换筛选成功后应
   `animateTo(0)`（同类软件行为）。注意放在数据回来之后执行，否则 `CustomScrollView` 尚未
   重建、回顶会被新的内容高度打断。

## 四、方案设计（方案 A）

### 4.1 结构调整

```
Obx(只读 error)                          ← 外层只管错误分支
 └ LayoutBuilder / FilterPanel 侧栏       ← 不再受 loading 影响
    └ Stack
       └ CustomScrollView
          ├ SliverPersistentHeader(pinned) 分类 chips     ← 永不因 loading 消失
          ├ SliverToBoxAdapter 源信息头                    ← 只读 list.length（计数文案）
          ├ Obx( 读 loading ) → loading ? _VodGridSkeletonSliver : VodGridSliver(list)
          └ LoadMoreFooter
```

- 删除 `_content` 顶部的整页 `if (loading) return VodSkeletonGrid` 分支（vod_page.dart:79-81）。
- 骨架下沉为网格 sliver 位上的一个 `Obx`：loading 时渲染 `VodSkeletonGrid` 对应的 sliver 形态
  （用 `SliverToBoxAdapter(child: VodSkeletonGrid.fromWidth(...))` 包一层即可，无需新组件）。
- 源信息头的 `controller.loading.value` 读取（vod_page.dart:119）改为仅在自身小 Obx 内读，
  文案「正在加载…」保留——它只影响一行小字，不产生结构跳动。

### 4.2 切分类回顶

`switchTab` / `setFilter` 成功后（reload 完成回调里）触发滚动回顶。实现建议：
`VodController` 暴露 `scrollResetSignal`（自增 int 的 Rx）或直接回调注入；
`VodPage` 持有 `_scrollController`，监听信号后 `_scrollController.animateTo(0)`。
避免 controller 反向依赖 ScrollController（分层不破）。

### 4.3 下拉刷新语义保留

`RefreshIndicator.onRefresh: controller.reload` 不变——下拉刷新换骨架可接受（用户主动全量刷新），
但方案 A 下它同样只换网格区，分类栏不消失，体验一致变好。

## 五、实施清单

1. [ ] `vod_page.dart`：删 `_content` 顶部整页骨架分支；网格 sliver 位改为 `Obx` 局部 loading；
   外层 Obx 不再读 `loading`（错误分支保留读 error）。
2. [ ] `vod_page.dart`：`_sourceHeader` 的 loading 文案改局部 Obx（或接受随网格一起重建，二选一，
   推荐前者）。
3. [ ] 切分类/筛选成功后回顶：controller 信号 + 页面监听 `animateTo(0)`。
4. [ ] 回归：首屏加载（应为骨架）、切换源（`_onSiteChanged` → 整页重来，骨架合理）、
   错误重试、下拉刷新、无限滚动 `LoadMoreFooter` 不受影响。
5. [ ] 质量门：`flutter analyze --no-pub` 0 error；现有测试无回归。

## 六、验收标准

- 切换任意分类：分类 chips 行与源信息头**始终可见无闪烁**，仅网格区域出现骨架屏。
- 切换完成后列表从顶部开始展示。
- 桌面侧栏筛选面板在切分类/切筛选时不再重建闪烁。
- 滚动加载更多（footer 转圈）与回顶按钮行为不变。

## 七、风险

- `_PinnedTabsDelegate.shouldRebuild` 恒 true（vod_page.dart:290），重建频繁但便宜；
  本方案不改动它，若后续做 chips 性能优化另立任务。
- 骨架 sliver 与内容 sliver 高度差大时切换会有一帧跳动，属预期（方案 B 可消除）。
