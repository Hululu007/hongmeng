# 合并分类（mergeList）设计

> 状态：已实施 ｜ 最后更新：2026-09-20
> 标杆源：贝乐虎[儿]（`drpyS_贝乐虎[儿]`）。源配置样例：
> ```json
> { "key": "drpyS_贝乐虎[儿]", "mergeList": 1, "more": { "mergeList": 1 }, ... }
> ```

## 一、背景与需求

TVBox 常规源的语义是「列表条目 = 一部影片，详情页 = 线路 + 多集选集」。
儿歌/短视频类源（贝乐虎等）相反：**一个分类列表条目 = 一条视频**，
点开详情只返回单集，逐个点回列表体验极差。

需求：源配置声明 `mergeList: 1` 时，点击该源列表条目打开的详情页，
把**整个分类的所有条目并表**进一个「合并播放」线路的选集里；
被点击的条目默认选中，后续连播/上下集/进度记忆全部复用现有选集机制。

## 二、协议规格

| 项 | 规格 |
|---|---|
| 判定 | 源配置 `mergeList` 非 0（**顶层与 `more.mergeList` 双写法**，实测样例两处都有；任一命中即生效） |
| 合并上下文 | 生效需知分类 tid——点播分类页点击时透传当前 tid；无 tid 的入口自动退化普通详情 |
| 合并线路 | 单线路 `name = '合并播放'`；每集 = 分类列表一个条目，name = 条目 vodName（remarks 非空拼尾缀），url 暂存条目 **vodId**（merge 线路专用语义，见 §三播放链） |
| 播放链 | 选播 merge 集 → 先 `detail(vodId)` → 取首个非空线路的第一集 url 与其线路名作 flag → 进入现有 PlayResolver 状态机（直链/嗅探/解析/推送全复用） |
| 翻页 | `ac=list` 循环翻页取全量（复用 `_resolveHasNext`），**上限 20 页 / 500 条**防脏源 |

## 三、实现方案（按层）

| 层 | 文件 | 改动 |
|---|---|---|
| 模型 | `lib/models/t4/t4.dart` | `T4Site` 增 `bool mergeList`；fromJson 双写法解析（`_toInt(json['mergeList'])` 或 `more.mergeList`），toDbMap 持久化；新增纯函数 `buildMergedLine(List<T4Vod>) → T4PlayLine`（单测覆盖） |
| 入口 | `lib/pages/common/vod_entry.dart` | `openVod` 增可选命名参数 `categoryTid`，透传 `DetailArgs`；仅点播页（`vod_page.dart`）传入当前分类 tid，其余 4 处入口不动 |
| 路由参数 | `lib/pages/detail/detail_controller.dart` | `DetailArgs` 增 `String? categoryTid` |
| 控制器 | `lib/pages/detail/detail_controller.dart` | ① `_fetchDetail` 判 `site.mergeList && categoryTid != null` 走合并分支：正常 detail（标题/图/简介用被点条目）→ 后台拉全分类 → `buildMergedLine` 赋 `lines`；② `bool get isMergeLine`（merge 线路恒 line 0 且唯一）；③ `playEpisode` 对 merge 集先经 `_resolveMergePlayUrl(index)`（detail(vodId) 取真实 url+flag，内部带缓存）再进 resolver——预取 `_prefetchNext` 复用同一 helper；④ 初始 `episodeIndex` = 合并列表中匹配被点 vodId 的索引，miss 回退 0 |
| 历史 | `lib/services/history_service.dart` | `record()` 增可选字段 `mergeVodId` / `mergeTid`（透传进 Hive map，旧记录缺失按 null）；恢复时优先按 `mergeVodId` 匹配索引（列表更新健壮），回退 `episodeIndex`；历史条目重进详情用 `mergeTid` 重建合并线路 |
| UI | 选集面板/线路胶囊 | **零改动**——单线路多选集是既有能力 |

### 关键点说明

1. **合并行的 url 语义**：merge 线路 episode.url 存 vodId 而非播放地址，
   由 `isMergeLine` 在 controller 层拦截换真，**不进 resolver、不碰嗅探分支**；
   不给 `T4Episode/T4PlayLine` 加判别字段——模型公共语义不动，污染面收口在 controller。
2. **降级路径**：merge 分支中分类拉取失败/为空 → 回退普通单集详情（detail 自带那集），
   不报死；`detail(vodId)` 失败 → toast「该集获取播放地址失败」，不影响切其他集。
3. **收藏入口**：收藏记录未存 tid，点开退化为单集——可接受（v1 不做），
   后续如需可在收藏落库时带上 mergeTid。

## 四、边界与护栏

- 翻页超上限（20 页/500 条）：截断 + toast「已合并前 500 条」。
- 条目 vodId 为空的跳过（脏源防崩）。
- merge 源的 action/folder 条目：`openVod` 三态分发在前，不进 merge 分支。
- 搜索页对 merge 源：多数 `searchable: 0` 本就搜不了；能搜的走无 tid 退化路径。
- 历史页 `vodRemarks` 显示：记录合并条目自身 remarks，不特殊处理。

## 五、测试与验收

**单测**（`test/`，离线）：
- `T4Site.mergeList` 解析：顶层 / more.mergeList / 双写 / 缺省 = false。
- `buildMergedLine`：名称拼接（有/无 remarks）、空 vodId 过滤、空列表返回空线路。

**真机验收**（贝乐虎[儿] + dev.ps1 热重载会话）：
1. 点播分类页进该源 → 点任意条目 → 详情页出现「合并播放」单线路，
   选集 = 整分类条目，默认选中被点的那条，自动开播。
2. 上一集/下一集/自动连播横跨合并列表全量。
3. 播第 3 条杀 app → 历史重进 → 恢复到第 3 条（mergeVodId 匹配）。
4. 首页推荐/搜索入口点该源条目 → 退化为单集播放，无报错。

## 六、实施清单

- [x] 模型层：`T4Site.mergeList` + `buildMergedLine` / `mergedPlayTarget`（t4.dart）
- [x] 入口层：`openVod(categoryTid:)` + `DetailArgs.categoryTid`（vod_entry / detail_controller / vod_page）
- [x] 控制器：merge 分支 + `_mergeMode` + `_resolveMergePlayUrl`（索引缓存）+ 预取复用 + 初始索引锚定（entryVodId / mergeVodId）
- [x] 历史：`record` 增 `mergeVodId`/`mergeTid`（非 merge 播放显式清空防残留）+ 恢复匹配逻辑
- [x] 换源清上下文：`_applySwitchedSite` 重置 `_mergeMode/_mergeTid/_mergePlayUrlCache`
- [x] 单测：merge 解析双写法 + buildMergedLine + mergedPlayTarget 直链/嗅探/jx/空线路 7 例（`flutter test test/t4_model_test.dart` 全绿；analyze 0 error）
- [ ] 真机验收四项（§五，dev.ps1 热重载会话 + 贝乐虎[儿]源）
- [x] SOURCE-COMPAT #23 状态改 ✅；ROADMAP 索引行更新
