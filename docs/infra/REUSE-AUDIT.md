# DsPlayer 代码复用性审计报告

> 状态：已实施 ｜ 最后更新：2026-09-15 ｜ 关联版本：v0.3.7
> 生成日期：2026-09-13
> 范围：全仓 `lib/`（重点：插件机制 `lib/plugin/` + `plugin_*/` 六工程；首页与点播组件 `lib/pages/home` / `lib/pages/common` / 点播消费页）
> 方法：全量实读 + 关键结论 grep 复核（报告中所有 `文件:行号` 均已验证存在）。
> 结论先行：**共享组件基座（paged.dart / vod_grid.dart / states.dart / PlayerKernel 抽象）本身质量不差，问题是"知道基座存在却仍然手抄"——页面消费层与插件接入层的平行实现成片，且已出现行为漂移与死代码。**
>
> **整改基线约束（2026-09-14 用户拍板，整改建议全部按此校准）**：
> 1. **平台优先级**：Android 是唯一主战场；PC 桌面（Windows）取**最小实现**——现有桌面功能冻结、不再新增，桌面专属兼容性功能一律不做；iOS / HarmonyOS / Web 本轮不考虑。
> 2. **ABI 目标**：**宿主 APK** 追求 arm64-v8a / armeabi-v7a / x86（按 x86_64 落地）三架构出包一致——同一版本号、同一功能面、同一发布节奏；**插件体系（六个 plugin_* APK）仅保 arm64，唯一例外是 plugin_mpv 追加 x86_64**（2026-09-14 用户拍板：模拟器上要测播放效果，jniLibs 已有现成 x86_64 so）。其余插件在非 arm64 设备上按"声明式降级"处理（插件源标记不可用），不补齐 so。
> 3. 凡整改项与"桌面最小化、宿主三 ABI"冲突或无贡献的，降级或移出路线图。
> 4. **MPV 内核（`lib/plugin/mpv_kernel/`）以 DsPlayer 现有实现为唯一事实源（2026-09-14 用户拍板）**：后续不再跟踪、比对或参考早期移植基线/外部实现的演进；早期基线的历史出处仅作记录。因此原"与基线漂移"类风险不再是问题，MPV 内核相关整改只处理**仓内自身**的重复、双份可变状态与死代码。

---

## 〇、总览：问题分布热力图

| 层 | 复用健康度 | 核心病灶 |
|---|---|---|
| T4 协议层 `lib/services/t4/` | ★★★★☆ 良好 | `T4Client` 统一了多协议分发，是正面样板 |
| 共享组件基座 `lib/pages/common/` | ★★★☆☆ | 组件内部有三份复制的角标样式；`VodGrid` 是死组件 |
| 页面消费层（home/vod/search/favorite…） | ★★☆☆☆ **最差** | 分页骨架 ×4 手抄、Controller 状态机 ×3 套、forceAppUpdate ×5 |
| 插件 Dart 侧 Manager | ★☆☆☆☆ **最差** | 五套同构 Manager 模板 ×5、包名/so 名/路径无单一事实源 |
| 插件原生工程 `plugin_*/` | ★★☆☆☆ | 六个 gradle 工程零共享，签名/设置/properties 逐字复制 |
| 播放器内核抽象 `lib/plugin/player_kernel/` | ★★☆☆☆ | 分叉点泄漏到 4 个文件、基类反向依赖 mpv 包、25 参扇出 |

---

## 一、插件机制复用性分析

### 主题 A：六个原生插件工程之间的复制粘贴（gradle / manifest / stub）

**A1. 签名配置块在 6 个工程里逐字重复**（严重程度：中）
- 证据：`plugin_mpv/app/build.gradle.kts:30-39`、`plugin_fjs/...:30-39`、`plugin_qjs/...:30-39`、`plugin_agent/...:26-35`、`plugin_python/...:37-46`、`plugin_bundle/...:24-33` —— 六处同构的「本机 debug keystore + 硬编码密码」：
  ```kotlin
  signingConfigs {
      create("release") {
          val ks = System.getenv("USERPROFILE") + "/.android/debug.keystore"
          storeFile = file(ks); storePassword = "android"
          keyAlias = "androiddebugkey"; keyPassword = "android"
      }
  }
  ```
- 影响：改签名策略要同步 6 处；`USERPROFILE` 写法在非 Windows CI 直接崩。

**A2. settings.gradle.kts / 根 build.gradle.kts / gradle.properties 三件套 ×6 重复**（中）
- 证据：`plugin_mpv/settings.gradle.kts:1-16` 与 `plugin_qjs/...:1-16` 仅 `rootProject.name` 一行不同（其余 4 个工程同构）；`gradle.properties` 逐字节相同且内含**机器专属路径** `org.gradle.java.home=E:/soft/jdk-24.0.1`。
- 影响：升级 AGP/Gradle/JDK 改 6 处；换机器/CI 必挂。

**A3. `useLegacyPackaging = true`（跨包 dlopen 硬前提）在 4 个工程重复**（中）
- 证据：`plugin_mpv/app/build.gradle.kts:26-28`、`plugin_fjs/...:25-29`（注释"与 mpv/qjs 同款"）、`plugin_qjs/...:25-29`、`plugin_python/...:62-66`。
- 影响：这是隐式契约，漏配任一插件即**静默** dlopen 失败，无编译期保护。

**A4. StubActivity 三胞胎 + Manifest 同构**（低）
- 证据：`plugin_mpv|qjs|fjs` 三个 StubActivity 完全一致（`plugin_qjs/app/src/main/kotlin/com/dsplayer/plugin/qjs/StubActivity.kt:8-14`），靠注释互相指认。

**A5. abiFilters「仅 arm64」散落 4 处，且"插件 arm64-only × 宿主多 ABI"的降级路径无声明**（中；整改基线下定性见 §整改建议）
- 证据：`plugin_mpv/app/build.gradle.kts:17-19`、`plugin_fjs/...:17-19`、`plugin_qjs/...:17-19`、`plugin_python/...:22-23` 各自手写 abiFilters + 长注释（含历史坑记录："模拟器 houdini dlopen x86_64 so 报 e_machine 62 被拒"）。
- 按 2026-09-14 基线（**插件仅保 arm64，唯一例外 plugin_mpv 追加 x86_64 供模拟器测试**），abiFilters 取值方向合规；问题在于：
  ① 取值散落 4 处，靠注释维系，无单点常量（应随 gradle convention 收敛，mpv 的 x86_64 例外作为 per-plugin override）；
  ② **宿主按三 ABI（arm64/arm32/x86_64）出包后，非 arm64 设备装上宿主、除 MPV 外的插件体系必然残缺**（fjs/qjs/python 源全灭，MPV 仅在 x86_64 环境可用），但 Dart 侧五个 Manager 与插件中心**没有任何 ABI 可用性声明/展示**——用户在 x86_64 设备上会看到"插件已安装"却功能失效的矛盾现场；
  ③ 各插件 ABI 能力天然不同（agent/bundle 无原生=全 ABI；**mpv=arm64+x86_64**；python 3.12 仅 64 位=arm64+x86_64，arm32 物理不可行），这个矩阵目前只存在于口头/注释，无结构化事实源。

### 主题 B：Dart 侧五套同构 Manager —— 插件机制复用性问题的核心

**B1. 「包探测 + files 优先 + APK 兜底 + 卸载 + 缓存失效」模板写了五遍**（**高**）
- 证据：`KernelPluginManager`（`lib/services/kernel_plugin.dart:40-58,129-137,184-198`）、`QjsPluginManager`（`qjs_plugin_manager.dart:15-93`）、`Drpy3Service`（`drpy3_service.dart:24-77`，注释自认"对齐 KernelPluginManager.ensureMpvLoaded"）、`AgentUiManager`（`agent_ui_manager.dart:17-61`）、`PyPluginManager`（`py_plugin_manager.dart:19-79`）。
- 卸载逻辑同一模板三处重复：`kernel_plugin.dart:129-137`、`qjs_plugin_manager.dart:97-106`、`py_plugin_manager.dart:70-79`。
- 且风格分裂：mpv/py 是 `abstract final class` 纯静态，qjs/agent 是 singleton 实例。
- 影响：探测序/文案/语义五处各自漂移（qjs 的 `_probe` 修过"三态并存"bug，其余未必同步）；**无统一的 PluginDescriptor / PluginManager 接口**，新插件接入是复制工程。

**B2. 插件管理页被迫写"五方探测大杂烩"**（中）
- 证据：`lib/pages/plugins/plugins_page.dart:83-105` —— 刷新一页要调 5 个 Manager **互不相同签名**的 API（`invalidateInfo` / `invalidate` / `mpvPluginInfo` / `isInstalled` / `isAvailable` / `isApkInstalled` / `isFilesInstalled`）。
- 影响：每加一个插件本页 +1 组探测调用；任何 Manager 改签名都要回归本页。

**B3. 缺失统一插件抽象的接入成本清单**（**高**）
- 接一个新插件的 checklist：新建 gradle 工程（复制 5 文件）→ 写 plugin.json → 在 `PluginCenter._soDirRoutes` 登记特征 → 写独立 Dart Manager → plugins_page 加卡片 → bundle 安装器 assets 加包 →（可能）MainActivity 改缺省包名。**7 个登记点，全部无校验**。

### 主题 C：硬编码散落 —— 无单一事实源

**C1. 插件包名散落 10 处**（中，已 grep 复核）
- `'com.dsplayer.plugin.mpv'`（kernel_plugin.dart:41）、`...qjs`（qjs_plugin_manager.dart:15）、`...python`（py_plugin_manager.dart:19）、`...fjs`（drpy3_service.dart:24）、`...agent`（agent_ui_manager.dart:17）、`...bundle` 在 `plugins_page.dart:105,555` 是**裸字符串**（连常量都没提）；另有 `MainActivity.kt:296-301` 的缺省包名 `?: "com.dsplayer.plugin.mpv"`。

**C2. so 文件名 / files 子目录约定靠注释维系**（**高**）
- `'libmpv.so'` 出现在 kernel_plugin.dart:83,99,206、plugin_center.dart:90、MainActivity.kt:214；
- files 子目录 `'plugins/qjs'` 是字符串约定（`qjs_plugin_manager.dart:54-56`），`plugin_center.dart:62-66` 头注自认"消费方探测路径与本处落盘路径必须一致"——一致性仅靠注释；
- so 特征路由表 `plugin_center.dart:77-81`（`{'quickjs':'qjs','libfjs':'drpy3'}`），注释原话"新增 so 插件要在此登记特征"，漏登记则落错目录。
- 影响：三套约定无单一事实源，任一处漂移即"装了但探测不到"类 bug。

**C3. 插件版本双处人肉同步**（中）
- 证据：`plugin_fjs/app/build.gradle.kts:12-15` 注释明示 versionName/versionCode 必须与 `assets/plugin.json` 的 pluginVersion 一起改（qjs 同款注释）；无任何校验机制。

**C4. 内核身份裸字符串 `'mpv'/'exo'` 散落 10+ 处**（**高**）
- 证据：`kernel_factory.dart:26,43`、`kernel_switcher.dart:49`、`detail_controller.dart:838,842-843,895,903,909-910`、`storage_pref.dart:718-719`、`kernel_switch_sheet.dart:128,138`、`degrade_policy.dart:29`。
- 且 `KernelSwitcher` 的 `create(target)` 参数化被架空：`kernel_switcher.dart:74-75` 的 `_defaultCreate(String _) => KernelFactory.create()` 直接忽略入参。

### 主题 D：抽象泄漏 —— "kernel_view 唯一分叉点"承诺已被打破

**D1. is/as 判断实际散落 4 个文件，含裸强转**（**高**，已 grep 复核）
- `kernel_view.dart:117`：`final mpv = kernel as MpvKernel;` —— **未经 is 检查的强转**，新增第三内核会在此运行时崩溃而非编译错；
- `kernel_settings.dart:34`、`player_settings_sheet.dart:64`、`kernel_factory.dart:26` 各有一处 `is MpvKernel`。

**D2. MPV 专属能力游离在能力位体系之外**（中）
- `KernelCapabilities` 机制已建立（`player_kernel.dart:779-780`），但超分/翻转/听视频/播放器音量四项 MPV 专属能力不在 capabilities 里，导致 `kernel_settings.dart:44-163` 四个 `if (mpv != null)` 块。

**D3. 抽象基类反向依赖具体内核包（依赖倒置被破坏）**（**高**）
- 证据：`player_kernel.dart:11-19` —— 基类 import 了 **9 个** `package:ds_player/plugin/mpv_kernel/...` 模型；公开状态类型全是 mpv 包类型（`DataSource`、`DataStatus`、`MpvPlayerStatus`）；Exo 内核也被迫使用 mpv 命名的类型（`exo_kernel.dart:57`：`final playerStatus = MpvPlayerStatus(.playing);`）。
- 影响：`mpv_kernel` 事实成为全局共享层；重命名/搬迁全仓波动。

**D4. `buildKernelView` 25 参 ×2 视图字段扇出**（**高**）
- 证据：`kernel_view.dart:23-72`（25 个参数）→ `:78-113`（ExoVideoView 27 字段透传）→ `:118-149`（MPV 视图透传），三处字段声明完全平行。加一个控制项要同步 4 处，注释已出现"漏传则 Exo 全屏退化为静态页"（`kernel_view.dart:108-110`）这类脆弱契约。

**D5. 回调字段注入 + build 期抢注**（中）
- `player_kernel.dart:767-777` 三个可变回调字段（`onEnterFullScreenRequest` 等），由 `kernel_view.dart:73-75` 在 build 时写入内核单例；`registerEntries=false` 约定（PiP 实例不得抢占）无编译期保护。

### 主题 E：MPV 内核自研实现（按 2026-09-14 基线：DsPlayer 实现为唯一事实源，早期基线弃用）

**E1. ~~与早期移植基线的漂移风险~~ —— 已被基线裁决定性消解**
- 原问题：`lib/plugin/mpv_kernel/` 与早期移植基线文件级一一对应但深度魔改（类层级 GetxController→PlayerKernel、import 全变、剔除 sponsor block），无 PROVENANCE 标注，基线 bugfix 无法 diff 搬运。
- **基线裁定后此问题不再是问题**：DsPlayer 现有实现即权威版本，不再跟踪早期基线，"无法 cherry-pick"从风险变为无需关心的事实。保留的唯一动作是出处记录（见 §阶段二第 12 条）：在 MPV 内核目录头部注释写明"基线出处 + 已弃用早期基线跟踪"一句即可，不维护对比清单。

**E2. 同一工具函数双轨并存 + 双份模块级可变状态**（**高**）
- `mpv_kernel/support/utils/feed_back.dart` 与 `lib/utils/feed_back.dart` 逐字节相同；
- 内核版与主版 `platform_utils.dart` 同名并存，`mpv_kernel.dart` 需 `as ds_platform` 别名消歧；
- **`lib/plugin/mpv_kernel/utils/fullscreen.dart:17` 与内核 support 层 `utils/fullscreen.dart:8` 各持模块级 `bool _isDesktopFullScreen = false;`** —— 若两套入口交叉调用，桌面全屏状态互相不可见，真实 bug 温床。

**E3. 死代码群**（中）
- `mpv_kernel/widgets/{backward_seek,forward_seek,common_btn}.dart` 全仓仅 `kernel_bottom_bar.dart:5` 引用其中 1 个文件，其余是复制残留死代码；
- `mpv_kernel.dart` 一排早期移植基线业务残留死字段（`_aid/_bvid/_epid/_seasonId/_pgcType/_heartDuration`）带 `// ignore: unused_field`；
- `typedef PlayCallback` 在 `mpv_kernel.dart` 与 `player_kernel.dart:795` 重复定义。

### 主题 F：宿主层与内核边界

**F1. 内核降级样板在 DetailController 重复两遍 + 双重检查**（中）
- `detail_controller.dart:824-859`（D2 降级）与 `:903-916`（降级记忆命中）几乎同构；且 `KernelSwitcher.switchKernel` 内部已有 mpvLoadCheck（`kernel_switcher.dart:49-55`），宿主先自查 `ensureMpvLoaded` 属重复。

**F2. "桌面恒 MPV / Android 缺省 Exo"规则三处表达**（中）
- `storage_pref.dart:718-719`（Pref 缺省）、`kernel_factory.dart:41-68`（回退链）、`kernel_switcher.dart:28`（androidOnlyGuard）各写一遍平台-内核矩阵。

**F3. PlayerKernel 基类 796 行实为"巨型 mixin 单继承"**（中）
- UI/平台层（全屏方向机、PiP、音量亮度、长按倍速、控制条显隐）与内核抽象混在一个 GetxController 基类；内部 `Platform.isAndroid` / `isDesktop` 分支散布 7+ 处。

---

## 二、首页与点播组件复用性分析

### 主题 G：分页滚动骨架样板 ×4 手抄（基座有、无"一页式"封装）

**G1. home / vod / folder / self_search 四页逐字重复的滚动装配**（**高**）
- `RefreshIndicator + NotificationListener + CustomScrollView + 骨架 Obx + VodGridSliver + Footer Obx + ScrollTopButton` 的 ~40 行样板在四处完整重写：`home_page.dart:264-328`、`vod_page.dart:143-209`、`folder_page.dart:140-193`、`self_search_page.dart:142-221`。连 `showEndHint: !controller.loading.value && controller.list.isNotEmpty` 这一行都四处一字不差（home:314 / vod:195 / folder:189 / self_search:207）。
- 影响：修分页缺陷（footer 条件、错峰参数）要同步 4 处。

**G2. LoadMoreGate 声明样板 + dispose 三件套 ×4**（中）
- `home_page.dart:39-40`、`vod_page.dart:38-39`、`folder_page.dart:32-33`、`self_search_page.dart:33-34` 声明同款；各 State 还要各自记得 dispose 三个对象（home_page.dart:88-94），漏一处即泄漏。

### 主题 H：Controller 级平行状态机（最典型重复）

**H1. HomeController 与 VodController 的 setFilter / resetFilters 逐字重复**（**高**，已复核）
- `home_controller.dart:177-187` 与 `vod_controller.dart:132-142` 逐字相同（`resetFilters` 同，:190-201 vs :178-189）。home_controller.dart:14 注释自认"分类/筛选/回顶机制与 VodController 同款"。
- 建议：上提到 `PagedController` 或 `CategoryFilterMixin`。

**H2. chips 下标映射两套镜像实现**（中）
- `home_controller.dart:105-113`（chipIndexOf/classIndexFromChip）vs `vod_controller.dart:172-175`（chipIndex/tabIndexFromChip）——同一套 recommendHidden ±1 映射两种写法。index 偏移是易错逻辑，双份维护改错一处即"点 chip 选错分类"。

**H3. 换源重置流程重复**（中）
- `home_controller.dart:58-67` 与 `vod_controller.dart:65-76`：同一段"清 _filterCache/recommendHidden/selectedCat/filters/classes/list → reload"清场序列。

**H4. 搜索自造第三套分页状态机，且防御缺失**（**高**）
- `search_controller.dart:10-21,219-236` 的 `SiteSearchState` 不继承 `PagedController`，重复实现 loadMore（`_loadingMore` 守卫 + vodId 去重 + hasNext），但**缺基座关键防御**：没有"新页零新增判底"（脏源重复页会无限翻）、失败直接 `hasNext=false` 判死（基座 `loadMoreState=2` 可重试）。
- 影响：同一条数据流三套行为（home/vod 用基座、search 自造），修复无法统一收敛。

**H5. SearchPage 手写触底加载，不用 LoadMoreGate**（中）
- `search_page.dart:644-652,676-684`：通知回调里直接发请求，丢失基座"滚动中挂起 + 停稳 300ms"错峰语义（`paged.dart:184-231`）。聚合搜索多源并发 loadMore 无错峰。

### 主题 I：网格/列表布局切换三处手抄 + forceAppUpdate 全 App 重建

**I1. `isGrid ? GridView.builder : ListView.separated` 模板复制三份**（中）
- `favorite_page.dart:148-163`、`history_page.dart:199-214`、`shelf_page.dart:413-426`。`vod_grid.dart` 已有 `VodLayoutView`（243-307）但不支持"带长按回调的非 sliver 组合"，三个页面各自手写且细节开始漂移。

**I2. 布局切换用 `Get.forceAppUpdate()` 整 App 重建 ×5 页**（**高**，已复核）
- `home_page.dart:392`、`vod_page.dart:360`、`favorite_page.dart:46`、`history_page.dart:48`、`shelf_page.dart:81`（另有 appearance_tab/settings 等多处）。切一次卡片布局 = 全 App（含电视播放器、详情页、阅读器等常驻页）rebuild 一轮。
- 根因：布局读取发生在 `VodGridSliver.build`（`vod_grid.dart:194`）而非响应式状态。favorite/history 还被迫叠加 setState workaround（favorite_page.dart:44-47 注释自认"Obx 页面内 setState 不会重建 Obx builder"）。
- 建议：布局改 `Rx<VodCardLayout>` 全局控制器，只在依赖处重建。

**I3. `_pickLayout` + Pref + forceAppUpdate + toast 样板 ×5**（高，与 I2 同根）

### 主题 J：搜索页自成体系，绕开 vod_grid 约定

**J1. `_columnsFor` 复制 `vodGridColumns` 并私自改阈值**（中）
- `search_page.dart:807-814` vs `vod_grid.dart:11-17`。vod_grid.dart:10 注释宣称"全项目唯一的列数实现（home/vod/favorite/search 共用）"——search 实际没用它。

**J2. 搜索横卡 `_listCard` 手写 80 行，且 T4Image 无 cacheWidth**（**高**）
- `search_page.dart:708-799`：手写横卡与 `vod_card.dart:545-646` 的 `VodCardListItem` 结构同构，但 `T4Image` 未传 `cacheWidth`（对比 vod_card.dart:592-594 有解码限宽）——t4_image.dart:37-39 明确"滚动列表必须传"，这是**性能回归风险**。

**J3. tag 胶囊三份复制**（中）
- `search_page.dart:262-288`（历史词）、`:349-376`（兜底热词）、`:399-428`（热搜标签）——三段 `Wrap + InkWell + Container(bgHover) + Text(14)` 逐字相同仅 onTap 不同。

### 主题 K：加载/空/错误态不统一（组件已存在但被绕开）

- **K1**（中）：`self_search_page.dart:157-179` 首屏用裸转圈而非 `VodSkeletonGrid`，空态裸 Text 而非 `EmptyState`——controller 明明同是 `PagedController`。
- **K2**（低-中）：`live_page.dart:433-451` 手写"错误+重试"列，与 `states.dart:17-32` 的 `ErrorRetry` 逐行同构（ErrorRetry 的 onRetry 本就可空，完全可复用）。
- **K3**（低）：`'加载失败：$e'` 文案 ×4（paged.dart:82、vod_controller.dart:110、detail_controller.dart:382、reader_controller.dart:340，已复核）。

### 主题 L：VodCard 系列内部参数化不足

- **L1**（中）：remarks 角标 Container 在 `vod_card.dart` 内三处逐字复制（:104-128、:373-395、:481-505），魔法色 `Color(0xCC16161A)` ×3；history_page.dart:147-164 的进度角标是第四种写法。应抽 `CoverBadge` 组件。
- **L2**（中）：首页热播行 `_hotRow`（`home_page.dart:396-419`）对 `vod_grid.dart:26` 的内部布局知识**手工复算**（用 `0.72/26`，而组件实际是 `0.75/1.25`）——比例契约无单一事实源，卡内文字区一调即错位。
- **L3**（低）：`cacheWidth` 各卡型硬编码 240/88/320/560/160 五处散落。

### 主题 M：Obx 粒度 / 重建范围

- **M1**（中）：首页 `_onListChanged`（`home_page.dart:97-104`）用 setState 驱动热播池——`list` 每次翻页 addAll 都触发 ever 回调 → 整个 HomePage.build 重建，而 `_hotPool` 只影响两段 SliverToBoxAdapter。
- **M2**（中）：搜索聚合 `_allGrid`（`search_page.dart:573-600`）外层 Obx 遍历全部 `s.results` → 任一源变化即 O(n) 重拼 entries + 整格重建，多源并发返回时"风暴式重建"。

### 主题 N：弹窗 / 数据流 / 死组件

- **N1**（中）：底部 sheet 容器各写各的——`category_chips_bar.dart:139-148`、`search_source_sheet.dart:24-45`（手画拖动条）、`showFilterSheet` 三套，注释自认"对齐靠人肉"。应抽 `AppSheetScaffold(title, child)`。
- **N2**（中）：`SearchController.loadHot` 重新实现首页源的 ever 监听 + 竞态丢弃（`search_controller.dart:73-79,140-156` vs `home_controller.dart:51-56`）；`client.home()` 的解析在 home/vod/search 三处各取一遍。应抽 `HomeSiteFeed` 服务（Rx 化 hot/classes/filters）+ t4 层带 TTL 的 home 快照。
- **N3**（中）：**`VodGrid` 是死组件**——`vod_grid.dart:146-172` 定义，注释称"favorite/history 等非 sliver 场景"使用，但全库无调用方，三个页面实际都手写 GridView（对照 I1）。
- **N4**（低）：`VodGridSliver` 与 `VodLayoutView` 在同文件内的布局 switch 分派重复两份（vod_grid.dart:198-236 vs 270-305）。

---

## 三、问题清单总表（按严重程度）

### 高（10 项，建议尽快整改；★ = 按 2026-09-14 基线有校准）

| # | 问题 | 位置 | 主题 |
|---|------|------|------|
| H1 | 五套同构插件 Manager，无统一 PluginDescriptor/PluginManager 抽象 | kernel_plugin.dart 等 5 文件 | B1 |
| H2 | so 名/files 路径/特征路由三套约定靠注释维系，无单一事实源 | plugin_center.dart:62-81 等 | C2 |
| H3 | 内核身份裸字符串 'mpv'/'exo' ×10+，Switcher 参数化被架空 | kernel_factory/switcher/detail_controller… | C4 |
| H4 | kernel_view.dart:117 裸强转 `as MpvKernel`，分叉点泄漏 4 文件 | kernel_view.dart 等 | D1 |
| H5 | 基类 PlayerKernel 反向 import mpv_kernel 包 ×9（依赖倒置破坏） | player_kernel.dart:11-19 | D3 |
| H6 | buildKernelView 25 参 ×2 视图字段扇出，漏传即坏 | kernel_view.dart:23-149 | D4 |
| H7 | MPV 内核的仓内重复：工具函数双轨 + `_isDesktopFullScreen` 双份模块级可变状态（早期基线漂移风险已按基线消解，见 E1） | mpv_kernel/utils/fullscreen.dart vs 内核 support 层 | E1/E2 |
| H8 | 分页滚动骨架 ×4 手抄 | home/vod/folder/self_search page | G1 |
| H9 | HomeController/VodController setFilter/resetFilters 逐字重复 + 搜索第三套分页状态机防御缺失 | home/vod/search controller | H1/H4 |
| H10 | forceAppUpdate 整 App 重建 ×5 页（布局切换）；搜索横卡 T4Image 无 cacheWidth | 5 个 page + search_page:708-799 | I2/J2 |

### 中（17 项，随迭代消化）

| # | 问题 | 主题 |
|---|------|------|
| M1 | 六个 gradle 工程签名/设置/properties 复制粘贴 + 机器路径钉死 | A1/A2 |
| M2 | useLegacyPackaging 隐式契约 ×4 复制 | A3 |
| M3 | 插件管理页五方探测大杂烩；新插件接入 7 个无校验登记点 | B2/B3 |
| M4 | 插件包名散落 10 处（bundle 连常量都没有） | C1 |
| M5 | 插件版本 gradle/plugin.json 双处人肉同步，无校验 | C3 |
| M6 | MPV 专属能力未进 KernelCapabilities，四块 `if (mpv != null)` | D2 |
| M7 | 回调字段注入 + build 期抢注，registerEntries 无编译期保护 | D5 |
| M8 | 死代码群：widgets 复制残留 ×3、MPV 残留死字段 ×7、双 PlayCallback | E3/4.4 |
| M9 | D2 降级样板 ×2 + 双重 ensureMpvLoaded；平台-内核规则三处表达 | F1/F2 |
| M10 | PlayerKernel 基类 796 行 UI/抽象混装 | F3 |
| M11 | LoadMoreGate 声明 + dispose 样板 ×4 | G2 |
| M12 | chips 映射双实现；换源重置流程重复 | H2/H3 |
| M13 | 网格/列表双分支 ×3 手抄 | I1 |
| M14 | 搜索手写触底无错峰；_columnsFor 绕开唯一列数实现 | H5/J1 |
| M15 | tag 胶囊 ×3；角标 ×3；热播行 0.72 手工复算 | J3/L1/L2 |
| M16 | self_search 骨架/空态绕开共享件；sheet 容器三套 | K1/N1 |
| M17 | loadHot/换源监听平行实现；VodGrid 死组件；首页 setState 放大重建 | N2/N3/M1 |
| M18 | "插件 arm64-only（mpv 例外加 x86_64）× 宿主三 ABI"降级路径无声明：Manager/插件中心无 supportedAbis 概念，非支持 ABI 设备呈现"已安装却失效"矛盾现场 | A5 |

**按 2026-09-14 基线（桌面最小化 / 插件 arm64-only）的严重度校准**：

- **H7 / E1（MPV 内核与早期基线漂移）**：按 2026-09-14 裁定（DsPlayer 实现为唯一事实源、早期基线弃用），"漂移不可逆"不再是问题；H7 收窄为**仓内重复与双份可变状态**本身。`_isDesktopFullScreen` 双状态仍是纯桌面路径 bug，桌面冻结前提下维持"碰桌面代码时顺手合并"；MPV 死代码/双轨工具清理保留。
- **M10（PlayerKernel 基类 796 行混装）**：其中桌面专属（PiP、桌面全屏方向机）部分**冻结不重构**，只拆 Android 路径相关的平台分支。
- **A5（abiFilters 散落）**：取值方向合规（插件保 arm64、mpv 例外加 x86_64），整改点是收敛到单点常量 + mpv 的 per-plugin override + 补 ABI 降级声明（M18），**其余插件不做多 ABI 出包**。
- **plugin_mpv x86_64 解封**：按用户决策**保留在路线图内**（模拟器播放效果测试依赖）；注意解封的成败前提见 §阶段一第 8 条的"进程 ABI 匹配"说明。

### 低（8 项，顺手清理）

spacing 漂移（J 系）、live 错误态手写（K2）、'加载失败：$e' ×4（K3）、cacheWidth 取值表（L3）、VodGridSliver/VodLayoutView 内部分派重复（N4）、banner 硬编码（主题十）、home() 无缓存（N2 附带）、MainActivity 缺省包名（C1 附带）。

---

## 四、整改建议

### 阶段一：止血（1-2 个迭代，全部以"Android 主战场 + 插件 arm64-only"为前提）

1. **gradle convention plugin（提前到第一位）**（对应 A1/A2/A3/C3/A5 前半）
   - 建 `buildSrc/`（或 included build）放 `dsplayer-plugin-convention`：统一签名块、AGP 版本、`useLegacyPackaging`、abiFilters；六个工程的 `settings.gradle.kts`/根 build/`gradle.properties` 收敛为单点模板。
   - **abiFilters 基线 = `arm64-v8a`，唯一例外 plugin_mpv 追加 `x86_64`**（解封 jniLibs 里现成的 x86_64 so，模拟器播放效果测试依赖；jniLibs/x86_64 目录已存在，无需新增 so）。取值收敛为 convention 里的一处常量 + per-plugin override 表，四份手写注释（含 e_machine 62 历史坑记录）随收敛移入 convention 注释。
   - `gradle.properties` 的 `org.gradle.java.home=E:/soft/jdk-24.0.1` 移出仓库（local.properties 或环境变量）。
   - convention 里加 task 校验 versionName/versionCode 与 `assets/plugin.json` 的 pluginVersion 一致（C3）。

2. **统一插件描述与 Manager 接口，附带 ABI 降级声明**（对应 H1/M3/M4/M18）
   - 新建 `lib/services/plugin_center/plugin_descriptor.dart`：
     ```dart
     abstract class PluginDescriptor {
       String get package;        // com.dsplayer.plugin.xxx
       String get soName;         // libmpv.so / null
       String get filesDir;       // plugins/qjs / null
       Set<String> get supportedAbis; // mpv = arm64+x86_64；agent/bundle = 全 ABI；其余 = arm64
       Future<PluginStatus> probe();
       void invalidate();
       Future<String?> requestUninstallApk();
     }
     ```
   - 五个 Manager 改为实现该接口，包名/so 名/路径全部收敛到 Descriptor 常量表；`plugins_page` 改为遍历 `List<PluginDescriptor>` 渲染卡片。
   - **降级路径落地**：插件中心与各 Manager 探测前先比 `supportedAbis` 与当前设备 ABI（不支持的 ABI 直接显示"该插件不支持此架构"而非"已安装/未安装"）；MPV 内核在 arm32 设备跳过 dlopen 直接回退 Exo（`kernel_factory.dart` 回退链已存在，补 ABI 短路与诊断文案）——这是宿主出三 ABI 包的前提保障。x86_64 环境下 MPV 必须可加载（模拟器测试路径）。

3. **建立 `KernelId` 枚举 + 平台-内核矩阵单一事实源**（对应 H3/M9）
   - `enum KernelId { mpv, exo }` 替换全部裸字符串；`KernelId.platformDefault()` 收编三处"桌面恒 MPV / Android 缺省 Exo"表达。**同时把该矩阵固化为冻结条款：桌面恒 MPV 不再扩展，Android 上 MPV 缺失即 Exo 回退，不新增第三内核。**

4. **消灭 kernel_view.dart:117 裸强转 + MPV 专属 API no-op 化**（对应 H4/M6）
   - 短期：改 `is MpvKernel` 判断 + 非 MPV 走空实现；长期：超分/翻转/听视频/播放器音量四个 MPV 专属 API 提为基类 no-op 缺省，`kernel_settings.dart` 四块 is 判断消失。

5. **上提 HomeController/VodController 公共逻辑**（对应 H9/M12）
   - `setFilter/resetFilters/chip 映射/换源清场` 上提到 `PagedController`（或 `CategoryFilterMixin`），两文件逐字重复代码直接删除，风险极低。

6. **新增 `PagedVodScrollView` 组合组件**（对应 G1/H8/M11/K1）
   - 封装"RefreshIndicator + LoadMoreGate + CustomScrollView + 骨架 + Footer + 回顶"样板；home/vod/folder/self_search 四页替换，self_search 顺带接入骨架/空态共享件。

7. **搜索性能止血**（对应 H10 后半/J2/H4）
   - 横卡改用/对齐 `VodCardListItem` 并补 `cacheWidth`；`SiteSearchState` 内嵌 `PagedController`（或抽聚合版基座），补"零新增判底 + 可重试失败态"。

8. **宿主三 ABI 出包验收**（基线目标的直接落地，非复用项但属本报告校准范围）
   - `flutter build apk --release --split-per-abi` 出 arm64-v8a / armeabi-v7a / x86_64 三包，核对 versionCode 的 ABI 偏移一致、功能面一致；
   - 在 arm32 / x86_64 包上走一遍降级链路：fjs/qjs/python 源显示"不支持此架构"、确认无崩溃、无"已安装却失效"矛盾态；arm32 包上 MPV 回退 Exo；**x86_64 包上 MPV 必须可正常加载播放**（模拟器测试路径）；
   - ⚠️ **进程 ABI 匹配是 mpv x86_64 解封的成败前提**：dlopen 发生在宿主进程里，so 的 e_machine 必须与进程 ABI 一致——历史坑"模拟器 dlopen x86_64 so 报 e_machine 62 被拒"的机制是宿主进程跑在 arm 转译下（houdini），进程是 arm64、喂给它 x86_64 so 必拒。因此验收时先确认模拟器实际安装的是 x86_64 split 包（`adb shell pm path` / `dumpsys package | grep primaryCpuAbi`，primaryCpuAbi=x86_64），再装 mpv 插件 x86_64 包测试；若模拟器强制以 arm 转译运行宿主，则 x86_64 插件 so 无解，只能换真 x86_64 环境（如 Android Studio x86_64 AVD）验证。

### 阶段二：还债（随版本迭代；桌面相关全部冻结处理）

9. **卡片布局切 Rx 全局控制器，消灭 forceAppUpdate ×5**（H10 前半）
   - `VodCardLayoutController extends GetxController { final layout = ...obs }`；`VodGridSliver`/各页改 Obx 依赖读取。Android 上这是实打实的翻页/切布局性能收益。

10. **mpv_kernel 模型中立化**（H5）
    - `DataSource/DataStatus/MpvPlayerStatus` 等 9 个模型上提到 `lib/plugin/player_kernel/models/`，mpv/exo 双侧改 import。纯移动 + 重导出，analyze 门控验证。

11. **buildKernelView 参数对象化**（H6/M7）
    - 25 参收拢为 `KernelViewConfig`（含回调），ExoVideoView/MPV 视图改收同一 config；回调字段注入改 `attachCallbacks()` 显式生命周期方法。

12. **MPV 内核自研治理（按"DsPlayer 为唯一事实源、早期基线弃用"口径）**（H7/M8）
    - 出处记录轻量化：在 MPV 内核目录头注释写明"基线出处 + DsPlayer 实现为权威版本 + 不再跟踪早期基线"一句即可，**不维护对比清单**；
    - 删除已确认死代码：`mpv_kernel/widgets/` 三个无人引用组件、MPV 残留死字段（`mpv_kernel.dart`）、双 `PlayCallback` typedef（内核侧改为 import 基类定义）；
    - 合并双轨工具函数：MPV support 层 `feed_back.dart` 与 `lib/utils/feed_back.dart` 二选一收敛；内核版/主版 `platform_utils.dart` 归一（消掉 `as ds_platform` 别名消歧）；
    - `_isDesktopFullScreen` 双份模块级状态降级为"碰桌面代码时顺手合并"——桌面冻结期间不单独开工单，但在出处记录里标注为已知风险。

13. **组件级收敛**（M13-M17）
    - 抽 `CoverBadge`（角标）+ 卡片比例常量（消除热播行 0.72 复算）；抽 `AppSheetScaffold`；抽 `TagChipFlow`；删除死组件 `VodGrid` 或落地它；抽 `HomeSiteFeed` 服务统一首页源监听/拉取/竞态防护。

14. **桌面冻结条款落地**（基线约束的制度化）
    - 在 `CLAUDE.md` 已知坑或 ROADMAP 增加"桌面最小化"条目：桌面专属代码（PiP、桌面全屏方向机、`PlatformUtils.isDesktop` 分支）**只修崩、不新增**；不写任何 `if (isDesktop)` 兼容层来救 Android 体验；新功能验收只跑 Android（真机三 ABI）+ `flutter analyze`/`flutter test`，Windows `DS_SELFTEST` 降为发版前抽查。

### 明确不建议做的

- **不要**再以任何形式参考早期移植基线（基线已定：DsPlayer 现有 MPV 内核实现为唯一事实源）——不做基线同步、不做 diff 搬运、不"遇到基线 bugfix 再人工移植"；MPV 相关问题一律按仓内自有 bug/重复处理，唯一保留的出处动作是记录一句话。
- **不要**为六个插件工程合并成单工程多模块——跨包 dlopen 的安装/卸载隔离是产品需求，保持独立 APK 是对的；要共享的是 gradle 配置和 Dart 侧抽象，不是工程本身。
- **不要**为插件做多 ABI 出包（基线已定 arm64-only，**唯一例外 plugin_mpv 追加 x86_64**）——也不要用 houdini 转译、so 转译层之类的兼容手段去救非支持 ABI 设备的插件体验；正确做法是 §阶段一第 2 条的声明式降级。mpv 的 x86_64 例外同理**不靠转译**：模拟器必须以原生 x86_64 进程跑宿主（见第 8 条进程 ABI 匹配说明）。
- **不要**为桌面写新的兼容性功能（PiP 增强、桌面手势、多窗口适配等一律不做）；更不要为"桌面最小化"去提前重构 PlayerKernel 的桌面代码——冻结优先于整洁。

---

## 五、预期收益

| 整改 | 消解问题 | 估计削减 |
|---|---|---|
| 阶段一 1-8 | H1-H10 全部 + M 系 9 项（含 M18）+ 宿主三 ABI 出包能力 | 重复代码约 **900-1200 行**；新插件接入从 7 个登记点降到 2 个（写 Descriptor + plugin.json）；宿主在 arm64/arm32/x86_64 三架构上行为一致、插件降级路径有声明 |
| 阶段二 9-14 | M 系剩余 + 低系全部 + 桌面维护成本封顶 | 消灭 1 个真 bug 隐患（搜索分页防御缺失）、全 App 级重建 ×5、死代码 ~400 行；桌面代码停止膨胀 |

> 验证纪律：每阶段完成后 `flutter analyze --no-pub`（0 error）+ `flutter test --no-pub`（54 用例）全绿；UI 改动走 `tools/dev.ps1` 热重载会话验证，结构性重构一律全量重装（见 CLAUDE.md 调试流程）。**出包验收按基线只跑 Android 三 ABI**，桌面端不做常规验收。
