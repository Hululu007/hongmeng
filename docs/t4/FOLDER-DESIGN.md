# docs/t4/FOLDER-DESIGN.md — vod_tag=folder 目录型条目适配（文件夹浏览）

> 状态：已实施（真机验收：2026-09-29 双机验收通过并随 v0.7.3 发版；真机修复链 `4616ef5`/`f979fb3` 即验收实锤；SOURCE-COMPAT #22 已标已修） ｜ 最后更新：2026-10-01 ｜ 关联代码：lib/pages/common/vod_entry.dart
> 实施微调：`FolderArgs.tag` 默认值 = 微秒时间戳 + 自增序号（同微秒两次构造也唯一）；
> vod_card 无图占位实施收紧为三档——folder 条目 → 文件夹图标；文件名带**可识别**
> 扩展名 → 文件类型图标（覆盖验收标准的「无图 .mp4 显视频图标」）；无扩展名 /
> 未知扩展名 → 维持原影片图标（兜底 insert_drive_file 若套在普通源无图影片上
> 属未预期的视觉回归，故仅可识别扩展名介入）。
> 对标基准：DrPlayer（`<DrPlayer>\dashboard`）的 folder 导航，已逐文件调研
> （`VideoGrid.vue` / `VideoList.vue` / `Video.vue` / `FolderBreadcrumb.vue` / `fileTypeUtils.js`，
> 结论摘录见 §一）。**形态差异**：DrPlayer 是 Web 单页「原地替换 + 面包屑」，本方案按
> GetX 路由栈重设计（决议 #1），行为对齐但实现更薄。
> 关联：`docs/SOURCE-COMPAT.md`（实施时补 #22 folder 行）、`docs/ROADMAP.md`（实施时加条目）。

---

## 一、调研结论

### 1.1 DrPlayer 的 folder 事实（已逐文件确认）

| 议题 | DrPlayer 实际做法 | 出处 |
|---|---|---|
| 判定 | `vod_tag.includes('folder')`（宽松匹配，兼容 `folder xxx` 附加词形态） | `VideoGrid.vue:352`、`fileTypeUtils.js:184` |
| 二次请求 | **folder 的 vod_id 直接当分类 id**：标准 `ac=category & t=<vod_id> & pg=1 (+extend=站点ext)`，无任何特殊 flag；「下一层」完全由源端 category 实现负责 | `VideoList.vue:1102-1115` |
| 呈现 | 原地替换列表进「目录模式」，路径栈 = `[{vod_id, vod_name}]` 面包屑数组；点面包屑任意层/返回上级/回根 = 同一请求 + 面包屑截断（天然防环）；退出恢复原分类 tab + 滚动位置 | `Video.vue:204-209` |
| 点目录内普通条目进详情 | 整个目录状态 JSON.stringify 塞路由 query 带走，返回时**重新调 category 接口**恢复现场（不缓存列表数据） | `VideoGrid.vue:405`、`Video.vue:1042` |
| 递归/防环 | 无层级上限；防环仅靠面包屑 vod_id 去重截断 | `VideoList.vue:1074-1082` |
| 空目录 | `list` 为空不算错误，正常空态展示 | `VideoList.vue:1150-1172` |
| 分页 | 独立 `folderPageData`（按 vod_id 键控）；`no_data` 哨兵停 + 「新页 vod_id 与上一页完全相同即停」双保险 | `VideoList.vue:333,576-590` |
| 排序 | 前端完全不排序，folder/文件按源返回顺序原样渲染 | — |
| vod_id 语义 | 全程**不透明字符串**，无路径解析/编码/按源分支；唯一约定 = 「必须是源端 category 认识的合法 t 值」 | `VideoList.vue:1103` |
| 卡片 | 有 `vod_pic` 显海报；无图 folder → 文件夹图标；无图文件 → 按文件名扩展名出文件类型图标（13 组映射，见 §3.4） | `VideoGrid.vue:16-46`、`fileTypeUtils.js:11-177` |
| 已知坑 | 搜索页判定用 `type_name === 'folder'`（全等）与首页 `vod_tag.includes` **双轨并存**——移植时应统一为一种 | `SearchVideoGrid.vue:41` |

### 1.2 DsPlayer 现状（完全没适配，协议层半预留）

- 全仓 `vod_tag` 唯一消费是 `== 'action'`；`'folder'` 字符串在 lib/、test/ 零命中（`docs/SOURCE-COMPAT.md` 差异矩阵也无 folder 行）。
- `T4Vod.vodTag` 已解析保留（`lib/models/t4/t4.dart:206`）但无 `isFolder` getter；folder 条目 `playFrom/playUrl` 为空 → `lines` 为 `const []`。
- 点击链路 5 处同构，全是「isAction 分流后 else 进详情」：`home_controller.dart:131-148`、`vod_page.dart:154-173`、`search_page.dart:811`、`favorite_page.dart:127`、`self_search_page.dart:184`（另 main.dart:231 为推送深链入口，不动）。
- folder 走现有详情链路的下场：`client.detail(vodId)` 返回无线路 → `detail_controller.dart` 报「该影片没有可播放的线路」。
- **半预留**：`T4Client.category(tid:)`（`t4_client.dart:74-91`）支持任意 tid，且 `_params` 每请求自动叠加 `extend=<site.ext>`（源自带 query pwd 同样自动保留）——`category(tid: folder.vodId)` 即完整的子目录请求，**不需要透传任何额外参数**。vod_tag=action 的「client 专用接口 + 路由 + 页面兜底」三件套是现成先例。
- vod_page.dart:172 现在传的是裸 `T4Vod`（detail_controller.dart:121-135 已兼容两种形态）——收敛 openVod 时统一为 `DetailArgs`。

---

## 二、需求决议（2026-09-07 问答定稿）

| # | 议题 | 决议 |
|---|---|---|
| 1 | 导航形态 | **新路由页栈**：每进一层 push 一个目录浏览页（同一路由复用），返回手势/返回键 = 返回上一级；上一页在栈下自动保活（滚动位置/状态零成本保留）；点目录内普通条目再 push 详情，返回后目录现场还在。不做 DrPlayer 式原地替换 + 页内面包屑（省掉整套状态保存恢复代码）。**验收后修订（2026-09-07 用户反馈）**：路由栈导航保留，但补「网盘式路径条」——AppBar 下方平铺 根…当前 全段路径，段可点击 popUntil 跳回任意上级（路由栈下等价 DrPlayer 面包屑跳级，见 §3.3 路径条） |
| 2 | 分流覆盖 | **全部 5 处入口统一收敛**为一个共享 `openVod` 分发函数（按「共享层根因」约定），首页/点播/搜索/收藏/源内搜索全部生效——folder 源的首页推荐位经常就是根目录 |
| 3 | 无图卡片呈现 | **对齐 DrPlayer 文件图标映射**：无图 folder → 文件夹图标；无图文件 → 13 组扩展名映射图标（§3.4 全表移植） |

---

## 三、功能设计

### 3.1 条目类型判定（model 层）

`lib/models/t4/t4.dart` 的 `T4Vod` 加一个 getter（对齐 `isAction` 位置与风格）：

```dart
/// 目录型条目（文件管理器式源）：宽松匹配，兼容 'folder xxx' 附加词形态
/// （对齐 DrPlayer vod_tag.includes('folder')，勿改全等）
bool get isFolder => vodTag.contains('folder');
```

- 判定优先级维持现状：`isAction`（全等）在前，`isFolder` 在后。vod_tag 单值两形态互斥，顺序只为保险。
- **搜索页判定统一用 vod_tag**，不引入 DrPlayer 的 `type_name === 'folder'` 双轨（§1.1 已知坑）。
- SOURCE-COMPAT 实施时补 #22：`vod_tag=folder` 行（现象/判定/请求约定）。

### 3.2 openVod 共享分发函数（共享层收敛）

新建 `lib/pages/common/vod_entry.dart`：

```dart
/// 条目点击统一分发（action/folder/普通三态），5 处列表入口共用：
/// 首页 home_controller / 点播 vod_page / 搜索 search_page /
/// 收藏 favorite_page / 源内搜索 self_search_page
Future<void> openVod(
  BuildContext context,
  T4Site site,
  T4Vod vod, {
  /// 当前目录层级（外层列表入口传 0，目录页内点击传 args.depth）
  int depth = 0,
  /// action 动作信号回调（各入口自行消化：刷新列表 / 跳源内搜索 /
  /// 丢弃——类型为 ActionExitSignal（action_entry.dart:19，含
  /// refresh/selfSearch 两字段）；不建议本期顺带重命名，会碰 5 处调用点）
  required void Function(ActionExitSignal signal) onAction,
}) async {
  if (vod.isAction) {
    final signal = await handleVodTap(context, site, vod);
    onAction(signal);
    return;
  }
  if (vod.isFolder) {
    if (depth >= folderMaxDepth) {
      SmartDialog.showToast('目录层级过深');
      return;
    }
    // ⚠️ preventDuplicates: false 必传——getx fork 的 toNamed 默认
    // preventDuplicates = true，目录页内点子目录时 currentRoute 已是
    // '/folder'，push 会被静默吞掉（点了没反应且无报错）；先例见
    // action_entry.dart:115,167。depth 由当前层 FolderArgs 传入
    Get.toNamed(Routes.folder,
        arguments: FolderArgs(site: site, folder: vod, depth: depth + 1),
        preventDuplicates: false);
    return;
  }
  Get.toNamed(Routes.detail, arguments: DetailArgs(siteKey: site.key, vod: vod));
}
```

- `depth` 参数：入口调用传 0（第 0 层 = 分类/搜索等外层列表），folder 分支 push 下一层写 `depth + 1`（见 §3.3 软上限）。
- 5 处调用点各收成 3-5 行；action 分支的信号语义**逐入口对齐现状**——首页/点播/源内搜索消费 `refresh`/`selfSearch`，**搜索页与收藏页现状是丢弃 signal 的（handleVodTap 后无 .then）**，统一后这两处传空闭包，行为才与现状一致，勿顺手「修复」成跳搜索。
- 点播页的裸 `T4Vod` 传参顺带统一为 `DetailArgs`（detail_controller 的双形态兼容保留，不删）。

### 3.3 目录浏览页（folder 路由 + 控制器 + UI）

**路由**：`lib/router/app_pages.dart` 加 `Routes.folder = '/folder'`。嵌套目录 = 同一路由重复 push，**控制器必须逐层独立**——用 tag 隔离（GetX binding 的 `Get.put` 同名路由二次 push 会复用实例，是本设计唯一的坑）：

```dart
GetPage(
  name: folder,
  page: () => FolderBrowsePage(args: Get.arguments as FolderArgs),
  binding: BindingsBuilder(() {
    final a = Get.arguments as FolderArgs;
    Get.put(FolderController(a), tag: a.tag);
  }),
),
```

```dart
/// 目录页参数；tag = 层级隔离键（微秒时间戳），嵌套 push 的同名路由
/// 各挂各的 FolderController，pop 时随路由自动 onClose
class FolderArgs {
  final T4Site site;
  final T4Vod folder;      // 被点开的目录条目
  final int depth;         // 当前层级（外层入口 push 根目录 = 1）
  final String tag;        // push 时生成（DateTime.now().microsecondsSinceEpoch）
}
```

**控制器**：复用 `paged.dart` 分页基座（`lib/pages/common/paged.dart`）：

```dart
class FolderController extends PagedController<T4Vod> {
  final FolderArgs args;
  @override
  Object keyOf(T4Vod v) => v.vodId;   // 分页去重（同 DrPlayer 重复页保险）
  @override
  Future<PagedResult<T4Vod>> fetchPage(int page) async {
    final p = await T4Client(args.site).category(
        tid: args.folder.vodId, pg: page);   // ← 全部协议语义就这一行
    return PagedResult(p.list, hasNext: p.hasNext);
  }
}
```

- `no_data` 哨兵、`extend=<site.ext>` 叠加、pwd query 合并全部由 t4_client 既有约定承担，**零新增协议代码**。
- 排序：不排序，源序原样（对齐 DrPlayer）。
- 空目录：`EmptyState`（「目录为空」），不算错误。
- 防无限嵌套：**depth 字段计数**（FolderArgs 携带，openVod folder 分支 push 时写 `depth + 1`），`depth >= 30` 即 toast「目录层级过深」拒入（§3.2 样例已含）。软上限 30 层（DrPlayer 无上限靠面包屑截断防环，路由栈下用户可一直主动进入，上限只挡脏源自环数据）。**勿用「查路由栈层数」实现**——本仓 Navigator 1.0 命令式 push 下 `Navigator.widget.pages` 为空，无公开 API 枚举栈内 named route，depth 计数是唯一可落地形态。
- 目录页内点子目录同样走 `openVod`（传 `depth: args.depth`），push 必须 `preventDuplicates: false`（见 §3.2 ⚠️）。
- 首屏不足一屏自动补页（`autoFillOnFirstScreen` 基座默认开，对齐点播页行为）。

**UI**（`lib/pages/folder/folder_page.dart`，模块布局按 `pages/<mod>/` 约定）：

- AppBar：标题 = 当前目录名（`folder.vodName`），返回按钮 = 上一级。
- **网盘式路径条**（验收反馈补）：AppBar bottom 一条 28dp 高的横滚路径平铺
  `根 / … / 当前`（`FolderArgs.path`，逐层 push 时 `父 path + 子目录名` 累积，
  根目录入口由 openVod 自动取 vodName）；末端当前目录高亮不可点，其余段点击
  `Get.until` popUntil 到 `settings.arguments is FolderArgs && depth <= 目标层`
  的那页——arguments 随 settings 可查是 Navigator 1.0 下唯一可靠的层级判定，
  `route.isFirst` 兜底防误弹穿壳子根路由；进页/下钻后路径条自动滚到末端。
- 无页内返回上级按钮（层级由路由栈表达，系统返回手势即导航；跳级走路径条）。
- 主体复用现有点播页同构件：`VodSkeletonGrid`（首屏骨架）→ `VodGridSliver`（网格）+ `LoadMoreFooter`（触底翻页 + 失败重试）+ `ErrorRetry`。
- **条目点击继续走 `openVod`**：子目录再 push 一层 folder 页，普通条目 push 详情——递归天然成立，无特殊分支。
- 布局偏好跟随点播分类页当前布局（同一 storage key），不单独记忆。
- State dispose 时 `Get.delete<FolderController>(tag: args.tag)` 兜底（正常由路由 SmartManagement 回收，兜底防热重载残留）。

### 3.4 vod_card 呈现（无图占位 + 文件图标映射）

`lib/pages/common/vod_card.dart` 的无图占位分支（现只有 action 角标逻辑，`vod_card.dart:93,617`）扩展：

- `vod.isFolder` → 文件夹图标占位（`Icons.folder_outlined`，朱红底纹沿用现有占位风格）。
- 否则 → `lib/utils/file_icon.dart` 的 `fileIcon(name)` 按扩展名映射（**全表移植** DrPlayer `fileTypeUtils.js`，iconfont 类名换 Material 图标）：

| 组 | 扩展名 | Material 图标 |
|---|---|---|
| 文档 | doc/docx → word 系，xls/xlsx → table 系，ppt/pptx → slideshow 系，pdf，txt/rtf/md | `Icons.description` / `Icons.table_chart` / `Icons.slideshow` / `Icons.picture_as_pdf` / `Icons.article` |
| 图片 | jpg/jpeg/png/gif/bmp/svg/webp/ico | `Icons.image` |
| 视频 | mp4/avi/mkv/mov/wmv/flv/webm/m4v/rmvb/rm | `Icons.movie` |
| 音频 | mp3/wav/flac/aac/ogg/wma/m4a | `Icons.audiotrack` |
| 压缩包 | zip/rar/7z/tar/gz/bz2 | `Icons.folder_zip` |
| 可执行 | exe/msi/dmg/pkg/deb/rpm | `Icons.terminal` |
| 代码 | html/htm/css/js/ts/vue/jsx/tsx/php/py/java/cpp/c/cs/go/rs/swift/kt/rb/json/xml/yaml/yml | `Icons.code` |
| 设计 | ai/psd/sketch/fig/xd | `Icons.brush` |
| CAD | dwg/dxf/step/iges | `Icons.architecture` |
| Flash | swf/fla | `Icons.flash_on` |
| 光盘镜像 | iso/img/bin | `Icons.album` |
| BT 种子 | torrent | `Icons.rss_feed` |
| 云文件 | cloud/gdoc/gsheet/gslides | `Icons.cloud` |
| 兜底 | 其他/无扩展名 | `Icons.insert_drive_file` |

- 纯函数 + 静态 Map 查表（先查表后按组回落，优先级顺序对齐 DrPlayer：文档→图片→视频→音频→压缩→可执行→代码→设计→CAD→Flash→ISO→BT→云）；有 `vod_pic` 一律显海报不介入。
- folder 条目不加角标（DrPlayer 也只做图标占位不做角标，保持一致）。

### 3.5 DebugAutomation / UiActions / 单测

- DebugAutomation 新增 `action folder --es arg <名称包含>`：当前列表找首个名称匹配的 folder 条目并 push 目录页（验收用，实现模式对齐 `site` action 的按名匹配）。
- UiActions：目录页暂无自绘控件，不注册。
- 单测新增：
  - `test/file_icon_test.dart`：各组代表扩展名命中 + 兜底 + 大小写归一 + 无扩展名；
  - `test/folder_test.dart`：`isFolder` 判定（`'folder'`/`'folder xxx'`/`'action'`/空）+ FolderController 分页终止（no_data→hasNext=false）与 vodId 去重（stub fetchPage，模式同现有 paged 测试）。

---

## 四、实施清单

1. **model + 判定**：`T4Vod.isFolder`（t4.dart）→ 单测。
2. **openVod 收敛**：`vod_entry.dart`（含 FolderArgs，onAction 类型 = `ActionExitSignal`）→ 5 处调用点替换（vod_page 裸 T4Vod 顺带统一 DetailArgs；search/favorite 传空闭包保持现状丢弃语义）→ analyze 全绿（入口行为逐处 smoke：action 刷新/源内搜索语义不变，搜索/收藏不新增跳转）。
3. **目录页**：路由注册 + FolderController（paged 基座）+ folder_page UI + depth 30 层软上限 → 真机验收嵌套（重点：子目录点击必须真进下一层，验证 `preventDuplicates: false` 生效）/返回/空目录/翻页。
4. **vod_card**：无图占位分流 + `file_icon.dart` 全表移植 → 单测。
5. **收尾**：DebugAutomation `folder` action + SOURCE-COMPAT #22 + ROADMAP 条目打勾 + `flutter analyze --no-pub` 0 error + `flutter test --no-pub` 全绿。

## 验收标准（标杆场景）

- 用文件管理器型源（含 folder 条目的源，实施时以本地源配置实测选取）：
  首页/点播/搜索任一入口点 folder 条目 → 进入目录页（不再报「该影片没有可播放的线路」）→ 目录内点子 folder 再进一层 → 返回手势逐级回退，每层滚动位置保留 → 点普通影片进详情正常播放，返回后目录现场还在。
- 空目录显示「目录为空」空态而非报错；翻页触底加载正常、`no_data` 终止。
- 无图 folder 条目显示文件夹图标；无图 `.mp4` 条目显示视频图标；带海报条目海报照常。
- action 条目行为回归不变（刷新信号、源内搜索跳转仍生效）。

## 不做清单（本期明确不做）

页内面包屑跳级——**验收反馈已翻转**：路径条跳级已实施（§3.3 网盘式路径条），不做的是 DrPlayer 式「原地替换 + 面包屑截断」导航形态）· 目录内筛选 chips（子目录筛选语义源端自定，暂无源需要）· folder 条目收藏/进历史（不进详情即无入口）· 退出目录恢复分类 tab（路由栈天然保活，无需恢复逻辑）· iconfont 自定义文件图标（用 Material 图标够了）· folder 深链推送入口适配（main.dart 深链只处理普通条目，现状保留）。

## 风险与已知坑

- **同名路由嵌套 push 的控制器复用**是GetX 最大陷阱：binding 的 `Get.put` 不带 tag 会二次 push 共享实例（第一层列表被第二层覆写）——tag 方案（§3.3）勿省。
- **嵌套 push 必须 `preventDuplicates: false`（实锤走不通级）**：getx fork 的 `toNamed` 默认 `preventDuplicates = true`，目录页内点子目录时 currentRoute 已是 `/folder`，push 被静默拒绝（返回 null，无任何报错）——真机表现就是「点了没反应」。§3.2/§3.3 样例均已显式传 false（先例 `action_entry.dart:115,167`），实施勿漏。
- folder 的 vod_id 当 tid 是**源端约定**不是协议保证：个别源 category 实现不认 folder vod_id 会返回空/报错——空列表按空目录呈现即可，报错走 ErrorRetry，不做源级特判（DrPlayer 同样无特判）。
- 部分源 folder 条目 `vod_id` 为路径串含特殊字符：t4_client 走 dio query 编码，无需手工 encode（与现有 category 调用同链路）。
- 搜索页 folder 判定勿抄 DrPlayer 的 `type_name` 双轨（§1.1 已知坑），统一 `vod_tag.contains('folder')`。
- 30 层软上限是防脏源自环的保险，不是协议限制；正常源层级 ≤ 5。
