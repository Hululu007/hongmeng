# UI 机制成熟度重构方案（对标 Immich 90 分）

> 状态：待实施 ｜ 最后更新：2026-10-19 ｜ 关联代码：`lib/pages/common/` `lib/pages/settings/` `lib/utils/`

## 〇、定位与背景

open 版（1.x）的质量工程前置：**不改功能、不改视觉，把 UI 机制成熟度从当前 ~65-70 分抬到对标 Immich（116k★，Flutter 圈设置页 DSL 教科书项目）的 90 分水位**。核心动作是三个字：**沉淀、收敛、收口**——把已有的雏形（`_group` 助手、SectionHeader 逃逸槽）升格为公共积木，把散写的字号/间距收敛进 token，把列表页三态收进分页基座。

本方案是**行数与质量双目标**工程：预期 pages 层 77.0k → **6.2~6.5 万非空行**（-15%±），同时让「新增一个设置子页」的成本从 ~150 行降到 ~30 行。

**与 [DEGPL-PLAN.md](../DEGPL-PLAN.md) 的边界**：本计划**不碰 `lib/plugin/mpv_kernel/`**（播放器内核自研维护中）。T1/T2/T3 的迁移批次全部从 settings 与列表页动工，播放器 chrome 层的 token 化列为内核维护完成后的可选后续，两线并行互不踩脚。

## 一、现状六层评估（2026-10-19 基线，以 Immich=90 为标尺）

| 层 | 现状 | 关键数据 | 得分 |
|---|---|---|---|
| 弹层骨架 | ✅ 基本达标 | app_sheet 家族 163 处引用 vs 裸调仅 3 处（sheet 1 + dialog 2） | 90 |
| 组件复用 | 扎实 | `lib/pages/common/` 31 个组件：VodCard 85 处、sheet 家族 123 处、paged 分页基座、dialogActionRow | 80 |
| 焦点/双形态 | **领先对照系** | `focus/` 7 积木（DsFocusable/DsFocusScope/DsFocusBox/focus_wrap/tv_keyboard_sheet/tv_menu_anchor/tv_slider），单份代码双输入——Immich 等均无此能力 | 95 |
| view/logic 分离 | 干净 | controller 仅 6,348 行 vs 页面层 70.6k | 85 |
| token 体系 | 半覆盖 | 颜色已集中（AppColors 834 处）；**fontSize 裸写 1,337 行、EdgeInsets 914 行、SizedBox 魔数 778 行** | 45 |
| 行级 DSL | 雏形未沉淀 | Tile 积木 = 0；`_group` 助手在 4 个 settings tab 里各复制一份私有方法 | 30 |

**字号收敛条件已成熟**：fontSize 分布 95% 集中在六档（13:323 / 11:302 / 12:283 / 10:134 / 14:112 / 15:48），token 化无需设计新档位表，纯收敛。

**行数解剖（pages + 播放器 chrome，80,552 非空行）**：闭括号链 15% + child 链 4%（结构性废行，DSL 化可消一半）｜属性赋值 19%｜语句/表达式/字面量 60%（信息主体，不可压缩——这是本方案不追求「砍到 2 万行」的量化依据，详见 §六否决项）。

## 二、对标系数据（2026-10-19 实测，供后续复核）

| 项目 | Stars | Dart 非空行 | 设置页机制 |
|---|---|---|---|
| RustDesk | 126,283 | 72,137 | 桌面 21k + 移动 9.8k + 公共 15k |
| **Immich** | **116,627** | **59,443** | **immich_ui 包 2,058 行 / 11 个 settings 积木（Tile 家族 + SubPageScaffold + Card + GroupTitle）；页面侧 3 行拼一个子页；enum 驱动 section 导航** |
| AppFlowy | 77,551 | 219,606 | mobile 25.7k + workspace 49.7k + plugins 113.8k |
| Spotube | 50,100 | 87,695（61% 为生成代码，手写 ~30k） | l10n/models 全代码生成 |
| **DsPlayer** | — | **lib 148k（pages 77k）** | 见上表 |

结论：**顶级项目无一做到「复杂产品 UI 一两万行」**；90 分的含义是「积木沉淀到位、样板近零」，不是「代码最少」。Immich 本身 5.9 万行。

## 三、任务清单

### T1 · SettingGroup + SettingTile 体系（核心任务，收益最大）

**目标**：把 4 个 tab 复制的私有 `_group` 提炼为公共积木，配行级 Tile 家族，settings 六 tab 迁移。

**新增文件**：`lib/pages/common/setting_group.dart`（单文件起步，勿建独立 package——规模不需要）。

**API 草案**：

```dart
SettingGroup('播放器内核', [
  SettingTile.segment('播放内核',
      subtitle: _pluginSubtitle(),
      value: Pref.playerKernel,
      options: const [KernelId.exo, KernelId.mpv, KernelId.ijk],
      labels: const ['Exo', 'MPV', 'IJK'],
      onChanged: _onKernelChanged),
  SettingTile.action('安装 MPV 内核插件',
      icon: Icons.download_outlined, onTap: _showPluginInstallDialog),
  SettingTile.input('请求头 UA', ctrl: _uaCtrl),   // 逃逸示例：trailing 槽透传任意 Widget
  SettingTile.text('插件版本', value: _pluginVersion ?? '-'),
])

// SettingGroup 本体 = 现 _group 的提炼：小标题(primary 12 w600) + Card + children + 尾距 16
```

- **Tile 变体五个起步**：switch / segment / slider / action / input；text 作轻量展示变体。
- **三条设计铁律**：
  1. **逃逸槽永远开着**——每个 Tile 支持 `trailing:`（自定义 Widget 优先）与 `subtitleBuilder:`，schema 不够用时混写原生 Widget 零成本（Immich 同款哲学，velocity_x 反例的死因）；
  2. **焦点即内置**——Tile 内部自包 `DsFocusable`（TV 遍历不断链），密度/视觉与现 ListTile 对齐；
  3. **可自动化**——Tile 提供可选 `automationId`（透传 UiActions `bindScope`，命名 `<owner>.<key>`），语义化驱动不倒退回坐标。
- **迁移顺序**（形态由全到杂）：player_tab（1,103 行，形态最全做样板）→ appearance_tab（1,616）→ about/agent/data 三小 tab（1,291）→ site_manage_tab（2,371，业务最复杂最后，且拆分见 T4）。
- **本仓实锤坑预防**：① Tile 内读 Rx 必须在 Obx 同步段（Obx 依赖注册窗口坑）；② 迁移属结构性改动，验证一律 `dev.ps1 run-stop + run` 冷启动，禁信热重载；③ sheet 内 context 铁律不涉及（Tile 不开弹层，弹层仍走 app_sheet）。
- **验收**：analyze 零问题（pre-commit 门禁）＋ 当贝盒子焦点遍历六 tab 全通 ＋ 试点「新增一个设置组 ≤30 行」＋ `grep -c "Widget _group" lib/pages/settings` 归零。
- **预期**：settings 6,381 行 → **3,500~4,000 行**。

### T2 · 字号/间距 token 化（AppText / AppSpacing）

**新增文件**：`lib/utils/app_text.dart`（与 AppColors 同款 `abstract final class` 形态；**不进 ThemeExtension**——material_ui fork 生态约束，AppColors 既有先例）。

**档位表（映射现状分布，不做视觉改版，纯收敛）**：

```dart
abstract final class AppText {
  static const caption = TextStyle(fontSize: 10);
  static const sub     = TextStyle(fontSize: 11);
  static const body    = TextStyle(fontSize: 12);
  static const app     = TextStyle(fontSize: 13);  // 主体正文
  static const emphasis = TextStyle(fontSize: 14);
  static const title   = TextStyle(fontSize: 15, fontWeight: FontWeight.w600);
  // 16+ 特例走白名单（标题/播放器chrome），不设档
}
```

- **间距**：`AppSpacing` 基线档 4/8/12/16/24；EdgeInsets/SizedBox 魔数按四舍五入收敛（布局自由度真实存在，**不硬收**，只收 40~50%）。
- **分批推进**（每批一个目录，批后 `dev.ps1 verify`）：settings（随 T1 一起做）→ detail/live → home/vod/shelf → 其余。
- **TV 字号档升级位**：AppText 留静态档 + 将来 isTv 加档只改这一处（section_header 注释已埋此预期，勿在调用侧散写 `fontSize: isTv ? x : y`）。
- **验收**：`grep -rhoE 'fontSize: [0-9]+' lib/pages | wc -l` < **150**（白名单外归零）＋ 关键页面截图对照零视觉回归（日/夜双主题）。
- **预期**：fontSize 1,337 → <150；EdgeInsets/SizedBox 裸写各收 ~45%。

### T3 · 列表页三态收口

**目标**：loading / error / empty 三态分支收进 `paged.dart` 分页基座（`PagedView(status:, retry:, ...)`），空态视觉全仓统一。

- 现状：EmptyState/ErrorRetry 复用 28 处，但 loading 分支与三态编排散在各列表页；
- 验收：主要列表页（home/vod/favorite/history/live）三态走基座，重复编排段删除；
- 预期：收 ~1-2k 行，空态/错误态视觉全仓一致。

### T4 · site_manage_tab 拆分（2,371 行最大户）

**定性**：业务复杂度（源 CRUD + 拖拽 + 分组 + 检测入口），**不是样板**——拆文件降单文件复杂度，不指望压总行数。拆 3~4 个文件（列表 / 编辑弹层 / 分组管理 / 检测入口），纯搬家不改行为，随 T1 迁移尾批一起做。

### 顺手项 · 补掉最后 3 处裸弹层调用

`showModalBottomSheet` 1 处 + `showDialog` 2 处收进 app_sheet / dialogActions 体系，弹层骨架化 100%。

## 四、实施批次与里程碑

| 批次 | 内容 | 前置 | 出口判据 |
|---|---|---|---|
| 批次 1 | T1 Tile 体系 + player_tab 样板迁移 + settings 侧 T2 | 无（与 DEGPL 并行，不碰内核/） | 样板 tab 达验收四条 |
| 批次 2 | T1 余下五 tab + T4 拆分 + settings T2 收尾 | 批次 1 | settings ≤4,500 行、_group 归零 |
| 批次 3 | T2 全仓分批 token 化 | 批次 1（AppText 先落库） | fontSize 裸写 <150 |
| 批次 4 | T3 三态收口 + 裸弹层补漏 | 无强依赖 | 三态走基座、弹层 100% |

**90 分达标判定（全项可验收）**：
1. settings 总行数 6,381 → ≤4,500；
2. fontSize 裸写 <150（grep 锚点）；
3. 新增设置子页成本 ≤30 行（试点实测，对标 Immich 的 3 行子页）；
4. 弹层 100% 走骨架（裸调归零）；
5. `flutter analyze` 零问题维持（0 error/warning/info，pre-commit 门禁不破）；
6. 当贝盒子焦点遍历零回归（六 tab + 换源/详情/弹层抽查）。

## 五、风险与回退

- **改面大（千余处 fontSize）**：T2 严格分批 + 每批 verify + 截图对照；单批可独立提交回退；
- **TV 焦点回归**：Tile 焦点行为与现 ListTile 逐项对齐（dense/描边/放大），当贝验收六件套；
- **热重载误信**：批次内每轮结构性验证走冷启动（run-stop + run）；
- **行数回升警惕**：积木本身是代码（Immich 为 11 个 Tile 维护 2,058 行包），Tile 家族控制在 ~300 行内，变体不够用时**优先加参数/逃逸槽，不轻易加新 Tile**。

## 六、明确否决项（论证在案，勿重开）

| 提案 | 否决理由（量化） |
|---|---|
| JSON/amis 外置 UI 生成 | 77k 中仅 ~14k 同质化页可 schema 化；60% 语句行（逻辑/交互）无法表达；引擎本身 3-5k 行；丢类型检查/热重载/pre-commit 门禁三件套。净收益趋零。**唯一有价值变体 = T4 源生态自定义页面（源作者声明首页卡片/详情模板），属新增产品能力，另立项** |
| velocity_x 类链式 DSL | Flutter 圈已判死（类型提示劣化、抽象泄漏、逃逸难）；正确形态 = 本方案 T1 的「一切皆普通 Dart 类」 |
| 独立 design system package | Immich 需要是因为组件跨仓库分发；本仓 `lib/pages/common/` 目录足够，勿增构建面 |
| 「压到 1-2 万行」目标 | 行数是功能面 × 双端兼容 × 打磨度的函数；信息主体（60% 语句行）不可压缩。合理水位 = 本方案的 6.2~6.5 万 |

## 七、基线数据附录（2026-10-19 实测锚点，实施后对照）

- pages 层：178 文件 / 77,020 非空行（controller 6,348 / page+widgets+view 43,806 / 其余视图类文件 26,866）
- UI 口径有效行：页面 63,862 + 播放器 chrome 7,157 = 71,019
- 行数解剖（80,552 非空行）：闭括号链 12,360（15%）/ child 链 3,621（4%）/ 属性赋值 15,802（19%）/ 语句表达式 48,769（60%）
- settings 六 tab：site_manage 2,371 / appearance 1,616 / player 1,103 / about 507 / agent 395 / data 389 = 6,381
- fontSize 裸写 1,337（档位：13×323 / 11×302 / 12×283 / 10×134 / 14×112 / 15×48）；EdgeInsets 914；SizedBox 魔数 778
- 弹层：app_sheet 163 处 / 裸调 3 处；common 组件 31 个；AppColors 834 处；VodCard 85 处；`_group` 私有复制 4 处
- 统计口径：非空行 = `grep -v '^\s*$'`；有效行 = 非空且非注释（tools/stats.ps1 同源）
