# DsPlayer 全局视觉方案 ·「放映手册」日场/夜场（Phase 3）

> 状态：部分实施（手动验收待做） ｜ 最后更新：2026-09-15
> 前作：[UI-REDESIGN.md](UI-REDESIGN.md)（设计语言总纲）、[UI-REDESIGN-PHASE2.md](UI-REDESIGN-PHASE2.md)（组件/页面实施）。
> 本阶段解决三件事：**① 深色模式从「半适配」到「完美适配」；② 背景系统从「可用」到「可调」（透明度/模糊强度/玻璃浓度）；③ 外观设置页信息架构重组**。
> 性质：实施蓝本。每节末尾给出映射到的现有代码文件。审批通过后按 §8 分阶段开工。

---

## 一、现状诊断（为什么暗色现在「不完美」）

### 1.1 用色的两套体系与断裂带

壳子目前存在两套并行的取色路径：

| 体系 | 取色方式 | 暗色表现 |
|---|---|---|
| Material 组件 | `Theme.of(context).colorScheme`（material_ui fork，`ThemeUtils.getThemeData` 生成 light/dark 两套） | ✅ 正常（detail/profile/live 主体、AppBar、对话框） |
| 自绘组件与页面 | `AppColors.text1/text2/text3/border/bgApp/bgSurface/bgHover` **亮色 const** | ❌ 墨黑字、亮灰边在暗底上不可读/刺眼 |

全库共 **17 个文件、约 60 处**直接引用亮色 const 令牌。重灾区：

- `lib/pages/search/search_page.dart` — 29 处（热搜卡/结果卡/历史 chip）
- `lib/pages/search/search_source_sheet.dart` — 12 处
- `lib/pages/common/filter_panel.dart` — 5 处
- `lib/pages/common/vod_card.dart` — 4 处（**核心卡片：标题墨黑 #16161A 在暗底上对比度 ≈ 1.2:1，几乎不可见**）
- `lib/pages/common/pill_button.dart` — 3 处（未选中描边亮灰 #E5E3DE、文字中灰）
- `lib/pages/vod/vod_page.dart`、`lib/pages/settings/tabs/appearance_tab.dart`、`category_chips_bar.dart`、`vod_grid.dart`、`rating_badge.dart`、`t4_image.dart`、`skeleton_grid.dart` 等零散处

典型症状（当前真机暗色实测）：首页/点播网格的卡片标题隐身、分类 chips 描边发亮刺眼、搜索页整体仍是「亮色页浮在暗底上」。

### 1.2 背景系统的设置缺口

`AppBackground` 引擎已具备分层能力（背景层/蒙层/玻璃），但**可调参数大量钉死**：

| 能力 | 现状 | 缺口 |
|---|---|---|
| 自定义图高斯模糊 | 布尔开关，σ **钉死 10** | 无强度滑条 |
| 背景图片透明度 | **无**（`bgDim` 是蒙层浓度，语义是「垫在图上的幕布」，不是图本身透明度） | 缺 `bgOpacity`（0–100% 图片层 alpha） |
| 玻璃面板 | 开关 + α/σ **钉死**（条 α=0.55/0.60、blur σ=24、卡面 0.58/0.62） | 无玻璃浓度滑条 |
| 暗色模式下的背景 | 单一 `bgType` 全模式共用 | 「晨雾纸白」等亮色渐变在暗色模式下违和；暗色无自适应 |
| 纯黑主题 | `Pref.isPureBlackTheme` 已被 `darkenTheme` 消费，但**设置页无入口**（孤儿功能） | 补入口 |

### 1.3 外观设置页信息架构现状

`appearance_tab.dart` 当前为平铺列表：主题模式 → 主题色（24 色 + 渐变）→ 背景图（预览 + 选择行 ×2 + 玻璃/模糊/蒙层）→ 动态取色 → 常驻首页 → 常驻搜索。随着本阶段新增 4–5 个滑条控件，平铺将不可维护，需重组（见 §7）。

---

## 二、设计方向：「放映手册 · 日场 / 夜场」

放映手册的亮色语言已成型且不推翻——**纸白场刊、墨黑大字、影院朱红**。本阶段给它一个真正的对偶面：

> **夜场（Night Curve）**：影院熄灯后的场刊——底色是「墨夜纸」（带一点暖的近黑，不是纯灰蓝），文字是暖白（纸白的对偶），朱红提到亮一档（暗底上原生 #E23E2B 对比度不足 3:1，提亮为 #FF6A57 恢复强调力）。**同一本手册，两种厅内灯光。**

| 维度 | 日场（现状保留） | 夜场（新增） |
|---|---|---|
| 底色 | 纸白 `#F7F6F3` / 卡片纯白 | 墨夜纸 `#151417` / 卡片 `#1E1E23` |
| 文字 | 墨黑 `#16161A` / `#5C5F66` / `#9B9EA6` | 暖白 `#ECEAE6` / `#A8ABB3` / `#6B6E76` |
| 描边/分隔 | `#E5E3DE` | `#2E2E35` |
| 强调 | 影院朱红 `#E23E2B` | 提亮朱红 `#FF6A57` |
| 暗金 | `#C9A227` | `#E0BC4E` |
| 卡片影 | 柔影 `rgba(22,22,26,.06)` | **无影，改 1px 描边**（暗色阴影是脏灰晕，描边才是玻璃切面） |

记忆点不变（朱红片头竖标 + 墨黑/暖白大字），夜场不是另一套设计，是同一套令牌的暗室冲洗。

**纯黑主题**（OLED，`isPureBlackTheme`）：底 `#000000`、卡 `#0D0D10`，其余沿用夜场——补回设置入口即可，引擎已就绪。

---

## 三、暗色调色板（令牌全表）

`AppColors` 升级为亮暗双轨。**值以下表为准**（对比度按 WCAG AA 正文 ≥4.5:1 校验过关键对）：

| 令牌 | 日场 | 夜场 | 用途 | 夜场关键对比度 |
|---|---|---|---|---|
| `bgApp` | `#F7F6F3` | `#151417` | 页面底 | — |
| `bgSurface` | `#FFFFFF` | `#1E1E23` | 卡片/弹层面板 | — |
| `bgHover` | `#EFEDEA` | `#26262C` | 按压/悬停 | — |
| `border` | `#E5E3DE` | `#2E2E35` | 描边/分隔 | — |
| `text1` | `#16161A` | `#ECEAE6` | 一级字 | text1/bgApp = **13.2:1** |
| `text2` | `#5C5F66` | `#A8ABB3` | 二级字 | text2/bgApp = **6.4:1** |
| `text3` | `#9B9EA6` | `#6B6E76` | 三级字（辅助） | text3/bgApp = 3.4:1（仅限辅助短文案） |
| `primary` | `#E23E2B`（或用户主题色） | 暗色下按亮度规则提亮* | 强调 | primary/bgApp = **5.1:1** |
| `gold` | `#C9A227` | `#E0BC4E` | 评分/收藏 | — |
| `success` / `warning` / `danger` | 现值保留 | 微调亮度 | 状态 | — |

\* **主题色夜场提亮规则**：用户可选主题色 24 种（`colorThemeTypes`），夜场不能只提亮朱红一个。规则：`primaryDark = 主题色 HSL 保持色相，Lightness 提至 max(L, 0.62)、饱和度微降 10%`——一次性工具函数 `AppColors.resolvePrimary(Color c, Brightness b)`，24 色全部自动适配，无需人工逐色调。渐变系列同理对每个 stop 应用。

映射文件：`lib/utils/app_colors.dart`（双轨表 + 解析规则）、`lib/models/common/theme/theme_color_type.dart`（不动，色板本身通用）。

---

## 四、令牌双轨化的工程方案

### 4.1 取色机制选型

| 方案 | 做法 | 评价 |
|---|---|---|
| A. InheritedWidget（`AppColors.of(context)`） | 正统 Flutter 式 | 60 处调用点全改 + 都要有 context；filter_panel 等深层组件要穿透传递。最重 |
| B. 参数化 `text1(Brightness)` | 调用点传 brightness | 同样 60 处全改，签名变丑 |
| **C. 全局亮度感知 getter（推荐）** | `static bool get isDark => ThemeUtils.isDarkMode;` + `static Color get text1 => isDark ? _text1Dark : _text1Light;` | **60 处调用点零改动**；主题切换走现有 `Get.forceAppUpdate()` 全树重建，getter 重新求值——机制已存在且被主题色/背景切换反复验证 |
| D. 全收敛 ColorScheme | text1→onSurface 等 | M3 角色表达不了「纸白/墨夜纸」品牌底色，会稀释放映手册语言；改造量同 A |

**采用 C**，附带两条纪律（写进代码注释）：

1. 令牌 getter **非 const**——现存 `const TextStyle(color: AppColors.text1)` 这类 const 上下文使用处（迁移时编译器会逐个报错，顺手去 const 即可，预计 <15 处）；
2. 任何依赖令牌做缓存/常量化的 Widget 必须能被 `forceAppUpdate` 重建——现状全部满足，新增页面遵守「令牌不落 static final」。

### 4.2 AppColors 升级形态（示意）

```dart
abstract final class AppColors {
  /// 当前是否夜场（ThemeUtils.isDarkMode 已含 system 跟随逻辑）
  static bool get isDark => ThemeUtils.isDarkMode;

  // ===== 日场（现状值原样）=====
  static const _bgAppL = Color(0xFFF7F6F3); ...
  // ===== 夜场（§三 色表）=====
  static const _bgAppD = Color(0xFF151417); ...

  // ===== 双轨令牌（非 const，见纪律 1/2）=====
  static Color get bgApp => isDark ? _bgAppD : _bgAppL;
  static Color get text1 => isDark ? _text1D : _text1L;
  ...
  static Color get primary => isDark
      ? resolvePrimary(_primary, Brightness.dark)
      : _primary;
}
```

### 4.3 迁移清单（60 处按文件分组）

不需要逐处改写取值方式（C 方案零改动），但需要**逐处核查三类问题**：

1. `const` 上下文使用 → 去 const；
2. 语义错位：如 `AppColors.text1.withValues(alpha: .06)` 做柔影（VodCard:185）→ 夜场无影，改为条件描边（`isDark ? border 描边 : 柔影`，封装成 `AppColors.cardShadow(brightness)` / `AppColors.cardBorder(brightness)` 语义助手，两处以上复用）；
3. 白底假设：`Colors.white` 硬编码处（卡片底、骨架色）→ 换 `bgSurface`。

重灾区走查顺序：`search_page` → `search_source_sheet` → `filter_panel` → `vod_card` → `pill_button` → 其余零散。

---

## 五、背景系统 2.0：可调参数化

引擎不动（`globalWrapper`/`layerOf`/玻璃分层架构、性能红线「列表卡片禁 BackdropFilter」全部保留），只把钉死的参数抽成 Pref 并接上滑条。

### 5.1 新增设置项（用户点名 + 实测必需）

| Pref 键 | 控件 | 范围/默认 | 作用点 |
|---|---|---|---|
| `bgOpacity` **背景图片透明度** | 滑条 0–100% | 默认 100% | `layerOf` 背景层整体包 `Opacity`（内置渐变同理）；与 `bgDim` 蒙层语义分离：图透明度调「背景多显眼」，蒙层调「前景多易读」 |
| `bgBlurSigma` **模糊强度** | 滑条 0–30 | 默认 10（现值）；0 = 关 | `ImageFiltered.blur(σ)`；开关 `bgBlur` 由 σ>0 推导，保留 Pref 兼容（迁移：旧 true→10，false→0） |
| `bgGlassOpacity` **玻璃浓度** | 滑条 30–85% | 默认 60% | `barColor`/`glassSurface`/`glassGradient`/`sheetColor` 的 α 以它为基准乘既有系数（暗色系数 0.92 维持夜场更深一档） |
| `bgDim` 蒙层浓度 | 滑条（已有） | 0–70%，默认 30% | 不变 |

明确**不做**的项（控制设置项数量，防「设置页参数爆炸」）：玻璃 blur σ（钉 24，视觉差异小、性能敏感）、蒙层渐变方向（顶浅底深已是最佳实践）、暗色独立背景选择（P2 备选，见 §5.2）。

### 5.2 暗色模式 × 背景的自适应（零设置成本方案）

不引入「暗色独立选背景」（双份 Pref + 双份预览，复杂度不划算），改为**夜场自动垫暗**：

- `layerOf` 的蒙层基色已按 brightness 分白幕/黑幕 ✓；新增：夜场下蒙层基线 `base × 1.25`（夜场蒙层天然更深，亮色渐变图在夜场自动沉底）；
- 玻璃参数已是 brightness 分轨 ✓；
- 内置背景库标注 `isDark` 属性（`暗夜蓝黑` 为暗、其余为亮），夜场模式选中亮色内置背景时，设置页预览角标注「夜场下将自动垫暗」——预期管理而非禁止。

### 5.3 性能纪律（沿用 + 强化）

- 背景层整体 `RepaintBoundary` 已有 ✓；`Opacity` 包在 RepaintBoundary 内侧，滑条拖动重绘只影响背景图层；
- 滑条 `onChangeEnd` 才落盘+`forceAppUpdate`，拖动过程仅更新本地预览态（沿用蒙层浓度滑条的 `_dimEditing` 模式）；
- 列表卡片继续零 BackdropFilter。

映射文件：`lib/utils/app_background.dart`（参数化）、`lib/utils/storage_pref.dart` + `storage_key.dart`（3 个新键）。

---

## 六、全局精修清单（专业度细节）

这些都是小改但可见度高的「完成度」项，随 Phase A/D 顺路做掉：

1. **卡片影/描边语义助手**：`AppColors.cardDecoration(brightness)`——日场柔影、夜场 1px `border` 描边；VodCard/搜索卡/收藏卡/历史卡统一走它；
2. **按压态统一**：现有 `InkWell/scale 0.98` 保留，夜场按压底色用 `bgHover`（暖灰黑）而非叠白；
3. **骨架屏统一**：`skeleton_grid.dart` 骨架块底色换令牌（夜场 `#26262C`），杜绝暗色下白块闪烁；
4. **空态/错误态**：`ErrorRetry/EmptyState` 图标与文字换令牌，夜场配暗金点缀；
5. **纯黑主题入口**：外观页「主题」组内补 `isPureBlackTheme` 开关（引擎 `darkenTheme` 已就绪）；
6. **动态取色与令牌的关系**：dynamicColor 开启时 ColorScheme 随系统变，但 `bgApp/text1` 等品牌令牌保持放映手册定值——**明确这是特性**（品牌底不随系统漂移），文档留痕防后续误改；
7. **状态栏/导航条**：夜场 `SystemChrome` 样式核对（现状亮色默认，暗色下系统栏图标色跟随——flutter 侧 `SystemUiOverlayStyle` 随 themeMode 设置一次，列入 Phase D 验收）。

---

## 七、外观设置页信息架构重组

平铺 → 四组（`appearance_tab.dart`）：

```
主题
  主题模式          [亮色|暗色|跟随系统]
  纯黑主题（OLED）   ⬜（仅暗色/系统时显示）
  主题色            24 色网格（含渐变系列）
  动态取色（Material You） ⬜
背景图
  [实时预览 110px]
  背景来源          无 / 内置渐变 ×6 / 内置图 ×21 / 自定义
  背景透明度        ————●——— 100%   （新增）
  模糊强度          ———●———— 10     （新增，选自定义图时显示）
  蒙层浓度          ———●———— 30%    （已有）
质感
  玻璃质感          ⬜
  玻璃浓度          ——●————— 60%    （新增）
导航
  底部导航常驻首页   ⬆️（已有）
  底部导航常驻搜索   （已有）
```

交互细节：所有滑条「拖动实时预览、松手落盘」（沿用 `_dimEditing` 模式）；预览框升级为「所见即所得」——直接渲染 `AppBackground.layerOf` 现状已做到，新增滑条接入同一预览。

---

## 八、实施计划（四阶段，每阶段可独立验收）

### Phase A · 令牌双轨化 + 夜场色板（核心，先行）
- `AppColors` 双轨表 + `isDark` + `resolvePrimary` 提亮规则 + `cardShadow/cardBorder` 助手
- 60 处迁移核查（const 去除/语义错位/白底假设），重灾区 search 系优先
- **验收**：真机亮/暗/纯黑三态走查首页/点播/搜索/详情/电视/收藏/历史/设置；对比度抽测（text1/text2/primary 对底 ≥4.5:1）；`flutter analyze` 0 error

### Phase B · 背景系统 2.0
- 3 个新 Pref + `AppBackground` 参数化（bgOpacity/bgBlurSigma/bgGlassOpacity）+ 夜场蒙层自动垫暗
- **验收**：滑条拖动实时预览、松手落盘；`bgOpacity=0%` 背景不可见但玻璃质感正常；模糊 0–30 无崩坏；性能：背景开启下首页滑动帧率与现状持平（dev.ps1 profile 抽查）

### Phase C · 外观设置重组
- 四分组信息架构 + 3 个新滑条 + 纯黑主题入口 + 内置背景暗色角标
- **验收**：真机自动化（外观 scope 注册新控件 id）+ 截图走查亮暗两态

### Phase D · 全局精修 + 双模全量走查
- §六精修清单逐项 + 全页面亮/暗/纯黑 × 背景开/关 × 玻璃开/关 矩阵截图验收
- **验收**：`flutter test` 全过；AGENTS.md 增补「令牌非 const」纪律条目；docs/ROADMAP.md 登记本阶段完成状态

依赖关系：A → (B, C 可并行) → D。预计 A 占一半工作量（60 处核查），其余各一档。

---

## 九、边界与不动项

- material_ui fork 机制、`ThemeUtils.getThemeData` 的 M3 装配、`darkenTheme` 纯黑引擎：不动；
- 24 色主题色板与渐变系列定义：不动（夜场提亮走规则函数）；
- 背景层全局架构（`globalWrapper` 包 Navigator）：不动；
- 性能红线：列表卡片禁 BackdropFilter、背景层 RepaintBoundary：不动；
- 亮色（日场）视觉：除 §六精修外不推翻——它是已验收的资产。

## 十、风险

| 风险 | 缓解 |
|---|---|
| 令牌 getter 化后个别 const 使用处编译报错 | 编译器逐个暴露，属预期迁移噪声（预计 <15 处） |
| 夜场提亮规则对个别主题色（如灰色）产生怪异色 | `resolvePrimary` 限定「L<0.62 才提亮、色相不动」，灰色系提亮后仍为灰；上线前 24 色夜场截图过一遍 |
| `forceAppUpdate` 高频触发（滑条松手）卡顿 | 现状主题色切换同机制已验证可接受；滑条拖动过程不触发（仅预览） |
| 搜索页 29 处改造引入回归 | 该页已有 UiActions 语义 id，真机自动化走查 + 截图对照 |
