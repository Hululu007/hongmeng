# 首页 / 点播页分类左右滑手势设计

> 状态：已实施 ｜ 最后更新：2026-10-18 ｜ 关联代码：lib/pages/common/category_swipe.dart

## 一、需求

分类 chips 在页面顶部，切分类必须抬手去点。用户习惯把拇指留在屏幕中下部，
要求在这一区域左右滑动即可切分类——交互语义对齐设置页 `TabBarView`：
**手指左滑 = 下一个分类**（当前内容向左离场），右滑 = 上一个。

覆盖范围：首页（推荐流 + 分类浏览）、点播页（含自定义标签页的镜像实例）。
电视 / 搜索 / 详情 / 阅读等页面**不接**——那里没有「分类」这个概念。

## 二、接入位置

| 页面 | 挂载点 | 覆盖区域 |
|---|---|---|
| 首页 `home_page.dart` | `_content` 的 `Expanded` 外层包 `CategorySwipeDetector` | 热播行 + 推荐网格 + 空态/加载态整个内容区 |
| 点播页 `vod_page.dart` | 同上（`_content` 的 `Expanded`） | 网格/文件浏览器行 + 空态 |

**不挂在整页上**：分类 chips 行自己有横滚（`ListView.separated`），挂在页级会
与 chip 横滑抢手势；而头部本来就在拇指够不到的位置，覆盖它没有意义。

## 三、判定规则

```
手指左滑（dx<0 / 甩速<0）→ 下一个
手指右滑（dx>0 / 甩速>0）→ 上一个
```

- **速度优先**：`|velocity| >= 400` 直接判方向（轻扫位移小也算）
- 否则看累计位移：`|dx| >= 56` 才切，避免点按抖动误切
- **到头不循环**：末项左滑 / 首项右滑都是 no-op（从最后一个分类滑回「推荐」
  这种跳转过于突兀）
- 切换走与手点 chip 完全相同的链：首页 `selectCategory`/`backToRecommend`，
  点播页 `switchTab`；切换后把目标 chip `ensureChipVisible` 滚进视野
- **换源/分类骨架期**（classes 为空）：tabs 不足两档，手势自动 no-op

## 四、冲突处理

| 场景 | 行为 | 机制 |
|---|---|---|
| 竖向滚动列表 | 正常滚动，不切分类 | 手势竞技场按方向裁决，竖向拖拽不触发横向 recognizer；已用 `ListView` 组件测试锚定 |
| 「正在热播」横滑行 / 文件浏览器横滚 | 滚该行，不切分类 | 内层 `Scrollable` 在横向先于外层 recognizer 胜出；真机实拍验证 |
| 分类 chips 行横滚 | 滚 chips，不切分类 | 不在 detector 覆盖范围内 |
| 鼠标横拖（Windows） | 不切分类 | `supportedDevices` 只留触摸/笔（不是 `isDesktop` 分支，触屏 Windows 依然可用） |

## 五、实现要点

- `categorySwipeIntent()` / `categorySwipeTargetIndex()` 为纯函数，判据与边界
  全部可单测；`CategorySwipeDetector` 只做累计位移与回调。
- **chips 定位键必须缓存同实例**：`GlobalObjectKey` 的相等性走
  `identical(value)`，渲染端与查询端各自插值出的 String 永不互认 →
  `currentContext` 恒 null、静默不滚动。`CategoryChipsBar.keyOf` 改为
  `putIfAbsent` 缓存（同时修好「全部分类」弹层选完不定位的老问题）。
- 定位调用放到 `addPostFrameCallback`：chips 行随选中态重建，同一帧里目标
  chip 可能还没布局，`currentContext` 为空即静默失败。
- 自动化入口：`home.swipe_next` / `home.swipe_prev`、`vod.swipe_next` /
  `vod.swipe_prev`（特化 tab 走 `vod.custom.<id>.swipe_*`）——真机自动化禁用
  坐标盲点，与手势走同一条切换链。

## 六、验证

- `flutter analyze --no-pub` 零问题
- `test/category_swipe_test.dart`：10 条（方向/阈值/边界/竖向滚动不误触）
- 真机（Redmi K60 Ultra）：
  - 点播页左滑「推荐 → 4K专区」、右滑回「推荐」✓
  - 首页左滑「推荐 → 河马」，连滑「河马 → 七猫」✓
  - 热播行横滑只滚动该行，分类不变 ✓
  - 网格区竖向滚动正常、不切分类 ✓
  - 滑完后选中 chip 自动滚入视野 ✓

## 七、已知边界

- 横屏 UI / TV 形态暂未特殊处理：手势本身可用（触摸设备），但 TV 遥控无
  横向手势，不受影响；桌面鼠标不接。若要给 TV 增加「左右键切分类」，
  属于键位设计，不在本次范围。
