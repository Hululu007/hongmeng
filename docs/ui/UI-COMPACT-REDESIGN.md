# DsPlayer UI 紧凑化整改计划（Phase 4 · Density）

> 状态：已实施 ｜ 最后更新：2026-09-15 ｜ 关联版本：v0.3.7 ｜ 关联代码：lib/common/density.dart
> 前作：[UI-REDESIGN.md](UI-REDESIGN.md)（设计语言总纲）、[UI-REDESIGN-PHASE2.md](UI-REDESIGN-PHASE2.md)（组件/页面实施）、[UI-REDESIGN-PHASE3.md](UI-REDESIGN-PHASE3.md)（日场/夜场配色）。
> 本阶段目标：**全局信息密度收紧**——字号、控件尺寸、间距全面小型化，向"每屏多看一排内容"的紧凑型影视 App 对齐。只动**密度**，不动 Phase 3 定稿的「放映手册」配色语言。
> 性质：实施蓝本。每节末尾给出映射文件，审批后按 §7 分阶段开工。

---

## 一、结论先行：可行，且改造成本比想象低

**判断：完全可行。** 三个理由：

1. **管线已就位**：全局缩放管线（`Pref.uiScale` / `ScaledWidgetsFlutterBinding` + `Pref.defaultTextScale`，`lib/main.dart:475-499`）已经存在，只是没有设置入口。做"整体紧凑"不需要新引擎，把默认密度基线收紧 + 复用这套管线即可。
2. **改动面集中**：尺寸散落虽多（fontSize ~620 处），但**收口点集中**——主题全在 `lib/utils/theme_utils.dart` 一个文件，共享组件全在 `lib/pages/common/`，改 20 个文件就能覆盖 80% 的视觉密度。
3. **业内有成熟对标**：Material 3 官方支持密度档位（`VisualDensity.compact`），B 站/网易云/Jellyfin 的移动端都是"紧凑网格 + 小控件"范式，该方向经过大规模验证，不是激进实验。

**对标参考**（同类影视/媒体 App 的典型密度做法）：

| 对标对象 | 密度特征 | DsPlayer 可借鉴点 |
|---|---|---|
| Bilibili 移动端 | 海报网格间距 8、卡片标题 12px、分类 chip 高 ~28 | 网格间距、chip 尺寸 |
| 网易云音乐 | 列表行高 48-54、页头压缩、板块标题 14-15 | ListTile 收紧、板块标题降级 |
| Material 3 compact | `VisualDensity.compact`（-2,-2）按钮 40→32、dense ListTile 56→40 | 全局 ThemeData 密度基线 |
| Jellyfin / Netflix 桌面 | 侧栏窄化、顶栏 48、卡片间隙 8-12 | 桌面 Rail、顶栏高度 |
| 腾讯视频/爱奇艺详情页 | 头部信息区单屏内折叠、tag 胶囊 10-11px | 详情页头部已是紧凑方向，继续收 |

---

## 二、现状诊断：为什么"看起来松"

### 2.1 根因：全局密度基线缺位

`ThemeUtils.getThemeData`（`lib/utils/theme_utils.dart:61-176`）里**没有** textTheme 字号体系、InputDecorationTheme、ChipTheme、ListTileTheme 密度、ButtonStyle 最小尺寸——紧凑性全靠各页面就地手写。后果是三个：

- **620 处 fontSize 硬编码**（22 种取值，13/12/11/14/15 占绝对多数，另有 9.5/10.5/11.5/12.5/13.5 这类逐像素手调的碎档）；
- **密度常量收敛（`lib/common/density.dart`）**：早期 `Style.buttonStyle / topBarHeight / cardSpace / safeSpace` 死常量已删、在用常量迁入 `density.dart`，收缩基线名存实亡问题已根治；
- **紧凑手段零散**：约 25 处各自为政的 `VisualDensity`（`(-4,-2)` / `(-3,-2)` / `compact` 混用）+ 逐个手写 `dense: true`，没有单一开关。

### 2.2 同类控件尺寸不统一（实测盘点）

| # | 不一致点 | 现状 | 出处 |
|---|---|---|---|
| 1 | 分类 chips 行高 | 首页 **40** vs 点播页 **30** | home_page.dart:227 vs category_chips_bar.dart:22 |
| 2 | VodCard 标题字号 | grid **12** / compact **13** / list **14** / text **13.5** 四套 | vod_card.dart:120/282/550/618 |
| 3 | AppBar 动作图标 | vod/history **20** vs search/site_picker **22** | vod_page.dart:296 vs search_page.dart:155 |
| 4 | 弹层圆角 | **20**（site/筛选/选集/parser）vs **12**（push/播放器三件套）两套并存；全局 BottomSheetTheme 的 18 无人使用 | app_sheet.dart:72 等 |
| 5 | 弹层高度因子 | 0.42 / 0.5 / 0.6 / 0.65 / 0.7 / 0.75 六档 | 各 sheet |
| 6 | 搜索框 padding | (16,12) / (14,12) / (12,11) 三套，圆角 24 vs 12 | search_page.dart:116 vs site_picker_sheet.dart:299 vs push_sheet.dart:87 |
| 7 | 角标同义不同形 | 历史页 EP 角标（圆角 8）vs 封面 CoverBadge（圆角 20） | history_page.dart:147 vs vod_card.dart:682 |
| 8 | 板块标题 | SectionHeader **22px w800**（全 app 最大字）vs 搜索页"热搜" 20px bold | section_header.dart:32 vs search_page.dart:300 |
| 9 | 列表行分隔 | 6 / 8 / 10 三档混用 | history vs downloads 等 |
| 10 | 超小字号 | 音乐曲库出现 8/9/10 三档，低于可读下限 | music_library_page.dart:184-208 |

### 2.3 主要松散页面量化（现状 → 问题）

| 页面 | 松散点 | 现值 |
|---|---|---|
| 首页 | 分类栏行高 40；板块标题 22px；热播卡宽 132 | 偏大 |
| 搜索页 | 搜索框胶囊高 ≈44+；热搜标题 20px；AppBar 图标 22 | 偏大 |
| 点播页 | 顶栏已是紧凑实现（good），但分类栏 30 仍可再收 | 中等 |
| 详情页 | 头部已压过一轮（84×120 封面、11.5px 简介基本到位），tag 胶囊可再收 | 较好 |
| 设置页 | ListTile 全部手写 `dense:true`，未全局化，行高仍 48 | 中等 |
| 弹层 | 圆角/高度因子/标题字号三套体系 | 混乱 |

---

## 三、设计规范：DsPlayer 密度令牌（DsDensity）

### 3.1 设计原则

1. **token 收敛**：新建统一尺寸令牌，全库只允许用档位值，禁止 5/7/9/21 这类碎档（现库里奇数碎档 60+ 处）。
2. **触摸热区不牺牲**：控件视觉尺寸收紧，但移动端可点元素保留 `MaterialTapTargetSize` 兜底命中区（视觉 24-28px 的 chip/按钮，实际命中区 ≥40px）——收紧的是"看起来"，不是"按得着"。
3. **可读性下限**：正文最小 11px，角标/计数最小 10px（现音乐曲库 8/9px 一并拉回下限）。
4. **平台分级**：移动端收一档（保触摸），桌面端可再收半档（鼠标精度高）。断点沿用现有 >600 / >900 / ≥1100。
5. **不动的东西**：Phase 3 配色令牌、播放器内核控制条（`plugin/mpv_kernel/`，独立体系另行评估）、阅读器字号体系（用户可调，另有设计）。

### 3.2 密度令牌全表

落地为 `lib/common/density.dart`（新文件，`Style` 死常量迁移合并进来看 §4-P0）：

**字号阶梯**（全库仅允许这 6 档，消灭 9.5/10.5/11.5/12.5/13.5/20/22 碎档）：

| Token | 值 | 用途 | 替代的现状值 |
|---|---|---|---|
| `fsBadge` | 10 | 角标、计数、时长 | 8/9/10/10.5 |
| `fsCaption` | 11 | 卡片副标题、辅助文字 | 11/11.5 |
| `fsBody` | 12 | 卡片标题、chip、次要正文 | 12/12.5/13/13.5 |
| `fsTitle` | 13 | 列表标题、输入框、设置行 | 13/14 |
| `fsHead` | 15 | 页面 AppBar 标题、弹层标题、板块标题 | 15/16/20/22 |
| `fsDialog` | 17 | 对话框标题（唯一大字位） | 18 |

**间距阶梯**（2/4/6/8/12/16 六档，消灭 3/5/10/14）：

| Token | 值 | 用途 |
|---|---|---|
| `sp1` | 2 | 图文微间距 |
| `sp2` | 4 | 行内元素间距、网格纵距 |
| `sp3` | 6 | 网格横距、组间距 |
| `sp4` | 8 | 卡片内 padding、列表分隔 |
| `sp5` | 12 | 页面横向 padding、区块间距 |
| `sp6` | 16 | 弹层横向 padding、页头 |

**圆角阶梯**（4/6/8/12 + 胶囊 999，消灭 7/9/14/18/20/21/22）：

| Token | 值 | 用途 | 替代现状 |
|---|---|---|---|
| `r1` | 4 | 角标、小徽标 | 3/4/5 |
| `r2` | 6 | tag 胶囊、小按钮、缩略图 | 6/7 |
| `r3` | 8 | 卡片封面、输入框、弹层（统一） | 9/10/12/14 |
| `r4` | 12 | 大面板、对话框 | 12/14 |
| `rCapsule` | 999 | 胶囊 chips、CoverBadge | 20/22/24 |

**图标阶梯**（14/16/18/20 四档）：

| Token | 值 | 用途 |
|---|---|---|
| `ic1` | 14 | 角标内图标、行内小图标 |
| `ic2` | 16 | chip 展开钮、列表行图标 |
| `ic3` | 18 | 按钮图标、AppBar 动作钮（统一，消灭 20/22 分裂） |
| `ic4` | 20 | 空态/装饰图标 |

**控件高度基准**：

| 控件 | 现状 | 目标 | 依据 |
|---|---|---|---|
| 分类 chips 行 | 30/40 两套 | **28**（全端统一） | B 站 chip 行 ~28 |
| chip 本体 | ~24-26 | 高 24、padding h8、字号 12 | M3 compact chip |
| PillButton | ≈23 | 高 22、padding h8 | 保持 |
| AppBar | M3 默认 56 | **toolbarHeight 44** | 紧凑顶栏业内主流 44-48 |
| 底部 NavigationBar | 60 | **54**、icon 22 | 网易云底栏 ~54 |
| ListTile | 56（dense 48） | **dense + compact → 40** | M3 dense 再压 |
| 输入框 | ≈44+ | 高 34-36（isDense，contentPadding v8）、字号 13 | 搜索框降高 |
| FilledButton/TextButton | M3 默认 40 | 最小高 32、padding h12、shrinkWrap | M3 compact 按钮 |
| 图标按钮 | 48 触摸扩展 | icon 18 + constraints 28×28（现 vod_page 已此做法，推广全局） | vod_page.dart:296 |
| 弹层圆角 | 20/12 两套 | **统一 12** | 紧凑体系 |
| 弹层高度因子 | 六档 | 收敛三档：0.5 / 0.65 / 0.8 | |
| 选集格 | aspect 3.4、间距 5 | aspect 3.8、间距 4、字号 11 保持 | 单屏多两行 |
| 网格间距 | 纵 6 / 横 8 / padding 8 | 纵 4 / 横 6 / padding 6 | B 站网格 |
| 网格列数阈值 | >900 宽/190 | >900 宽/**170**（clamp 4,10） | 同屏多一列 |
| 海报圆角 | 14 | **10** | 紧凑更利落 |
| 板块标题 | 22 w800 + 6×22 竖标 | **15 w700**、竖标 4×16、padding (2,10,2,8) | 最大单点收益 |
| 桌面状态栏 | 26 | 24（可不动） | 已够紧 |
| Rail | 200 extended | 180 | 桌面收半档 |

---

## 四、实施阶段

### P0 · 令牌落地 + 全局主题收紧（1 个文件新增 + 1 个文件重写，收益最大）

| 文件 | 动作 |
|---|---|
| `lib/common/density.dart`（新增） | §3.2 全部令牌。`Style` 中被引用的 `bottomSheetRadius/aspectRatio16x9/placeHolder` 迁入或保留，死常量（buttonStyle/topBarHeight/cardSpace/safeSpace/imgRadius/dialogFixedConstraints）删除 |
| `lib/utils/theme_utils.dart` | ThemeData 增补：`visualDensity: VisualDensity.compact`；`AppBarTheme.toolbarHeight: 44`、titleTextStyle 15；`NavigationBarThemeData(height: 54)`；`ListTileThemeData(dense: true, visualDensity: compact, contentPadding: h12)`；`InputDecorationTheme(isDense: true, contentPadding: (12,8), hintStyle 13)`；`ChipThemeData(labelPadding h8, labelStyle 12, visualDensity compact)`；`FilledButton/TextButton/OutlinedButton` minimumSize (0,32) + tapTargetSize 按平台（移动 padded / 桌面 shrinkWrap）；`DialogTheme` 标题 17；`IconButtonTheme` iconSize 18 |

⚠ P0 是全局生效的改动，**改完必须全页面截图巡检**（验收见 §8）。`VisualDensity.compact` 全局生效后，现库里 25 处局部 VisualDensity 逐一删除（负负得正风险：局部 -4 在全局 -2 上会双重收紧）。

### P1 · 共享组件（pages/common，一处改全 app 受益）

| 文件 | 关键改动 |
|---|---|
| `vod_card.dart` | 标题统一 fsBody(12)（消灭四套）；封面圆角 r3；CoverBadge padding (4,1.5)→fsBadge；compact/list/text 四种布局间距按 token |
| `vod_grid.dart` | 间距 4/6、padding 6、列数阈值 190→170、kCardTextExtent 26→24 |
| `category_chips_bar.dart` | 行高默认 28（删 home 的 40 覆写）、chip 24 高、展开钮 28×28/icon16 |
| `section_header.dart` | 标题 22→15 w700、竖标 6×22→4×16（全 app 最大字号，单点收益最高） |
| `pill_button.dart` | 对齐 chip 基准（高 22、fsBody） |
| `clearable_text_field.dart` | isDense、高 34、fsTitle、清除钮 28×28 |
| `app_sheet.dart` | 圆角 12、标题 fsHead、heightFactor 收敛 |
| `site_picker_sheet.dart` | 列表行 52→44、圆角 12、搜索框对齐统一输入框 token |
| `filter_panel.dart` / `category_filter.dart` | 组名 fsBody、chip 间距 4/6 |
| `states.dart` / `paged_vod_scroll_view.dart` / `skeleton_grid.dart` | 空态/加载态字号对齐 token |

### P2 · 核心页面（用户动线最高频）

| 文件 | 关键改动 |
|---|---|
| `shell_page.dart` | NavigationBar 54（删局部覆写）、Rail extended 180、图标 22、状态栏 24 |
| `home_page.dart` | 分类栏 28、板块头走新 SectionHeader、热播卡宽 132→124、轮播标题 15 |
| `vod_page.dart` | 顶栏钮已是基准（保留），分类栏走组件默认、源头部 padding 收 1 档 |
| `search_page.dart` | 搜索框 34 高 + 圆角 r3、AppBar 图标 18、"热搜"标题走 SectionHeader、历史卡 padding 12 |
| `detail_page.dart` | 头部小钮家族保持 24×24（已是紧凑标杆）、tag 胶囊 (8,2)→(6,2)、简介 11.5→11 |
| `episode_panel.dart` | 选集格 aspect 3.8、间距 4、chips 行 28、圆角 12 |
| `home_site_feed.dart` | 跟随组件默认值 |

### P3 · 次级页面 + 弹层统一

| 范围 | 关键改动 |
|---|---|
| `history/favorite/shelf/downloads` | 列表分隔统一 sp4(8)、AppBar 图标 18、行高对齐 ListTile 40 |
| `live_page.dart` | 顶栏 52→44（顺手引用 token 而非硬编码）、频道行 40→36、分组项 76→68 |
| `music_library_page.dart` | 曲目行 (10,9)→(8,6)、封面 44→40、角标 8/9/10→10（可读性下限） |
| `settings/*` | 删除全部手写 `dense:true`（P0 已全局化）、Appearance 增补密度入口见 P4 |
| `push_sheet / player_settings_sheet / parser_sheet / search_source_sheet` | 圆角统一 12、高度因子三档化、ListTile dense（删局部 Theme 包裹）、标题 fsHead |
| `detail_dialogs.dart` 等 AlertDialog | 标题 fsDialog(17)、insetPadding 16 |

### P4 · 可选增强：用户可调"紧凑档"（建议独立小迭代）

复用已有管线，在 `appearance_tab.dart` 加一档：

| 档位 | 实现 |
|---|---|
| 标准 | uiScale 1.0 + textScale 1.0（现状） |
| 紧凑 | uiScale **1.06**（全局等比缩小 ≈ 收一档）+ textScale 0.96 |
| 特紧凑 | uiScale 1.12 + textScale 0.92 |

`Pref.uiScale / defaultTextScale`（storage_pref.dart:44-48）引擎现成，只缺入口——这是花小钱办大事的兜底方案，也让 P0-P3 的固定收紧有余地。设置项写入 `appearance_tab` 现有信息架构。

---

## 五、量化目标（验收时用数据说话）

| 指标 | 现状 | 目标 |
|---|---|---|
| fontSize 取值档位 | 22 种（含 620 处硬编码） | 6 档 token，碎档清零 |
| 圆角取值档位 | 21 种 | 5 档 token |
| 弹层圆角体系 | 20/12/18 三套 | 12 一套 |
| 分类栏行高 | 30/40 两套 | 28 一套 |
| VodCard 标题字号 | 4 套 | 1 套（12） |
| 首屏可见海报行数（720×1080 竖屏，3 列） | ~2.5 行 | **~3 行**（+15-20%） |
| 首屏可见内容（桌面 720 宽竖屏布局） | — | 分类行+板块头+网格合计省 ~90px 纵向 |
| 全局 VisualDensity 局部覆写 | 25 处 | ≤5 处（确有特殊语义的保留并注释） |

---

## 六、风险与对策

| 风险 | 对策 |
|---|---|
| 全局 `VisualDensity.compact` 导致某些页面控件挤压变形 | P0 单独提交、全页面截图巡检；异常处用局部 VisualDensity 精准回调而非回滚全局 |
| 移动端触摸误触率上升 | 交互控件保留 `MaterialTapTargetSize.padded`（平台分支）；真机回归点击点播页顶栏、选集格、chips |
| 字号低于 11 造成可读性问题 | 下限 10 仅限角标；曲库 8/9 强制拉回 10 |
| 奇数碎档（7/9/21/22）逐处手调痕迹深，替换后视觉微移 | 接受 ±1px 视觉差，逐文件替换时用 dev.ps1 shot 对照 |
| 热重载残影误判（CLAUDE.md 实锤） | 结构性布局重组后 `run-stop` + `run` 全量重装验证，不信热重载现场 |
| 改动面大难 review | 按 P0-P3 分阶段分提交，每阶段一次 analyze + test + 巡检 |

---

## 七、验证流程（对齐 AGENTS.md）

```bash
export PATH="/f/flutter-3.47.2/bin:$PATH"; unset PUB_HOSTED_URL FLUTTER_STORAGE_BASE_URL
flutter analyze --no-pub          # 0 error 门槛
flutter test --no-pub             # 54 用例回归
```

视觉验证（每阶段）：
```powershell
.\tools\dev.ps1 run      # 一次
.\tools\dev.ps1 reload; .\tools\dev.ps1 shot   # 逐页截图对照
.\tools\dev.ps1 run-stop # 收尾；结构性改动后直接 run-stop + run 全量
```

巡检清单（每阶段过一遍）：首页 → 点播 → 搜索 → 详情+选集面板 → 电视 → 音乐曲库 → 设置五 tab → 换源弹层 → 筛选面板 → 推送弹层 → 播放器三点面板。亮/暗主题各一遍（Phase 3 夜场语言不受影响但需确认）。

---

## 八、建议执行顺序与提交粒度

| 提交 | 内容 | 规模 |
|---|---|---|
| commit 1 | P0 令牌 + ThemeData 收紧 + 25 处局部 VisualDensity 清理 | 中（影响面最大，单独可回滚） |
| commit 2 | P1 共享组件（common/ 11 文件） | 中 |
| commit 3 | P2 核心页面（7 文件） | 中 |
| commit 4 | P3 次级页面 + 弹层统一（~15 文件） | 大，可拆 4a 列表页 / 4b 弹层 |
| commit 5 | P4 密度设置入口（可选） | 小 |

每 commit 后跑 §7 全套验证。P0 完成后先真机看一天再决定是否继续 P2/P3（全局主题改动可能已覆盖大半目标）。
