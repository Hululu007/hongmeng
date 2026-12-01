# 「我的」页面重设计（PROFILE-DESIGN）

> 状态：已实施 ｜ 最后更新：2026-09-15 ｜ 关联版本：v0.3.5 ｜ 关联代码：lib/pages/profile/
> 目标：把 profile_page 从「一列普通 ListTile」升级为有品牌感、有层次的高端个人页。
> 硬性诉求：**设置按钮靠底部**；**整组菜单贴着底部导航栏往上排**（底部锚定，不留大片空档）。
> 原型：`docs/ui/PROFILE-PROTOTYPE.html`（亮/暗双主题可切换）。

## 一、竞品参考（主流 App「我的」页怎么做）

| App | 头部 | 快捷区 | 菜单区 | 可借鉴点 |
|---|---|---|---|---|
| 哔哩哔哩 | 渐变 hero + 头像/昵称/数据 | 横向 4 宫格（历史/收藏/缓存/稍后再看） | 分组卡片列表 | 宫格化快捷入口 + 数据展示 |
| 爱奇艺/腾讯视频 | 品牌渐变横幅 + 会员/身份卡 | 图标行 | 分组列表 | hero 渐变定调「高端」 |
| 网易云音乐 | 头像 + 资料卡 + 数据行 | 宫格 | 分组列表 | 数据行（计数）点进二级页 |
| YouTube | 头像行 + 账号切换 | — | 分组设置列表 | 设置走分组列表、克制留白 |
| 抖音 | 全屏头像背景 + 数据三连 | — | 抽屉/列表 | 底部信息密集、视线动线自上而下 |

**共性结论**：① 头部用品牌色渐变/玻璃卡承担「第一眼高级感」；② 高频入口收敛为一排宫格（图标+短标签）；③ 低频管理项走分组列表；④ 版本号等元信息沉底。本设计全部采纳。

## 二、信息架构（v1 → v2）

| 层级 | v1（现状） | v2（本方案） |
|---|---|---|
| Hero | 源信息 ListTile（最顶） | 品牌渐变资料卡：Logo + 应用名 + 版本徽章 + 当前源 chip + **数据三连**（收藏/历史/源） |
| 快捷宫格 | 无（全部平铺列表） | 4 宫格：观看历史 / 离线下载 / 音乐库 / 插件中心 |
| 弹性留白 | —（内容顶对齐，下方空档） | **Spacer**：把菜单组压到底部，紧贴导航栏 |
| 底部菜单组 | 收藏/历史/插件/清缓存/设置混排 | 分组卡「更多」：Py 源管理 → 清理图片缓存（trailing 实时占用）→ **设置（强调行，最底）** |
| 元信息 | 无 | **不沉底重复**：版本号/当前源只由 Hero 卡承载（v0.1.0 徽章 + 源状态行），菜单组之后直接收尾 |

- 收藏/历史/插件从菜单组上移到 hero/宫格（高频优先）；清缓存、Py 源管理、设置沉底（低频优先，且用户习惯**在底部找设置**）。
- 「数据三连」的计数需要 Favorite/History 服务暴露 count，属 **P1 增强**；P0 先做纯入口（无计数），Hero 布局预留位。

## 三、布局结构（底部锚定是关键）

```
SafeArea(bottom: false)
└─ CustomScrollView                  ← 空间不足时可滚，正常时贴底
   └─ SliverFillRemaining(
        hasScrollBody: false,
        child: Column(
          ├─ HeroCard（渐变资料卡）
          ├─ QuickGrid（4 宫格）
          ├─ Spacer()               ← 弹性空档
          ├─ MenuGroup（更多：Py源/清缓存/设置）
          └─ SizedBox(h: 8)         ← 与导航栏的呼吸间距
        ))
```

要点：`SliverFillRemaining(hasScrollBody: false)` 让 Column 先按内容排、剩余空间交给 Spacer——**菜单组自然贴住底部导航栏**，屏幕再高也不留底部空档；小屏内容超高时整页可滚。

## 四、视觉规范（对齐现有体系）

| Token | 值 | 说明 |
|---|---|---|
| 品牌渐变 | `cs.primary → 深化 15%`，135° | **跟随「外观-主体色」动态取色，不锁死影院红**（默认影院红 #E23E2B→#C93322；原型顶部 swatches 可预览六种主题色）。只用于 Hero 卡，全页唯一大面积色块 |
| 背景图适配 | AppBackground 开启时 Hero 切毛玻璃卡（`AppBackground.glassBar` 同款半透明+BackdropFilter），文字/图标切回 `cs.onSurface` 体系 | 毛玻璃分支下不画光斑、不用白字，避免与背景图抢戏；原型「背景图」按钮可预览 |
| 页面底色 | `AppBackground.scaffoldColor` | 透出背景图层，不硬编码 |
| 卡片 | `cs.surfaceContainerLow`，圆角 16，无阴影或 `0 2 8 / .04` | 与 App 卡片语言一致 |
| 宫格图标 | 容器 44×44 圆角 12，`primary.withValues(alpha:.12)` 底 + primary 图标 | M3 tinted container 惯例 |
| Hero 文字 | 白色，标题 17/w700，副文 11.5/w500 @72% 白 | 渐变底上保证对比度 |
| 菜单行高 | 52（设置行 56），图标 20，标题 14 | 保持现 `dense` 体量，不虚胖 |
| 设置行强调 | leading 图标用 primary + 行尾 `chevron`，或加 1px primary 描边卡 | 让「设置」在底部一眼可辨 |
| 亮/暗 | 全部经 `Theme.of(context).colorScheme`（页面已 import material_ui） | **禁止** flutter/material 直取（fork 主题静默回退紫 #6750A4 的坑见 CLAUDE.md） |

## 五、交互细节

| 交互 | 行为 |
|---|---|
| Hero 当前源 chip | 点击 → 源管理（复用现有入口语义） |
| 数据三连 | 收藏→Routes.favorite，历史→Routes.history；P1 接计数后长按可刷新 |
| 清理图片缓存 | 保留现有 FutureBuilder 占用显示 + `confirmAction` 确认 + SmartDialog.showToast 流程，**不换实现** |
| 菜单按压 | ListTile 默认 ripple 即可；宫格加 `InkWell` + scale .98 按压反馈（P1） |
| 背景/玻璃 | Hero 若背景图开启：改用 `AppBackground.glassBar` 同款毛玻璃容器（分支处理，P1） |

## 六、实现要点与坑位

1. 只改 `lib/pages/profile/profile_page.dart`（自绘 hero/宫格/菜单组三个私有 widget），不动 shell、路由、服务。
2. import 必须含 `material_ui/material_ui.dart`；取色一律 `Theme.of(context).colorScheme`。
3. 清理缓存的 `_clearing` 状态与 `confirmAction` 原样保留。
4. 深色主题验证：hero 渐变在暗色下需降低亮度（primary 加 `.withValues(alpha:.85)` 或叠黑色 12%），避免刺眼。
5. 外观适配必须走运行时取色：渐变起止色从 `cs.primary` 派生（`Color.lerp(cs.primary, Colors.black, .15)` 之类），**不硬编码色值**——切主体色/暗色主题/背景图后自动成立。
6. 桌面端（NavigationRail 布局，>900px）同一页面直接复用；hero 卡 `maxWidth` 限 720 居中，防止超宽拉伸（P1）。
7. 计数 P1：FavoriteService/HistoryService 暴露 `count()`（Hive box length），Obx 刷新。

## 七、验收清单

- [ ] 菜单组在默认屏高下**贴住底部导航栏**，设置行是最后一行，页面底部无与 Hero 重复的版本/源文字
- [ ] Hero 渐变、宫格、菜单组三段层次清晰，无多余空卡
- [ ] **切换外观-主体色（≥3 种）、亮/暗主题、开/关背景图**四种组合下均正常：无硬编码色值、无对比度问题、背景图开启时 Hero 呈毛玻璃
- [ ] 清缓存功能（占用显示→确认→toast）行为与 v1 一致
- [ ] `flutter analyze --no-pub` 0 error；真机热重载验证（dev.ps1 reload + shot）

## 八、实施拆步

| 步骤 | 内容 | 规模 |
|---|---|---|
| P0 | 重写 profile_page：Hero 卡（无计数）+ 4 宫格 + Spacer 底部锚定菜单组 | 单文件 ~250 行 |
| P1 | 数据三连接计数；宫格按压动效；背景图开启时 hero 毛玻璃分支；桌面宽屏 hero 限宽 | 小 |
