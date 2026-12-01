# VOD 列表图片管线性能优化设计

> 状态：部分实施（工单 7/P2-1 待真机 A/B 数据决定） ｜ 最后更新：2026-09-20
> 注：P2-1 文档定性为「非必做，视实测数据决定」，验收要求每项改法单独 A/B
> （Performance Overlay raster 峰值下降且无视觉回归）。属需真机测量的实验项，非代码缺口。
> 范围：点播列表滑动性能，聚焦 T4Image 图片管线与 VodCard 渲染成本
> 关联文档：`docs/ui/VOD-PAGING-DESIGN.md`（分页与解码宽限制，本文不重复）
> 阅读对象：负责实施的开发同学。**本文档为唯一依据，实施前请通读 §2 与 §4。**

---

## 1. 背景与问题定位

用户反馈：点播网格（VodCard）滑动比 Android 原生 RecyclerView+Glide 的同类列表明显卡顿。

经代码走查（`lib/pages/common/vod_card.dart` / `t4_image.dart` / `services/image_cache.dart` / `marquee_text.dart` / `utils/app_background.dart`），定位出**三层原因**：

| 层级 | 结论 |
|------|------|
| 架构层 | **不成立**。T4Image 管线（内存 LRU → 磁盘 → 限流下载 → 解码上屏）与 Glide 同档架构，`cacheWidth` 限解码宽已落地（VOD-PAGING-DESIGN 已修的头号根因） |
| 调度层 | **主因**。可视优先机制是死代码、离屏下载不中断、下载并发锁死 6，导致快速滑动时新进视口的图片长时间排队 |
| 渲染层 | **次因**。MarqueeText 持续 Ticker、每卡阴影/圆角/玻璃叠加，吃掉 raster 线程预算 |

另有一个**验证纪律**问题必须先排除：debug 包是 JIT，与原生 release 对比本身不公平（CLAUDE.md「debug 卡顿别当 bug」）。所有性能结论必须以 release/profile 包真机实测为准。

### 1.1 Flutter 渲染机制速览（实施者必读）

一帧的产出经过两条线程：

```
UI Thread     ：build → layout → paint → 生成 Layer 树
Raster Thread ：Layer 树 → 光栅化（阴影/裁剪/混合都在这里烧 GPU）
```

- 列表滚动的预算是**每帧 16ms（60Hz）/ 8.3ms（120Hz）**，两条线程各自有预算，Performance Overlay 的双条形图分别对应。
- `Image.memory(bytes)` 的引擎解码缓存 **以 Uint8List 对象身份为 key**：字节 LRU 逐出 → key 失效 → 该图必须重新解码（`image_cache.dart` §D4 注释已记载此行为）。
- `GridView.builder` / `SliverGrid.builder` 懒构建但**无 View 回收**：item 滚出即销毁 State，滚入重建整棵 ~20 节点树 + 全量 layout。这是 Flutter 与 RecyclerView 的结构性差异，**无法消除，只能压缩单卡构建成本 + 靠预取掩盖**。

---

## 2. 现状管线与问题图

```
T4Image.initState
  └─ T4ImageCache.fetch(url, headers)
       ├─ 内存 LRU 命中 → 直接返回 bytes            [问题 P1-2：逐出后重复解码]
       ├─ 磁盘文件命中 → 读 bytes 回填 LRU
       └─ 下载队列 _runLimited
            ├─ 并发上限 = min(6, imageWorkers)       [问题 P0-3：锁死 6]
            ├─ priority 无人传 true                   [问题 P0-1：死代码]
            └─ 任务开跑后 cancel 只对排队中生效       [问题 P0-2：离屏占槽]
  └─ setState → Image.memory(bytes, cacheWidth) → 引擎解码 → 上屏
```

关键事实（实施者请逐条核对自己去读源码确认）：

1. `T4ImageCache.fetch()` 有 `priority` 参数，队列 `_pump()` 也实现了插队逻辑，**但全项目没有任何调用方传 true** —— 机制完整，接线缺失。
2. `T4Image.dispose()` 只取消「排队中」任务；已在下载的不中断，注释写明「完成只回填缓存不上屏」—— 意图是省重新下载，代价是滚出视口的大图继续占用 6 个槽位之一直至跑完。
3. `Pref.imageWorkers` 默认 16（`storage_pref.dart:585`），但 `_downloadConcurrency => Pref.imageWorkers.clamp(1, 6)` 把下载锁死 6。注释理由是「IO 等待型 6 路喂满带宽」—— 该假设在弱网/大图（部分源单图 >2MB）下不成立。
4. 全项目无任何 `cacheExtent` 配置（已 grep 确认），滚动预取用默认值（约 250 逻辑像素，不足一屏网格高）。
5. `MarqueeText`：溢出片名各自持 Ticker 每帧 `jumpTo`；且每次 build/layout 都 new `TextPainter` 全量测量文本宽。
6. 每卡固定渲染成本：`boxShadow(blur 24)` + `ClipRRect` 圆角裁图 + 亮场玻璃模式下半透明渐变填充 + 0.8px 描边。

---

## 3. 方案总览（按优先级）

| 编号 | 优先级 | 改动 | 预期收益 | 风险 |
|------|--------|------|----------|------|
| P0-1 | P0 | 可视优先调度：新进视口的卡片图片传 `priority: true` | 快滑时新图等待时间显著下降 | 低（机制已在） |
| P0-2 | P0 | 离屏在途下载可取消（或按体积分段决策） | 释放下载槽位给可视任务 | 中（注意缓存回填语义） |
| P0-3 | P0 | 下载并发跟随 imageWorkers（删 min(6) 硬闸，无每主机限制）+ 429 不毒化缓存 | 设置值真实生效，弱网/大图源吞吐提升 | 中（限流源灰图风险由 429 重试兜住） |
| P1-1 | P1 | 滚动容器 `cacheExtent` 调大，提前预取 | 滑到时图已就位，主观最像「网页 img」 | 低（内存换体验） |
| P1-2 | P1 | 解码缓存 key 与字节 LRU 解耦 | 消除 LRU 逐出后的重复解码 | 中（需选型，见 §4.5） |
| P1-3 | P1 | MarqueeText 降频/去测量 | 释放 UI 线程持续负载 | 低 |
| P2-1 | P2 | 每卡视觉成本削减（阴影/玻璃瘦身） | raster 线程预算回升 | 中（视觉回归需确认） |
| P2-2 | P2 | 验证纪律固化（release/profile 基线） | 防止「debug 卡顿」误判返工 | 无 |

实施顺序：**P0-1 → P0-3 → P1-1 先行**（三个都是低风险高收益，一轮可完成）；P0-2 单独一轮（语义要小心）；P1-2 选型确认后单独一轮；P1-4 / P1-5 是独立运维项，不依赖其他工单，可随时并行插入；P1-3 / P2-1 视实测数据决定是否做。

---

## 4. 各方案设计

### 4.1 P0-1 可视优先调度（接线已有机制）

**根因**：`fetch(priority: false)` 恒定，`_pump()` 的插队逻辑形同虚设。快速滑动时，滚出视口的卡片其任务早已入队排在前，新进视口的可视图反而排队。

**设计**：

1. `T4Image` 增加 `priority` 参数（默认 false），透传给 `T4ImageCache.fetch`。
2. **判定标准用「是否首帧可见」而非「状态存活」**：`initState` 里无法可靠判断自己是否在视口内，用以下组合——
   - 简化方案（推荐先做）：`VodGridSliver` / `VodGrid` 的 itemBuilder 里，对 `i < 首屏数量`（列数 × 可见行数，约 3 行，以真机实测校准；列数已有 `vodGridColumns()`）的 item 构建时传 priority。首屏图全部插队，滚动场景靠 P1-1 的 cacheExtent 提前入队。
   - 增强方案（后置）：`T4Image` 内用 `VisibilityDetector`（需新增依赖 `visibility_detector` 包）检测真实可见性，可见即升级 priority。若不想引依赖，可监听 ScrollNotification 做近视口判定，但复杂度高，不值当。
3. 现有「normal 等待 >2s 自动升 priority」的兜底保留不动。

**改动面**：`t4_image.dart`（加参数透传）、`vod_grid.dart`（首屏判定）、`image_cache.dart`（无改动）。

**验收**：冷缓存首进点播页，首屏 9~12 张图全部先于预加载页图片上屏；快滑两屏后回滑，已过图立即显示。

### 4.2 P0-2 离屏在途下载可取消

**根因**：`_runLimited` 的任务一旦开跑，`CancelToken` 不再生效，一张大图滚出后继续独占槽位。6 路并发下，5 张离屏大图 + 1 张可视图 = 可视图独占剩余全部带宽。

**设计**（两段式，先做 A）：

- **A. 下载分段可取消**：将「下载」拆为「读响应头 → 流式读 body」。响应头到手后检查一次 cancel：已取消则 close 连接并标记任务「部分完成」，回填磁盘缓存的**不完整文件直接丢弃**（用临时文件名写、完成后 rename 的原子写法，避免半文件污染磁盘缓存）。滚回视口时从头重下——比独占槽位跑完更快释放资源。
- **B. 大小阈值降级**（可选后置）：响应头 Content-Length > 1MB 且任务已离屏 → 降为 normal 优先级续传而非取消。dio 本身不支持断点续传，若图床支持 Range 头可考虑，不支持则放弃 B，A 足够。

**注意语义**：现状「已在下载的不中断，完成只回填缓存不上屏」的设计初衷是**已完成任务白赚进缓存**。A 方案保留这个语义——只有「响应头未到 / body 读取中」的窗口可取消，且取消只省带宽不丢已有字节之外的东西。磁盘写入维持「完成才落盘」。

**改动面**：仅 `image_cache.dart` 的 `_fetchDio` / `_fetchNative`（Android 原生通道需要在 MainActivity 对应 MethodChannel 实现里加 cancel 支持或改流式接口——若原生通道改造代价大，**Android 先只做 dio 桌面端，Android 端维持现状**，P0-1/P0-3 已能覆盖大部分体感）。

**验收**：构造弱网（开发者选项限速）+ 快滑场景，观察新视口图片开始下载的排队时间明显缩短。

### 4.3 P0-3 下载并发：设置值升级为唯一事实源

**现状问题（两层失真）**：

1. `image_cache.dart:71` `_downloadConcurrency => Pref.imageWorkers.clamp(1, 6)` —— 设置页允许拉到 16，实际下载并发永远 ≤6。原生池（`MainActivity.kt:26`，`newFixedThreadPool(16)`，经 `setImageWorkers` 热调跟随 imageWorkers）16 个线程里常年 ≥10 个空转。**用户感知：设置项不生效。**
2. `image_cache.dart:69` 注释「UI 值管解码闸门(M1b)」**是失实注释**——全项目无任何解码闸门代码，解码由引擎隐式处理，不受该设置控制。设置项名称「图片解码线程」本身误导。

**设计**：

1. **单一事实源**：`_downloadConcurrency => Pref.imageWorkers`（仅保留 `clamp(1, 16)` 合法域校验，防脏数据）。删除 `min(6, ...)` 硬闸。此后设置值同时驱动：
   - Dart 下载队列并发（闸门消失，值即并发）
   - Android 原生线程池尺寸（`setImageWorkers` 已有，coerceIn(1,16) 与 Dart 侧天然对齐，**零原生改动**）
2. **每主机不设闸**（2026-09-10 与用户确认定稿）：总并发是唯一约束，单一图床源也允许跑满设置值。理由：
   - 本应用图源绝大多数是单 CDN 站点，若设 `perHost = min(n, 4)`，用户拉 16 实际只有 4 路——与「设置值即事实源」目标自相矛盾，等于换一种方式欺骗用户；
   - 主流图床已普遍 HTTP/2 多路复用，单主机高并发不再有 HTTP/1.1 时代的连接数顾虑；
   - 个别严格限流的图床由用户自行回调设置（设置说明里写明），比系统层偷偷打折更符合本壳子「用户自控」的定位。
3. **配套必须做：429 不毒化缓存**（去掉每主机闸后，这是唯一的风险敞口，必须一起改）：现状下载失败 → `_memPut(url, null)` → 失败记忆导致**本会话永不重试**。若 16 路打爆某限流图床收到 429，整页图片会灰到会话结束。区分两类失败：
   - 确定性失败（403/404，防盗链配置错误/图不存在）：维持现状，写入失败记忆不再重试；
   - 暂时性失败（429/503/超时）：**不写入失败记忆**，仅本次放弃——滚回视口时 T4Image 重建自然重发（配合 P0-1 可视插队，重试成本可控）。
   实现：下载任务按响应码区分返回（dio 侧 `DioExceptionType.badResponse` 取 statusCode；Android 原生侧 `HttpURLConnection.responseCode` 透传错误码回 Dart，现状 catch-all 吞掉看不到码，需小改）。
4. **语义修正**：
   - 设置项文案改为「图片下载并发数」，说明补一句「同时从网络下载图片的最大数量；个别图床限流严格时出现 429，可调小」
   - 删除 `image_cache.dart` 内「解码闸门 M1b」失实注释，改写为「下载并发唯一来源 = imageWorkers，无每主机限制」
   - `data_tab.dart` 设置卡片同步文案
5. **桌面端防漏**：Dio 全局单例底层 `HttpClient` 设置 `maxConnectionsPerHost = Pref.imageWorkers`（dio 5.x 经 `IOHttpClientAdapter` 的 `createHttpClient` 回调拿 HttpClient 实例设置；dio 版本若为 4.x 则是 `onHttpClientCreate`，以 pubspec 实际版本为准），socket 数与设置值对齐不失控。Android 原生 HttpURLConnection 每请求新建连接，无需此步。

**历史理由为何作废**：原 clamp(6) 注释称「IO 等待型，6 路已能喂满带宽（Q1 修正）」——该假设在单图 >2MB 的大图源 + 图床单连接限速场景下不成立：单连接限速时总吞吐 = 6 × 单连接速度，加路数是唯一的吞吐杠杆。

**验收**：① 设置拉满 16，在队列积压足够任务的场景（多屏滑动后回顶 / 大网格源），抓包（Charles/Logcat）确认同时 in-flight 请求达到 16——首屏只有 ~12 张图时打不满属正常，不算失败；② 设置改小（如 4），并发立即跟随；③ 对返回 429 的源，图片在滚回视口后能重试成功（不再整会话灰图）。

### 4.4 P1-1 滚动预取（cacheExtent）

**设计**：给滚动容器统一加 `cacheExtent`。使用点核实（grep 实锤，共 5 处）：

- `VodGridSliver`（Sliver 形态，外层是 CustomScrollView）：home_page / vod_page / folder_page / action/self_search_page 四处
- `VodGrid`（GridView.builder 形态）：favorite 等非 sliver 场景，`GridView.builder` 自带 `cacheExtent` 参数直接传

```
cacheExtent: 布局行高 × 2（网格布局按 vodLayoutDelegate 的主轴尺寸估算，列表布局按固定行高 × 2）
```

实现上建议在 `paged.dart`（分页基座）统一注入，一处生效多处受益；若分页基座不管 scrollview，则各使用页各自加常量（favorite 走 VodGrid 自行传参）。

**内存代价评估**：每多预取一屏，多 ~9-12 张图的解码纹理（cacheWidth 限宽后单图纹理 <1MB），两屏余量 <25MB，可接受。`ImageCache` 引擎默认上限 1000 张/100MB，无需调整。

**联动**：预取让图片**提前进入下载队列**，此时 P0-1 的「首屏插队」判定要放宽为「视口 + cacheExtent 范围内都算可视」——实现上首屏判定改为「距当前滚动位置 ≤ cacheExtent 的 item」，或直接简化为入队即 priority（配合 P0-2 的取消，离屏任务会被回收，插队滥用可控）。**推荐简化路线：P0-2 落地后，priority 一律 true**。

**验收**：匀速上滑不出现「先灰底后突然出图」的阶梯感；Performance Overlay 无 UI 线程尖刺由图片触发的证据。

### 4.5 P1-2 解码缓存与字节 LRU 解耦（选型题，先确认再实施）

**根因**：`Image.memory(bytes)` 的引擎 ImageCache key 是 bytes 对象身份。`T4ImageCache._mem`（96MB/1024 项）逐出一个 url → 对应 Uint8List 无引用 → 引擎缓存里的已解码图也跟着失效 → 该图再次滚入视口时**重新解码**（哪怕磁盘缓存还在，解码本身是 raster/UI 线程的开销）。

**候选方案**：

| 方案 | 做法 | 优点 | 缺点 |
|------|------|------|------|
| A. 路径化 Provider（推荐） | `T4Image` 不再持有 bytes，fetch 返回磁盘文件路径；用 `ResizeImage(FileImage(file), width: cacheWidth)` | 引擎缓存 key = 文件路径+宽度，**跨字节 LRU 生命周期稳定**，永不重复解码；字节 LRU 可整体删除或缩容 | 需重构 T4Image 状态机（bytes 换 path）；内存命中路径（未落盘前）需要临时文件或回退 bytes 分支 |
| B. 字节 LRU 扩容 | `_memMaxBytes` 提到 256MB | 一行改动 | 治标不治本，低端机内存压力大；1024 项注释写明「禁止调小」但没说禁止调大，扩容是拿 RAM 换解码 |
| C. 维持现状 | 不做 | 无 | 快速长列表往返时重复解码，raster 线程尖刺 |

**推荐 A**。实施要点：
- fetch 返回 `File`，磁盘命中/下载完成后路径即稳定；下载中返回 null 走占位（与现状一致）。
- 内存 LRU 保留但只做「磁盘命中率预判」可以删除——FileImage 读磁盘本身有 OS page cache，收益有限。**保守做法：先保留字节 LRU 不删，只把上屏路径换成 FileImage，观察稳定后再决定删不删**。
- `_computeAspect`（高宽比预读）逻辑不动。

**验收**：DevTools Memory 页观察重复解码次数（`ImageCache` liveImageCount 稳定增长后不再因回滑骤降）；长列表快速往返 10 次，无解码尖刺。

### 4.6 P1-3 MarqueeText 降本

**现状成本**：每个溢出片名一个 Ticker（每帧回调）；每次 build new TextPainter 全量 layout。

**设计**：

1. **TextPainter 测量缓存**：`_measureText` 的结果按 `(text, style, maxWidth, textScaler)` 做模块级 LRU 缓存（128 项足够，文本短），build 命中缓存跳过测量。
2. **Ticker 帧率降频**：跑马灯 30px/s 的速度，30fps 完全够（人眼对慢速横移不敏感）。Ticker 回调里按 dt 累计，**不足 33ms 跳过本帧 jumpTo**（`jumpTo` 触发 markNeedsLayout/paint，跳帧直接省一半）。
3. **视口外停滚**：滚动容器在滚动手势活跃期间（ScrollNotification `ScrollStartNotification`→`ScrollEndNotification` 之间）暂停所有 MarqueeText Ticker——滑动时用户根本不读片名，停滚零感知。实现上用一个模块级 `MarqueeGate`（ChangeNotifier，scroll start/end 翻转）+ MarqueeText 监听。**此项收益最大**：快滑期间同屏 10+ 个 Ticker 全部静默。

**验收**：开跑马灯 vs 关跑马灯，Performance Overlay 的 UI 线程波形在滚动时几乎重合。

### 4.7 P2-1 每卡视觉成本削减（需视觉确认，非必做）

按性价比排序：

1. **阴影瘦身**：`boxShadow blur 24` 是 raster 线程最贵的一项。改法：blur 24 → 12 + offset (0,4)，视觉差异极小（柔影本就 6% 透明度）；或暗场已无影的思路推广——提供「性能模式」开关一键去阴影。
2. **玻璃模式降级**：亮场玻璃（渐变填充+描边+半透明）三件套改回纯色填充，滚动流畅度差异可 A/B 实测后给用户开关（外观页已有玻璃总开关，可加说明「低端机建议关闭」）。
3. **ClipRRect**：圆角裁图在 Impeller 下成本已远低于 Skia 时代，**不动**（除非确认运行在 Skia 后端的低端机）。

**验收**：每项改法单独 A/B，Performance Overlay raster 条峰值下降且用户无感知视觉回归才合入。

### 4.8 P2-2 验证纪律（写入 CLAUDE.md 或 CODEOWNERS 备注）

所有性能对比必须满足全部条件，否则结论作废：

- release 包（`flutter build apk --release`）或 profile 模式（`flutter run --profile`）
- 真机（数据线真机 > 无线 > 雷电模拟器，遵守 dev.ps1 设备优先级）
- 同一图源、同一网络环境、冷缓存/热缓存分开测

**禁止**：debug 包得出「卡」的结论；模拟器对比原生真机。

---

## 5. 验证方法与指标

### 5.1 工具

| 工具 | 用途 |
|------|------|
| Performance Overlay（`MaterialApp.showPerformanceOverlay` 或 dev.ps1 临时注入） | 区分 UI 线程卡 vs raster 线程卡 |
| DevTools Performance | 看帧内 build/layout 耗时排序，定位具体 widget |
| DevTools Memory → ImageCache | 验证 P1-2（liveImageCount / pendingImageCount） |
| `flutter run --profile` + trace_events | 出报告用 |

### 5.2 判读规则

- **UI 条爆**（蓝条超线）→ build/layout 问题：查 MarqueeText、图片解码排队、卡片树重建 → 对应 P1-3 / P0-1 / P1-2。
- **Raster 条爆**（绿条超线）→ 光栅化问题：查阴影/裁剪/透明度混合 → 对应 P2-1。
- **两条都平但「图出得慢」**→ 网络调度问题 → 对应 P0-1/2/3 + P1-1。**这不是掉帧，别去砍渲染成本**。

### 5.3 基准场景（实施前后各测一次，记录数据）

| 场景 | 指标 |
|------|------|
| 清缓存首进点播页 | 首屏最后一张图上屏耗时 |
| 匀速上滑 5 屏 | 掉帧次数（DevTools 帧统计） |
| 甩滑（fling）到第 10 屏 | 新视口图片开始显示的最大延迟 |
| 滑到底回滑顶部 | 已过图是否瞬时上屏（无重新解码尖刺） |

---

## 6. 明确不做的事（Negative Scope）

1. **不换 `Image.network` / `cached_network_image`**：网络栈同级，且 Android 端 TLS 指纹风控图床必须走原生下载通道（`image_cache.dart` 立项理由），换库即断粮。
2. **不做 WebView/原生 ImageView PlatformView 方案**：滚动网格里每卡一个 PlatformView 是更严重的性能灾难。
3. **不动 `cacheWidth` 限解码宽机制**（VOD-PAGING-DESIGN 已定稿）。
4. **不引状态管理库/不重构 VodCard 树结构**：结构性收益小、回归风险大，属于过度工程。
5. **不做图片断点续传（Range）**：图床支持参差，收益不稳定，P0-2 A 段已够。

---

## 7. 实施清单（给开发同学的工单序列）

```
工单1（P0-1）：T4Image 加 priority 参数 + 网格首屏/近视口判定接线
工单2（P0-3）：下载并发删 min(6) 硬闸改跟随 imageWorkers（无每主机限制）
          + 429/503 不毒化失败记忆（区分确定性/暂时性失败，Android 原生透传错误码）
          + 桌面 HttpClient.maxConnectionsPerHost 对齐设置值
          + 设置项改名「图片下载并发数」+ 删除失实的「解码闸门」注释
工单3（P1-1）：分页基座/滚动容器 cacheExtent 注入（五处使用点统一）
   —— 工单1~3 一轮完成，验收走 §5.3 基准场景
工单4（P0-2）：dio 下载分段可取消（桌面先行；Android 原生通道视改造代价决定）
工单5（P1-2）：T4Image 改 FileImage + ResizeImage 路径化解码（先确认选型 §4.5）
工单6（P1-3）：MarqueeText 测量缓存 + 跳帧 + 滚动期间停滚
工单7（P2-1）：阴影/玻璃瘦身（视觉 A/B 通过才合入）
工单8（P1-4）：磁盘缓存治理——容量上限 + LRU 淘汰 + TTL（见 §9.2）
工单9（P1-5）：内存压力响应——didHaveMemoryPressure / 退后台裁剪（见 §9.2）
每张工单：改完 → flutter analyze（0 error）→ flutter test 全量过（当前约 265 用例；t4_integration / action_live 等需本地 drpyS :5757 在跑的环境性用例除外，见 CLAUDE.md）→ §5.3 对应场景实测
```

## 8. 附：关键文件索引

| 文件 | 角色 |
|------|------|
| `lib/pages/common/vod_card.dart` | 卡片本体（7 布局 + _PressableCard 底座） |
| `lib/common/t4_image.dart` | 图片 widget（加载状态机 + cacheWidth 透传） |
| `lib/services/image_cache.dart` | 三级缓存 + 下载队列（P0 全部工单的主战场） |
| `lib/pages/common/marquee_text.dart` | 跑马灯（P1-3 主战场） |
| `lib/pages/common/vod_grid.dart` | 网格/列表 delegate + VodGridSliver（P1-1 注入点） |
| `lib/pages/common/paged.dart` | 分页基座（cacheExtent 统一注入候选点） |
| `lib/utils/app_background.dart` | 背景与玻璃体系（P2-1 关联） |

---

## 9. 对标 Glide：全部实现后的差距与反超项

本节回答「方案落地后与原生 Glide 还差什么」。逐机制对标如下，结论按三档：**持平 / 占优 / 差距（需补工单）**。

### 9.1 逐项对标

| # | 机制点 | Glide 的做法 | 本项目实施后 | 结论 |
|---|--------|--------------|--------------|------|
| 1 | 请求可见性管理 | View attach/detach 自动 cancel/restart（RequestTracker + lifecycle Fragment） | P0-1 可视 priority + P0-2 离屏在途可取消 | **持平**（P0 后） |
| 2 | 列表预取 | RecyclerViewPreloader，**按滚动速度预测**提前加载 | P1-1 cacheExtent 静态预取两屏 | 小差距，够用（速度感知预取的收益集中在匀速快滑边缘场景，不值得引 ListPreloader 级复杂度） |
| 3 | 内存缓存 | ActiveResources（使用中不逐出）+ LRU MemoryCache，缓存**解码后 Bitmap** | 引擎 ImageCache：live 图不逐出（≈ActiveResources）+ LRU；P1-2 路径化 key 后跨字节逐出稳定 | **持平**（P1-2 后） |
| 4 | 磁盘缓存 | DiskLruCache：**容量上限 + LRU 淘汰 + 日志一致性**；双目录（原图 + 下采样后资源） | `t4img/` 目录**无上限、无淘汰、无 TTL**，仅手动 clear() | **差距 → P1-4 必补**。现状磁盘占用无界增长，重度使用数月可达数 GB |
| 5 | 解码 | 自有后台线程池 + DownsampleStrategy | 引擎 worker + `cacheWidth` 解码时限宽 | **持平**（cacheWidth 已落地） |
| 6 | Bitmap 内存复用 | BitmapPool + inBitmap 复用，防 GC 抖动 | 不适用——Flutter 图像走引擎纹理，无 Java 堆位图、无 GC churn | **Flutter 天然占优**（无需实现） |
| 7 | 硬件位图 | API 26+ `HARDWARE` Config，opt-in 且有兼容性限制（可测像素操作即失效回退） | 纹理恒 GPU 常驻，无 opt-in 概念 | **Flutter 天然占优** |
| 8 | 内存压力响应 | onTrimMemory 分级裁剪（TRIM_MEMORY_* 五档） | **完全没接**（didHaveMemoryPressure 未实现，退后台不裁剪） | **差距 → P1-5 必补**。低端机切后台被杀风险 |
| 9 | 请求优先级 | `Priority` 四档静态标记，无老化机制 | priority 插队 + normal 等待 >2s 自动升级 | **本项目占优** |
| 10 | 防盗链 / TLS 风控 | 需自写 OkHttp 拦截器，TLS 指纹伪装在 OkHttp 侧同样受 BoringSSL 限制 | 协议层防盗链尾缀解析（漫画/下载共用）+ Android 原生 HttpURLConnection 通道过指纹风控 | **本项目占优**（Glide 用户撞豆瓣类风控基本无解） |
| 11 | 失败处理 | 4xx 不重试，可配置重试 | P0-3 后区分确定性（403/404 毒化）/暂时性（429/503 可重试） | **持平**（P0-3 后） |

**总评**：P0 + P1 前四项落地后，调度侧（#1/#2/#9/#11）与内存侧（#3/#5/#6/#7）追平或反超 Glide；唯二硬差距是 #4 磁盘治理与 #8 内存压力响应——**恰好都是 Glide 免费送、本项目漏掉的运维项**，补上即整体持平或占优。

### 9.2 补充工单设计

**P1-4 磁盘缓存治理**（对标 DiskLruCache）：

- 容量上限：默认 **512MB**（Poster 类场景重度一个月实测约 1-3GB，512MB 够两三个常用源全量海报；做成设置项可调，128MB-2GB）。
- 淘汰策略：**按最后访问时间 LRU**。访问戳统一用 `File.setLastModified(now)` 打（落盘时天然带写入时间；磁盘命中分支 `_fetch` 里补打一次刷新热度）。**不要用 `File.setLastAccessed`**——Dart 对其标注了部分平台不支持（可抛 UnsupportedError），mtime 一个戳就够。淘汰时列目录按 mtime 升序删到上限的 90%（留 10% 余量避免每次下载都触发清理）。
- TTL：30 天未访问直接删（防死图占坑），与 LRU 同一次遍历完成。
- 触发时机：app 启动后台 isolate 异步跑一次 + 每次下载落盘后节流检查（每 50 次）。**不阻塞任何 UI 路径**。

**P1-5 内存压力响应**（对标 onTrimMemory）：

- `WidgetsBindingObserver.didHaveMemoryPressure`：清引擎 `imageCache.clear()`（保留磁盘缓存，重解码即可）+ `T4ImageCache._mem` 裁到 25%。
- `AppLifecycleState.paused`（退后台）：`_mem` 裁到 25%（引擎 ImageCache 由系统照常管理）；`resumed` 不做任何事，让缓存自然回填。
- 挂接点：**WidgetsBindingObserver（不是 NavigatorObserver，两者别混）**。在 app 根 widget 的 State（`main.dart` / app 根）`WidgetsBinding.instance.addObserver(this)` 注册一次全局生效，重写 `didHaveMemoryPressure` 与 `didChangeAppLifecycleState`；不要在每个页面分别挂。
- 注意：`didHaveMemoryPressure` 在 Android 上对应 onTrimMemory 的多档合并信号（不分档），保守做法是只清缓存不动业务态——现状内存大头就是图片缓存，清它就够了。
