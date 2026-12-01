# 目录结构与架构统筹方案

> 状态：待实施（分期推进，见 §五） ｜ 最后更新：2026-11-04 ｜ 关联版本：v1.0.1
> 目的：开源前把 `lib/` 与工程根的目录结构收敛到「声明式的、对陌生读者一眼可懂的」专业布局。**本方案只做「目录搬家 + import 批量对齐」，不改任何业务逻辑，定义上是零功能回退。**

## 〇、定位与边界

### 本方案解决什么
当前结构是**按"先有功能、边写边归"自然生长的结果**，开源后陌生开发者（以及潜伏的 Reviewer）第一眼会看到的几处混乱：

1. `lib/pages/common/` 挂了 **46 个「全 App 级共享 UI 组件」（8613 行，139 个跨模块 import）**，而真正的通用基建目录 `lib/common/` 只有 12 个文件——**共享组件"反寄生"在页面模块里**，语义完全颠倒。
2. `lib/services/` **根目录平铺 40 个 `.dart`**，归类不清（`play_resolver` 属 T4、`kernel_factory/`kernel_switcher/`kernel_bridge/`kernel_plugin` 属播放器内核、`debug_automation/`ui_actions` 属自动化），一眼分不出领域边界。
3. `lib/pages/pro/`、`lib/services/source_check/` 是 **git 未跟踪的空目录残留**；`lib/product/pro_catalog.dart` 残留 **pro 命名**（虽 open 版本体已去授权，命名会误导读者）。
4. 工程根 **四个"插件相关"概念并存**，命名互换性差、极易理解错位（详见 §2.4 分类）：
   - `plugin_*`（6+1 个**独立 Gradle 原生插件工程**，node 插件 APK：mpv/qjs/python/ffmpeg/ijk/agent/bundle）；
   - `plugins/`（**市场条目源 + 运行时资源**登记处，非插件工程：demo-sources/catlib/php-runtime/mpv-win/qjs-win/proot…）；
   - `packages/`（**pub 子包仓库**：tvbox_core/tvbox_native/test）；
   - `build-conventions/`（**plugin_* 之间共享的 Gradle 构建约定**，被 6 个插件 `includeBuild("../build-conventions")` 引用）。
5. `tool/`（杂项 dart 脚本：seed_sites/test_client/benchmarks）与 `tools/`（PowerShell 开发工具）**并存且仅一字之差**；`toolkit_src/` 孤悬根下无说明。
6. `lib/pages/common/webview_page.dart` 是「全局共用 WebView 路由页」，却与 `lib/pages/web/` 子系统分家。

### 明确不做（红线）
- **不改任何类/方法/字段/业务逻辑**——全部步骤为「移动文件 + 批量替换 `package:ds_player/...` import 头」。
- **不在本方案内顺手重构**（如把 `_group` 提炼、拆超大文件）——那是 [UI-MATURITY-REFACTOR-PLAN.md](ui/UI-MATURITY-REFACTOR-PLAN.md) 的事，两线正交，互不踩脚。
- 不为"好看"引入 Clean Architecture 全套（domain/data/feature 分层）。当前是 **GetX Controller + Service 形态**，强行 MVVM/Clean 层是负价值重构，违背项目既有的「View/Controller/Service」约定（见 [DESIGN.md](DESIGN.md) §3.1，其分层本质：UI ↔ 状态 ↔ 领域 ↔ 数据 ↔ 基建）。
- **不新增依赖、不新建 package**（`packages/tvbox_core|tvbox_native` 保持独立演进，不动）。

### 对外呈现原则
布局要同时满足两个读者：
- **新 Reviewer**：30 秒内能从顶层目录读出「页面 / 状态 / 服务 / 模型 / 基建 / 内核」的职责分层。
- **回归门禁**：结构重构不许破坏 `flutter analyze` 零问题、`dev.ps1 verify`、`tools/doc_check.ps1 -Mode enforce`、以及 1049 条测试全绿。

---

## 一、现状盘点（2026-11-04 实测基线）

### 1.1 lib/ 顶层文件分布

| 顶层目录 | 文件数 | 行数 | 现状描述 |
|---|---|---|---|
| `lib/pages/` | 202 | ~70k | 页面 + 共享组件（含"错位"的 common） |
| `lib/services/` | 173 | ~55k | 领域服务 + 根散落 40 平铺 |
| `lib/plugin/` | 60 | — | 播放器内核双栈（player_kernel + mpv_kernel） |
| `lib/utils/` | 42 | — | 工具 + 主题 + 存储（storage* 3 件） |
| `lib/models/` | 15 | — | POJO（common/t4/danmaku/video…） |
| `lib/common/` | 13 | — | 真·共享基建（严重偏少） |
| `lib/http/` | 6 | — | dio 组装层 |
| `lib/router/` | 2 | — | 路由表 |
| `lib/product/` | 1 | — | pro_catalog.dart（残留命名） |
| `lib/` 根 | 2 | 878 | main.dart + build_config.dart |

### 1.2 关键病点量化

| 病点 | 数据 |
|---|---|
| `pages/common/` 挂载 46 共享件 | 46 文件 / 8613 行 / **139 个跨模块 import** |
| `services/` 根平铺 | 40 个顶层 `.dart` |
| 空目录残留 | `lib/pages/pro/`、`lib/services/source_check/`（git 未跟踪） |
| pro 命名残留 | `lib/product/pro_catalog.dart` + 8 处 import（home/shell/profile/settings 各 tab/debug_automation） |
| 内核相关 services 未聚合 | `kernel_factory`/`kernel_switcher`/`kernel_bridge`/`kernel_plugin` 散在 services 根 |
| WebView 共用页与 web 子系统分家 | `pages/common/webview_page.dart`（被 5 处跨模块引用）vs `pages/web/` |

### 1.3 既有 doc 的路径引用资产（本方案必须联动维护）
- `docs/DESIGN.md` §3.2「目录结构（目标）」已与实况脱节——应改为「当前结构」，并指向本方案。
- `docs/README.md` 地图中跨模块引用了 `play_resolver.dart`/`kernel_*`/`webview_page.dart` 等——迁移后 doc 路径映射要同步。
- `CLAUDE.md`/`AGENTS.md` 目录节与「参考项目」提到若干路径，首页浏览器已重构（L0/L1），本方案涉及的服务路径要同步。

---

## 二、目标结构（迁移后）

> 原则：**「按职责分层，页面内 Feature 目录自治」**。顶层只保留 8 个语义目录，每个目录名字即职责。`section` 是纯 git mv + import 对齐，无逻辑改动。

```
lib/
├── main.dart / build_config.dart        # 启动流程
├── app/                                 # 【新，承接无家可归的配置】目录
│   └── catalog.dart                     # 原 lib/product/pro_catalog.dart（去 pro 命名）
├── router/                              # 路由表
│   ├── app_pages.dart
│   └── media_route_guard.dart
├── http/                                # dio 组装 / 原样
├── models/                              # POJO（原样，common=通用枚举）
├── services/                            # 领域服务（收敛后去根平铺）
├── pages/                               # 页面 + 每模块自治（见 §2.1）
├── plugin/                              # 播放器内核（原样双栈）
├── common/                              # 全 App 共享 UI 基建（吸收 pages/common 主体）
├── core/                                # 【新】GTM 横切基建（见 §2.2）
└── utils/                               # 纯工具 + 主题 + 存储
```

### 2.1 `lib/pages/` —— 只留"Feature 页面"，共享件全部外迁

```
lib/pages/
├── <feature>/                           # 每个 feature：xxx_page.dart + xxx_controller.dart + widgets/
│                                        #   分法按现有模块名，不重划边界（避免伤筋动骨）
├── shared/                              # 【新】共享组件壳，仅作搬运中转与明确归属（原 pages/common 迁出后残余的"页面强耦合共享件"）
└── ...
```

**迁移决策表**（`pages/common/` 46 文件的去向）：

| 去向 | 判定 | 例 |
|---|---|---|
| → `lib/common/widgets/` | 纯通用 / 无 GetX 生命周期 / 被 ≥2 个 feature 用的纯 Widget | app_sheet / dialog_actions / confirm / pill_button / marquee_text / lazy_indexed_stack / clearable_text_field / keybaord / section_header / skeleton_grid / states / vod_card / vod_grid / paged / paged_vod_scroll_view … |
| → `lib/pages/shared/` | 与页面强耦合 / 依赖 GetX controller / 当前仅被特定 feature 用 | home_site_feed / filter_bar / filter_panel / site_actions_sheet / site_layout_sheet / site_picker_sheet / vod_layout_sheet / category_* / route_backdrop … |
| → `lib/pages/web/` | 全局共用 WebView 路由页 | webview_page.dart（归入 web 子系统） |
| → `lib/pages/settings/` | 设置专属 | manual_source_dialog.dart（虽未提交但应归 settings） |
| 留在 `pages/common` | 明确属于页面公共的（如 focus/、scope_args） | focus / scope_args |

> `pages/common/focus/` 是 DsFocusable/TV 焦点积木——它其实属 `lib/common/` 基建级，但因为被强耦合到页面布局，保守起见先留 `pages/common/focus/`（或整体迁 `lib/common/focus/`，二选一在实施时按 import 面评估，推荐迁）。

### 2.2 `lib/services/` —— 去根平铺，按领域子目录收敛

```
lib/services/
├── t4/                                  # T4 协议族
│   ├── <现有契约文件>
│   └── play_resolver.dart               # 迁入（原根平铺，纯属 t4）
├── player/                              # 【新】播放内核服务族
│   ├── kernel_factory.dart
│   ├── kernel_switcher.dart
│   ├── kernel_bridge.dart
│   ├── kernel_plugin.dart
│   ├── fast_play_service.dart
│   ├── play_resolver.dart               # ★ 冲突规避：若拆两处会双头，见下方决策
│   ├── background_play.dart / pip_service.dart / audio_session.dart
│   └── subtitle/                        # 字幕（external_sub_controller 等归入）
├── site/                                # 源管理族
│   ├── site_service.dart
│   ├── site_checker.dart
│   ├── local_source_limits.dart
│   ├── detail_source_queue.dart
│   └── source_kind.dart（utils 迁入可选）
├── automation/                          # 自动化 / DebugAutomation / UiActions / 桌面托盘
│   ├── debug_automation.dart /  automation_core.dart / ui_actions.dart
│   └── desktop_tray.dart
├── runtime-env/                         # 运行环境管理族（产品定位「运行环境管理工具」）
│   ├── qjs_plugin/  py_plugin/  binary_plugin/  sandbox/  drpy3/  workspace/  agent/
│   └── gateway/  plugin_center/  plugin_market/  cast/  web/  log/  backup/  diag/  security/
├── media/                               # 播放期杂项服务
│   └── <根平铺中 token 归类的>：novel_download_service / idm_downloader / txt_export /
│       traffic_stat / net_speed / image_* / shot_service / screenshot / device 等
└── infra/                               # 生命周期 / 平台 glue（保留根平铺的"横切项"收敛于此）
    ├── app_shutdown.dart / app_screenshot.dart / audio_session.dart
    └── port_reaper.dart / sleep_timer.dart …
```

> **决策注记（避双头）**：`play_resolver.dart` 当前被 `services/t4/`（t4_client/cms_client）与播放器两侧共同依赖，无论归 `t4/` 或 `player/` 都合理。**推荐归 `lib/services/t4/play_resolver.dart`**（协议状态机本质属 T4，DESIGN.md 原文即把它列在领域层 t4），播放内核只依赖其 import 即可——**不复制、不拆文件**，单一归属避免双头腐化。同理 `kernel_*` 归 `services/player/`。

### 2.3 命名与残留清理
- `lib/product/pro_catalog.dart` → `lib/app/catalog.dart`（类名 `ProCatalog` → `Catalog`？**默认不改类名**，只搬路径，避免波及 8 处 import 之外的任何业务引用；类名重命名列为可选后续项）。
- **删除**空目录 `lib/pages/pro/`、`lib/services/source_check/`（git 未跟踪，直接 `rmdir`，不影响 git）。
- 文件名全部已 snake_case 合规（实测无 `[A-Z]` 打头的 .dart），**命名风格无需整改**。

### 2.4 工程根（非 lib/）收敛

| 现状 | 目标 | 理由 |
|---|---|---|
| `plugin_*`（7 个 gradle 插件工程）+ `build-conventions/`（共享构建约定，8 个散点） | **收进根级 `ext/`**（`ext/plugin_mpv` … + `ext/build-conventions`） | 消除根目录"1 主 + 8 散点"杂乱；`ext/`=扩展原生模块家族；牵连仅 3 构建脚本前缀（见 §2.4.1） |
| `tool/`（seed_sites/test_client/drpy3_benchmarks/qjs_crash_probe） | **并入 `tools/dart-scripts/`** | 与 `tools/*.ps1` 合并为单一 `tools/` 开发工具目录，消除只差一字混淆；`tools/README.md` 加一节说明 |
| `toolkit_src/`（agent/drpy3/qjs/security/services_demo 源） | 迁 `third_party/toolkit_src/` 或加 `third_party/` README 说明 | 都是"第三方参考/工具源"，归入既有 `third_party/`（已在 `docs/README` 的 plugin 分发语义） |
| `packages/`（test/tvbox_core/tvbox_native） | 保留，加 `packages/README.md` | pub 子包，命名已明确 |
| `plugins/`（市场条目源/运行时资源：demo-sources/php-runtime…） | **保留根级不动** | 已被占用=市场源；php-runtime 被 `pack_runtime_zip.py` 硬编码 `os.path.join(ROOT,'plugins',...)`；仅补 `plugins/README.md` 顶部「插件三概念对照」段祛命名混淆（见 §2.4.1） |

> `third_party/`（media3-fongmi / media_kit_libs_windows_video / video_player_android）已有 pubspec，是 vendored 依赖——保留根级。

**已选方案（2026-11-04 用户拍板）**：把 7 个原生插件工程 **`plugin_*`（agent/bundle/ffmpeg/ijk/mpv/python/qjs）连同共享构建约定 `build-conventions/` 一起收进新建根目录 `ext/`**，消除根目录"1 主目录 + 8 个散点"的杂乱。命名：`ext/` = extensions（原生扩展模块家族）。**保留每个工程原名**（`ext/plugin_mpv` …），不逐个重命名，位移最小。

> 弃选：~~扔进 `plugins/`~~ —— 该目录已被占用（= 市场条目源 + 运行时资源登记，只读素材不编译）；且 `plugin_bundle` 出包时把子插件 APK 拷进自身 `app/src/main/assets/plugins/${name}.apk`（build_bundle.ps1:62），把工程挪进根 `plugins/` 会与这条名为 `plugins/` 的内部资源路径语义纠缠。`ext/` 避开了这个交锋。

**牵连面（全仓实测，非注释/CLAUDE 描述）**：

| 文件 | 引用形态 | 改动 |
|---|---|---|
| `tools/build_bundle.ps1` | `$plugins` 清单 `dir="plugin_*"` ×5 + `"$root/plugin_bundle/..."` ×5 | `plugin_*`→`ext/plugin_*` |
| `tools/dev.ps1` | `build-plugin` 里 `plugin_mpv` ×2 + 出包名来源 | 改前缀 |
| `tools/stats.ps1:24` | `plugin_mpv/app/src/main`（统计） | 改前缀 |
| `tools/qjs_native/build_so.py` | `PLUGIN_SO` = `os.path.join(ROOT,'plugin_qjs',...)` | 改前缀 |
| `tools/qjs_native/check_abi_compat.py` | `plugin_qjs/app/src/main/jniLibs` | 改前缀 |
| 各插件 `settings.gradle.kts` | `includeBuild("../build-conventions")` | **相对引用，随整体平移自动变 `../../`，无手改；改后须 gradle 实跑验证** |
| `CLAUDE.md`/`AGENTS.md`/docs | `cd plugin_mpv` 命令 / 已知坑描述 / 路径参考 | 随 B5 文档联动同步 |

> 关键事实：`plugin_*` 与 `build-conventions` 之间**只有相对路径 `../build-conventions`**——把整个家族 + `build-conventions` 一起平移到 `ext/`，这个 `../` 关系原样保留、一个字符不改。真正要动的是 3 个构建脚本里的路径前缀（约 15 处字符串），不是"6 处 gradle 约定全断"。

**执行纪律（零功能回退铁律）**：
- 这是**构建脚本路径级搬迁**，非运行时代码、不碰 APK 产物。
- **每移动一个插件，先 `cd ext/plugin_X && ./gradlew assembleRelease` 实跑验证出包**，再移动下一个——重点验 `includeBuild("../../build-conventions")` 链路。
- 完成后 `dev.ps1 build-plugin` + `build_bundle.ps1` 出整合包回归。
- 详细执行批次与逐项核对见 §五 **B4-R**（重构批次）。

---

## 三、迁移策略（零功能回退的核心保证）

### 3.1 唯一允许的动作 = 纯搬家 + import 头批量替换
对每个被移动的文件：
1. `git mv <旧> <新>`（保 git 历史可追踪）。
2. 全仓把 `package:ds_player/<旧目录>/...` import 头替换为 `<新目录>/...`——**只改 import 路径前缀，一字不改业务代码**。
3. `dev.ps1 verify`（改动面测试）+ 提交时 `dart_analyze` 门禁自动守零问题。
4. `tools/doc_check.ps1 -Mode enforce`——若被移动路径出现在 docs 里，同步更新文档路径（见 §3.3）。

### 3.2 替代 import 的机械规则（示例）
```bash
# 例1：pages/common/app_sheet.dart → lib/common/widgets/app_sheet.dart
grep -rl "pages/common/app_sheet" lib test docs --include='*.dart' --include='*.md' \
  | xargs sed -i 's#pages/common/app_sheet#common/widgets/app_sheet#g'
```
> import 前缀替换必须**按前缀最长优先**（`pages/common/widgets/` 先于 `pages/common/`），避免子串误伤；用 `sed -i` 前先 `git status` 确认无用户未提交业务改动混入（复用既有"分批提交隔离用户预暂存文件"铁律）。

### 3.3 文档路径映射联动（闭塞项）
`docs/README.md` 地图、`CLAUDE.md`/`AGENTS.md` 目录节、`docs/DESIGN.md` §3.2、`docs/ui/*.html`、以及所有跨模块引用 `play_resolver`/`kernel_*`/`webview_page`/`paged.dart` 的文档——实施时对照本方案 §2 的转移表统一改。**`doc_check.ps1` deploy 前必跑。**

### 3.4 分批独立可提交
每批 = 一个自洽的目录收敛，批内可编译、可测、可独立 revert。批次见 §五。

---

## 四、风险与降级

| 风险 | 影响 | 缓释 |
|---|---|---|
| 批量 sed 误伤同名子串 | import 头错位 → 编译失败 | ①前缀最长优先排序；②每批 `flutter analyze --no-pub` 零问题 + `dev.ps1 verify` 绿再提交 |
| `pages/common/` 迁后 import 面仍巨大 | 139→0 的目标部分落空 | 分批迁移；已明确未迁的（focus/scope_args）留在 pages/common 不强行 |
| 误改 `plugin_*`→`ext/` 的 gradle `includeBuild` 相对路径 / build_bundle 打包链 | 构建断裂 | `git mv` 整体平移保 `../` 关系；每插件 `./gradlew assembleRelease` 实跑验证后再动下一个；`build_bundle.ps1` 前缀同步 + 出整合包回归（见 §2.4.1） |
| 移动文件破坏 `import` 之外的非路径耦合（如测试 `File('lib/...')` 断言） | 测试红 | 全仓 grep `File('lib` / `FileSync` 引用一并替换；`test/` 里少数路径断言（如 privacy_policy_test 读 `lib/pages/profile/privacy_page.dart`）同步改 |
| 用户未提交业务改动混入（现状 working tree 有 browser_start_page/push_sheet/manual_source_dialog 等） | 被本批连带提交 | 开工前 `git status --short` 记录 + 每批 `git add` 只加移动项；遵循既有「分批提交隔离预暂存文件」铁律 |

---

## 五、分期批次（实施顺序，每批可独立交付）

> 状态推进：完成一批，把本文件元状态改为 `部分实施（已做批次 X，剩 …）`。

| 批次 | 内容 | 出口判据 |
|---|---|---|
| **B1 命名残留与死目录** | 删 `lib/pages/pro/`、`lib/services/source_check/`空目录；`git mv lib/product/pro_catalog.dart lib/app/catalog.dart`（类名不改，仅路径） | analyze 零问题；`grep -c "product/pro_catalog" lib` = 0 |
| **B2 pages/common 拆分** | 按 §2.1 转移表，把共享件迁入 `lib/common/widgets/`、`pages/shared/`、`pages/web/`、`settings/` | `pages/common` 净迁出 ≥30 文件；import 全对齐；analyze 零问题 |
| **B3 services 分域收敛** | 按 §2.2 建 `services/player/`、`services/site/`、`services/automation/`，迁入对应根平铺文件；`play_resolver`→t4 | `services/` 根平铺从 40 → ≤15（仅剩横切 infra 项）；analyze 零问题 |
| **B4 根目录收敛（含 plugin_* → ext/ 重构）** | `tool/`→`tools/dart-scripts/`；`toolkit_src/`→`third_party/toolkit_src/`；`plugins/README.md`+`packages/README.md` 补「插件三概念对照」；**`git mv plugin_* build-conventions → ext/`**，改 3 构建脚本前缀，逐个 `./gradlew assembleRelease` 实跑验证（见 §2.4.1） | 根目录每目录有职责说明；`ext/` 收纳完毕；每个插件 gradle 实跑出包 + `dev.ps1 build-plugin`/`build_bundle.ps1` 回归绿 |
| **B5 文档联动** | 更新 `docs/DESIGN.md` §3.2、`docs/README.md` 地图、`CLAUDE.md`/`AGENTS.md` 目录节引用路径；`doc_check.ps1 -Mode enforce` 过 | doc_check enforce 绿；文档无指向旧路径 |
| **B6 收尾回归** | `flutter analyze --no-pub` 零问题 + `dev.ps1 test -Full` 全绿 + `doc_check -Mode enforce` + 热重载冷启动冒烟 + 当贝盒子焦点遍历抽查 | 全门禁绿 |

---

## 六、验收口径（整体）

1. `flutter analyze --no-pub` → No issues found（0 error/0 warning/0 info）。
2. `tools/dev.ps1 test -Full` → 全量通过（1049 用例，含 live 标签可除外）。
3. `tools/doc_check.ps1 -Mode enforce` → 通过。
4. 结构自检：顶层 `lib/` 仅 8 个职责目录；`lib/pages/common`、`lib/services/` 根平铺不再成为「脏乱」来源；`find lib -type d -empty` 无残留死目录。
5. 真机冒烟：Android 三 ABI debug 包可装可启动、首页/点播/详情/设置遍历正常；TV 当贝盒子焦点遍历无回归。

---

## 七、基线数据附录（实施后对照）

- lib/ 顶层：pages 202 / services 173 / plugin 60 / utils 42 / models 15 / common 13 / http 6 / router 2 / product 1（B1 后归 app）
- 空目录：lib/pages/pro/、lib/services/source_check/（B1 清理）
- pages/common 46 文件 8613 行、139 跨模块 import（B2 收敛）
- services/ 根平铺 40 文件（B3 收敛）
- 全仓 dart 测试文件：test/ 212 文件
- 关键归属决策：play_resolver → t4/（不双头）；kernel_* → services/player/